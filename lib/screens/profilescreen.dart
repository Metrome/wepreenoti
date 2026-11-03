import 'dart:io';
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/chatscreen.dart';
import 'package:wepree_beta_3/services/chatservice.dart';
import 'package:wepree_beta_3/services/cloudinary_uploader.dart';
import 'package:wepree_beta_3/services/databaseservice.dart';
import 'package:wepree_beta_3/widgets/postfullscreen.dart';

// Choose an image provider based on where the profile photo lives.
// Local assets must not be loaded with NetworkImage.
ImageProvider<Object>? _profileImageProvider(Object? raw) {
  final value = (raw ?? '').toString().trim();
  if (value.isEmpty) return null;
  final uri = Uri.tryParse(value);
  if (uri != null &&
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty) {
    return NetworkImage(value);
  }
  if (value.startsWith('assets/')) {
    return AssetImage(value);
  }
  return null;
}

class ProfileScreen extends StatefulWidget {
  final String? userId;

  const ProfileScreen({
    super.key,
    this.userId,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final User? currentUser = FirebaseAuth.instance.currentUser;

  late String targetUserId;

  Map<String, dynamic>? userData;

  bool isFollowing = false;
  bool _followBusy = false;
  int _followerCount = 0;
  int _followingCount = 0;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _followersSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _followingSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _relationSub;
  bool isMutualWepree = false;
  bool hasWepreedTarget = false;
  bool hasBeenWepreedByTarget = false;
  bool isBlocked = false;

  @override
  void initState() {
    super.initState();

    targetUserId = widget.userId ?? currentUser?.uid ?? '';

    _fetchUserData();
    _listenToFollows();
    _checkWepreeStatus();
  }

  void _listenToFollows() {
    if (targetUserId.isEmpty) return;
    final follows = FirebaseFirestore.instance.collection('follows');
    _followersSub = follows.where('followingId', isEqualTo: targetUserId)
        .snapshots().listen((s) {
      if (mounted) setState(() => _followerCount = s.docs.length);
    }, onError: (e) => debugPrint('Followers stream: $e'));
    _followingSub = follows.where('followerId', isEqualTo: targetUserId)
        .snapshots().listen((s) {
      if (mounted) setState(() => _followingCount = s.docs.length);
    }, onError: (e) => debugPrint('Following stream: $e'));
    if (currentUser != null && currentUser!.uid != targetUserId) {
      _relationSub = follows.doc('${currentUser!.uid}_$targetUserId')
          .snapshots().listen((s) {
        if (mounted && !_followBusy) setState(() => isFollowing = s.exists);
      }, onError: (e) => debugPrint('Follow status stream: $e'));
    }
  }

  @override
  void dispose() {
    _followersSub?.cancel();
    _followingSub?.cancel();
    _relationSub?.cancel();
    super.dispose();
  }

// ============================================================
// WEPREE STATUS
// ============================================================

  Future<void> _checkWepreeStatus() async {
    if (currentUser == null || targetUserId == currentUser!.uid) {
      return;
    }

    final docId = currentUser!.uid.compareTo(targetUserId) <= 0
        ? '${currentUser!.uid}_$targetUserId'
        : '${targetUserId}_${currentUser!.uid}';

    FirebaseFirestore.instance
        .collection('wepree_interactions')
        .doc(docId)
        .snapshots()
        .listen((doc) {
      if (!doc.exists) {
        if (mounted) {
          setState(() {
            isMutualWepree = false;
            hasWepreedTarget = false;
            hasBeenWepreedByTarget = false;
          });
        }
        return;
      }

      final data = doc.data()!;

      final wepreeBy = List<String>.from(
        data['wepreeBy'] ?? [],
      );

      if (mounted) {
        setState(() {
          isMutualWepree = data['isMutual'] ?? false;

          hasWepreedTarget = wepreeBy.contains(currentUser!.uid);

          hasBeenWepreedByTarget = wepreeBy.contains(targetUserId);
        });
      }
    });
  }

  Future<void> _handleWepree() async {
    if (currentUser == null || targetUserId == currentUser!.uid) {
      return;
    }

    final docId = currentUser!.uid.compareTo(targetUserId) <= 0
        ? '${currentUser!.uid}_$targetUserId'
        : '${targetUserId}_${currentUser!.uid}';

    final docRef =
    FirebaseFirestore.instance.collection('wepree_interactions').doc(docId);

    final doc = await docRef.get();

    final currentUserDoc = await FirebaseFirestore.instance
        .collection('users')
        .doc(currentUser!.uid)
        .get();

    final currentHandle = currentUserDoc.data()?['handle'] ?? 'someone';

    final currentName = currentUserDoc.data()?['fullName'] ?? 'Someone';

    final chatUsers = [
      currentUser!.uid,
      targetUserId,
    ]..sort();

    final chatQuery = await FirebaseFirestore.instance
        .collection('chats')
        .where(
      'users',
      arrayContains: currentUser!.uid,
    )
        .get();

    String? chatId;

    for (var d in chatQuery.docs) {
      final users = List<String>.from(d['users'] ?? []);

      if (users.length == 2 && users.contains(targetUserId)) {
        chatId = d.id;
        break;
      }
    }

    if (chatId == null) {
      final dRef = await FirebaseFirestore.instance.collection('chats').add({
        'users': chatUsers,
        'lastMessage': '',
        'lastMessageTime': FieldValue.serverTimestamp(),
      });

      chatId = dRef.id;
    }

    if (!doc.exists) {
      await docRef.set({
        'users': [
          currentUser!.uid,
          targetUserId,
        ],
        'wepreeBy': [
          currentUser!.uid,
        ],
        'isMutual': false,
        'lastInteraction': FieldValue.serverTimestamp(),
      });

      await FirebaseFirestore.instance
          .collection('users')
          .doc(targetUserId)
          .collection('notifications')
          .add({
        'type': 'wepree_request',
        'message': '@$currentHandle wepreed you!',
        'senderId': currentUser!.uid,
        'senderName': currentName,
        'groupId': chatId,
        'timestamp': FieldValue.serverTimestamp(),
        'isRead': false,
      });
    } else {
      final data = doc.data()!;

      final wepreeBy = List<String>.from(
        data['wepreeBy'] ?? [],
      );

      if (!wepreeBy.contains(currentUser!.uid)) {
        await docRef.update({
          'wepreeBy': FieldValue.arrayUnion([
            currentUser!.uid,
          ]),
          'isMutual': true,
          'lastInteraction': FieldValue.serverTimestamp(),
        });

        await FirebaseFirestore.instance
            .collection('users')
            .doc(targetUserId)
            .collection('notifications')
            .add({
          'type': 'wepree_back',
          'message': '@$currentHandle wepreed you back!',
          'senderId': currentUser!.uid,
          'senderName': currentName,
          'groupId': chatId,
          'timestamp': FieldValue.serverTimestamp(),
          'isRead': false,
        });
      }
    }
  }

// ============================================================
// FETCH PROFILE
// ============================================================

  Future<void> _fetchUserData() async {
    if (targetUserId.isEmpty) return;

    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(targetUserId)
          .get(const GetOptions(source: Source.server));

      final data = doc.data() ?? {};

      // Follow status and counts are maintained by /follows listeners.

      final groupsSnapshot = await FirebaseFirestore.instance
          .collection('groups')
          .where(
        'members',
        arrayContains: targetUserId,
      )
          .get();

      int totalPosts = 0;

      try {
        final postsCount = await FirebaseFirestore.instance
            .collection('posts')
            .where(
          'userId',
          isEqualTo: targetUserId,
        )
            .where(
          'showHandle',
          isEqualTo: true,
        )
            .count()
            .get();

        final loopsCount = await FirebaseFirestore.instance
            .collection('loops')
            .where(
          'userId',
          isEqualTo: targetUserId,
        )
            .where(
          'showHandle',
          isEqualTo: true,
        )
            .count()
            .get();

        final quotesCount = await FirebaseFirestore.instance
            .collection('quotes')
            .where(
          'userId',
          isEqualTo: targetUserId,
        )
            .where(
          'showHandle',
          isEqualTo: true,
        )
            .count()
            .get();

        totalPosts = (postsCount.count ?? 0) +
            (loopsCount.count ?? 0) +
            (quotesCount.count ?? 0);
      } catch (e) {
        debugPrint(
          'Error counting user posts: $e',
        );
      }

      if (!mounted) return;

      setState(() {
        userData = {
          'username': data['fullName'] ?? 'No Username',
          'handle': data['handle'] ?? '',
          'bio': data['bio'] ?? 'No bio yet.',
          'link': data['link'] ?? '',
          'profilePic': data['profilePic'] ?? '',
          'followersCount': _followerCount,
          'followingCount': _followingCount,
          'groups': groupsSnapshot.docs.map((d) => d['groupName']).toList(),
          'followers': const <String>[],
          'totalPosts': totalPosts,
        };

        isBlocked =
            (data['blockedUsers'] as List?)?.contains(currentUser?.uid) ??
                false;
      });
    } catch (e) {
      debugPrint('PROFILE FETCH FAILED: $e');
      if (!mounted) return;
// Keep the last known profile instead of replacing it with blanks.
      if (userData == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not load profile from Firebase.')),
        );
      }
    }
  }

// ============================================================
// FOLLOW
// ============================================================

