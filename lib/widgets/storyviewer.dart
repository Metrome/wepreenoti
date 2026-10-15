import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/storyaddpost.dart';
import 'package:wepree_beta_3/services/storyservice.dart';


class StoryViewer extends StatefulWidget {
  final String storyId;
  final String userId;
  final String userName;
  final List<String> mediaUrls;
  final List<String> mediaTypes;
  final List<String> storyIds;
  final String? text;
  final List<String> mediaCaptions;
  final List<Map<String, dynamic>> textOverlays;

  const StoryViewer({
    super.key,
    required this.storyId,
    required this.userId,
    required this.userName,
    required this.mediaUrls,
    required this.mediaTypes,
    this.storyIds = const [],
    this.text,
    this.mediaCaptions = const [],
    this.textOverlays = const [],
  });

  @override
  State<StoryViewer> createState() => _StoryViewerState();
}


class _StoryViewerState extends State<StoryViewer> {
  final StoryService _service = StoryService();

  List<_MediaItem> _items = [];
  int _current = 0;
  VideoPlayerController? _videoController;
  Timer? _timer;
  double _progress = 0;
  bool _paused = false;
  bool _isAdvancing = false;
  bool _isDeleting = false;
  String? _error;

  bool get _isOwnStory =>
      widget.userId == FirebaseAuth.instance.currentUser?.uid;

  @override
  void initState() {
    super.initState();
    _loadStories();
  }

  void _loadStories() {
    final items = <_MediaItem>[];

    for (int i = 0; i < widget.mediaUrls.length; i++) {
      // Prefer the caption for this media item. If it is missing or empty,
      // fall back to the legacy shared text field.
      final storedCaption = i < widget.mediaCaptions.length
          ? widget.mediaCaptions[i].trim()
          : '';
      final caption = storedCaption.isNotEmpty
          ? storedCaption
          : (widget.text ?? '').trim();


      items.add(
        _MediaItem(
          url: widget.mediaUrls[i],
          type: i < widget.mediaTypes.length
              ? widget.mediaTypes[i]
              : 'image',
          text: caption,
          mediaIndex: i,
          storyId: i < widget.storyIds.length &&
              widget.storyIds[i].trim().isNotEmpty
              ? widget.storyIds[i]
              : widget.storyId,
        ),
      );

    }

    // Support text-only stories.
    if (items.isEmpty && (widget.text?.trim().isNotEmpty ?? false)) {
      items.add(

        _MediaItem(
          url: '',
          type: 'text',
          text: widget.text!.trim(),
          mediaIndex: 0,
          storyId: widget.storyId,
        ),

      );
    }

    if (items.isEmpty) {
      setState(() => _error = 'No stories available.');
      return;
    }

    setState(() => _items = items);
    _startCurrentStory();
  }

  Future<void> _startCurrentStory() async {
    _timer?.cancel();
    _disposeVideo();
    _progress = 0;
    _paused = false;
    _isAdvancing = false;

    if (!mounted || _current < 0 || _current >= _items.length) return;

    final item = _items[_current];
    if (item.type == 'image' || item.type == 'text') {
      _startProgress(durationMs: 5000);
      return;
    }

    if (item.type != 'video') return;

    VideoPlayerController? controller;
    try {
      controller = VideoPlayerController.networkUrl(Uri.parse(item.url));
      _videoController = controller;
      await controller.initialize();

      if (!mounted || _videoController != controller) {
        await controller.dispose();
        return;
      }

      await controller.setLooping(false);
      controller.addListener(() {
        if (!mounted || _isAdvancing || _videoController != controller) return;

        final value = controller!.value;
        if (value.isInitialized &&
            value.duration > Duration.zero &&
            value.position >= value.duration) {
          _nextStory();
        }
        if (mounted) setState(() {});
      });

      await controller.play();
      if (mounted && _videoController == controller) setState(() {});
    } catch (e) {
      debugPrint('Story video load error: $e');
      if (controller != null && _videoController == controller) {
        _videoController = null;
        await controller.dispose();
      }
      if (mounted) setState(() => _error = 'Unable to load this video.');
    }
  }

