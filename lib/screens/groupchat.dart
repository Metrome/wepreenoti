import 'dart:async';
import 'package:wepree_beta_3/services/message_reaction_notification_service.dart';
import 'package:wepree_beta_3/services/chat_read_receipt_service.dart';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/widgets/shared_post_card.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:wepree_beta_3/screens/chat_image_fullscreen_screen.dart';
import 'package:wepree_beta_3/screens/chat_image_preview_screen.dart';

import 'package:wepree_beta_3/model/polloption.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/groupaddpost.dart';
import 'package:wepree_beta_3/services/cloudflare_media_service.dart';
import 'package:wepree_beta_3/services/groupservice.dart';
import 'package:wepree_beta_3/services/group_posting_policy.dart';
import 'package:wepree_beta_3/services/group_poll_decision_service.dart';
import 'package:wepree_beta_3/services/voicerecorderservice.dart';
import 'package:wepree_beta_3/widgets/voice_recording_bar.dart';
import 'package:wepree_beta_3/widgets/pollnote.dart';
import 'groupprofilescreen.dart';
import 'profilescreen.dart';
import 'package:audioplayers/audioplayers.dart' hide Source;
import 'pollhistoryscreen.dart';

class GroupChatScreen extends StatefulWidget {
  final String groupId;
  final String userName;
  final String groupName;
  final String groupPic;
  final String groupType;
  final String groupCategory;

  const GroupChatScreen({
    super.key,
    required this.groupId,
    required this.groupName,
    required this.userName,
    required this.groupPic,
    required this.groupType,
    required this.groupCategory,
  });

  @override
  _GroupChatScreenState createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends State<GroupChatScreen> with WidgetsBindingObserver {
  late final ChatReadReceiptService _serverReadReceipt;
  final _groupService = GroupService();
  final _voiceService = VoiceRecorderService();
  final _audioPlayer = AudioPlayer();
  StreamSubscription<PlayerState>? _voiceStateSubscription;
  StreamSubscription<Duration>? _voicePositionSubscription;
  StreamSubscription<Duration>? _voiceDurationSubscription;
  String? _activeVoiceUrl;
  bool _voicePlaying = false;
  Duration _voicePosition = Duration.zero;
  final Map<String, Duration> _voiceDurations = {};
  final Set<String> _loadingVoiceDurations = {};

  late Stream<QuerySnapshot> _chatStream;

  final _ctrl = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  String get _groupDisplayName => widget.groupName.trim().isNotEmpty
      ? widget.groupName.trim() : 'Group';

  String? _uid;
  String? _currentUserProfilePic;
  String? _currentUserHandle;

// Reuse profile listeners instead of rebuilding a Firestore subscription
// for every message on every screen refresh.
  final Map<String, Stream<DocumentSnapshot<Map<String, dynamic>>>>
  _authorStreams = {};

  Stream<DocumentSnapshot<Map<String, dynamic>>> _authorStream(String uid) =>
      _authorStreams.putIfAbsent(
        uid,
            () =>
            FirebaseFirestore.instance.collection('users').doc(uid).snapshots(),
      );

  String _safeHandle(Object? raw) {
    final handle =
    (raw ?? '').toString().trim().replaceFirst(RegExp(r'^@+'), '');
// Never display an email as a public name.
    if (handle.isEmpty || handle.contains('@') || handle.contains(' ')) {
      return 'Member';
    }
    return '@$handle';
  }

  void _openUserProfile(String uid) {
    if (!mounted || uid.trim().isEmpty ||
        widget.groupType.trim().toLowerCase() == 'anonymous') return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ProfileScreen(userId: uid)),
    );
  }

  Widget _senderHandleText(
      String uid, {
        TextStyle? style,
      }) {
    if (widget.groupType.trim().toLowerCase() == 'anonymous') {
      return Text(_groupDisplayName, style: style);
    }
    if (uid.isEmpty) return Text('Member', style: style);
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _authorStream(uid),
      builder: (context, snapshot) {
        final data = snapshot.data?.data();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _openUserProfile(uid),
          child: Text(
            _safeHandle(data?['handle']),
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      },
    );
  }

  Future<String> _getCurrentHandle() async {
    if (widget.groupType.toLowerCase() == 'anonymous') {
      return _groupDisplayName;
    }
    if (_currentUserHandle != null && _currentUserHandle != 'Member') {
      return _currentUserHandle!;
    }
    final uid = _uid;
    if (uid == null) return 'Member';
    try {
      final userDoc =
      await FirebaseFirestore.instance.collection('users').doc(uid).get();
      final handle = _safeHandle(userDoc.data()?['handle']);
      _currentUserHandle = handle;
      return handle;
    } catch (error) {
      debugPrint('Unable to resolve group chat handle: $error');
      return 'Member';
    }
  }

  int _prevMessageCount = 0;

  bool _isUploading = false;
  bool _isRecording = false;
  bool _recordingBusy = false;
  DateTime? _recordingStartedAt;

  Map<String, dynamic>? _replyingTo;
  String? _editingMessageId;

  @override
  void initState() {
    super.initState();

    _uid = FirebaseAuth.instance.currentUser!.uid;
    _chatStream = _groupService.getGroupMessages(widget.groupId);
    WidgetsBinding.instance.addObserver(this);
    _serverReadReceipt = ChatReadReceiptService(kind: 'group', roomId: widget.groupId)..start();

    _voiceStateSubscription = _audioPlayer.onPlayerStateChanged.listen((state) {
      if (!mounted) return;
      setState(() {
        _voicePlaying = state == PlayerState.playing;
        if (state == PlayerState.completed) _voicePosition = Duration.zero;
      });
    });
    _voicePositionSubscription =
        _audioPlayer.onPositionChanged.listen((position) {
          if (mounted) setState(() => _voicePosition = position);
        });
    _voiceDurationSubscription =
        _audioPlayer.onDurationChanged.listen((duration) {
          final url = _activeVoiceUrl;
          if (mounted && url != null && duration > Duration.zero) {
            setState(() => _voiceDurations[url] = duration);
          }
        });
    _fetchCurrentUserProfilePic();
  }

  Future<void> _fetchCurrentUserProfilePic() async {
    final uid = _uid;
    if (uid == null) return;

    try {
      final doc =
      await FirebaseFirestore.instance.collection('users').doc(uid).get();
      final data = doc.data();
      final photo =
      (data?['profilePic'] ?? data?['photoURL'] ?? data?['photoUrl'] ?? '')
          .toString();

      if (!mounted) return;
      setState(() {
        _currentUserProfilePic = photo;
        _currentUserHandle = _safeHandle(data?['handle']);
      });
    } catch (e) {
      debugPrint('Could not load current user\'s profile picture: $e');
    }
  }

