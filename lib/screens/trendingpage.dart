import 'dart:async';
import 'dart:math' as math;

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

  late final Map<String, Stream<List<DocumentSnapshot>>> _categoryStreams;

// Posts are eligible only during their first 72 hours.
  static const Duration _trendingWindow = Duration(hours: 72);
  static const double _halfLifeHours = 12.0;
  Timer? _rankingRefresh;

  late final AnimationController _controller;
  late final Animation<double> _fireAnimation;

  @override
  void initState() {
    super.initState();

// Keep subscriptions stable across live post updates and widget rebuilds.
    _categoryStreams = {
      for (final category in categories) category: _createDocsStream(category),
    };

// The rank changes with time, even without a Firestore write.
    _rankingRefresh = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });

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
    _rankingRefresh?.cancel();
    _controller.dispose();
    super.dispose();
  }

  DateTime? _postedAt(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};
    final raw = data['timestamp'];
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    return null;
  }

  bool _isRecent(DocumentSnapshot doc, DateTime now) {
    final postedAt = _postedAt(doc);
    if (postedAt == null) return false; // Unknown age must not trend forever.
    final age = now.difference(postedAt);
    return !age.isNegative && age <= _trendingWindow;
  }

// Score = (likes + 2 * comments) * age-decay + freshness bonus.
// The engagement portion halves every 12 hours. Even low-engagement
// new posts get a modest discovery boost, not an automatic #1 ranking.
  double _trendingScore(DocumentSnapshot doc, DateTime now) {
    final ageHours = now.difference(_postedAt(doc)!).inMinutes / 60.0;
    final data = doc.data() as Map<String, dynamic>? ?? {};
    final likes = _postService.getLikeCount(doc);
    final commentsRaw = data['commentCount'] ?? data['commentsCount'];
    final comments = commentsRaw is num ? commentsRaw.toDouble() : 0.0;
    final engagement = likes.toDouble() + (2.0 * comments);
    final decay = math.pow(0.5, ageHours / _halfLifeHours).toDouble();
    final freshnessBonus = 2.0 * math.exp(-ageHours / 6.0);
    return engagement * decay + freshnessBonus;
  }

  Stream<List<DocumentSnapshot>> _createDocsStream(String category) {
    final firestore = FirebaseFirestore.instance;
    final collectionPath = category == 'Images'
        ? 'posts'
        : category == 'Loops'
            ? 'loops'
            : 'quotes';

// Single-category charts listen directly to their collection.
    if (category != 'Overall') {
      return firestore
          .collection(collectionPath)
          .orderBy('timestamp', descending: true)
          .limit(150)
          .snapshots()
          .map((snapshot) => snapshot.docs);
    }

// Overall has LIVE subscriptions for all three types of posts.
// A new Loop or Quote can now immediately affect Overall rankings.
    late StreamController<List<DocumentSnapshot>> controller;
    final latest = <String, List<DocumentSnapshot>>{};
    final subscriptions =
        <StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>[];
    controller = StreamController<List<DocumentSnapshot>>(
      onListen: () {
        for (final path in ['posts', 'loops', 'quotes']) {
          final subscription = firestore
              .collection(path)
              .orderBy('timestamp', descending: true)
              .limit(150)
              .snapshots()
              .listen((snapshot) {
            latest[path] = snapshot.docs;
            if (latest.length == 3 && !controller.isClosed) {
              controller.add([
                ...latest['posts']!,
                ...latest['loops']!,
                ...latest['quotes']!,
              ]);
            }
          }, onError: (Object error, StackTrace stack) {
            if (!controller.isClosed) controller.addError(error, stack);
          });
          subscriptions.add(subscription);
        }
      },
      onCancel: () async {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
      },
    );
    return controller.stream;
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

    if (category == 'Quotes' && text is String && text.trim().isNotEmpty) {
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
      stream: _categoryStreams[category],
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

        final now = DateTime.now();
        final sortedDocs = docs.where((doc) => _isRecent(doc, now)).toList();
        sortedDocs.sort((a, b) {
          final rank = _trendingScore(b, now).compareTo(_trendingScore(a, now));
          if (rank != 0) return rank;
          return _postedAt(b)!.compareTo(_postedAt(a)!);
        });

        if (sortedDocs.isEmpty) return _buildEmptyState(category, isDark);

// A clear top five, with age already accounted for in the score.
        final topDocs = sortedDocs.take(5).toList();

        return GridView.builder(
          key: PageStorageKey<String>('trending-grid-$category'),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 130),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 1,
            crossAxisSpacing: 10,
            mainAxisSpacing: 12,
            childAspectRatio: 0.68,
          ),
          itemCount: topDocs.length,
          itemBuilder: (context, index) {
            final doc = topDocs[index];
            return KeyedSubtree(
              key: ValueKey<String>(doc.reference.path),
              child: _buildTrendingCard(
                doc: doc,
                rank: index + 1,
                selectedCategory: category,
                isDark: isDark,
              ),
            );
          },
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

    final textContent = data['text'] is String ? data['text'] as String : '';

    final title = _getTitle(data, displayCategory);

    final likesCount = _postService.getLikeCount(doc);
    final isLiked = _postService.isLikedByCurrentUser(doc);

    final storedComments = data['commentCount'] ?? data['commentsCount'];

    final commentCount = storedComments is num ? storedComments.toInt() : 0;

// No entrance animation: live like/comment updates should not fade
// or slide the entire post card back into view.
    return Container(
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
                if (displayCategory == 'Loops' && videoUrl.isNotEmpty)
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

// The existing Firestore listener updates this card.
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
                          color: isDark ? Colors.white70 : Colors.black54,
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
                                color: isDark ? Colors.white54 : Colors.black45,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '$commentCount',
                                style: TextStyle(
                                  color:
                                      isDark ? Colors.white70 : Colors.black54,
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
            color: isDark ? const Color(0xFF222222) : const Color(0xFFF1F1F1),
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
      color: isDark ? const Color(0xFF222222) : const Color(0xFFF1F1F1),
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
              'No recent $category are trending in the last 72 hours.',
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
    final isDark = Theme.of(context).brightness == Brightness.dark;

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
                            color: isDark ? Colors.white54 : Colors.black45,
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
