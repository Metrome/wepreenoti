import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:wepree_beta_3/screens/chat_image_fullscreen_screen.dart';
import 'package:wepree_beta_3/screens/chat_image_preview_screen.dart';

import 'package:audioplayers/audioplayers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
import 'package:wepree_beta_3/services/chatservice.dart';
import 'package:wepree_beta_3/widgets/shared_post_card.dart';
import 'package:wepree_beta_3/services/cloudinary_uploader.dart';
import 'package:wepree_beta_3/services/voicerecorderservice.dart';
import 'package:wepree_beta_3/widgets/voice_recording_bar.dart';

class UserChatScreen extends StatefulWidget {
  final String chatId;
  final String recipientId;
  final String recipientName;
  final String recipientPhoto;
  final String? recipientHandle;
  final Map<String, dynamic>? initialStoryReply;

  const UserChatScreen({
    super.key,
    required this.chatId,
    required this.recipientId,
    required this.recipientName,
    required this.recipientPhoto,
    this.recipientHandle,
    this.initialStoryReply,
  });

  @override
  State<UserChatScreen> createState() => _UserChatScreenState();
}

class _UserChatScreenState extends State<UserChatScreen> {
  final TextEditingController _messageController = TextEditingController();

  final ScrollController _scrollController = ScrollController();

  final ChatService _chatService = ChatService();
  final VoiceRecorderService _voiceService = VoiceRecorderService();

  final AudioPlayer _audioPlayer = AudioPlayer();

  StreamSubscription<PlayerState>? _playerStateSubscription;
  StreamSubscription<Duration>? _durationSubscription;
  StreamSubscription<Duration>? _positionSubscription;

  String? _currentlyPlayingVoiceUrl;
  bool _isVoicePlaying = false;
  Duration _voicePosition = Duration.zero;

  final Map<String, Duration> _voiceDurations = {};
  final Set<String> _durationLookupInProgress = {};

  bool _didInitialScroll = false;
  bool _isRestoringScrollPosition = false;

  Timer? _scrollSaveDebounce;
  DateTime? _recordingStartedAt;

  final String currentUserId = FirebaseAuth.instance.currentUser!.uid;

  bool _isSendingMessage = false;
  bool _isUploading = false;
  bool _isRecording = false;
  bool _recordingBusy = false;

  Map<String, dynamic>? _replyingTo;
  String? _editingMessageId;

  bool _isMutual = false;
  bool _hasIWepreed = false;
  bool _hasTheyWepreed = false;
  bool _isCheckingWepreeStatus = true;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
      _wepreeStatusSubscription;

  @override
  void initState() {
    super.initState();

    if (widget.initialStoryReply != null) {
      _replyingTo = Map<String, dynamic>.from(widget.initialStoryReply!);
    }

    _scrollController.addListener(_saveScrollPositionDebounced);

    _checkWepreeStatus();

    _playerStateSubscription =
        _audioPlayer.onPlayerStateChanged.listen((state) {
      if (!mounted) return;

      setState(() {
        _isVoicePlaying = state == PlayerState.playing;

        if (state == PlayerState.completed) {
          _voicePosition = Duration.zero;
        }
      });
    });

    _durationSubscription = _audioPlayer.onDurationChanged.listen((duration) {
      final url = _currentlyPlayingVoiceUrl;

      if (url == null || !mounted) return;

      setState(() {
        _voiceDurations[url] = duration;
      });
    });

    _positionSubscription = _audioPlayer.onPositionChanged.listen((position) {
      if (!mounted) return;

      setState(() {
        _voicePosition = position;
      });
    });
  }

  String get _scrollPositionKey =>
      'user_chat_scroll_${currentUserId}_${widget.chatId}';

  String _formatVoiceDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds.remainder(60);

    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  Future<void> _ensureVoiceDurationLoaded(String voiceUrl) async {
    if (_voiceDurations.containsKey(voiceUrl) ||
        _durationLookupInProgress.contains(voiceUrl)) {
      return;
    }

    _durationLookupInProgress.add(voiceUrl);

    final metadataPlayer = AudioPlayer();

    try {
      await metadataPlayer.setSource(UrlSource(voiceUrl));

      Duration? duration = await metadataPlayer.getDuration();

      for (var attempt = 0; duration == null && attempt < 5; attempt++) {
        await Future.delayed(
          const Duration(milliseconds: 200),
        );

        duration = await metadataPlayer.getDuration();
      }

      if (duration != null && duration > Duration.zero && mounted) {
        setState(() {
          _voiceDurations[voiceUrl] = duration!;
        });
      }
    } catch (_) {
// Keep the message usable if audio metadata is unavailable.
    } finally {
      _durationLookupInProgress.remove(voiceUrl);
      await metadataPlayer.dispose();
    }
  }

