import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';

import 'shared_post_card.dart' show SharedPostMedia;

/// Resolves the original document, even when an older share saved the
/// wrong collection (e.g. 'posts' for a Loop or Quote).
class SharedPostDetailScreen extends StatefulWidget {
  final bool exactCollection;
  final String postId;
  final String collection;
  final Map<String, dynamic>? fallbackPost;

  const SharedPostDetailScreen({
    super.key,
    required this.postId,
    this.collection = 'posts',
    this.exactCollection = false,
    this.fallbackPost,
  });

  @override
  State<SharedPostDetailScreen> createState() =>
      _SharedPostDetailScreenState();
}

class _SharedPostDetailScreenState extends State<SharedPostDetailScreen> {
  late Future<DocumentReference<Map<String, dynamic>>?> _resolveFuture;

  @override
  void initState() {
    super.initState();
    _resolveFuture = _resolve();
  }

  @override
  void didUpdateWidget(covariant SharedPostDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId ||
        oldWidget.collection != widget.collection ||
        oldWidget.exactCollection != widget.exactCollection ||
        oldWidget.fallbackPost != widget.fallbackPost) {
      _resolveFuture = _resolve();
    }
  }

  String _field(dynamic value) => (value ?? '').toString().trim();

  List<String> _candidateCollections() {
    if (widget.exactCollection) {
      return ['posts', 'loops', 'quotes'].contains(widget.collection)
          ? [widget.collection] : [];
    }
    final fallback = widget.fallbackPost ?? <String, dynamic>{};
    final candidates = <String>[];
    void add(String name) {
      if (['posts', 'loops', 'quotes'].contains(name) &&
          !candidates.contains(name)) {
        candidates.add(name);
      }
    }

    // Collection from a canonical path is the strongest evidence.
    final parts = _field(fallback['postPath'] ?? fallback['originalPostPath'])
        .split('/');
    if (parts.length == 2) add(parts[0]);

    final kind = _field(fallback['kind'] ?? fallback['type']).toLowerCase();
    if (['loop', 'loops', 'video'].contains(kind)) add('loops');
    if (['quote', 'quotes'].contains(kind)) add('quotes');

    add(_field(widget.collection).toLowerCase());
    add(_field(fallback['collection'] ?? fallback['postCollection'] ?? fallback['originalCollection'])
        .toLowerCase());

    // Old shares often saved 'posts' despite being a Loop or Quote.
    // Fallback lookup uses the SAME document ID, never an invented one.
    add('posts');
    add('loops');
    add('quotes');
    return candidates;
  }

  Future<DocumentReference<Map<String, dynamic>>?> _resolve() async {
    final id = widget.postId.trim();
    if (id.isEmpty || id == '.' || id == '..' || id.contains('/')) {
      return null;
    }

    final db = FirebaseFirestore.instance;
    FirebaseException? denied;
    for (final collection in _candidateCollections()) {
      final ref = db.collection(collection).doc(id);
      try {
        final snapshot = await ref.get();
        if (snapshot.exists) return ref;
      } on FirebaseException catch (error) {
        // A permission error does not prove that a post is deleted.
        if (error.code == 'permission-denied') {
          denied ??= error;
          continue;
        }
        rethrow;
      }
    }
    if (denied != null) throw denied;
    return null;
  }

  Widget _status(BuildContext context, String message, IconData icon,
      {bool showRetry = false}) {
    final colors = Theme.of(context).colorScheme;
    return Center(child: Padding(
      padding: const EdgeInsets.all(26),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 50, color: colors.onSurfaceVariant),
        const SizedBox(height: 14),
        Text(message, textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge),
        if (showRetry) ...[
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: () => setState(() => _resolveFuture = _resolve()),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try again'),
          ),
        ],
      ]),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        gradient: dark ? null : ThemeProvider.lightGradient,
        color: dark ? Colors.black : null,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text('Original post', style: TextStyle(
              color: dark ? ThemeProvider.peach : Colors.black,
              fontWeight: FontWeight.w800)),
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
        ),
        body: FutureBuilder<DocumentReference<Map<String, dynamic>>?>(
          future: _resolveFuture,
          builder: (context, result) {
            if (result.hasError) {
              final error = result.error;
              final permission = error is FirebaseException &&
                  error.code == 'permission-denied';
              return _status(context,
                  permission
                      ? 'This post could not be opened because Firestore denied access. Check the read rules for posts, loops, and quotes.'
                      : 'Unable to load the original post. Check your connection and try again.',
                  Icons.error_outline_rounded,
                  showRetry: true);
            }
            if (result.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final reference = result.data;
            if (reference == null) {
              return _status(context,
                  'The original post could not be found. It may have been deleted, or this share may contain an incorrect post ID.',
                  Icons.link_off_rounded);
            }
            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: reference.snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return _status(context,
                      'Cannot access this original post. Check your Firestore permissions or connection.',
                      Icons.error_outline_rounded, showRetry: true);
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (!snapshot.data!.exists) {
                  return _status(context,
                      'This post is no longer available.',
                      Icons.delete_outline_rounded);
                }

                // Display the LIVE original. Never substitute a stale share
                // for a missing original, or override live fields with old data.
                final live = snapshot.data!.data() ?? <String, dynamic>{};
                final data = <String, dynamic>{
                  ...live,
                  'postId': reference.id,
                  'collection': reference.parent.id,
                  'kind': reference.parent.id == 'loops' ? 'loop' :
                  reference.parent.id == 'quotes' ? 'quote' :
                  (live['kind'] ?? live['type'] ?? 'post'),
                };
                final anonymous = data['showHandle'] == false ||
                    _field(data['groupType']).toLowerCase() == 'anonymous';
                final handle = anonymous ? '' : _field(data['userHandle'] ?? data['handle'] ??
                    data['senderHandle']);
                final caption = _field(data['caption'] ?? data['description']);
                final quote = _field(data['text'] ?? data['quote']);
                final isQuote = reference.parent.id == 'quotes';
                final isDark = theme.brightness == Brightness.dark;

                return ListView(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(15),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF171717) : Colors.white,
                        border: Border.all(color: isDark
                            ? Colors.white.withOpacity(.08) : Colors.black.withOpacity(.055)),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (handle.isNotEmpty) Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: Row(children: [
                              const CircleAvatar(
                                radius: 19,
                                backgroundColor: ThemeProvider.peach,
                                child: Icon(Icons.person_rounded,
                                    color: Color(0xFF171717)),
                              ),
                              const SizedBox(width: 10),
                              Expanded(child: Text(
                                handle.startsWith('@') ? handle : '@$handle',
                                style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: isDark ? ThemeProvider.peach : Colors.blue),
                              )),
                            ]),
                          ),
                          SharedPostMedia(
                            post: data,
                            height: MediaQuery.sizeOf(context).height * .48,
                          ),
                          if (quote.isNotEmpty && !isQuote)
                            Padding(padding: const EdgeInsets.only(top: 14),
                                child: Text(quote,
                                    style: theme.textTheme.bodyLarge)),
                          if (caption.isNotEmpty && caption != quote)
                            Padding(padding: const EdgeInsets.only(top: 14),
                                child: Text(caption,
                                    style: theme.textTheme.bodyLarge)),
                        ],
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}
