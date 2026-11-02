import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/services/storyservice.dart';

/// Place StoryLikeButton(storyId: story.id) inside your StoryViewer overlay.
class StoryLikeButton extends StatefulWidget {
  final String storyId;
  const StoryLikeButton({super.key, required this.storyId});

  @override
  State<StoryLikeButton> createState() => _StoryLikeButtonState();
}

class _StoryLikeButtonState extends State<StoryLikeButton> {
  final StoryService _service = StoryService();
  bool _busy = false;

  Future<void> _toggle() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _service.toggleStoryLike(widget.storyId);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Could not update story like: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return StreamBuilder<List<String>>(
      stream: _service.watchStoryLikes(widget.storyId),
      builder: (context, snapshot) {
        final likes = snapshot.data ?? const <String>[];
        final liked = uid != null && likes.contains(uid);
        return Material(
          color: Colors.black.withOpacity(0.4),
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: uid == null || _busy ? null : _toggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(liked ? Icons.favorite : Icons.favorite_border,
                      color: liked ? Colors.redAccent : Colors.white, size: 23),
                  const SizedBox(width: 6),
                  Text('${likes.length}',
                      style: const TextStyle(color: Colors.white,
                          fontSize: 13, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
