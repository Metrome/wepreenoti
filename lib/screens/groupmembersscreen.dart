
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';

class GroupMembersScreen extends StatefulWidget {
  final String groupId;

  const GroupMembersScreen({
    super.key,
    required this.groupId,
  });

  @override
  State<GroupMembersScreen> createState() =>
      _GroupMembersScreenState();
}

class _GroupMembersScreenState extends State<GroupMembersScreen> {
  final TextEditingController _searchController =
  TextEditingController();

  String _searchQuery = '';
  String? _busyUid;

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _groupStream;
  final Map<String, Future<DocumentSnapshot<Map<String, dynamic>>>> _memberFutures = {};
  final Map<String, Map<String, dynamic>> _memberData = {};
  final Set<String> _memberLoadsStarted = {};

  Future<DocumentSnapshot<Map<String, dynamic>>> _memberFuture(String uid) {
    return _memberFutures.putIfAbsent(
      uid,
          () => _db.collection('users').doc(uid).get(),
    );
  }

  void _ensureMemberDataLoaded(List<String> memberUids) {
    for (final uid in memberUids) {
      if (_memberData.containsKey(uid) || !_memberLoadsStarted.add(uid)) {
        continue;
      }

      _memberFuture(uid).then((snapshot) {
        if (!mounted) return;
        _memberData[uid] = snapshot.data() ?? <String, dynamic>{};
        setState(() {});
      }).catchError((Object error) {
        debugPrint('Unable to load member $uid: $error');
        if (!mounted) return;
        _memberData[uid] = <String, dynamic>{};
        setState(() {});
      });
    }
  }

  String _displayNameFor(String uid) {
    final data = _memberData[uid] ?? const <String, dynamic>{};
    return (data['userName'] ?? data['displayName'] ?? data['name'] ??
        data['username'] ?? 'WePree Member').toString();
  }

  String _handleFor(String uid) {
    final data = _memberData[uid] ?? const <String, dynamic>{};
    final handle = (data['handle'] ?? data['userHandle'] ??
        data['username'] ?? '').toString().trim();
    return handle.startsWith('@') ? handle.substring(1).toLowerCase() : handle.toLowerCase();
  }

  @override
  void initState() {
    super.initState();
    // Keep the same stream while typing so StreamBuilder does not restart
    // loading or disrupt the search field's focus on every keystroke.
    _groupStream = _db.collection('groups').doc(widget.groupId).snapshots();
  }

  String? get _currentUid =>
      FirebaseAuth.instance.currentUser?.uid;

  List<String> _adminsFrom(Map<String, dynamic> group) {
    final admins = <String>[];
    final owner = (group['adminId'] ?? '').toString();
    if (owner.isNotEmpty) admins.add(owner);
    final storedAdmins = group['adminIds'];
    if (storedAdmins is List) {
      for (final value in storedAdmins) {
        final uid = value.toString();
        if (uid.isNotEmpty && !admins.contains(uid)) admins.add(uid);
      }
    }
    return admins;
  }

  Color get _accent => ThemeProvider.peach;

  bool get _isDark =>
      Theme.of(context).brightness == Brightness.dark;

