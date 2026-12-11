import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';
import '../services/featured_content_service.dart';
import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:wepree_beta_3/services/deep_link_service.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:wepree_beta_3/helper/helperfunctions.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/callscreen.dart';
import 'package:wepree_beta_3/screens/chatscreen.dart';
import 'package:wepree_beta_3/screens/creategroup.dart';
import 'package:wepree_beta_3/screens/groupaddpost.dart';
import 'package:wepree_beta_3/screens/groupprofilescreen.dart';
import 'package:wepree_beta_3/screens/listscreen.dart';
import 'package:wepree_beta_3/screens/loginscreen.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
import 'package:wepree_beta_3/screens/search.dart';
import 'package:wepree_beta_3/screens/settingsscreen.dart';
import 'package:wepree_beta_3/screens/storyaddpost.dart';
import 'package:wepree_beta_3/screens/trendingpage.dart';
import 'package:wepree_beta_3/services/groupservice.dart';
import 'package:wepree_beta_3/services/notificationservice.dart';
import 'package:wepree_beta_3/services/app_unread_service.dart';
import 'package:wepree_beta_3/services/storyservice.dart';
import 'package:wepree_beta_3/services/PostService.dart';
import 'package:wepree_beta_3/widgets/postcard.dart';
import 'package:wepree_beta_3/widgets/loopwidget.dart';
import 'package:wepree_beta_3/widgets/quotewidget.dart';
import 'package:wepree_beta_3/widgets/storyviewer.dart';

import 'groupchat.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen(
      {super.key, required this.title, this.openNotifications = false});

  final bool openNotifications;

  final String title;

  @override
  State<HomeScreen> createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  int _selectedIndex = 0;
  late final Widget _homeContent;
  late final Widget _searchContent;
  late final Widget _trendingContent;
  late final Widget _messagesContent;
  late final List<Widget> _pages;
  final currentUser = FirebaseAuth.instance.currentUser;
  final StoryService _storyService = StoryService();
  late final Stream<Map<String, List<Story>>> _activeStoriesStream =
  _storyService.fetchActiveStories();

// Keep a stable listener per story author. Their avatar/handle changes live
// without recreating the whole story strip or resetting the feed pages.
  final Map<String, Stream<DocumentSnapshot<Map<String, dynamic>>>>
  _storyUserStreams = {};

  Stream<DocumentSnapshot<Map<String, dynamic>>> _storyUser(String uid) =>
      _storyUserStreams.putIfAbsent(
        uid,
            () =>
            FirebaseFirestore.instance.collection('users').doc(uid).snapshots(),
      );

// ProfileScreen stores relationships in the top-level follows collection.
// A single stable stream keeps story visibility live across tab switches.
  late final Stream<QuerySnapshot<Map<String, dynamic>>>
  _followRelationshipsStream;

  bool hasActiveStory = false;
  String? userProfilePic;
  late StreamSubscription<Map<String, dynamic>> _notificationSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _profileSubscription;

  static const Color peach = ThemeProvider.peach;
  static const Color greenSage = ThemeProvider.greenSage;

  @override
  void initState() {
    super.initState();

    _followRelationshipsStream = FirebaseFirestore.instance
        .collection('follows')
        .where('followerId', isEqualTo: currentUser?.uid ?? '')
        .snapshots();

// Images, Loops and Quotes live in this file (no HomeWidget dependency).
    _homeContent = const _HomeMixedFeed();

    _searchContent = const Search();
    _trendingContent = const TrendingPage();
    _messagesContent = const ListScreen();

    _pages = [
      _homeContent,
      _searchContent,
      _trendingContent,
      _messagesContent,
    ];
    _checkActiveStory();
    _listenToUserProfile();
    _initNotificationListener();

    // Only release shared links once the authenticated Home route exists.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && FirebaseAuth.instance.currentUser != null) {
        DeepLinkService.instance.setReady(true);
      }
    });

    if (widget.openNotifications) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showNotificationPanel();
      });
    }
  }

  void _initNotificationListener() {
    _notificationSubscription =
        NotificationService().notificationStream.listen((data) {
          if (data['type'] == 'call') {
            _handleIncomingCall(data);
          } else {
            _showInAppNotification(data);
          }
        });
  }

  void _handleIncomingCall(Map<String, dynamic> data) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CallScreen(
          callId: data['callId'],
          name: data['callerName'] ?? 'Someone',
          photo: data['callerPic'] ?? '',
          isVideo: data['isVideo'] == 'true',
          isIncoming: true,
        ),
      ),
    );
  }

  Future<void> _showInAppNotification(Map<String, dynamic> data) async {
    if (_isJoinNotice(data)) {
      final groupId = (data['groupId'] ?? '').toString();
      final anonymous = (data['groupType'] ?? '').toString().trim().toLowerCase() == 'anonymous' ||
          (data['groupName'] ?? '').toString().trim().toLowerCase() == 'anonymous' ||
          await _anonymousJoinGroup(groupId);
      if (anonymous) {
        final type = data['type'];
        final groupName = (data['groupName'] ?? 'this group').toString();
        final message = type == 'join_request'
            ? 'Someone wants to join $groupName.'
            : type == 'join_request_approved'
            ? 'Your request to join $groupName was approved!'
            : 'Your request to join $groupName was declined.';
        data = {...data, 'message': message, 'groupType': 'anonymous'};
        // Keep group routing, not the identity of the requesting user.
        for (final key in ['senderId', 'senderHandle', 'requesterId', 'requesterHandle', 'requesterName', 'requesterPic']) {
          data.remove(key);
        }
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(data['message'] ?? 'New notification received'),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'View',
          onPressed: () {
            NotificationService().openFromNotification(data);
          },
        ),
      ),
    );
  }