  Future<void> _toggleFollow() async {
    if (currentUser == null || targetUserId == currentUser!.uid || _followBusy) return;
    final previous = isFollowing;
    setState(() {
      _followBusy = true;
      isFollowing = !previous;
    });
    try {
      final ref = FirebaseFirestore.instance.collection('follows')
          .doc('${currentUser!.uid}_$targetUserId');
      if (previous) {
        await ref.delete();
      } else {
        await ref.set({
          'followerId': currentUser!.uid,
          'followingId': targetUserId,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      if (mounted) setState(() => isFollowing = !previous);
    } catch (e) {
      if (mounted) {
        setState(() => isFollowing = previous);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update follow: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _followBusy = false);
    }
  }

// ============================================================
// SHARE PROFILE
// ============================================================

  Future<void> _shareProfile() async {
    if (userData == null) return;

    final name = (userData!['username'] ?? 'Wepree user').toString().trim();
    final handle = (userData!['handle'] ?? '').toString().trim();
    final bio = (userData!['bio'] ?? '').toString().trim();
    final link = (userData!['link'] ?? '').toString().trim();

    final message = StringBuffer()
      ..writeln(name.isNotEmpty ? name : 'Wepree user');

    if (handle.isNotEmpty) {
      message.writeln('@$handle');
    }

    if (bio.isNotEmpty && bio != 'No bio yet.') {
      message
        ..writeln()
        ..writeln(bio);
    }

    if (link.isNotEmpty) {
      message
        ..writeln()
        ..writeln(link);
    }

    message
      ..writeln()
      ..writeln('Check out this profile on Wepree!');

    try {
      await Share.share(
        message.toString().trim(),
        subject: 'Check out ${name.isNotEmpty ? name : 'this'} on Wepree',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not share profile: $e')),
      );
    }
  }

// ============================================================
// MESSAGE
// ============================================================

  Future<void> _messageUser() async {
    if (currentUser == null || targetUserId == currentUser!.uid) {
      return;
    }

    final chatService = ChatService();

    final users = [
      currentUser!.uid,
      targetUserId,
    ]..sort();

    final query = await FirebaseFirestore.instance
        .collection('chats')
        .where(
      'users',
      arrayContains: currentUser!.uid,
    )
        .get();

    String? chatId;

    for (var doc in query.docs) {
      final chatUsers = List<String>.from(
        doc['users'] ?? [],
      );

      if (chatUsers.length == 2 && chatUsers.contains(targetUserId)) {
        chatId = doc.id;
        break;
      }
    }

    if (chatId == null) {
      final docRef = await FirebaseFirestore.instance.collection('chats').add({
        'users': users,
        'lastMessage': '',
        'lastMessageTime': FieldValue.serverTimestamp(),
      });

      chatId = docRef.id;
    }

    if (!mounted) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserChatScreen(
          chatId: chatId!,
          recipientId: targetUserId,
          recipientName: userData!['username'],
          recipientPhoto: userData!['profilePic'],
          recipientHandle: userData!['handle'].toString().isNotEmpty
              ? '@${userData!['handle']}'
              : null,
        ),
      ),
    );
  }

// ============================================================
// EDIT PROFILE
// ============================================================

  Future<void> _showEditSheet() async {
    final updated = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      clipBehavior: Clip.none,
      builder: (_) {
        return SafeArea(
          top: false,
          bottom: true,
          minimum: const EdgeInsets.only(
            bottom: 8,
          ),
          child: _EditProfileSheet(
            userId: currentUser!.uid,
            userData: userData!,
          ),
        );
      },
    );

    if (updated == true && mounted) {
      _fetchUserData();
    }
  }

// ============================================================
// BUILD
// ============================================================

