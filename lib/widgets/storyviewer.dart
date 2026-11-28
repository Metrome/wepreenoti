import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/storyaddpost.dart';
import 'package:wepree_beta_3/screens/chatscreen.dart';
import 'package:wepree_beta_3/services/storyservice.dart';
import 'package:wepree_beta_3/widgets/story_like_button.dart';


class StoryViewer extends StatefulWidget {
  final String storyId;
  final String userId;
  final String userName;
  final List<String> mediaUrls;
  final List<String> mediaTypes;
  final List<String> storyIds;
  final List<DateTime?> publishedAt;
  final String? text;
  final int? backgroundColor;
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
    this.publishedAt = const [],
    this.text,
    this.backgroundColor,
    this.mediaCaptions = const [],
    this.textOverlays = const [],
  });

  @override
  State<StoryViewer> createState() => _StoryViewerState();
}


class _StoryViewerState extends State<StoryViewer> {
  final StoryService _service = StoryService();
// Cache subscriptions so timer ticks do not restart color lookups.
  final Map<String, Stream<DocumentSnapshot<Map<String, dynamic>>>> _storyStreams = {};

  Stream<DocumentSnapshot<Map<String, dynamic>>> _storyStream(String storyId) =>
      _storyStreams.putIfAbsent(
        storyId,
            () => FirebaseFirestore.instance.collection('stories').doc(storyId).snapshots(),
      );

  List<_MediaItem> _items = [];
  int _current = 0;
  VideoPlayerController? _videoController;
  Timer? _timer;
  double _progress = 0;
  bool _paused = false;
  bool _isAdvancing = false;
  bool _isDeleting = false;
  bool _isOpeningChat = false;
  bool _captionExpanded = false;
  String? _error;
  late final Future<DocumentSnapshot<Map<String, dynamic>>> _profileFuture;
  final Map<String, Future<DateTime?>> _publishedAtCache = {};
  VideoPlayerController? _preloadedVideo;
  Future<void>? _preloadedVideoReady;
  int _preloadedIndex = -1;
  int _imageReadyIndex = -1;
  int _generation = 0;

  bool get _isOwnStory =>
      widget.userId == FirebaseAuth.instance.currentUser?.uid;

  @override
  void initState() {
    super.initState();
    _profileFuture = FirebaseFirestore.instance.collection('users').doc(widget.userId).get();
    _loadStories();
  }