  Future<void> _toggleVoiceMessage(String voiceUrl) async {
    try {
      if (_currentlyPlayingVoiceUrl == voiceUrl) {
        if (_isVoicePlaying) {
          await _audioPlayer.pause();
        } else {
          final duration = _voiceDurations[voiceUrl];

          if (duration != null &&
              _voicePosition >= duration &&
              duration > Duration.zero) {
            await _audioPlayer.seek(Duration.zero);

            if (mounted) {
              setState(() {
                _voicePosition = Duration.zero;
              });
            }
          }

          await _audioPlayer.resume();
        }

        return;
      }

      await _audioPlayer.stop();

      if (!mounted) return;

      setState(() {
        _currentlyPlayingVoiceUrl = voiceUrl;
        _voicePosition = Duration.zero;
        _isVoicePlaying = false;
      });

      await _audioPlayer.setSource(UrlSource(voiceUrl));

      final duration = await _audioPlayer.getDuration();

      if (duration != null && mounted) {
        setState(() {
          _voiceDurations[voiceUrl] = duration;
        });
      }

      await _audioPlayer.resume();
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to play this voice message.'),
        ),
      );
    }
  }

// ----------------------------------------------------------
// CHAT SCROLL POSITION
// ----------------------------------------------------------

  /// Saves the scroll position after scrolling settles.
  ///
  /// Each user and chat gets a separate saved position.
  void _saveScrollPositionDebounced() {
    if (_isRestoringScrollPosition ||
        !_didInitialScroll ||
        !_scrollController.hasClients ||
        !_scrollController.position.hasContentDimensions) {
      return;
    }

    _scrollSaveDebounce?.cancel();

    _scrollSaveDebounce = Timer(
      const Duration(milliseconds: 250),
      () async {
        if (!mounted ||
            !_scrollController.hasClients ||
            !_scrollController.position.hasContentDimensions ||
            _isRestoringScrollPosition) {
          return;
        }

        final offset = _scrollController.offset;

        try {
          final prefs = await SharedPreferences.getInstance();

          await prefs.setDouble(
            _scrollPositionKey,
            offset,
          );
        } catch (e) {
          debugPrint(
            'Error saving chat scroll position: $e',
          );
        }
      },
    );
  }

  /// First visit: scroll to the newest message.
  ///
  /// Returning visit: restore the previously saved position.
  ///
  /// Waits for the list to finish laying out before reading its
  /// scroll extent, preventing the restoration callback from
  /// running before the ScrollController is ready.
  Future<void> _restoreScrollPosition() async {
    if (_didInitialScroll || _isRestoringScrollPosition) {
      return;
    }

    _isRestoringScrollPosition = true;

    try {
      final prefs = await SharedPreferences.getInstance();

      final savedOffset = prefs.getDouble(_scrollPositionKey);

// Allow Flutter to attach and lay out the ListView.
// Retry if its scroll dimensions are not ready yet.
      for (var attempt = 0; attempt < 10; attempt++) {
        await WidgetsBinding.instance.endOfFrame;

        if (!mounted) return;

        if (!_scrollController.hasClients) {
          continue;
        }

        final position = _scrollController.position;

        if (!position.hasContentDimensions) {
          continue;
        }

        final minExtent = position.minScrollExtent;
        final maxExtent = position.maxScrollExtent;

// No saved position means this is the first visit.
// Start at the newest message at the bottom.
        final double targetOffset = savedOffset == null
            ? maxExtent
            : savedOffset.clamp(minExtent, maxExtent).toDouble();

        _scrollController.jumpTo(targetOffset);

        _didInitialScroll = true;

// Save the actual restored offset once restoration ends.
        _saveScrollPositionDebounced();

        return;
      }

      debugPrint(
        'Chat scroll restoration is waiting for the list to '
        'become available.',
      );
    } catch (e) {
      debugPrint(
        'Error restoring chat scroll position: $e',
      );
    } finally {
      _isRestoringScrollPosition = false;
    }
  }

  /// Saves the current offset when the screen is disposed.
  void _saveFinalScrollPosition() {
    if (!_didInitialScroll ||
        !_scrollController.hasClients ||
        !_scrollController.position.hasContentDimensions) {
      return;
    }

    final finalOffset = _scrollController.offset;
    final key = _scrollPositionKey;

    SharedPreferences.getInstance().then((prefs) {
      return prefs.setDouble(key, finalOffset);
    }).catchError((Object error) {
      debugPrint(
        'Error saving final chat scroll position: $error',
      );
    });
  }

  @override
  void dispose() {
    _scrollSaveDebounce?.cancel();

// Save the last position before disposing the controller.
    _saveFinalScrollPosition();

    _scrollController.removeListener(
      _saveScrollPositionDebounced,
    );

    _messageController.dispose();
    _scrollController.dispose();

    _playerStateSubscription?.cancel();
    _durationSubscription?.cancel();
    _positionSubscription?.cancel();
    _wepreeStatusSubscription?.cancel();

    _audioPlayer.dispose();
    _voiceService.dispose();

    super.dispose();
  }

