import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/creategroup.dart';
import 'package:wepree_beta_3/screens/groupmembersscreen.dart';
import 'package:wepree_beta_3/services/groupservice.dart';
import 'package:wepree_beta_3/widgets/postfullscreen.dart';

class GroupProfileScreen extends StatefulWidget {
  final String groupId;

  const GroupProfileScreen({
    super.key,
    required this.groupId,
  });

  @override
  State<GroupProfileScreen> createState() => _GroupProfileScreenState();
}

class _GroupProfileScreenState extends State<GroupProfileScreen> {
  final User? currentUser = FirebaseAuth.instance.currentUser;

  Map<String, dynamic>? groupData;

  bool isMember = false;
  bool isLoading = true;
  bool _joinRequestPending = false;

// Counts images, loops and quotes published since this viewer last opened
// this group profile. Stored independently for each user and group.
  int _newPostsSinceVisit = 0;
  DateTime? _previousVisit;
  bool _visitRecorded = false;
  late final DateTime _visitStartedAt;

  String get _lastVisitKey =>
      'wepree_last_group_profile_visit_${currentUser?.uid}_${widget.groupId}';

  int _countNewPosts(
    QuerySnapshot<Map<String, dynamic>> images,
    QuerySnapshot<Map<String, dynamic>> loops,
    QuerySnapshot<Map<String, dynamic>> quotes,
    DateTime previousVisit,
  ) {
    int count = 0;
    for (final snapshot in [images, loops, quotes]) {
      for (final doc in snapshot.docs) {
        final timestamp = doc.data()['timestamp'];
        if (timestamp is! Timestamp) continue;
        final publishedAt = timestamp.toDate();
        if (publishedAt.isAfter(previousVisit) &&
            !publishedAt.isAfter(_visitStartedAt)) {
          count++;
        }
      }
    }
    return count;
  }

  String _groupNotificationMode = 'all';
  bool isTogglingNotifications = false;

  @override
  void initState() {
    super.initState();
    _visitStartedAt = DateTime.now();
    _fetchGroupData();
  }

  Future<void> _fetchGroupData() async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection('groups')
          .doc(widget.groupId)
          .get();

      if (!doc.exists) {
        if (mounted) {
          setState(() {
            isLoading = false;
            groupData = null;
          });
        }
        return;
      }

      final data = doc.data() ?? {};
      if (data['deleting'] == true && data['adminId'] != currentUser?.uid) {
        if (mounted)
          setState(() {
            groupData = null;
            isLoading = false;
          });
        return;
      }
      final members = List<String>.from(data['members'] ?? []);

      final postsSnap = await FirebaseFirestore.instance
          .collection('posts')
          .where('groupId', isEqualTo: widget.groupId)
          .get();

      final loopsSnap = await FirebaseFirestore.instance
          .collection('loops')
          .where('groupId', isEqualTo: widget.groupId)
          .get();

      final quotesSnap = await FirebaseFirestore.instance
          .collection('quotes')
          .where('groupId', isEqualTo: widget.groupId)
          .get();

      final totalPosts = postsSnap.docs.length +
          loopsSnap.docs.length +
          quotesSnap.docs.length;

// The visit is recorded only once per screen opening, not each time
// _fetchGroupData runs after editing, joining or deleting content.
// If this is the first visit, nothing counts as unread yet.
      if (!_visitRecorded && currentUser != null) {
        try {
          final prefs = await SharedPreferences.getInstance();
          final storedMillis = prefs.getInt(_lastVisitKey);
          _previousVisit = storedMillis == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(storedMillis);
          _newPostsSinceVisit = _previousVisit == null
              ? 0
              : _countNewPosts(
                  postsSnap, loopsSnap, quotesSnap, _previousVisit!);
          await prefs.setInt(
            _lastVisitKey,
            _visitStartedAt.millisecondsSinceEpoch,
          );
          _visitRecorded = true;
        } catch (error) {
          debugPrint('Could not update group profile visit history: $error');
// Keep the regular group profile usable if local storage fails.
        }
      } else if (_previousVisit != null) {
        _newPostsSinceVisit =
            _countNewPosts(postsSnap, loopsSnap, quotesSnap, _previousVisit!);
      }

      final memberStatus =
          currentUser != null && members.contains(currentUser!.uid);

// A private/anonymous group's Join button represents an approval request.
// Never show Requested after the user has actually become a member.
      bool requestPending = false;
      final groupType = (data['type'] ?? 'public').toString().toLowerCase();
      if (!memberStatus && currentUser != null && groupType != 'public') {
        try {
          final request = await FirebaseFirestore.instance
              .collection('groups')
              .doc(widget.groupId)
              .collection('joinRequests')
              .doc(currentUser!.uid)
              .get();
          requestPending = request.data()?['status'] == 'pending';
        } on FirebaseException catch (error) {
          debugPrint('Unable to check join request: ${error.code}');
        }
      }

      final groupName = data['groupName']?.toString().trim().isNotEmpty == true
          ? data['groupName'].toString()
          : 'No Name';

      final storedHandle = data['groupHandle']?.toString().trim() ?? '';

      final groupHandle =
          storedHandle.isNotEmpty ? storedHandle : _makeGroupHandle(groupName);

// New accounts default to All activity. Previously disabled groups
// remain muted until their owner changes the preference.
      String notificationMode = 'all';
      if (currentUser != null) {
        final userDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(currentUser!.uid)
            .get();
        final userData = userDoc.data() ?? <String, dynamic>{};
        final modes = userData['groupNotificationPreferences'];
        final legacy = userData['groupNotifications'];
        if (modes is Map &&
            ['all', 'important', 'mute'].contains(modes[widget.groupId])) {
          notificationMode = modes[widget.groupId].toString();
        } else if (legacy is Map && legacy[widget.groupId] == false) {
          notificationMode = 'mute';
        }
      }