  void _startProgress({required int durationMs}) {
    _timer?.cancel();
    const tickMs = 50;
    final totalTicks = durationMs / tickMs;
    var tickCount = 0;

    _timer = Timer.periodic(const Duration(milliseconds: tickMs), (timer) {
      if (!mounted || _paused || _isAdvancing || _isDeleting) return;
      tickCount++;
      setState(() => _progress = (tickCount / totalTicks).clamp(0.0, 1.0));
      if (tickCount >= totalTicks) _nextStory();
    });
  }

  void _disposeVideo() {
    final controller = _videoController;
    _videoController = null;
    if (controller != null) {
      controller.pause();
      controller.dispose();
    }
  }

  void _togglePause() {
    if (!mounted || _isDeleting) return;
    setState(() => _paused = !_paused);
    final controller = _videoController;
    if (controller != null) {
      if (_paused) {
        controller.pause();
      } else {
        controller.play();
      }
    }
  }

  void _nextStory() {
    if (!mounted || _isAdvancing || _isDeleting) return;
    _isAdvancing = true;

    if (_current < _items.length - 1) {
      setState(() {
        _current++;
        _progress = 0;
        _error = null;
      });
      _startCurrentStory();
    } else {
      _closeViewer();
    }
  }

  void _previousStory() {
    if (!mounted || _current <= 0 || _isDeleting) return;
    setState(() {
      _current--;
      _progress = 0;
      _error = null;
    });
    _startCurrentStory();
  }

  void _closeViewer() {
    _timer?.cancel();
    _disposeVideo();
    if (mounted) Navigator.of(context).pop();
  }