// Returns true only when the current member is allowed to perform the
// requested action. Admins are exempt from member timeouts/restrictions.
// The same checks should also be enforced in Firestore security rules.
  Future<bool> _canPerformGroupAction({bool isPost = false}) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;

    try {
      final groupSnap = await FirebaseFirestore.instance
          .collection('groups')
          .doc(widget.groupId)
          .get(isPost
          ? GetOptions(source: Source.server)
          : const GetOptions());

      if (!groupSnap.exists) {
        _showActionMessage('This group could not be found.');
        return false;
      }

      final group = groupSnap.data() ?? <String, dynamic>{};
      // Administrators are not exempt from the minimum membership rule.
      // Ordinary chat actions keep their existing behavior.
      if (isPost && !GroupPostingPolicy.hasEnoughMembersForContent(group)) {
        _showActionMessage(GroupPostingPolicy.minimumMembersMessage);
        return false;
      }
      final adminId = (group['adminId'] ?? group['admin'] ?? '').toString();
      final rawAdminIds = group['adminIds'];
      final adminIds = rawAdminIds is List
          ? rawAdminIds.map((e) => e.toString()).toSet()
          : <String>{};
      final isAdmin = uid == adminId || adminIds.contains(uid);

      if (isAdmin) return true;

      final timeouts = group['messageTimeouts'];
      if (timeouts is Map && timeouts[uid] is Timestamp) {
        final expiresAt = (timeouts[uid] as Timestamp).toDate();
        if (expiresAt.isAfter(DateTime.now())) {
          final remaining = expiresAt.difference(DateTime.now());
          final minutes = remaining.inMinutes;
          final seconds = remaining.inSeconds % 60;
          _showActionMessage(
            'You are timed out from messaging for '
                '${minutes > 0 ? '$minutes min ' : ''}$seconds sec.',
          );
          return false;
        }
      }

      if (isPost) {
        final restricted = group['postingRestrictedMembers'];
        if (restricted is List &&
            restricted.map((e) => e.toString()).contains(uid)) {
          _showActionMessage(
            'An admin has restricted you from posting in this group.',
          );
          return false;
        }
      }

      return true;
    } catch (e) {
      debugPrint('Could not verify group permissions: $e');
      _showActionMessage('Could not verify your group permissions. Try again.');
      return false;
    }
  }

  void _showActionMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _serverReadReceipt.start();
    } else {
      _serverReadReceipt.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _serverReadReceipt.dispose();
    _ctrl.dispose();
    _scrollController.dispose();
    _voiceStateSubscription?.cancel();
    _voicePositionSubscription?.cancel();
    _voiceDurationSubscription?.cancel();
    _audioPlayer.dispose();
    _voiceService.dispose();

    super.dispose();
  }

// ---------------------------------------------------------------------------
// SAFE BOTTOM SHEET
// ---------------------------------------------------------------------------

  void _showSafeBottomSheet({
    required WidgetBuilder builder,
    bool isScrollControlled = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      isScrollControlled: isScrollControlled,
      useSafeArea: true,
      backgroundColor: isDark ? const Color(0xFF181818) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          left: false,
          right: false,
          bottom: true,
          child: builder(sheetContext),
        );
      },
    );
  }

// ---------------------------------------------------------------------------
// SEND MESSAGE
// ---------------------------------------------------------------------------

