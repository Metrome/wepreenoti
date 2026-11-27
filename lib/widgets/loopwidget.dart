import 'dart:async';
import 'package:flutter/rendering.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
import 'package:wepree_beta_3/screens/post_share_sheet.dart';
import 'package:wepree_beta_3/services/shared_post_payload.dart';
import 'package:video_player/video_player.dart';
import 'package:wepree_beta_3/helper/helperfunctions.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/groupprofilescreen.dart';
import 'package:wepree_beta_3/services/PostService.dart';
import 'package:wepree_beta_3/services/groupservice.dart';
import 'package:wepree_beta_3/widgets/commentwidget.dart';
import 'package:wepree_beta_3/widgets/postfullscreen.dart';

class LoopWidget extends StatefulWidget {
  const LoopWidget({super.key, required this.title});

  final String title;

  @override
  State<LoopWidget> createState() => _LoopWidgetState();
}

class _LoopWidgetState extends State<LoopWidget> {
  final PageController _pageController = PageController();

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('loops')
          .orderBy('timestamp', descending: true)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
              child: CircularProgressIndicator(color: Colors.green));
        }
        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return const Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.loop, size: 90, color: Colors.grey),
                SizedBox(height: 24),
                Text("No Loops yet", style: TextStyle(fontSize: 20)),
                Text("Share your first loop!",
                    style: TextStyle(color: Colors.grey)),
              ],
            ),
          );
        }

        final docs = snapshot.data!.docs;
        return ListView.builder(
          padding: EdgeInsets.zero,
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final doc = docs[index];
            final data = doc.data() as Map<String, dynamic>;
            final postId = doc.id;

            final title = data['title'] ?? 'Loop';
            final videoUrl = data['videoUrl'] ?? '';
            final user = data['user'] ?? 'Someone';
            final timestamp =
                (data['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now();

// Group fields
            final groupType = data['groupType'] ?? 'public';
            final isAnonymousGroup = groupType == 'anonymous';
            final displayGroupName = isAnonymousGroup
                ? 'Anonymous Group'
                : (data['groupName'] ?? 'Group');
            final displayGroupPic =
            isAnonymousGroup ? '' : (data['groupPic'] ?? '');
            final groupCategory = data['groupCategory'] ?? 'Category';

// FIXED: More robust handle retrieval
            String userHandle = data['userHandle']?.toString() ?? '';
            if (userHandle.isEmpty) userHandle = data['user']?.toString() ?? '';

            final bool showHandle = data['showHandle'] == true;

            final ownerId = data['userId'] ?? '';
            final ownerEmail = data['userEmail'] ?? '';
            final groupId = data['groupId'] ?? '';

            if (videoUrl.isEmpty) {
              return _buildUploadingCard(title, user);
            }

            Widget buildLoopCard(bool isMember) => LoopPostCard(
              key: ValueKey('loop-${doc.id}-$isMember'),
              postId: postId,
              title: title,
              videoUrl: videoUrl,
              user: user,
              timestamp: timestamp,
              groupName: displayGroupName,
              groupPic: displayGroupPic,
              groupCategory: groupCategory,
              groupType: groupType,
              userHandle: userHandle,
              showHandle: showHandle,
              ownerId: ownerId,
              ownerEmail: ownerEmail,
              groupId: groupId,
              isMember: isMember,
              allLoops: docs,
              initialIndex: index,
            );
            if (groupId.toString().isEmpty || uid == null) {
              return buildLoopCard(false);
            }
            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('groups')
                  .doc(groupId.toString())
                  .snapshots(),
              builder: (context, groupSnap) {
                final group = groupSnap.data?.data() ?? <String, dynamic>{};
                final members = List<dynamic>.from(group['members'] ?? []);
                final admins = List<dynamic>.from(group['admins'] ?? []);
                final adminIds = List<dynamic>.from(group['adminIds'] ?? []);
                final isMember = members.contains(uid) ||
                    admins.contains(uid) ||
                    adminIds.contains(uid) ||
                    group['adminId'] == uid ||
                    group['admin'] == uid;
                return buildLoopCard(isMember);
              },
            );
          },
        );
      },
    );
  }

  Widget _buildUploadingCard(String title, String user) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: ListTile(
        leading: const CircularProgressIndicator(color: ThemeProvider.peach),
        title: Text(title),
        subtitle: Text("Looped by $user • Uploading..."),
      ),
    );
  }
}