// Firestore snapshots deliver profile-photo updates to HomeScreen without
// navigating away or manually refreshing. Only rebuild for actual changes.
  void _listenToUserProfile() {
    final uid = currentUser?.uid;
    if (uid == null) return;
    _profileSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .snapshots()
        .listen((doc) {
      final updatedPic = (doc.data()?['profilePic'] ?? '').toString().trim();
      if (!mounted || updatedPic == (userProfilePic ?? '')) return;
      setState(() => userProfilePic = updatedPic);
    }, onError: (Object error) {
      debugPrint('Home profile photo listener failed: $error');
    });
  }

  Future<void> _checkActiveStory() async {
    final uid = currentUser?.uid;
    if (uid == null) return;

    try {
      final stories = await _storyService.fetchUserActiveStories(uid);
      setState(() {
        hasActiveStory = stories.isNotEmpty;
      });
    } catch (e) {
      debugPrint('Error checking active story: $e');
    }
  }

  @override
  void dispose() {
    _notificationSubscription.cancel();
    _profileSubscription?.cancel();
    super.dispose();
  }

  void logout() async {
    DeepLinkService.instance.setReady(false);
    await FirebaseAuth.instance.signOut();
    await HelperFunctions.saveUserLoggedInSharedPreference(false);
    if (mounted) {
      Navigator.pushReplacement(
          context, MaterialPageRoute(builder: (_) => const LoginPage()));
    }
  }

  void _onItemTapped(int index) {
    if (_selectedIndex != index) {
      setState(() => _selectedIndex = index);
    }
  }

  Future<void> pickAndUploadMedia() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const StoryAddPost()),
    );
    _checkActiveStory();
  }

  void _showPostTypeSelector() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        final bottomPadding = MediaQuery.of(context).viewPadding.bottom;

        return Container(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            30 + bottomPadding,
          ),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF171717) : Colors.white,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(28),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.2),
                blurRadius: 25,
                offset: const Offset(0, -8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : Colors.black12,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              Text(
                'Create something',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Choose what you want to share',
                style: TextStyle(
                  fontSize: 14,
                  color: isDark ? Colors.white60 : Colors.black54,
                ),
              ),
              const SizedBox(height: 22),
              _buildPostTypeOption(
                context: context,
                icon: Icons.image_rounded,
                title: 'Image',
                subtitle: 'Share a photo with your community',
                isDark: isDark,
                onTap: () {
                  Navigator.pop(context);
                  _openPostCreator('Posts');
                },
              ),
              const SizedBox(height: 12),
              _buildPostTypeOption(
                context: context,
                icon: Icons.play_circle_fill_rounded,
                title: 'Loop',
                subtitle: 'Share a video up to 5 minutes',
                isDark: isDark,
                onTap: () {
                  Navigator.pop(context);
                  _openPostCreator('Loops');
                },
              ),
              const SizedBox(height: 12),
              _buildPostTypeOption(
                context: context,
                icon: Icons.format_quote_rounded,
                title: 'Quote',
                subtitle: 'Share your words or an inspiring quote',
                isDark: isDark,
                onTap: () {
                  Navigator.pop(context);
                  _openPostCreator('Quotes');
                },
              ),
            ],
          ),
        );
      },
    );
  }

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
                    borderRadius: BorderRadius.circular(14),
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

  Widget _buildPostTypeOption({
    required BuildContext context,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withOpacity(0.06)
              : Colors.black.withOpacity(0.04),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isDark
                ? Colors.white.withOpacity(0.08)
                : Colors.black.withOpacity(0.08),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withOpacity(0.10)
                    : Colors.black.withOpacity(0.06),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                icon,
                color: isDark ? Colors.white : Colors.black,
                size: 24,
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
                      color: isDark ? Colors.white : Colors.black,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: isDark ? Colors.white54 : Colors.black54,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: isDark ? Colors.white54 : Colors.black54,
            ),
          ],
        ),
      ),
    );
  }

  void _openPostCreator(String postType) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupAddPost(
          postType: postType,
        ),
      ),
    );
  }

  Future<void> _viewOwnStory() async {
    final uid = currentUser?.uid;

    if (uid == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please log in to view your story'),
        ),
      );
      return;
    }

    try {
      final stories = await _storyService.fetchUserActiveStories(uid);

      if (stories.isEmpty) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No active stories found')),
        );
        return;
      }

      if (!mounted) return;

      final mediaUrls = <String>[];
      final mediaTypes = <String>[];
      final mediaCaptions = <String>[];
      final storyIds = <String>[];

      for (final story in stories) {
        for (int i = 0; i < story.mediaUrls.length; i++) {
          mediaUrls.add(story.mediaUrls[i]);
          storyIds.add(story.id);

          mediaTypes.add(
            i < story.mediaTypes.length ? story.mediaTypes[i] : 'image',
          );

          mediaCaptions.add(
            i < story.mediaCaptions.length ? story.mediaCaptions[i] : '',
          );
        }
      }

      if (mediaUrls.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No story media found')),
        );
        return;
      }

      final deleted = await Navigator.push<bool>(
        context,
        MaterialPageRoute<bool>(
          builder: (_) => StoryViewer(
            userId: uid,
            userName: 'You',
            mediaUrls: mediaUrls,
            mediaTypes: mediaTypes,
            mediaCaptions: mediaCaptions,
            storyIds: storyIds,
            storyId: stories.first.id,
            text: stories.first.text,
          ),
        ),
      );

      if (!mounted) return;

      if (deleted == true) {
        await _checkActiveStory();
      }
    } catch (e) {
      debugPrint('Error viewing own story: $e');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to load story')),
      );
    }
  }

  Future<void> _viewOtherStory(
      String userId,
      String userName,
      ) async {
    try {
// Recheck the exact relationship used by ProfileScreen.
      final viewerId = FirebaseAuth.instance.currentUser?.uid;
      if (viewerId == null) return;
      final followDoc = await FirebaseFirestore.instance
          .collection('follows')
          .doc('${viewerId}_$userId')
          .get();
      final followsAuthor = followDoc.exists;
      if (!followsAuthor) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Follow this account to view their stories.')),
          );
        }
        return;
      }

      final stories = await _storyService.fetchUserActiveStories(userId);

      if (stories.isEmpty) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No active stories found')),
        );
        return;
      }

      if (!mounted) return;

      final mediaUrls = <String>[];
      final mediaTypes = <String>[];
      final mediaCaptions = <String>[];
      final storyIds = <String>[];

      for (final story in stories) {
        for (int i = 0; i < story.mediaUrls.length; i++) {
          mediaUrls.add(story.mediaUrls[i]);
          storyIds.add(story.id);

          mediaTypes.add(
            i < story.mediaTypes.length ? story.mediaTypes[i] : 'image',
          );

          mediaCaptions.add(
            i < story.mediaCaptions.length ? story.mediaCaptions[i] : '',
          );
        }
      }

      if (mediaUrls.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No story media found')),
        );
        return;
      }

      await Navigator.push<bool>(
        context,
        MaterialPageRoute<bool>(
          builder: (_) => StoryViewer(
            userId: userId,
            userName: userName,
            mediaUrls: mediaUrls,
            mediaTypes: mediaTypes,
            mediaCaptions: mediaCaptions,
            storyIds: storyIds,
            storyId: stories.first.id,
            text: stories.first.text,
          ),
        ),
      );

      if (!mounted) return;

      if (userId == currentUser?.uid) {
        await _checkActiveStory();
      }
    } catch (e) {
      debugPrint('Error viewing other story: $e');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to load story')),
        );
      }
    }
  }