      if (!mounted) return;

      setState(() {
        isMember = memberStatus;
        _joinRequestPending = requestPending;
        _groupNotificationMode = notificationMode;

        groupData = {
          'groupName': groupName,
          'groupHandle': groupHandle,
          'description': data['description'] ?? 'No description.',
          'groupPic': data['groupPic'] ?? '',
          'category': data['category'] ?? 'General',
          'membersCount': members.length,
          'postsCount': totalPosts,
          'adminId': data['adminId'] ?? '',
          'deleting': data['deleting'] == true,
          'type': data['type'] ?? 'public',
        };

        isLoading = false;
      });
    } catch (e) {
      debugPrint('Error fetching group data: $e');

      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  bool _membershipBusy = false;

  Future<void> _toggleJoin() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || _membershipBusy || isAdmin) return;
    if (!isMember && _joinRequestPending) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Your join request is awaiting approval.')),
      );
      return;
    }

    final wasMember = isMember;
    final previousPending = _joinRequestPending;
    final previousMemberCount = (groupData?['membersCount'] as num?)?.toInt();
    final requiresApproval =
        (groupData?['type'] ?? 'public').toString().toLowerCase() != 'public';

    if (wasMember) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Leave group?'),
          content: const Text('You can join again later. Private and anonymous '
              'groups will require approval again.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Leave', style: TextStyle(color: Colors.red)),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

// Update the button on the first frame; don't wait for Firebase or
// the three media queries in _fetchGroupData().
    setState(() {
      _membershipBusy = true;
      isMember = wasMember ? false : !requiresApproval;
      _joinRequestPending = !wasMember && requiresApproval;
      if (groupData != null &&
          previousMemberCount != null &&
          (wasMember || !requiresApproval)) {
        groupData!['membersCount'] = previousMemberCount + (wasMember ? -1 : 1);
      }
    });

    try {
      final groupRef =
          FirebaseFirestore.instance.collection('groups').doc(widget.groupId);
      if (wasMember) {
        await groupRef.update({
          'members': FieldValue.arrayRemove([uid]),
        });
      } else {
// GroupService still enforces bans, capacity and group privacy.
        await GroupService().joinGroup(widget.groupId);
      }

// Read only membership and (where applicable) the approval request,
// not all posts, loops, quotes, notification preferences, etc.
      final freshGroup = await groupRef.get();
      if (!freshGroup.exists) throw StateError('Group no longer exists.');
      final members = List<String>.from(freshGroup.data()?['members'] ?? []);
      final actuallyMember = members.contains(uid);
      bool actuallyPending = false;
      if (!actuallyMember && requiresApproval && !wasMember) {
        final request =
            await groupRef.collection('joinRequests').doc(uid).get();
        actuallyPending = request.data()?['status'] == 'pending';
      }
      if (!wasMember && !actuallyMember && !actuallyPending) {
        throw StateError('Join request was not saved. Please try again.');
      }
      if (!mounted) return;
      setState(() {
        isMember = actuallyMember;
        _joinRequestPending = actuallyPending;
        if (groupData != null) groupData!['membersCount'] = members.length;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(wasMember
            ? 'You left the group.'
            : actuallyMember
                ? 'You joined the group.'
                : 'Join request sent to the group admin.'),
      ));
    } catch (error) {
      debugPrint('Group membership change failed: $error');
      if (!mounted) return;
      setState(() {
        isMember = wasMember;
        _joinRequestPending = previousPending;
        if (groupData != null && previousMemberCount != null) {
          groupData!['membersCount'] = previousMemberCount;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(error.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _membershipBusy = false);
    }
  }

// The mode is persisted in Firestore and enforced by Render before FCM.
// All = full notifications; important = mentions/replies; mute = none.
// If Render is unavailable, try the same narrowly scoped update to the
// signed-in user's own Firestore document (subject to deployed rules).
  Future<void> _setGroupNotificationMode(String mode) async {
    if (!['all', 'important', 'mute'].contains(mode)) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || (!isMember && !isAdmin) || isTogglingNotifications)
      return;

    setState(() => isTogglingNotifications = true);
    String? backendError;
    try {
      final idToken = await user.getIdToken();
      if (idToken == null || idToken.isEmpty) {
        throw StateError('Please sign in again to save this preference.');
      }
      try {
        final response = await http
            .post(
              Uri.parse(
                  'https://wepreenoti.onrender.com/group-notification-preference'),
              headers: {
                'Authorization': 'Bearer $idToken',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({'groupId': widget.groupId, 'mode': mode}),
            )
            .timeout(const Duration(seconds: 15));
        if (response.statusCode != 200) {
          backendError = 'Render HTTP ${response.statusCode}: ${response.body}';
          throw StateError(backendError);
        }
      } catch (error) {
        backendError ??= error.toString();
        debugPrint('Notification preference server save failed: $backendError');
// Only write fields for the currently authenticated user. Firebase
// Security Rules must allow these two settings on users/{uid}.
        final userRef =
            FirebaseFirestore.instance.collection('users').doc(user.uid);
        await userRef.update({
          'groupNotificationPreferences.${widget.groupId}': mode,
          'groupNotifications.${widget.groupId}': mode != 'mute',
        });
      }

// Re-fetch from the server so UI does not claim a save that wasn't stored.
      final saved = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get(const GetOptions(source: Source.server));
      final modes = saved.data()?['groupNotificationPreferences'];
      if (modes is! Map || modes[widget.groupId] != mode) {
        throw StateError('Preference could not be verified in Firestore.');
      }
      if (!mounted) return;
      setState(() => _groupNotificationMode = mode);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(mode == 'all'
            ? 'Full group notifications enabled.'
            : mode == 'important'
                ? 'Important group notifications enabled.'
                : 'Group notifications disabled.'),
      ));
    } catch (error) {
      debugPrint(
          'Notification preference save failed: $error; Render: $backendError');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Could not save notification preference: $error'),
        duration: const Duration(seconds: 6),
      ));
    } finally {
      if (mounted) setState(() => isTogglingNotifications = false);
    }
  }

  Future<void> _openGroupNotificationMenu() async {
    if (currentUser == null || (!isMember && !isAdmin)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Join this group to manage notifications.'),
      ));
      return;
    }
    final selected = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF181818)
          : Colors.white,
      builder: (sheetContext) {
        Widget option(
            String mode, IconData icon, String title, String subtitle) {
          return RadioListTile<String>(
            value: mode,
            groupValue: _groupNotificationMode,
            activeColor: ThemeProvider.peach,
            secondary: Icon(icon),
            title: Text(title,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(subtitle),
            isThreeLine: true,
            onChanged: (value) => Navigator.pop(sheetContext, value),
          );
        }

        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text('Group notifications',
                    style:
                        TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
              ),
              option(
                  'all',
                  Icons.notifications_active_outlined,
                  'Full notifications',
                  'Messages, polls, new posts and announcements'),
              option(
                  'important',
                  Icons.notification_important_outlined,
                  'Important only',
                  'Only direct @mentions and replies to your messages'),
              option('mute', Icons.notifications_off_outlined, 'None',
                  'No new group alerts in Home or push notifications'),
              const SizedBox(height: 12),
            ],
          ),
        );
      },
    );
    if (!mounted || selected == null || selected == _groupNotificationMode)
      return;
    await _setGroupNotificationMode(selected);
  }

  bool get isAdmin {
    return groupData?['adminId'] == currentUser?.uid;
  }