class LoopPostCard extends StatefulWidget {
  final String postId, title, videoUrl, user;
  final DateTime timestamp;
  final String groupName, groupPic, groupCategory, groupType, userHandle;
  final bool showHandle;
  final String ownerId;
  final String ownerEmail;
  final String groupId;
  final bool isMember;
  final List<QueryDocumentSnapshot>? allLoops;
  final int? initialIndex;

  const LoopPostCard({
    super.key,
    required this.postId,
    required this.title,
    required this.videoUrl,
    required this.user,
    required this.timestamp,
    required this.groupName,
    required this.groupPic,
    required this.groupCategory,
    required this.groupType,
    required this.userHandle,
    required this.showHandle,
    this.ownerId = '',
    this.ownerEmail = '',
    this.groupId = '',
    this.isMember = false,
    this.allLoops,
    this.initialIndex,
  });

  @override
  State<LoopPostCard> createState() => _LoopPostCardState();
}

class _LoopPostCardState extends State<LoopPostCard> {
  // All feed cards share one playback coordinator.
  static final Set<_LoopPostCardState> _cards = {};
  static Timer? _playbackTimer;
  static _LoopPostCardState? _active;
  static bool _reconciling = false;
  static int _fullscreenCount = 0;
  final GlobalKey _previewKey = GlobalKey();
  bool _manuallyPaused = false;
  bool _tabEnabled = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tabEnabled = TickerMode.of(context);
  }

  double _visibility() {
    if (!mounted || !_tabEnabled || _openingFullScreen ||
        ModalRoute.of(context)?.isCurrent == false ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return 0;
    }
    final box = _previewKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize ||
        box.size.isEmpty) return 0;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    var visible = rect.intersect(Offset.zero & MediaQuery.sizeOf(context));
    RenderObject? ancestor = box.parent as RenderObject?;
    while (ancestor != null) {
      if (ancestor is RenderAbstractViewport && ancestor is RenderBox) {
        final viewportBox = ancestor as RenderBox;
        if (viewportBox.attached && viewportBox.hasSize) {
          visible = visible.intersect(
            viewportBox.localToGlobal(Offset.zero) & viewportBox.size,
          );
        }
      }
      ancestor = ancestor.parent as RenderObject?;
    }
    if (visible.isEmpty) return 0;
    return visible.width * visible.height / (rect.width * rect.height);
  }

  static Future<void> _reconcilePlayback() async {
    if (_reconciling) return;
    _reconciling = true;
    try {
      if (_fullscreenCount > 0) return;
      _LoopPostCardState? next;
      double best = 0.55;
      for (final card in _cards.toList()) {
        final fraction = card._visibility();
        if (fraction < 0.25) card._manuallyPaused = false;
        if (!card._videoController.value.isInitialized ||
            card._manuallyPaused || fraction < best) continue;
        best = fraction;
        next = card;
      }
      // Await the previous pause before starting any other player.
      final previous = _active;
      if (previous != next) {
        if (previous != null && _cards.contains(previous)) {
          await previous._videoController.pause();
        }
        _active = null;
      }
      if (_fullscreenCount == 0 && next != null &&
          _cards.contains(next) && next._visibility() >= 0.55 &&
          !next._manuallyPaused) {
        _active = next;
        if (!next._videoController.value.isPlaying) {
          await next._videoController.play();
        }
      }
    } catch (error) {
      debugPrint('Loop autoplay failed: $error');
    } finally {
      _reconciling = false;
    }
  }

  late VideoPlayerController _videoController;
  final currentUser = FirebaseAuth.instance.currentUser;
  bool isBookmarked = false;
  bool _openingFullScreen = false;

  @override
  void initState() {
    super.initState();
    _loadBookmark();
    _initVideo();
    _cards.add(this);
    _playbackTimer ??= Timer.periodic(const Duration(milliseconds: 200),
            (_) => unawaited(_reconcilePlayback()));
  }

  Future<void> _initVideo() async {
    _videoController =
        VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl));
    try {
      await _videoController.initialize();
      if (!mounted) return;
      await _videoController.setLooping(true);
      if (!mounted) return;
// The shared coordinator starts playback when this preview is visible.
      await _videoController.pause();
      if (mounted) setState(() {});
    } catch (error) {
      debugPrint('Loop preview failed: $error');
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _cards.remove(this);
    if (_active == this) _active = null;
    if (_cards.isEmpty) {
      _playbackTimer?.cancel();
      _playbackTimer = null;
    }
    _videoController.dispose();
    super.dispose();
  }

  Future<void> _loadBookmark() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('bookmarkedPosts') ?? [];
    if (mounted) {
      setState(() => isBookmarked = list.contains(widget.postId));
    }
  }

  Future<void> _toggleBookmark() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('bookmarkedPosts') ?? [];
    setState(() {
      isBookmarked = !isBookmarked;
      isBookmarked ? list.add(widget.postId) : list.remove(widget.postId);
      prefs.setStringList('bookmarkedPosts', list);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isBookmarked ? "Loop saved" : "Removed from saved"),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _toggleFeedPlayback() async {
    if (!_videoController.value.isInitialized || _openingFullScreen) return;
    _manuallyPaused = _videoController.value.isPlaying;
    await _reconcilePlayback();
  }

  Future<void> _openFullScreen() async {
    if (_openingFullScreen || _fullscreenCount > 0) return;
    _openingFullScreen = true;
    _fullscreenCount++;
    try {
      while (_reconciling) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final previous = _active;
      if (previous != null && _cards.contains(previous)) {
        await previous._videoController.pause();
      }
      _active = null;
      if (mounted) await _navigateFullScreen();
    } finally {
      try {
        if (mounted && _videoController.value.isInitialized) {
          await _videoController.pause();
        }
      } finally {
        _openingFullScreen = false;
        _fullscreenCount--;
        if (mounted) _manuallyPaused = false;
      }
    }
  }

  Future<void> _navigateFullScreen() async {
    HelperFunctions.addToHistory(widget.postId, 'loops');

    List<QueryDocumentSnapshot>? posts = widget.allLoops;
    var initialIndex = widget.initialIndex ?? 0;

// Cards opened outside the main Loops feed might not have a list.
// Fetch this Loop so the shared fullscreen viewer still works.
    if (posts == null || posts.isEmpty) {
      try {
        final result = await FirebaseFirestore.instance
            .collection('loops')
            .where(FieldPath.documentId, isEqualTo: widget.postId)
            .limit(1)
            .get();
        posts = result.docs;
        initialIndex = 0;
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open Loop: $error')),
        );
        return;
      }
    }

    if (!mounted) return;
    if (posts.isEmpty) return;
// Hand the already initialized preview player to fullscreen.
// The feed keeps ownership and resumes its still preview on return.
    await _videoController.pause();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PostFullScreen(
        type: PostType.loop,
        initialIndex: initialIndex.clamp(0, posts!.length - 1).toInt(),
        posts: posts,
        collectionPath: 'loops',
        initialVideoController:
        _videoController.value.isInitialized ? _videoController : null,
        initialVideoPostId: widget.postId,
      ),
    ));
  }

  void _handleLike(List<dynamic> likes) {
    PostService().toggleLike('loops', widget.postId);
  }

  void _handleDelete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Delete Loop"),
        content: const Text("Are you sure you want to delete this loop?"),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text("Cancel")),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Delete", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await PostService().deletePost('loops', widget.postId);
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text("Loop deleted")));
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(e.toString())));
        }
      }
    }
  }

  void _handleJoinGroup() async {
    if (widget.groupId.isEmpty) return;
    try {
      await GroupService().joinGroup(widget.groupId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(widget.groupType == 'public'
              ? 'Joined group!'
              : 'Join request submitted.'),
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text("Error: $e")));
      }
    }
  }

  void _openAuthorProfile() {
    if (widget.ownerId.isEmpty ||
        widget.groupType == 'anonymous' ||
        !widget.showHandle) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ProfileScreen(userId: widget.ownerId),
    ));
  }