// Fixed: Build a single horizontal ListView containing "Your Story" and all other stories
  Widget _buildStoryOvals() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const SizedBox.shrink();

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _followRelationshipsStream,
      builder: (context, followSnapshot) {
// Never show everyone if the relationship query fails or is loading.
        final followedIds = <String>{};
        if (followSnapshot.hasData) {
          for (final doc in followSnapshot.data!.docs) {
            final followingId =
            (doc.data()['followingId'] ?? '').toString().trim();
            if (followingId.isNotEmpty) followedIds.add(followingId);
          }
        }
        if (followSnapshot.hasError) {
          debugPrint('Could not watch followed accounts: '
              '${followSnapshot.error}');
        }

        return StreamBuilder<Map<String, List<Story>>>(
          stream: _activeStoriesStream,
          builder: (context, storySnapshot) {
            final items = <Widget>[
              _buildYourStoryItem(
                storySnapshot.data?[uid] ?? const <Story>[],
              ),
            ];

            if (storySnapshot.hasError) {
              debugPrint('Stories stream failed: ${storySnapshot.error}');
            }

            final grouped = storySnapshot.data ?? const <String, List<Story>>{};
            for (final entry in grouped.entries) {
              if (entry.key == uid ||
                  entry.key.isEmpty ||
                  entry.value.isEmpty ||
                  !followedIds.contains(entry.key)) {
                continue;
              }
              items.add(KeyedSubtree(
                key: ValueKey('story-avatar-${entry.key}'),
                child: _buildOtherStoryItem(entry.value),
              ));
            }

            if ((storySnapshot.connectionState == ConnectionState.waiting &&
                !storySnapshot.hasData) ||
                (followSnapshot.connectionState == ConnectionState.waiting &&
                    !followSnapshot.hasData)) {
              items.add(const Padding(
                padding: EdgeInsets.all(8),
                child: CircularProgressIndicator(),
              ));
            }

            return SizedBox(
              height: 93,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: items,
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildYourStoryItem(List<Story> stories) {
    final hasStories = stories.isNotEmpty;
    final allViewed = hasStories &&
        stories.every((s) => s.viewers.contains(currentUser?.uid));

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: currentUser == null ? null : _storyUser(currentUser!.uid),
        builder: (context, userSnap) {
          final userData = userSnap.data?.data();
          final handle = userData?['handle'] ?? '';

          return GestureDetector(
            onTap: hasStories ? _viewOwnStory : pickAndUploadMedia,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Column(
                children: [
                  Stack(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: (hasStories && !allViewed)
                              ? const LinearGradient(
                            colors: [Colors.purple, Colors.orange],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          )
                              : null,
                          border: allViewed
                              ? Border.all(color: Colors.white, width: 2)
                              : (!hasStories
                              ? Border.all(color: Colors.grey, width: 2)
                              : null),
                        ),
                        child: CircleAvatar(
                          radius: 30,
                          backgroundImage: userProfilePic != null &&
                              userProfilePic!.isNotEmpty
                              ? NetworkImage(userProfilePic!)
                              : null,
                          child: (userProfilePic == null ||
                              userProfilePic!.isEmpty)
                              ? const Icon(Icons.person,
                              size: 30, color: Colors.grey)
                              : null,
                        ),
                      ),
                      Positioned(
                        bottom: 0,
                        right: 0,
                        child: GestureDetector(
                          onTap: pickAndUploadMedia,
                          child: const CircleAvatar(
                            radius: 11,
                            backgroundColor: Colors.blue,
                            child:
                            Icon(Icons.add, size: 14, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    handle.isNotEmpty ? '@$handle' : 'Your Lifeline',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).brightness == Brightness.dark
                          ? (hasStories ? ThemeProvider.peach : Colors.white70)
                          : Colors.black,
                    ),
                  ),
                ],
              ),
            ),
          );
        });
  }

  Widget _buildOtherStoryItem(List<Story> stories) {
    final story = stories.first;
// Only show the viewed ring after all of this user's stories are viewed.
    final isViewed = stories.every(
          (item) => item.viewers.contains(currentUser?.uid),
    );

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _storyUser(story.uid),
      builder: (context, userSnap) {
        final userData = userSnap.data?.data();
        final profilePic = userData?['profilePic'] ?? '';
        final handle = userData?['handle'] ?? story.userName;

        return Padding(
          padding: const EdgeInsets.only(right: 12),
          child: GestureDetector(
            onTap: () => _viewOtherStory(story.uid, story.userName),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: isViewed
                        ? null
                        : const LinearGradient(
                      colors: [Colors.purple, Colors.orange],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    border: isViewed
                        ? Border.all(color: Colors.white, width: 2)
                        : null,
                  ),
                  child: CircleAvatar(
                    radius: 30,
                    backgroundImage:
                    profilePic.isNotEmpty ? NetworkImage(profilePic) : null,
                    child: profilePic.isEmpty
                        ? const Icon(Icons.person, size: 30, color: Colors.grey)
                        : null,
                  ),
                ),
                const SizedBox(height: 5),
                SizedBox(
                  width: 60,
                  child: Text(
                    '@$handle',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).brightness == Brightness.dark
                          ? ThemeProvider.peach
                          : Colors.black,
                    ),
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showNotificationPanel() {
    if (currentUser == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please log in to see notifications')),
      );
      return;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white : Colors.black;
    final subtitleColor = isDark ? Colors.white70 : Colors.black54;

    _joinGroupPrivacy.clear();
    _markNotificationsAsRead();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          decoration: BoxDecoration(
            color: isDark ? Colors.grey[900] : Colors.white,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
            ),
          ),
          child: Column(
// mainAxisSize: MainAxisSize.max,
            children: [
// const SizedBox(height: 4),
              Container(
                width: 40,
                height: 2,
                decoration: BoxDecoration(
                  color: isDark ? peach.withOpacity(0.5) : Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12.0),
                child: Text(
                  'Notifications',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: isDark ? peach : Colors.black),
                ),
              ),
              Divider(
                  height: 1, color: isDark ? Colors.white24 : Colors.black12),
              SizedBox(
                height: 350,
                child: StreamBuilder<QuerySnapshot>(
                  stream: FirebaseFirestore.instance
                      .collection('users')
                      .doc(currentUser!.uid)
                      .collection('notifications')
                      .orderBy('timestamp', descending: true)
                      .snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(
                          child: CircularProgressIndicator(color: peach));
                    }
                    if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                      return Center(
                        child: Text(
                          'no notifications',
                          style: TextStyle(color: subtitleColor, fontSize: 16),
                        ),
                      );
                    }

                    return ListView.builder(
                      itemCount: snapshot.data!.docs.length,
                      itemBuilder: (context, index) {
                        final doc = snapshot.data!.docs[index];
                        final rawData = doc.data() as Map<String, dynamic>;
                        final joinNotice = _isJoinNotice(rawData);
                        final groupId = (rawData['groupId'] ?? '').toString();
                        return FutureBuilder<bool>(
                          key: ValueKey(doc.id),
                          future: joinNotice ? _anonymousJoinGroup(groupId) : null,
                          builder: (context, privacy) {
                            // Fail closed until a legacy group's type is verified.
                            final anonymous = joinNotice && (
                                (rawData['groupType'] ?? '').toString().toLowerCase() == 'anonymous' ||
                                    (rawData['groupName'] ?? '').toString().toLowerCase() == 'anonymous' ||
                                    privacy.connectionState != ConnectionState.done || privacy.data != false);
                            final data = anonymous ? <String, dynamic>{
                              ...rawData,
                              'groupType': 'anonymous',
                              'requesterName': 'Someone',
                              'requesterHandle': '',
                              'requesterPic': '',
                              'senderId': null,
                              'senderHandle': '',
                            } : rawData;
                            final isRead = data['isRead'] ?? false;

                            return GestureDetector(
                              onTap: () async {
                                if (data['type'] == 'wepree_request' ||
                                    data['type'] == 'wepree_back') {
                                  final String? chatId = data['groupId'];
                                  final String? senderId = data['senderId'];
                                  if (chatId != null && senderId != null) {
                                    final senderDoc = await FirebaseFirestore
                                        .instance
                                        .collection('users')
                                        .doc(senderId)
                                        .get();
                                    final senderData = senderDoc.data() ?? {};
                                    if (mounted) {
                                      Navigator.pop(context);
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => UserChatScreen(
                                            chatId: chatId,
                                            recipientId: senderId,
                                            recipientName:
                                            senderData['fullName'] ?? 'User',
                                            recipientPhoto:
                                            senderData['profilePic'] ?? '',
                                            recipientHandle:
                                            senderData['handle'] != null
                                                ? '@${senderData['handle']}'
                                                : null,
                                          ),
                                        ),
                                      );
                                    }
                                  }
                                } else if (data['type'] == 'poll_tie_admin' &&
                                    (data['groupId'] ?? '').toString().isNotEmpty) {
                                  final groupId = data['groupId'].toString();
                                  try {
                                    final db = FirebaseFirestore.instance;
                                    final groupSnap = await db.collection('groups')
                                        .doc(groupId).get();
                                    if (!groupSnap.exists) throw StateError('Group not found');
                                    final group = groupSnap.data() ?? <String, dynamic>{};
                                    final uid = currentUser?.uid;
                                    if (uid == null) return;
                                    final userSnap = await db.collection('users').doc(uid).get();
                                    final user = userSnap.data() ?? <String, dynamic>{};
                                    if (!mounted) return;
                                    Navigator.pop(context);
                                    Navigator.push(context, MaterialPageRoute(
                                      builder: (_) => GroupChatScreen(
                                        groupId: groupId,
                                        userName: (user['handle'] ?? user['fullName'] ?? 'Member').toString(),
                                        groupName: (group['groupName'] ?? 'Group').toString(),
                                        groupPic: (group['groupPic'] ?? '').toString(),
                                        groupType: (group['type'] ?? 'private').toString(),
                                        groupCategory: (group['category'] ?? '').toString(),
                                      ),
                                    ));
                                  } catch (error) {
                                    if (mounted) ScaffoldMessenger.of(this.context).showSnackBar(
                                      SnackBar(content: Text('Unable to open poll: $error')),
                                    );
                                  }
                                } else if (data['type'] == 'join_request_approved' &&
                                    (data['groupId'] ?? '').toString().isNotEmpty) {
                                  Navigator.pop(context);
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => GroupProfileScreen(
                                        groupId: data['groupId'].toString(),
                                      ),
                                    ),
                                  );
                                } else if (anonymous && groupId.isNotEmpty) {
                                  final navigator = Navigator.of(context);
                                  navigator.pop();
                                  navigator.push(MaterialPageRoute(builder: (_) => GroupProfileScreen(groupId: groupId)));
                                } else if (data['senderId'] != null) {
                                  Navigator.pop(context);
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          ProfileScreen(userId: data['senderId']),
                                    ),
                                  );
                                }
                              },
                              child: Card(
                                color: isDark
                                    ? (isRead
                                    ? Colors.white10
                                    : Colors.white.withOpacity(0.15))
                                    : (isRead ? Colors.grey[50] : Colors.blue[50]),
                                elevation: isRead ? 0 : 2,
                                margin: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 6),
                                child: ListTile(
                                  leading: data['type'] == 'join_request'
                                      ? CircleAvatar(
                                    backgroundImage: (data['requesterPic'] ??
                                        '')
                                        .toString()
                                        .isNotEmpty
                                        ? NetworkImage(data['requesterPic'])
                                        : null,
                                    child: (data['requesterPic'] ?? '')
                                        .toString()
                                        .isEmpty
                                        ? const Icon(Icons.person)
                                        : null,
                                  )
                                      : Icon(
                                    _getNotificationIcon(data['type']),
                                    color: isDark ? peach : Colors.orange,
                                  ),
                                  title: _buildNotificationRichText(
                                    context,
                                    data,
                                    isRead: isRead,
                                    color: textColor,
                                  ),
                                  subtitle: data['type'] == 'join_request'
                                      ? _buildNotificationRichText(
                                    context,
                                    data,
                                    isRead: true,
                                    color: subtitleColor,
                                    subtitle: true,
                                  )
                                      : Text(
                                    _formatTimestamp(data['timestamp']),
                                    style: TextStyle(
                                      color: subtitleColor,
                                      fontSize: 12,
                                    ),
                                  ),
                                  trailing: data['type'] == 'join_request'
                                      ? (data['status'] == 'approved' ||
                                      data['status'] == 'rejected')
                                      ? Icon(
                                    data['status'] == 'approved'
                                        ? Icons.check_circle
                                        : Icons.cancel,
                                    color: data['status'] == 'approved'
                                        ? Colors.green
                                        : Colors.red,
                                  )
                                      : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'Approve request',
                                        icon: const Icon(
                                          Icons.check_circle_outline,
                                          color: Colors.green,
                                        ),
                                        onPressed: () async {
                                          try {
                                            await GroupService()
                                                .approveJoinRequest(
                                              data['groupId'],
                                              data['requesterId'],
                                              notificationId: doc.id,
                                            );
                                          } catch (e) {
                                            if (!mounted) return;
                                            ScaffoldMessenger.of(
                                                this.context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  'Could not approve request: $e',
                                                ),
                                              ),
                                            );
                                          }
                                        },
                                      ),
                                      IconButton(
                                        tooltip: 'Decline request',
                                        icon: const Icon(
                                          Icons.cancel_outlined,
                                          color: Colors.red,
                                        ),
                                        onPressed: () async {
                                          try {
                                            await GroupService()
                                                .rejectJoinRequest(
                                              data['groupId'],
                                              data['requesterId'],
                                              notificationId: doc.id,
                                            );
                                          } catch (e) {
                                            if (!mounted) return;
                                            ScaffoldMessenger.of(
                                                this.context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  'Could not decline request: $e',
                                                ),
                                              ),
                                            );
                                          }
                                        },
                                      ),
                                    ],
                                  )
                                      : data['type'] == 'poll_approval'
                                      ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(
                                          Icons.check,
                                          color: Colors.green,
                                        ),
                                        onPressed: () async {
                                          try {
                                            await GroupService()
                                                .approveAndUpload(
                                              data['groupId'],
                                              data['pollId'],
                                              Map<String, dynamic>.from(
                                                data['contentData'],
                                              ),
                                            );

                                            await doc.reference.update({
                                              'status': 'approved',
                                              'isRead': true,
                                              'message':
                                              'Post approved and uploaded.',
                                            });
                                          } catch (e) {
                                            if (!mounted) return;
                                            ScaffoldMessenger.of(
                                                this.context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                    'Could not approve post: $e'),
                                              ),
                                            );
                                          }
                                        },
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.close,
                                          color: Colors.red,
                                        ),
                                        onPressed: () async {
                                          try {
                                            await GroupService().denyPost(
                                              data['groupId'],
                                              data['pollId'],
                                            );

                                            await doc.reference.update({
                                              'status': 'rejected',
                                              'isRead': true,
                                              'message':
                                              'Post approval declined.',
                                            });
                                          } catch (e) {
                                            if (!mounted) return;
                                            ScaffoldMessenger.of(
                                                this.context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                    'Could not decline post: $e'),
                                              ),
                                            );
                                          }
                                        },
                                      ),
                                    ],
                                  )
                                      : (isRead
                                      ? null
                                      : const Icon(
                                    Icons.circle,
                                    size: 10,
                                    color: Colors.orange,
                                  )),
                                ),
                              ),
                            );
                          },
                        );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        );
      },
    );
  }

  final Map<String, Future<bool>> _joinGroupPrivacy = {};

  bool _isJoinNotice(Map<String, dynamic> data) =>
      const {'join_request', 'join_request_approved', 'join_request_rejected'}.contains(data['type']);

  Future<bool> _anonymousJoinGroup(String groupId) {
    if (groupId.isEmpty) return Future.value(true);
    return _joinGroupPrivacy.putIfAbsent(groupId, () async {
      try {
        final doc = await FirebaseFirestore.instance.collection('groups').doc(groupId).get();
        final type = (doc.data()?['type'] ?? '').toString().trim().toLowerCase();
        return !doc.exists || !const {'public', 'private'}.contains(type);
      } catch (_) {
        return true;
      }
    });
  }

