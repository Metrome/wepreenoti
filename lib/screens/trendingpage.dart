import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/PostService.dart';
import 'package:wepree_beta_3/widgets/commentwidget.dart';

class TrendingPage extends StatefulWidget {
  const TrendingPage({super.key});

  @override
  State<TrendingPage> createState() => _TrendingPageState();
}

class _TrendingPageState extends State<TrendingPage>
    with SingleTickerProviderStateMixin {
  final List<String> categories = [
    'Overall',
    'Images',
    'Loops',
    'Quotes',
  ];

  final PostService _postService = PostService();

  late final AnimationController _controller;
  late final Animation<double> _fireAnimation;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _fireAnimation = Tween<double>(
      begin: -0.08,
      end: 0.08,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: Curves.easeInOut,
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // Each like is worth 1; each comment is worth 1.
  num _calculateEngagement(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};
    final likes = _postService.getLikeCount(doc);
    final comments = data['commentCount'] ?? data['commentsCount'];

    return likes + (comments is num ? comments : 0);
  }

  Stream<List<DocumentSnapshot>> _fetchDocs(String category) {
    final firestore = FirebaseFirestore.instance;

    if (category == 'Overall') {
      // Listen to all three collections so Overall updates
      // when posts, loops, or quotes change.
      return firestore.collection('posts').snapshots().asyncMap(
            (postsSnapshot) async {
          final loops = await firestore.collection('loops').get();
          final quotes = await firestore.collection('quotes').get();

          return <DocumentSnapshot>[
            ...postsSnapshot.docs,
            ...loops.docs,
            ...quotes.docs,
          ];
        },
      );
    }

    final collectionPath = category == 'Images'
        ? 'posts'
        : category == 'Loops'
        ? 'loops'
        : 'quotes';

    return firestore
        .collection(collectionPath)
        .snapshots()
        .map((snapshot) => snapshot.docs);
  }

  String _getCategoryForDocument(
      DocumentSnapshot doc,
      String selectedCategory,
      ) {
    if (selectedCategory != 'Overall') {
      return selectedCategory;
    }

    switch (doc.reference.parent.id) {
      case 'posts':
        return 'Images';
      case 'loops':
        return 'Loops';
      case 'quotes':
        return 'Quotes';
      default:
        return 'Images';
    }
  }

  String _getImageUrl(Map<String, dynamic> data) {
    final directImage = data['imageUrl'];

    if (directImage is String && directImage.isNotEmpty) {
      return directImage;
    }

    final mediaUrls = data['mediaUrls'];

    if (mediaUrls is List && mediaUrls.isNotEmpty) {
      final first = mediaUrls.first;

      if (first is String && first.isNotEmpty) {
        return first;
      }
    }

    return '';
  }

  String _getVideoUrl(Map<String, dynamic> data) {
    final directVideo = data['videoUrl'];

    if (directVideo is String && directVideo.isNotEmpty) {
      return directVideo;
    }

    final mediaUrls = data['mediaUrls'];

    if (mediaUrls is List && mediaUrls.isNotEmpty) {
      final first = mediaUrls.first;

      if (first is String && first.isNotEmpty) {
        return first;
      }
    }

    return '';
  }

  String _getTitle(
      Map<String, dynamic> data,
      String category,
      ) {
    final title = data['title'];

    if (title is String && title.trim().isNotEmpty) {
      return title.trim();
    }

    final description = data['description'];

    if (description is String && description.trim().isNotEmpty) {
      return description.trim();
    }

    final text = data['text'];

    if (category == 'Quotes' &&
        text is String &&
        text.trim().isNotEmpty) {
      return text.trim();
    }

    return category == 'Quotes' ? 'Untitled quote' : 'No title';
  }

  // Opens the same comments panel used in PostCard.
  void _openComments(DocumentSnapshot doc) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          builder: (_, controller) {
            return CommentSection(
              postId: doc.id,
              collectionPath: doc.reference.parent.id,
              scrollController: controller,
            );
          },
        );
      },
    );
  }

  Widget _buildTrendingList(String category, bool isDark) {
    return StreamBuilder<List<DocumentSnapshot>>(
      stream: _fetchDocs(category),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: CircularProgressIndicator(
              color: ThemeProvider.peach,
              strokeWidth: 2.5,
            ),
          );
        }

        if (snapshot.hasError) {
          return _buildErrorState(
            isDark,
            snapshot.error.toString(),
          );
        }

        final docs = snapshot.data ?? [];

        if (docs.isEmpty) {
          return _buildEmptyState(category, isDark);
        }

        final sortedDocs = List<DocumentSnapshot>.from(docs);

        sortedDocs.sort(
              (a, b) => _calculateEngagement(b).compareTo(
            _calculateEngagement(a),
          ),
        );

        // Show the top five, including ties at fifth place.
        num threshold = 0;

        if (sortedDocs.length >= 5) {
          threshold = _calculateEngagement(sortedDocs[4]);
        }

        final topDocs = <DocumentSnapshot>[];

        for (int i = 0; i < sortedDocs.length; i++) {
          final doc = sortedDocs[i];
          final engagement = _calculateEngagement(doc);

          if (i < 5 ||
              (engagement == threshold && threshold > 0)) {
            topDocs.add(doc);
          }
        }

        return RefreshIndicator(
          color: ThemeProvider.peach,
          onRefresh: () async {
            setState(() {});
            await Future.delayed(
              const Duration(milliseconds: 300),
            );
          },
          child: GridView.builder(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            padding: const EdgeInsets.fromLTRB(
              12,
              12,
              12,
              130,
            ),
            gridDelegate:
            const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 1,
              crossAxisSpacing: 10,
              mainAxisSpacing: 12,
              childAspectRatio: 0.68,
            ),
            itemCount: topDocs.length,
            itemBuilder: (context, index) {
              return _buildTrendingCard(
                doc: topDocs[index],
                rank: index + 1,
                selectedCategory: category,
                isDark: isDark,
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildTrendingCard({
    required DocumentSnapshot doc,
    required int rank,
    required String selectedCategory,
    required bool isDark,
  }) {
    final data = doc.data() as Map<String, dynamic>? ?? {};

    final displayCategory = _getCategoryForDocument(
      doc,
      selectedCategory,
    );

    final imageUrl = _getImageUrl(data);
    final videoUrl = _getVideoUrl(data);

    final textContent = data['text'] is String
        ? data['text'] as String
        : '';

    final title = _getTitle(data, displayCategory);

    final likesCount = _postService.getLikeCount(doc);
    final isLiked = _postService.isLikedByCurrentUser(doc);

    final storedComments =
        data['commentCount'] ?? data['commentsCount'];

    final commentCount =
    storedComments is num ? storedComments.toInt() : 0;

    return TweenAnimationBuilder<double>(
      duration: Duration(milliseconds: 300 + rank * 60),
      tween: Tween<double>(begin: 0, end: 1),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) {
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, 20 * (1 - value)),
            child: child,
          ),
        );
      },
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF171717) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDark
                ? Colors.white.withOpacity(0.06)
                : Colors.black.withOpacity(0.05),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.20 : 0.07),
              blurRadius: 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // MEDIA
            Expanded(
              flex: 6,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _buildMediaPreview(
                    category: displayCategory,
                    imageUrl: imageUrl,
                    videoUrl: videoUrl,
                    text: textContent,
                    isDark: isDark,
                  ),

                  if (displayCategory != 'Quotes')
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withOpacity(0.15),
                              Colors.transparent,
                              Colors.black.withOpacity(0.30),
                            ],
                            stops: const [0, 0.55, 1],
                          ),
                        ),
                      ),
                    ),

                  // RANK
                  Positioned(
                    top: 9,
                    left: 9,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.68),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: rank <= 3
                              ? ThemeProvider.peach
                              : Colors.white.withOpacity(0.25),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (rank <= 3) ...[
                            Icon(
                              rank == 1
                                  ? Icons.emoji_events_rounded
                                  : Icons.local_fire_department_rounded,
                              size: 13,
                              color: ThemeProvider.peach,
                            ),
                            const SizedBox(width: 3),
                          ],
                          Text(
                            '#$rank',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // CATEGORY
                  Positioned(
                    right: 9,
                    top: 9,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.58),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        displayCategory.toUpperCase(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 8,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  ),

                  // LOOP PLAY INDICATOR
                  if (displayCategory == 'Loops' &&
                      videoUrl.isNotEmpty)
                    Center(
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.55),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withOpacity(0.7),
                            width: 1.2,
                          ),
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 27,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // INFORMATION
            Expanded(
              flex: 4,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(11, 9, 11, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isDark ? Colors.white : Colors.black87,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                    ),

                    const Spacer(),

                    Row(
                      children: [
                        // LIKE BUTTON
                        GestureDetector(
                          onTap: () async {
                            try {
                              await _postService.toggleLike(
                                doc.reference.parent.id,
                                doc.id,
                              );

                              if (mounted) {
                                setState(() {});
                              }
                            } catch (e) {
                              debugPrint('Error toggling like: $e');

                              if (!mounted) return;

                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Unable to update like. Please try again.',
                                  ),
                                ),
                              );
                            }
                          },
                          child: AnimatedScale(
                            duration: const Duration(milliseconds: 150),
                            scale: isLiked ? 1.05 : 1.0,
                            child: Image.asset(
                              'assets/1129059.png',
                              width: 21,
                              height: 21,
                              color: isLiked
                                  ? Colors.redAccent
                                  : (isDark
                                  ? Colors.white54
                                  : Colors.grey.shade600),
                            ),
                          ),
                        ),

                        const SizedBox(width: 4),

                        Text(
                          '$likesCount',
                          style: TextStyle(
                            color: isDark
                                ? Colors.white70
                                : Colors.black54,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),

                        const SizedBox(width: 10),

                        // COMMENTS BUTTON
                        // Tapping either the icon or count opens
                        // the same CommentSection used in PostCard.
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _openComments(doc),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 6,
                              horizontal: 2,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.chat_bubble_outline_rounded,
                                  size: 17,
                                  color: isDark
                                      ? Colors.white54
                                      : Colors.black45,
                                ),

                                const SizedBox(width: 4),

                                Text(
                                  '$commentCount',
                                  style: TextStyle(
                                    color: isDark
                                        ? Colors.white70
                                        : Colors.black54,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMediaPreview({
    required String category,
    required String imageUrl,
    required String videoUrl,
    required String text,
    required bool isDark,
  }) {
    if (category == 'Quotes') {
      return Container(
        width: double.infinity,
        height: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [
              const Color(0xFF292018),
              const Color(0xFF151515),
            ]
                : [
              const Color(0xFFFFF5E9),
              const Color(0xFFFFE8D2),
            ],
          ),
        ),
        child: Center(
          child: Text(
            '“$text”',
            textAlign: TextAlign.center,
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: ThemeProvider.peach,
              fontSize: 15,
              height: 1.35,
              fontWeight: FontWeight.w600,
              fontStyle: FontStyle.italic,
            ),
          ),
        ),
      );
    }

    if (category == 'Loops' && videoUrl.isNotEmpty) {
      return Container(
        width: double.infinity,
        height: double.infinity,
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (imageUrl.isNotEmpty)
              Image.network(
                imageUrl,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) {
                  return _buildVideoPlaceholder();
                },
              )
            else
              _buildVideoPlaceholder(),
          ],
        ),
      );
    }

    if (imageUrl.isNotEmpty) {
      return Image.network(
        imageUrl,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) {
          return _buildImagePlaceholder(isDark);
        },
        loadingBuilder: (context, child, loadingProgress) {
          if (loadingProgress == null) {
            return child;
          }

          return Container(
            color: isDark
                ? const Color(0xFF222222)
                : const Color(0xFFF1F1F1),
            child: const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: ThemeProvider.peach,
                ),
              ),
            ),
          );
        },
      );
    }

    return _buildImagePlaceholder(isDark);
  }

  Widget _buildImagePlaceholder(bool isDark) {
    return Container(
      color: isDark
          ? const Color(0xFF222222)
          : const Color(0xFFF1F1F1),
      child: Center(
        child: Icon(
          Icons.image_outlined,
          size: 38,
          color: isDark ? Colors.white24 : Colors.black26,
        ),
      ),
    );
  }

  Widget _buildVideoPlaceholder() {
    return const Center(
      child: Icon(
        Icons.play_circle_outline_rounded,
        color: Colors.white38,
        size: 55,
      ),
    );
  }

  Widget _buildEmptyState(String category, bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 82,
              height: 82,
              decoration: BoxDecoration(
                color: ThemeProvider.peach.withOpacity(0.10),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.local_fire_department_rounded,
                size: 40,
                color: ThemeProvider.peach,
              ),
            ),

            const SizedBox(height: 18),

            Text(
              'Nothing trending yet',
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black87,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),

            const SizedBox(height: 7),

            Text(
              'There are no $category to show right now.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.white54 : Colors.black45,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState(bool isDark, String error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.cloud_off_rounded,
              size: 48,
              color: isDark ? Colors.white38 : Colors.black26,
            ),

            const SizedBox(height: 14),

            Text(
              'Unable to load charts',
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black87,
                fontWeight: FontWeight.w700,
                fontSize: 17,
              ),
            ),

            const SizedBox(height: 6),

            Text(
              error,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isDark ? Colors.white54 : Colors.black45,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark =
        Theme.of(context).brightness == Brightness.dark;

    final textColor = isDark ? Colors.white : Colors.black87;

    return DefaultTabController(
      length: categories.length,
      child: SafeArea(
        top: true,
        bottom: false,
        child: Column(
          children: [
            // HEADER
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Row(
                children: [
                  AnimatedBuilder(
                    animation: _fireAnimation,
                    builder: (context, child) {
                      return Transform.rotate(
                        angle: _fireAnimation.value,
                        child: child,
                      );
                    },
                    child: Container(
                      width: 43,
                      height: 43,
                      decoration: BoxDecoration(
                        color: ThemeProvider.peach.withOpacity(0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Center(
                        child: Text(
                          '🔥',
                          style: TextStyle(fontSize: 22),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(width: 11),

                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Charts',
                          style: TextStyle(
                            color: textColor,
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                          ),
                        ),

                        const SizedBox(height: 2),

                        Text(
                          'See what everyone is talking about',
                          style: TextStyle(
                            color: isDark
                                ? Colors.white54
                                : Colors.black45,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),

                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withOpacity(0.06)
                          : Colors.black.withOpacity(0.04),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.insights_rounded,
                      size: 20,
                      color: ThemeProvider.peach,
                    ),
                  ),
                ],
              ),
            ),

            // CATEGORY TABS
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: Container(
                height: 42,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withOpacity(0.045)
                      : Colors.black.withOpacity(0.045),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: TabBar(
                  isScrollable: false,
                  dividerColor: Colors.transparent,
                  indicatorSize: TabBarIndicatorSize.tab,
                  indicator: BoxDecoration(
                    color: ThemeProvider.peach,
                    borderRadius: BorderRadius.circular(11),
                    boxShadow: [
                      BoxShadow(
                        color: ThemeProvider.peach.withOpacity(0.22),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  labelColor: Colors.white,
                  unselectedLabelColor:
                  isDark ? Colors.white54 : Colors.black54,
                  labelStyle: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                  unselectedLabelStyle: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                  tabs: categories
                      .map((category) => Tab(text: category))
                      .toList(),
                ),
              ),
            ),

            // CONTENT
            Expanded(
              child: TabBarView(
                physics: const NeverScrollableScrollPhysics(),
                children: categories
                    .map(
                      (category) => _buildTrendingList(
                    category,
                    isDark,
                  ),
                )
                    .toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