  Future<void> _loadStories() async {
    final items = <_MediaItem>[];
    for (var i = 0; i < widget.mediaUrls.length; i++) {
      final storedCaption = i < widget.mediaCaptions.length
          ? widget.mediaCaptions[i].trim() : '';
      items.add(_MediaItem(
        url: widget.mediaUrls[i],
        type: i < widget.mediaTypes.length ? widget.mediaTypes[i] : 'image',
        text: storedCaption.isNotEmpty ? storedCaption : (widget.text ?? '').trim(),
        mediaIndex: i,
        publishedAt: i < widget.publishedAt.length ? widget.publishedAt[i] : null,
        storyId: i < widget.storyIds.length && widget.storyIds[i].trim().isNotEmpty
            ? widget.storyIds[i] : widget.storyId,
        backgroundColor: widget.backgroundColor,
      ));
    }
    if (items.isEmpty && (widget.text?.trim().isNotEmpty ?? false)) {
      items.add(_MediaItem(
        url: '', type: 'text', text: widget.text!.trim(), mediaIndex: 0,
        publishedAt: widget.publishedAt.isNotEmpty ? widget.publishedAt.first : null,
        storyId: widget.storyId,
        backgroundColor: widget.backgroundColor,
      ));
    }

// Do not block story playback on network reads for other timestamps.
    if (items.isNotEmpty) {
      items.sort((a, b) {
        final at = a.publishedAt, bt = b.publishedAt;
        if (at == null && bt == null) return a.mediaIndex.compareTo(b.mediaIndex);
        if (at == null) return 1;
        if (bt == null) return -1;
        return at.compareTo(bt);
      });
      if (!mounted) return;
      setState(() { _items = items; _error = null; });
      _startCurrentStory();
    }

// A caller may provide only the tapped story; load the remaining active
// stories belonging to this author, including other people's stories.
    if (widget.userId.trim().isNotEmpty && items.length <= 1) {
      try {
        final stories = await _service.fetchUserActiveStories(widget.userId);
        if (!mounted) return;
        final fullItems = <_MediaItem>[];
        for (final story in stories) {
          final type = story.mediaTypes.isNotEmpty ? story.mediaTypes.first : 'text';
          fullItems.add(_MediaItem(
            url: story.mediaUrls.isNotEmpty ? story.mediaUrls.first : '',
            type: type,
            text: story.captionForMedia(0).trim().isNotEmpty
                ? story.captionForMedia(0) : (story.text ?? ''),
            publishedAt: story.timestamp.toDate(),
            mediaIndex: fullItems.length,
            storyId: story.id,
            backgroundColor: story.backgroundColor,
          ));
        }
        if (fullItems.isNotEmpty) {
          fullItems.sort((a, b) => a.publishedAt!.compareTo(b.publishedAt!));
          if (_items.isEmpty) {
            setState(() { _items = fullItems; _error = null; });
            _startCurrentStory();
          } else {
            _replaceItemsKeepingCurrent(fullItems);
          }
        }
      } catch (e) {
        debugPrint('Could not expand active stories: $e');
      }
    } else if (items.any((item) => item.publishedAt == null)) {
// Fetch missing timestamps in parallel, without holding up first frame.
      final times = await Future.wait(items.map(_storyTime));
      if (!mounted || _items.isEmpty) return;
      final enriched = <_MediaItem>[
        for (int i = 0; i < items.length; i++)
          _MediaItem(
            url: items[i].url, type: items[i].type, text: items[i].text,
            mediaIndex: items[i].mediaIndex, storyId: items[i].storyId,
            publishedAt: times[i],
            backgroundColor: items[i].backgroundColor,
          ),
      ];
      enriched.sort((a, b) {
        if (a.publishedAt == null && b.publishedAt == null) {
          return a.mediaIndex.compareTo(b.mediaIndex);
        }
        if (a.publishedAt == null) return 1;
        if (b.publishedAt == null) return -1;
        return a.publishedAt!.compareTo(b.publishedAt!);
      });
      _replaceItemsKeepingCurrent(enriched);
    }
  }

  void _replaceItemsKeepingCurrent(List<_MediaItem> next) {
    if (!mounted || _items.isEmpty || next.isEmpty) return;
    final playingId = _items[_current].storyId;
    final playingUrl = _items[_current].url;
    final position = next.indexWhere((e) => e.storyId == playingId && e.url == playingUrl);
    if (position < 0) return; // Keep the currently visible story stable.
    final oldNext = _current + 1 < _items.length ? _items[_current + 1].url : null;
    final newNext = position + 1 < next.length ? next[position + 1].url : null;
    setState(() { _items = next; _current = position; });
    if (oldNext != newNext) {
      final old = _preloadedVideo;
      _preloadedVideo = null;
      _preloadedVideoReady = null;
      _preloadedIndex = -1;
      old?.dispose();
      _warmUpcomingMedia();
    }
  }

  Future<DateTime?> _storyTime(_MediaItem item) {
    if (item.publishedAt != null) return Future.value(item.publishedAt);
    if (item.storyId.isEmpty) return Future.value(null);
    return _publishedAtCache.putIfAbsent(item.storyId, () async {
      try {
        final doc = await FirebaseFirestore.instance
            .collection('stories').doc(item.storyId).get();
        final stamp = doc.data()?['timestamp'];
        if (stamp is Timestamp) return stamp.toDate();
        if (stamp is DateTime) return stamp;
      } catch (e) {
        debugPrint('Story published time lookup failed: $e');
      }
      return null;
    });
  }

