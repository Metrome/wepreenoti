import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';

import 'package:wepree_beta_3/widgets/postfullscreen.dart';

/// Chat preview of a shared Post, Loop, or Quote.
class SharedPostCard extends StatelessWidget {
  final Map<String, dynamic> post;

  const SharedPostCard({super.key, required this.post});

  static const Color peach = ThemeProvider.peach;
  static const Color sage = ThemeProvider.greenSage;

  String get _kind =>
      (post['kind'] ?? post['type'] ?? '').toString().trim().toLowerCase();

  bool get _isLoop =>
      ['loop', 'loops', 'video'].contains(_kind) || _collection == 'loops';

  bool get _isQuote =>
      ['quote', 'quotes'].contains(_kind) || _collection == 'quotes';

  String get _title => _isLoop
      ? 'Loop'
      : _isQuote
          ? 'Quote'
          : 'Post';

  String get _handle =>
      (post['handle'] ?? post['userHandle'] ?? post['senderHandle'] ?? '')
          .toString()
          .trim();

  String get _caption =>
      (post['caption'] ?? post['description'] ?? '').toString().trim();

  String get _quote => (post['text'] ?? post['quote'] ?? '').toString().trim();

  String get _postId {
    final nested = post['originalPost'];
    final candidates = <dynamic>[
      post['postId'],
      post['originalPostId'],
      post['documentId'],
      post['postDocId'],
      post['id'],
      if (nested is Map) nested['postId'],
      if (nested is Map) nested['id'],
    ];
    for (final value in candidates) {
      final id = (value ?? '').toString().trim();
      if (id.isNotEmpty && id != '.' && id != '..' && !id.contains('/')) {
        return id;
      }
    }
    final path = (post['postPath'] ?? post['originalPostPath'] ?? '')
        .toString()
        .trim()
        .split('/');
    return path.length == 2 && ['posts', 'loops', 'quotes'].contains(path[0])
        ? path[1]
        : '';
  }

  String get _collection {
    final path = (post['postPath'] ?? post['originalPostPath'] ?? '')
        .toString()
        .trim()
        .split('/');
    if (path.length == 2 && ['posts', 'loops', 'quotes'].contains(path[0])) {
      return path[0];
    }
    final nested = post['originalPost'];
    final value = (post['collection'] ??
            post['postCollection'] ??
            (nested is Map ? nested['collection'] : null) ??
            '')
        .toString()
        .trim()
        .toLowerCase();
    if (['posts', 'loops', 'quotes'].contains(value)) return value;
    if (['loop', 'loops', 'video'].contains(_kind)) return 'loops';
    if (['quote', 'quotes'].contains(_kind)) return 'quotes';
    return 'posts';
  }

