import 'package:wepree_beta_3/services/report_service.dart';
import 'package:wepree_beta_3/widgets/report_menu.dart';
import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:wepree_beta_3/screens/post_share_sheet.dart';

import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/groupprofilescreen.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
import 'package:wepree_beta_3/services/PostService.dart';
import 'package:wepree_beta_3/widgets/commentwidget.dart';

enum PostType { image, loop, quote }

/// A typed entry in the fullscreen timeline, across all three Firestore feeds.
/// Kept in this file so no extra feed-registry Dart file is required.
class _FullscreenFeedEntry {
  final String collection;
  final QueryDocumentSnapshot doc;

  const _FullscreenFeedEntry(this.collection, this.doc);

  String get key => '$collection/${doc.id}';

  PostType get type {
    switch (collection.toLowerCase()) {
      case 'loops':
        return PostType.loop;
      case 'quotes':
        return PostType.quote;
      default:
        return PostType.image;
    }
  }

  DateTime get timestamp {
    final data = doc.data();
    final raw = data is Map ? data['timestamp'] : null;
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    return DateTime.fromMillisecondsSinceEpoch(0);
  }
}

class PostFullScreen extends StatefulWidget {
  final PostType type;
  final int initialIndex;
  final List<QueryDocumentSnapshot>? posts;
  final String collectionPath;
  final VideoPlayerController? initialVideoController;
  final String? initialVideoPostId;

  const PostFullScreen({
    super.key,
    required this.type,
    required this.initialIndex,
    this.posts,
    required this.collectionPath,
    this.initialVideoController,
    this.initialVideoPostId,
  });

  @override
  State<PostFullScreen> createState() => _PostFullScreenState();
}

class _PostFullScreenState extends State<PostFullScreen> {
  late PageController _pageController;
  List<_FullscreenFeedEntry> _entries = const [];
  int _visibleIndex = 0;

  /// Start immediately with the supplied feed posts. In parallel, load the
  /// other two post types and merge into one time-ordered fullscreen feed.
  /// Keep the currently viewed post as the anchor during the merge.
  Future<void> _loadMixedTimeline() async {
    const collections = ['posts', 'loops', 'quotes'];
    try {
      final snapshots = await Future.wait(
        collections.map((collection) => FirebaseFirestore.instance
            .collection(collection)
            .orderBy('timestamp', descending: true)
            .get()),
      );
      if (!mounted) return;

      final merged = <_FullscreenFeedEntry>[
        for (var i = 0; i < collections.length; i++)
          for (final doc in snapshots[i].docs)
            _FullscreenFeedEntry(collections[i], doc),
      ]..sort((a, b) {
        final comparison = b.timestamp.compareTo(a.timestamp);
        return comparison != 0 ? comparison : a.key.compareTo(b.key);
      });

      if (merged.isEmpty || _entries.isEmpty) return;
      final currentKey = _entries[_visibleIndex].key;
      final selectedIndex = merged.indexWhere((entry) => entry.key == currentKey);
      if (selectedIndex < 0) return;

      setState(() {
        _entries = merged;
        _visibleIndex = selectedIndex;
        _imageZoomedIn = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController.hasClients) {
          _pageController.jumpToPage(selectedIndex);
        }
      });
    } catch (error) {
// Retain the already-loaded source collection when a query is denied or
// offline, rather than preventing the current post from opening.
      debugPrint('Could not load mixed fullscreen feed: $error');
    }
  }