  @override
  Widget build(BuildContext context) {
    if (userData == null) {
      return Scaffold(
        backgroundColor: Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF0D0D0D)
            : const Color(0xFFF7F7F5),
        body: Center(
          child: CircularProgressIndicator(color: ThemeProvider.peach),
        ),
      );
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor =
    isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF7F7F5);
    final cardColor = isDark ? const Color(0xFF171717) : Colors.white;
    final accentColor = ThemeProvider.peach;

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
            userData!['username']?.toString() ?? 'Profile',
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
            if (targetUserId != currentUser?.uid)
              IconButton(
                tooltip: 'More options',
                icon: Icon(
                  Icons.more_horiz_rounded,
                  color: isDark ? Colors.white : Colors.black,
                ),
                onPressed: _showProfileMenu,
              ),
            const SizedBox(width: 6),
          ],
        ),
        body: StreamBuilder<DocumentSnapshot>(
          stream: FirebaseFirestore.instance
              .collection('users')
              .doc(targetUserId)
              .snapshots(),
          builder: (context, userDocSnap) {
            if (userDocSnap.hasData && userDocSnap.data!.exists) {
              final d = userDocSnap.data!.data() as Map<String, dynamic>;
// Follow counts come from the /follows collection listeners.
              userData!['followersCount'] = _followerCount;
              userData!['followingCount'] = _followingCount;
              userData!['profilePic'] =
                  d['profilePic'] ?? userData!['profilePic'];
              userData!['username'] = d['fullName'] ?? userData!['username'];
              userData!['handle'] = d['handle'] ?? userData!['handle'];
              userData!['bio'] = d['bio'] ?? userData!['bio'];
              userData!['link'] = d['link'] ?? userData!['link'];

            }

            return Column(
              children: [
// Scrollable profile header, matching GroupProfileScreen.
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                          child: Column(
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  _buildProfileAvatar(isDark),
                                  const SizedBox(width: 22),
                                  Expanded(
                                    child: Row(
                                      mainAxisAlignment:
                                      MainAxisAlignment.spaceAround,
                                      children: [
                                        _modernStat('Posts',
                                            userData!['totalPosts'], isDark),
                                        _modernStat(
                                            'Followers',
                                            userData!['followersCount'],
                                            isDark,
                                            onTap: () => _openProfileList('Followers')),
                                        _modernStat(
                                            'Following',
                                            userData!['followingCount'],
                                            isDark,
                                            onTap: () => _openProfileList('Following')),
                                        _modernStat(
                                            'Groups',
                                            (userData!['groups'] as List).length,
                                            isDark,
                                            onTap: () => _openProfileList('Groups')),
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
                                    Text(
                                      userData!['username']?.toString() ??
                                          'Wepree user',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 19,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.3,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black,
                                      ),
                                    ),
                                    if ((userData!['handle'] ?? '')
                                        .toString()
                                        .isNotEmpty) ...[
                                      const SizedBox(height: 5),
                                      Text(
                                        '@${userData!['handle']}',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: accentColor,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),
// Bio and website use the same rounded card treatment
// as the group description panel.
                              if ((userData!['bio'] ?? '')
                                  .toString()
                                  .isNotEmpty ||
                                  (userData!['link'] ?? '')
                                      .toString()
                                      .isNotEmpty)
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 13),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF151515)
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                      color: isDark
                                          ? Colors.white.withOpacity(0.06)
                                          : Colors.black.withOpacity(0.05),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                    children: [
                                      if ((userData!['bio'] ?? '')
                                          .toString()
                                          .isNotEmpty)
                                        Text(
                                          userData!['bio'].toString(),
                                          style: TextStyle(
                                            fontSize: 14,
                                            height: 1.45,
                                            color: isDark
                                                ? Colors.white70
                                                : Colors.black87,
                                          ),
                                        ),
                                      if ((userData!['link'] ?? '')
                                          .toString()
                                          .isNotEmpty) ...[
                                        if ((userData!['bio'] ?? '')
                                            .toString()
                                            .isNotEmpty)
                                          const SizedBox(height: 10),
                                        Row(
                                          children: [
                                            Icon(Icons.link_rounded,
                                                size: 16, color: accentColor),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                userData!['link'].toString(),
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                  color: accentColor,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              const SizedBox(height: 18),
                              Row(
                                children: [
                                  if (targetUserId == currentUser?.uid)
                                    Expanded(
                                      child: _modernButton(
                                        text: 'Edit Profile',
                                        icon: Icons.edit_rounded,
                                        onTap: _showEditSheet,
                                        isDark: isDark,
                                        outlined: false,
                                      ),
                                    )
                                  else ...[
                                    Expanded(
                                      child: _modernButton(
                                        text: isFollowing
                                            ? 'Following'
                                            : 'Follow',
                                        icon: isFollowing
                                            ? Icons.check_rounded
                                            : Icons.person_add_alt_1_rounded,
                                        onTap: _followBusy ? () {} : _toggleFollow,
                                        isDark: isDark,
                                        outlined: false,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: _modernButton(
                                        text: 'Message',
                                        icon: Icons.chat_bubble_outline_rounded,
                                        onTap: _messageUser,
                                        isDark: isDark,
                                        outlined: true,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(child: _modernWepreeButton()),
                                  ],
                                  const SizedBox(width: 8),
                                  _iconActionButton(
                                    Icons.share,
                                    isDark,
                                    onTap: _shareProfile,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
// Segmented tabs styled to match GroupProfileScreen.
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF171717)
                        : const Color(0xFFEDEDEB),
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
                    unselectedLabelColor:
                    isDark ? Colors.white54 : Colors.black45,
                    labelStyle: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w700),
                    unselectedLabelStyle: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w600),
                    splashFactory: NoSplash.splashFactory,
                    overlayColor: WidgetStateProperty.all(Colors.transparent),
                    tabs: const [
                      Tab(
                          icon: Icon(Icons.grid_view_rounded, size: 18),
                          text: 'Images',
                          height: 54),
                      Tab(
                          icon:
                          Icon(Icons.play_circle_outline_rounded, size: 18),
                          text: 'Loops',
                          height: 54),
                      Tab(
                          icon: Icon(Icons.format_quote_rounded, size: 18),
                          text: 'Quotes',
                          height: 54),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  flex: 2,
                  child: TabBarView(
                    children: [
                      _ProfileMediaGrid(type: 'image', userId: targetUserId),
                      _ProfileMediaGrid(type: 'loop', userId: targetUserId),
                      _ProfileQuoteList(userId: targetUserId),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

// ============================================================
// PROFILE MENU
// ============================================================

  void _showProfileMenu() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final cardColor = isDark ? const Color(0xFF171717) : Colors.white;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      useSafeArea: true,
      builder: (_) {
        return SafeArea(
          child: Container(
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(
              20,
              12,
              20,
              20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withOpacity(.4),
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                const SizedBox(
                  height: 20,
                ),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15),
                  ),
                  leading: const Icon(
                    Icons.block_outlined,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Block User',
                  ),
                  onTap: () async {
                    Navigator.pop(context);

                    await DatabaseService().blockUser(
                      currentUser!.uid,
                      targetUserId,
                    );

                    if (!mounted) return;

                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'User blocked',
                        ),
                      ),
                    );
                  },
                ),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15),
                  ),
                  leading: const Icon(
                    Icons.flag_outlined,
                  ),
                  title: const Text(
                    'Report User',
                  ),
                  onTap: () {
                    Navigator.pop(context);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

// ============================================================
// PROFILE AVATAR
// ============================================================

  Widget _buildProfileAvatar(
      bool isDark,
      ) {
    final accent = _accentColor(isDark);

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [
            accent,
            accent.withOpacity(.35),
          ],
        ),
      ),
      child: CircleAvatar(
        radius: 46,
        backgroundColor:
        isDark ? const Color(0xFF242424) : const Color(0xFFE9E9E9),
        backgroundImage: _profileImageProvider(userData!['profilePic']),
        child: _profileImageProvider(userData!['profilePic']) == null
            ? Icon(
          Icons.person_rounded,
          size: 48,
          color: isDark ? Colors.white54 : Colors.black26,
        )
            : null,
      ),
    );
  }

// ============================================================
// GROUPS
// ============================================================

  void _openProfileList(String title) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ProfileConnectionsScreen(
          userId: targetUserId,
          title: title,
        ),
      ),
    ).then((_) {
      if (mounted) _fetchUserData();
    });
  }

// ============================================================
// STAT
// ============================================================

  Widget _modernStat(
      String label,
      dynamic value,
      bool isDark, {
        VoidCallback? onTap,
      }) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 7),
        child: Column(
          children: [
            Text(
              value.toString(),
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
            const SizedBox(
              height: 3,
            ),
            Text(
              label,
              style: const TextStyle(
                fontSize: 11.5,
                color: Colors.grey,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

// ============================================================
// BUTTON
// ============================================================

  Widget _modernButton({
    required String text,
    required IconData icon,
    required VoidCallback onTap,
    required bool isDark,
    bool outlined = false,
  }) {
    final accent = _accentColor(isDark);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          height: 44,
          decoration: BoxDecoration(
            color: outlined
                ? (isDark ? const Color(0xFF1B1B1B) : Colors.white)
                : accent,
            borderRadius: BorderRadius.circular(14),
            border: outlined
                ? Border.all(
              color: isDark
                  ? Colors.white.withOpacity(.10)
                  : Colors.black.withOpacity(.08),
            )
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: outlined
                    ? (isDark ? Colors.white : Colors.black)
                    : (isDark ? Colors.black : Colors.white),
              ),
              const SizedBox(
                width: 6,
              ),
              Flexible(
                child: Text(
                  text,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: outlined
                        ? (isDark ? Colors.white : Colors.black)
                        : (isDark ? Colors.black : Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

// ============================================================
// ICON BUTTON
// ============================================================

  Widget _iconActionButton(
      IconData icon,
      bool isDark, {
        required VoidCallback onTap,
      }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1B1B1B) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark
                  ? Colors.white.withOpacity(.08)
                  : Colors.black.withOpacity(.07),
            ),
          ),
          child: Icon(
            icon,
            size: 18,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
      ),
    );
  }

// ============================================================
// WEPREE BUTTON
// ============================================================

  Widget _modernWepreeButton() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final accent = _accentColor(isDark);

    final sent = hasWepreedTarget && !hasBeenWepreedByTarget;

    String label = 'WEPREE';

    if (sent) {
      label = 'SENT';
    } else if (!hasWepreedTarget && hasBeenWepreedByTarget) {
      label = 'BACK';
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: sent ? null : _handleWepree,
        child: Container(
          height: 42,
          decoration: BoxDecoration(
            color: sent
                ? (isDark ? const Color(0xFF292929) : const Color(0xFFE2E2E2))
                : accent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w900,
                letterSpacing: .8,
                color:
                sent ? Colors.grey : (isDark ? Colors.black : Colors.white),
              ),
            ),
          ),
        ),
      ),
    );
  }

// ============================================================
// ACCENT
// ============================================================

  Color _accentColor(
      bool isDark,
      ) {
    return ThemeProvider.peach;
  }
}

// ==================================================================
// PROFILE MEDIA GRID
// ==================================================================

class _ProfileMediaGrid extends StatelessWidget {
  final String type;
  final String userId;

  const _ProfileMediaGrid({
    required this.type,
    required this.userId,
  });

  @override
  Widget build(
      BuildContext context,
      ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final collection = type == 'image' ? 'posts' : 'loops';

    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection(collection)
          .where(
        'userId',
        isEqualTo: userId,
      )
          .where(
        'showHandle',
        isEqualTo: true,
      )
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(),
          );
        }

        final docs = snapshot.data!.docs;

        if (docs.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  type == 'image'
                      ? Icons.photo_library_outlined
                      : Icons.loop_rounded,
                  size: 42,
                  color: Colors.grey.withOpacity(.45),
                ),
                const SizedBox(
                  height: 10,
                ),
                Text(
                  type == 'image' ? 'No images yet' : 'No loops yet',
                  style: const TextStyle(
                    color: Colors.grey,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          );
        }

        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(
            8,
            4,
            8,
            20,
          ),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 5,
            crossAxisSpacing: 5,
          ),
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final data = docs[index].data() as Map<String, dynamic>;

            final mediaUrls = data['mediaUrls'];

            String url = '';

            if (data['imageUrl'] != null) {
              url = data['imageUrl'];
            } else if (data['videoUrl'] != null) {
              url = data['videoUrl'];
            } else if (mediaUrls is List && mediaUrls.isNotEmpty) {
              url = mediaUrls.first.toString();
            }

            return ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PostFullScreen(
                        type: type == 'image' ? PostType.image : PostType.loop,
                        initialIndex: index,
                        posts: docs,
                        collectionPath: collection,
                      ),
                    ),
                  );
                },
                child: type == 'image'
                    ? Image.network(
                  url,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) {
                    return Container(
                      color: isDark
                          ? const Color(
                        0xFF1A1A1A,
                      )
                          : const Color(
                        0xFFE9E9E9,
                      ),
                      child: const Icon(
                        Icons.broken_image_outlined,
                        color: Colors.grey,
                      ),
                    );
                  },
                )
                    : _VideoThumbnail(
                  url: url,
                ),
              ),
            );
          },
        );
      },
    );
  }
}