  /// Opens the live original using the same fullscreen feed as HomeScreen.
  /// Old shares may have a missing or incorrect collection, so try the
  /// saved collection first and then the other supported collections.
  Future<void> _openOriginalPost(BuildContext context) async {
    final id = _postId;
    if (id.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Original post ID is unavailable.')),
      );
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final collections = <String>{
      _collection,
      'posts',
      'loops',
      'quotes',
    };
    Object? accessError;
    bool checkedAny = false;

    for (final collection in collections) {
      try {
// This returns QueryDocumentSnapshot, required by PostFullScreen.
        final result = await FirebaseFirestore.instance
            .collection(collection)
            .where(FieldPath.documentId, isEqualTo: id)
            .limit(1)
            .get();
        checkedAny = true;
        if (result.docs.isEmpty) continue;
        if (!context.mounted) return;

        final PostType type;
        switch (collection) {
          case 'loops':
            type = PostType.loop;
            break;
          case 'quotes':
            type = PostType.quote;
            break;
          default:
            type = PostType.image;
        }

        await navigator.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => PostFullScreen(
              type: type,
              initialIndex: 0,
              posts: result.docs,
              collectionPath: collection,
            ),
          ),
        );
        return;
      } on FirebaseException catch (error) {
// One collection may have different read rules; still try the rest.
        accessError ??= error;
        debugPrint('Shared original lookup ($collection) failed: $error');
      } catch (error) {
        accessError ??= error;
        debugPrint('Shared original lookup ($collection) failed: $error');
      }
    }

    if (!context.mounted) return;
    messenger.showSnackBar(SnackBar(
      content: Text(
        accessError != null
            ? 'Could not access the original post. Check your connection or permissions.'
            : checkedAny
                ? 'The original post could not be found.'
                : 'Unable to check the original post.',
      ),
    ));
  }

  void _openPreview(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final colors = theme.colorScheme;
        final dark = theme.brightness == Brightness.dark;
        return Dialog(
          backgroundColor: dark ? const Color(0xFF171717) : Colors.white,
          surfaceTintColor: Colors.transparent,
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
            side: BorderSide(color: dark ? Colors.white12 : Colors.black12),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 440,
              maxHeight: MediaQuery.sizeOf(dialogContext).height * .84,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 6, 4),
                  child: Row(children: [
                    Icon(
                        _isLoop
                            ? Icons.play_circle_outline_rounded
                            : _isQuote
                                ? Icons.format_quote_rounded
                                : Icons.image_outlined,
                        color: peach),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text('Shared $_title',
                            style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: dark ? Colors.white : Colors.black))),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(dialogContext).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ]),
                ),
                Flexible(
                    child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_handle.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                              _handle.startsWith('@') ? _handle : '@$_handle',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                  color: dark ? peach : Colors.blue,
                                  fontWeight: FontWeight.w800)),
                        ),
                      SharedPostMedia(post: post, height: 250),
                      if (_caption.isNotEmpty && _caption != _quote)
                        Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(_caption,
                                style: theme.textTheme.bodyMedium)),
                      const SizedBox(height: 8),
                    ],
                  ),
                )),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: peach,
                        foregroundColor: const Color(0xFF171717),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: _postId.isEmpty
                          ? null
                          : () {
                              Navigator.of(dialogContext).pop();
                              _openOriginalPost(context);
                            },
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: const Text('View Original Post'),
                    ),
                  ),
                ),
                if (_postId.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Text(
                        'Original post ID was not saved with this share.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant)),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    return Material(
      color: dark ? const Color(0xFF171717) : Colors.white,
      borderRadius: BorderRadius.circular(15),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openPreview(context),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 275),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
                color: dark
                    ? Colors.white.withOpacity(.08)
                    : Colors.black.withOpacity(.055)),
          ),
          padding: const EdgeInsets.all(10),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 57,
              height: 57,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: dark
                    ? Colors.white.withOpacity(.08)
                    : peach.withOpacity(.22),
              ),
              clipBehavior: Clip.antiAlias,
              child: _isLoop
                  ? const Icon(Icons.play_circle_fill_rounded,
                      color: peach, size: 31)
                  : _isQuote
                      ? const Icon(Icons.format_quote_rounded,
                          color: peach, size: 29)
                      : _thumbnail(post),
            ),
            const SizedBox(width: 10),
            Flexible(
                child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Shared $_title',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                        color: colors.onSurface, fontWeight: FontWeight.w800)),
                if (_handle.isNotEmpty)
                  Text(
                    _handle.startsWith('@') ? _handle : '@$_handle',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: ThemeProvider.peach),
                  ),
                Text('Tap to preview',
                    maxLines: 1,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: colors.onSurfaceVariant)),
              ],
            )),
            Icon(Icons.chevron_right_rounded,
                color: colors.onSurfaceVariant, size: 19),
          ]),
        ),
      ),
    );
  }

  Widget _thumbnail(Map<String, dynamic> data) {
    final urls = SharedPostMedia.urls(data);
    if (urls.isEmpty) return const Icon(Icons.image_outlined, color: peach);
    return Image.network(urls.first,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) =>
            const Icon(Icons.broken_image_outlined, color: sage));
  }
}

class SharedPostMedia extends StatelessWidget {
  final Map<String, dynamic> post;
  final double height;

