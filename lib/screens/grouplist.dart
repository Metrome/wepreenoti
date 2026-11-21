import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/chat_unread_tracker.dart';
import 'package:wepree_beta_3/screens/creategroup.dart';
import 'package:wepree_beta_3/screens/groupchat.dart';
import 'package:wepree_beta_3/screens/groupprofilescreen.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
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

  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  String _searchText = '';
  bool _searchLoading = false;
  String? _searchError;
  int _searchRevision = 0;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _foundGroups = [];
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _foundUsers = [];

// Exact ID matches are DocumentSnapshots (not QueryDocumentSnapshots).
  DocumentSnapshot<Map<String, dynamic>>? _exactGroup;
  DocumentSnapshot<Map<String, dynamic>>? _exactUser;

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _searchChanged(String value) {
    final term = value.trim();
    _searchDebounce?.cancel();
    final revision = ++_searchRevision;
    setState(() {
      _searchText = term;
      _searchError = null;
      if (term.isEmpty) {
        _searchLoading = false;
        _foundGroups = [];
        _foundUsers = [];
        _exactGroup = null;
        _exactUser = null;
      } else {
        _searchLoading = true;
      }
    });
    if (term.isEmpty || widget.postData != null) {
      if (widget.postData != null && term.isNotEmpty) {
        setState(() => _searchLoading = false);
      }
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      _runSearch(term, revision);
    });
  }

  Future<void> _runSearch(String term, int revision) async {
    final db = FirebaseFirestore.instance;
    final normalized = term.replaceFirst(RegExp(r'^@'), '').toLowerCase();
    final queries = <Future<QuerySnapshot<Map<String, dynamic>>>>[];
    Future<QuerySnapshot<Map<String, dynamic>>> prefix(
      String collection,
      String field,
      String value,
    ) =>
        db
            .collection(collection)
            .orderBy(field)
            .startAt([value])
            .endAt(['$value\uf8ff'])
            .limit(25)
            .get();

// Handles are normalized and searchable without typing @.
    queries.add(prefix('groups', 'groupHandle', normalized));
    queries.add(prefix('users', 'handle', normalized));
// Display names use the casing in Firestore; query original and title case.
    queries.add(prefix('groups', 'groupName', term));
    queries.add(prefix('users', 'fullName', term));
    final titleCase =
        term.isEmpty ? term : '${term[0].toUpperCase()}${term.substring(1)}';
    if (titleCase != term) {
      queries.add(prefix('groups', 'groupName', titleCase));
      queries.add(prefix('users', 'fullName', titleCase));
    }
    try {
// Exact IDs can contain mixed-case letters; do not normalize them.
      final results = await Future.wait(queries);
      final ids = await Future.wait([
        db.collection('groups').doc(term).get(),
        db.collection('users').doc(term).get(),
      ]);
      if (!mounted || revision != _searchRevision) return;
      final groupDocs = <String, QueryDocumentSnapshot<Map<String, dynamic>>>{};
      final userDocs = <String, QueryDocumentSnapshot<Map<String, dynamic>>>{};
      for (final i in [0, 2, if (titleCase != term) 4]) {
        for (final doc in results[i].docs) {
          if (doc.data()['deleting'] != true) groupDocs[doc.id] = doc;
        }
      }
      for (final i in [1, 3, if (titleCase != term) 5]) {
        for (final doc in results[i].docs) userDocs[doc.id] = doc;
      }
      setState(() {
        _foundGroups = groupDocs.values.toList();
        _foundUsers = userDocs.values.toList();
        _exactGroup =
            ids[0].exists && ids[0].data()?['deleting'] != true ? ids[0] : null;
        _exactUser = ids[1].exists ? ids[1] : null;
        _searchLoading = false;
      });
    } catch (error) {
      if (!mounted || revision != _searchRevision) return;
      setState(() {
        _searchError = error.toString();
        _searchLoading = false;
      });
    }
  }

  void _openGroupProfile(String groupId) => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => GroupProfileScreen(groupId: groupId)),
      );

  void _openUserProfile(String userId) => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ProfileScreen(userId: userId)),
      );

  Widget _searchResults(bool isDark) {
    if (_searchLoading) {
      return const Center(
          child: CircularProgressIndicator(color: ThemeProvider.peach));
    }
    if (_searchError != null) {
      return Center(
          child: Padding(
        padding: const EdgeInsets.all(20),
        child: Text(
            'Could not search Firestore. Check read permissions.\n$_searchError',
            textAlign: TextAlign.center),
      ));
    }
    final groups = <String, DocumentSnapshot<Map<String, dynamic>>>{};
    for (final doc in _foundGroups) groups[doc.id] = doc;
    if (_exactGroup != null) groups[_exactGroup!.id] = _exactGroup!;
    final users = <String, DocumentSnapshot<Map<String, dynamic>>>{};
    for (final doc in _foundUsers) users[doc.id] = doc;
    if (_exactUser != null) users[_exactUser!.id] = _exactUser!;

    if (groups.isEmpty && users.isEmpty) {
      return Center(
          child: Text('No users or groups found.',
              style:
                  TextStyle(color: isDark ? Colors.white70 : Colors.black54)));
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (groups.isNotEmpty) ...[
          const Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 16, 5),
              child: Text('GROUPS',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: ThemeProvider.peach))),
          ...groups.values.map((doc) {
            final data = doc.data() ?? <String, dynamic>{};
            final picture = (data['groupPic'] ?? '').toString().trim();
            final handle = (data['groupHandle'] ?? '').toString().trim();
            return ListTile(
              leading: CircleAvatar(
                backgroundImage:
                    picture.startsWith('http') ? NetworkImage(picture) : null,
                child: picture.startsWith('http')
                    ? null
                    : const Icon(Icons.groups_rounded),
              ),
              title: Text((data['groupName'] ?? 'Unnamed Group').toString()),
              subtitle:
                  Text(handle.isNotEmpty ? '@$handle' : 'Group ID: ${doc.id}'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _openGroupProfile(doc.id),
            );
          }),
        ],
        if (users.isNotEmpty) ...[
          const Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 16, 5),
              child: Text('USERS',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: ThemeProvider.peach))),
          ...users.values.map((doc) {
            final data = doc.data() ?? <String, dynamic>{};
            final picture = (data['profilePic'] ?? '').toString().trim();
            final handle = (data['handle'] ?? '')
                .toString()
                .trim()
                .replaceFirst(RegExp(r'^@'), '');
            return ListTile(
              leading: CircleAvatar(
                backgroundImage:
                    picture.startsWith('http') ? NetworkImage(picture) : null,
                child: picture.startsWith('http')
                    ? null
                    : const Icon(Icons.person_rounded),
              ),
              title: Text((data['fullName'] ?? 'We Pree user').toString()),
              subtitle:
                  Text(handle.isNotEmpty ? '@$handle' : 'User ID: ${doc.id}'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _openUserProfile(doc.id),
            );
          }),
        ],
      ],
    );
  }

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
    if (type == 'voice' || message['voiceUrl'] != null)
      return '🎤 Voice message';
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
            : Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                  child: TextField(
                    controller: _searchController,
                    onChanged: _searchChanged,
                    textInputAction: TextInputAction.search,
                    style:
                        TextStyle(color: isDark ? Colors.white : Colors.black),
                    decoration: InputDecoration(
                      hintText: 'Search users, groups, @handles or ID',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _searchText.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                _searchController.clear();
                                _searchChanged('');
                              },
                            )
                          : null,
                      filled: true,
                      fillColor:
                          isDark ? const Color(0xFF252525) : Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                Expanded(
                    child: _searchText.isNotEmpty && !isSelectingGroup
                        ? _searchResults(isDark)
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
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black87),
                                    textAlign: TextAlign.center,
                                  ),
                                );
                              }
                              if (!snap.hasData) {
                                return Center(
                                  child: CircularProgressIndicator(
                                      color: ThemeProvider.peach),
                                );
                              }
                              final query = _searchText
                                  .toLowerCase()
                                  .replaceFirst(RegExp(r'^@'), '');
                              final groups = snap.data!.docs
                                  .where(
                                      (doc) => doc.data()['deleting'] != true)
                                  .where((doc) {
                                if (!isSelectingGroup || query.isEmpty)
                                  return true;
                                final data = doc.data();
                                return doc.id.toLowerCase() == query ||
                                    (data['groupHandle'] ?? '')
                                        .toString()
                                        .toLowerCase()
                                        .contains(query) ||
                                    (data['groupName'] ?? '')
                                        .toString()
                                        .toLowerCase()
                                        .contains(query);
                              }).toList();
                              if (groups.isEmpty) {
                                return Center(
                                  child: Text(
                                      _searchText.isNotEmpty
                                          ? 'No matching groups.'
                                          : 'No groups.',
                                      style: TextStyle(
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black87)),
                                );
                              }
                              return _GroupActivityList(
                                groups: groups,
                                itemBuilder: (context, groupDoc, latestMessage,
                                    activityTime, unreadCount, markRead) {
                                  final gid = groupDoc.id;
                                  final g = groupDoc.data();
                                  return ListTile(
                                    leading: CircleAvatar(
                                      backgroundColor: isDark
                                          ? Colors.grey[700]
                                          : Colors.grey[200],
                                      backgroundImage: g['groupPic'] != null &&
                                              g['groupPic']
                                                  .toString()
                                                  .isNotEmpty
                                          ? NetworkImage(g['groupPic'])
                                          : null,
                                      child: g['groupPic'] == null ||
                                              g['groupPic'].toString().isEmpty
                                          ? Icon(
                                              Icons.group,
                                              color: isDark
                                                  ? Colors.white
                                                  : Colors.grey,
                                            )
                                          : null,
                                    ),
                                    trailing: !isSelectingGroup &&
                                            unreadCount > 0
                                        ? UnreadMessageBadge(count: unreadCount)
                                        : null,
                                    title: Text(
                                      g['groupName'] ?? 'Unnamed Group',
                                      style: TextStyle(
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black87,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    subtitle: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _activityPreview(latestMessage, g),
                                          style: TextStyle(
                                            color: isDark
                                                ? Colors.white70
                                                : Colors.black54,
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
                                              color: isDark
                                                  ? Colors.white54
                                                  : Colors.grey,
                                            ),
                                          ),
                                      ],
                                    ),
                                    onTap: () async {
                                      if (isSelectingGroup) {
                                        if (_sendingPoll) return;
                                        final groupName =
                                            (g['groupName'] ?? 'Unnamed Group')
                                                .toString();
                                        final confirmed =
                                            await _confirmSendToGroup(
                                                groupName);
                                        if (!confirmed ||
                                            !mounted ||
                                            _sendingPoll) return;

                                        setState(() => _sendingPoll = true);
                                        try {
                                          final postData =
                                              Map<String, dynamic>.from(
                                            widget.postData!,
                                          );

                                          postData['groupId'] = gid;
                                          postData['groupName'] =
                                              g['groupName'] ?? 'Unnamed Group';
                                          postData['groupPic'] =
                                              (g['groupPic'] ?? '').toString();
                                          postData['groupCategory'] =
                                              g['category'] ?? 'General';
                                          postData['groupType'] =
                                              g['type'] ?? 'public';

                                          final sent = await _sendPollToGroup(
                                            gid,
                                            postData,
                                          );

                                          if (!sent || !mounted) return;

                                          Navigator.pop(
                                            context,
                                            {
                                              'groupId': gid,
                                              'groupName': g['groupName'] ??
                                                  'Unnamed Group',
                                              'groupPic': (g['groupPic'] ?? '')
                                                  .toString(),
                                              'groupCategory':
                                                  g['category'] ?? 'General',
                                              'groupType':
                                                  g['type'] ?? 'public',
                                            },
                                          );
                                        } finally {
                                          if (mounted)
                                            setState(
                                                () => _sendingPoll = false);
                                        }
                                      } else {
                                        final user =
                                            FirebaseAuth.instance.currentUser;

                                        if (user == null) {
                                          _showMessage(
                                              'Please sign in to open this group.');
                                          return;
                                        }

                                        await markRead();
                                        if (!mounted) return;
                                        await Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => GroupChatScreen(
                                              groupId: gid,
                                              userName: user.displayName ??
                                                  user.email ??
                                                  'User',
                                              groupName: g['groupName'] ??
                                                  'Unnamed Group',
                                              groupPic: (g['groupPic'] ?? '')
                                                  .toString(),
                                              groupType: g['type'] ?? 'public',
                                              groupCategory:
                                                  g['category'] ?? 'General',
                                            ),
                                          ),
                                        );
                                        if (mounted) await markRead();
                                      }
                                    },
                                  );
                                },
                              );
                            },
                          )),
              ]),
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
    int unreadCount,
    Future<void> Function() markRead,
  ) itemBuilder;

  @override
  State<_GroupActivityList> createState() => _GroupActivityListState();
}