  String _formatPublishedAt(DateTime date) {
    final local = date.toLocal();
    final now = DateTime.now();
    final elapsed = now.difference(local);
    if (!elapsed.isNegative && elapsed.inMinutes < 1) return 'Just now';
    if (!elapsed.isNegative && elapsed.inHours < 1) return '${elapsed.inMinutes}m ago';
    if (!elapsed.isNegative && elapsed.inHours < 24) return '${elapsed.inHours}h ago';
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final period = local.hour < 12 ? 'AM' : 'PM';
    return '${local.day}/${local.month}/${local.year} at $hour:$minute $period';
  }

  void _warmUpcomingMedia() {
    final next = _current + 1;
    if (next >= _items.length) return;
    final item = _items[next];
    if (item.type == 'image' && item.url.isNotEmpty) {
      precacheImage(NetworkImage(item.url), context).catchError((Object error) {
        debugPrint('Next story image preload failed: $error');
      });
    } else if (item.type == 'video' && item.url.isNotEmpty &&
        _preloadedIndex != next) {
      final old = _preloadedVideo;
      _preloadedVideo = null;
      _preloadedVideoReady = null;
      _preloadedIndex = next;
      if (old != null) old.dispose();
      final controller = VideoPlayerController.networkUrl(Uri.parse(item.url));
      _preloadedVideo = controller;
      _preloadedVideoReady = controller.initialize().catchError((Object error) {
        debugPrint('Next story video preload failed: $error');
        if (_preloadedVideo == controller) {
          _preloadedVideo = null;
          _preloadedIndex = -1;
          controller.dispose();
        }
      });
    }
  }

  Future<void> _startCurrentStory() async {
    final generation = ++_generation;
    _timer?.cancel();
    _disposeVideo();
    _imageReadyIndex = -1;
    _progress = 0;
    _paused = false;
    _isAdvancing = false;
    _captionExpanded = false;

    if (!mounted || _current < 0 || _current >= _items.length) return;
    final item = _items[_current];
// Wait until the image's first frame exists before starting its timer.
    if (item.type == 'image') {
      setState(() {});
      _warmUpcomingMedia();
      return;
    }
    if (item.type == 'text') {
      _startProgress(durationMs: 5000);
      _warmUpcomingMedia();
      return;
    }
    if (item.type != 'video') return;

    VideoPlayerController? controller;
    try {
      if (_preloadedIndex == _current && _preloadedVideo != null) {
        controller = _preloadedVideo;
        final preloadReady = _preloadedVideoReady;
        _preloadedVideo = null;
        _preloadedVideoReady = null;
        _preloadedIndex = -1;
        if (preloadReady != null) await preloadReady;
      } else {
        controller = VideoPlayerController.networkUrl(Uri.parse(item.url));
      }
      _videoController = controller;
      if (!controller!.value.isInitialized) await controller.initialize();
      if (!mounted || generation != _generation || _videoController != controller) return;
      await controller?.setLooping(false);
      controller?.addListener(() {
        if (!mounted || generation != _generation || _isAdvancing || _captionExpanded ||
            _videoController != controller) return;
        final value = controller!.value;
        if (value.isInitialized && value.duration > Duration.zero &&
            value.position >= value.duration) {
          _nextStory();
        }
        if (mounted) setState(() {});
      });
      await controller.play();
      if (mounted && _videoController == controller) setState(() {});
      _warmUpcomingMedia();
    } catch (e) {
      debugPrint('Story video load error: $e');
      if (_videoController == controller) {
        _videoController = null;
        controller?.dispose();
      }
      if (mounted && generation == _generation) {
        setState(() => _error = 'Unable to load this video. Tap to skip.');
      }
    }
  }

  void _imageDisplayed(int index) {
    if (!mounted || index != _current || _imageReadyIndex == index) return;
    _imageReadyIndex = index;
    _startProgress(durationMs: 5000);
    _warmUpcomingMedia();
  }

