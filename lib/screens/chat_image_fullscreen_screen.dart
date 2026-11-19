import 'package:flutter/material.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';

/// Inline photo bubble shared by user and group chats.
/// Long-press events still reach the surrounding message GestureDetector.
class ChatMessageImage extends StatelessWidget {
  final String imageUrl;
  const ChatMessageImage({super.key, required this.imageUrl});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: dark ? const Color(0xFF242424) : Colors.black.withOpacity(.04),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ChatImageFullScreenScreen(imageUrl: imageUrl),
          ),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 270, maxHeight: 330),
          child: Image.network(
            imageUrl,
            fit: BoxFit.contain,
            loadingBuilder: (context, image, progress) => progress == null
                ? image
                : const SizedBox(
              width: 200,
              height: 180,
              child: Center(child: CircularProgressIndicator(
                color: ThemeProvider.peach,
              )),
            ),
            errorBuilder: (_, __, ___) => const SizedBox(
              width: 180,
              height: 120,
              child: Center(child: Icon(Icons.broken_image_outlined)),
            ),
          ),
        ),
      ),
    );
  }
}

class ChatImageFullScreenScreen extends StatefulWidget {
  final String imageUrl;
  const ChatImageFullScreenScreen({
    super.key,
    required this.imageUrl,
  });

  @override
  State<ChatImageFullScreenScreen> createState() =>
      _ChatImageFullScreenScreenState();
}

class _ChatImageFullScreenScreenState extends State<ChatImageFullScreenScreen> {
  final TransformationController _transform = TransformationController();

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                transformationController: _transform,
                minScale: 1,
                maxScale: 5,
                child: Center(
                  child: Image.network(
                    widget.imageUrl,
                    fit: BoxFit.contain,
                    loadingBuilder: (context, image, progress) => progress == null
                        ? image
                        : const Center(child: CircularProgressIndicator(
                      color: ThemeProvider.peach,
                    )),
                    errorBuilder: (_, __, ___) => const Center(
                      child: Text('Could not load this image',
                          style: TextStyle(color: Colors.white70)),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              left: 12,
              child: Material(
                shape: const CircleBorder(),
                color: Colors.black54,
                child: IconButton(
                  tooltip: 'Back to chat',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back_rounded,
                      color: Colors.white),
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 12,
              child: Material(
                shape: const CircleBorder(),
                color: Colors.black54,

              ),
            ),
          ],
        ),
      ),
    );
  }
}