class _GroupActivityListState extends State<_GroupActivityList> {
  final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
      _listeners = {};
  final Map<String, Map<String, dynamic>?> _latest = {};
  final Map<String, List<Map<String, dynamic>>> _messages = {};
  final Map<String, int> _readAt = {};
  final Set<String> _loadingReadAt = {};

  Future<void> _loadReadAt(String id) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || !_loadingReadAt.add(id)) return;
    final value = await ChatUnreadTracker.readAt(uid, 'group', id);
    if (!mounted) return;
    setState(() => _readAt[id] = value);
  }

  int _unreadCount(String id) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return 0;
    final cutoff = _readAt[id] ?? 0;
    return (_messages[id] ?? []).where((message) {
      if ((message['senderId'] ?? '').toString() == uid) return false;
      final hiddenBy = message['hiddenBy'];
      if (hiddenBy is List && hiddenBy.contains(uid)) return false;
      final timestamp = _date(message['timestamp']);
      return timestamp != null && timestamp.millisecondsSinceEpoch > cutoff;
    }).length;
  }

  Future<void> _markRead(String id) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (mounted) setState(() => _readAt[id] = now);
    await ChatUnreadTracker.markRead(uid, 'group', id, atMilliseconds: now);
  }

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
        _messages.remove(id);
        _readAt.remove(id);
        _loadingReadAt.remove(id);
      }
    }
    for (final id in ids) {
      if (_listeners.containsKey(id)) continue;
      _loadReadAt(id);
      _listeners[id] = FirebaseFirestore.instance
          .collection('groups')
          .doc(id)
          .collection('messages')
          .orderBy('timestamp', descending: true)
          .snapshots()
          .listen((snapshot) {
        if (!mounted) return;
        setState(() {
          _messages[id] = [for (final doc in snapshot.docs) doc.data()];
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
            _unreadCount(group.id),
            () => _markRead(group.id),
          ),
        );
      },
    );
  }
}
