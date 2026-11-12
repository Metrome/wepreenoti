import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

/// Renders a snapshot of the shared content inside a chat bubble.
/// Media URLs are used as image/video sources, never displayed as links.
class SharedPostCard extends StatelessWidget {
  final Map<String, dynamic> post;
  const SharedPostCard({super.key, required this.post});

  @override
  Widget build(BuildContext context) {
    final kind = (post['kind'] ?? '').toString();
    final caption = (post['caption'] ?? '').toString().trim();
    final quote = (post['text'] ?? '').toString().trim();
    final handle = (post['handle'] ?? '').toString().trim();
    final media = (post['mediaUrls'] is List)
        ? (post['mediaUrls'] as List).map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : <String>[];
    final isVideo = kind == 'video';
    return Container(
      constraints: const BoxConstraints(maxWidth: 265),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: Colors.black.withOpacity(0.10), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Icon(kind == 'quote' ? Icons.format_quote : isVideo ? Icons.play_circle_outline : Icons.image_outlined, size: 16),
          const SizedBox(width: 5),
          const Text('Shared post', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
        ]),
        if (handle.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(handle.startsWith('@') ? handle : '@$handle', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
        if (media.isNotEmpty) ...[
          const SizedBox(height: 7),
          SizedBox(height: 190, child: PageView.builder(
            itemCount: media.length,
            itemBuilder: (context, i) => ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: isVideo
                  ? Material(color: Colors.black87, child: InkWell(
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _SharedVideoPlayer(url: media[i]))),
                  child: const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.play_circle_fill, color: Colors.white, size: 52), SizedBox(height: 8), Text('Play Loop', style: TextStyle(color: Colors.white))]))))
                  : Image.network(media[i], fit: BoxFit.cover, width: double.infinity,
                  errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined))),
            ),
          )),
          if (media.length > 1) Padding(padding: const EdgeInsets.only(top: 3), child: Text('${media.length} images · swipe to view', style: const TextStyle(fontSize: 10))),
        ],
        if (quote.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(quote, maxLines: 12, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kind == 'quote' ? 17 : 13, fontWeight: kind == 'quote' ? FontWeight.w600 : FontWeight.normal))),
        if (caption.isNotEmpty && caption != quote) Padding(padding: const EdgeInsets.only(top: 6), child: Text(caption, maxLines: 6, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
      ]),
    );
  }
}

class _SharedVideoPlayer extends StatefulWidget {
  final String url;
  const _SharedVideoPlayer({required this.url});
  @override
  State<_SharedVideoPlayer> createState() => _SharedVideoPlayerState();
}

class _SharedVideoPlayerState extends State<_SharedVideoPlayer> {
  late final VideoPlayerController _controller;
  late final Future<void> _ready;
  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _ready = _controller.initialize().then((_) => _controller.play());
  }
  @override
  void dispose() { _controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
    body: FutureBuilder<void>(future: _ready, builder: (context, snap) => snap.hasError
        ? const Center(child: Text('Unable to play video', style: TextStyle(color: Colors.white)))
        : snap.connectionState != ConnectionState.done
        ? const Center(child: CircularProgressIndicator())
        : Center(child: GestureDetector(
        onTap: () => setState(() { _controller.value.isPlaying ? _controller.pause() : _controller.play(); }),
        child: AspectRatio(aspectRatio: _controller.value.aspectRatio, child: VideoPlayer(_controller))))),
  );
}