  Color get _background =>
      _isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF7F7F5);

  Color get _card =>
      _isDark ? const Color(0xFF171717) : Colors.white;

  Color get _primaryText =>
      _isDark ? Colors.white : Colors.black;

  Color get _secondaryText =>
      _isDark ? Colors.white60 : Colors.black54;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _removeMember(
      String uid,
      String displayName,
      ) async {
    final currentUid = _currentUid;

    if (currentUid == null || uid == currentUid) {
      _showMessage('You cannot remove yourself as the admin.');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _card,
        title: Text(
          'Remove member?',
          style: TextStyle(color: _primaryText),
        ),
        content: Text(
          'Remove $displayName from this group? '
              'They will lose their group membership.',
          style: TextStyle(color: _secondaryText),
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, false),
            child: Text(
              'Cancel',
              style: TextStyle(color: _secondaryText),
            ),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, true),
            child: const Text(
              'Remove',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _busyUid = uid);

    try {
      final groupRef = _db.collection('groups').doc(widget.groupId);
      final userRef = _db.collection('users').doc(uid);

      // Recheck the admin and membership before changing anything.
      await _db.runTransaction((transaction) async {
        final groupSnapshot = await transaction.get(groupRef);

        if (!groupSnapshot.exists) {
          throw Exception('Group not found.');
        }

        final group = groupSnapshot.data()!;
        final members = List<String>.from(group['members'] ?? []);

        if (!_adminsFrom(group).contains(currentUid)) {
          throw Exception('Only a group admin can remove members.');
        }

        if (_adminsFrom(group).contains(uid)) {
          throw Exception('Remove admin privileges before removing this member.');
        }

        if (!members.contains(uid)) {
          throw Exception('This user is no longer a member.');
        }

        // Read every document before making transaction writes.
        final userSnapshot = await transaction.get(userRef);

        transaction.update(groupRef, {
          'members': FieldValue.arrayRemove([uid]),
        });

        // Keep the user's group list synchronized if the user document exists.
        if (userSnapshot.exists) {
          transaction.update(userRef, {
            'groups': FieldValue.arrayRemove([widget.groupId]),
          });
        }
      });

      _showMessage('$displayName was removed from the group.');
    } catch (e) {
      debugPrint('Remove member error: $e');
      _showMessage(
        e.toString().contains('permission-denied')
            ? 'Permission denied. Check your Firestore rules.'
            : 'Unable to remove member. Please try again.',
      );
    } finally {
      if (mounted) setState(() => _busyUid = null);
    }
  }

  Future<void> _timeoutMember(
      String uid,
      String displayName,
      Duration duration,
      ) async {
    final currentUid = _currentUid;
    if (currentUid == null || uid == currentUid) return;
    setState(() => _busyUid = uid);
    try {
      final groupRef = _db.collection('groups').doc(widget.groupId);
      final expiry = Timestamp.fromDate(DateTime.now().add(duration));
      await _db.runTransaction((transaction) async {
        final snapshot = await transaction.get(groupRef);
        if (!snapshot.exists) throw Exception('Group not found.');
        final group = snapshot.data()!;
        final members = List<String>.from(group['members'] ?? []);
        final admins = _adminsFrom(group);
        if (!admins.contains(currentUid)) {
          throw Exception('Only a group admin can timeout members.');
        }
        if (!members.contains(uid)) throw Exception('This user is no longer a member.');
        if (admins.contains(uid)) throw Exception('Admins cannot be timed out.');
        final timeouts = Map<String, dynamic>.from(group['messageTimeouts'] ?? {});
        timeouts[uid] = expiry;
        transaction.update(groupRef, {'messageTimeouts': timeouts});
      });
      final label = duration.inDays >= 7
          ? '7 days'
          : duration.inHours >= 24
          ? '24 hours'
          : '1 hour';
      _showMessage('$displayName cannot send group messages for $label.');
    } catch (e) {
      debugPrint('Timeout member error: $e');
      _showMessage('Unable to timeout this member. Check your permissions.');
    } finally {
      if (mounted) setState(() => _busyUid = null);
    }
  }

  Future<void> _removeMessageTimeout(String uid, String displayName) async {
    final currentUid = _currentUid;
    if (currentUid == null) return;
    setState(() => _busyUid = uid);
    try {
      final groupRef = _db.collection('groups').doc(widget.groupId);
      await _db.runTransaction((transaction) async {
        final snapshot = await transaction.get(groupRef);
        if (!snapshot.exists) throw Exception('Group not found.');
        final group = snapshot.data()!;
        if (!_adminsFrom(group).contains(currentUid)) {
          throw Exception('Only a group admin can lift timeouts.');
        }
        final timeouts = Map<String, dynamic>.from(group['messageTimeouts'] ?? {});
        timeouts.remove(uid);
        transaction.update(groupRef, {'messageTimeouts': timeouts});
      });
      _showMessage('$displayName can send group messages again.');
    } catch (e) {
      debugPrint('Lift timeout error: $e');
      _showMessage('Unable to lift this message timeout.');
    } finally {
      if (mounted) setState(() => _busyUid = null);
    }
  }

  Future<void> _setPostingRestriction(
      String uid,
      String displayName, {
        required bool restrict,
      }) async {
    final currentUid = _currentUid;
    if (currentUid == null || uid == currentUid) return;
    setState(() => _busyUid = uid);
    try {
      final groupRef = _db.collection('groups').doc(widget.groupId);
      await _db.runTransaction((transaction) async {
        final snapshot = await transaction.get(groupRef);
        if (!snapshot.exists) throw Exception('Group not found.');
        final group = snapshot.data()!;
        final members = List<String>.from(group['members'] ?? []);
        final admins = _adminsFrom(group);
        if (!admins.contains(currentUid)) {
          throw Exception('Only a group admin can restrict posting.');
        }
        if (!members.contains(uid)) throw Exception('This user is no longer a member.');
        if (admins.contains(uid)) throw Exception('Admins cannot be restricted.');
        final restricted = List<String>.from(group['postingRestrictedMembers'] ?? []);
        if (restrict) {
          if (!restricted.contains(uid)) restricted.add(uid);
        } else {
          restricted.remove(uid);
        }
        transaction.update(groupRef, {'postingRestrictedMembers': restricted});
      });
      _showMessage(restrict
          ? '$displayName can no longer post in this group.'
          : '$displayName can post in this group again.');
    } catch (e) {
      debugPrint('Posting restriction error: $e');
      _showMessage('Unable to update this member’s posting restriction.');
    } finally {
      if (mounted) setState(() => _busyUid = null);
    }
  }

  Future<void> _showTimeoutDialog(String uid, String displayName) async {
    final duration = await showDialog<Duration>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _card,
        title: Text('Timeout $displayName?', style: TextStyle(color: _primaryText)),
        content: Text(
          'Choose how long this member should be unable to send group messages.',
          style: TextStyle(color: _secondaryText),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text('Cancel', style: TextStyle(color: _secondaryText)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, const Duration(hours: 1)),
            child: Text('1 hour', style: TextStyle(color: _accent)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, const Duration(hours: 24)),
            child: Text('24 hours', style: TextStyle(color: _accent)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, const Duration(days: 7)),
            child: Text('7 days', style: TextStyle(color: _accent)),
          ),
        ],
      ),
    );
    if (duration != null && mounted) {
      await _timeoutMember(uid, displayName, duration);
    }
  }

  Future<void> _makeAdmin(String uid, String displayName) async {
    final currentUid = _currentUid;
    if (currentUid == null || uid == currentUid) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _card,
        title: Text('Make group admin?', style: TextStyle(color: _primaryText)),
        content: Text(
          'Give $displayName admin permissions? A group can have at most 3 admins.',
          style: TextStyle(color: _secondaryText),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text('Cancel', style: TextStyle(color: _secondaryText))),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text('Make admin', style: TextStyle(color: _accent, fontWeight: FontWeight.bold))),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busyUid = uid);

    try {
      final groupRef = _db.collection('groups').doc(widget.groupId);
      await _db.runTransaction((transaction) async {
        final snapshot = await transaction.get(groupRef);
        if (!snapshot.exists) throw Exception('Group not found.');
        final group = snapshot.data()!;
        final members = List<String>.from(group['members'] ?? []);
        final admins = _adminsFrom(group);
        if (!admins.contains(currentUid)) throw Exception('Only a group admin can manage admins.');
        if (!members.contains(uid)) throw Exception('The new admin must be a group member.');
        if (admins.contains(uid)) throw Exception('This member is already an admin.');
        if (admins.length >= 3) throw Exception('A group can have at most 3 admins.');
        admins.add(uid);
        transaction.update(groupRef, {'adminIds': admins});
      });
      _showMessage('$displayName is now a group admin.');
    } catch (e) {
      debugPrint('Make admin error: $e');
      final message = e.toString();
      _showMessage(message.contains('at most 3 admins')
          ? 'A group can have at most 3 admins.'
          : message.contains('already an admin')
          ? 'This member is already an admin.'
          : 'Unable to make this member an admin. Check your permissions.');
    } finally {
      if (mounted) setState(() => _busyUid = null);
    }
  }

  Future<void> _removeAdmin(String uid, String displayName) async {
    final currentUid = _currentUid;
    if (currentUid == null || uid == currentUid) {
      _showMessage('You cannot remove your own admin role here.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _card,
        title: Text('Remove admin role?', style: TextStyle(color: _primaryText)),
        content: Text('Remove admin permissions from $displayName?', style: TextStyle(color: _secondaryText)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text('Cancel', style: TextStyle(color: _secondaryText))),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Remove admin', style: TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busyUid = uid);
    try {
      final groupRef = _db.collection('groups').doc(widget.groupId);
      await _db.runTransaction((transaction) async {
        final snapshot = await transaction.get(groupRef);
        if (!snapshot.exists) throw Exception('Group not found.');
        final group = snapshot.data()!;
        final admins = _adminsFrom(group);
        if (!admins.contains(currentUid)) throw Exception('Only a group admin can manage admins.');
        if (uid == (group['adminId'] ?? '').toString()) {
          throw Exception('The original group owner cannot be demoted here.');
        }
        if (!admins.contains(uid)) throw Exception('This member is not an admin.');
        admins.remove(uid);
        transaction.update(groupRef, {'adminIds': admins});
      });
      _showMessage('Admin permissions removed from $displayName.');
    } catch (e) {
      debugPrint('Remove admin error: $e');
      _showMessage(e.toString().contains('original group owner')
          ? 'Transfer group ownership before removing the original owner.'
          : 'Unable to remove admin permissions. Check your permissions.');
    } finally {
      if (mounted) setState(() => _busyUid = null);
    }
  }

  void _showMemberActions(
      String uid,
      String displayName,
      bool isAdmin,
      int adminCount,
      bool isTimedOut,
      bool isPostingRestricted,
      ) {
    if (uid == _currentUid) return;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _card,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(displayName, style: TextStyle(
                color: _primaryText, fontSize: 18, fontWeight: FontWeight.w800,
              )),
              const SizedBox(height: 14),
              if (isAdmin)
                ListTile(
                  leading: const Icon(Icons.admin_panel_settings_outlined, color: Colors.redAccent),
                  title: const Text('Remove admin role', style: TextStyle(color: Colors.redAccent)),
                  subtitle: Text('Keep this person in the group as a member.', style: TextStyle(color: _secondaryText)),
                  onTap: () { Navigator.pop(sheetContext); _removeAdmin(uid, displayName); },
                )
              else ...[
                ListTile(
                  leading: Icon(isTimedOut ? Icons.timer_off_outlined : Icons.timer_outlined, color: _accent),
                  title: Text(isTimedOut ? 'Lift message timeout' : 'Timeout member', style: TextStyle(color: _primaryText)),
                  subtitle: Text(isTimedOut ? 'Allow this member to message again.' : 'Block group messages for 1 hour, 24 hours, or 7 days.', style: TextStyle(color: _secondaryText)),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    if (isTimedOut) {
                      _removeMessageTimeout(uid, displayName);
                    } else {
                      _showTimeoutDialog(uid, displayName);
                    }
                  },
                ),
                ListTile(
                  leading: Icon(isPostingRestricted ? Icons.post_add : Icons.block, color: _accent),
                  title: Text(isPostingRestricted ? 'Allow posting' : 'Restrict posting', style: TextStyle(color: _primaryText)),
                  subtitle: Text(isPostingRestricted ? 'Allow this member to post again.' : 'Prevent this member from creating group posts.', style: TextStyle(color: _secondaryText)),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _setPostingRestriction(uid, displayName, restrict: !isPostingRestricted);
                  },
                ),
                ListTile(
                  leading: Icon(Icons.admin_panel_settings_outlined, color: _accent),
                  title: Text('Make group admin', style: TextStyle(color: _primaryText)),
                  subtitle: Text(adminCount >= 3 ? 'Admin limit reached (3/3).' : 'Promote this member to admin. ($adminCount/3 admins)', style: TextStyle(color: _secondaryText)),
                  enabled: adminCount < 3,
                  onTap: adminCount >= 3 ? null : () { Navigator.pop(sheetContext); _makeAdmin(uid, displayName); },
                ),
              ],
              if (!isAdmin)
                ListTile(
                  leading: const Icon(Icons.person_remove_outlined, color: Colors.redAccent),
                  title: const Text('Remove from group', style: TextStyle(color: Colors.redAccent)),
                  onTap: () { Navigator.pop(sheetContext); _removeMember(uid, displayName); },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMemberTile(
      String uid,
      List<String> adminUids,
      int adminCount,
      Map<String, dynamic> messageTimeouts,
      Set<String> postingRestrictedMembers,
      ) {
    return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      future: _memberFuture(uid),
      builder: (context, snapshot) {
        final data = snapshot.data?.data() ?? {};

        // Adjust these fallbacks if your user schema uses different keys.
        final name = (data['userName'] ??
            data['displayName'] ??
            data['username'] ??
            data['name'] ??
            '')
            .toString();

        final handle = (data['handle'] ??
            data['userHandle'] ??
            data['username'] ??
            '')
            .toString();

        final photo = (data['profilePic'] ??
            data['photoURL'] ??
            data['photoUrl'] ??
            '')
            .toString();

        final isAdmin = adminUids.contains(uid);
        final isYou = uid == _currentUid;
        final isBusy = _busyUid == uid;
        final timeoutValue = messageTimeouts[uid];
        final timeoutExpiry = timeoutValue is Timestamp ? timeoutValue.toDate() : null;
        final isTimedOut = !isAdmin && timeoutExpiry != null && timeoutExpiry.isAfter(DateTime.now());
        final isPostingRestricted = !isAdmin && postingRestrictedMembers.contains(uid);

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: _card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _isDark
                  ? Colors.white.withOpacity(0.06)
                  : Colors.black.withOpacity(0.05),
            ),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 13,
              vertical: 5,
            ),
            leading: CircleAvatar(
              radius: 25,
              backgroundColor: _accent.withOpacity(0.14),
              backgroundImage: photo.isNotEmpty
                  ? NetworkImage(photo)
                  : null,
              child: photo.isEmpty
                  ? Icon(
                Icons.person_rounded,
                color: _accent,
              )
                  : null,
            ),
            title: Row(
              children: [
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _primaryText,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                ),
                if (isYou) ...[
                  const SizedBox(width: 6),
                  Text(
                    '(You)',
                    style: TextStyle(
                      color: _secondaryText,
                      fontSize: 11,
                    ),
                  ),
                ],
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (handle.isNotEmpty)
                  Text(
                    handle.startsWith('@') ? handle : '@$handle',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _secondaryText,
                      fontSize: 12,
                    ),
                  ),
                if (isAdmin)
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: _accent.withOpacity(0.13),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        'GROUP ADMIN',
                        style: TextStyle(
                          color: _accent,
                          fontWeight: FontWeight.w800,
                          fontSize: 9,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            trailing: isBusy
                ? SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: _accent,
              ),
            )
                : isYou
                ? Icon(
              Icons.verified_user_outlined,
              color: _accent,
              size: 21,
            )
                : IconButton(
              tooltip: 'Member actions',
              icon: Icon(
                Icons.more_vert_rounded,
                color: _secondaryText,
              ),
              onPressed: () => _showMemberActions(
                uid, name, isAdmin, adminCount, isTimedOut, isPostingRestricted,
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _background,
      appBar: AppBar(
        backgroundColor: _background,
        elevation: 0,
        title: Text(
          'Group members',
          style: TextStyle(
            color: _primaryText,
            fontWeight: FontWeight.w800,
          ),
        ),
        iconTheme: IconThemeData(color: _primaryText),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _groupStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return Center(
              child: CircularProgressIndicator(color: _accent),
            );
          }

          if (snapshot.hasError || !snapshot.hasData ||
              !snapshot.data!.exists) {
            return Center(
              child: Text(
                'Unable to load group members.',
                style: TextStyle(color: _secondaryText),
              ),
            );
          }

          final group = snapshot.data!.data()!;
          final adminUids = _adminsFrom(group);
          final adminUid = (group['adminId'] ?? '').toString();
          final currentUid = _currentUid;

          // Any of the group's admins may manage members.
          if (currentUid == null || !adminUids.contains(currentUid)) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 44,
                      color: _accent,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Admin access only',
                      style: TextStyle(
                        color: _primaryText,
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Only a group admin can manage members.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _secondaryText),
                    ),
                  ],
                ),
              ),
            );
          }

          final members = List<String>.from(group['members'] ?? []);
          final adminCount = adminUids.length;
          final messageTimeouts = Map<String, dynamic>.from(group['messageTimeouts'] ?? {});
          final postingRestrictedMembers = Set<String>.from(group['postingRestrictedMembers'] ?? []);
          _ensureMemberDataLoaded(members);
          final query = _searchQuery.trim().toLowerCase();

          final normalizedQuery = query.startsWith('@')
              ? query.substring(1)
              : query;
          final filteredMembers = members.where((uid) {
            if (query.isEmpty) return true;
            // Search both display name and handle, case-insensitively.
            // Handles match whether the user types the leading @ or not.
            final data = _memberData[uid];
            if (data == null) return false;
            final displayName = _displayNameFor(uid).toLowerCase();
            final handle = _handleFor(uid);
            return displayName.contains(query) ||
                handle.contains(normalizedQuery);
          }).toList();

          // Show admins first, then the original group owner.
          filteredMembers.sort((a, b) {
            if (adminUids.contains(a) && !adminUids.contains(b)) return -1;
            if (!adminUids.contains(a) && adminUids.contains(b)) return 1;
            if (a == adminUid) return -1;
            if (b == adminUid) return 1;
            return a.compareTo(b);
          });

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: _card,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: _accent.withOpacity(0.13),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          Icons.groups_rounded,
                          color: _accent,
                          size: 25,
                        ),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Members · $adminCount/3 admins',
                              style: TextStyle(
                                color: _secondaryText,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${members.length} ${members.length == 1 ? 'member' : 'members'}',
                              style: TextStyle(
                                color: _primaryText,
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.shield_outlined,
                        color: _accent,
                        size: 24,
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: TextField(
                  controller: _searchController,
                  onChanged: (value) {
                    setState(() => _searchQuery = value);
                  },
                  style: TextStyle(color: _primaryText),
                  decoration: InputDecoration(
                    hintText: 'Search by display name or @handle',
                    hintStyle: TextStyle(color: _secondaryText),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      color: _secondaryText,
                    ),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        color: _secondaryText,
                      ),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                        : null,
                    filled: true,
                    fillColor: _card,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: filteredMembers.isEmpty
                    ? Center(
                  child: Text(
                    members.isEmpty
                        ? 'This group has no members yet.'
                        : 'No members match that display name.',
                    style: TextStyle(color: _secondaryText),
                  ),
                )
                    : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
                  itemCount: filteredMembers.length,
                  itemBuilder: (context, index) =>
                      _buildMemberTile(
                        filteredMembers[index],
                        adminUids,
                        adminCount,
                        messageTimeouts,
                        postingRestrictedMembers,
                      ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}