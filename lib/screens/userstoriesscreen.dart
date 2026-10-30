
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'package:wepree_beta_3/services/storyservice.dart';
import 'package:wepree_beta_3/widgets/storyviewer.dart';

class UserStoriesScreen extends StatefulWidget {
  const UserStoriesScreen({super.key});

  @override
  State<UserStoriesScreen> createState() =>
      _UserStoriesScreenState();
}

class _UserStoriesScreenState extends State<UserStoriesScreen> {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore =
      FirebaseFirestore.instance;
  final StoryService _storyService = StoryService();

  List<Map<String, dynamic>> _stories = [];

  bool _isLoading = true;
  String? _errorMessage;

  static const Color _peach = Color(0xFFFFB199);

  @override
  void initState() {
    super.initState();
    _fetchUserStories();
  }

  // Fetch stories belonging to the currently signed-in user.
  Future<void> _fetchUserStories() async {
    final User? user = _auth.currentUser;

    if (user == null) {
      if (!mounted) return;

      setState(() {
        _stories = [];
        _isLoading = false;
        _errorMessage =
        'Please sign in to view your stories.';
      });
      return;
    }

    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final snapshot = await _firestore
          .collection('stories')
          .where('uid', isEqualTo: user.uid)
          .get();

      final fetchedStories = snapshot.docs.map((doc) {
        // Always use the actual Firestore document ID.
        // Put it AFTER doc.data() so a stored "id" field
        // cannot accidentally overwrite the real ID.
        return <String, dynamic>{
          ...doc.data(),
          'id': doc.id,
        };
      }).toList();

      // Sort newest first without requiring a composite index.
      fetchedStories.sort((a, b) {
        final timestampA = a['timestamp'];
        final timestampB = b['timestamp'];

        final dateA = timestampA is Timestamp
            ? timestampA.toDate()
            : DateTime.fromMillisecondsSinceEpoch(0);

        final dateB = timestampB is Timestamp
            ? timestampB.toDate()
            : DateTime.fromMillisecondsSinceEpoch(0);

        return dateB.compareTo(dateA);
      });

      if (!mounted) return;

      setState(() {
        _stories = fetchedStories;
        _isLoading = false;
        _errorMessage = null;
      });
    } catch (e, stackTrace) {
      debugPrint('Error fetching user stories: $e');
      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) return;

