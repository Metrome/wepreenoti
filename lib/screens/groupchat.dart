import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';
import 'package:wepree_beta_3/model/polloption.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/callscreen.dart';
import 'package:wepree_beta_3/screens/groupaddpost.dart';
import 'package:wepree_beta_3/services/callservice.dart';
import 'package:wepree_beta_3/services/cloudinary_uploader.dart';
import 'package:wepree_beta_3/services/groupservice.dart';
import 'package:wepree_beta_3/services/voicerecorderservice.dart';
import 'package:wepree_beta_3/widgets/pollnote.dart';
import 'groupprofilescreen.dart';
import 'package:audioplayers/audioplayers.dart';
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

class _GroupChatScreenState extends State<GroupChatScreen> {
  final _groupService = GroupService();
  final _callService = CallService();
  final _voiceService = VoiceRecorderService();
  final _audioPlayer = AudioPlayer();

  late Stream<QuerySnapshot> _chatStream;

  final _ctrl = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  String? _uid;
  String? _currentUserProfilePic;

  int _prevMessageCount = 0;

  bool _isUploading = false;
  bool _isRecording = false;

  Map<String, dynamic>? _replyingTo;
  String? _editingMessageId;

  @override
  void initState() {
    super.initState();

    _uid = FirebaseAuth.instance.currentUser!.uid;
    _chatStream = _groupService.getGroupMessages(widget.groupId);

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
          .get();

      if (!groupSnap.exists) {
        _showActionMessage('This group could not be found.');
        return false;
      }

      final group = groupSnap.data() ?? <String, dynamic>{};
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
  void dispose() {
    _ctrl.dispose();
    _scrollController.dispose();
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

  Future<void> _send({
    String? text,
    String? imageUrl,
    String? voiceUrl,
    String? stickerUrl,
  }) async {
    final msgText = text ?? _ctrl.text.trim();

    if (msgText.isEmpty &&
        imageUrl == null &&
        voiceUrl == null &&
        stickerUrl == null) {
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

    _groupService.sendMessage(
      widget.groupId,
      msgText,
      widget.userName,
      extraData: {
        'type': imageUrl != null
            ? 'image'
            : (stickerUrl != null
                ? 'sticker'
                : (voiceUrl != null ? 'voice' : 'text')),
        'imageUrl': imageUrl,
        'stickerUrl': stickerUrl,
        'voiceUrl': voiceUrl,
        'groupId': widget.groupId,
        'groupName': widget.groupName,
        'senderId': _uid,
        'senderName': widget.userName,
        'senderPic': _currentUserProfilePic ?? '',
        if (_replyingTo != null) 'replyTo': _replyingTo,
      },
    );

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
    final success = await _voiceService.startRecording();

    if (success) {
      if (!mounted) return;

      setState(() {
        _isRecording = true;
      });
    } else {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Microphone permission denied"),
        ),
      );
    }
  }

  Future<void> _stopVoiceRecording() async {
    final path = await _voiceService.stopRecording();

    if (!mounted) return;

    setState(() {
      _isRecording = false;
    });

    if (path != null) {
      setState(() {
        _isUploading = true;
      });

      final bytes = await File(path).readAsBytes();

      final url = await CloudinaryUploader.uploadMedia(
        bytes,
        'auto',
      );

      if (!mounted) return;

      setState(() {
        _isUploading = false;
      });

      if (url != null) {
        _send(
          voiceUrl: url,
        );
      }
    }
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
                    onTap: () {
                      _groupService.reactToMessage(
                        widget.groupId,
                        msgId,
                        _uid!,
                        emoji,
                      );

                      Navigator.pop(context);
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
                    'senderName': m['senderName'] ?? m['sender'],
                    'type': m['type'],
                  };
                });
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.emoji_emotions,
              ),
              title: const Text(
                "React with Sticker",
              ),
              onTap: () {
                Navigator.pop(context);

                _showStickerReactionPicker(
                  msgId,
                );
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
    final picker = ImagePicker();

    final pickedFile = await picker.pickImage(
      source: ImageSource.gallery,
    );

    if (pickedFile != null) {
      setState(() {
        _isUploading = true;
      });

      final bytes = await File(pickedFile.path).readAsBytes();

      final url = await CloudinaryUploader.uploadMedia(
        bytes,
        'image',
      );

      if (!mounted) return;

      setState(() {
        _isUploading = false;
      });

      if (url != null) {
        _send(
          imageUrl: url,
        );
      }
    }
  }