  void _startProgress({required int durationMs}) {
    _timer?.cancel();
    const tickMs = 50;
    final totalTicks = durationMs / tickMs;
    var tickCount = 0;

    _timer = Timer.periodic(const Duration(milliseconds: tickMs), (timer) {
      if (!mounted || _paused || _captionExpanded || _isOpeningChat || _isAdvancing || _isDeleting) return;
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
    _captionExpanded = false;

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
    _captionExpanded = false;
    setState(() {
      _current--;
      _progress = 0;
      _error = null;
    });
    _startCurrentStory();
  }

  void _closeViewer() {
    ++_generation;
    _timer?.cancel();
    _disposeVideo();
    if (mounted) Navigator.of(context).pop();
  }


  Future<void> _replyToStory() async {
    if (_isOwnStory || _isOpeningChat || _isDeleting || _items.isEmpty) return;
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to reply to stories.')),
      );
      return;
    }
    final recipientId = widget.userId.trim();
    if (recipientId.isEmpty || recipientId == me.uid) return;

// Capture exactly the story being viewed before navigating.
    final selectedStory = _items[_current];
    final storyReply = <String, dynamic>{
      'type': 'story',
      'storyId': selectedStory.storyId,
      'senderName': widget.userName,
      'message': selectedStory.text.trim().isNotEmpty
          ? selectedStory.text.trim()
          : (selectedStory.type == 'video' ? 'Video story' :
      selectedStory.type == 'image' ? 'Photo story' : 'Story'),
      'mediaUrl': selectedStory.url,
      'mediaType': selectedStory.type,
    };

// Stop story playback while the user is composing a chat reply.
    final wasPaused = _paused;
    setState(() => _isOpeningChat = true);
    _paused = true;
    await _videoController?.pause();

    try {
      final db = FirebaseFirestore.instance;
      final recipientDoc = await db.collection('users').doc(recipientId).get();
      final profile = recipientDoc.data() ?? <String, dynamic>{};
      final chats = await db.collection('chats')
          .where('users', arrayContains: me.uid).get();

      String? chatId;
      for (final chat in chats.docs) {
        final users = List<String>.from(chat.data()['users'] ?? const []);
        if (users.length == 2 && users.contains(recipientId)) {
          chatId = chat.id;
          break;
        }
      }
      if (chatId == null) {
        final users = [me.uid, recipientId]..sort();
        final chat = await db.collection('chats').add({
          'users': users,
          'lastMessage': '',
          'lastMessageTime': FieldValue.serverTimestamp(),
        });
        chatId = chat.id;
      }

      if (!mounted) return;
      final name = (profile['username'] ?? profile['fullName'] ??
          profile['userName'] ?? widget.userName).toString();
      final photo = (profile['profilePic'] ?? '').toString();
      final handle = (profile['handle'] ?? '').toString().replaceFirst(RegExp(r'^@'), '');
// Store the author's public username with this exact story reply.
      storyReply['senderHandle'] = handle.isNotEmpty ? '@$handle' :
      (widget.userName.trim().startsWith('@') ? widget.userName.trim() :
      '@${widget.userName.trim()}');
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => UserChatScreen(
          chatId: chatId!,
          recipientId: recipientId,
          recipientName: name,
          recipientPhoto: photo,
          recipientHandle: handle.isEmpty ? null : '@$handle',
          initialStoryReply: storyReply,
        ),
      ));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open chat: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isOpeningChat = false;
          _paused = wasPaused;
        });
        if (!wasPaused) _videoController?.play();
      }
    }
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
    ++_generation;
    final controller = _videoController;
    _videoController = null;
    if (controller != null) controller.dispose();
    final preloaded = _preloadedVideo;
    _preloadedVideo = null;
    if (preloaded != null) preloaded.dispose();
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
// Keep media inside the physical display safe area. Text stories
// already manage their own safe-area padding.
            Positioned.fill(
              child: _items[_current].type == 'text'
                  ? _buildStoryContent()
                  : SafeArea(child: ClipRect(child: _buildStoryContent())),
            ),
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
// An attributed, visible in-app repost instead of a raw media URL.
            _buildSharedStoryAttribution(),
            _buildFloatingTextOverlays(),
            Positioned(
// Keep story controls below the iPhone status bar / Dynamic Island.
              top: MediaQuery.of(context).padding.top + 10,
              left: 12,
              right: 2,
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
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
// Keep the author's details on the left. The action buttons
// remain grouped and pinned against the right edge.
                      Expanded(
                        child: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                          future: _profileFuture,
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
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '@$handle',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: ThemeProvider.peach,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      FutureBuilder<DateTime?>(
                                        future: _storyTime(_items[_current]),
                                        builder: (context, timeSnapshot) {
                                          final published = timeSnapshot.data;
                                          if (published == null) {
                                            return const SizedBox.shrink();
                                          }
                                          return Text(
                                            _formatPublishedAt(published),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white70,
                                              fontSize: 11,
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (_isOwnStory)
                        IconButton(
                          tooltip: 'Add story',
                          icon: const Icon(Icons.add_circle, color: Colors.white),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 36, minHeight: 44),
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
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 36, minHeight: 44),
                          onPressed: _isDeleting ? null : _deleteStory,
                        ),
                      IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.close, color: Colors.white),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 36, minHeight: 44),
                        onPressed: _isDeleting ? null : _closeViewer,
                      ),
                    ],
                  ),
                ],
              ),
            ),