// Push delivery is separate from message saving. A Render failure must
// never cause the user to lose an already saved chat message or poll.
  Future<void> _notifyGroupEvent(String messageId) async {
// Firestore serverTimestamp may take a moment to become readable on
// Render. Retry transient errors without ever re-sending the message.
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final token = await FirebaseAuth.instance.currentUser?.getIdToken();
        if (token == null || token.isEmpty) return;
        final response = await http
            .post(
          Uri.parse(
              'https://wepreenoti.onrender.com/send-group-notification'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(
              {'groupId': widget.groupId, 'messageId': messageId}),
        )
            .timeout(const Duration(seconds: 15));
        if (response.statusCode >= 200 && response.statusCode < 300) return;
        debugPrint(
            'GROUP NOTIFY HTTP ${response.statusCode}: ${response.body}');
        if (response.statusCode != 429 &&
            response.statusCode < 500 &&
            !(response.statusCode == 400 &&
                response.body.contains('timestamp'))) {
          return;
        }
      } catch (error) {
        debugPrint('GROUP NOTIFY attempt ${attempt + 1} failed: $error');
      }
      if (attempt < 2) {
        await Future<void>.delayed(Duration(seconds: 2 * (attempt + 1)));
      }
    }
  }

  Future<void> _send({
    String? text,
    String? imageUrl,
    String? voiceUrl,
    int? voiceDurationSeconds,
  }) async {
    final msgText = text ?? _ctrl.text.trim();

    if (msgText.isEmpty &&
        imageUrl == null &&
        voiceUrl == null) {
      return;
    }

    if (!await _canPerformGroupAction()) return;

    if (_editingMessageId != null) {
      await _groupService.editMessage(
        widget.groupId,
        _editingMessageId!,
        msgText,
      );

      if (!mounted) return;

      setState(() {
        _editingMessageId = null;
        _ctrl.clear();
      });

      return;
    }

    final senderHandle = await _getCurrentHandle();
    if (!mounted) return;

    try {
      final groupRef =
      FirebaseFirestore.instance.collection('groups').doc(widget.groupId);
      final message = <String, dynamic>{
        'message': msgText,
        'sender': senderHandle,
        'senderId': _uid,
        'timestamp': FieldValue.serverTimestamp(),
        'type': imageUrl != null
            ? 'image'
            : voiceUrl != null
            ? 'voice'
            : 'text',
        'imageUrl': imageUrl,
        'voiceUrl': voiceUrl,
        if (voiceDurationSeconds != null)
          'voiceDurationSeconds': voiceDurationSeconds,
        'groupId': widget.groupId,
        'groupName': widget.groupName,
        'senderName': widget.groupType.toLowerCase() == 'anonymous' ? senderHandle : senderHandle,
        'senderHandle': widget.groupType.toLowerCase() == 'anonymous' ? '' : senderHandle,
        'anonymousAlias': widget.groupType.toLowerCase() == 'anonymous' ? senderHandle : null,
        'senderPic': widget.groupType.toLowerCase() == 'anonymous' ? '' : (_currentUserProfilePic ?? ''),
        if (_replyingTo != null) 'replyTo': _replyingTo,
      };
// Preserve the original GroupService message schema and parent preview.
      final doc = await groupRef.collection('messages').add(message);
      final preview = imageUrl != null
          ? '📷 Image'
          : voiceUrl != null
          ? 'Voice message'
          : msgText;
      try {
        await groupRef.update({
          'lastMessage': preview,
          'lastMessageTime': FieldValue.serverTimestamp(),
        });
      } catch (e) {
// Group list also watches the actual messages subcollection.
        debugPrint('Could not update group preview: $e');
      }
// Do not wait for Render to clear the message input.
      unawaited(_notifyGroupEvent(doc.id));
    } catch (e) {
      debugPrint('Group message send failed: $e');
      _showActionMessage('Unable to send message. Please try again.');
      return;
    }

    if (text == null) {
      _ctrl.clear();

      if (!mounted) return;

      setState(() {
        _replyingTo = null;
      });
    }
  }

// ---------------------------------------------------------------------------
// VOICE RECORDING
// ---------------------------------------------------------------------------

  Future<void> _startVoiceRecording() async {
    if (_isRecording || _recordingBusy || _isUploading) return;
    try {
      final success = await _voiceService.startRecording();
      if (!mounted) return;
      if (!success) {
        _showActionMessage('Microphone permission denied');
        return;
      }
      setState(() {
        _isRecording = true;
        _recordingStartedAt = DateTime.now();
      });
    } catch (error) {
      debugPrint('Could not start voice recording: $error');
      _showActionMessage('Unable to start recording.');
    }
  }

  Future<void> _finishVoiceRecording({required bool send}) async {
    if (!_isRecording || _recordingBusy) return;
    setState(() => _recordingBusy = true);
    final startedAt = _recordingStartedAt;
    String? path;
    try {
      path = await _voiceService.stopRecording();
      final recordedSeconds = startedAt == null
          ? null
          : DateTime.now().difference(startedAt).inSeconds;
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _recordingStartedAt = null;
      });
      if (!send || path == null) return;