// ----------------------------------------------------------
// WEPREE STATUS
// ----------------------------------------------------------

  void _checkWepreeStatus() {
    final docId = currentUserId.compareTo(widget.recipientId) <= 0
        ? '${currentUserId}_${widget.recipientId}'
        : '${widget.recipientId}_$currentUserId';

    _wepreeStatusSubscription = FirebaseFirestore.instance
        .collection('wepree_interactions')
        .doc(docId)
        .snapshots()
        .listen(
      (doc) {
        if (!mounted) return;

        if (!doc.exists) {
          setState(() {
            _isMutual = false;
            _hasIWepreed = false;
            _hasTheyWepreed = false;
            _isCheckingWepreeStatus = false;
          });

          return;
        }

        final data = doc.data() ?? <String, dynamic>{};

        final wepreeBy = List<String>.from(
          data['wepreeBy'] ?? [],
        );

        setState(() {
          _isMutual = data['isMutual'] == true;
          _hasIWepreed = wepreeBy.contains(currentUserId);
          _hasTheyWepreed = wepreeBy.contains(widget.recipientId);
          _isCheckingWepreeStatus = false;
        });
      },
      onError: (Object error) {
        if (!mounted) return;

        debugPrint('Error checking Wepree status: $error');

        setState(() {
          _isCheckingWepreeStatus = false;
        });
      },
    );
  }

  Future<void> _handleWepree() async {
    try {
      final docId = currentUserId.compareTo(widget.recipientId) <= 0
          ? '${currentUserId}_${widget.recipientId}'
          : '${widget.recipientId}_$currentUserId';

      final docRef = FirebaseFirestore.instance
          .collection('wepree_interactions')
          .doc(docId);

      final doc = await docRef.get();

      final currentUserDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(currentUserId)
          .get();

      final currentHandle = currentUserDoc.data()?['handle'] ?? 'someone';

      final currentName = currentUserDoc.data()?['fullName'] ?? 'Someone';

      if (!doc.exists) {
        await docRef.set({
          'users': [
            currentUserId,
            widget.recipientId,
          ],
          'wepreeBy': [
            currentUserId,
          ],
          'isMutual': false,
          'lastInteraction': FieldValue.serverTimestamp(),
        });

        await FirebaseFirestore.instance
            .collection('users')
            .doc(widget.recipientId)
            .collection('notifications')
            .add({
          'type': 'wepree_request',
          'message': '@$currentHandle wepreed you!',
          'senderId': currentUserId,
          'senderName': currentName,
          'chatId': widget.chatId,
          'timestamp': FieldValue.serverTimestamp(),
          'isRead': false,
        });
      } else {
        final data = doc.data()!;

        final wepreeBy = List<String>.from(
          data['wepreeBy'] ?? [],
        );

        if (!wepreeBy.contains(currentUserId)) {
          await docRef.update({
            'wepreeBy': FieldValue.arrayUnion([
              currentUserId,
            ]),
            'isMutual': true,
            'lastInteraction': FieldValue.serverTimestamp(),
          });

          await FirebaseFirestore.instance
              .collection('users')
              .doc(widget.recipientId)
              .collection('notifications')
              .add({
            'type': 'wepree_back',
            'message': '@$currentHandle wepreed you back!',
            'senderId': currentUserId,
            'senderName': currentName,
            'chatId': widget.chatId,
            'timestamp': FieldValue.serverTimestamp(),
            'isRead': false,
          });
        }
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Wepree sent!'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

// ----------------------------------------------------------
// SEND MESSAGES
// ----------------------------------------------------------

  Future<void> _sendMessage({
    String? text,
    String? imageUrl,
    String? voiceUrl,
    int? voiceDurationSeconds,
  }) async {
    if (_isSendingMessage) return;

    final originalDraft = _messageController.text;
    final msgText = (text ?? originalDraft).trim();

    if (msgText.isEmpty && imageUrl == null && voiceUrl == null) {
      return;
    }

    final editingId = _editingMessageId;
    final replyTo = _replyingTo;
    final shouldClearDraft = text == null || editingId != null;

// Clear immediately rather than waiting for the network request.
    setState(() {
      _isSendingMessage = true;
      if (shouldClearDraft) _messageController.clear();
      _editingMessageId = null;
      _replyingTo = null;
    });

    try {
      if (editingId != null) {
        await _chatService.editMessage(widget.chatId, editingId, msgText);
      } else {
        await _chatService.sendMessage(
          chatId: widget.chatId,
          senderId: currentUserId,
          text: msgText,
          imageUrl: imageUrl,
          voiceUrl: voiceUrl,
          extraData: {
            'type': 'user_chat',
            'chatId': widget.chatId,
            'senderId': currentUserId,
            'senderName':
                FirebaseAuth.instance.currentUser!.displayName ?? 'Someone',
            'receiverId': widget.recipientId,
            'receiverName': widget.recipientName,
            if (voiceDurationSeconds != null)
              'voiceDurationSeconds': voiceDurationSeconds,
            if (replyTo != null) 'replyTo': replyTo,
          },
        );
      }

      if (!mounted) return;
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted) _scrollToBottom();
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
// Restore the draft only if the user hasn't typed a new one.
        if (shouldClearDraft && _messageController.text.isEmpty) {
          _messageController.text = originalDraft;
        }
        _editingMessageId = editingId;
        _replyingTo = replyTo;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Message could not be sent. Please try again.')),
      );
      debugPrint('Chat send failed: $error');
    } finally {
      if (mounted) setState(() => _isSendingMessage = false);
    }
  }

// ----------------------------------------------------------
// VOICE RECORDING
// ----------------------------------------------------------

  Future<void> _startVoiceRecording() async {
    if (_isRecording || _recordingBusy || _isUploading) return;
    try {
      final success = await _voiceService.startRecording();
      if (!mounted) return;
      if (!success) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Microphone permission denied')),
        );
        return;
      }
      setState(() {
        _isRecording = true;
        _recordingStartedAt = DateTime.now();
      });
    } catch (error) {
      debugPrint('Could not start voice recording: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to start recording.')),
        );
      }
    }
  }

  Future<void> _finishVoiceRecording({required bool send}) async {
    if (!_isRecording || _recordingBusy) return;
    final startedAt = _recordingStartedAt;
    setState(() => _recordingBusy = true);
    String? path;
    try {
// Stop first even when cancelling; only a confirmed Send uploads data.
      path = await _voiceService.stopRecording();
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _recordingStartedAt = null;
      });
      if (!send || path == null) return;
      final durationSeconds = startedAt == null
          ? null
          : DateTime.now().difference(startedAt).inSeconds;
      setState(() => _isUploading = true);
      final bytes = await File(path).readAsBytes();
      final url = await CloudinaryUploader.uploadMedia(bytes, 'auto');
      if (!mounted) return;
      if (url == null || url.isEmpty) {
        throw Exception('Voice upload did not return a URL');
      }
      await _sendMessage(
        voiceUrl: url,
        voiceDurationSeconds: durationSeconds,
      );
    } catch (error) {
      debugPrint('Voice recording failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(send
              ? 'Could not send voice note. Please try again.'
              : 'Could not cancel recording.'),
        ));
      }
    } finally {
      if (path != null) {
        try {
          await File(path).delete();
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _isRecording = false;
          _recordingBusy = false;
          _recordingStartedAt = null;
          _isUploading = false;
        });
      }
    }
  }