// Deletes documents in small batches. Firestore does not delete
// subcollections automatically when their parent is deleted.
  Future<void> _deleteDocumentsInCollection(
    CollectionReference<Map<String, dynamic>> collection, {
    bool deleteReplies = false,
  }) async {
    while (true) {
      final snapshot = await collection.limit(100).get();
      if (snapshot.docs.isEmpty) break;

      for (final doc in snapshot.docs) {
        if (deleteReplies) {
          await _deleteDocumentsInCollection(
            doc.reference.collection('replies'),
          );
        }
      }

      final batch = FirebaseFirestore.instance.batch();
      for (final doc in snapshot.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
    }
  }

  Future<void> _deleteGroupContent(String collectionName) async {
    final collection = FirebaseFirestore.instance.collection(collectionName);

    while (true) {
      final snapshot = await collection
          .where('groupId', isEqualTo: widget.groupId)
          .limit(100)
          .get();
      if (snapshot.docs.isEmpty) break;

// Remove nested comments before deleting each content document.
      for (final doc in snapshot.docs) {
        await _deleteDocumentsInCollection(
          doc.reference.collection('comments'),
          deleteReplies: collectionName == 'posts',
        );
      }

      final batch = FirebaseFirestore.instance.batch();
      for (final doc in snapshot.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
    }
  }

// Permanently removes Firestore documents in small, retryable steps.
// The group document remains until all steps finish, so the admin can
// return to this screen and retry if a network error interrupts deletion.
  Future<void> _performGroupDeletion() async {
    final db = FirebaseFirestore.instance;
    final groupRef = db.collection('groups').doc(widget.groupId);
    final groupSnapshot = await groupRef.get();
    if (!groupSnapshot.exists) return;
    final data = groupSnapshot.data() ?? <String, dynamic>{};
    if (data['adminId'] != FirebaseAuth.instance.currentUser?.uid) {
      throw StateError('Only the group admin can delete this group.');
    }

    if (data['deleting'] != true) {
      await groupRef.update({'deleting': true});
    }

// Delete content and nested comments before their parent documents.
    for (final name in ['posts', 'loops', 'quotes']) {
      await _deleteGroupContent(name);
    }
    await _deleteDocumentsInCollection(groupRef.collection('messages'));
    await _deleteDocumentsInCollection(groupRef.collection('joinRequests'));

// Do not modify users/{uid}.groups here. The signed-in admin generally
// cannot update other members' user documents, and these writes previously
// stopped group deletion with PERMISSION_DENIED. The group document's
// members array is authoritative in the membership-based group lists.
// Legacy users/{uid}.groups arrays may retain stale IDs, so any remaining
// legacy consumers should check group existence or be migrated to
// querying groups by members.

// Last operation: deleting this shared Firestore document makes the
// group disappear for all users. Never delete it before cleanup.
    await groupRef.delete();
  }

  Future<void> _deleteGroup() async {
    if (currentUser == null || !isAdmin) return;
    final resuming = groupData?['deleting'] == true;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(resuming ? 'Finish deleting group?' : 'Delete group?'),
        content: Text(resuming
            ? 'This group is already being deleted. Resume cleanup?'
            : 'Permanently remove this group and its posts, loops, quotes, '
                'messages and join requests for everyone? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(resuming ? 'Resume' : 'Delete',
                style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    var dialogOpen = false;
    try {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );
      dialogOpen = true;
      await _performGroupDeletion();
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      dialogOpen = false;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Group deleted for everyone.')),
      );
      Navigator.of(context).pop(true);
    } catch (error) {
      debugPrint('Group deletion interrupted: $error');
      if (!mounted) return;
      if (dialogOpen) Navigator.of(context, rootNavigator: true).pop();
      await _fetchGroupData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
          'Group deletion paused. Fix the error and tap Delete group '
          'again to resume. Check the debug log for details.',
        )),
      );
    }
  }

  Future<void> _openEditGroup() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CreateGroupScreen(
          groupId: widget.groupId,
        ),
      ),
    );

    if (mounted) {
      await _fetchGroupData();
    }
  }