      setState(() {
        _isLoading = false;
        _errorMessage =
        'Could not load your stories. Please try again.';
      });
    }
  }

  List<String> _readStringList(dynamic value) {
    if (value is! List) return <String>[];
    return value.whereType<String>().toList();
  }

  // A story now uses at most one image or video.
  List<String> _readSingleMediaList(dynamic value) {
    return _readStringList(value).take(1).toList();
  }

  DateTime? _readTimestamp(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    return null;
  }

  String _formatDate(dynamic value) {
    final date = _readTimestamp(value);

    if (date == null) return 'Date unavailable';

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final storyDate =
    DateTime(date.year, date.month, date.day);

    if (storyDate == today) {
      final hour =
      date.hour % 12 == 0 ? '12' : '${date.hour % 12}';
      final minute = date.minute.toString().padLeft(2, '0');
      final period = date.hour >= 12 ? 'PM' : 'AM';

      return 'Today at $hour:$minute $period';
    }

    if (storyDate ==
        today.subtract(const Duration(days: 1))) {
      return 'Yesterday';
    }

    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/'
        '${date.year}';
  }

  String _storyTitle(Map<String, dynamic> story) {
    final title = (story['title'] as String? ?? '').trim();
    final text = (story['text'] as String? ?? '').trim();

    final captions =
    _readStringList(story['mediaCaptions']);

    if (title.isNotEmpty) return title;

    // Prefer the media caption for a media story.
    if (captions.isNotEmpty &&
        captions.first.trim().isNotEmpty) {
      return captions.first.trim();
    }

    if (text.isNotEmpty) return text;

    final mediaUrls =
    _readSingleMediaList(story['mediaUrls']);

    if (mediaUrls.isEmpty) return 'Text story';

    return _isVideo(story) ? 'Video story' : 'Photo story';
  }

  bool _isVideo(Map<String, dynamic> story) {
    final mediaTypes =
    _readSingleMediaList(story['mediaTypes']);

    return mediaTypes.isNotEmpty &&
        mediaTypes.first.toLowerCase() == 'video';
  }

  // Open StoryViewer with the single media item and its caption.
  Future<void> _openStory(
      Map<String, dynamic> story,
      ) async {
    final user = _auth.currentUser;

    if (user == null) return;

    final mediaUrls =
    _readSingleMediaList(story['mediaUrls']);
    final mediaTypes =
    _readSingleMediaList(story['mediaTypes']);

    final storedCaptions =
    _readStringList(story['mediaCaptions']);

    final text = story['text'] as String? ?? '';

    // Ensure we pass a caption slot for the selected media.
    final mediaCaptions = mediaUrls.isEmpty
        ? <String>[]
        : <String>[
      storedCaptions.isNotEmpty
          ? storedCaptions.first
          : text,
    ];

    final userName =
        story['userName'] as String? ?? 'You';

    // The ID must be the Firestore document ID.
    final storyId = (story['id'] as String? ?? '').trim();

    if (storyId.isEmpty) {
      _showMessage(
        'Cannot open story: its Firestore ID is missing.',
      );
      return;
    }

    final hasText = text.trim().isNotEmpty ||
        mediaCaptions.any(
              (caption) => caption.trim().isNotEmpty,
        );

    if (mediaUrls.isEmpty && !hasText) {
      _showMessage('This story has no viewable content.');
      return;
    }

    final deleted = await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => StoryViewer(
          storyId: storyId,
          userId: user.uid,
          userName: userName,
          mediaUrls: mediaUrls,
          mediaTypes: mediaTypes,
          text: text,
          mediaCaptions: mediaCaptions,
        ),
      ),
    );

    if (!mounted) return;

    if (deleted == true) {
      await _fetchUserStories();
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  // Confirm deletion, then pass the Firestore document ID.
  Future<void> _confirmDeleteStory(
      String storyId,
      String displayTitle,
      ) async {
    final id = storyId.trim();

    if (id.isEmpty) {
      _showMessage(
        'Cannot delete story: its Firestore ID is missing.',
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete story?'),
          content: Text(
            'Are you sure you want to delete "$displayTitle"? '
                'This action cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Colors.red,
              ),
              onPressed: () =>
                  Navigator.pop(dialogContext, true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    try {
      // StoryService validates ownership and deletes by doc ID.
      await _storyService.deleteStory(id);

      if (!mounted) return;

      setState(() {
        _stories.removeWhere(
              (story) => story['id'] == id,
        );
      });

      _showMessage('Story deleted successfully.');
    } catch (e, stackTrace) {
      debugPrint('Error deleting story $id: $e');
      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) return;

      _showMessage(
        'Could not delete story: '
            '${e.toString().replaceFirst('Exception: ', '')}',
      );
    }
  }

  Widget _buildThumbnail(
      Map<String, dynamic> story,
      ) {
    final mediaUrls =
    _readSingleMediaList(story['mediaUrls']);

    if (mediaUrls.isEmpty) {
      return _buildPlaceholder(Icons.text_fields);
    }

    if (_isVideo(story)) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Container(
            color: Colors.black12,
            child: const Icon(
              Icons.play_circle_outline,
              size: 38,
              color: Colors.white,
            ),
          ),
          Positioned(
            bottom: 5,
            right: 5,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Icon(
                Icons.videocam,
                color: Colors.white,
                size: 16,
              ),
            ),
          ),
        ],
      );
    }

    return Image.network(
      mediaUrls.first,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) {
        return _buildPlaceholder(
          Icons.broken_image_outlined,
        );
      },
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;

        return Container(
          color: Colors.black12,
          alignment: Alignment.center,
          child: const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
            ),
          ),
        );
      },
    );
  }

  Widget _buildPlaceholder(IconData icon) {
    return Container(
      color: _peach.withValues(alpha: 0.25),
      child: Icon(
        icon,
        size: 34,
        color: Colors.black54,
      ),
    );
  }

  Widget _buildStoryCard(
      Map<String, dynamic> story,
      ) {
    final storyId =
    (story['id'] as String? ?? '').trim();
    final title = _storyTitle(story);
    final date = _formatDate(story['timestamp']);

    final mediaUrls =
    _readSingleMediaList(story['mediaUrls']);

    final isVideo = _isVideo(story);
    final isTextOnly = mediaUrls.isEmpty;

    return Card(
      margin: const EdgeInsets.symmetric(
        horizontal: 12,
        vertical: 6,
      ),
      clipBehavior: Clip.antiAlias,
      elevation: 1.5,
      child: InkWell(
        onTap: () => _openStory(story),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 76,
                  height: 94,
                  child: _buildThumbnail(story),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      date,
                      style: TextStyle(
                        color: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.color
                            ?.withValues(alpha: 0.7),
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          isVideo
                              ? Icons.videocam_outlined
                              : isTextOnly
                              ? Icons.text_fields
                              : Icons.photo_outlined,
                          size: 16,
                          color: _peach,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          isVideo
                              ? 'Video'
                              : isTextOnly
                              ? 'Text'
                              : 'Photo',
                          style: const TextStyle(
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Delete story',
                onPressed: storyId.isEmpty
                    ? null
                    : () => _confirmDeleteStory(
                  storyId,
                  title,
                ),
                icon: const Icon(
                  Icons.delete_outline,
                  color: Colors.redAccent,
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
    final theme = Theme.of(context);

    return SafeArea(
      top: true,
      bottom: false,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('My Stories'),
          backgroundColor: _peach,
          foregroundColor: Colors.black,
          elevation: 0,
          actions: [
            IconButton(
              tooltip: 'Refresh stories',
              onPressed:
              _isLoading ? null : _fetchUserStories,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: _isLoading
            ? const Center(
          child: CircularProgressIndicator(
            color: _peach,
          ),
        )
            : _errorMessage != null
            ? Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline,
                  size: 48,
                  color: Colors.redAccent,
                ),
                const SizedBox(height: 12),
                Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: _fetchUserStories,
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        )
            : _stories.isEmpty
            ? Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.auto_stories_outlined,
                  size: 64,
                  color: theme
                      .colorScheme.onSurface
                      .withValues(alpha: 0.4),
                ),
                const SizedBox(height: 16),
                const Text(
                  'No stories yet',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Stories you have posted will appear here.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        )
            : RefreshIndicator(
          color: _peach,
          onRefresh: _fetchUserStories,
          child: ListView.builder(
            physics:
            const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(
              vertical: 8,
            ),
            itemCount: _stories.length,
            itemBuilder: (context, index) {
              return _buildStoryCard(
                _stories[index],
              );
            },
          ),
        ),
      ),
    );
  }
}
