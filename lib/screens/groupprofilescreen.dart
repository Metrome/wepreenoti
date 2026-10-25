import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/creategroup.dart';
import 'package:wepree_beta_3/screens/groupmembersscreen.dart';
import 'package:wepree_beta_3/widgets/postfullscreen.dart';
import 'package:cloud_functions/cloud_functions.dart';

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

  bool isGroupNotificationsEnabled = false;
  bool isTogglingNotifications = false;

  @override
  void initState() {
    super.initState();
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

      final memberStatus =
          currentUser != null && members.contains(currentUser!.uid);

      final groupName = data['groupName']?.toString().trim().isNotEmpty == true
          ? data['groupName'].toString()
          : 'No Name';

      final storedHandle = data['groupHandle']?.toString().trim() ?? '';

      final groupHandle =
          storedHandle.isNotEmpty ? storedHandle : _makeGroupHandle(groupName);

      bool notificationsEnabled = false;

      if (currentUser != null) {
        final userDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(currentUser!.uid)
            .get();

        final userData = userDoc.data() ?? {};
        final rawNotifications = userData['groupNotifications'];

        if (rawNotifications is Map) {
          notificationsEnabled = rawNotifications[widget.groupId] == true;
        }
      }

      if (!mounted) return;

      setState(() {
        isMember = memberStatus;
        isGroupNotificationsEnabled = notificationsEnabled;

        groupData = {
          'groupName': groupName,
          'groupHandle': groupHandle,
          'description': data['description'] ?? 'No description.',
          'groupPic': data['groupPic'] ?? '',
          'category': data['category'] ?? 'General',
          'membersCount': members.length,
          'postsCount': totalPosts,
          'adminId': data['adminId'] ?? '',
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

  Future<void> _toggleJoin() async {
    if (currentUser == null) return;

    final userRef =
        FirebaseFirestore.instance.collection('users').doc(currentUser!.uid);

    final groupRef =
        FirebaseFirestore.instance.collection('groups').doc(widget.groupId);

    try {
      if (isMember) {
        await groupRef.update({
          'members': FieldValue.arrayRemove([currentUser!.uid]),
        });

        await userRef.update({
          'groups': FieldValue.arrayRemove([widget.groupId]),
        });
      } else {
        await groupRef.update({
          'members': FieldValue.arrayUnion([currentUser!.uid]),
        });

        await userRef.update({
          'groups': FieldValue.arrayUnion([widget.groupId]),
        });
      }

      await _fetchGroupData();
    } catch (e) {
      debugPrint('Error updating group membership: $e');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isMember ? 'Unable to leave group.' : 'Unable to join group.',
          ),
        ),
      );
    }
  }

  Future<void> _toggleGroupNotifications() async {
    if (currentUser == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sign in to manage group notifications.'),
        ),
      );
      return;
    }

    if (!isMember && !isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Join this group to enable notifications.'),
        ),
      );
      return;
    }

    if (isTogglingNotifications) return;

    final newValue = !isGroupNotificationsEnabled;

    setState(() {
      isTogglingNotifications = true;
    });

    try {
      final userRef =
          FirebaseFirestore.instance.collection('users').doc(currentUser!.uid);

      await userRef.update({
        FieldPath.fromString(
          'groupNotifications.${widget.groupId}',
        ): newValue,
      });

      if (!mounted) return;

      setState(() {
        isGroupNotificationsEnabled = newValue;
        isTogglingNotifications = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            newValue
                ? 'Group notifications enabled.'
                : 'Group notifications disabled.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      debugPrint('Error updating group notifications: $e');

      if (!mounted) return;

      setState(() {
        isTogglingNotifications = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Unable to update notifications. Please try again.',
          ),
        ),
      );
    }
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


  Future<void> _deleteGroup() async {
    if (currentUser == null || !isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only the group admin can delete this group.'),
        ),
      );
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Group'),
        content: const Text(
          'Permanently delete this group and all its '
              'content? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(true),
            child: const Text(
              'Delete',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    bool loadingDialogOpen = false;

    try {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(
          child: CircularProgressIndicator(),
        ),
      );

      loadingDialogOpen = true;

      final callable = FirebaseFunctions.instance
          .httpsCallable('deleteGroup');

      final result = await callable.call({
        'groupId': widget.groupId,
      });

      final data = Map<String, dynamic>.from(result.data as Map);

      if (data['success'] != true) {
        throw Exception('Group deletion was not confirmed.');
      }

      if (!mounted) return;

      Navigator.of(context, rootNavigator: true).pop();
      loadingDialogOpen = false;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Group deleted successfully.'),
        ),
      );

      Navigator.of(context).pop(true);

    } on FirebaseFunctionsException catch (e) {
      debugPrint(
        'Delete group function error: ${e.code} - ${e.message}',
      );

      if (!mounted) return;

      if (loadingDialogOpen) {
        Navigator.of(context, rootNavigator: true).pop();
        loadingDialogOpen = false;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Group deletion failed: ${e.message ?? e.code}',
          ),
        ),
      );

    } catch (e) {
      debugPrint('Group deletion error: $e');

      if (!mounted) return;

      if (loadingDialogOpen) {
        Navigator.of(context, rootNavigator: true).pop();
        loadingDialogOpen = false;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Group deletion failed: $e')),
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

  void _openGroupMembers() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupMembersScreen(
          groupId: widget.groupId,
        ),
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
              IconButton(
                tooltip: 'Manage members',
                icon: Icon(
                  Icons.groups_2_rounded,
                  color: isDark ? Colors.white : Colors.black,
                ),
                onPressed: _openGroupMembers,
              ),
              IconButton(
                tooltip: 'Delete group',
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
                  ),
                  _GroupMediaGrid(
                    type: 'loop',
                    groupId: widget.groupId,
                    collection: 'loops',
                  ),
                  _GroupQuoteList(groupId: widget.groupId),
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
                  _modernStat(
                    groupData!['postsCount'],
                    'Posts',
                    isDark,
                  ),
                  _modernStat(
                    groupData!['membersCount'],
                    'Members',
                    isDark,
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
                  Icons.groups_rounded,
                  size: 42,
                  color: accentColor,
                )
              : null,
        ),
      ),
    );
  }

  Widget _modernStat(
    dynamic value,
    String label,
    bool isDark, {
    bool isTextValue = false,
  }) {
    return Expanded(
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
    );
  }

  Widget _buildPrivacyBadge(
    bool isDark,
    Color accentColor,
  ) {
    final isPrivate = groupData!['type'].toString().toLowerCase() == 'private';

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
            isPrivate ? Icons.lock_outline_rounded : Icons.public_rounded,
            size: 12,
            color: accentColor,
          ),
          const SizedBox(width: 4),
          Text(
            isPrivate ? 'PRIVATE' : 'PUBLIC',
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
          Expanded(
            child: _modernButton(
              context,
              icon: Icons.group_remove_rounded,
              label: 'Leave',
              onPressed: _toggleJoin,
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

    return Row(
      children: [
        Expanded(
          child: _modernButton(
            context,
            icon: isMember ? Icons.logout_rounded : Icons.group_add_rounded,
            label: isMember ? 'Leave' : 'Join',
            onPressed: _toggleJoin,
            isPrimary: true,
          ),
        ),
        const SizedBox(width: 8),
        _notificationButton(isDark),
        const SizedBox(width: 8),
        _shareButton(context, isDark),
      ],
    );
  }

  Widget _notificationButton(bool isDark) {
    final accentColor = ThemeProvider.peach;
    final canToggle = currentUser != null && (isMember || isAdmin);

    return Tooltip(
      message: isGroupNotificationsEnabled
          ? 'Turn off group notifications'
          : 'Turn on group notifications',
      child: SizedBox(
        width: 48,
        height: 44,
        child: Material(
          color: isDark ? const Color(0xFF1A1A1A) : Colors.white,
          borderRadius: BorderRadius.circular(13),
          child: InkWell(
            borderRadius: BorderRadius.circular(13),
            onTap: isTogglingNotifications || !canToggle
                ? null
                : _toggleGroupNotifications,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(13),
                border: Border.all(
                  color: isGroupNotificationsEnabled
                      ? accentColor.withOpacity(0.65)
                      : isDark
                          ? Colors.white.withOpacity(0.08)
                          : Colors.black.withOpacity(0.07),
                ),
              ),
              child: Center(
                child: isTogglingNotifications
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: accentColor,
                        ),
                      )
                    : Icon(
                        isGroupNotificationsEnabled
                            ? Icons.notifications_active_rounded
                            : Icons.notifications_none_rounded,
                        size: 20,
                        color: isGroupNotificationsEnabled
                            ? accentColor
                            : isDark
                                ? Colors.white
                                : Colors.black,
                      ),
              ),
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

Group ID: ${widget.groupId}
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

class _GroupMediaGrid extends StatelessWidget {
  final String type;
  final String groupId;
  final String collection;

  const _GroupMediaGrid({
    required this.type,
    required this.groupId,
    required this.collection,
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

            return ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Material(
                color:
                    isDark ? const Color(0xFF191919) : const Color(0xFFEAEAE8),
                child: InkWell(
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

  const _GroupQuoteList({
    required this.groupId,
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
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final data = docs[index].data() as Map<String, dynamic>;
            final text = data['text']?.toString() ?? '';

            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Material(
                color: isDark ? const Color(0xFF171717) : Colors.white,
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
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
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withOpacity(0.05)
                            : Colors.black.withOpacity(0.04),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 4,
                          constraints: const BoxConstraints(minHeight: 45),
                          decoration: BoxDecoration(
                            color: accentColor,
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            text,
                            style: TextStyle(
                              fontSize: 16,
                              height: 1.5,
                              fontWeight: FontWeight.w500,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          Icons.format_quote_rounded,
                          size: 22,
                          color: accentColor.withOpacity(0.5),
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