// Non-members can browse members of public and private groups.
// Anonymous groups keep identities hidden from non-admins.
  void _openGroupMembers() {
    if (currentUser == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to view group members.')),
      );
      return;
    }
    final isAnonymous =
        (groupData?['type'] ?? 'public').toString().toLowerCase() ==
            'anonymous';
    if (isAnonymous) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Member identities are hidden in anonymous groups.')),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupMembersScreen(groupId: widget.groupId),
      ),
    );
  }

  void _openGroupMemberManagement() {
    if (!isAdmin ||
        (groupData?['type'] ?? '').toString().toLowerCase() == 'anonymous')
      return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupMembersScreen(groupId: widget.groupId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final accentColor = ThemeProvider.peach;

    if (isLoading) {
      return Scaffold(
        backgroundColor:
            isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF7F7F5),
        body: Center(
          child: CircularProgressIndicator(color: accentColor),
        ),
      );
    }

    if (groupData == null) {
      return Scaffold(
        backgroundColor:
            isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF7F7F5),
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: const Text('Group'),
        ),
        body: const Center(
          child: Text('Group not found.'),
        ),
      );
    }

    final backgroundColor =
        isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF7F7F5);

    final cardColor = isDark ? const Color(0xFF171717) : Colors.white;

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: backgroundColor,
        appBar: AppBar(
          backgroundColor: backgroundColor,
          elevation: 0,
          centerTitle: false,
          titleSpacing: 20,
          title: Text(
            groupData!['groupName'],
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              color: isDark ? Colors.white : Colors.black,
            ),
          ),
          actions: [
            if (isAdmin) ...[
              if ((groupData?['type'] ?? '').toString().toLowerCase() !=
                  'anonymous')
                IconButton(
                  tooltip: 'Manage members',
                  icon: Icon(
                    Icons.groups_2_rounded,
                    color: isDark ? Colors.white : Colors.black,
                  ),
                  onPressed: _openGroupMemberManagement,
                ),
              IconButton(
                tooltip: groupData?['deleting'] == true
                    ? 'Resume group deletion'
                    : 'Delete group',
                icon: const Icon(
                  Icons.delete_forever_rounded,
                  color: Colors.red,
                ),
                onPressed: _deleteGroup,
              ),
              IconButton(
                tooltip: 'Edit group',
                icon: Icon(
                  Icons.more_horiz_rounded,
                  color: isDark ? Colors.white : Colors.black,
                ),
                onPressed: _openEditGroup,
              ),
            ],
            const SizedBox(width: 6),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
                child: Column(
                  children: [
                    _buildProfileHeader(
                      context,
                      isDark,
                      accentColor,
                    ),
                    const SizedBox(height: 18),
                    _buildGroupDescription(context, isDark),
                    const SizedBox(height: 18),
                    _buildActionButtons(
                      context,
                      isDark,
                      accentColor,
                    ),
                  ],
                ),
              ),
            ),
            _buildTabs(
              context,
              isDark,
              accentColor,
              cardColor,
            ),
            const SizedBox(height: 8),
            Expanded(
              flex: 2,
              child: TabBarView(
                children: [
                  _GroupMediaGrid(
                    type: 'image',
                    groupId: widget.groupId,
                    collection: 'posts',
                    adminId: (groupData?['adminId'] ?? '').toString(),
                    onDeleted: _fetchGroupData,
                  ),
                  _GroupMediaGrid(
                    type: 'loop',
                    groupId: widget.groupId,
                    collection: 'loops',
                    adminId: (groupData?['adminId'] ?? '').toString(),
                    onDeleted: _fetchGroupData,
                  ),
                  _GroupQuoteList(
                    groupId: widget.groupId,
                    groupName: (groupData?['groupName'] ?? 'Group').toString(),
                    isAnonymous:
                        (groupData?['type'] ?? '').toString().toLowerCase() ==
                            'anonymous',
                    adminId: (groupData?['adminId'] ?? '').toString(),
                    onDeleted: _fetchGroupData,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileHeader(
    BuildContext context,
    bool isDark,
    Color accentColor,
  ) {
    final groupPic = groupData!['groupPic']?.toString() ?? '';
    final groupName = groupData!['groupName']?.toString() ?? 'No Name';
    final groupHandle = groupData!['groupHandle']?.toString() ?? 'group';

    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _buildGroupAvatar(groupPic, isDark, accentColor),
            const SizedBox(width: 22),
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _postsStatWithBell(isDark),
                  _modernStat(
                    groupData!['membersCount'],
                    'Members',
                    isDark,
                    onTap:
                        (groupData?['type'] ?? '').toString().toLowerCase() ==
                                'anonymous'
                            ? null
                            : _openGroupMembers,
                  ),
                  _modernStat(
                    groupData!['category'],
                    'Category',
                    isDark,
                    isTextValue: true,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      groupName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: isDark ? Colors.white : Colors.black,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildPrivacyBadge(isDark, accentColor),
                ],
              ),
              const SizedBox(height: 7),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: accentColor.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: accentColor.withOpacity(0.18),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.alternate_email_rounded,
                      size: 15,
                      color: accentColor,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      groupHandle.startsWith('@')
                          ? groupHandle
                          : '@$groupHandle',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.1,
                        color: accentColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildGroupAvatar(
    String groupPic,
    bool isDark,
    Color accentColor,
  ) {
    final isAnonymous =
        (groupData?['type'] ?? '').toString().toLowerCase() == 'anonymous';

    return Container(
      width: 94,
      height: 94,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [
            accentColor,
            accentColor.withOpacity(0.45),
          ],
        ),
      ),
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF7F7F5),
        ),
        child: CircleAvatar(
          backgroundColor: isDark ? Colors.grey.shade900 : Colors.grey.shade200,
          backgroundImage: groupPic.isNotEmpty ? NetworkImage(groupPic) : null,
          child: groupPic.isEmpty
              ? Icon(
                  isAnonymous
                      ? Icons.visibility_off_rounded
                      : Icons.groups_rounded,
                  size: 42,
                  color: accentColor,
                )
              : null,
        ),
      ),
    );
  }

  Widget _postsStatWithBell(bool isDark) {
// final unread = _newPostsSinceVisit; // Temporarily unused
    final textColor = isDark ? Colors.white : Colors.black;

    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${groupData?['postsCount'] ?? 0}',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: textColor,
                ),
              ),