// Observe the gesture without claiming it from the zoom viewer or the vertical
// PageView. A deliberate right swipe closes fullscreen.
  Offset? _swipeStart;
  int? _swipePointer;
  bool _dismissInProgress = false;
  final Set<int> _activePointers = <int>{};
  bool _pinchInProgress = false;
  bool _imageZoomedIn = false;

  void _onPointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    if (_activePointers.length > 1) {
      _swipeStart = null;
      _swipePointer = -1;
      if (!_pinchInProgress) setState(() => _pinchInProgress = true);
      return;
    }
    _swipePointer = event.pointer;
    _swipeStart = event.position;
  }

  void _onPointerFinished(int pointer) {
    _activePointers.remove(pointer);
    if (_activePointers.length < 2 && _pinchInProgress) {
      setState(() => _pinchInProgress = false);
    }
  }

  void _onImageZoomChanged(bool zoomed) {
    if (_imageZoomedIn == zoomed) return;
    setState(() => _imageZoomedIn = zoomed);
  }

  void _handleSwipeEnd(PointerUpEvent event) {
    _onPointerFinished(event.pointer);
    if (_swipePointer == -1) {
      _swipePointer = null;
      _swipeStart = null;
      return;
    }
    if (_swipePointer != event.pointer || _swipeStart == null) return;
    final offset = event.position - _swipeStart!;
    _swipeStart = null;
    _swipePointer = null;

// Require a clear horizontal rightward gesture rather than a tap,
// vertical post navigation, or a small movement.
    if (_dismissInProgress ||
        offset.dx < 105 ||
        offset.dx.abs() < offset.dy.abs() * 1.5) {
      return;
    }
    if (!mounted || !Navigator.of(context).canPop()) return;
    _dismissInProgress = true;
    Navigator.of(context).pop();
  }

  @override
  void initState() {
    super.initState();
    final originals = widget.posts ?? const <QueryDocumentSnapshot>[];
    final source = widget.collectionPath.toLowerCase();
    _entries = [
      for (final doc in originals) _FullscreenFeedEntry(source, doc),
    ];
    _visibleIndex = _entries.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, _entries.length - 1).toInt();
    _pageController = PageController(initialPage: _visibleIndex);
    if (_entries.isNotEmpty) _loadMixedTimeline();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_entries.isEmpty) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Text(
            'No content',
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerUp: _handleSwipeEnd,
        onPointerCancel: (event) {
          _onPointerFinished(event.pointer);
          _swipeStart = null;
          _swipePointer = null;
        },
        child: PageView.builder(
          controller: _pageController,
          scrollDirection: Axis.vertical,
// The PageView's vertical drag recognizer otherwise wins against
// a two-finger scale gesture before InteractiveViewer can zoom.
          physics: (_pinchInProgress || _imageZoomedIn)
              ? const NeverScrollableScrollPhysics()
              : const PageScrollPhysics(),
          itemCount: _entries.length,
          onPageChanged: (index) {
            _visibleIndex = index;
            if (_imageZoomedIn) setState(() => _imageZoomedIn = false);
          },
          itemBuilder: (context, index) {
            final entry = _entries[index];
            return FullScreenItem(
              key: ValueKey(entry.key),
              doc: entry.doc,
              type: entry.type,
              collectionPath: entry.collection,
              onImageZoomChanged: _onImageZoomChanged,
              sharedVideoController: entry.collection == widget.collectionPath &&
                  entry.doc.id == widget.initialVideoPostId
                  ? widget.initialVideoController
                  : null,
            );
          },
        ),
      ),
    );
  }
}

class FullScreenItem extends StatefulWidget {
  final QueryDocumentSnapshot doc;
  final PostType type;
  final String collectionPath;
  final VideoPlayerController? sharedVideoController;
  final ValueChanged<bool>? onImageZoomChanged;

  const FullScreenItem({
    super.key,
    required this.doc,
    required this.type,
    required this.collectionPath,
    this.sharedVideoController,
    this.onImageZoomChanged,
  });

  @override
  State<FullScreenItem> createState() => _FullScreenItemState();
}

class _FullScreenItemState extends State<FullScreenItem> {
  VideoPlayerController? _videoController;
  bool _ownsVideoController = true;
  Timer? _hideControlsTimer;
  bool _showPlaybackControls = false;
  bool _playing = false;

// Observe taps without competing with image zoom or PageView swipes.
  final Map<int, Offset> _contentTouches = {};
  DateTime? _previousTapAt;
  Offset? _previousTapPosition;
  Timer? _heartTimer;
  Timer? _likeGuardTimer;
  bool _showDoubleTapHeart = false;
  bool _doubleTapLikePending = false;
  bool _alreadyLiked = false;

// InteractiveViewer supports pinch zoom, but deliberately has no double-tap
// zoom gesture. Pan is only enabled once the picture is zoomed in so normal
// vertical swipes still change posts.
  final TransformationController _imageTransform = TransformationController();
  bool _imageZoomed = false;