// Each @handle has its own tap target while the surrounding notification
// keeps its existing navigation (chat, sender profile, etc.).
  Widget _buildNotificationRichText(
      BuildContext context,
      Map<String, dynamic> data, {
        required bool isRead,
        required Color color,
        bool subtitle = false,
      }) {
    final isJoinRequest = data['type'] == 'join_request';
    final groupName = (data['groupName'] ?? 'this group').toString();
    final groupHandle = _cleanHandle(data['groupHandle']);
    final anonymous = _isJoinNotice(data) && data['groupType'] == 'anonymous';
    final requesterHandle = anonymous ? '' : _cleanHandle(data['requesterHandle']);

    String content;
    if (subtitle) {
      content = '$groupName${groupHandle.isEmpty ? '' : ' (@$groupHandle)'}'
          ' • ${_formatTimestamp(data['timestamp'])}';
    } else if (isJoinRequest) {
      final name = anonymous ? 'Someone' : (data['requesterName'] ?? 'Someone').toString();
      final action = data['status'] == 'approved'
          ? 'was approved to join'
          : data['status'] == 'rejected'
          ? 'was declined from joining'
          : 'wants to join';
      content = '$name${requesterHandle.isEmpty ? '' : ' (@$requesterHandle)'} '
          '$action $groupName${groupHandle.isEmpty ? '' : ' (@$groupHandle)'}';
    } else if (anonymous && data['type'] == 'join_request_approved') {
      content = 'Your request to join $groupName was approved!';
    } else if (anonymous && data['type'] == 'join_request_rejected') {
      content = 'Your request to join $groupName was declined.';
    } else {
      content = (data['message'] ?? '').toString();
    }

    final style = TextStyle(
      color: color,
      fontSize: subtitle ? 12 : null,
      fontWeight: subtitle
          ? FontWeight.normal
          : (isRead ? FontWeight.normal : FontWeight.bold),
    );
    final spans = <InlineSpan>[];
    final matches = RegExp(r'@[a-zA-Z0-9_.]+').allMatches(content);
    var previousEnd = 0;

    for (final match in matches) {
      if (match.start > previousEnd) {
        spans.add(TextSpan(text: content.substring(previousEnd, match.start)));
      }
      final rawHandle = content.substring(match.start + 1, match.end);
      final clean = _cleanHandle(rawHandle);
// A trailing period is punctuation, not part of the handle.
      final handle = clean.replaceFirst(RegExp(r'\.+$'), '');
      if (handle.isEmpty || (anonymous && handle.toLowerCase() != groupHandle.toLowerCase())) {
        spans.add(TextSpan(text: match.group(0)));
      } else {
        final isGroup = groupHandle.isNotEmpty &&
            handle.toLowerCase() == groupHandle.toLowerCase();
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () =>
                _openNotificationHandle(data, handle, isGroup: isGroup),
            child: Text(
              '@$handle',
              style: style.copyWith(
                color: Colors.blue,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ));
        if (handle.length != rawHandle.length) {
          spans.add(TextSpan(text: rawHandle.substring(handle.length)));
        }
      }
      previousEnd = match.end;
    }
    if (previousEnd < content.length) {
      spans.add(TextSpan(text: content.substring(previousEnd)));
    }
    return Text.rich(TextSpan(style: style, children: spans));
  }

  String _cleanHandle(Object? value) =>
      (value ?? '').toString().trim().replaceFirst(RegExp(r'^@+'), '');

  Future<void> _openNotificationHandle(
      Map<String, dynamic> notification,
      String handle, {
        required bool isGroup,
      }) async {
    try {
      final db = FirebaseFirestore.instance;
      final normalized = _cleanHandle(handle);
      String? id;

      if (isGroup) {
        id = (notification['groupId'] ?? '').toString().trim();
        if (id.isEmpty) {
          var query = await db
              .collection('groups')
              .where('groupHandle', isEqualTo: normalized)
              .limit(1)
              .get();
          if (query.docs.isEmpty) {
            query = await db
                .collection('groups')
                .where('handle', isEqualTo: normalized)
                .limit(1)
                .get();
          }
          if (query.docs.isEmpty) {
            query = await db
                .collection('groups')
                .where('groupHandle', isEqualTo: '@$normalized')
                .limit(1)
                .get();
          }
          if (query.docs.isNotEmpty) id = query.docs.first.id;
        }
      } else {
        final requester = _cleanHandle(notification['requesterHandle']);
        final sender = _cleanHandle(notification['senderHandle']);
        if (requester.toLowerCase() == normalized.toLowerCase()) {
          id = (notification['requesterId'] ?? notification['senderId'] ?? '')
              .toString()
              .trim();
        } else if (sender.toLowerCase() == normalized.toLowerCase()) {
          id = (notification['senderId'] ?? '').toString().trim();
        }
        if (id == null || id.isEmpty) {
          final result = await db
              .collection('users')
              .where('handle', isEqualTo: normalized)
              .limit(1)
              .get();
          if (result.docs.isNotEmpty) id = result.docs.first.id;
        }
// Follow notifications can store only senderId and message text.
        if ((id == null || id.isEmpty) && notification['type'] == 'follow') {
          id = (notification['senderId'] ?? '').toString().trim();
        }
      }

      if (!mounted) return;
      if (id == null || id.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not find @$normalized')),
        );
        return;
      }
// Capture the navigator before closing the notification sheet.
      final navigator = Navigator.of(context);
      navigator.pop();
      navigator.push(MaterialPageRoute(
        builder: (_) => isGroup
            ? GroupProfileScreen(groupId: id!)
            : ProfileScreen(userId: id!),
      ));
    } catch (error) {
      debugPrint('Notification handle navigation failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open this profile')),
        );
      }
    }
  }

  Future<void> _markNotificationsAsRead() async {
    if (currentUser == null) return;
    try {
      final unread = await FirebaseFirestore.instance
          .collection('users')
          .doc(currentUser!.uid)
          .collection('notifications')
          .where('isRead', isEqualTo: false)
          .get();

      if (unread.docs.isEmpty) return;

      final batch = FirebaseFirestore.instance.batch();
      for (var doc in unread.docs) {
        batch.update(doc.reference, {'isRead': true});
      }
      await batch.commit();
    } catch (e) {
      debugPrint('Error marking notifications as read: $e');
    }
  }

  IconData _getNotificationIcon(String? type) {
    switch (type) {
      case 'poll_tie_admin':
        return Icons.how_to_vote_rounded;
      case 'join_request':
        return Icons.how_to_reg_rounded;
      case 'join_request_approved':
        return Icons.check_circle_rounded;
      case 'join_request_rejected':
        return Icons.cancel_outlined;
      case 'follow_request':
      case 'follow':
        return Icons.person_add;
      case 'profile_view':
        return Icons.visibility;
      case 'like':
        return Icons.favorite;
      case 'share':
        return Icons.share;
      case 'comment':
        return Icons.comment;
      case 'wepree_request':
      case 'wepree_back':
        return Icons.bubble_chart;
      default:
        return Icons.notifications;
    }
  }

  String _formatTimestamp(Timestamp timestamp) {
    final now = DateTime.now();
    final date = timestamp.toDate();
    final diff = now.difference(date);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  Widget _getScreenContent() {
    return IndexedStack(
      index: _selectedIndex,
      children: List.generate(_pages.length, (index) => TickerMode(
        enabled: index == _selectedIndex,
        child: _pages[index],
      )),
    );
  }

  Widget _buildBottomNavItem({
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required bool isDark,
    int unreadCount = 0,
  }) {
    final activeColor = ThemeProvider.peach;
    final inactiveColor = isDark ? Colors.white60 : Colors.black54;

    return Expanded(
      child: InkWell(
        onTap: onTap,
        splashColor: activeColor.withOpacity(0.10),
        highlightColor: activeColor.withOpacity(0.05),
        borderRadius: BorderRadius.circular(18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.only(
            top: 0,
            bottom: 3,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
// ==================================================
// SELECTED LINE
// ==================================================

              AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                width: selected ? 32 : 0,
                height: 3,
                decoration: BoxDecoration(
                  color: selected ? activeColor : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: selected
                      ? [
                    BoxShadow(
                      color: activeColor.withOpacity(0.35),
                      blurRadius: 6,
                      spreadRadius: 1,
                    ),
                  ]
                      : null,
                ),
              ),

              const SizedBox(height: 5),

// ==================================================
// ANIMATED ICON
// ==================================================

              AnimatedSlide(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutBack,
                offset: selected ? const Offset(0, -0.05) : Offset.zero,
                child: AnimatedScale(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutBack,
                  scale: selected ? 1.12 : 1.0,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutBack,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (
                        child,
                        animation,
                        ) {
                      return FadeTransition(
                        opacity: animation,
                        child: ScaleTransition(
                          scale: animation,
                          child: child,
                        ),
                      );
                    },
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Icon(
                          icon,
                          key: ValueKey<String>(
                            '${icon.codePoint}-$selected',
                          ),
                          size: selected ? 25 : 24,
                          color: selected ? activeColor : inactiveColor,
                        ),
                        if (unreadCount > 0)
                          Positioned(
                            right: -12,
                            top: -9,
                            child: Container(
                              constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              decoration: BoxDecoration(
                                color: ThemeProvider.peach,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isDark ? Colors.black : Colors.white,
                                  width: 1.2,
                                ),
                              ),
                              child: Text(
                                unreadCount > 99 ? '99+' : '$unreadCount',
                                style: const TextStyle(
                                  color: Color(0xFF171717),
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 2),

// ==================================================
// ANIMATED LABEL
// ==================================================

              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                style: TextStyle(
                  fontSize: selected ? 10.5 : 10,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? activeColor : inactiveColor,
                ),
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 220),
                  opacity: selected ? 1.0 : 0.75,
                  child: Text(label),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gradient = isDark ? null : ThemeProvider.lightGradient;
    final iconColor = isDark ? ThemeProvider.peach : Colors.black;

    return Container(
      decoration: BoxDecoration(
        gradient: gradient,
        color: isDark ? Colors.black : null,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: false,
        endDrawer: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: 16,
            ),
            child: Align(
              alignment: Alignment.centerRight,
              child: Container(
                width: MediaQuery.of(context).size.width * 0.82,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF111111) : Colors.white,
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(28),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
// ─────────────────────────────────────────────
// Header
// ─────────────────────────────────────────────
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(
                        24,
                        20,
                        20,
                        24,
                      ),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: isDark
                              ? [
                            const Color(0xFF242424),
                            const Color(0xFF151515),
                          ]
                              : [
                            ThemeProvider.peach.withOpacity(0.22),
                            Colors.white,
                          ],
                        ),
                        borderRadius: const BorderRadius.only(
                          bottomLeft: Radius.circular(28),
                          bottomRight: Radius.circular(28),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
// Close button
                          Align(
                            alignment: Alignment.topRight,
                            child: Material(
                              color: isDark
                                  ? Colors.white.withOpacity(0.08)
                                  : Colors.black.withOpacity(0.05),
                              shape: const CircleBorder(),
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: () => Navigator.of(context).pop(),
                                child: const Padding(
                                  padding: EdgeInsets.all(9),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 21,
                                  ),
                                ),
                              ),
                            ),
                          ),

                          const SizedBox(height: 8),

// Profile image
                          Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: ThemeProvider.peach,
                                width: 2.5,
                              ),
                            ),
                            child: ClipOval(
                              child: userProfilePic != null &&
                                  userProfilePic!.isNotEmpty
                                  ? Image.network(
                                userProfilePic!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) {
                                  return Icon(
                                    Icons.person_rounded,
                                    size: 36,
                                    color: iconColor,
                                  );
                                },
                              )
                                  : Icon(
                                Icons.person_rounded,
                                size: 36,
                                color: iconColor,
                              ),
                            ),
                          ),

                          const SizedBox(height: 14),

// Wepree
                          Text(
                            'Wepree',
                            style: GoogleFonts.greatVibes(
                              fontSize: 30,
                              fontWeight: FontWeight.w600,
                              color:
                              isDark ? ThemeProvider.peach : Colors.black,
                            ),
                          ),

                          const SizedBox(height: 2),

                          Text(
                            'Your social space',
                            style: TextStyle(
                              fontSize: 13,
                              color: isDark ? Colors.white60 : Colors.black54,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ],
                      ),
                    ),

// ─────────────────────────────────────────────
// Menu
// ─────────────────────────────────────────────
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(
                          14,
                          22,
                          14,
                          12,
                        ),
                        children: [
// ACCOUNT
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                            ),
                            child: Text(
                              'ACCOUNT',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.4,
                                color: isDark ? Colors.white38 : Colors.black38,
                              ),
                            ),
                          ),

                          const SizedBox(height: 8),

                          _drawerItem(
                            context: context,
                            icon: Icons.person_outline_rounded,
                            title: 'Profile',
                            subtitle: 'View your profile',
                            onTap: () {
                              Navigator.of(context).pop();
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (context) => ProfileScreen(),
                                ),
                              );
                            },
                          ),

                          _drawerItem(
                            context: context,
                            icon: Icons.group_add_outlined,
                            title: 'Create Group',
                            subtitle: 'Start a new community',
                            onTap: () {
                              Navigator.of(context).pop();
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (context) =>
                                  const CreateGroupScreen(),
                                ),
                              );
                            },
                          ),

                          const SizedBox(height: 20),