// Notification bell and unread count temporarily disabled.
/*
              ...[
                const SizedBox(width: 4),
                Tooltip(
                  message:
                      '$unread new post${unread == 1 ? '' : 's'} since your previous visit',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.notifications_active_rounded,
                        color: unread > 0
                            ? ThemeProvider.peach
                            : (isDark ? Colors.white38 : Colors.black38),
                        size: 14,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        unread > 99 ? '99+' : '$unread',
                        style: TextStyle(
                          color: unread > 0
                              ? ThemeProvider.peach
                              : (isDark ? Colors.white54 : Colors.black54),
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              */
            ],
          ),
          const SizedBox(height: 3),
          Text(
            'Posts',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: isDark ? Colors.white60 : Colors.black54,
            ),
          ),
        ],
      ),
    );
  }

  Widget _modernStat(
    dynamic value,
    String label,
    bool isDark, {
    bool isTextValue = false,
    VoidCallback? onTap,
  }) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Column(
          children: [
            Text(
              value.toString(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: isTextValue ? 14 : 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white60 : Colors.black54,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrivacyBadge(
    bool isDark,
    Color accentColor,
  ) {
    final type = (groupData?['type'] ?? 'public').toString().toLowerCase();
    final isPrivate = type == 'private';
    final isAnonymous = type == 'anonymous';

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 8,
        vertical: 4,
      ),
      decoration: BoxDecoration(
        color: accentColor.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isAnonymous
                ? Icons.visibility_off_rounded
                : (isPrivate
                    ? Icons.lock_outline_rounded
                    : Icons.public_rounded),
            size: 12,
            color: accentColor,
          ),
          const SizedBox(width: 4),
          Text(
            isAnonymous ? 'Anonymous' : (isPrivate ? 'PRIVATE' : 'PUBLIC'),
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
              color: accentColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupDescription(
    BuildContext context,
    bool isDark,
  ) {
    final description = groupData!['description'].toString();
    final accentColor = ThemeProvider.peach;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: 14,
        vertical: 13,
      ),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF151515) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withOpacity(0.06)
              : Colors.black.withOpacity(0.05),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            description,
            style: TextStyle(
              fontSize: 14,
              height: 1.45,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
          if (isAdmin) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withOpacity(0.04)
                    : Colors.black.withOpacity(0.025),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.tag_rounded,
                    size: 15,
                    color: isDark ? Colors.white54 : Colors.black45,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SelectableText(
                      widget.groupId,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white54 : Colors.black45,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActionButtons(
    BuildContext context,
    bool isDark,
    Color accentColor,
  ) {
    if (isAdmin) {
      return Row(
        children: [
          Expanded(
            child: _modernButton(
              context,
              icon: Icons.edit_rounded,
              label: 'Edit',
              onPressed: _openEditGroup,
              isPrimary: true,
            ),
          ),
          const SizedBox(width: 8),
// Owners cannot leave while owning the group; otherwise their group
// would remain without a functioning administrator.
          if ((groupData?['type'] ?? '').toString().toLowerCase() !=
              'anonymous')
            Expanded(
              child: _modernButton(
                context,
                icon: Icons.groups_2_rounded,
                label: 'Members',
                onPressed: _openGroupMembers,
                isPrimary: false,
              ),
            ),
          const SizedBox(width: 8),
          _notificationButton(isDark),
          const SizedBox(width: 8),
          _shareButton(context, isDark),
        ],
      );
    }

    final pending = !isMember && _joinRequestPending;
    return Row(
      children: [
        Expanded(
          child: _modernButton(
            context,
            icon: isMember
                ? Icons.logout_rounded
                : pending
                    ? Icons.schedule_rounded
                    : Icons.group_add_rounded,
            label: isMember
                ? 'Leave'
                : pending
                    ? 'Requested'
                    : 'Join',
            onPressed: _membershipBusy ? () {} : _toggleJoin,
            isPrimary: true,
          ),
        ),
        if ((groupData?['type'] ?? 'public').toString().toLowerCase() !=
            'anonymous') ...[
          const SizedBox(width: 8),
          Expanded(
            child: _modernButton(
              context,
              icon: Icons.groups_2_rounded,
              label: 'Members',
              onPressed: _openGroupMembers,
              isPrimary: false,
            ),
          ),
        ],
        const SizedBox(width: 8),
        _notificationButton(isDark),
        const SizedBox(width: 8),
        _shareButton(context, isDark),
      ],
    );
  }

  Widget _notificationButton(bool isDark) {
    final enabled = currentUser != null && (isMember || isAdmin);
    final muted = _groupNotificationMode == 'mute';
    final important = _groupNotificationMode == 'important';
    return Tooltip(
      message: muted
          ? 'Group muted'
          : important
              ? 'Important notifications only'
              : 'All group notifications',
      child: SizedBox(
        width: 48,
        height: 44,
        child: Material(
          color: isDark ? const Color(0xFF1A1A1A) : Colors.white,
          borderRadius: BorderRadius.circular(13),
          child: InkWell(
            borderRadius: BorderRadius.circular(13),
            onTap: isTogglingNotifications ? null : _openGroupNotificationMenu,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(13),
                border: Border.all(
                    color: !enabled || muted
                        ? (isDark ? Colors.white24 : Colors.black12)
                        : ThemeProvider.peach.withOpacity(0.65)),
              ),
              child: Center(
                  child: isTogglingNotifications
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(
                          muted
                              ? Icons.notifications_off_rounded
                              : important
                                  ? Icons.notification_important_rounded
                                  : Icons.notifications_active_rounded,
                          size: 20,
                          color: !enabled || muted
                              ? (isDark ? Colors.white54 : Colors.black45)
                              : ThemeProvider.peach)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _modernButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
    required bool isPrimary,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = ThemeProvider.peach;

    return SizedBox(
      height: 44,
      child: Material(
        color: isPrimary
            ? accentColor
            : isDark
                ? const Color(0xFF1A1A1A)
                : Colors.white,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(13),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: isPrimary
                    ? Colors.transparent
                    : isDark
                        ? Colors.white.withOpacity(0.08)
                        : Colors.black.withOpacity(0.07),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 17,
                  color: isPrimary
                      ? Colors.black
                      : isDark
                          ? Colors.white
                          : Colors.black,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: isPrimary
                          ? Colors.black
                          : isDark
                              ? Colors.white
                              : Colors.black,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _shareButton(
    BuildContext context,
    bool isDark,
  ) {
    return SizedBox(
      width: 48,
      height: 44,
      child: Material(
        color: isDark ? const Color(0xFF1A1A1A) : Colors.white,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: () async {
            final groupName =
                groupData?['groupName']?.toString() ?? 'WePree Group';

            final groupHandle = groupData?['groupHandle']?.toString() ?? '';

            final description = groupData?['description']?.toString() ??
                'Join this group on WePree!';

            final handle =
                groupHandle.startsWith('@') ? groupHandle : '@$groupHandle';

            final shareText = '''
Check out "$groupName" on WePree!

$handle

$description

Join or search for this group on WePree.

${Uri(scheme: 'https', host: 'wepreenoti.onrender.com', pathSegments: [
                  'group',
                  widget.groupId
                ])}
'''
                .trim();

            try {
              await Share.share(
                shareText,
                subject: 'Join $groupName on WePree',
              );
            } catch (e) {
              debugPrint('Error sharing group: $e');

              if (!context.mounted) return;

              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Unable to share this group. Please try again.',
                  ),
                ),
              );
            }
          },
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: isDark
                    ? Colors.white.withOpacity(0.08)
                    : Colors.black.withOpacity(0.07),
              ),
            ),
            child: Icon(
              Icons.share,
              size: 18,
              color: isDark ? Colors.white : Colors.black,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabs(
    BuildContext context,
    bool isDark,
    Color accentColor,
    Color cardColor,
  ) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF171717) : const Color(0xFFEDEDEB),
        borderRadius: BorderRadius.circular(15),
      ),
      child: TabBar(
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(11),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.25 : 0.06),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        labelColor: accentColor,
        unselectedLabelColor: isDark ? Colors.white54 : Colors.black45,
        labelStyle: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
        splashFactory: NoSplash.splashFactory,
        overlayColor: WidgetStateProperty.all(Colors.transparent),
        tabs: const [
          Tab(
            icon: Icon(Icons.grid_view_rounded, size: 18),
            text: 'Images',
            height: 54,
          ),
          Tab(
            icon: Icon(Icons.play_circle_outline_rounded, size: 18),
            text: 'Loops',
            height: 54,
          ),
          Tab(
            icon: Icon(Icons.format_quote_rounded, size: 18),
            text: 'Quotes',
            height: 54,
          ),
        ],
      ),
    );
  }

  String _makeGroupHandle(String name) {
    final cleaned = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');

    return cleaned.isEmpty ? 'group' : cleaned;
  }
}

// Deletes a group post only when the signed-in user authored it or admins
// its group. Security rules must independently enforce the same condition.
class _GroupPostDeletion {
  static bool canDelete(Map<String, dynamic> data, String adminId) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return uid != null && (uid == data['userId'] || uid == adminId);
  }

  static Future<void> _deleteNested(
    CollectionReference<Map<String, dynamic>> collection, {
    bool deleteReplies = false,
  }) async {
    while (true) {
      final docs = await collection.limit(50).get();
      if (docs.docs.isEmpty) break;
      for (final doc in docs.docs) {
        if (deleteReplies) {
          await _deleteNested(doc.reference.collection('replies'));
        }
        await doc.reference.delete();
      }
    }
  }

  static Future<void> confirmDelete(
    BuildContext context, {
    required DocumentSnapshot post,
    required String collection,
    required String groupId,
    required String adminId,
    required VoidCallback onDeleted,
  }) async {
    final data = post.data() as Map<String, dynamic>? ?? {};
    if (data['groupId'] != groupId || !canDelete(data, adminId)) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete post?'),
        content: const Text(
            'This will permanently remove this post and its comments. This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
// Re-read in case the author/group was modified since the grid loaded.
      final fresh = await post.reference.get();
      final freshData = fresh.data() as Map<String, dynamic>?;
      if (!fresh.exists ||
          freshData == null ||
          freshData['groupId'] != groupId ||
          !canDelete(freshData, adminId)) {
        throw StateError('You are not allowed to delete this post.');
      }
      await _deleteNested(
        FirebaseFirestore.instance
            .collection(collection)
            .doc(post.id)
            .collection('comments'),
        deleteReplies: true,
      );
      await post.reference.delete();
      onDeleted();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Post deleted.')),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unable to delete post: $error')),
        );
      }
    }
  }
}

class _GroupMediaGrid extends StatelessWidget {
  final String type;
  final String groupId;
  final String collection;
  final String adminId;
  final VoidCallback onDeleted;

  const _GroupMediaGrid({
    required this.type,
    required this.groupId,
    required this.collection,
    required this.adminId,
    required this.onDeleted,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = ThemeProvider.peach;

    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection(collection)
          .where('groupId', isEqualTo: groupId)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return Center(
            child: CircularProgressIndicator(color: accentColor),
          );
        }

        if (snapshot.hasError) {
          return _emptyGrid(
            context,
            icon: Icons.error_outline_rounded,
            title: 'Unable to load content',
            subtitle: 'Please try again later.',
          );
        }

        if (!snapshot.hasData) {
          return _emptyGrid(
            context,
            icon: Icons.grid_view_rounded,
            title: 'No posts yet',
            subtitle: 'Posts shared in this group will appear here.',
          );
        }

        final docs = snapshot.data!.docs;

        if (docs.isEmpty) {
          return _emptyGrid(
            context,
            icon: collection == 'posts'
                ? Icons.photo_library_outlined
                : Icons.play_circle_outline_rounded,
            title: collection == 'posts' ? 'No images yet' : 'No loops yet',
            subtitle: 'Content shared in this group will appear here.',
          );
        }

        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 18),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 7,
            crossAxisSpacing: 7,
          ),
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final data = docs[index].data() as Map<String, dynamic>;

            String url = '';

            if (data['imageUrl'] is String) {
              url = data['imageUrl'];
            } else if (data['videoUrl'] is String) {
              url = data['videoUrl'];
            } else if (data['mediaUrls'] is List &&
                (data['mediaUrls'] as List).isNotEmpty) {
              url = (data['mediaUrls'] as List).first.toString();
            }

            final canDelete = _GroupPostDeletion.canDelete(data, adminId);

            return ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Material(
                color:
                    isDark ? const Color(0xFF191919) : const Color(0xFFEAEAE8),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    InkWell(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PostFullScreen(
                              type: collection == 'posts'
                                  ? PostType.image
                                  : PostType.loop,
                              initialIndex: index,
                              posts: docs,
                              collectionPath: collection,
                            ),
                          ),
                        );
                      },
                      child: collection == 'posts'
                          ? (url.isEmpty
                              ? _mediaError(
                                  context,
                                  Icons.broken_image_outlined,
                                )
                              : Image.network(
                                  url,
                                  fit: BoxFit.cover,
                                  errorBuilder: (context, error, stackTrace) {
                                    return _mediaError(
                                      context,
                                      Icons.broken_image_outlined,
                                    );
                                  },
                                ))
                          : _VideoThumbnail(url: url),
                    ),
                    if (canDelete)
                      Positioned(
                        top: 2,
                        right: 2,
                        child: IconButton(
                          tooltip: 'Delete post',
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.white),
                          style: IconButton.styleFrom(
                              backgroundColor: Colors.black54),
                          onPressed: () => _GroupPostDeletion.confirmDelete(
                            context,
                            post: docs[index],
                            collection: collection,
                            groupId: groupId,
                            adminId: adminId,
                            onDeleted: onDeleted,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _emptyGrid(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = ThemeProvider.peach;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: accentColor.withOpacity(0.10),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: accentColor, size: 27),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: isDark ? Colors.white54 : Colors.black45,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mediaError(
    BuildContext context,
    IconData icon,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      color: isDark ? const Color(0xFF191919) : const Color(0xFFEAEAE8),
      child: Icon(
        icon,
        color: isDark ? Colors.white30 : Colors.black26,
      ),
    );
  }
}