// ----------------------------------------------------------
// MESSAGE OPTIONS
// ----------------------------------------------------------

  void _showOptions(
    Map<String, dynamic> m,
    String msgId,
    bool fromMe,
  ) {
    final isText = m['text'] != null && m['text'].toString().isNotEmpty;

    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          left: false,
          right: false,
          bottom: true,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      '👍',
                      '❤️',
                      '😂',
                      '😮',
                      '😢',
                      '🔥',
                    ].map((emoji) {
                      return GestureDetector(
                        onTap: () {
                          _chatService.reactToMessage(
                            widget.chatId,
                            msgId,
                            currentUserId,
                            emoji,
                          );

                          Navigator.pop(sheetContext);
                        },
                        child: Text(
                          emoji,
                          style: const TextStyle(fontSize: 24),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const Divider(),
                if (fromMe && isText)
                  ListTile(
                    leading: const Icon(Icons.edit),
                    title: const Text('Edit'),
                    onTap: () {
                      Navigator.pop(sheetContext);

                      setState(() {
                        _editingMessageId = msgId;
                        _messageController.text = m['text'] ?? '';
                      });
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.reply),
                  title: const Text('Reply'),
                  onTap: () {
                    Navigator.pop(sheetContext);

                    setState(() {
                      _replyingTo = {
                        'messageId': msgId,
                        'message': m['text'],
                        'senderName': fromMe ? 'You' : widget.recipientName,
                        'type': m['type'],
                      };
                    });
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.delete,
                    color: Colors.red,
                  ),
                  title: Text(
                    fromMe ? 'Delete for everyone' : 'Delete for me',
                    style: const TextStyle(color: Colors.red),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);

                    if (fromMe) {
                      _chatService.deleteMessage(
                        widget.chatId,
                        msgId,
                      );
                    } else {
                      _chatService.hideMessageForMe(
                        widget.chatId,
                        msgId,
                        currentUserId,
                      );
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

// ----------------------------------------------------------
// IMAGE ATTACHMENTS
// ----------------------------------------------------------

  Future<void> _pickImage() async {
    try {
      final pickedFile = await ImagePicker().pickImage(
        source: ImageSource.gallery,
      );
      if (pickedFile == null || !mounted) return;

// The native crop editor runs BEFORE upload. Cancel means no message.
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final cropped = await ImageCropper().cropImage(
        sourcePath: pickedFile.path,
        compressFormat: ImageCompressFormat.jpg,
        compressQuality: 90,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Crop photo',
            toolbarColor: isDark ? const Color(0xFF171717) : Colors.white,
            toolbarWidgetColor: isDark ? Colors.white : Colors.black,
            activeControlsWidgetColor: ThemeProvider.peach,
            lockAspectRatio: false,
          ),
          IOSUiSettings(
            title: 'Crop photo',
            doneButtonTitle: 'Done',
            cancelButtonTitle: 'Cancel',
            aspectRatioLockEnabled: false,
          ),
        ],
      );
      if (cropped == null || !mounted) return;

// Keep the existing confirmation screen and send only the cropped file.
      final confirmed = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => ChatImagePreviewScreen(imagePath: cropped.path),
        ),
      );
      if (confirmed != true || !mounted) return;

      setState(() => _isUploading = true);
      final bytes = await File(cropped.path).readAsBytes();
      final url = await CloudinaryUploader.uploadMedia(bytes, 'image');
      if (!mounted) return;
      if (url == null || url.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not upload photo. Try again.')),
        );
        return;
      }
      await _sendMessage(imageUrl: url);
    } catch (error) {
      debugPrint('Chat photo selection or upload failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not send photo. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

// ----------------------------------------------------------
// SCROLL TO NEWEST MESSAGE
// ----------------------------------------------------------

  void _scrollToBottom() {
    if (!_scrollController.hasClients ||
        !_scrollController.position.hasContentDimensions) {
      return;
    }

    _scrollController.animateTo(
      _scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  String _formatTimestamp(Timestamp timestamp) {
    return DateFormat.jm().format(timestamp.toDate());
  }

// ----------------------------------------------------------
// MESSAGE BUBBLE
// ----------------------------------------------------------

  Widget _buildReplyPreview(Map<String, dynamic> reply) {
    final isStory = reply['type'] == 'story';
    final mediaUrl = (reply['mediaUrl'] ?? '').toString();
    final mediaType = (reply['mediaType'] ?? '').toString();
    final sender = (reply['senderName'] ?? 'Someone').toString();
    final handle = (reply['senderHandle'] ?? '').toString().trim();
    final author = isStory && handle.isNotEmpty ? handle : sender;
    final message = (reply['message'] ?? '[Media]').toString();
    return Container(
      padding: const EdgeInsets.all(7),
      margin: const EdgeInsets.only(bottom: 5),
      decoration: BoxDecoration(
        color: Colors.black12,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (isStory && mediaUrl.isNotEmpty && mediaType == 'image')
          Padding(
            padding: const EdgeInsets.only(right: 7),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: Image.network(mediaUrl,
                  width: 38,
                  height: 44,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      const Icon(Icons.image, size: 24)),
            ),
          )
        else if (isStory && mediaType == 'video')
          const Padding(
              padding: EdgeInsets.only(right: 7),
              child: Icon(Icons.play_circle_outline, size: 26)),
        Flexible(
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(isStory ? "Replying to $author's story" : sender,
                style:
                    const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
            Text(message,
                style: const TextStyle(fontSize: 11),
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
          ],
        )),
      ]),
    );
  }

  Widget _buildMessageBubble(
    Map<String, dynamic> msg,
    bool isMe,
    bool isDark,
    Color iconColor,
    String msgId,
  ) {
    final text = msg['text'] as String?;
    final imageUrl = msg['imageUrl'] as String?;
    final voiceUrl = msg['voiceUrl'] as String?;
    final stickerUrl = msg['stickerUrl'] as String?;
    final timestamp = msg['timestamp'] as Timestamp?;

    final reactions = msg['reactions'] as Map<String, dynamic>? ?? {};

    return GestureDetector(
      onLongPress: () => _showOptions(msg, msgId, isMe),
      child: Container(
        padding: const EdgeInsets.all(10.0),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.75,
        ),
        decoration: BoxDecoration(
          color: isMe
              ? (isDark ? iconColor.withOpacity(0.8) : ThemeProvider.greenSage)
              : (isDark
                  ? Colors.grey[800]!.withOpacity(0.9)
                  : const Color(0xFFE6E8EB)),
          borderRadius: BorderRadius.circular(15),
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (msg['replyTo'] is Map)
              _buildReplyPreview(
                  Map<String, dynamic>.from(msg['replyTo'] as Map)),
            if (msg['sharedPost'] is Map)
              SharedPostCard(
                  post: Map<String, dynamic>.from(msg['sharedPost'] as Map)),
            if (stickerUrl != null)
              Image.network(
                stickerUrl,
                width: 100,
                height: 100,
              ),
            if (imageUrl != null && imageUrl.isNotEmpty)
              ChatMessageImage(imageUrl: imageUrl),
            if (voiceUrl != null)
              Builder(
                builder: (context) {
                  final storedDuration = msg['voiceDurationSeconds'];
                  final savedDuration =
                      storedDuration is num && storedDuration > 0
                          ? Duration(seconds: storedDuration.toInt())
                          : Duration.zero;

                  if (!_voiceDurations.containsKey(voiceUrl)) {
                    if (savedDuration > Duration.zero) {
                      _voiceDurations[voiceUrl] = savedDuration;
                    } else {
                      _ensureVoiceDurationLoaded(voiceUrl);
                    }
                  }

                  final duration = _voiceDurations[voiceUrl] ?? savedDuration;
                  final active = _currentlyPlayingVoiceUrl == voiceUrl;
                  final playing = active && _isVoicePlaying;
                  final elapsed = active ? _voicePosition : Duration.zero;
                  final progress = duration.inMilliseconds > 0
                      ? (elapsed.inMilliseconds / duration.inMilliseconds)
                          .clamp(0.0, 1.0)
                      : 0.0;
                  final voiceColor = isMe
                      ? (isDark ? Colors.black : Colors.white)
                      : (isDark ? Colors.white : Colors.black87);

                  return SizedBox(
                    width: 220,
                    child: Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: voiceColor.withOpacity(0.13),
                            shape: BoxShape.circle,
                          ),
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            tooltip: playing
                                ? 'Pause voice message'
                                : 'Play voice message',
                            icon: Icon(
                              playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: voiceColor,
                              size: 27,
                            ),
                            onPressed: () => _toggleVoiceMessage(voiceUrl),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Voice Message',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: voiceColor,
                                ),
                              ),
                              const SizedBox(height: 6),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: LinearProgressIndicator(
                                  minHeight: 4,
                                  value: progress,
                                  backgroundColor: voiceColor.withOpacity(0.18),
                                  valueColor:
                                      AlwaysStoppedAnimation<Color>(voiceColor),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                duration > Duration.zero
                                    ? '${_formatVoiceDuration(elapsed)} / '
                                        '${_formatVoiceDuration(duration)}'
                                    : 'Loading duration…',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: voiceColor.withOpacity(0.72),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            if (text != null && text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  text,
                  style: TextStyle(
                    fontSize: 15,
                    color: isMe
                        ? (isDark ? Colors.black : Colors.white)
                        : (isDark ? Colors.white : Colors.black),
                  ),
                ),
              ),
            if (msg['isEdited'] == true)
              Text(
                '(edited)',
                style: TextStyle(
                  fontSize: 8,
                  fontStyle: FontStyle.italic,
                  color: isMe
                      ? (isDark ? Colors.black54 : Colors.white54)
                      : (isDark ? Colors.white54 : Colors.black54),
                ),
              ),
            if (reactions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                  spacing: 4,
                  children: reactions.values.map((emojiOrUrl) {
                    if (emojiOrUrl.toString().startsWith('http')) {
                      return Image.network(
                        emojiOrUrl,
                        width: 16,
                        height: 16,
                      );
                    }

                    return Text(
                      emojiOrUrl.toString(),
                      style: const TextStyle(fontSize: 12),
                    );
                  }).toList(),
                ),
              ),
            const SizedBox(height: 4),
            Text(
              timestamp != null ? _formatTimestamp(timestamp) : '',
              style: TextStyle(
                fontSize: 10,
                color: isMe
                    ? (isDark ? Colors.black54 : Colors.white70)
                    : (isDark ? Colors.white70 : Colors.black54),
              ),
            ),
          ],
        ),
      ),
    );
  }

// ----------------------------------------------------------
// MESSAGE COMPOSER
// ----------------------------------------------------------

  Widget _buildComposer(
    BuildContext context,
    bool isDark,
    Color iconColor,
  ) {
    return SafeArea(
      top: false,
      bottom: true,
      minimum: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom > 0 ? 0 : 0,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (!_isRecording)
              IconButton(
                icon: Icon(
                  Icons.add_circle_outline,
                  color: iconColor,
                ),
                onPressed: () {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor:
                        isDark ? const Color(0xFF181818) : Colors.white,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                    ),
                    builder: (context) => SafeArea(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(height: 8),
                          Container(
                            width: 38,
                            height: 4,
                            decoration: BoxDecoration(
                              color: Colors.grey,
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          const SizedBox(height: 12),
                          ListTile(
                            leading: Icon(
                              Icons.image,
                              color: iconColor,
                            ),
                            title: const Text('Image'),
                            onTap: () {
                              Navigator.pop(context);
                              _pickImage();
                            },
                          ),
                          ListTile(
                            leading: Icon(
                              Icons.mic,
                              color: iconColor,
                            ),
                            title: const Text('Voice Message'),
                            onTap: () {
                              Navigator.pop(context);
                              _startVoiceRecording();
                            },
                          ),
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                  );
                },
              ),
            if (_isRecording && _recordingStartedAt != null)
              Expanded(
                child: VoiceRecordingBar(
                  startedAt: _recordingStartedAt!,
                  busy: _recordingBusy,
                  onCancel: () => _finishVoiceRecording(send: false),
                  onSend: () => _finishVoiceRecording(send: true),
                ),
              )
            else
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(
                    minHeight: 44,
                    maxHeight: 120,
                  ),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.grey[850] : Colors.grey[200],
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: TextField(
                    controller: _messageController,
                    cursorColor: isDark ? Colors.white : Colors.black,
                    minLines: 1,
                    maxLines: 5,
                    textInputAction: TextInputAction.newline,
                    style: TextStyle(
                      color: isDark ? Colors.white : Colors.black,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Message...',
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 11,
                      ),
                    ),
                  ),
                ),
              ),
            if (!_isRecording)
              IconButton(
                icon: Icon(
                  Icons.send_rounded,
                  color: iconColor,
                ),
                onPressed: _isSendingMessage ? null : () => _sendMessage(),
              ),
          ],
        ),
      ),
    );
  }

  void _openRecipientProfile() {
    if (widget.recipientId.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfileScreen(userId: widget.recipientId),
      ),
    );
  }