  void _onImageTransformChanged() {
    final zoomed = _imageTransform.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed != _imageZoomed && mounted) {
      setState(() => _imageZoomed = zoomed);
      widget.onImageZoomChanged?.call(zoomed);
    }
  }

  void _onContentPointerDown(PointerDownEvent event) {
    if (_contentTouches.isNotEmpty) {
// Two fingers are a pinch gesture, not a like.
      _previousTapAt = null;
      _previousTapPosition = null;
    }
    _contentTouches[event.pointer] = event.position;
  }

  void _onContentPointerUp(PointerUpEvent event) {
    final start = _contentTouches.remove(event.pointer);
    if (start == null || _contentTouches.isNotEmpty) return;
    if ((event.position - start).distance > 22) {
      _previousTapAt = null;
      _previousTapPosition = null;
      return;
    }

    final now = DateTime.now();
    final isDoubleTap = _previousTapAt != null &&
        now.difference(_previousTapAt!).inMilliseconds < 330 &&
        _previousTapPosition != null &&
        (event.position - _previousTapPosition!).distance < 75;
    _previousTapAt = isDoubleTap ? null : now;
    _previousTapPosition = isDoubleTap ? null : event.position;
    if (isDoubleTap) _likeFromDoubleTap();
  }

  void _likeFromDoubleTap() {
    _heartTimer?.cancel();
    setState(() => _showDoubleTapHeart = true);
    _heartTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _showDoubleTapHeart = false);
    });

// Double-tapping is like-only. It must never unlike an existing like.
    if (currentUser == null || _alreadyLiked || _doubleTapLikePending) return;
    _doubleTapLikePending = true;
    _handleLike();
// Guard against repeated rapid toggles while the Firestore listener updates.
    _likeGuardTimer?.cancel();
    _likeGuardTimer = Timer(const Duration(seconds: 2), () {
      _doubleTapLikePending = false;
    });
  }

  Widget _buildDoubleTapHeart() => IgnorePointer(
    child: Center(
      child: AnimatedOpacity(
        opacity: _showDoubleTapHeart ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: AnimatedScale(
          scale: _showDoubleTapHeart ? 1 : 0.65,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutBack,
          child: const Icon(
            Icons.favorite_rounded,
            size: 118,
            color: Colors.white,
            shadows: [Shadow(color: Colors.black54, blurRadius: 24)],
          ),
        ),
      ),
    ),
  );

  final currentUser = FirebaseAuth.instance.currentUser;

  @override
  void initState() {
    super.initState();
    _imageTransform.addListener(_onImageTransformChanged);

    if (widget.type == PostType.loop) {
      final shared = widget.sharedVideoController;
      if (shared != null && shared.value.isInitialized) {
// Reuse the feed's already buffered video instead of downloading again.
        _ownsVideoController = false;
        _videoController = shared;
        shared.addListener(_onVideoChanged);
        shared.setLooping(true);
        shared.play();
        _scheduleHideControls();
      } else {
        final data = widget.doc.data() as Map<String, dynamic>;
        _initVideo(data['videoUrl'] ?? '');
      }
    }
  }

  Future<void> _initVideo(String url) async {
    if (url.isEmpty) return;

    try {
      final controller = VideoPlayerController.networkUrl(
        Uri.parse(url),
      );

      _videoController = controller;

      await controller.initialize();

      if (!mounted) return;

      await controller.setLooping(true);
      controller.addListener(_onVideoChanged);
      await controller.play();
      _scheduleHideControls();
      setState(() {});
    } catch (_) {
      if (!mounted) return;
      setState(() {});
    }
  }

  @override
  void dispose() {
    _heartTimer?.cancel();
    _likeGuardTimer?.cancel();
    _hideControlsTimer?.cancel();
    _imageTransform.removeListener(_onImageTransformChanged);
    _imageTransform.dispose();
    _videoController?.removeListener(_onVideoChanged);
    if (_ownsVideoController) {
      _videoController?.dispose();
    } else {
      _videoController?.pause();
    }
    super.dispose();
  }