// Same in-app share flow as PostCard (images). PostShareSheet lets the
// user select a We Pree conversation and sends a sharedPost preview.
  Future<void> _handleShare(
      BuildContext context,
      Map<String, dynamic> postData,
      ) async {
    final payload = SharedPostPayload.fromData(
      postId: widget.postId,
      collection: 'loops',
      post: postData,
    );

    await PostShareSheet.open(
      context,
      postId: widget.postId,
      collectionPath: 'loops',
      post: payload,
    );
  }

  IconData _getGroupTypeIcon() {
    switch (widget.groupType) {
      case 'private':
        return Icons.lock;
      case 'public':
        return Icons.public;
      case 'anonymous':
        return Icons.visibility_off;
      default:
        return Icons.group;
    }
  }

  Widget _buildActionIcons(BuildContext context, Map<String, dynamic> data) {
    const peach = ThemeProvider.peach;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white : const Color(0xFF171717);
    final likes = data['likes'] as List<dynamic>? ?? [];
    final commentCount = data['commentCount'] ?? 0;
    final isLiked = currentUser != null && likes.contains(currentUser!.uid);

    final textStyle = TextStyle(color: textColor);

    return Container(
      width: double.infinity,
      color: Colors.transparent,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: Row(
              children: [
                _FeedActionButton(
                  icon: 'assets/1129059.png',
                  imageIcon: true,
                  color: isLiked ? Colors.red : textColor,
                  count: likes.length * 2,
// One like contributes two displayed points.
                  onTap: () => _handleLike(likes),
                ),
                const SizedBox(width: 5),
                StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance
                      .collection('loops')
                      .doc(widget.postId)
                      .collection('comments')
                      .snapshots(),
                  builder: (context, commentsSnap) {
                    final storedCount = data['commentCount'];
                    final savedCount =
                    storedCount is num ? storedCount.toInt() : 0;
                    final liveCount = commentsSnap.data?.docs.length ?? 0;
                    return _FeedActionButton(
                      icon: Icons.chat_bubble_outline_rounded,
                      color: textColor,
                      count: liveCount > savedCount ? liveCount : savedCount,
                      onTap: () {
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          backgroundColor: Colors.transparent,
                          builder: (context) => DraggableScrollableSheet(
                            expand: false,
                            initialChildSize: 0.7,
                            minChildSize: 0.4,
                            maxChildSize: 0.95,
                            builder: (_, controller) => CommentSection(
                              postId: widget.postId,
                              collectionPath: 'loops',
                              scrollController: controller,
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
                const SizedBox(width: 5),
                _FeedActionButton(
                  icon: Icons.reply_rounded,
                  flipIcon: true,
                  color: textColor,
                  onTap: () => _handleShare(context, data),
                ),
                const Spacer(),
                _FeedActionButton(
                  icon: isBookmarked
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  color: isBookmarked ? peach : textColor,
                  onTap: _toggleBookmark,
                ),
              ],
            ),
          ),
          Padding(
            padding:
            const EdgeInsets.symmetric(horizontal: 20.0, vertical: 5.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: _openAuthorProfile,
                  child: RichText(
                    text: TextSpan(
                      style: textStyle,
                      children: [
                        TextSpan(text: widget.title),
                        if (widget.groupType != 'anonymous' &&
                            widget.showHandle &&
                            widget.userHandle.trim().isNotEmpty &&
                            widget.userHandle != 'Anonymous') ...[
                          const TextSpan(text: ' - '),
                          TextSpan(
                            text:
                            '@${widget.userHandle.trim().replaceFirst(RegExp(r'^@'), '')}',
                            style: textStyle.copyWith(
                              color: Colors.blue,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Text(
              "Posted on ${widget.timestamp.day}/${widget.timestamp.month}",
              style: textStyle.copyWith(
                  fontSize: 10.5,
                  color: isDark ? Colors.white60 : Colors.black54),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white : const Color(0xFF171717);

    return FutureBuilder<DocumentSnapshot>(
      future: widget.groupId.isNotEmpty
          ? FirebaseFirestore.instance
          .collection('groups')
          .doc(widget.groupId)
          .get()
          : null,
      builder: (context, groupSnap) {
        final groupData = groupSnap.data?.data() as Map<String, dynamic>?;
        final adminId = groupData?['adminId'] ?? groupData?['admin'];
        final isGroupAdmin = currentUser != null && currentUser!.uid == adminId;

        return StreamBuilder<DocumentSnapshot>(
          stream: FirebaseFirestore.instance
              .collection('loops')
              .doc(widget.postId)
              .snapshots(),
          builder: (context, snapshot) {
            final data = snapshot.data?.data() as Map<String, dynamic>? ?? {};

            return Container(
              margin: const EdgeInsets.fromLTRB(10, 7, 10, 7),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF171717) : Colors.white,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withOpacity(0.06)
                      : Colors.black.withOpacity(0.055),
                ),
                boxShadow: [
                  if (!isDark)
                    BoxShadow(
                      color: Colors.black.withOpacity(0.045),
                      blurRadius: 16,
                      offset: const Offset(0, 5),
                    ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(15, 14, 10, 12),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: widget.groupId.isEmpty
                              ? null
                              : () {
                            Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => GroupProfileScreen(
                                      groupId: widget.groupId),
                                ));
                          },
                          child: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: widget.groupPic.isEmpty
                                  ? const LinearGradient(
                                colors: [
                                  ThemeProvider.peach,
                                  Color(0xFFE7A889)
                                ],
                              )
                                  : null,
                            ),
                            child: ClipOval(
                              child: widget.groupPic.isNotEmpty
                                  ? Image.network(
                                widget.groupPic,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Icon(
                                    Icons.groups_rounded,
                                    color: Colors.white),
                              )
                                  : const Icon(Icons.groups_rounded,
                                  color: Colors.white),
                            ),
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: GestureDetector(
                                      onTap: widget.groupId.isEmpty
                                          ? null
                                          : () {
                                        Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) =>
                                                  GroupProfileScreen(
                                                      groupId:
                                                      widget.groupId),
                                            ));
                                      },
                                      child: Text(
                                        widget.groupName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w800,
                                          color: isDark
                                              ? Colors.white
                                              : const Color(0xFF171717),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Icon(_getGroupTypeIcon(),
                                      size: 14, color: ThemeProvider.peach),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Row(children: [
                                Flexible(
                                    child: Text(
                                      widget.groupCategory,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: ThemeProvider.peach,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    )),
                                if (widget.groupType != 'anonymous' &&
                                    widget.showHandle &&
                                    widget.userHandle.isNotEmpty) ...[
                                  const SizedBox(width: 5),
                                  Text('•',
                                      style: TextStyle(
                                          color: isDark
                                              ? Colors.white60
                                              : Colors.black54)),
                                  const SizedBox(width: 5),
                                  Flexible(
                                      child: GestureDetector(
                                        onTap: _openAuthorProfile,
                                        child: Text(
                                          '@${widget.userHandle}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              color: Colors.blue,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700),
                                        ),
                                      )),
                                ],
                              ]),
                              const SizedBox(height: 2),
                              Text(
                                '${widget.timestamp.day}/${widget.timestamp.month}/${widget.timestamp.year}',
                                style: TextStyle(
                                  color:
                                  (isDark ? Colors.white60 : Colors.black54)
                                      .withOpacity(0.75),
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 5),
                        if (widget.groupId.isNotEmpty) ...[
                          if (widget.isMember)
                            _FeedGroupPill(label: 'Joined')
                          else if (!isGroupAdmin)
                            _FeedGroupPill(
                                label: 'Join', onTap: _handleJoinGroup),
                        ],
                        if (isGroupAdmin ||
                            (currentUser != null &&
                                widget.ownerId == currentUser!.uid))
                          IconButton(
                            icon: const Icon(Icons.delete_outline_rounded,
                                color: Colors.redAccent, size: 21),
                            onPressed: _handleDelete,
                            constraints: const BoxConstraints(
                                minWidth: 38, minHeight: 38),
                            padding: EdgeInsets.zero,
                          ),
                      ],
                    ),
                  ),

// Video preview: tap to play/pause; use the corner icon for fullscreen.
                  SizedBox(
                    key: _previewKey,
                    height: MediaQuery.of(context).size.height * 0.55,
                    width: double.infinity,
                    child: _videoController.value.isInitialized
                        ? Stack(
                      fit: StackFit.expand,
                      children: [
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _toggleFeedPlayback,
                          child: ColoredBox(
                            color: Colors.black,
                            child: Center(
                              child: AspectRatio(
                                aspectRatio:
                                _videoController.value.aspectRatio,
                                child: VideoPlayer(_videoController),
                              ),
                            ),
                          ),
                        ),
// Show a large play icon when paused. The feed
// video itself remains tappable to pause/play.
                        IgnorePointer(
                          child: Center(
                            child:
                            ValueListenableBuilder<VideoPlayerValue>(
                              valueListenable: _videoController,
                              builder: (context, value, _) =>
                              value.isPlaying
                                  ? const SizedBox.shrink()
                                  : Container(
                                width: 64,
                                height: 64,
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white24,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 42,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 12,
                          bottom: 12,
                          child: Material(
                            color: Colors.black.withOpacity(0.68),
                            borderRadius: BorderRadius.circular(24),
                            child: InkWell(
                              onTap: _openFullScreen,
                              borderRadius: BorderRadius.circular(24),
                              child: const SizedBox(
                                width: 48,
                                height: 48,
                                child: Icon(
                                  Icons.fullscreen_rounded,
                                  size: 30,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    )
                        : const ColoredBox(
                      color: Colors.black12,
                      child: Center(
                        child: CircularProgressIndicator(
                            color: ThemeProvider.peach),
                      ),
                    ),
                  ),
                  _buildActionIcons(context, data),
                  const SizedBox(height: 10),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

// Identical sizing, icon treatment and spacing to postcard.dart's _ActionButton.
class _FeedActionButton extends StatelessWidget {
  final dynamic icon;
  final bool imageIcon;
  final bool flipIcon;
  final Color color;
  final int? count;
  final VoidCallback? onTap;

  const _FeedActionButton({
    required this.icon,
    required this.color,
    required this.onTap,
    this.imageIcon = false,
    this.flipIcon = false,
    this.count,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 34,
              height: 34,
              child: imageIcon
                  ? Image.asset(icon as String, color: color)
                  : Transform(
                alignment: Alignment.center,
                transform: Matrix4.rotationY(flipIcon ? 3.14159 : 0),
                child: Icon(icon as IconData, color: color, size: 25),
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 2),
              Text('$count',
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  )),
            ],
          ],
        ),
      ),
    ),
  );
}

class _FeedGroupPill extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;

  const _FeedGroupPill({required this.label, this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(20),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ThemeProvider.peach, width: 1.2),
      ),
      child: Text(label,
          style: const TextStyle(
            color: ThemeProvider.peach,
            fontSize: 12,
            fontWeight: FontWeight.w800,
          )),
    ),
  );
}