  const SharedPostMedia({super.key, required this.post, this.height = 300});

  static List<String> urls(Map<String, dynamic> post) {
    for (final field in ['mediaUrls', 'imageUrls', 'images']) {
      final value = post[field];
      if (value is List) {
        final list = value
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (list.isNotEmpty) return list;
      }
    }
    final single =
        (post['videoUrl'] ?? post['imageUrl'] ?? post['mediaUrl'] ?? '')
            .toString()
            .trim();
    return single.isEmpty ? [] : [single];
  }

  @override
  Widget build(BuildContext context) {
    final kind = (post['kind'] ?? post['type'] ?? '').toString().toLowerCase();
    final collection = (post['collection'] ?? post['postCollection'] ?? '')
        .toString()
        .toLowerCase();
    final video =
        ['loop', 'loops', 'video'].contains(kind) || collection == 'loops';
    final quote = ['quote', 'quotes'].contains(kind) || collection == 'quotes';
    final media = urls(post);
    final theme = Theme.of(context);
    if (quote || media.isEmpty) {
      final quoteText = (post['text'] ??
              post['quote'] ??
              post['description'] ??
              post['caption'] ??
              '')
          .toString();
      return Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 125),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: theme.brightness == Brightness.dark
              ? const Color(0xFF242424)
              : ThemeProvider.peach.withOpacity(.20),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
              color: theme.brightness == Brightness.dark
                  ? Colors.white12
                  : ThemeProvider.peach.withOpacity(.5)),
        ),
        child: Center(
            child: Text(
          quoteText.isEmpty ? 'Preview unavailable' : '“$quoteText”',
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
              fontStyle: quote ? FontStyle.italic : FontStyle.normal,
              color: theme.brightness == Brightness.dark
                  ? Colors.white
                  : Colors.black87),
        )),
      );
    }
    return SizedBox(
      height: height,
      width: double.infinity,
      child: PageView.builder(
        itemCount: media.length,
        itemBuilder: (context, index) => ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: video
              ? _InlineVideo(url: media[index])
              : Image.network(media[index],
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) =>
                      const Center(child: Icon(Icons.broken_image_outlined))),
        ),
      ),
    );
  }
}

class _InlineVideo extends StatefulWidget {
  final String url;

  const _InlineVideo({required this.url});

  @override
  State<_InlineVideo> createState() => _InlineVideoState();
}

class _InlineVideoState extends State<_InlineVideo> {
  VideoPlayerController? _controller;
  Future<void>? _ready;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    final uri = Uri.tryParse(widget.url);
    if (uri == null || !['https', 'http'].contains(uri.scheme)) {
      _ready = Future<void>.error(FormatException('Invalid video URL'));
      return;
    }
    final controller = VideoPlayerController.networkUrl(uri);
    _controller = controller;
    _ready = controller.initialize();
  }

  @override
  void didUpdateWidget(covariant _InlineVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      final old = _controller;
      _controller = null;
      _ready = null;
      old?.dispose();
      _start();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _ready,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const ColoredBox(
              color: Colors.black,
              child: Center(
                  child: Text('Unable to play Loop',
                      style: TextStyle(color: Colors.white))));
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const ColoredBox(
              color: Colors.black,
              child: Center(child: CircularProgressIndicator()));
        }
        final controller = _controller;
        if (controller == null || !controller.value.isInitialized) {
          return const Center(child: Icon(Icons.videocam_off_outlined));
        }
        return AnimatedBuilder(
          animation: controller,
          builder: (_, __) => ColoredBox(
            color: Colors.black,
            child: Stack(alignment: Alignment.center, children: [
              Center(
                  child: AspectRatio(
                aspectRatio: controller.value.aspectRatio,
                child: VideoPlayer(controller),
              )),
              IconButton.filledTonal(
                iconSize: 34,
                onPressed: () => controller.value.isPlaying
                    ? controller.pause()
                    : controller.play(),
                icon: Icon(controller.value.isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded),
              ),
            ]),
          ),
        );
      },
    );
  }
}