// Large, accessible fullscreen playback controls (not Chewie defaults).
  void _onVideoChanged() {
    final playing = _videoController?.value.isPlaying ?? false;
    if (mounted && playing != _playing) setState(() => _playing = playing);
  }

  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    if (!_showPlaybackControls || _videoController?.value.isPlaying != true) return;
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _showPlaybackControls = false);
    });
  }

  void _revealControls() {
    _hideControlsTimer?.cancel();
    setState(() => _showPlaybackControls = !_showPlaybackControls);
    if (_showPlaybackControls) _scheduleHideControls();
  }

  Future<void> _togglePlayback() async {
    final video = _videoController;
    if (video == null || !video.value.isInitialized) return;
    if (video.value.isPlaying) {
      await video.pause();
      _hideControlsTimer?.cancel();
      if (mounted) setState(() => _showPlaybackControls = true);
    } else {
      await video.play();
      if (mounted) setState(() => _showPlaybackControls = true);
      _scheduleHideControls();
    }
  }

  Future<void> _seekBy(int seconds) async {
    final video = _videoController;
    if (video == null || !video.value.isInitialized) return;
    final current = video.value.position;
    final end = video.value.duration;
    var target = current + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (target > end) target = end;
    await video.seekTo(target);
    _scheduleHideControls();
  }

  Widget _largePlaybackButton(IconData icon, VoidCallback onPressed,
      {double iconSize = 48, double buttonSize = 64}) {
    return SizedBox(
      width: buttonSize,
      height: buttonSize,
      child: Material(
        color: Colors.black54,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: Center(child: Icon(icon, size: iconSize, color: Colors.white)),
        ),
      ),
    );
  }

  Widget _buildPlaybackOverlay() {
    if (widget.type != PostType.loop ||
        _videoController?.value.isInitialized != true) {
      return const SizedBox.shrink();
    }
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: !_showPlaybackControls,
        child: AnimatedOpacity(
          opacity: _showPlaybackControls ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _largePlaybackButton(
                    Icons.replay_10_rounded, () => _seekBy(-10)),
                const SizedBox(width: 18),
                _largePlaybackButton(
                  _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  _togglePlayback,
                  iconSize: 60,
                  buttonSize: 76,
                ),
                const SizedBox(width: 18),
                _largePlaybackButton(
                    Icons.forward_10_rounded, () => _seekBy(10)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatVideoTime(Duration duration) {
    final seconds = duration.inSeconds.clamp(0, 86400 * 99);
    final minutes = seconds ~/ 60;
    final remainder = seconds % 60;
    if (minutes >= 60) {
      final hours = minutes ~/ 60;
      return '$hours:${(minutes % 60).toString().padLeft(2, '0')}:${remainder.toString().padLeft(2, '0')}';
    }
    return '$minutes:${remainder.toString().padLeft(2, '0')}';
  }

// Compact timer shown directly above the author handle/caption.
  Widget _buildVideoTimer(BuildContext context) {
    final video = _videoController;
    if (widget.type != PostType.loop || video == null) {
      return const SizedBox.shrink();
    }

    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: video,
      builder: (context, value, _) {
        if (!value.isInitialized) return const SizedBox.shrink();
        final duration = value.duration;
        final position = value.position > duration ? duration : value.position;
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.38),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(Icons.timer_outlined,
                        size: 12, color: Colors.white),
                    const SizedBox(width: 5),
                    Text(
                      _formatVideoTime(position),
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                    const Spacer(),
                    Text(
                      _formatVideoTime(duration),
                      style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                SizedBox(
                  height: 12,
                  child: Center(
                    child: VideoProgressIndicator(
                      video,
                      allowScrubbing: true,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      colors: VideoProgressColors(
                        playedColor: ThemeProvider.peach,
                        bufferedColor: Colors.white38,
                        backgroundColor: Colors.white24,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _handleLike() {
    PostService().toggleLike(
      widget.collectionPath,
      widget.doc.id,
    );
  }

  void _openComments() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.65),
      builder: (BuildContext context) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          snap: true,
          snapSizes: const [0.72, 0.95],
          builder: (_, controller) {
            return CommentSection(
              postId: widget.doc.id,
              collectionPath: widget.collectionPath,
              scrollController: controller,
            );
          },
        );
      },
    );
  }

  Future<void> _handleShare() async {
    await PostShareSheet.open(context,
      postId: widget.doc.id,
      collectionPath: widget.collectionPath,
      post: Map<String, dynamic>.from(widget.doc.data() as Map),
    );
  }

  Widget _buildContent(
      Map<String, dynamic> data,
      ) {
    switch (widget.type) {
      case PostType.image:
        final urls = data['mediaUrls'];
        final imageUrl = (data['imageUrl'] ??
            ((urls is List && urls.isNotEmpty) ? urls.first : ''))
            .toString();

        if (imageUrl.isEmpty) {
          return const Center(
            child: Icon(
              Icons.broken_image_outlined,
              color: Colors.white54,
              size: 55,
            ),
          );
        }

// PhotoView double-tap zoom conflicted with the double-tap Like.
// InteractiveViewer preserves pinch zoom without treating a
// double-tap as a zoom command.
        return InteractiveViewer(
          transformationController: _imageTransform,
          minScale: 1.0,
          maxScale: 4.0,
          panEnabled: _imageZoomed,
          scaleEnabled: true,
          child: Center(
            child: Hero(
              tag: 'post_${widget.doc.id}',
              child: Image(
                image: CachedNetworkImageProvider(imageUrl.toString()),
                fit: BoxFit.contain,
                width: double.infinity,
                height: double.infinity,
                loadingBuilder: (context, child, loadingProgress) {
                  if (loadingProgress == null) return child;
                  return const Center(
                    child: SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    ),
                  );
                },
                errorBuilder: (_, __, ___) => const Center(
                  child: Icon(Icons.broken_image_outlined,
                      color: Colors.white54, size: 55),
                ),
              ),
            ),
          ),
        );

      case PostType.loop:
        if (_videoController == null ||
            !_videoController!.value.isInitialized ||
            _videoController!.value.size.isEmpty) {
          return const Center(
            child: CircularProgressIndicator(color: Colors.white),
          );
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _revealControls,
          child: SizedBox.expand(
            child: FittedBox(
              fit: BoxFit.contain,
              alignment: Alignment.center,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: _videoController!.value.size.width,
                height: _videoController!.value.size.height,
                child: VideoPlayer(_videoController!),
              ),
            ),
          ),
        );

      case PostType.quote:
        final quote = data['text'] ?? '';

        return Container(
          width: double.infinity,
          height: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: 34,
            vertical: 100,
          ),
          decoration: BoxDecoration(
            color: Colors.black,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.black,
                ThemeProvider.peach.withOpacity(0.12),
                Colors.black,
              ],
            ),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.format_quote_rounded,
                  size: 48,
                  color: ThemeProvider.peach.withOpacity(0.8),
                ),
                const SizedBox(height: 20),
                Text(
                  quote,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w600,
                    fontStyle: FontStyle.italic,
                    color: Colors.white,
                    height: 1.45,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        );
    }
  }

  Widget _glassButton({
    required Widget child,
    required VoidCallback onTap,
    double size = 46,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.38),
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white.withOpacity(0.13),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.22),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Center(
          child: child,
        ),
      ),
    );
  }

  Widget _buildActionButton({
    required Widget icon,
    required String count,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.38),
              shape: BoxShape.circle,
              border: Border.all(
                color: Colors.white.withOpacity(0.12),
              ),
            ),
            child: Center(
              child: icon,
            ),
          ),
          const SizedBox(height: 5),
          if (count.isNotEmpty)
            Text(
              count,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                shadows: [
                  Shadow(
                    color: Colors.black87,
                    blurRadius: 5,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomInfo(
      BuildContext context,
      Map<String, dynamic> data,
      ) {
    // Group identity is already shown in the live header. Never expose a
    // personal handle on a group post, including older anonymous posts.
    final isGroup = (data['groupId'] ?? '').toString().trim().isNotEmpty;
    final isAnonymous = (data['groupType'] ?? '').toString().trim().toLowerCase() == 'anonymous';
    final showHandle = !isGroup && !isAnonymous && data['showHandle'] == true;

    final handle = data['userHandle'] ?? data['user'] ?? '';

    final description = widget.type == PostType.loop
        ? data['title'] ?? ''
        : data['description'] ?? '';

    final hasHandle = showHandle && handle.toString().trim().isNotEmpty;

    final hasDescription = description.toString().trim().isNotEmpty;

    if (!hasHandle && !hasDescription && widget.type != PostType.loop) {
      return const SizedBox.shrink();
    }

    return Positioned(
      left: 18,
      right: 82,
      bottom: 25 + MediaQuery.of(context).padding.bottom,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.type == PostType.loop) _buildVideoTimer(context),
          if (hasHandle)
            Padding(
              padding: const EdgeInsets.only(
                bottom: 7,
              ),
              child: Text(
                '@$handle',
                style: const TextStyle(
                  color: ThemeProvider.peach,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.1,
                  shadows: [
                    Shadow(
                      color: Colors.black87,
                      blurRadius: 6,
                    ),
                  ],
                ),
              ),
            ),
          if (hasDescription)
            Text(
              description,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                height: 1.35,
                fontWeight: FontWeight.w500,
                shadows: [
                  Shadow(
                    color: Colors.black87,
                    blurRadius: 7,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

// Identity in the fullscreen header. Group posts show the group's own
// picture, display name and handle; personal posts show their author.
// A live profile snapshot keeps names and pictures current after edits.
  Widget _buildPostIdentity(Map<String, dynamic> post) {
    final groupId = (post['groupId'] ?? '').toString().trim();
    final authorId = (post['userId'] ?? post['uid'] ?? '').toString().trim();
    final isGroup = groupId.isNotEmpty;
    final profileId = isGroup ? groupId : authorId;

    if (profileId.isEmpty) return const SizedBox.shrink();

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection(isGroup ? 'groups' : 'users')
          .doc(profileId)
          .snapshots(),
      builder: (context, snapshot) {
        final profile = snapshot.data?.data() ?? <String, dynamic>{};
        final displayName = (isGroup
            ? (profile['groupName'] ?? post['groupName'] ?? 'Group')
            : (profile['fullName'] ??
            post['userName'] ??
            post['fullName'] ??
            'User'))
            .toString();
        final rawHandle = (isGroup
            ? (profile['groupHandle'] ??
            profile['handle'] ??
            post['groupHandle'] ??
            '')
            : (profile['handle'] ??
            post['userHandle'] ??
            post['user'] ??
            ''))
            .toString()
            .trim()
            .replaceFirst(RegExp(r'^@+'), '');
        final picture = (isGroup
            ? (profile['groupPic'] ?? post['groupPic'] ?? '')
            : (profile['profilePic'] ?? post['profilePic'] ?? ''))
            .toString()
            .trim();

        void openProfile() {
          Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => isGroup
                ? GroupProfileScreen(groupId: profileId)
                : ProfileScreen(userId: profileId),
          ));
        }

        return Material(
          color: Colors.black.withOpacity(0.40),
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            onTap: openProfile,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 19,
                    backgroundColor: Colors.white24,
                    backgroundImage: picture.isNotEmpty &&
                        Uri.tryParse(picture)?.hasAbsolutePath == true
                        ? NetworkImage(picture)
                        : null,
                    child: picture.isEmpty
                        ? Icon(isGroup ? Icons.groups_rounded : Icons.person,
                        color: Colors.white, size: 22)
                        : null,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (rawHandle.isNotEmpty)
                          Text(
                            '@$rawHandle',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.lightBlueAccent,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopBar(
      BuildContext context,
      Map<String, dynamic> data,
      ) {
    return Positioned(
      top: MediaQuery.of(context).padding.top + 8,
      left: 14,
      right: 14,
      child: Row(
        children: [
          _glassButton(
            size: 44,
            onTap: () => Navigator.of(context).pop(),
            child: const Icon(
              Icons.arrow_back_rounded,
              color: Colors.white,
              size: 24,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: _buildPostIdentity(data)),
          ReportMenu(
            target: ReportTarget(collection: widget.collectionPath, id: widget.doc.id),
            color: Colors.white,
            backgroundColor: Colors.black54,
          ),
          if (widget.type == PostType.loop) ...[
            const SizedBox(width: 8),
            _glassButton(
              size: 44,
              onTap: () {
                if (_videoController == null) return;
                if (_videoController!.value.volume > 0) {
                  _videoController!.setVolume(0);
                } else {
                  _videoController!.setVolume(1);
                }
                setState(() {});
              },
              child: Icon(
                _videoController?.value.volume == 0
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                color: Colors.white,
                size: 22,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActionBar(
      BuildContext context,
      Map<String, dynamic> data,
      ) {
    final likes = data['likes'] as List<dynamic>? ?? [];

    final commentCount = data['commentCount'] ?? 0;

    final isLiked = currentUser != null &&
        likes.contains(
          currentUser!.uid,
        );

    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Positioned(
      right: 12,
      bottom: 32 + bottomPadding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildActionButton(
            count: '${likes.length * 2}',
            active: isLiked,
            onTap: _handleLike,
            icon: Image.asset(
              'assets/1129059.png',
              width: 27,
              height: 27,
              color: isLiked ? Colors.red : Colors.white,
            ),
          ),
          const SizedBox(
            height: 18,
          ),
          _buildActionButton(
            count: '$commentCount',
            onTap: _openComments,
            icon: const Icon(
              Icons.comment_rounded,
              color: Colors.white,
              size: 27,
            ),
          ),
          const SizedBox(
            height: 18,
          ),

// Flipped reply_rounded arrow
          _buildActionButton(
            count: '',
            onTap: _handleShare,
            icon: Transform(
              alignment: Alignment.center,
              transform: Matrix4.rotationY(
                3.14159265359,
              ),
              child: const Icon(
                Icons.reply_rounded,
                color: Colors.white,
                size: 29,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomGradient() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: 270,
      child: IgnorePointer(
        child: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              stops: [
                0.0,
                0.55,
                1.0,
              ],
              colors: [
                Colors.black87,
                Colors.black38,
                Colors.transparent,
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(
      BuildContext context,
      ) {
    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance
          .collection(
        widget.collectionPath,
      )
          .doc(widget.doc.id)
          .snapshots(),
      builder: (context, snapshot) {
        final data = snapshot.data?.data() as Map<String, dynamic>? ??
            (widget.doc.data() as Map<String, dynamic>);
        final rawLikes = data['likes'];
        _alreadyLiked = currentUser != null &&
            rawLikes is List &&
            rawLikes.contains(currentUser!.uid);
        if (_alreadyLiked) _doubleTapLikePending = false;

        return Stack(
          fit: StackFit.expand,
          children: [
// Main content
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: _onContentPointerDown,
                onPointerUp: _onContentPointerUp,
                onPointerCancel: (event) {
                  _contentTouches.remove(event.pointer);
                  _previousTapAt = null;
                  _previousTapPosition = null;
                },
                child: widget.type == PostType.quote
                    ? _buildContent(data)
                    : SafeArea(
                  child: ClipRect(child: _buildContent(data)),
                ),
              ),
            ),

// Bottom readability
// gradient
            _buildBottomGradient(),

// Larger rewind, pause/play, and forward controls for Loops
            _buildPlaybackOverlay(),

// A visual confirmation; it never steals pointer events.
            Positioned.fill(child: _buildDoubleTapHeart()),

// Top controls
            _buildTopBar(context, data),

// Description / handle
            _buildBottomInfo(
              context,
              data,
            ),

// TikTok/Reels-style
// actions
            _buildActionBar(
              context,
              data,
            ),
          ],
        );
      },
    );
  }
}