// PREFERENCES
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                            ),
                            child: Text(
                              'PREFERENCES',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.4,
                                color: isDark ? Colors.white38 : Colors.black38,
                              ),
                            ),
                          ),

                          const SizedBox(height: 8),

                          _drawerItem(
                            context: context,
                            icon: Icons.settings_outlined,
                            title: 'Settings',
                            subtitle: 'Customize your experience',
                            onTap: () {
                              Navigator.of(context).pop();
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (context) => const SettingsScreen(),
                                ),
                              );
                            },
                          ),

                          const SizedBox(height: 20),

// ─────────────────────────────────────
// Logout
// ─────────────────────────────────────
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                            ),
                            child: Material(
                              color: isDark
                                  ? Colors.red.withOpacity(0.10)
                                  : Colors.red.withOpacity(0.06),
                              borderRadius: BorderRadius.circular(18),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(18),
                                onTap: () {
                                  Navigator.of(context).pop();
                                  logout();
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 15,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 42,
                                        height: 42,
                                        decoration: BoxDecoration(
                                          color: Colors.red.withOpacity(0.12),
                                          borderRadius:
                                          BorderRadius.circular(13),
                                        ),
                                        child: const Icon(
                                          Icons.logout_rounded,
                                          color: Colors.red,
                                          size: 21,
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      const Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Logout',
                                              style: TextStyle(
                                                color: Colors.red,
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            SizedBox(height: 2),
                                            Text(
                                              'Sign out of Wepree',
                                              style: TextStyle(
                                                color: Colors.redAccent,
                                                fontSize: 11,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const Icon(
                                        Icons.chevron_right_rounded,
                                        color: Colors.red,
                                        size: 21,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

// ─────────────────────────────────────────────
// Bottom branding
// ─────────────────────────────────────────────
                    Padding(
                      padding: const EdgeInsets.only(
                        left: 20,
                        right: 20,
                        bottom: 16,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: ThemeProvider.peach,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            'Wepree',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white38 : Colors.black38,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        bottomNavigationBar: BottomAppBar(
          color: Colors.transparent,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.transparent,
          padding: EdgeInsets.zero,
          child: Container(
            height: 72,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF111111) : Colors.white,
              border: Border(
                top: BorderSide(
                  color: isDark
                      ? Colors.white.withOpacity(0.08)
                      : Colors.black.withOpacity(0.06),
                  width: 1,
                ),
              ),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(22),
                topRight: Radius.circular(22),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(
                    isDark ? 0.30 : 0.14,
                  ),
                  blurRadius: 18,
                  offset: const Offset(0, -4),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
// ==================================================
// HOME
// ==================================================

                  _buildBottomNavItem(
                    icon: _selectedIndex == 0
                        ? Icons.home_rounded
                        : Icons.home_outlined,
                    label: 'Home',
                    selected: _selectedIndex == 0,
                    isDark: isDark,
                    onTap: () => _onItemTapped(0),
                  ),

// ==================================================
// SEARCH
// ==================================================

                  _buildBottomNavItem(
                    icon: _selectedIndex == 1
                        ? Icons.search_rounded
                        : Icons.search_outlined,
                    label: 'Search',
                    selected: _selectedIndex == 1,
                    isDark: isDark,
                    onTap: () => _onItemTapped(1),
                  ),

// ==================================================
// POST
// ==================================================

                  _buildBottomNavItem(
                    icon: Icons.add_rounded,

                    label: 'Post',

// Post is an action, not a navigation tab.
                    selected: false,

                    isDark: isDark,

                    onTap: _showPostTypeSelector,
                  ),

// ==================================================
// TRENDING
// ==================================================

                  _buildBottomNavItem(
                    icon: _selectedIndex == 2
                        ? Icons.bar_chart_rounded
                        : Icons.bar_chart_outlined,
                    label: 'Charts',
                    selected: _selectedIndex == 2,
                    isDark: isDark,
                    onTap: () => _onItemTapped(2),
                  ),

// ==================================================
// MESSAGES
// ==================================================

                  ValueListenableBuilder<int>(
                    valueListenable: AppUnreadService.instance.unreadCount,
                    builder: (context, count, _) => _buildBottomNavItem(
                      icon: _selectedIndex == 3
                          ? Icons.chat_bubble_rounded
                          : Icons.chat_bubble_outline_rounded,
                      label: 'Messages',
                      selected: _selectedIndex == 3,
                      isDark: isDark,
                      unreadCount: count,
                      onTap: () => _onItemTapped(3),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        body: _selectedIndex == 0
            ? NestedScrollView(
          headerSliverBuilder: (context, innerBoxIsScrolled) => [
            SliverAppBar(
              expandedHeight: 125,
              floating: false,
              pinned: true,
              backgroundColor: Colors.transparent,
              elevation: 0,
              flexibleSpace: FlexibleSpaceBar(
                background: SafeArea(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16.0,
                          vertical: 1.0,
                        ),
                        child: Text(
                          'Wepree',
                          style: GoogleFonts.greatVibes(
                            fontSize: 23,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                            height: 1,
                            color: isDark
                                ? ThemeProvider.peach
                                : Colors.black,
                          ),
                        ),
                      ),
                      _buildStoryOvals(),
                    ],
                  ),
                ),
              ),
              actions: [
                if (currentUser != null)
                  StreamBuilder<QuerySnapshot>(
                    stream: FirebaseFirestore.instance
                        .collection('users')
                        .doc(currentUser!.uid)
                        .collection('notifications')
                        .where(
                      'isRead',
                      isEqualTo: false,
                    )
                        .snapshots(),
                    builder: (context, snapshot) {
                      final unreadCount = snapshot.hasData
                          ? snapshot.data!.docs.length
                          : 0;

                      final showBadge = unreadCount > 0;

                      return Transform.translate(
                        offset: const Offset(6, 0),
                        child: Stack(
                          children: [
                            IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 40,
                                minHeight: 48,
                              ),
                              icon: Icon(
                                Icons.notifications,
                                color: iconColor,
                              ),
                              tooltip: 'Notifications',
                              onPressed: _showNotificationPanel,
                            ),
                            if (showBadge)
                              Positioned(
                                right: 2,
                                top: 6,
                                child: IgnorePointer(
                                  child: Container(
                                    padding: const EdgeInsets.all(2),
                                    decoration: BoxDecoration(
                                      color: Colors.orange,
                                      borderRadius:
                                      BorderRadius.circular(10),
                                    ),
                                    constraints: const BoxConstraints(
                                      minWidth: 16,
                                      minHeight: 16,
                                    ),
                                    child: Text(
                                      unreadCount > 99
                                          ? '99+'
                                          : '$unreadCount',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                Transform.translate(
                  offset: const Offset(-6, 0),
                  child: Builder(
                    builder: (context) => IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 40,
                        minHeight: 48,
                      ),
                      icon: Icon(
                        Icons.menu,
                        color: iconColor,
                      ),
                      tooltip: 'Menu',
                      onPressed: () {
                        Scaffold.of(context).openEndDrawer();
                      },
                    ),
                  ),
                ),
              ],
            ),
          ],
          body: _getScreenContent(),
        )
            : _getScreenContent(),
      ),
    );
  }
}

// Mixed Firestore timeline is implemented entirely in homescreen.dart.
// The image/Loop/Quote visual cards remain their existing widgets.
class _HomeFeedEntry {
  final String collection;
  final QueryDocumentSnapshot<Map<String, dynamic>> document;

  const _HomeFeedEntry(this.collection, this.document);

  String get key => '$collection/${document.id}';

  DateTime get createdAt {
    final raw = document.data()['timestamp'];
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    return DateTime.fromMillisecondsSinceEpoch(0);
  }
}

class _HomeMixedFeed extends StatefulWidget {
  const _HomeMixedFeed();

  @override
  State<_HomeMixedFeed> createState() => _HomeMixedFeedState();
}

class _HomeMixedFeedState extends State<_HomeMixedFeed>
    with AutomaticKeepAliveClientMixin {
  final PostService _postService = PostService();
  final Map<String, Stream<DocumentSnapshot<Map<String, dynamic>>>>
  _groupStreams = {};
  final Map<String, List<QueryDocumentSnapshot<Map<String, dynamic>>>> _docs = {};
  List<_HomeFeedEntry> _items = const [];
  Map<String, bool> _featured = {};
  final Map<String, int> _seen = {};
  final Map<String, Timer> _viewTimers = {};
  final Set<String> _viewedThisRefresh = {};
  bool _loading = true;
  bool _refreshing = false;
  Object? _error;
  Future<void> _saveQueue = Future.value();
  final String? _viewer = FirebaseAuth.instance.currentUser?.uid;
  String get _seenKey => 'featured_seen_times_${_viewer ?? "guest"}';
  bool _activeViewer() => mounted && _viewer != null &&
      FirebaseAuth.instance.currentUser?.uid == _viewer;
  bool _promoted(_HomeFeedEntry item) => _featured.containsKey(item.key);

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _refreshFeed();
  }

  Future<void> _refreshFeed() async {
    if (_refreshing) return;
    if (!_activeViewer()) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() { _refreshing = true; _error = null; });
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final value in prefs.getStringList(_seenKey) ?? <String>[]) {
        final split = value.lastIndexOf('|');
        if (split < 0) continue;
        final time = int.tryParse(value.substring(split + 1));
        final key = value.substring(0, split);
        if (time != null && time > (_seen[key] ?? 0)) _seen[key] = time;
      }
      final collections = ['posts', 'loops', 'quotes'];
      final snapshots = await Future.wait(collections.map((name) =>
          FirebaseFirestore.instance.collection(name)
              .orderBy('timestamp', descending: true).get()));
      Map<String, dynamic> result;
      try {
        final items = <dynamic>[];
        final cursors = <String>{};
        String? next;
        do {
          final page = await FeaturedContentService.request('/featured-content',
              query: {'paged': '1', if (next != null) 'after': next});
          items.addAll(page['items'] as List);
          next = page['next'] as String?;
          if (next != null && !cursors.add(next)) {
            throw StateError('Repeated recommendation cursor');
          }
          if (!_activeViewer()) return;
        } while (next != null);
        result = {'items': items};
      } catch (e) {
        if (!_loading) rethrow; // Keep the existing snapshot on refresh failure.
        debugPrint('Initial recommendations unavailable: $e');
        _error = e;
        result = {'items': <dynamic>[]};
      }
      if (!_activeViewer()) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      _seen.removeWhere((_, time) => now - time > 7 * 24 * 60 * 60 * 1000);
      const cooldown = 12 * 60 * 60 * 1000;
      final eligible = <String, bool>{};
      for (final raw in result['items'] as List) {
        final item = raw as Map;
        final key = item['key'].toString();
        final expiry = (item['expires'] as num).toInt();
        final last = _seen[key];
        if (expiry > now && item['engaged'] != true &&
            (last == null || now - last >= cooldown)) {
          eligible[key] = item['showBadge'] != false;
        }
      }
      final docs = {for (var i = 0; i < collections.length; i++)
        collections[i]: snapshots[i].docs.toList()};
      // Firestore orderBy excludes documents with no timestamp. Recover any
      // selected document missing from the ordinary feed query by its ID.
      for (final collection in collections) {
        final known = docs[collection]!.map((doc) => doc.id).toSet();
        final missing = eligible.keys
            .where((key) => key.startsWith('$collection/'))
            .map((key) => key.substring(collection.length + 1))
            .where((id) => !known.contains(id)).toList();
        for (var offset = 0; offset < missing.length; offset += 10) {
          final extra = await FirebaseFirestore.instance.collection(collection)
              .where(FieldPath.documentId, whereIn: missing.skip(offset).take(10).toList()).get();
          docs[collection]!.addAll(extra.docs.where((doc) => known.add(doc.id)));
        }
      }
      if (!_activeViewer()) return;
      final all = <_HomeFeedEntry>[
        for (final entry in docs.entries)
          for (final doc in entry.value) _HomeFeedEntry(entry.key, doc),
      ]..sort((a,b) {
        final date = b.createdAt.compareTo(a.createdAt);
        return date != 0 ? date : a.key.compareTo(b.key);
      });
      final recommended = all.where((item) => eligible.containsKey(item.key)).toList()
        ..sort((a,b) {
          final seen = (_seen[a.key] ?? 0).compareTo(_seen[b.key] ?? 0);
          return seen != 0 ? seen : b.createdAt.compareTo(a.createdAt);
        });
      final ordinary = all.where((item) => !eligible.containsKey(item.key)).toList();
      // Alternate recommended and ordinary entries, starting with a
      // recommendation. Append the remaining entries when either list ends.
      final mixed = <_HomeFeedEntry>[];
      var i = 0;
      while (i < recommended.length || i < ordinary.length) {
        if (i < recommended.length) mixed.add(recommended[i]);
        if (i < ordinary.length) mixed.add(ordinary[i]);
        i++;
      }
      for (final timer in _viewTimers.values) { timer.cancel(); }
      _viewTimers.clear();
      _viewedThisRefresh.clear();
      setState(() {
        _docs..clear()..addAll(docs);
        _featured = eligible;
        _items = mixed;
        _loading = false;
      });
    } catch (e) {
      if (_activeViewer()) setState(() { _error = e; _loading = false; });
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  void _visibility(_HomeFeedEntry item, double fraction) {
    if (!_activeViewer() || !_promoted(item) ||
        _viewedThisRefresh.contains(item.key)) return;
    if (fraction < .5 || !TickerMode.of(context)) {
      _viewTimers.remove(item.key)?.cancel();
      return;
    }
    _viewTimers.putIfAbsent(item.key, () => Timer(const Duration(seconds: 2), () {
      _viewTimers.remove(item.key);
      if (!_activeViewer() || !TickerMode.of(context) ||
          ModalRoute.of(context)?.isCurrent != true ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
      _viewedThisRefresh.add(item.key);
      _seen[item.key] = DateTime.now().millisecondsSinceEpoch;
      // Record exposure without changing the visible snapshot.
      _saveQueue = _saveQueue.then((_) async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList(_seenKey,
            _seen.entries.map((e) => '${e.key}|${e.value}').toList());
      }).catchError((Object e) { debugPrint('Save recommendation view: $e'); });
    }));
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> _groupStream(String groupId) {
    return _groupStreams.putIfAbsent(
        groupId,
            () => FirebaseFirestore.instance
            .collection('groups')
            .doc(groupId)
            .snapshots());
  }

  bool _isGroupMember(Map<String, dynamic> group, String uid) {
    for (final field in ['members', 'admins', 'adminIds']) {
      final list = group[field];
      if (list is List && list.any((id) => id.toString() == uid)) return true;
    }
    return (group['adminId'] ?? group['admin'] ?? '').toString() == uid;
  }

  @override
  void dispose() {
    for (final timer in _viewTimers.values) { timer.cancel(); }
    _viewTimers.clear();

    super.dispose();
  }

  Widget _withMembership(_HomeFeedEntry entry, Widget Function(bool) card) {
    final data = entry.document.data();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final groupId = (data['groupId'] ?? '').toString().trim();
    if (groupId.isEmpty || uid == null) return card(false);
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      key: ValueKey('membership-${entry.key}'),
      stream: _groupStream(groupId),
      builder: (context, snap) => card(
          snap.data?.data() != null && _isGroupMember(snap.data!.data()!, uid)),
    );
  }

  Widget _card(_HomeFeedEntry item) {
    final doc = item.document;
    final data = doc.data();
    final collection = item.collection;
    final indexInType =
        _docs[collection]?.indexWhere((d) => d.id == doc.id) ?? 0;
    final typeDocs = _docs[collection] ??
        const <QueryDocumentSnapshot<Map<String, dynamic>>>[];
    if (collection == 'posts') {
      final url = (data['imageUrl'] ?? '').toString();
      if (url.trim().isEmpty) {
        return _uploading((data['groupName'] ?? 'Group').toString(),
            (data['user'] ?? 'Someone').toString());
      }
      return _withMembership(
          item,
              (isMember) => PostCard(
            key: ValueKey('post-${doc.id}-member-$isMember'),
            post: doc,
            postService: _postService,
            collection: 'posts',
            isMember: isMember,
            allPosts: typeDocs,
            initialIndex: indexInType,
          ));
    }
    final groupType = (data['groupType'] ?? 'public').toString();
    final anonymous = groupType == 'anonymous';
    final groupName = anonymous
        ? 'Anonymous Group'
        : (data['groupName'] ?? 'Group').toString();
    final groupPic = anonymous ? '' : (data['groupPic'] ?? '').toString();
    final handle = (data['userHandle'] ?? data['user'] ?? '').toString();
    final rawDate = data['timestamp'];
    final date = rawDate is Timestamp ? rawDate.toDate() : item.createdAt;
    final groupId = (data['groupId'] ?? '').toString();
    if (collection == 'loops') {
      final videoUrl = (data['videoUrl'] ?? '').toString();
      if (videoUrl.isEmpty)
        return _uploading((data['title'] ?? 'Loop').toString(),
            (data['user'] ?? 'Someone').toString());
      return _withMembership(
          item,
              (isMember) => LoopPostCard(
            key: ValueKey('loop-${doc.id}-$isMember'),
            postId: doc.id,
            title: (data['title'] ?? 'Loop').toString(),
            videoUrl: videoUrl,
            user: (data['user'] ?? 'Someone').toString(),
            timestamp: date,
            groupName: groupName,
            groupPic: groupPic,
            groupCategory: (data['groupCategory'] ?? 'Category').toString(),
            groupType: groupType,
            userHandle: handle,
            showHandle: data['showHandle'] == true,
            ownerId: (data['userId'] ?? '').toString(),
            ownerEmail: (data['userEmail'] ?? '').toString(),
            groupId: groupId,
            isMember: isMember,
            allLoops: typeDocs,
            initialIndex: indexInType,
          ));
    }
    return _withMembership(
        item,
            (isMember) => DynamicQuotePost(
          key: ValueKey('quote-${doc.id}-$isMember'),
          postId: doc.id,
          groupName: groupName,
          groupPic: groupPic,
          groupCategory: (data['groupCategory'] ?? 'Category').toString(),
          groupType: groupType,
          userHandle: handle,
          showHandle: data['showHandle'] == true,
          quote: (data['text'] ?? 'No text').toString(),
          description: (data['caption'] ??
              data['description'] ??
              data['text'] ??
              'No text')
              .toString(),
          timestamp: date,
          ownerId: (data['userId'] ?? '').toString(),
          ownerEmail: (data['userEmail'] ?? '').toString(),
          groupId: groupId,
          isMember: isMember,
          allQuotes: typeDocs,
          initialIndex: indexInType,
        ));
  }

  Widget _uploading(String title, String user) => Card(
    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: ListTile(
        leading: const CircularProgressIndicator(),
        title: Text(title),
        subtitle: Text('Posted by $user • Uploading...')),
  );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) return const Center(child: CircularProgressIndicator());
    return Column(children: [
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        if (_error != null) const Expanded(child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Text('Could not refresh. Try again.'))),
        TextButton.icon(
          onPressed: _refreshing ? null : _refreshFeed,
          icon: const Icon(Icons.refresh),
          label: const Text('Refresh feed'),
        ),
      ]),
      if (_refreshing) const LinearProgressIndicator(),
      Expanded(child: RefreshIndicator(
        onRefresh: _refreshFeed,
        child: ListView.builder(
          key: const PageStorageKey('mixed-home-scroll'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          itemCount: _items.isEmpty ? 1 : _items.length,
          itemBuilder: (context, index) {
            if (_items.isEmpty) return const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('No posts yet')));
            final item = _items[index];
            return VisibilityDetector(
              key: ValueKey('featured-view-${item.key}'),
              onVisibilityChanged: (info) => _visibility(item, info.visibleFraction),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_featured[item.key] == true) const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text('★ Recommended by Wepree',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                ),
                _card(item),
              ]),
            );
          },
        ),
      )),
    ]);
  }
}