// Like the specific story currently on screen. Keep this above the
// caption and safe-area bottom inset; the button handles its own taps.
            if (!_isOwnStory)
              Positioned(
                right: 16,
                bottom: MediaQuery.of(context).padding.bottom + 104,
                child: IconButton(
                  tooltip: 'Reply to story',
                  onPressed: _isOpeningChat || _isDeleting ? null : _replyToStory,
                  icon: _isOpeningChat
                      ? const SizedBox(
                    height: 22,
                    width: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                      : const Icon(Icons.chat_bubble_outline_rounded,
                      color: Colors.white, size: 27),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black45,
                  ),
                ),
              ),
            if (_items[_current].storyId.trim().isNotEmpty)
              Positioned(
                right: _isOwnStory ? 16 : 72,
                bottom: MediaQuery.of(context).padding.bottom + 104,
                child: StoryLikeButton(
                  key: ValueKey('story-like-${_items[_current].storyId}'),
                  storyId: _items[_current].storyId,
                ),
              ),
            if (_items[_current].type != 'text' &&
                _items[_current].text.trim().isNotEmpty)
              _buildCollapsibleCaption(_items[_current].text),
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

// Keep media captions compact so they never cover the whole Lifeline.
// Expanded captions can scroll without accidentally changing stories.
  Widget _buildCollapsibleCaption(String caption) {
    final bottom = MediaQuery.of(context).padding.bottom + 24;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.42;
    final requiresExpansion = caption.length > 75 || caption.contains('\n');

    return Positioned(
      left: 16,
      right: 16,
      bottom: bottom,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.65),
            borderRadius: BorderRadius.circular(15),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                child: _captionExpanded
                    ? SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Text(
                    caption,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      height: 1.4,
                    ),
                  ),
                )
                    : Text(
                  caption,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    height: 1.4,
                  ),
                ),
              ),
              if (requiresExpansion)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () {
                      final expand = !_captionExpanded;
                      setState(() => _captionExpanded = expand);
                      if (expand) {
                        _videoController?.pause();
                      } else if (!_paused && !_isOpeningChat) {
                        _videoController?.play();
                      }
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: ThemeProvider.peach,
                      padding: const EdgeInsets.only(top: 4, right: 12),
                      minimumSize: const Size(48, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      _captionExpanded ? 'Less' : 'More',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
            ],
          ),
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

  Widget _buildSharedStoryAttribution() {
    if (_items.isEmpty) return const SizedBox.shrink();
    final item = _items[_current];
    if (item.storyId.trim().isEmpty) return const SizedBox.shrink();
    return Positioned(
      left: 18,
      right: 80,
      bottom: MediaQuery.of(context).padding.bottom + 112,
      child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _storyStream(item.storyId),
        builder: (context, snapshot) {
          final raw = snapshot.data?.data()?['sharedPost'];
          if (raw is! Map) return const SizedBox.shrink();
          final shared = Map<String, dynamic>.from(raw);
          final handle = (shared['handle'] ?? '').toString().trim().replaceFirst(RegExp(r'^@+'), '');
          final kind = (shared['kind'] ?? '').toString();
          return IgnorePointer(child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.55),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: Colors.white24),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(kind == 'video' ? Icons.play_circle_outline_rounded :
                kind == 'quote' ? Icons.format_quote_rounded : Icons.image_outlined,
                    size: 16, color: ThemeProvider.peach),
                const SizedBox(width: 7),
                Flexible(child: Text(handle.isEmpty ? 'Shared on We Pree' : 'Shared from @$handle',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700))),
              ]),
            ),
          ));
        },
      ),
    );
  }

  Widget _buildColoredTextStory(_MediaItem item, int? colorValue, {bool isSharedQuote = false}) {
    final background = Color(colorValue ?? 0xFF000000);
// Make text readable even if a future color palette includes light colors.
    final foreground = background.computeLuminance() > 0.55
        ? Colors.black87
        : Colors.white;

    return SizedBox.expand(
      child: ColoredBox(
        color: background,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(30, 90, 30, 110),
            child: Center(
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (isSharedQuote) ...[
                    Icon(Icons.format_quote_rounded, color: foreground.withOpacity(.80), size: 48),
                    const SizedBox(height: 18),
                  ],
                  Text(item.text, textAlign: TextAlign.center,
                      style: TextStyle(color: foreground, fontSize: item.text.length > 180 ? 22 : 28,
                          fontWeight: FontWeight.w700, height: 1.35)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStoryContent() {
    final item = _items[_current];

    if (item.type == 'image') {
      final displayedIndex = _current;
      return SizedBox.expand(child: Image.network(
        item.url,
        key: ValueKey(item.url),
        fit: BoxFit.contain,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _imageDisplayed(displayedIndex));
          }
          return child;
        },
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return const Center(child: CircularProgressIndicator(color: Colors.white));
        },
        errorBuilder: (context, error, stackTrace) => const Center(
          child: Text('Failed to load image', style: TextStyle(color: Colors.red)),
        ),
      ));
    }

    if (item.type == 'video') {
      final controller = _videoController;
      if (controller != null && controller.value.isInitialized &&
          !controller.value.size.isEmpty) {
        return SizedBox.expand(child: FittedBox(
          fit: BoxFit.contain,
          alignment: Alignment.center,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: controller.value.size.width,
            height: controller.value.size.height,
            child: VideoPlayer(controller),
          ),
        ));
      }
      return const Center(child: CircularProgressIndicator(color: Colors.white));
    }

    if (item.type == 'text') {
// A viewer opened from an older home screen may not have been passed
// the color. Read the story document itself so its saved color appears.
      if (item.storyId.isEmpty) {
        return _buildColoredTextStory(item, item.backgroundColor);
      }
      return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _storyStream(item.storyId),
        builder: (context, snapshot) {
          final stored = snapshot.data?.data()?['backgroundColor'];
          final color = stored is int ? stored : item.backgroundColor;
          final rawShared = snapshot.data?.data()?['sharedPost'];
          final shared = rawShared is Map ? Map<String, dynamic>.from(rawShared) : <String, dynamic>{};
          final fallbackQuote = (shared['text'] ?? shared['caption'] ?? '').toString().trim();
          final displayItem = item.text.trim().isNotEmpty
              ? item
              : _MediaItem(url: item.url, type: item.type, text: fallbackQuote,
              mediaIndex: item.mediaIndex, storyId: item.storyId,
              publishedAt: item.publishedAt, backgroundColor: color);
          return _buildColoredTextStory(displayItem, color,
              isSharedQuote: shared['kind'] == 'quote');
        },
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
  final DateTime? publishedAt;
  final int? backgroundColor;

  const _MediaItem({
    required this.url,
    required this.type,
    required this.text,
    required this.mediaIndex,
    required this.storyId,
    this.publishedAt,
    this.backgroundColor,
  });
}