// ==================================================================
// VIDEO THUMBNAIL
// ==================================================================

class _VideoThumbnail extends StatefulWidget {
  final String url;

  const _VideoThumbnail({
    required this.url,
  });

  @override
  State<_VideoThumbnail> createState() => _VideoThumbnailState();
}

class _VideoThumbnailState extends State<_VideoThumbnail> {
  late VideoPlayerController _controller;

  @override
  void initState() {
    super.initState();

    _controller = VideoPlayerController.networkUrl(
      Uri.parse(widget.url),
    )..initialize().then((_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(
      BuildContext context,
      ) {
    if (!_controller.value.isInitialized) {
      return Container(
        color: Colors.grey.withOpacity(.15),
        child: const Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
            ),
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
            width: _controller.value.size.width,
            height: _controller.value.size.height,
            child: VideoPlayer(
              _controller,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.black.withOpacity(.18),
              ],
            ),
          ),
        ),
        const Center(
          child: Icon(
            Icons.play_circle_fill_rounded,
            color: Colors.white,
            size: 38,
            shadows: [
              Shadow(
                color: Colors.black54,
                blurRadius: 8,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ==================================================================
// PROFILE QUOTES
// ==================================================================

class _ProfileQuoteList extends StatelessWidget {
  final String userId;

  const _ProfileQuoteList({
    required this.userId,
  });

  @override
  Widget build(
      BuildContext context,
      ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final accent = ThemeProvider.peach;

    final cardColor = isDark ? const Color(0xFF171717) : Colors.white;

    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('quotes')
          .where(
        'userId',
        isEqualTo: userId,
      )
          .where(
        'showHandle',
        isEqualTo: true,
      )
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(),
          );
        }

        final docs = snapshot.data!.docs;

        if (docs.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.format_quote_rounded,
                  size: 42,
                  color: Colors.grey.withOpacity(.45),
                ),
                const SizedBox(
                  height: 10,
                ),
                const Text(
                  'No quotes yet',
                  style: TextStyle(
                    color: Colors.grey,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.only(
            top: 8,
            bottom: 20,
          ),
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final data = docs[index].data() as Map<String, dynamic>;

            final text = data['text'] ?? '';

            return Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 6,
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(
                    20,
                  ),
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
                    decoration: BoxDecoration(
                      color: cardColor,
                      borderRadius: BorderRadius.circular(
                        20,
                      ),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withOpacity(.06)
                            : Colors.black.withOpacity(.06),
                      ),
                    ),
                    padding: const EdgeInsets.all(
                      20,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.format_quote_rounded,
                          size: 30,
                          color: accent,
                        ),
                        const SizedBox(
                          width: 12,
                        ),
                        Expanded(
                          child: Text(
                            text,
                            style: TextStyle(
                              fontSize: 16,
                              height: 1.45,
                              fontWeight: FontWeight.w500,
                              color: isDark ? Colors.white : Colors.black,
                            ),
                          ),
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

// ==================================================================
// EDIT PROFILE SHEET
// ==================================================================

class _EditProfileSheet extends StatefulWidget {
  final String userId;
  final Map<String, dynamic> userData;

  const _EditProfileSheet({
    required this.userId,
    required this.userData,
  });

  @override
  State<_EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<_EditProfileSheet> {
  late TextEditingController handleController;

  late TextEditingController nameController;

  late TextEditingController bioController;

  late TextEditingController linkController;

  File? _imageFile;

  bool _saving = false;

  @override
  void initState() {
    super.initState();

    handleController = TextEditingController(
      text: widget.userData['handle'],
    );

    nameController = TextEditingController(
      text: widget.userData['username'],
    );

    bioController = TextEditingController(
      text: widget.userData['bio'],
    );

    linkController = TextEditingController(
      text: widget.userData['link'],
    );
  }

  @override
  void dispose() {
    handleController.dispose();
    nameController.dispose();
    bioController.dispose();
    linkController.dispose();
    super.dispose();
  }

// ============================================================
// PICK IMAGE
// ============================================================

  Future<void> _pickImage() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
    );

    if (picked != null && mounted) {
      setState(() {
        _imageFile = File(picked.path);
      });
    }
  }

// ============================================================
// SAVE
// ============================================================

  Future<void> _save() async {
    if (_saving) return;

    final newHandle = handleController.text.trim().replaceFirst(RegExp(r'^@'), '');
    final newName = nameController.text.trim();

    if (newHandle.isEmpty || newName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(
          newHandle.isEmpty ? 'Username cannot be empty' : 'Name cannot be empty',
        )),
      );
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _saving = true);

    try {
      final signedInUser = FirebaseAuth.instance.currentUser;
      if (signedInUser == null || signedInUser.uid != widget.userId) {
        throw StateError('Please sign in to update your own profile.');
      }

      String profilePicUrl =
      (widget.userData['profilePic'] ?? '').toString().trim();

      if (_imageFile != null) {
        final bytes = await _imageFile!.readAsBytes();
        final uploaded = await CloudinaryUploader.uploadMedia(bytes, 'image')
            .timeout(const Duration(seconds: 40));
        if (uploaded == null || uploaded.trim().isEmpty) {
          throw StateError('Photo upload failed. Please try again.');
        }
        profilePicUrl = uploaded.trim();
      }

      debugPrint('PROFILE SAVE: UID=${signedInUser.uid}');
      debugPrint('PROFILE SAVE: Project=${FirebaseFirestore.instance.app.options.projectId}');
      debugPrint('PROFILE SAVE: Writing users/${signedInUser.uid}');

      // This service updates only editable fields, preserving followers,
      // groups, moderation flags, and other user document fields.
      await DatabaseService().updateProfile(
        uid: signedInUser.uid,
        fullName: newName,
        handle: newHandle,
        bio: bioController.text.trim(),
        link: linkController.text.trim(),
        profilePic: profilePicUrl,
      );

      debugPrint('PROFILE SAVE: Success');
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on FirebaseException catch (error) {
      debugPrint('PROFILE SAVE: Firebase ${error.plugin}/${error.code}: ${error.message}');
      if (!mounted) return;
      final message = error.code == 'permission-denied'
          ? 'Firebase denied the profile update. Check your published Firestore rules and App Check enforcement.'
          : 'Could not save profile: ${error.message ?? error.code}';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (error) {
      debugPrint('PROFILE SAVE FAILED: $error');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(
          error is StateError ? error.message.toString() : 'Could not save profile: $error',
        )),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

// ============================================================
// BUILD EDIT SHEET
// ============================================================

  @override
  Widget build(
      BuildContext context,
      ) {
    final mediaQuery = MediaQuery.of(context);

    final isDark = Theme.of(context).brightness == Brightness.dark;

    final accent = ThemeProvider.peach;

    final backgroundColor =
    isDark ? const Color(0xFF141414) : const Color(0xFFF8F8F6);

// ----------------------------------------------------------
// IMPORTANT:
//
// viewInsets.bottom = keyboard height
// viewPadding.bottom = physical navigation-bar safe area
//
// We use the larger value so the sheet never sits underneath
// either the keyboard OR the phone's navigation area.
// ----------------------------------------------------------

    final bottomInset = mediaQuery.viewInsets.bottom;

    final bottomSafeArea = mediaQuery.viewPadding.bottom;

    final bottomPadding =
    bottomInset > bottomSafeArea ? bottomInset : bottomSafeArea;

    final maxSheetHeight = mediaQuery.size.height * .92;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: maxSheetHeight,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(30),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            bottom: true,
            child: Padding(
              padding: EdgeInsets.only(
                left: 22,
                right: 22,
                top: 12,
                bottom: bottomPadding + 14,
              ),
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                keyboardDismissBehavior:
                ScrollViewKeyboardDismissBehavior.onDrag,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
// =================================================
// DRAG HANDLE
// =================================================

                    Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.withOpacity(.4),
                        borderRadius: BorderRadius.circular(
                          20,
                        ),
                      ),
                    ),

                    const SizedBox(
                      height: 22,
                    ),

// =================================================
// TITLE
// =================================================

                    Row(
                      children: [
                        Text(
                          'Edit Profile',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.5,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          onPressed: _saving
                              ? null
                              : () => Navigator.pop(
                            context,
                            false,
                          ),
                          icon: const Icon(
                            Icons.close_rounded,
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(
                      height: 22,
                    ),

// =================================================
// PROFILE PHOTO
// =================================================

                    Stack(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(
                            3,
                          ),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              colors: [
                                accent,
                                accent.withOpacity(
                                  .3,
                                ),
                              ],
                            ),
                          ),
                          child: CircleAvatar(
                            radius: 55,
                            backgroundColor: isDark
                                ? const Color(
                              0xFF242424,
                            )
                                : const Color(
                              0xFFE9E9E9,
                            ),
                            backgroundImage: _imageFile != null
                                ? FileImage(_imageFile!)
                                : _profileImageProvider(
                                widget.userData['profilePic']),
                            child: (_imageFile == null &&
                                _profileImageProvider(
                                    widget.userData['profilePic']) ==
                                    null)
                                ? Icon(
                              Icons.person_rounded,
                              size: 58,
                              color: isDark
                                  ? Colors.white54
                                  : Colors.black26,
                            )
                                : null,
                          ),
                        ),
                        Positioned(
                          right: 0,
                          bottom: 2,
                          child: Material(
                            color: accent,
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: _saving ? null : _pickImage,
                              child: const Padding(
                                padding: EdgeInsets.all(10),
                                child: Icon(
                                  Icons.camera_alt_rounded,
                                  size: 18,
                                  color: Colors.black,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(
                      height: 10,
                    ),

                    TextButton(
                      onPressed: _saving ? null : _pickImage,
                      child: Text(
                        'Change profile photo',
                        style: TextStyle(
                          color: accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),

                    const SizedBox(
                      height: 22,
                    ),

// =================================================
// HANDLE
// =================================================

                    _modernTextField(
                      controller: handleController,
                      label: 'Username',
                      prefix: '@',
                      icon: Icons.alternate_email_rounded,
                      isDark: isDark,
                    ),

                    const SizedBox(
                      height: 13,
                    ),

// =================================================
// NAME
// =================================================

                    _modernTextField(
                      controller: nameController,
                      label: 'Name',
                      icon: Icons.person_outline_rounded,
                      isDark: isDark,
                    ),

                    const SizedBox(
                      height: 13,
                    ),

// =================================================
// BIO
// =================================================

                    _modernTextField(
                      controller: bioController,
                      label: 'Bio',
                      icon: Icons.description_outlined,
                      isDark: isDark,
                      maxLines: 4,
                    ),

                    const SizedBox(
                      height: 13,
                    ),

// =================================================
// LINK
// =================================================

                    _modernTextField(
                      controller: linkController,
                      label: 'Website',
                      icon: Icons.link_rounded,
                      isDark: isDark,
                    ),

                    const SizedBox(
                      height: 24,
                    ),

// =================================================
// SAVE / CANCEL
// =================================================

                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 48,
                            child: OutlinedButton(
                              onPressed: _saving
                                  ? null
                                  : () => Navigator.pop(
                                context,
                                false,
                              ),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(
                                  color: isDark
                                      ? Colors.white.withOpacity(
                                    .12,
                                  )
                                      : Colors.black.withOpacity(
                                    .1,
                                  ),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    15,
                                  ),
                                ),
                              ),
                              child: Text(
                                'Cancel',
                                style: TextStyle(
                                  color: isDark ? Colors.white : Colors.black,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(
                          width: 12,
                        ),
                        Expanded(
                          child: SizedBox(
                            height: 48,
                            child: ElevatedButton(
                              onPressed: _saving ? null : _save,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: accent,
                                foregroundColor:
                                isDark ? Colors.black : Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    15,
                                  ),
                                ),
                              ),
                              child: _saving
                                  ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                                  : const Text(
                                'Save Changes',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

// ============================================================
// EDIT FIELD
// ============================================================

  Widget _modernTextField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    required bool isDark,
    String? prefix,
    int maxLines = 1,
  }) {
    final accent = ThemeProvider.peach;

    return TextSelectionTheme(
      data: TextSelectionThemeData(
// Cursor
        cursorColor: isDark ? Colors.white : Colors.black,

// Text selection highlight
        selectionColor: isDark ? Colors.white24 : Colors.black12,

// Teardrop selection handle
        selectionHandleColor: isDark ? Colors.white : Colors.black,
      ),
      child: TextField(
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        controller: controller,
        maxLines: maxLines,

// Cursor color
        cursorColor: isDark ? Colors.white : Colors.black,

        style: TextStyle(
          color: isDark ? Colors.white : Colors.black,
          fontSize: 14,
        ),

        decoration: InputDecoration(
          labelText: label,
          prefixText: prefix,
          prefixIcon: Icon(
            icon,
            size: 20,
            color: Colors.grey,
          ),
          labelStyle: const TextStyle(
            color: Colors.grey,
          ),
          floatingLabelStyle: TextStyle(
            color: accent,
            fontWeight: FontWeight.w600,
          ),
          filled: true,
          fillColor: isDark ? const Color(0xFF1D1D1D) : Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: BorderSide(
              color: isDark
                  ? Colors.white.withOpacity(.06)
                  : Colors.black.withOpacity(.06),
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: BorderSide(
              color: accent,
              width: 1.5,
            ),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 15,
          ),
        ),
      ),
    );
  }
}

// Followers, Following and Groups open as separate, live Firestore lists.
class _ProfileConnectionsScreen extends StatelessWidget {
  final String userId;
  final String title;

  const _ProfileConnectionsScreen({
    required this.userId,
    required this.title,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? const Color(0xFF0D0D0D) : const Color(0xFFF7F7F5);
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        title: Text(title, style: TextStyle(
          color: dark ? Colors.white : Colors.black,
          fontWeight: FontWeight.w800,
        )),
        iconTheme: IconThemeData(color: dark ? Colors.white : Colors.black),
      ),
      body: title == 'Groups' ? _groupsList(dark) : _peopleList(dark),
    );
  }

  Widget _peopleList(bool dark) {
    final followers = title == 'Followers';
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('follows')
          .where(followers ? 'followingId' : 'followerId', isEqualTo: userId)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return _listMessage('Unable to load $title.');
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final people = snapshot.data!.docs
            .map((doc) => (doc.data()[followers ? 'followerId' : 'followingId'] ?? '').toString())
            .where((uid) => uid.isNotEmpty).toSet().toList();
        if (people.isEmpty) return _listMessage('No ${title.toLowerCase()} yet');
        return ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          itemCount: people.length,
          separatorBuilder: (_, __) => const SizedBox(height: 5),
          itemBuilder: (context, index) => _personTile(context, people[index], dark),
        );
      },
    );
  }

  Widget _personTile(BuildContext context, String uid, bool dark) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('users').doc(uid).snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError || (snapshot.hasData && !snapshot.data!.exists)) {
          return const SizedBox.shrink();
        }
        final user = snapshot.data?.data() ?? <String, dynamic>{};
        final name = (user['fullName'] ?? 'Wepree user').toString();
        final handle = (user['handle'] ?? '').toString().replaceFirst(RegExp(r'^@'), '');
        final photo = _profileImageProvider(user['profilePic']);
        return Card(
          elevation: 0,
          color: dark ? const Color(0xFF171717) : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: ThemeProvider.peach.withOpacity(.13),
              backgroundImage: photo,
              child: photo == null ? const Icon(Icons.person_rounded, color: ThemeProvider.peach) : null,
            ),
            title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: handle.isEmpty ? null : Text('@$handle',
                maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right_rounded, size: 20),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => ProfileScreen(userId: uid),
            )),
          ),
        );
      },
    );
  }

  Widget _groupsList(bool dark) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('groups')
          .where('members', arrayContains: userId).snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return _listMessage('Unable to load groups.');
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final groups = snapshot.data!.docs;
        if (groups.isEmpty) return _listMessage('No groups yet');
        return ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          itemCount: groups.length,
          separatorBuilder: (_, __) => const SizedBox(height: 5),
          itemBuilder: (context, index) {
            final data = groups[index].data();
            final name = (data['groupName'] ?? data['name'] ?? 'Unnamed group').toString();
            // Support both groupHandle and handle used by existing group documents.
            final handle = (data['groupHandle'] ?? data['handle'] ?? '')
                .toString()
                .trim()
                .replaceFirst(RegExp(r'^@'), '');
            return Card(
              elevation: 0,
              color: dark ? const Color(0xFF171717) : Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: ThemeProvider.peach.withOpacity(.13),
                  child: const Icon(Icons.groups_rounded, color: ThemeProvider.peach),
                ),
                title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: handle.isEmpty
                    ? null
                    : Text(
                  '@$handle',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: ThemeProvider.peach,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _listMessage(String message) => Center(
    child: Text(message, style: const TextStyle(color: Colors.grey, fontSize: 14)),
  );
}