// ---------------------------------------------------------------------------
// STICKER PICKER
// ---------------------------------------------------------------------------

  void _showStickerPicker() {
    _showSafeBottomSheet(
      builder: (context) {
        final stickers = [
          'https://res.cloudinary.com/dgawxp9ce/image/upload/v1/stickers/happy.png',
          'https://res.cloudinary.com/dgawxp9ce/image/upload/v1/stickers/cool.png',
          'https://res.cloudinary.com/dgawxp9ce/image/upload/v1/stickers/love.png',
          'https://res.cloudinary.com/dgawxp9ce/image/upload/v1/stickers/wow.png',
        ];

        return SizedBox(
          height: 250,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: GridView.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
              ),
              itemCount: stickers.length,
              itemBuilder: (context, index) {
                return GestureDetector(
                  onTap: () {
                    _send(
                      stickerUrl: stickers[index],
                    );

                    Navigator.pop(context);
                  },
                  child: Image.network(
                    stickers[index],
                    width: 50,
                    height: 50,
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

// ---------------------------------------------------------------------------
// STICKER REACTION PICKER
// ---------------------------------------------------------------------------

  void _showStickerReactionPicker(String msgId) {
    _showSafeBottomSheet(
      builder: (context) {
        final stickers = [
          'https://res.cloudinary.com/dgawxp9ce/image/upload/v1/stickers/happy.png',
          'https://res.cloudinary.com/dgawxp9ce/image/upload/v1/stickers/cool.png',
          'https://res.cloudinary.com/dgawxp9ce/image/upload/v1/stickers/love.png',
          'https://res.cloudinary.com/dgawxp9ce/image/upload/v1/stickers/wow.png',
        ];

        return SizedBox(
          height: 250,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: GridView.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
              ),
              itemCount: stickers.length,
              itemBuilder: (context, index) {
                return GestureDetector(
                  onTap: () {
                    _groupService.reactToMessage(
                      widget.groupId,
                      msgId,
                      _uid!,
                      stickers[index],
                    );

                    Navigator.pop(context);
                  },
                  child: Image.network(
                    stickers[index],
                    width: 50,
                    height: 50,
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

// ---------------------------------------------------------------------------
// SEND POLL
// ---------------------------------------------------------------------------

  Future<void> _sendPoll() async {
    if (!await _canPerformGroupAction(isPost: true)) return;

    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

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
      'sender': widget.userName,
      'senderName': widget.userName,
// _buildMessageRow uses senderPic to render the sender avatar beside
// the poll, just as it does for ordinary group messages.
      'senderPic': _currentUserProfilePic ?? '',
      'groupId': widget.groupId,
      'timestamp': FieldValue.serverTimestamp(),
      'expiresAt': Timestamp.fromDate(
        DateTime.now().add(const Duration(minutes: 30)),
      ),
    };

    try {
      await FirebaseFirestore.instance
          .collection('groups')
          .doc(widget.groupId)
          .collection('messages')
          .add(pollData);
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

  Future<void> _checkAndUpload(
    String messageId,
    Map<String, dynamic> m,
  ) async {
    final groupRef =
        FirebaseFirestore.instance.collection('groups').doc(widget.groupId);

    final msgRef = groupRef.collection('messages').doc(messageId);

    final result = await FirebaseFirestore.instance.runTransaction(
      (tx) async {
        final snap = await tx.get(msgRef);

        if (!snap.exists) return null;

        final data = snap.data()!;

        final votes = Map<String, dynamic>.from(
          data['votes'] ?? {},
        );

        final uploaded = data['uploaded'] ?? false;

        if (uploaded == true || uploaded == 'denied') {
          return null;
        }

        final groupSnap = await tx.get(groupRef);

        final members = (groupSnap.data()?['members'] as List?) ?? [];

        final adminId =
            groupSnap.data()?['adminId'] ?? groupSnap.data()?['admin'];

        final yesCount = votes.values.where((v) => v == 'yes').length;

        final noCount = votes.values.where((v) => v == 'no').length;

        if (adminId == _uid) {
          if (votes[adminId] == 'yes') {
            tx.update(
              msgRef,
              {
                'uploaded': true,
              },
            );

            return data['contentData'];
          }

          if (votes[adminId] == 'no') {
            tx.update(
              msgRef,
              {
                'uploaded': 'denied',
              },
            );

            return 'denied';
          }
        }

        if (yesCount > (members.length / 2)) {
          tx.update(
            msgRef,
            {
              'uploaded': true,
            },
          );

          return data['contentData'];
        }

        if (noCount >= (members.length / 2)) {
          tx.update(
            msgRef,
            {
              'uploaded': 'denied',
            },
          );

          return 'denied';
        }

        return null;
      },
    );

    if (!mounted) return;

    if (result == 'denied') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Post Denied'),
          backgroundColor: Colors.red,
        ),
      );
    } else if (result is Map<String, dynamic>) {
      final content = Map<String, dynamic>.from(result);

      content.remove('expiresAt');

      content['timestamp'] = FieldValue.serverTimestamp();

      final collection = (content['type'] ?? 'posts').toString().toLowerCase();

      final publishedPostRef =
          await FirebaseFirestore.instance.collection(collection).add(content);

// Save the real post reference on the poll message.
      await msgRef.update({
        'publishedPostId': publishedPostRef.id,
        'publishedCollection': collection,
      });
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Uploaded!'),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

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
          title: Row(
            children: [
              GestureDetector(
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
                child: CircleAvatar(
                  radius: 18,
                  backgroundImage: widget.groupPic.isNotEmpty
                      ? NetworkImage(
                          widget.groupPic,
                        )
                      : null,
                  backgroundColor: Colors.white24,
                  child: widget.groupPic.isEmpty
                      ? Icon(
                          Icons.groups,
                          color: iconColor,
                        )
                      : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.groupName,
                  style: TextStyle(
                    fontSize: 16,
                    color: iconColor,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              icon: Icon(
                Icons.call,
                color: iconColor,
              ),
              onPressed: () async {
                final callId = await _callService.makeCall(
                  receiverId: widget.groupId,
                  receiverName: widget.groupName,
                  receiverPic: widget.groupPic,
                  isVideo: false,
                );

                if (!mounted) return;

                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CallScreen(
                      callId: callId,
                      name: widget.groupName,
                      photo: widget.groupPic,
                      isVideo: false,
                      isIncoming: false,
                    ),
                  ),
                );
              },
            ),
            IconButton(
              icon: Icon(
                Icons.videocam,
                color: iconColor,
              ),
              onPressed: () async {
                final callId = await _callService.makeCall(
                  receiverId: widget.groupId,
                  receiverName: widget.groupName,
                  receiverPic: widget.groupPic,
                  isVideo: true,
                );

                if (!mounted) return;

                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CallScreen(
                      callId: callId,
                      name: widget.groupName,
                      photo: widget.groupPic,
                      isVideo: true,
                      isIncoming: false,
                    ),
                  ),
                );
              },
            ),
          ],
          backgroundColor: Colors.transparent,
          elevation: 0,
        ),

// -------------------------------------------------------------------
// POLL BUTTON
// -------------------------------------------------------------------

        floatingActionButton: Padding(
          padding: const EdgeInsets.only(bottom: 50.0),
          child: FloatingActionButton(
            mini: true,
            backgroundColor: iconColor,
            child: Icon(
              Icons.poll,
              color: isDark ? Colors.black : Colors.white,
            ),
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

        floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,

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
                        child: Text(
                          "Replying to ${_replyingTo!['senderName']}: "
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
                child: StreamBuilder<QuerySnapshot>(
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
              ),

// ---------------------------------------------------------------
// MESSAGE INPUT
// ---------------------------------------------------------------

              Padding(
                padding: const EdgeInsets.all(8.0),
                child: Row(
                  children: [
// ADD BUTTON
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
                                  Icons.emoji_emotions,
                                ),
                                title: const Text(
                                  "Stickers",
                                ),
                                onTap: () {
                                  Navigator.pop(context);
                                  _showStickerPicker();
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
                    if (_isRecording)
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                          ),
                          height: 40,
                          decoration: BoxDecoration(
                            color: Colors.red.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(
                              20,
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.mic,
                                color: Colors.red,
                                size: 16,
                              ),
                              const SizedBox(
                                width: 8,
                              ),
                              const Text(
                                "Recording...",
                                style: TextStyle(
                                  color: Colors.red,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const Spacer(),
                              IconButton(
                                icon: const Icon(
                                  Icons.stop,
                                  color: Colors.red,
                                ),
                                onPressed: _stopVoiceRecording,
                              ),
                            ],
                          ),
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
    final type = m['type'] ?? 'text';

    final pic = (m['senderPic'] ?? '').toString();

    final isAnonymous = widget.groupType == 'anonymous';

    final avatar = CircleAvatar(
      radius: 15,
      backgroundImage:
          (!isAnonymous && pic.isNotEmpty) ? NetworkImage(pic) : null,
      child: (isAnonymous || pic.isEmpty)
          ? const Icon(
              Icons.person,
              size: 15,
            )
          : null,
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
            color:
                fromMe ? iconColor : (isDark ? Colors.grey[800] : Colors.white),
            borderRadius: BorderRadius.circular(15),
          ),
          child: Column(
            crossAxisAlignment:
                fromMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              if (!fromMe && !isAnonymous)
                Text(
                  m['senderName'] ?? '',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Colors.orange,
                  ),
                ),
              if (m['replyTo'] != null)
                Container(
                  padding: const EdgeInsets.all(4),
                  margin: const EdgeInsets.only(
                    bottom: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black12,
                    borderRadius: BorderRadius.circular(
                      5,
                    ),
                  ),
                  child: Text(
                    "${isAnonymous ? 'User' : m['replyTo']['senderName']}: "
                    "${m['replyTo']['message'] ?? '[Media]'}",
                    style: const TextStyle(
                      fontSize: 10,
                      fontStyle: FontStyle.italic,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (m['stickerUrl'] != null)
                Image.network(
                  m['stickerUrl'],
                  width: 80,
                  height: 80,
                ),
              if (m['imageUrl'] != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(
                    10,
                  ),
                  child: Image.network(
                    m['imageUrl'],
                  ),
                ),
              if (m['voiceUrl'] != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.play_arrow,
                        color: fromMe ? Colors.white : Colors.black,
                      ),
                      onPressed: () {
                        _audioPlayer.play(
                          UrlSource(
                            m['voiceUrl'],
                          ),
                        );
                      },
                    ),
                    const Text(
                      "Voice Message",
                      style: TextStyle(
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              if (m['message'] != null && m['message'].toString().isNotEmpty)
                Text(
                  m['message'],
                  style: TextStyle(
                    color: fromMe
                        ? Colors.black
                        : (isDark ? Colors.white : Colors.black),
                  ),
                ),
              if (m['isEdited'] == true)
                Text(
                  "(edited)",
                  style: TextStyle(
                    fontSize: 8,
                    fontStyle: FontStyle.italic,
                    color: fromMe
                        ? Colors.black54
                        : (isDark ? Colors.white54 : Colors.black54),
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
            fromMe ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!fromMe) avatar,
          const SizedBox(width: 8),
          Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.7,
            ),
            child: content,
          ),
          const SizedBox(width: 8),
          if (fromMe) avatar,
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

    return PollMessage(
      groupId: widget.groupId,
      pollId: msgId,
      question: m['question'] ?? 'Approve this post?',
      options: options,
      votesMap: Map<String, String>.from(votesMap),
      userId: _uid!,
      userName: m['senderName'] ?? m['sender'],
      uploaded: m['uploaded'],

      contentData: m['contentData'] != null
          ? Map<String, dynamic>.from(m['contentData'])
          : null,

      expiresAt: m['expiresAt'] as Timestamp?,
      showResultsInitially: true,

// NEW: pass the actual published post's reference to PollMessage.
      publishedPostId: m['publishedPostId'] as String?,
      publishedCollection: m['publishedCollection'] as String?,

      onVote: (selected) async {
        if (selected.isNotEmpty) {
          await FirebaseFirestore.instance
              .collection('groups')
              .doc(widget.groupId)
              .collection('messages')
              .doc(msgId)
              .update({
            'votes.$_uid': selected.first,
          });

          await _checkAndUpload(msgId, m);
        }
      },
    );
  }
}