// Check group restrictions before uploading the recording.
      if (!await _canPerformGroupAction()) return;
      if (!mounted) return;
      setState(() => _isUploading = true);
      final url = await CloudflareMediaService.uploadUrl(
        File(path),
        category: 'groups',
      );
      if (!mounted) return;
      await _send(
        voiceUrl: url,
        voiceDurationSeconds: recordedSeconds,
      );
    } catch (error) {
      debugPrint('Voice recording failed: $error');
      _showActionMessage(send
          ? 'Could not send voice note. Please try again.'
          : 'Could not cancel recording.');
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

  String _formatVoiceDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds.remainder(60);
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  Future<void> _loadVoiceDuration(String url) async {
    if (_voiceDurations.containsKey(url) || !_loadingVoiceDurations.add(url)) {
      return;
    }
    final player = AudioPlayer();
    try {
      await player.setSource(UrlSource(url));
      Duration? duration = await player.getDuration();
      for (var i = 0; i < 4 && duration == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        duration = await player.getDuration();
      }
      if (mounted && duration != null && duration > Duration.zero) {
        setState(() => _voiceDurations[url] = duration!);
      }
    } catch (error) {
      debugPrint('Unable to load voice duration: $error');
    } finally {
      _loadingVoiceDurations.remove(url);
      await player.dispose();
    }
  }

  Future<void> _toggleVoiceMessage(String url) async {
    try {
      if (_activeVoiceUrl == url) {
        if (_voicePlaying) {
          await _audioPlayer.pause();
        } else {
          final duration = _voiceDurations[url];
          if (duration != null &&
              duration > Duration.zero &&
              _voicePosition >= duration) {
            await _audioPlayer.seek(Duration.zero);
          }
          await _audioPlayer.resume();
        }
        return;
      }
      await _audioPlayer.stop();
      if (!mounted) return;
      setState(() {
        _activeVoiceUrl = url;
        _voicePosition = Duration.zero;
        _voicePlaying = false;
      });
      await _audioPlayer.setSource(UrlSource(url));
      final duration = await _audioPlayer.getDuration();
      if (mounted && duration != null && duration > Duration.zero) {
        setState(() => _voiceDurations[url] = duration);
      }
      await _audioPlayer.resume();
    } catch (error) {
      debugPrint('Voice playback error: $error');
      _showActionMessage('Unable to play this voice message.');
    }
  }

  Widget _buildVoiceMessage(Map<String, dynamic> message, Color color) {
    final url = (message['voiceUrl'] ?? '').toString();
    final saved = message['voiceDurationSeconds'];
    final savedDuration = saved is num && saved > 0
        ? Duration(seconds: saved.toInt())
        : Duration.zero;
    if (!_voiceDurations.containsKey(url)) {
      if (savedDuration > Duration.zero) {
        _voiceDurations[url] = savedDuration;
      } else {
// Loading audio metadata does not start playback.
        _loadVoiceDuration(url);
      }
    }
    final total = _voiceDurations[url] ?? savedDuration;
    final active = _activeVoiceUrl == url;
    final playing = active && _voicePlaying;
    final elapsed = active ? _voicePosition : Duration.zero;
    final progress = total.inMilliseconds > 0
        ? (elapsed.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return SizedBox(
      width: 225,
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: color.withOpacity(0.13),
              shape: BoxShape.circle,
            ),
            child: IconButton(
              padding: EdgeInsets.zero,
              tooltip: playing ? 'Pause voice message' : 'Play voice message',
              icon: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: color,
                  size: 27),
              onPressed: () => _toggleVoiceMessage(url),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Voice Message',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: color)),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    minHeight: 4,
                    value: progress,
                    backgroundColor: color.withOpacity(0.18),
                    valueColor: AlwaysStoppedAnimation<Color>(color),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  total > Duration.zero
                      ? '${_formatVoiceDuration(elapsed)} / ${_formatVoiceDuration(total)}'
                      : 'Loading duration…',
                  style:
                  TextStyle(fontSize: 11, color: color.withOpacity(0.72)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

// ---------------------------------------------------------------------------
// MESSAGE OPTIONS
// ---------------------------------------------------------------------------

  void _showOptions(
      Map<String, dynamic> m,
      String msgId,
      bool fromMe,
      ) {
    final isText = m['type'] == null || m['type'] == 'text';

    _showSafeBottomSheet(
      builder: (context) {
        return Column(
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
                    onTap: () async {
                      Navigator.pop(context);
                      try {
                        await MessageReactionNotificationService.react(
                          kind: 'group',
                          roomId: widget.groupId,
                          messageId: msgId,
                          emoji: emoji,
                        );
                      } catch (error) {
                        debugPrint('Group message reaction failed: $error');
                      }
                    },
                    child: Text(
                      emoji,
                      style: const TextStyle(
                        fontSize: 24,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            const Divider(),
            if (fromMe && isText)
              ListTile(
                leading: const Icon(Icons.edit),
                title: const Text("Edit"),
                onTap: () {
                  Navigator.pop(context);

                  setState(() {
                    _editingMessageId = msgId;
                    _ctrl.text = m['message'] ?? '';
                  });
                },
              ),
            ListTile(
              leading: const Icon(Icons.reply),
              title: const Text("Reply"),
              onTap: () {
                Navigator.pop(context);

                setState(() {
                  _replyingTo = {
                    'messageId': msgId,
                    'message': m['message'],
                    'senderId': m['senderId'],
                    'senderName': m['senderName'] ?? m['sender'],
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
                fromMe ? "Delete for everyone" : "Delete for me",
                style: const TextStyle(
                  color: Colors.red,
                ),
              ),
              onTap: () {
                Navigator.pop(context);

                if (fromMe) {
                  _groupService.deleteMessage(
                    widget.groupId,
                    msgId,
                  );
                } else {
                  _groupService.hideMessageForMe(
                    widget.groupId,
                    msgId,
                    _uid!,
                  );
                }
              },
            ),
            const SizedBox(height: 4),
          ],
        );
      },
    );
  }

// ---------------------------------------------------------------------------
// PICK IMAGE
// ---------------------------------------------------------------------------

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

      if (!await _canPerformGroupAction() || !mounted) return;
      setState(() => _isUploading = true);
      final url = await CloudflareMediaService.uploadUrl(
        File(cropped.path),
        category: 'groups',
      );
      if (!mounted) return;
      await _send(imageUrl: url);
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

// ---------------------------------------------------------------------------
// SEND POLL
// ---------------------------------------------------------------------------

  Future<void> _sendPoll() async {
    if (!await _canPerformGroupAction(isPost: true)) return;

    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    final group = await FirebaseFirestore.instance
        .collection('groups').doc(widget.groupId).get();
    final anonymous = (group.data()?['type'] ?? widget.groupType)
        .toString().trim().toLowerCase() == 'anonymous';
    final senderHandle = anonymous ? _groupDisplayName : await _getCurrentHandle();
    if (!mounted) return;

    final pollData = <String, dynamic>{
      'type': 'poll',
      'question': 'Approve this post?',
      'options': [
        {'id': 'yes', 'text': 'Yes'},
        {'id': 'no', 'text': 'No'},
      ],
      'votes': <String, dynamic>{},
      'uploaded': false,
      'previewText': 'Group Message Poll',
      'senderId': uid,
      'sender': senderHandle,
      'senderName': senderHandle,
      'senderHandle': anonymous ? '' : senderHandle,
// _buildMessageRow uses senderPic to render the sender avatar beside
// the poll, just as it does for ordinary group messages.
      'senderPic': anonymous ? '' : (_currentUserProfilePic ?? ''),
      'anonymousAlias': anonymous ? _groupDisplayName : null,
      'isAnonymousPoll': anonymous,
      'groupName': _groupDisplayName,
      'groupId': widget.groupId,
      'timestamp': FieldValue.serverTimestamp(),
      'expiresAt': Timestamp.fromDate(
        DateTime.now().add(const Duration(minutes: 30)),
      ),
    };

    try {
      final db = FirebaseFirestore.instance;
      final groupRef = db.collection('groups').doc(widget.groupId);
      final pollDoc = groupRef.collection('messages').doc();
      await db.runTransaction<void>((transaction) async {
        final latestGroup = await transaction.get(groupRef);
        if (!latestGroup.exists) {
          throw StateError('This group could not be found.');
        }
        GroupPostingPolicy.requireMinimumMembersForContent(
          latestGroup.data() ?? <String, dynamic>{},
        );
        transaction.set(pollDoc, pollData);
      });
      unawaited(_notifyGroupEvent(pollDoc.id));
    } on GroupMinimumMembersException {
      _showActionMessage(GroupPostingPolicy.minimumMembersMessage);
    } catch (e) {
      debugPrint('Could not send group poll: $e');
      _showActionMessage('Could not send the poll. Please try again.');
    }
  }

// ---------------------------------------------------------------------------
// ADD POST OPTIONS
// ---------------------------------------------------------------------------

  Future<void> _showAddPostOptions() async {
    if (!await _canPerformGroupAction(isPost: true)) return;

    if (!mounted) return;
    _showSafeBottomSheet(
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.image),
            title: const Text("Image Post"),
            onTap: () async {
              Navigator.pop(context);

              await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => GroupAddPost(
                    postType: 'Posts',
                    targetGroupId: widget.groupId,
                  ),
                ),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.loop),
            title: const Text("Loop Video"),
            onTap: () async {
              Navigator.pop(context);

              await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => GroupAddPost(
                    postType: 'Loops',
                    targetGroupId: widget.groupId,
                  ),
                ),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.format_quote),
            title: const Text("Quote Post"),
            onTap: () async {
              Navigator.pop(context);

              await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => GroupAddPost(
                    postType: 'Quotes',
                    targetGroupId: widget.groupId,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

// ---------------------------------------------------------------------------
// CHECK AND UPLOAD POLL
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// BUILD
// ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext ctx) {
    final isDark = Theme.of(ctx).brightness == Brightness.dark;

    final gradient = isDark ? null : ThemeProvider.lightGradient;

    final iconColor = isDark ? ThemeProvider.peach : Colors.black;

    return Container(
      decoration: BoxDecoration(
        gradient: gradient,
        color: isDark ? Colors.black : null,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,

// -------------------------------------------------------------------
// APP BAR
// -------------------------------------------------------------------

        appBar: AppBar(
          titleSpacing: 0,
          title: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                Navigator.push(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) => GroupProfileScreen(
                      groupId: widget.groupId,
                    ),
                  ),
                );
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundImage: widget.groupPic.isNotEmpty
                          ? NetworkImage(widget.groupPic)
                          : null,
                      backgroundColor: Colors.white24,
                      child: widget.groupPic.isEmpty
                          ? Icon(Icons.groups, color: iconColor)
                          : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.groupName,
                        style: TextStyle(fontSize: 16, color: iconColor),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          backgroundColor: Colors.transparent,
          elevation: 0,
        ),

// -------------------------------------------------------------------
// BODY
// -------------------------------------------------------------------

        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (_isUploading)
                const LinearProgressIndicator(
                  color: ThemeProvider.peach,
                ),

// ---------------------------------------------------------------
// REPLYING BAR
// ---------------------------------------------------------------

              if (_replyingTo != null)
                Container(
                  padding: const EdgeInsets.all(8),
                  color: isDark ? Colors.grey[900] : Colors.grey[200],
                  child: Row(
                    children: [
                      const Icon(
                        Icons.reply,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Row(
                          children: [
                            Text(
                              'Replying to ',
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? Colors.white : Colors.black,
                              ),
                            ),
                            Flexible(
                              child: _senderHandleText(
                                (_replyingTo!['senderId'] ?? '').toString(),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : Colors.black,
                                ),
                              ),
                            ),
                            Flexible(
                              child: Text(
                                ": ${_replyingTo!['message'] ?? '[Media]'}",
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isDark ? Colors.white : Colors.black,
                                ),
                              ),
                            ),
                          ],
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
                            _replyingTo = null;
                          });
                        },
                      ),
                    ],
                  ),
                ),

// ---------------------------------------------------------------
// EDITING BAR
// ---------------------------------------------------------------

              if (_editingMessageId != null)
                Container(
                  padding: const EdgeInsets.all(8),
                  color: isDark ? Colors.grey[900] : Colors.grey[200],
                  child: Row(
                    children: [
                      const Icon(
                        Icons.edit,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          "Editing message",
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
                            _ctrl.clear();
                          });
                        },
                      ),
                    ],
                  ),
                ),

// ---------------------------------------------------------------
// MESSAGES
// ---------------------------------------------------------------

              Expanded(
                child: Stack(
                  children: [
                    StreamBuilder<QuerySnapshot>(
                      stream: _chatStream,
                      builder: (ctx, snap) {
                        if (!snap.hasData) {
                          return Center(
                            child: CircularProgressIndicator(
                              color: iconColor,
                            ),
                          );
                        }

                        final docs = snap.data!.docs.where(
                              (doc) {
                            final m = doc.data() as Map<String, dynamic>;

                            final hiddenBy = List<String>.from(
                              m['hiddenBy'] ?? [],
                            );

                            return !hiddenBy.contains(
                              _uid,
                            );
                          },
                        ).toList();

                        return ListView.builder(
                          controller: _scrollController,
                          reverse: true,
                          padding: const EdgeInsets.all(10),
                          itemCount: docs.length,
                          itemBuilder: (ctx, i) {
                            final m = docs[i].data() as Map<String, dynamic>;

                            final fromMe = m['senderId'] == _uid;

                            return _buildMessageRow(
                              m,
                              fromMe,
                              isDark,
                              iconColor,
                              docs[i].id,
                            );
                          },
                        );
                      },
                    ),
                    Positioned(
                      top: 8,
                      right: 12,
                      child: Material(
                        color: isDark ? const Color(0xFF303030) : Colors.white,
                        elevation: 2,
                        shape: const CircleBorder(),
                        child: IconButton(
                          tooltip: 'Poll history',
                          icon: Icon(Icons.poll_rounded, color: iconColor),
                          onPressed: () {
                            Navigator.push(
                              ctx,
                              MaterialPageRoute(
                                builder: (_) => PollHistoryScreen(
                                  groupId: widget.groupId,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),

// ---------------------------------------------------------------
// MESSAGE INPUT
// ---------------------------------------------------------------

              Padding(
                padding: const EdgeInsets.all(8.0),
                child: Row(
                  children: [
// ADD BUTTON
                    if (!_isRecording)
                      IconButton(
                        icon: Icon(
                          Icons.add_circle_outline,
                          color: iconColor,
                        ),
                        onPressed: () {
                          _showSafeBottomSheet(
                            builder: (context) => Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ListTile(
                                  leading: const Icon(
                                    Icons.image,
                                  ),
                                  title: const Text(
                                    "Image",
                                  ),
                                  onTap: () {
                                    Navigator.pop(context);
                                    _pickImage();
                                  },
                                ),

                                ListTile(
                                  leading: const Icon(
                                    Icons.mic,
                                  ),
                                  title: const Text(
                                    "Voice Message",
                                  ),
                                  onTap: () {
                                    Navigator.pop(context);
                                    _startVoiceRecording();
                                  },
                                ),
                                const SizedBox(
                                  height: 4,
                                ),
                              ],
                            ),
                          );
                        },
                      ),

// RECORDING UI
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
// LINK / POST BUTTON
                      IconButton(
                        icon: Icon(
                          Icons.link,
                          color: iconColor,
                        ),
                        onPressed: _showAddPostOptions,
                      ),

// TEXT FIELD
                    if (!_isRecording)
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: isDark ? Colors.grey[850] : Colors.white,
                            borderRadius: BorderRadius.circular(
                              25,
                            ),
                          ),
                          child: TextField(
                            controller: _ctrl,
                            style: TextStyle(
                              color: isDark ? Colors.white : Colors.black,
                            ),
                            decoration: const InputDecoration(
                              hintText: 'Message...',
                              border: InputBorder.none,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 15,
                              ),
                            ),
                          ),
                        ),
                      ),

// SEND BUTTON
                    if (!_isRecording)
                      IconButton(
                        icon: Icon(
                          Icons.send,
                          color: iconColor,
                        ),
                        onPressed: () => _send(),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

// ---------------------------------------------------------------------------
// DRAWER ITEM
// ---------------------------------------------------------------------------

  Widget _drawerItem({
    required BuildContext context,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 10,
            ),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withOpacity(0.07)
                        : ThemeProvider.peach.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(
                      14,
                    ),
                  ),
                  child: Icon(
                    icon,
                    color: isDark ? Colors.white : Colors.black87,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 21,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

// ---------------------------------------------------------------------------
// MESSAGE ROW
// ---------------------------------------------------------------------------

  Widget _buildMessageRow(
      Map<String, dynamic> m,
      bool fromMe,
      bool isDark,
      Color iconColor,
      String msgId,
      ) {
// Message colors stay readable in both light and dark themes.
    final outgoingBubbleColor = ThemeProvider.peach;
    final incomingBubbleColor =
    isDark ? const Color(0xFF303030) : const Color(0xFFECECEC);
    final outgoingTextColor = outgoingBubbleColor.computeLuminance() > 0.5
        ? Colors.black
        : Colors.white;
    final incomingTextColor = isDark ? Colors.white : Colors.black;
    final messageTextColor = fromMe ? outgoingTextColor : incomingTextColor;

    final type = m['type'] ?? 'text';

    final pic = (m['senderPic'] ?? '').toString();

    final isAnonymous = widget.groupType.trim().toLowerCase() == 'anonymous' ||
        (type == 'poll' && (m['isAnonymousPoll'] == true ||
            (m['contentData'] is Map &&
                (m['contentData']['groupType'] ?? '').toString().trim().toLowerCase() == 'anonymous')));
    final anonymousPoll = isAnonymous && type == 'poll';

    final senderId = (m['senderId'] ?? '').toString();
    final avatarImage = CircleAvatar(
      radius: 15,
      backgroundImage: isAnonymous
          ? null
          : (pic.trim().isNotEmpty
          ? NetworkImage(pic.trim())
          : const AssetImage('assets/user_icon.png')) as ImageProvider?,
      child: isAnonymous ? const Icon(Icons.person, size: 15) : null,
    );
    final Widget avatar = isAnonymous || senderId.trim().isEmpty
        ? avatarImage
        : GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openUserProfile(senderId),
      child: avatarImage,
    );

    Widget content;

    final reactions = m['reactions'] as Map<String, dynamic>? ?? {};

    if (type == 'poll') {
      content = _buildPoll(
        m,
        msgId,
      );
    } else {
      content = GestureDetector(
        onLongPress: () {
          _showOptions(
            m,
            msgId,
            fromMe,
          );
        },
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: fromMe ? outgoingBubbleColor : incomingBubbleColor,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Column(
            crossAxisAlignment:
            fromMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              if (!fromMe)
                isAnonymous
                    ? Text(_groupDisplayName,
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: ThemeProvider.peach))
                    : _senderHandleText(
                  (m['senderId'] ?? '').toString(),
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: ThemeProvider.peach,
                  ),
                ),
              if (m['replyTo'] != null)
                Container(
                  padding: const EdgeInsets.all(4),
                  margin: const EdgeInsets.only(
                    bottom: 4,
                  ),
                  decoration: BoxDecoration(
                    color: fromMe
                        ? outgoingTextColor.withOpacity(0.12)
                        : incomingTextColor.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(
                      5,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: _senderHandleText(
                          isAnonymous
                              ? ''
                              : (m['replyTo']['senderId'] ?? '').toString(),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: messageTextColor.withOpacity(0.85),
                          ),
                        ),
                      ),
                      Flexible(
                        child: Text(
                          ": ${m['replyTo']['message'] ?? '[Media]'}",
                          style: TextStyle(
                            fontSize: 10,
                            fontStyle: FontStyle.italic,
                            color: messageTextColor.withOpacity(0.85),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              if (m['sharedPost'] is Map)
                SharedPostCard(
                    post: Map<String, dynamic>.from(m['sharedPost'] as Map)),
              if (m['stickerUrl'] != null)
                Image.network(
                  m['stickerUrl'],
                  width: 80,
                  height: 80,
                ),
              if ((m['imageUrl'] ?? '').toString().isNotEmpty)
                ChatMessageImage(
                  imageUrl: m['imageUrl'].toString(),
                ),
              if (m['voiceUrl'] != null)
                _buildVoiceMessage(m, messageTextColor),
              if (m['message'] != null && m['message'].toString().isNotEmpty)
                Text(
                  m['message'],
                  style: TextStyle(
                    color: messageTextColor,
                  ),
                ),
              if (m['isEdited'] == true)
                Text(
                  "(edited)",
                  style: TextStyle(
                    fontSize: 8,
                    fontStyle: FontStyle.italic,
                    color: messageTextColor.withOpacity(0.65),
                  ),
                ),
              if (reactions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(
                    top: 4,
                  ),
                  child: Wrap(
                    spacing: 4,
                    children: reactions.values.map(
                          (emojiOrUrl) {
                        if (emojiOrUrl.toString().startsWith(
                          'http',
                        )) {
                          return Image.network(
                            emojiOrUrl,
                            width: 16,
                            height: 16,
                          );
                        }

                        return Text(
                          emojiOrUrl,
                          style: const TextStyle(
                            fontSize: 12,
                          ),
                        );
                      },
                    ).toList(),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(
        vertical: 4,
      ),
      child: Row(
        mainAxisAlignment:
        anonymousPoll ? MainAxisAlignment.center :
        (fromMe ? MainAxisAlignment.end : MainAxisAlignment.start),
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!anonymousPoll && !fromMe) avatar,
          const SizedBox(width: 8),
          Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.7,
            ),
            child: content,
          ),
          const SizedBox(width: 8),
          if (!anonymousPoll && fromMe) avatar,
        ],
      ),
    );
  }

// ---------------------------------------------------------------------------
// POLL
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// POLL
// ---------------------------------------------------------------------------

  Widget _buildPoll(
      Map<String, dynamic> m,
      String msgId,
      ) {
    final optionsData = m['options'] as List<dynamic>? ?? [];

    final votesMap = m['votes'] as Map<String, dynamic>? ?? {};

    final List<PollOption> options = optionsData.map((o) {
      final map = Map<String, dynamic>.from(o as Map);

      final votesCount = votesMap.values.where((v) => v == map['id']).length;

      return PollOption(
        id: map['id'],
        text: map['text'],
        votes: votesCount,
      );
    }).toList();

    final anonymous = widget.groupType.trim().toLowerCase() == 'anonymous' ||
        m['isAnonymousPoll'] == true ||
        (m['contentData'] is Map &&
            (m['contentData']['groupType'] ?? '').toString().trim().toLowerCase() == 'anonymous');
    var contentData = m['contentData'] is Map
        ? Map<String, dynamic>.from(m['contentData'] as Map) : null;
    if (anonymous && contentData != null) {
// Pass only public preview fields to the poll widget. Never pass the
// author's UID, profile fields or arbitrary nested author metadata.
      final original = contentData;
      contentData = <String, dynamic>{
        for (final key in ['type', 'title', 'description', 'text', 'imageUrl',
          'videoUrl', 'mediaUrls', 'groupId', 'groupPic', 'groupCategory',
          'timestamp', 'expiresAt', 'commentCount'])
          if (original.containsKey(key)) key: original[key],
        'user': _groupDisplayName,
        'userName': _groupDisplayName,
        'senderName': _groupDisplayName,
        'groupName': _groupDisplayName,
        'groupType': 'anonymous',
        'showHandle': false,
        'userHandle': '',
        'senderHandle': '',
        'senderPic': '',
        'profilePic': '',
        'userId': '',
        'senderId': '',
      };
    }
    return PollMessage(
      groupId: widget.groupId,
      pollId: msgId,
      question: m['question'] ?? 'Approve this post?',
      options: options,
      votesMap: Map<String, String>.from(votesMap),
      userId: _uid!,
      userName: anonymous ? _groupDisplayName : 'Member',
      uploaded: m['uploaded'],
      status: m['status']?.toString(),

      contentData: contentData,

      expiresAt: m['expiresAt'] as Timestamp?,
      showResultsInitially: true,

// NEW: pass the actual published post's reference to PollMessage.
      publishedPostId: m['publishedPostId'] as String?,
      publishedCollection: m['publishedCollection'] as String?,

      onVote: (selected) async {
        if (selected.isNotEmpty) {
          await GroupPollDecisionService()
              .castVote(widget.groupId, msgId, selected.first);
        }
      },
    );
  }
}
