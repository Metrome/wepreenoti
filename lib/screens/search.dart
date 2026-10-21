import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/groupprofilescreen.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
import 'package:wepree_beta_3/services/chatservice.dart';
import 'package:wepree_beta_3/services/groupservice.dart';

class Search extends StatefulWidget {
  const Search({super.key});

  @override
  State<Search> createState() => _SearchState();
}

class _SearchState extends State<Search>
    with AutomaticKeepAliveClientMixin {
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
                color: isDark
                    ? Colors.white
                    : Colors.black,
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
                    unselectedLabelColor: isDark
                        ? Colors.white60
                        : Colors.black54,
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

  final TextEditingController _searchController =
  TextEditingController();

  final ChatService _chatService = ChatService();

  String searchQuery = '';

  String? currentUserId =
      FirebaseAuth.instance.currentUser?.uid;

  Map<String, dynamic>? currentUserData;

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
      debugPrint('Error loading current user: $e');
    }
  }

  Stream<QuerySnapshot> _userStream() {
    return FirebaseFirestore.instance
        .collection('users')
        .snapshots();
  }

  List<DocumentSnapshot> filterUsers(
      List<DocumentSnapshot> docs,
      ) {
    if (searchQuery.isEmpty) {
      return docs;
    }

    final query = searchQuery.toLowerCase();

    return docs.where((doc) {
      final data =
      doc.data() as Map<String, dynamic>;

      final uid = data['uid'] ?? '';

      if (uid == currentUserId) {
        return false;
      }

      final fullName =
      (data['fullName'] ?? '')
          .toString()
          .toLowerCase();

      final handle =
      (data['handle'] ?? '')
          .toString()
          .toLowerCase();

      return fullName.contains(query) ||
          handle.contains(query);
    }).toList();
  }

  Future<void> followUser(String targetUserId) async {
    if (currentUserId == null ||
        targetUserId.isEmpty) {
      return;
    }

    final userDoc = FirebaseFirestore.instance
        .collection('users')
        .doc(currentUserId);

    final targetDoc = FirebaseFirestore.instance
        .collection('users')
        .doc(targetUserId);

    try {
      await FirebaseFirestore.instance
          .runTransaction((transaction) async {
        transaction.update(userDoc, {
          'following':
          FieldValue.arrayUnion([targetUserId]),
        });

        transaction.update(targetDoc, {
          'followers':
          FieldValue.arrayUnion([currentUserId]),
        });
      });

      await _fetchCurrentUserData();
    } catch (e) {
      debugPrint('Follow error: $e');
    }
  }

  Future<void> unfollowUser(String targetUserId) async {
    if (currentUserId == null ||
        targetUserId.isEmpty) {
      return;
    }

    final userDoc = FirebaseFirestore.instance
        .collection('users')
        .doc(currentUserId);

    final targetDoc = FirebaseFirestore.instance
        .collection('users')
        .doc(targetUserId);

    try {
      await FirebaseFirestore.instance
          .runTransaction((transaction) async {
        transaction.update(userDoc, {
          'following':
          FieldValue.arrayRemove([targetUserId]),
        });

        transaction.update(targetDoc, {
          'followers':
          FieldValue.arrayRemove([currentUserId]),
        });
      });

      await _fetchCurrentUserData();
    } catch (e) {
      debugPrint('Unfollow error: $e');
    }
  }

  void _showUnfollowDialog(
      String targetUserId,
      String name,
      ) {
    final isDark =
        Theme.of(context).brightness == Brightness.dark;

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor:
          isDark ? const Color(0xFF1A1A1A) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: const Text('Unfollow?'),
          content: Text(
            'Are you sure you want to unfollow $name?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () async {
                Navigator.pop(context);
                await unfollowUser(targetUserId);
              },
              child: const Text(
                'Unfollow',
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

  List<DocumentSnapshot> recommendUsers(
      List<DocumentSnapshot> allUsers,
      ) {
    if (currentUserData == null) {
      return allUsers
          .where((doc) {
        final data =
        doc.data() as Map<String, dynamic>;
        return data['uid'] != currentUserId;
      })
          .take(10)
          .toList();
    }

    final currentFollowing =
    List<String>.from(
      currentUserData?['following'] ?? [],
    );

    final currentGroups =
    List<String>.from(
      currentUserData?['groups'] ?? [],
    );

    List<Map<String, dynamic>> scoredUsers = [];

    for (final doc in allUsers) {
      final data =
      doc.data() as Map<String, dynamic>;

      final uid = data['uid'] ?? '';

      if (uid == currentUserId) {
        continue;
      }

      final followers =
      List<String>.from(
        data['followers'] ?? [],
      );

      final groups =
      List<String>.from(
        data['groups'] ?? [],
      );

      final mutualFollowers =
          followers
              .where(
                (f) => currentFollowing.contains(f),
          )
              .length;

      final sharedGroups =
          groups
              .where(
                (g) => currentGroups.contains(g),
          )
              .length;

      final followersCount =
          followers.length;

      int score =
          mutualFollowers * 3 +
              sharedGroups * 2 +
              followersCount;

      if (currentFollowing.contains(uid)) {
        score -= 5;
      }

      scoredUsers.add({
        'doc': doc,
        'score': score,
      });
    }

    scoredUsers.sort(
          (a, b) =>
          (b['score'] as int)
              .compareTo(a['score'] as int),
    );

    return scoredUsers
        .take(10)
        .map(
          (e) => e['doc'] as DocumentSnapshot,
    )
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
          controller: _searchController,
          onChanged: (value) {
            setState(() {
              searchQuery = value.trim();
            });
          },
          style: TextStyle(
            color: isDark
                ? Colors.white
                : Colors.black,
          ),
          decoration: InputDecoration(
            hintText: 'Search people...',
            hintStyle: TextStyle(
              color: isDark
                  ? Colors.white38
                  : Colors.black45,
            ),
            prefixIcon: Icon(
              Icons.search_rounded,
              color: isDark
                  ? Colors.white70
                  : Colors.black54,
            ),
            suffixIcon: searchQuery.isNotEmpty
                ? IconButton(
              icon: Icon(
                Icons.close_rounded,
                color: isDark
                    ? Colors.white60
                    : Colors.black54,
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
            contentPadding:
            const EdgeInsets.symmetric(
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
    final isDark =
        Theme.of(context).brightness ==
            Brightness.dark;

    final data =
    document.data() as Map<String, dynamic>;

    final uid = data['uid'] ?? '';

    final fullName =
        data['fullName'] ?? 'Unknown';

    final handle =
        data['handle'] ?? '';

    final photo =
    (data['profilePic'] ??
        data['Photo'] ??
        '')
        .toString();

    final isFollowing =
        currentUserData != null &&
            List<String>.from(
              currentUserData?['following'] ?? [],
            ).contains(uid);

    ImageProvider avatar;

    if (photo.isNotEmpty &&
        Uri.tryParse(photo)?.hasAbsolutePath ==
            true) {
      avatar = NetworkImage(photo);
    } else {
      avatar = const AssetImage(
        'assets/user_icon.png',
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF151515)
            : Colors.white.withOpacity(0.88),
        borderRadius:
        BorderRadius.circular(20),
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
                    builder: (_) =>
                        ProfileScreen(
                          userId: uid,
                        ),
                  ),
                );
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius:
                    const BorderRadius.vertical(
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
                      padding:
                      const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black
                            .withOpacity(0.55),
                        borderRadius:
                        BorderRadius.circular(8),
                      ),
                      child: Text(
                        '@$handle',
                        style:
                        const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight:
                          FontWeight.w600,
                        ),
                        overflow:
                        TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          Padding(
            padding:
            const EdgeInsets.fromLTRB(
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
                  overflow:
                  TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight:
                    FontWeight.w700,
                    color: isDark
                        ? Colors.white
                        : Colors.black87,
                  ),
                ),

                const SizedBox(height: 7),

                SizedBox(
                  width: double.infinity,
                  height: 32,
                  child: ElevatedButton(
                    onPressed: () async {
                      if (isFollowing) {
                        _showUnfollowDialog(
                          uid,
                          fullName,
                        );
                      } else {
                        await followUser(uid);
                      }
                    },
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
                    child: Text(
                      isFollowing
                          ? 'Following'
                          : 'Follow',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight:
                        FontWeight.w700,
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

    final isDark =
        Theme.of(context).brightness ==
            Brightness.dark;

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

              if (snapshot.connectionState ==
                  ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const UserShimmerGrid();
              }

              final allUsers =
                  snapshot.data?.docs ?? [];

              final displayUsers =
              searchQuery.isEmpty
                  ? recommendUsers(allUsers)
                  : filterUsers(allUsers);

              if (displayUsers.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment:
                    MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.person_search_rounded,
                        size: 55,
                        color: isDark
                            ? Colors.white24
                            : Colors.black26,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        searchQuery.isEmpty
                            ? 'No people to recommend'
                            : 'No people found',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight:
                          FontWeight.w600,
                          color: isDark
                              ? Colors.white60
                              : Colors.black54,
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
                padding:
                const EdgeInsets.fromLTRB(
                  16,
                  6,
                  16,
                  100,
                ),
                physics:
                const BouncingScrollPhysics(),
                gridDelegate:
                const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 0.67,
                ),
                itemCount: displayUsers.length,
                itemBuilder:
                    (context, index) {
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
  State<GroupSearchTab> createState() =>
      _GroupSearchTabState();
}

class _GroupSearchTabState
    extends State<GroupSearchTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final TextEditingController _searchController =
  TextEditingController();

  String searchQuery = '';
  String selectedCategory = 'All';

  String? currentUserId =
      FirebaseAuth.instance.currentUser?.uid;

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
    final collection =
    FirebaseFirestore.instance
        .collection('groups');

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
    if (searchQuery.isEmpty) {
      return docs;
    }

    final query =
    searchQuery.toLowerCase();

    return docs.where((doc) {
      final data =
      doc.data() as Map<String, dynamic>;

      final name =
      (data['groupName'] ?? '')
          .toString()
          .toLowerCase();

      return name.contains(query);
    }).toList();
  }

  Future<void> joinGroup(
      String groupId,
      ) async {
    if (currentUserId == null ||
        groupId.isEmpty) {
      return;
    }

    try {
      await GroupService()
          .joinGroup(groupId);

      await _fetchCurrentUserData();

      final groupDoc =
      await FirebaseFirestore.instance
          .collection('groups')
          .doc(groupId)
          .get();

      final type =
          groupDoc.data()?['type'] ??
              'public';

      if (!mounted) return;

      if (type != 'public') {
        ScaffoldMessenger.of(context)
            .showSnackBar(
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
        ScaffoldMessenger.of(context)
            .showSnackBar(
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
            borderRadius:
            BorderRadius.circular(22),
          ),
          title:
          const Text('Limit Reached'),
          content: const Text(
            'This group has reached the maximum number of members.',
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  Future<void> leaveGroup(
      String groupId,
      ) async {
    if (currentUserId == null ||
        groupId.isEmpty) {
      return;
    }

    final userDoc =
    FirebaseFirestore.instance
        .collection('users')
        .doc(currentUserId);

    final groupDoc =
    FirebaseFirestore.instance
        .collection('groups')
        .doc(groupId);

    try {
      await FirebaseFirestore.instance
          .runTransaction(
            (transaction) async {
          transaction.update(
            userDoc,
            {
              'groups':
              FieldValue.arrayRemove(
                [groupId],
              ),
            },
          );

          transaction.update(
            groupDoc,
            {
              'members':
              FieldValue.arrayRemove(
                [currentUserId],
              ),
            },
          );
        },
      );

      await _fetchCurrentUserData();
    } catch (e) {
      debugPrint(
        'Leave group error: $e',
      );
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
            borderRadius:
            BorderRadius.circular(22),
          ),
          title:
          const Text('Leave Group?'),
          content: Text(
            'Are you sure you want to leave $groupName?',
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(context),
              child:
              const Text('Cancel'),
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
          borderRadius:
          BorderRadius.circular(18),
        ),
        child: TextField(
          controller:
          _searchController,
          onChanged: (value) {
            setState(() {
              searchQuery =
                  value.trim();
            });
          },
          decoration:
          InputDecoration(
            hintText:
            'Search groups...',
            prefixIcon: const Icon(
              Icons.search_rounded,
            ),
            suffixIcon:
            searchQuery.isNotEmpty
                ? IconButton(
              icon: const Icon(
                Icons.close_rounded,
              ),
              onPressed: () {
                _searchController
                    .clear();

                setState(() {
                  searchQuery =
                  '';
                });
              },
            )
                : null,
            border:
            InputBorder.none,
            contentPadding:
            const EdgeInsets
                .symmetric(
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
    final isDark =
        Theme.of(context).brightness ==
            Brightness.dark;

    final group =
    document.data()
    as Map<String, dynamic>;

    final groupId = document.id;

    final name =
        group['groupName'] ??
            'Unnamed Group';

    final description =
        group['description'] ?? '';

    final photo =
    (group['groupPic'] ?? '')
        .toString();

    final isPublic =
        group['type'] == 'public';

    final isJoined =
        currentUserData != null &&
            List<String>.from(
              currentUserData?['groups'] ?? [],
            ).contains(groupId);

    ImageProvider groupImage;

    if (photo.isNotEmpty &&
        Uri.tryParse(photo)
            ?.hasAbsolutePath ==
            true) {
      groupImage =
          NetworkImage(photo);
    } else {
      groupImage =
      const AssetImage(
        'assets/img.png',
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF151515)
            : Colors.white.withOpacity(0.88),
        borderRadius:
        BorderRadius.circular(20),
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
                    builder: (_) =>
                        GroupProfileScreen(
                          groupId: groupId,
                        ),
                  ),
                );
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius:
                    const BorderRadius.vertical(
                      top: Radius.circular(20),
                    ),
                    child: Image(
                      image: groupImage,
                      fit: BoxFit.cover,
                    ),
                  ),

                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      padding:
                      const EdgeInsets.all(7),
                      decoration:
                      BoxDecoration(
                        color: Colors.black
                            .withOpacity(0.55),
                        shape:
                        BoxShape.circle,
                      ),
                      child: Icon(
                        isPublic
                            ? Icons.public_rounded
                            : Icons.lock_rounded,
                        size: 15,
                        color: isPublic
                            ? Colors.greenAccent
                            : Colors.orangeAccent,
                      ),
                    ),
                  ),

                  Positioned(
                    left: 10,
                    bottom: 10,
                    right: 10,
                    child: Container(
                      padding:
                      const EdgeInsets
                          .symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      decoration:
                      BoxDecoration(
                        color: Colors.black
                            .withOpacity(0.55),
                        borderRadius:
                        BorderRadius.circular(
                          9,
                        ),
                      ),
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow:
                        TextOverflow.ellipsis,
                        style:
                        const TextStyle(
                          color: Colors.white,
                          fontWeight:
                          FontWeight.w700,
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
            padding:
            const EdgeInsets.fromLTRB(
              9,
              8,
              9,
              9,
            ),
            child: Column(
              children: [
                Text(
                  description.isEmpty
                      ? 'Community'
                      : description,
                  maxLines: 1,
                  overflow:
                  TextOverflow.ellipsis,
                  textAlign:
                  TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark
                        ? Colors.white54
                        : Colors.black54,
                  ),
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
                      isJoined
                          ? 'Joined'
                          : 'Join',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight:
                        FontWeight.w700,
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

    final isDark =
        Theme.of(context).brightness ==
            Brightness.dark;

    return Column(
      children: [
        _buildSearchBar(isDark),

        SizedBox(
          height: 44,
          child: ListView.builder(
            scrollDirection:
            Axis.horizontal,
            padding:
            const EdgeInsets.symmetric(
              horizontal: 12,
            ),
            itemCount:
            categories.length,
            itemBuilder:
                (context, index) {
              final category =
              categories[index];

              final selected =
                  category ==
                      selectedCategory;

              return Padding(
                padding:
                const EdgeInsets.symmetric(
                  horizontal: 4,
                ),
                child: ChoiceChip(
                  label:
                  Text(category),
                  selected: selected,
                  onSelected: (_) {
                    setState(() {
                      selectedCategory =
                          category;
                    });
                  },
                  selectedColor:
                  ThemeProvider.peach,
                  backgroundColor:
                  isDark
                      ? Colors.white
                      .withOpacity(
                    0.07,
                  )
                      : Colors.white
                      .withOpacity(
                    0.75,
                  ),
                  labelStyle:
                  TextStyle(
                    color: selected
                        ? Colors.white
                        : isDark
                        ? Colors.white70
                        : Colors.black54,
                    fontWeight:
                    selected
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                  side: BorderSide.none,
                  shape:
                  RoundedRectangleBorder(
                    borderRadius:
                    BorderRadius.circular(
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

              if (snapshot.connectionState ==
                  ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const GroupShimmerGrid();
              }

              final allGroups =
                  snapshot.data?.docs ?? [];

              final filteredGroups =
              filterGroups(allGroups);

              if (filteredGroups.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment:
                    MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.groups_rounded,
                        size: 55,
                        color: isDark
                            ? Colors.white24
                            : Colors.black26,
                      ),
                      const SizedBox(
                        height: 12,
                      ),
                      Text(
                        searchQuery.isEmpty
                            ? 'No groups available'
                            : 'No groups found',
                        style: TextStyle(
                          fontWeight:
                          FontWeight.w600,
                          color: isDark
                              ? Colors.white60
                              : Colors.black54,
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
                padding:
                const EdgeInsets.fromLTRB(
                  16,
                  6,
                  16,
                  100,
                ),
                physics:
                const BouncingScrollPhysics(),
                gridDelegate:
                const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 0.72,
                ),
                itemCount:
                filteredGroups.length,
                itemBuilder:
                    (context, index) {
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
      padding:
      const EdgeInsets.fromLTRB(
        16,
        6,
        16,
        100,
      ),
      gridDelegate:
      const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 0.67,
      ),
      itemCount: 6,
      itemBuilder: (context, index) {
        return Shimmer.fromColors(
          baseColor:
          Colors.grey.shade300,
          highlightColor:
          Colors.grey.shade100,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius:
              BorderRadius.circular(20),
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
      padding:
      const EdgeInsets.fromLTRB(
        16,
        6,
        16,
        100,
      ),
      gridDelegate:
      const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 0.72,
      ),
      itemCount: 6,
      itemBuilder: (context, index) {
        return Shimmer.fromColors(
          baseColor:
          Colors.grey.shade300,
          highlightColor:
          Colors.grey.shade100,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius:
              BorderRadius.circular(20),
            ),
          ),
        );
      },
    );
  }
}