// ----------------------------------------------------------
// SCREEN
// ----------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final gradient = isDark ? null : ThemeProvider.lightGradient;

    final iconColor = isDark ? ThemeProvider.peach : Colors.black;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Container(
        decoration: BoxDecoration(
          gradient: gradient,
          color: isDark ? Colors.black : null,
        ),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: true,
          appBar: AppBar(
            automaticallyImplyLeading: true,
            backgroundColor: Colors.transparent,
            elevation: 0,
            iconTheme: IconThemeData(color: iconColor),
            titleSpacing: 16,
            title: InkWell(
              onTap: _openRecipientProfile,
              borderRadius: BorderRadius.circular(24),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundImage: widget.recipientPhoto.trim().isNotEmpty
                        ? NetworkImage(widget.recipientPhoto)
                        : const AssetImage('assets/user_icon.png')
                            as ImageProvider,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.recipientName,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: iconColor,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
          body: Column(
            children: [
              if (_isUploading)
                const LinearProgressIndicator(
                  color: ThemeProvider.peach,
                ),

// Reply bar
              if (_replyingTo != null)
                Container(
                  padding: const EdgeInsets.all(8),
                  color: isDark ? Colors.grey[900] : Colors.grey[200],
                  child: Row(
                    children: [
                      Icon(
                        Icons.reply_rounded,
                        size: 16,
                        color: iconColor,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _replyingTo!['type'] == 'story'
                              ? "Replying to ${(_replyingTo!['senderHandle'] ?? _replyingTo!['senderName'] ?? 'user')}'s story: "
                                  "${_replyingTo!['message'] ?? 'Story'}"
                              : "Replying to ${_replyingTo!['senderName']}: "
                                  "${_replyingTo!['message'] ?? '[Media]'}",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.close,
                          size: 16,
                          color: Colors.red,
                        ),
                        onPressed: () => setState(
                          () => _replyingTo = null,
                        ),
                      ),
                    ],
                  ),
                ),

// Editing bar
              if (_editingMessageId != null)
                Container(
                  padding: const EdgeInsets.all(8),
                  color: isDark ? Colors.grey[900] : Colors.grey[200],
                  child: Row(
                    children: [
                      Icon(
                        Icons.edit_rounded,
                        size: 16,
                        color: iconColor,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Editing message',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.close,
                          size: 16,
                          color: Colors.red,
                        ),
                        onPressed: () {
                          setState(() {
                            _editingMessageId = null;
                            _messageController.clear();
                          });
                        },
                      ),
                    ],
                  ),
                ),

              Expanded(
                child: _isCheckingWepreeStatus
                    ? const Center(
                        child: CircularProgressIndicator(
                          color: ThemeProvider.peach,
                        ),
                      )
                    : _isMutual
                        ? StreamBuilder<QuerySnapshot>(
                            stream: _chatService.getMessages(
                              widget.chatId,
                            ),
                            builder: (context, snapshot) {
                              if (!snapshot.hasData) {
                                return const Center(
                                  child: CircularProgressIndicator(),
                                );
                              }

                              final messages = snapshot.data!.docs.where((doc) {
                                final m = doc.data() as Map<String, dynamic>;

                                final hiddenBy = List<String>.from(
                                  m['hiddenBy'] ?? [],
                                );

                                return !hiddenBy.contains(currentUserId);
                              }).toList();

// Restore only once messages have arrived.
// First visit goes to the bottom; returning
// visits restore the saved offset.
                              if (!_didInitialScroll &&
                                  !_isRestoringScrollPosition) {
                                _restoreScrollPosition();
                              }

                              return ListView.builder(
                                controller: _scrollController,
                                reverse: false,
                                padding: const EdgeInsets.all(10),
                                itemCount: messages.length,
                                itemBuilder: (context, index) {
                                  final msg = messages[index].data()
                                      as Map<String, dynamic>;

                                  final isMe = msg['senderId'] == currentUserId;

                                  return Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 5,
                                    ),
                                    child: Row(
                                      mainAxisAlignment: isMe
                                          ? MainAxisAlignment.end
                                          : MainAxisAlignment.start,
                                      children: [
                                        if (!isMe)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              right: 8,
                                            ),
                                            child: InkWell(
                                              onTap: _openRecipientProfile,
                                              customBorder:
                                                  const CircleBorder(),
                                              child: CircleAvatar(
                                                radius: 15,
                                                backgroundImage: widget
                                                        .recipientPhoto
                                                        .trim()
                                                        .isNotEmpty
                                                    ? NetworkImage(
                                                        widget.recipientPhoto)
                                                    : const AssetImage(
                                                            'assets/user_icon.png')
                                                        as ImageProvider,
                                              ),
                                            ),
                                          ),
                                        _buildMessageBubble(
                                          msg,
                                          isMe,
                                          isDark,
                                          iconColor,
                                          messages[index].id,
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              );
                            },
                          )
                        : Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.lock_person_outlined,
                                  size: 100,
                                  color: iconColor.withOpacity(0.5),
                                ),
                                const SizedBox(height: 20),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 40,
                                  ),
                                  child: Text(
                                    'Send Wepree to lock in with '
                                    '${widget.recipientHandle ?? widget.recipientName} '
                                    'and start chat.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 18,
                                      color: iconColor,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 30),
                                ElevatedButton(
                                  onPressed:
                                      _hasIWepreed ? null : _handleWepree,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: isDark
                                        ? ThemeProvider.peach
                                        : Colors.black,
                                    foregroundColor:
                                        isDark ? Colors.black : Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 40,
                                      vertical: 12,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(25),
                                    ),
                                  ),
                                  child: Text(
                                    _hasIWepreed
                                        ? 'WAITING FOR WEPREE BACK'
                                        : (_hasTheyWepreed
                                            ? 'WEPREE BACK'
                                            : 'WEPREE'),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
              ),

// Composer is available only after Wepree is mutual.
              if (_isMutual)
                _buildComposer(
                  context,
                  isDark,
                  iconColor,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
