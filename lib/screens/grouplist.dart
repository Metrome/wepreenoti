import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/creategroup.dart';
import 'package:wepree_beta_3/screens/groupchat.dart';
import 'package:wepree_beta_3/services/groupservice.dart';

class GroupList extends StatefulWidget {
  final Map<String, dynamic>? postData;

  const GroupList({super.key, this.postData});

  @override
  State<GroupList> createState() => _GroupListState();
}

class _GroupListState extends State<GroupList> {
  final GroupService _groupService = GroupService();

  User? _user;
  bool _sendingPoll = false;

  @override
  void initState() {
    super.initState();
    _user = FirebaseAuth.instance.currentUser;
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: ThemeProvider.peach,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      );
  }

// Groups without a latest message timestamp appear below active groups.
  String _activityPreview(
      Map<String, dynamic>? message,
      Map<String, dynamic> group,
      ) {
    if (message == null) {
      final fallback = (group['lastMessage'] ?? '').toString().trim();
      return fallback.isEmpty ? 'No messages yet' : fallback;
    }
    final type = (message['type'] ?? 'text').toString().toLowerCase();
    if (type == 'poll') {
      final question = (message['question'] ?? 'New poll').toString().trim();
      return '📊 Poll: $question';
    }
    final text = (message['message'] ?? '').toString().trim();
    if (text.isNotEmpty) return text;
    if (type == 'image' || message['imageUrl'] != null) return '📷 Photo';
    if (type == 'voice' || message['voiceUrl'] != null) return '🎤 Voice message';
    if (type == 'sticker' || message['stickerUrl'] != null) return 'Sticker';
    if (type == 'video' || message['videoUrl'] != null) return 'Video';
    return 'New message';
  }

  String _errorMessage(Object error) {
    return error
        .toString()
        .replaceFirst('Exception: ', '')
        .replaceFirst('Bad state: ', '');
  }

  Future<bool> _confirmSendToGroup(String groupName) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF222222) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        title: Row(
          children: [
            const Icon(Icons.help_outline_rounded, color: ThemeProvider.peach),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Confirm submission',
                style: TextStyle(color: isDark ? Colors.white : Colors.black),
              ),
            ),
          ],
        ),
        content: Text(
          'Are you sure you want to send the content to $groupName?',
          style: TextStyle(color: isDark ? Colors.white70 : Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(
              'Cancel',
              style: TextStyle(color: isDark ? Colors.white70 : Colors.black54),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: ThemeProvider.peach,
              foregroundColor: Colors.black87,
            ),
            child: const Text('Send to Group'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  String _generatePreviewText(Map<String, dynamic> data) {
    final type = data['type'];

    if (type == 'Posts') {
      return 'New Post:\nGroup Name: ${data['groupName'] ?? 'Unknown'}\n'
          'Group Type: ${data['groupType'] ?? 'public'}\n'
          'Description: ${data['description'] ?? ''}';
    } else if (type == 'Loops') {
      return 'New Loop:\nTitle: ${data['title'] ?? ''}';
    } else if (type == 'Quotes') {
      return 'New Quote:\nTitle: ${data['title'] ?? ''}\n'
          'Quote: ${data['text'] ?? ''}';
    }

    return 'New Content';
  }

  Future<bool> _sendPollToGroup(
      String groupId,
      Map<String, dynamic> postData,
      ) async {
    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user == null) {
        throw Exception('Please sign in before posting.');
      }

      final previewText = _generatePreviewText(postData);
      final userName = user.displayName ?? user.email ?? 'User';

      await _groupService.sendPoll(
        groupId,
        'Approve this post?',
        [
          {'id': 'yes', 'text': 'Yes'},
          {'id': 'no', 'text': 'No'},
        ],
        previewText,
        postData,
        userName,
        user.photoURL ?? '',
      );

      return true;
    } catch (e) {
      _showMessage(_errorMessage(e));
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gradient = isDark ? null : ThemeProvider.lightGradient;
    final isSelectingGroup = widget.postData != null;

    return Container(
      decoration: BoxDecoration(
        gradient: gradient,
        color: isDark ? Colors.black : null,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(
            isSelectingGroup ? 'Select Group' : 'Groups',
            style: TextStyle(
              color: isDark ? ThemeProvider.peach : Colors.black,
              fontWeight: FontWeight.bold,
            ),
          ),
          iconTheme: IconThemeData(
            color: isDark ? Colors.white : Colors.black,
          ),
          actions: isSelectingGroup
              ? []
              : [
            IconButton(
              icon: const Icon(Icons.add),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const CreateGroupScreen(),
                ),
              ),
            ),
          ],
        ),
        body: _user == null
            ? const Center(child: Text('Please sign in to view groups.'))
            : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
// The group membership array is the source of truth.
// Do not rely on users/{uid}.groups, which may be out of sync.
          stream: FirebaseFirestore.instance
              .collection('groups')
              .where('members', arrayContains: _user!.uid)
              .snapshots(),
          builder: (context, snap) {
            if (snap.hasError) {
              return Center(
                child: Text(
                  'Unable to load groups: ${_errorMessage(snap.error!)}',
                  style: TextStyle(
                      color: isDark ? Colors.white : Colors.black87),
                  textAlign: TextAlign.center,
                ),
              );
            }
            if (!snap.hasData) {
              return Center(
                child:
                CircularProgressIndicator(color: ThemeProvider.peach),
              );
            }
            final groups = snap.data!.docs
                .where((doc) => doc.data()['deleting'] != true)
                .toList();
            if (groups.isEmpty) {
              return Center(
                child: Text('No groups.',
                    style: TextStyle(
                        color: isDark ? Colors.white : Colors.black87)),
              );
            }
            return _GroupActivityList(
              groups: groups,
              itemBuilder: (context, groupDoc, latestMessage, activityTime) {
                final gid = groupDoc.id;
                final g = groupDoc.data();
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor:
                    isDark ? Colors.grey[700] : Colors.grey[200],
                    backgroundImage: g['groupPic'] != null &&
                        g['groupPic'].toString().isNotEmpty
                        ? NetworkImage(g['groupPic'])
                        : null,
                    child: g['groupPic'] == null ||
                        g['groupPic'].toString().isEmpty
                        ? Icon(
                      Icons.group,
                      color: isDark ? Colors.white : Colors.grey,
                    )
                        : null,
                  ),
                  title: Text(
                    g['groupName'] ?? 'Unnamed Group',
                    style: TextStyle(
                      color: isDark ? Colors.white : Colors.black87,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _activityPreview(latestMessage, g),
                        style: TextStyle(
                          color: isDark ? Colors.white70 : Colors.black54,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (activityTime != null)
                        Text(
                          '${DateFormat.yMMMd().format(activityTime)} • '
                              '${DateFormat.jm().format(activityTime)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white54 : Colors.grey,
                          ),
                        ),
                    ],
                  ),
                  onTap: () async {
                    if (isSelectingGroup) {
                      if (_sendingPoll) return;
                      final groupName =
                      (g['groupName'] ?? 'Unnamed Group').toString();
                      final confirmed =
                      await _confirmSendToGroup(groupName);
                      if (!confirmed || !mounted || _sendingPoll) return;

                      setState(() => _sendingPoll = true);
                      try {
                        final postData = Map<String, dynamic>.from(
                          widget.postData!,
                        );

                        postData['groupId'] = gid;
                        postData['groupName'] =
                            g['groupName'] ?? 'Unnamed Group';
                        postData['groupPic'] =
                            (g['groupPic'] ?? '').toString();
                        postData['groupCategory'] =
                            g['category'] ?? 'General';
                        postData['groupType'] = g['type'] ?? 'public';

                        final sent = await _sendPollToGroup(
                          gid,
                          postData,
                        );

                        if (!sent || !mounted) return;

                        Navigator.pop(
                          context,
                          {
                            'groupId': gid,
                            'groupName':
                            g['groupName'] ?? 'Unnamed Group',
                            'groupPic': (g['groupPic'] ?? '').toString(),
                            'groupCategory': g['category'] ?? 'General',
                            'groupType': g['type'] ?? 'public',
                          },
                        );
                      } finally {
                        if (mounted) setState(() => _sendingPoll = false);
                      }
                    } else {
                      final user = FirebaseAuth.instance.currentUser;

                      if (user == null) {
                        _showMessage(
                            'Please sign in to open this group.');
                        return;
                      }

                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => GroupChatScreen(
                            groupId: gid,
                            userName:
                            user.displayName ?? user.email ?? 'User',
                            groupName: g['groupName'] ?? 'Unnamed Group',
                            groupPic: (g['groupPic'] ?? '').toString(),
                            groupType: g['type'] ?? 'public',
                            groupCategory: g['category'] ?? 'General',
                          ),
                        ),
                      );
                    }
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }
}

// Watches the newest message in each member group, including polls.
// Sorting uses actual message activity rather than relying on the parent
// groups document to be updated by every send path.
class _GroupActivityList extends StatefulWidget {
  const _GroupActivityList({
    required this.groups,
    required this.itemBuilder,
  });

  final List<QueryDocumentSnapshot<Map<String, dynamic>>> groups;
  final Widget Function(
      BuildContext context,
      QueryDocumentSnapshot<Map<String, dynamic>> group,
      Map<String, dynamic>? latestMessage,
      DateTime? activityTime,
      ) itemBuilder;

  @override
  State<_GroupActivityList> createState() => _GroupActivityListState();
}

class _GroupActivityListState extends State<_GroupActivityList> {
  final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
  _listeners = {};
  final Map<String, Map<String, dynamic>?> _latest = {};

  @override
  void initState() {
    super.initState();
    _syncListeners();
  }

  @override
  void didUpdateWidget(covariant _GroupActivityList oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncListeners();
  }

  DateTime? _date(Object? value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    return null;
  }

  void _syncListeners() {
    final ids = widget.groups.map((group) => group.id).toSet();
    for (final id in _listeners.keys.toList()) {
      if (!ids.contains(id)) {
        _listeners.remove(id)?.cancel();
        _latest.remove(id);
      }
    }
    for (final id in ids) {
      if (_listeners.containsKey(id)) continue;
      _listeners[id] = FirebaseFirestore.instance
          .collection('groups')
          .doc(id)
          .collection('messages')
          .orderBy('timestamp', descending: true)
          .limit(1)
          .snapshots()
          .listen((snapshot) {
        if (!mounted) return;
        setState(() {
          _latest[id] = snapshot.docs.isEmpty
              ? null
              : Map<String, dynamic>.from(snapshot.docs.first.data());
        });
      }, onError: (Object error) {
        debugPrint('Latest group message listener ($id): $error');
        if (!mounted) return;
        setState(() => _latest[id] = null);
      });
    }
  }

  DateTime? _activityTime(QueryDocumentSnapshot<Map<String, dynamic>> group) {
    final message = _latest[group.id];
    // Use group metadata as a fallback for legacy data or while loading.
    return _date(message?['timestamp']) ??
        _date(group.data()['lastMessageTime']);
  }

  @override
  void dispose() {
    for (final subscription in _listeners.values) {
      subscription.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sorted = [...widget.groups];
    sorted.sort((a, b) {
      final aTime = _activityTime(a);
      final bTime = _activityTime(b);
      if (aTime == null && bTime == null) return a.id.compareTo(b.id);
      if (aTime == null) return 1;
      if (bTime == null) return -1;
      final byTime = bTime.compareTo(aTime);
      return byTime == 0 ? a.id.compareTo(b.id) : byTime;
    });
    return ListView.builder(
      itemCount: sorted.length,
      itemBuilder: (context, index) {
        final group = sorted[index];
        return KeyedSubtree(
          key: ValueKey(group.id),
          child: widget.itemBuilder(
            context,
            group,
            _latest[group.id],
            _activityTime(group),
          ),
        );
      },
    );
  }
}