  Future<void> _deleteStory() async {
    if (!_isOwnStory || _isDeleting || _items.isEmpty) return;

    // Get the Firestore document ID for the story currently displayed.
    final storyId = _items[_current].storyId.trim();

    if (storyId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cannot delete this story: its ID is missing.'),
        ),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete story?'),
        content: const Text(
          'This will permanently delete this story and its recorded viewer history. Continue?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(
              'Delete',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isDeleting = true);

    try {
      await _service.deleteStory(storyId);

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e, stackTrace) {
      debugPrint('Failed to delete story $storyId: $e');
      debugPrintStack(stackTrace: stackTrace);

      if (mounted) {
        setState(() => _isDeleting = false);

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not delete story: '
                  '${e.toString().replaceFirst('Exception: ', '')}',
            ),
          ),
        );
      }
    }
  }


  @override
  void dispose() {
    _timer?.cancel();
    final controller = _videoController;
    _videoController = null;
    if (controller != null) controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: _items.isEmpty
          ? Center(
        child: _error == null
            ? const CircularProgressIndicator(color: Colors.white)
            : Text(_error!, style: const TextStyle(color: Colors.white)),
      )
          : GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) {
          if (_isDeleting) return;
          final width = MediaQuery.of(context).size.width;
          if (details.globalPosition.dx < width * 0.35) {
            _previousStory();
          } else {
            _nextStory();
          }
        },
        onLongPress: _togglePause,
        onVerticalDragUpdate: (details) {
          if (details.primaryDelta != null && details.primaryDelta! > 12) {
            _closeViewer();
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(child: _buildStoryContent()),
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withOpacity(0.42),
                      Colors.transparent,
                      Colors.transparent,
                      Colors.black.withOpacity(0.30),
                    ],
                    stops: const [0, 0.2, 0.75, 1],
                  ),
                ),
              ),
            ),
            _buildFloatingTextOverlays(),
            Positioned(
              top: 38,
              left: 12,
              right: 6,
              child: Column(
                children: [
                  Row(
                    children: List.generate(_items.length, (index) {
                      double value = 0;
                      if (index < _current) {
                        value = 1;
                      } else if (index == _current) {
                        value = _progress.clamp(0.0, 1.0);
                      }
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: LinearProgressIndicator(
                            value: value,
                            backgroundColor: Colors.white24,
                            valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                            minHeight: 3,
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                          future: FirebaseFirestore.instance
                              .collection('users')
                              .doc(widget.userId)
                              .get(),
                          builder: (context, snapshot) {
                            final data = snapshot.data?.data();
                            final handle = data?['handle'] ?? widget.userName;
                            final profilePic = data?['profilePic'] as String? ?? '';
                            return Row(
                              children: [
                                CircleAvatar(
                                  radius: 16,
                                  backgroundImage: profilePic.isNotEmpty
                                      ? NetworkImage(profilePic)
                                      : null,
                                  child: profilePic.isEmpty
                                      ? Text(widget.userName.isNotEmpty
                                      ? widget.userName[0].toUpperCase()
                                      : 'Y')
                                      : null,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    '@$handle',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: ThemeProvider.peach,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                      if (_isOwnStory)
                        IconButton(
                          tooltip: 'Add story',
                          icon: const Icon(Icons.add_circle, color: Colors.white),
                          onPressed: _isDeleting
                              ? null
                              : () async {
                            final result = await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const StoryAddPost(),
                              ),
                            );
                            if (mounted && result != null) {
                              Navigator.of(context).pop(true);
                            }
                          },
                        ),
                      if (_isOwnStory)
                        IconButton(
                          tooltip: 'Delete story',
                          icon: const Icon(Icons.delete_outline, color: Colors.white),
                          onPressed: _isDeleting ? null : _deleteStory,
                        ),
                      IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.close, color: Colors.white),
                        onPressed: _isDeleting ? null : _closeViewer,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_items[_current].text.trim().isNotEmpty)
              Positioned(
                bottom: 48,
                left: 16,
                right: 16,
                child: IgnorePointer(
                  child: Text(
                    _items[_current].text,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                    ),
                  ),
                ),
              ),
            if (_error != null)
              Center(
                child: Container(
                  margin: const EdgeInsets.all(24),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.white),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            if (_paused)
              const Center(
                child: Icon(Icons.pause_circle_filled, size: 64, color: Colors.white70),
              ),
            if (_isDeleting)
              const Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFloatingTextOverlays() {
    if (_items.isEmpty) return const SizedBox.shrink();

    final currentMediaIndex = _items[_current].mediaIndex;
    final currentOverlays = widget.textOverlays.where((overlay) {
      final mediaIndex = overlay['mediaIndex'];
      return mediaIndex == null || mediaIndex == currentMediaIndex;
    }).toList();

    if (currentOverlays.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        return Stack(
          children: currentOverlays.map((overlay) {
            final text = (overlay['text'] ?? '').toString();
            if (text.trim().isEmpty) return const SizedBox.shrink();

            final x = _normalizedCoordinate(overlay['x'], fallback: 0.5);
            final y = _normalizedCoordinate(overlay['y'], fallback: 0.4);
            final rawFontSize = overlay['fontSize'];
            final fontSize = rawFontSize is num
                ? rawFontSize.toDouble().clamp(12.0, 64.0)
                : 24.0;

            return Positioned(
              left: (x * width).clamp(0.0, width),
              top: (y * height).clamp(0.0, height),
              child: Transform.translate(
                offset: const Offset(-0.5, -0.5),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width * 0.85),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.28),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      child: Text(
                        text,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: fontSize,
                          fontWeight: FontWeight.bold,
                          shadows: const [Shadow(color: Colors.black87, blurRadius: 7)],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  double _normalizedCoordinate(dynamic value, {required double fallback}) {
    if (value is num) return value.toDouble().clamp(0.0, 1.0);
    return fallback;
  }

  Widget _buildStoryContent() {
    final item = _items[_current];

    if (item.type == 'image') {
      return Image.network(
        item.url,
        fit: BoxFit.contain,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return const Center(child: CircularProgressIndicator(color: Colors.white));
        },
        errorBuilder: (context, error, stackTrace) => const Center(
          child: Text('Failed to load image', style: TextStyle(color: Colors.red)),
        ),
      );
    }

    if (item.type == 'video') {
      final controller = _videoController;
      if (controller != null && controller.value.isInitialized) {
        return AspectRatio(
          aspectRatio: controller.value.aspectRatio,
          child: VideoPlayer(controller),
        );
      }
      return const Center(child: CircularProgressIndicator(color: Colors.white));
    }

    if (item.type == 'text') {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            item.text,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }

    return const Center(
      child: Text('Unsupported content type', style: TextStyle(color: Colors.red)),
    );
  }
}


class _MediaItem {
  final String url;
  final String type;
  final String text;
  final int mediaIndex;
  final String storyId;

  const _MediaItem({
    required this.url,
    required this.type,
    required this.text,
    required this.mediaIndex,
    required this.storyId,
  });
}

