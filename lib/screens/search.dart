import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:wepree_beta_3/services/follow_push_service.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/groupprofilescreen.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
import 'package:wepree_beta_3/services/chatservice.dart';
import 'package:wepree_beta_3/services/groupservice.dart';

// Hide the teardrop selection handles while retaining the cursor and
// the standard copy/paste/select-all menu.
class _NoTeardropSelectionControls extends MaterialTextSelectionControls {
  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textLineHeight, [
    VoidCallback? onTap,
  ]) {
    return const SizedBox.shrink();
  }
}

class Search extends StatefulWidget {
  const Search({super.key});

  @override
  State<Search> createState() => _SearchState();
}

class _SearchState extends State<Search> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return DefaultTabController(
      length: 2,
      child: Container(
        decoration: BoxDecoration(
          gradient: isDark ? null : ThemeProvider.lightGradient,
          color: isDark ? Colors.black : null,
        ),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            automaticallyImplyLeading: false,
            backgroundColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            titleSpacing: 20,
            title: Text(
              'Discover',
              style: TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(52),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Container(
                  height: 55,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withOpacity(0.07)
                        : Colors.black.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: TabBar(
                    dividerColor: Colors.transparent,
                    indicatorSize: TabBarIndicatorSize.tab,
                    indicator: BoxDecoration(
                      color: ThemeProvider.peach,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    labelColor: Colors.white,
                    unselectedLabelColor:
                        isDark ? Colors.white60 : Colors.black54,
                    labelStyle: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                    unselectedLabelStyle: const TextStyle(
                      fontWeight: FontWeight.w500,
                      fontSize: 13,
                    ),
                    tabs: const [
                      Tab(
                        icon: Icon(
                          Icons.people_alt_outlined,
                          size: 18,
                        ),
                        text: 'People',
                      ),
                      Tab(
                        icon: Icon(
                          Icons.groups_outlined,
                          size: 18,
                        ),
                        text: 'Groups',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          body: const TabBarView(
            children: [
              UserSearchTab(),
              GroupSearchTab(),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// USER SEARCH
// ============================================================

class UserSearchTab extends StatefulWidget {
  const UserSearchTab({super.key});

  @override
  State<UserSearchTab> createState() => _UserSearchTabState();
}

class _UserSearchTabState extends State<UserSearchTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final TextEditingController _searchController = TextEditingController();

  final ChatService _chatService = ChatService();

  String searchQuery = '';

  String? currentUserId = FirebaseAuth.instance.currentUser?.uid;

  Map<String, dynamic>? currentUserData;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
      _followingSubscription;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _followsSubscription;
  final Set<String> _followedIds = {};
  final Map<String, bool> _optimisticFollowing = {};
  final Set<String> _busyFollowIds = {};

// Freeze the recommended card order for this Discover screen session.
// Follow events update button state, never the order of the grid.
  List<String>? _recommendedUserIds;
  bool _userProfileLoaded = false;
  bool _followListLoaded = false;

  @override
  void initState() {
    super.initState();
    _listenToFollowing();
  }

  @override
  void dispose() {
    _followingSubscription?.cancel();
    _followsSubscription?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _listenToFollowing() {
    final uid = currentUserId;
    if (uid == null) return;
    _followingSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .snapshots()
        .listen((doc) {
      if (!mounted) return;
      setState(() {
        currentUserData = doc.data();
        _userProfileLoaded = true;
      });
    }, onError: (Object error) {
      debugPrint('User data listener error: $error');
      if (mounted) setState(() => _userProfileLoaded = true);
    });
    _followsSubscription = FirebaseFirestore.instance
        .collection('follows')
        .where('followerId', isEqualTo: uid)
        .snapshots()
        .listen((snapshot) {
      if (!mounted) return;
      setState(() {
        _followListLoaded = true;
        _followedIds
          ..clear()
          ..addAll(snapshot.docs
              .map((doc) => (doc.data()['followingId'] ?? '').toString()));
      });
    }, onError: (Object error) {
      debugPrint('Follows listener failed: $error');
      if (mounted) setState(() => _followListLoaded = true);
    });
  }

  bool _isFollowing(String uid) {
    final override = _optimisticFollowing[uid];
    if (override != null) return override;
    return _followedIds.contains(uid);
  }

  Stream<QuerySnapshot> _userStream() {
    return FirebaseFirestore.instance.collection('users').snapshots();
  }

  List<DocumentSnapshot> filterUsers(
    List<DocumentSnapshot> docs,
  ) {
    if (searchQuery.trim().isEmpty) {
      return docs;
    }

    final query =
        searchQuery.trim().toLowerCase().replaceFirst(RegExp(r'^@+'), '');

    if (query.isEmpty) return docs;

    return docs.where((doc) {
      final data = doc.data() as Map<String, dynamic>;

      final uid = doc.id;

      if (uid == currentUserId) {
        return false;
      }

      final fullName = (data['fullName'] ?? '').toString().toLowerCase();

      final handle = (data['handle'] ?? '').toString().toLowerCase();

      return fullName.contains(query) || handle.contains(query);
    }).toList();
  }

  Future<void> _setFollow(String targetUserId, bool shouldFollow) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null ||
        targetUserId.isEmpty ||
        uid == targetUserId ||
        _busyFollowIds.contains(targetUserId)) {
      return;
    }

    setState(() {
      _optimisticFollowing[targetUserId] = shouldFollow;
      _busyFollowIds.add(targetUserId);
    });

    try {
      final followRef = FirebaseFirestore.instance
          .collection('follows')
          .doc('${uid}_$targetUserId');

      if (shouldFollow) {
// Only notify when a new follow relationship is created.
// A stale button must not generate duplicate notifications.
        final existing = await followRef.get();
        if (!existing.exists) {
          await followRef.set({
            'followerId': uid,
            'followingId': targetUserId,
            'createdAt': FieldValue.serverTimestamp(),
          });

// Notification errors are handled independently of the follow.
          await _sendFollowNotification(
            followerId: uid,
            followedId: targetUserId,
          );
        }
      } else {
// Unfollowing never creates a notification.
        await followRef.delete();
      }

      if (!mounted) return;
      setState(() {
        if (shouldFollow) {
          _followedIds.add(targetUserId);
        } else {
          _followedIds.remove(targetUserId);
        }
        _optimisticFollowing.remove(targetUserId);
      });
    } catch (error) {
      debugPrint('Follow/unfollow failed: $error');
      if (!mounted) return;
      setState(() => _optimisticFollowing.remove(targetUserId));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(error is FirebaseException &&
                error.code == 'permission-denied'
            ? 'Follow not permitted. Publish the /follows Firestore rules and check App Check.'
            : 'Could not update follow status: $error'),
      ));
    } finally {
      if (mounted) setState(() => _busyFollowIds.remove(targetUserId));
    }
  }

// Same notification payload as ProfileScreen's Follow action.
// This is an in-app Firestore notification, not an FCM push message.
  Future<void> _sendFollowNotification({
    required String followerId,
    required String followedId,
  }) async {
    try {
      final followerDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(followerId)
          .get();
      final follower = followerDoc.data() ?? <String, dynamic>{};
      final handle = (follower['handle'] ?? '')
          .toString()
          .trim()
          .replaceFirst(RegExp(r'^@'), '');
      final name = (follower['fullName'] ??
              FirebaseAuth.instance.currentUser?.displayName ??
              'Someone')
          .toString()
          .trim();
      final senderLabel = handle.isNotEmpty ? '@$handle' : name;

      await FirebaseFirestore.instance
          .collection('users')
          .doc(followedId)
          .collection('notifications')
          .add({
        'type': 'follow',
        'message': '$senderLabel started following you.',
        'senderId': followerId,
        'senderName': name,
        'senderHandle': handle,
        'senderPic': (follower['profilePic'] ?? '').toString(),
        'recipientId': followedId,
        'timestamp': FieldValue.serverTimestamp(),
        'isRead': false,
      });
    } catch (error) {
      debugPrint('Follow succeeded, but notification failed: $error');
    }

// The backend checks the real follow relationship and applies a push cooldown.
    await FollowPushService.send(followedId: followedId);
  }

  Future<void> followUser(String targetUserId) =>
      _setFollow(targetUserId, true);

  Future<void> unfollowUser(String targetUserId) =>
      _setFollow(targetUserId, false);

  List<DocumentSnapshot> recommendUsers(
    List<DocumentSnapshot> allUsers,
  ) {
    if (currentUserData == null) {
      return allUsers
          .where((doc) {
            final data = doc.data() as Map<String, dynamic>;
            return doc.id != currentUserId;
          })
          .take(10)
          .toList();
    }

    final currentFollowing = _followedIds.toList();

    final currentGroups = List<String>.from(
      currentUserData?['groups'] ?? [],
    );

    List<Map<String, dynamic>> scoredUsers = [];

    for (final doc in allUsers) {
      final data = doc.data() as Map<String, dynamic>;

      final uid = doc.id;

      if (uid == currentUserId) {
        continue;
      }

      final followers = List<String>.from(
        data['followers'] ?? [],
      );

      final groups = List<String>.from(
        data['groups'] ?? [],
      );

      final mutualFollowers = followers
          .where(
            (f) => currentFollowing.contains(f),
          )
          .length;

      final sharedGroups = groups
          .where(
            (g) => currentGroups.contains(g),
          )
          .length;

      final followersCount = followers.length;

      int score = mutualFollowers * 3 + sharedGroups * 2 + followersCount;

      scoredUsers.add({
        'doc': doc,
        'score': score,
      });
    }

    scoredUsers.sort(
      (a, b) => (b['score'] as int).compareTo(a['score'] as int),
    );

    return scoredUsers
        .take(10)
        .map(
          (e) => e['doc'] as DocumentSnapshot,
        )
        .toList();
  }

  List<DocumentSnapshot> _stableRecommendations(
    List<DocumentSnapshot> allUsers,
  ) {
// Only assign the order once. Reuse fresh snapshots for each user's data,
// ensuring profile pictures/names refresh without moving the card.
    final byId = <String, DocumentSnapshot>{
      for (final doc in allUsers) doc.id: doc,
    };
    _recommendedUserIds ??=
        recommendUsers(allUsers).map((doc) => doc.id).toList(growable: true);

// Preserve existing positions; drop deleted accounts and append new ones.
    _recommendedUserIds!.removeWhere((uid) => !byId.containsKey(uid));
    final known = _recommendedUserIds!.toSet();
    if (_recommendedUserIds!.length < 10) {
      for (final doc in recommendUsers(allUsers)) {
        if (_recommendedUserIds!.length >= 10) break;
        if (known.add(doc.id)) _recommendedUserIds!.add(doc.id);
      }
    }

    return _recommendedUserIds!
        .map((uid) => byId[uid])
        .whereType<DocumentSnapshot>()
        .toList();
  }

  Widget _buildSearchBar(bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        16,
        14,
        16,
        10,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withOpacity(0.07)
              : Colors.white.withOpacity(0.8),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isDark
                ? Colors.white.withOpacity(0.08)
                : Colors.black.withOpacity(0.05),
          ),
        ),
        child: TextField(
          selectionControls: _NoTeardropSelectionControls(),
          cursorColor: isDark ? Colors.white : Colors.black,
          controller: _searchController,
          onChanged: (value) {
            setState(() {
              searchQuery = value.trim();
            });
          },
          style: TextStyle(
            color: isDark ? Colors.white : Colors.black,
          ),
          decoration: InputDecoration(
            hintText: 'Search names or @handles...',
            hintStyle: TextStyle(
              color: isDark ? Colors.white38 : Colors.black45,
            ),
            prefixIcon: Icon(
              Icons.search_rounded,
              color: isDark ? Colors.white70 : Colors.black54,
            ),
            suffixIcon: searchQuery.isNotEmpty
                ? IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                    onPressed: () {
                      _searchController.clear();

                      setState(() {
                        searchQuery = '';
                      });
                    },
                  )
                : null,
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 16,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUserCard(
    BuildContext context,
    DocumentSnapshot document,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final data = document.data() as Map<String, dynamic>;

    final uid = document.id;

    final fullName = data['fullName'] ?? 'Unknown';

    final handle = data['handle'] ?? '';

    final photo = (data['profilePic'] ?? data['Photo'] ?? '').toString();

    final isFollowing = _isFollowing(uid);
    final isBusy = _busyFollowIds.contains(uid);

    ImageProvider avatar;

    if (photo.isNotEmpty && Uri.tryParse(photo)?.hasAbsolutePath == true) {
      avatar = NetworkImage(photo);
    } else {
      avatar = const AssetImage(
        'assets/user_icon.png',
      );
    }

    return Container(
      decoration: BoxDecoration(
        color:
            isDark ? const Color(0xFF151515) : Colors.white.withOpacity(0.88),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark
              ? Colors.white.withOpacity(0.06)
              : Colors.black.withOpacity(0.04),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(
              isDark ? 0.25 : 0.07,
            ),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ProfileScreen(
                      userId: uid,
                    ),
                  ),
                );
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(20),
                    ),
                    child: Image(
                      image: avatar,
                      fit: BoxFit.cover,
                    ),
                  ),
                  Positioned(
                    left: 9,
                    bottom: 9,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.55),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '@$handle',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              8,
              8,
              8,
              9,
            ),
            child: Column(
              children: [
                Text(
                  fullName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 7),
                SizedBox(
                  width: double.infinity,
                  height: 32,
                  child: ElevatedButton(
                    onPressed:
                        isBusy ? null : () => _setFollow(uid, !isFollowing),
                    style: ElevatedButton.styleFrom(
                      elevation: 0,
                      backgroundColor: isFollowing
                          ? (isDark
                              ? Colors.green.withOpacity(0.20)
                              : Colors.green.withOpacity(0.12))
                          : (isDark ? Colors.white : Colors.black),
                      foregroundColor: isFollowing
                          ? Colors.green
                          : (isDark ? Colors.black : Colors.white),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 160),
                      child: Row(
                        key: ValueKey(isFollowing),
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(isFollowing ? 'Following' : 'Follow',
                              style: const TextStyle(
                                  fontSize: 11, fontWeight: FontWeight.w700)),
                          if (isBusy) ...[
                            const SizedBox(width: 6),
                            SizedBox(
                              width: 11,
                              height: 11,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.6,
                                color: isFollowing
                                    ? Colors.green
                                    : (isDark ? Colors.black : Colors.white),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (currentUserId == null) {
      return const Center(
        child: Text(
          'You must be signed in.',
        ),
      );
    }

    return Column(
      children: [
        _buildSearchBar(isDark),
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: _userStream(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(
                  child: Text(
                    'Something went wrong.',
                  ),
                );
              }

              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const UserShimmerGrid();
              }

              final allUsers = snapshot.data?.docs ?? [];

// Wait for initial recommendation inputs before fixing the order.
// Later follow/unfollow updates will not reorder any cards.
              if (searchQuery.isEmpty &&
                  (!_userProfileLoaded || !_followListLoaded)) {
                return const UserShimmerGrid();
              }

              final displayUsers = searchQuery.isEmpty
                  ? _stableRecommendations(allUsers)
                  : filterUsers(allUsers);

              if (displayUsers.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.person_search_rounded,
                        size: 55,
                        color: isDark ? Colors.white24 : Colors.black26,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        searchQuery.isEmpty
                            ? 'No people to recommend'
                            : 'No people found',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                );
              }

              return GridView.builder(
                key: const PageStorageKey(
                  'user-search-grid',
                ),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(
                  16,
                  6,
                  16,
                  100,
                ),
                physics: const BouncingScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 0.67,
                ),
                itemCount: displayUsers.length,
                itemBuilder: (context, index) {
                  return _buildUserCard(
                    context,
                    displayUsers[index],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

// ============================================================
// GROUP SEARCH
// ============================================================

class GroupSearchTab extends StatefulWidget {
  const GroupSearchTab({super.key});

  @override
  State<GroupSearchTab> createState() => _GroupSearchTabState();
}

class _GroupSearchTabState extends State<GroupSearchTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final TextEditingController _searchController = TextEditingController();

  String searchQuery = '';
  String selectedCategory = 'All';

  String? currentUserId = FirebaseAuth.instance.currentUser?.uid;

  Map<String, dynamic>? currentUserData;

  final List<String> categories = [
    'All',
    'Club/Society',
    'Design',
    'Tech',
    'Food',
    'Football',
    'Music',
    'Fashion',
  ];

  @override
  void initState() {
    super.initState();
    _fetchCurrentUserData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _fetchCurrentUserData() async {
    if (currentUserId == null) return;

    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(currentUserId)
          .get();

      if (!mounted) return;

      if (doc.exists) {
        setState(() {
          currentUserData = doc.data();
        });
      }
    } catch (e) {
      debugPrint(
        'Error loading user data: $e',
      );
    }
  }

  Stream<QuerySnapshot> _groupStream() {
    final collection = FirebaseFirestore.instance.collection('groups');

    if (selectedCategory == 'All') {
      return collection.snapshots();
    }

    return collection
        .where(
          'category',
          isEqualTo: selectedCategory,
        )
        .snapshots();
  }

  List<DocumentSnapshot> filterGroups(
    List<DocumentSnapshot> docs,
  ) {
    if (searchQuery.trim().isEmpty) {
      return docs;
    }

    final query =
        searchQuery.trim().toLowerCase().replaceFirst(RegExp(r'^@+'), '');

    if (query.isEmpty) return docs;

    return docs.where((doc) {
      final data = doc.data() as Map<String, dynamic>;

      final name = (data['groupName'] ?? '').toString().toLowerCase();
      final handle = (data['groupHandle'] ?? data['handle'] ?? '')
          .toString()
          .toLowerCase()
          .replaceFirst(RegExp(r'^@+'), '');

      return name.contains(query) || handle.contains(query);
    }).toList();
  }

  Future<void> joinGroup(
    String groupId,
  ) async {
    if (currentUserId == null || groupId.isEmpty) {
      return;
    }

    try {
      await GroupService().joinGroup(groupId);

// This read is only for the status message, not join success.
      String type = 'public';
      try {
        final groupDoc = await FirebaseFirestore.instance
            .collection('groups')
            .doc(groupId)
            .get();
        type = (groupDoc.data()?['type'] ?? 'public').toString().toLowerCase();
      } catch (e) {
        debugPrint('Joined/requested group, but type lookup failed: $e');
      }

      if (!mounted) return;

      if (type != 'public') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Join request sent to admin',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;

      if (e.toString().contains(
            'Group limit reached',
          )) {
        _showLimitReachedDialog();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Error: $e',
            ),
          ),
        );
      }
    }
  }

  void _showLimitReachedDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: const Text('Limit Reached'),
          content: const Text(
            'This group has reached the maximum number of members.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  Future<void> leaveGroup(String groupId) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || groupId.isEmpty) return;

    final db = FirebaseFirestore.instance;
    final groupRef = db.collection('groups').doc(groupId);

    try {
      final snapshot = await groupRef.get();
      if (!snapshot.exists) return;
      final group = snapshot.data() ?? <String, dynamic>{};

      if (group['adminId'] == uid ||
          group['admin'] == uid ||
          (group['admins'] is List &&
              (group['admins'] as List).contains(uid))) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text(
                    'Group admins cannot leave their own group. Transfer ownership or delete the group first.')),
          );
        }
        return;
      }

// Membership in groups/{groupId}.members is authoritative for the
// live Join/Joined button, not the sometimes-stale user profile array.
      await groupRef.update({
        'members': FieldValue.arrayRemove([uid]),
      });

// Membership is authoritative in groups/{groupId}.members.
// Do not write users/{uid}.groups here: this field is denied by the
// currently deployed profile rules, and failing to sync it is not a
// failed leave. Screens showing memberships should query groups where
// members arrayContains the current UID.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('You left the group.')),
        );
      }
    } on FirebaseException catch (e) {
      debugPrint('Leave group failed: ${e.code}: ${e.message}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Could not leave group: ${e.message ?? e.code}')),
        );
      }
    } catch (e) {
      debugPrint('Leave group failed: $e');
    }
  }

  void _showLeaveDialog(
    String groupId,
    String groupName,
  ) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: const Text('Leave Group?'),
          content: Text(
            'Are you sure you want to leave $groupName?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () async {
                Navigator.pop(context);
                await leaveGroup(
                  groupId,
                );
              },
              child: const Text(
                'Leave',
                style: TextStyle(
                  color: Colors.red,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSearchBar(
    bool isDark,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        16,
        14,
        16,
        8,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withOpacity(0.07)
              : Colors.white.withOpacity(0.8),
          borderRadius: BorderRadius.circular(18),
        ),
        child: TextField(
          selectionControls: _NoTeardropSelectionControls(),
          cursorColor: isDark ? Colors.white : Colors.black,
          controller: _searchController,
          onChanged: (value) {
            setState(() {
              searchQuery = value.trim();
            });
          },
          decoration: InputDecoration(
            hintText: 'Search groups or @handles...',
            prefixIcon: const Icon(
              Icons.search_rounded,
            ),
            suffixIcon: searchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                    ),
                    onPressed: () {
                      _searchController.clear();

                      setState(() {
                        searchQuery = '';
                      });
                    },
                  )
                : null,
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 16,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGroupCard(
    BuildContext context,
    DocumentSnapshot document,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final group = document.data() as Map<String, dynamic>;

    final groupId = document.id;

    final name = group['groupName'] ?? 'Unnamed Group';
    final groupHandle = (group['groupHandle'] ?? group['handle'] ?? '')
        .toString()
        .trim()
        .replaceFirst(RegExp(r'^@+'), '');

    final description = group['description'] ?? '';

    final photo = (group['groupPic'] ?? '').toString();

    final groupType = (group['type'] ?? 'public').toString().toLowerCase();
    final isPublic = groupType == 'public';
    final isAnonymous = groupType == 'anonymous';

// The group stream rebuilds immediately when members changes, including
// when a group is created, joined, or left on a different screen/device.
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final members = List<String>.from(group['members'] ?? const <String>[]);
    final isOwner = uid != null &&
        (group['adminId'] == uid ||
            group['admin'] == uid ||
            (group['admins'] is List &&
                (group['admins'] as List).contains(uid)));
    final isJoined = uid != null && (members.contains(uid) || isOwner);

    ImageProvider groupImage;

    if (photo.isNotEmpty && Uri.tryParse(photo)?.hasAbsolutePath == true) {
      groupImage = NetworkImage(photo);
    } else {
      groupImage = const AssetImage(
        'assets/img.png',
      );
    }

    return Container(
      decoration: BoxDecoration(
        color:
            isDark ? const Color(0xFF151515) : Colors.white.withOpacity(0.88),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(
              isDark ? 0.25 : 0.07,
            ),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => GroupProfileScreen(
                      groupId: groupId,
                    ),
                  ),
                );
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(20),
                    ),
                    child: Image(
                      image: groupImage,
                      fit: BoxFit.cover,
                    ),
                  ),
// Group handle at the top of the image.
                  if (groupHandle.isNotEmpty)
                    Positioned(
                      top: 10,
                      left: 10,
                      right: 46,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.62),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            '@$groupHandle',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.lightBlueAccent,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.55),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        isAnonymous
                            ? Icons.visibility_off_rounded
                            : (isPublic
                                ? Icons.public_rounded
                                : Icons.lock_rounded),
                        size: 15,
                        color: isAnonymous
                            ? ThemeProvider.peach
                            : (isPublic
                                ? Colors.greenAccent
                                : Colors.orangeAccent),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 10,
                    bottom: 10,
                    right: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.55),
                        borderRadius: BorderRadius.circular(
                          9,
                        ),
                      ),
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              9,
              8,
              9,
              9,
            ),
            child: Column(
              children: [
                Text(
                  description.isEmpty ? 'Community' : description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? Colors.white54 : Colors.black54,
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      isAnonymous
                          ? Icons.visibility_off_rounded
                          : (isPublic
                              ? Icons.public_rounded
                              : Icons.lock_rounded),
                      size: 12,
                      color: isAnonymous
                          ? ThemeProvider.peach
                          : (isDark ? Colors.white70 : Colors.black54),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isAnonymous
                          ? 'Anonymous'
                          : (isPublic ? 'Public' : 'Private'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isAnonymous
                            ? ThemeProvider.peach
                            : (isDark ? Colors.white70 : Colors.black54),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 32,
                  child: ElevatedButton(
                    onPressed: () async {
                      if (isJoined) {
                        _showLeaveDialog(
                          groupId,
                          name,
                        );
                      } else {
                        await joinGroup(
                          groupId,
                        );
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      elevation: 0,
                      backgroundColor: isJoined
                          ? (isDark
                              ? Colors.green.withOpacity(0.20)
                              : Colors.green.withOpacity(0.12))
                          : (isDark ? Colors.white : Colors.black),
                      foregroundColor: isJoined
                          ? Colors.green
                          : (isDark ? Colors.black : Colors.white),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      isJoined ? 'Joined' : 'Join',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      children: [
        _buildSearchBar(isDark),
        SizedBox(
          height: 44,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
            ),
            itemCount: categories.length,
            itemBuilder: (context, index) {
              final category = categories[index];

              final selected = category == selectedCategory;

              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                ),
                child: ChoiceChip(
                  label: Text(category),
                  selected: selected,
                  onSelected: (_) {
                    setState(() {
                      selectedCategory = category;
                    });
                  },
                  selectedColor: ThemeProvider.peach,
                  backgroundColor: isDark
                      ? Colors.white.withOpacity(
                          0.07,
                        )
                      : Colors.white.withOpacity(
                          0.75,
                        ),
                  labelStyle: TextStyle(
                    color: selected
                        ? Colors.white
                        : isDark
                            ? Colors.white70
                            : Colors.black54,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                  side: BorderSide.none,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(
                      12,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: _groupStream(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(
                  child: Text(
                    'Something went wrong.',
                  ),
                );
              }

              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const GroupShimmerGrid();
              }

              final allGroups = snapshot.data?.docs ?? [];

              final filteredGroups = filterGroups(allGroups);

              if (filteredGroups.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.groups_rounded,
                        size: 55,
                        color: isDark ? Colors.white24 : Colors.black26,
                      ),
                      const SizedBox(
                        height: 12,
                      ),
                      Text(
                        searchQuery.isEmpty
                            ? 'No groups available'
                            : 'No groups found',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                );
              }

              return GridView.builder(
                key: const PageStorageKey(
                  'group-search-grid',
                ),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(
                  16,
                  6,
                  16,
                  100,
                ),
                physics: const BouncingScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 0.72,
                ),
                itemCount: filteredGroups.length,
                itemBuilder: (context, index) {
                  return _buildGroupCard(
                    context,
                    filteredGroups[index],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

// ============================================================
// USER SHIMMER
// ============================================================

class UserShimmerGrid extends StatelessWidget {
  const UserShimmerGrid({super.key});

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(
        16,
        6,
        16,
        100,
      ),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 0.67,
      ),
      itemCount: 6,
      itemBuilder: (context, index) {
        return Shimmer.fromColors(
          baseColor: Colors.grey.shade300,
          highlightColor: Colors.grey.shade100,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
            ),
          ),
        );
      },
    );
  }
}

// ============================================================
// GROUP SHIMMER
// ============================================================

class GroupShimmerGrid extends StatelessWidget {
  const GroupShimmerGrid({super.key});

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(
        16,
        6,
        16,
        100,
      ),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 0.72,
      ),
      itemCount: 6,
      itemBuilder: (context, index) {
        return Shimmer.fromColors(
          baseColor: Colors.grey.shade300,
          highlightColor: Colors.grey.shade100,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
            ),
          ),
        );
      },
    );
  }
}
