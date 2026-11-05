import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/PostService.dart';
import 'package:wepree_beta_3/widgets/postcard.dart';
import 'package:wepree_beta_3/widgets/loopwidget.dart';
import 'package:wepree_beta_3/widgets/quotewidget.dart';

/// Trending uses the original feed cards, so their design and actions
/// stay consistent with Images, Loops and Quotes on the home screen.
class TrendingPage extends StatefulWidget {
  const TrendingPage({super.key});

  @override
  State<TrendingPage> createState() => _TrendingPageState();
}

class _TrendingPageState extends State<TrendingPage>
    with SingleTickerProviderStateMixin {
  static const categories = ['Overall', 'Images', 'Loops', 'Quotes'];
  static const _trendingWindow = Duration(hours: 72);
  // Age affects score by at most 15% over the 72-hour trending window.
  static const double _maxAgePenalty = 0.15;

  final PostService _postService = PostService();
  final Map<String, Stream<DocumentSnapshot<Map<String, dynamic>>>>
  _groupStreams = {};
  late final Map<String, Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>>>
  _categoryStreams;
  late final AnimationController _controller;
  late final Animation<double> _fireAnimation;
  Timer? _rankingRefresh;

  @override
  void initState() {
    super.initState();
    _categoryStreams = {
      for (final category in categories) category: _createDocsStream(category),
    };
    _rankingRefresh = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _fireAnimation = Tween<double>(begin: -0.08, end: 0.08).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _rankingRefresh?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> _groupStream(String groupId) {
    return _groupStreams.putIfAbsent(
      groupId,
          () => FirebaseFirestore.instance.collection('groups').doc(groupId).snapshots(),
    );
  }

  bool _isGroupMember(Map<String, dynamic> group, String uid) {
    for (final field in ['members', 'admins', 'adminIds']) {
      final list = group[field];
      if (list is List && list.any((value) => value.toString() == uid)) {
        return true;
      }
    }
    return (group['adminId'] ?? '').toString() == uid ||
        (group['admin'] ?? '').toString() == uid;
  }

  DateTime? _postedAt(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final raw = doc.data()['timestamp'];
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    return null;
  }

  bool _isRecent(QueryDocumentSnapshot<Map<String, dynamic>> doc, DateTime now) {
    final postedAt = _postedAt(doc);
    if (postedAt == null) return false;
    final age = now.difference(postedAt);
    return !age.isNegative && age <= _trendingWindow;
  }

  // Engagement leads the ranking. Newer posts receive only a small
  // advantage, rather than the previous 12-hour half-life and bonus.
  // A post with zero interactions has a score of zero at every age.
  double _trendingScore(
      QueryDocumentSnapshot<Map<String, dynamic>> doc,
      DateTime now,
      ) {
    final postedAt = _postedAt(doc);
    if (postedAt == null) return 0;

    final ageHours = now.difference(postedAt).inMinutes / 60.0;
    final data = doc.data();
    final likes = _postService.getLikeCount(doc);
    final commentsRaw = data['commentCount'] ?? data['commentsCount'];
    final comments = commentsRaw is num ? commentsRaw.toDouble() : 0.0;

    final engagement = likes.toDouble() + (2.0 * comments);
    final fractionOfWindow =
    (ageHours / _trendingWindow.inHours).clamp(0.0, 1.0);
    final ageMultiplier = 1.0 - (_maxAgePenalty * fractionOfWindow);
    return engagement * ageMultiplier;
  }

  Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _createDocsStream(
      String category,
      ) {
    final firestore = FirebaseFirestore.instance;
    final collection = category == 'Images'
        ? 'posts'
        : category == 'Loops'
        ? 'loops'
        : 'quotes';

    if (category != 'Overall') {
      return firestore.collection(collection)
          .orderBy('timestamp', descending: true)
          .limit(150)
          .snapshots()
          .map((snapshot) => snapshot.docs);
    }

    // Stream.multi gives each listener its own Firestore subscriptions.
    // Unlike a single-subscription StreamController, Overall can be opened,
    // left, and reopened as often as needed without throwing Bad state.
    return Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>>.multi(
          (multi) {
        final latest =
        <String, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
        final subscriptions =
        <StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>[];

        for (final path in ['posts', 'loops', 'quotes']) {
          final subscription = firestore
              .collection(path)
              .orderBy('timestamp', descending: true)
              .limit(150)
              .snapshots()
              .listen(
                (snapshot) {
              latest[path] = snapshot.docs;
              if (latest.length == 3) {
                multi.add([
                  ...latest['posts']!,
                  ...latest['loops']!,
                  ...latest['quotes']!,
                ]);
              }
            },
            onError: (Object error, StackTrace stack) {
              multi.addError(error, stack);
            },
          );
          subscriptions.add(subscription);
        }

        multi.onCancel = () {
          for (final subscription in subscriptions) {
            subscription.cancel();
          }
        };
      },
      isBroadcast: true,
    );
  }

  String _categoryFor(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    switch (doc.reference.parent.id) {
      case 'loops': return 'Loops';
      case 'quotes': return 'Quotes';
      default: return 'Images';
    }
  }

  Widget _buildTrendingList(String category, bool isDark) {
    return StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      stream: _categoryStreams[category],
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _stateMessage('Unable to load charts', snapshot.error.toString(), isDark);
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator(color: ThemeProvider.peach));
        }
        final now = DateTime.now();
        final sorted = snapshot.data!.where((doc) => _isRecent(doc, now)).toList()
          ..sort((a, b) {
            final score = _trendingScore(b, now).compareTo(_trendingScore(a, now));
            return score != 0 ? score : _postedAt(b)!.compareTo(_postedAt(a)!);
          });
        if (sorted.isEmpty) {
          return _stateMessage('Nothing trending yet',
              'No recent $category posts are trending in the last 72 hours.', isDark);
        }
        final topDocs = sorted.take(5).toList();
        // Preserve each content type's collection list for fullscreen navigation.
        final imageDocs = sorted.where((d) => d.reference.parent.id == 'posts').toList();
        final loopDocs = sorted.where((d) => d.reference.parent.id == 'loops').toList();
        final quoteDocs = sorted.where((d) => d.reference.parent.id == 'quotes').toList();

        return ListView.builder(
          key: PageStorageKey<String>('trending-list-$category'),
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 130),
          itemCount: topDocs.length,
          itemBuilder: (context, index) {
            final doc = topDocs[index];
            final type = _categoryFor(doc);
            final typeDocs = type == 'Images' ? imageDocs : type == 'Loops' ? loopDocs : quoteDocs;
            final initialIndex = typeDocs.indexWhere((d) => d.id == doc.id);
            final groupId = (doc.data()['groupId'] ?? '').toString();
            final uid = FirebaseAuth.instance.currentUser?.uid;

            Widget card(bool isMember) => _feedCard(
              doc: doc,
              type: type,
              isMember: isMember,
              allDocs: typeDocs,
              initialIndex: initialIndex < 0 ? 0 : initialIndex,
            );

            return Column(
              key: ValueKey(doc.reference.path),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                  child: Row(children: [
                    Icon(index == 0 ? Icons.emoji_events_rounded : Icons.local_fire_department_rounded,
                        size: 19, color: ThemeProvider.peach),
                    const SizedBox(width: 6),
                    Text('#${index + 1} Trending', style: TextStyle(
                      color: isDark ? Colors.white : Colors.black87,
                      fontSize: 14, fontWeight: FontWeight.w800,
                    )),
                    const Spacer(),
                    Text(type, style: const TextStyle(color: ThemeProvider.peach,
                        fontWeight: FontWeight.w700, fontSize: 12)),
                  ]),
                ),
                if (groupId.isEmpty || uid == null)
                  card(false)
                else
                  StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    stream: _groupStream(groupId),
                    builder: (context, groupSnapshot) {
                      final group = groupSnapshot.data?.data();
                      return card(group != null && _isGroupMember(group, uid));
                    },
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _feedCard({
    required QueryDocumentSnapshot<Map<String, dynamic>> doc,
    required String type,
    required bool isMember,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> allDocs,
    required int initialIndex,
  }) {
    final data = doc.data();
    final groupType = (data['groupType'] ?? 'public').toString();
    final anonymous = groupType == 'anonymous';
    final groupName = anonymous ? 'Anonymous Group' : (data['groupName'] ?? 'Group').toString();
    final groupPic = anonymous ? '' : (data['groupPic'] ?? '').toString();
    final groupCategory = (data['groupCategory'] ?? 'Category').toString();
    final groupId = (data['groupId'] ?? '').toString();
    final userHandle = (data['userHandle'] ?? data['user'] ?? '').toString();
    final showHandle = data['showHandle'] == true;
    final ownerId = (data['userId'] ?? '').toString();
    final ownerEmail = (data['userEmail'] ?? '').toString();
    final timestamp = _postedAt(doc) ?? DateTime.now();
    final key = ValueKey('${doc.reference.path}-member-$isMember');

    if (type == 'Images') {
      return PostCard(
        key: key,
        post: doc,
        postService: _postService,
        collection: 'posts',
        isMember: isMember,
        allPosts: allDocs,
        initialIndex: initialIndex,
      );
    }
    if (type == 'Loops') {
      return LoopPostCard(
        key: key,
        postId: doc.id,
        title: (data['title'] ?? 'Loop').toString(),
        videoUrl: (data['videoUrl'] ?? '').toString(),
        user: (data['user'] ?? 'Someone').toString(),
        timestamp: timestamp,
        groupName: groupName,
        groupPic: groupPic,
        groupCategory: groupCategory,
        groupType: groupType,
        userHandle: userHandle,
        showHandle: showHandle,
        ownerId: ownerId,
        ownerEmail: ownerEmail,
        groupId: groupId,
        isMember: isMember,
        allLoops: allDocs,
        initialIndex: initialIndex,
      );
    }
    final quote = (data['text'] ?? 'No text').toString();
    return DynamicQuotePost(
      key: key,
      postId: doc.id,
      groupName: groupName,
      groupPic: groupPic,
      groupCategory: groupCategory,
      groupType: groupType,
      userHandle: userHandle,
      showHandle: showHandle,
      quote: quote,
      description: (data['caption'] ?? data['description'] ?? quote).toString(),
      timestamp: timestamp,
      ownerId: ownerId,
      ownerEmail: ownerEmail,
      groupId: groupId,
      isMember: isMember,
      allQuotes: allDocs,
      initialIndex: initialIndex,
    );
  }

  Widget _stateMessage(String title, String subtitle, bool isDark) {
    return Center(child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.local_fire_department_rounded, size: 48, color: ThemeProvider.peach),
        const SizedBox(height: 18),
        Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700,
            color: isDark ? Colors.white : Colors.black87)),
        const SizedBox(height: 8),
        Text(subtitle, textAlign: TextAlign.center, style: TextStyle(fontSize: 13,
            color: isDark ? Colors.white60 : Colors.black54)),
      ]),
    ));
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
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Row(children: [
              AnimatedBuilder(
                animation: _fireAnimation,
                builder: (context, child) => Transform.rotate(
                  angle: _fireAnimation.value, child: child,
                ),
                child: Container(
                  width: 43, height: 43,
                  decoration: BoxDecoration(
                    color: ThemeProvider.peach.withOpacity(0.12),
                    shape: BoxShape.circle,
                  ),
                  child: const Center(child: Text('🔥', style: TextStyle(fontSize: 22))),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Charts', style: TextStyle(color: textColor, fontSize: 21,
                      fontWeight: FontWeight.w800, letterSpacing: -0.4)),
                  const SizedBox(height: 2),
                  Text('See what everyone is talking about', style: TextStyle(
                      fontSize: 11.5, color: isDark ? Colors.white54 : Colors.black45)),
                ],
              )),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: Container(
              height: 42,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withOpacity(0.045) : Colors.black.withOpacity(0.045),
                borderRadius: BorderRadius.circular(15),
              ),
              child: TabBar(
                isScrollable: false,
                dividerColor: Colors.transparent,
                indicatorSize: TabBarIndicatorSize.tab,
                indicator: BoxDecoration(
                  color: ThemeProvider.peach,
                  borderRadius: BorderRadius.circular(11),
                ),
                labelColor: Colors.white,
                unselectedLabelColor: isDark ? Colors.white54 : Colors.black54,
                labelStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                unselectedLabelStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                tabs: categories.map((category) => Tab(text: category)).toList(),
              ),
            ),
          ),
          Expanded(child: TabBarView(
            physics: const NeverScrollableScrollPhysics(),
            children: categories.map((category) => _buildTrendingList(category, isDark)).toList(),
          )),
        ]),
      ),
    );
  }
}