class _GroupQuoteList extends StatelessWidget {
  final String groupId;
  final String groupName;
  final bool isAnonymous;
  final String adminId;
  final VoidCallback onDeleted;

  const _GroupQuoteList({
    required this.groupId,
    required this.groupName,
    required this.isAnonymous,
    required this.adminId,
    required this.onDeleted,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = ThemeProvider.peach;

    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('quotes')
          .where('groupId', isEqualTo: groupId)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return Center(
            child: CircularProgressIndicator(color: accentColor),
          );
        }

        if (snapshot.hasError) {
          return Center(
            child: Text(
              'Unable to load quotes.',
              style: TextStyle(
                color: isDark ? Colors.white70 : Colors.black54,
              ),
            ),
          );
        }

        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(30),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      color: accentColor.withOpacity(0.10),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.format_quote_rounded,
                      color: accentColor,
                      size: 27,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'No quotes yet',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : Colors.black,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Quotes shared in this group will appear here.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white54 : Colors.black45,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        final docs = snapshot.data!.docs;

        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final doc = docs[index];
            final data = doc.data() as Map<String, dynamic>;
            final quote = (data['text'] ?? '').toString().trim();
            final canDelete = _GroupPostDeletion.canDelete(data, adminId);
            final groupType = (data['groupType'] ?? data['type'] ?? '')
                .toString()
                .toLowerCase();
            final handle = (data['userHandle'] ?? data['user'] ?? '')
                .toString()
                .trim()
                .replaceFirst(RegExp(r'^@+'), '');
            final showAuthor = !isAnonymous &&
                data['showHandle'] == true &&
                groupType != 'anonymous' &&
                handle.isNotEmpty &&
                handle != 'Guest';
            final date = data['timestamp'] is Timestamp
                ? (data['timestamp'] as Timestamp).toDate()
                : null;
            final dateLabel =
                date == null ? '' : '${date.day}/${date.month}/${date.year}';
            final cardGradient = isDark
                ? const [Color(0xFF241C1D), Color(0xFF151515)]
                : const [Color(0xFFFFF1E9), Color(0xFFFFFAF6)];
            final ink = isDark ? Colors.white : const Color(0xFF302622);

            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Material(
                color: isDark ? const Color(0xFF171717) : Colors.white,
                borderRadius: BorderRadius.circular(22),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PostFullScreen(
                          type: PostType.quote,
                          initialIndex: index,
                          posts: docs,
                          collectionPath: 'quotes',
                        ),
                      ),
                    );
                  },
                  child: Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(minHeight: 185),
                    padding: const EdgeInsets.fromLTRB(20, 17, 18, 15),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: cardGradient,
                      ),
                      border: Border.all(
                        color: accentColor.withOpacity(isDark ? .20 : .26),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: accentColor.withOpacity(.14),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                'WEPREE  /  QUOTE',
                                style: TextStyle(
                                  color: accentColor,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.1,
                                ),
                              ),
                            ),
                            const Spacer(),
                            if (canDelete)
                              IconButton(
                                tooltip: 'Delete quote',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: Colors.redAccent,
                                  size: 21,
                                ),
                                onPressed: () =>
                                    _GroupPostDeletion.confirmDelete(
                                  context,
                                  post: doc,
                                  collection: 'quotes',
                                  groupId: groupId,
                                  adminId: adminId,
                                  onDeleted: onDeleted,
                                ),
                              )
                            else
                              Icon(Icons.open_in_full_rounded,
                                  size: 17, color: ink.withOpacity(.55)),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Icon(Icons.format_quote_rounded,
                            size: 32, color: accentColor.withOpacity(.82)),
                        const SizedBox(height: 2),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            quote,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w600,
                              height: 1.45,
                              letterSpacing: -.25,
                              color: ink,
                            ),
                          ),
                        ),
                        const SizedBox(height: 17),
                        Row(
                          children: [
                            Container(
                              height: 2,
                              width: 20,
                              decoration: BoxDecoration(
                                color: accentColor,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (showAuthor)
                              Flexible(
                                child: Text(
                                  '@$handle',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.blue,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              )
                            else
                              Text(
                                isAnonymous || groupType == 'anonymous'
                                    ? groupName
                                    : 'Community quote',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: ink.withOpacity(.58),
                                ),
                              ),
                            const Spacer(),
                            if (dateLabel.isNotEmpty)
                              Text(
                                dateLabel,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: ink.withOpacity(.55),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _VideoThumbnail extends StatefulWidget {
  final String url;

  const _VideoThumbnail({
    required this.url,
  });

  @override
  State<_VideoThumbnail> createState() => _VideoThumbnailState();
}

class _VideoThumbnailState extends State<_VideoThumbnail> {
  VideoPlayerController? _controller;

  @override
  void initState() {
    super.initState();
    _initializeVideo();
  }

  @override
  void didUpdateWidget(covariant _VideoThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.url != widget.url) {
      _disposeController();
      _initializeVideo();
    }
  }

  void _initializeVideo() {
    if (widget.url.isEmpty) return;

    final controller = VideoPlayerController.networkUrl(
      Uri.parse(widget.url),
    );

    _controller = controller;

    controller.initialize().then((_) {
      if (!mounted || _controller != controller) return;
      setState(() {});
    }).catchError((error) {
      debugPrint('Video thumbnail error: $error');
    });
  }

  void _disposeController() {
    final controller = _controller;
    _controller = null;
    controller?.dispose();
  }

  @override
  void dispose() {
    _disposeController();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (_controller == null || !_controller!.value.isInitialized) {
      return Container(
        color: isDark ? const Color(0xFF191919) : const Color(0xFFEAEAE8),
        child: Center(
          child: Icon(
            Icons.play_circle_outline_rounded,
            color: isDark ? Colors.white30 : Colors.black26,
            size: 28,
          ),
        ),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: _controller!.value.size.width,
            height: _controller!.value.size.height,
            child: VideoPlayer(_controller!),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.black.withOpacity(0.18),
              ],
            ),
          ),
        ),
        const Center(
          child: Icon(
            Icons.play_circle_fill_rounded,
            color: Colors.white,
            size: 34,
          ),
        ),
      ],
    );
  }
}
