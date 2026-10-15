import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/model/polloption.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/PostService.dart';
import 'package:wepree_beta_3/services/groupservice.dart';
import 'package:wepree_beta_3/widgets/polloptiontile.dart';
import 'package:wepree_beta_3/widgets/postcard.dart';

typedef OnVoteCallback = Future<void> Function(List<String> selectedOptionIds);

class PollMessage extends StatefulWidget {
  final String groupId;
  final String? publishedPostId;
  final String? publishedCollection;
  final String question;
  final List<PollOption> options;
  final bool allowsMultiple;
  final bool showResultsInitially;
  final OnVoteCallback? onVote;
  final String? previewText;
  final Map<String, String> votesMap;
  final String userId;
  final String? userName;
  final dynamic uploaded;
  final Map<String, dynamic>? contentData;
  final Timestamp? expiresAt;
  final String pollId;

  const PollMessage({
    super.key,
    required this.groupId,
    this.publishedPostId,
    this.publishedCollection,
    required this.question,
    required this.options,
    this.allowsMultiple = false,
    this.showResultsInitially = false,
    this.onVote,
    this.previewText,
    required this.votesMap,
    required this.userId,
    this.userName,
    this.uploaded = false,
    this.contentData,
    this.expiresAt,
    required this.pollId,
  });

  @override
  State<PollMessage> createState() => _PollMessageState();
}

class _PollMessageState extends State<PollMessage> {
  final GroupService _groupService = GroupService();

  late List<PollOption> _options;

  Set<String> _selected = {};

  bool _voted = false;
  bool _showResults = false;
  bool _notified = false;
  bool _submitting = false;

  Timer? _timer;

  Duration _timeLeft = Duration.zero;

  bool get _isExpired {
    final expiry = widget.expiresAt;

    if (expiry == null) return false;

    return !expiry.toDate().isAfter(DateTime.now());
  }

  int get _totalVotes => widget.votesMap.length;

  @override
  void initState() {
    super.initState();

    _options = widget.options.map((option) => option.copyWith()).toList();

    _syncVoteState();
    _startTimer();
  }

  @override
  void didUpdateWidget(covariant PollMessage oldWidget) {
    super.didUpdateWidget(oldWidget);

    _options = widget.options.map((option) => option.copyWith()).toList();

    _syncVoteState();

    if (oldWidget.expiresAt != widget.expiresAt) {
      _startTimer();
    }
  }

  void _syncVoteState() {
    final existingVote = widget.votesMap[widget.userId];

    if (existingVote != null) {
      _voted = true;
      _selected = {existingVote};
    }

    _showResults = widget.showResultsInitially || _voted || _showResults;
  }

  void _startTimer() {
    _timer?.cancel();

    final expiry = widget.expiresAt;

    if (expiry == null) {
      _timeLeft = Duration.zero;
      return;
    }

    _updateTime();

    if (expiry.toDate().isAfter(DateTime.now())) {
      _timer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _updateTime(),
      );
    }
  }

  void _updateTime() {
    if (!mounted) return;

    final expiry = widget.expiresAt;

    if (expiry == null) return;

    final remaining = expiry.toDate().difference(DateTime.now());

    if (remaining <= Duration.zero) {
      _timer?.cancel();

      if (_timeLeft != Duration.zero) {
        setState(() {
          _timeLeft = Duration.zero;
        });
      }

      _notifyAdminIfNeeded();
      return;
    }

    setState(() {
      _timeLeft = remaining;
    });
  }

  void _notifyAdminIfNeeded() {
    if (_notified || widget.uploaded != false) return;

    _notified = true;

    _groupService
        .notifyAdmin(
      widget.groupId,
      'Timer ran out! Admin approval required for requested content.',
      pollId: widget.pollId,
      contentData: widget.contentData ?? {},
    )
        .catchError((Object error) {
      debugPrint('Poll admin notification failed: $error');
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _formatDuration(Duration duration) {
    if (duration.isNegative || duration == Duration.zero) {
      return '00:00:00';
    }

    String twoDigits(int number) => number.toString().padLeft(2, '0');

    final hours = twoDigits(duration.inHours);
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));

    return '$hours:$minutes:$seconds';
  }


  Future<void> _viewPreview() async {
    if (widget.contentData == null) return;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? ThemeProvider.peach : Colors.black;

    final publishedId = widget.publishedPostId;
    final publishedCollection = widget.publishedCollection;

    // Only enable interactions when the published post reference exists.
    final isPublished = widget.uploaded == true &&
        publishedId != null &&
        publishedId.isNotEmpty &&
        publishedCollection != null &&
        publishedCollection.isNotEmpty;

    if (isPublished) {
      try {
        final postRef = FirebaseFirestore.instance
            .collection(publishedCollection)
            .doc(publishedId);

        final postSnapshot = await postRef.get();

        if (!mounted) return;

        if (!postSnapshot.exists) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('The published post could not be found.'),
            ),
          );
          return;
        }

        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (previewContext) => Container(
              decoration: BoxDecoration(
                gradient: isDark ? null : ThemeProvider.lightGradient,
                color: isDark ? Colors.black : null,
              ),
              child: Scaffold(
                backgroundColor: Colors.transparent,
                appBar: AppBar(
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Published Post',
                        style: TextStyle(
                          color: textColor,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (widget.userName != null)
                        Text(
                          'Posted by @${widget.userName}',
                          style: TextStyle(
                            color: textColor.withOpacity(0.7),
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  iconTheme: IconThemeData(color: textColor),
                ),

                body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: postRef.snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Center(
                        child: Text('Unable to load post updates.'),
                      );
                    }

                    if (!snapshot.hasData) {
                      return const Center(
                        child: CircularProgressIndicator(),
                      );
                    }

                    final livePost = snapshot.data!;

                    if (!livePost.exists) {
                      return const Center(
                        child: Text('This post is no longer available.'),
                      );
                    }

                    return SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: PostCard(
                        key: ValueKey(livePost.id),
                        post: livePost,
                        postService: PostService(),
                        collection: publishedCollection,
                        enableInteractions: true,
                      ),
                    );
                  },
                ),

              ),
            ),
          ),
        );

        return;
      } catch (error) {
        debugPrint('Unable to load published post: $error');

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to load the published post.'),
          ),
        );
        return;
      }
    }

    // Not published yet: display a non-interactive preview.
    final mockDoc = MockDocument(widget.contentData!);

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (previewContext) => Container(
          decoration: BoxDecoration(
            gradient: isDark ? null : ThemeProvider.lightGradient,
            color: isDark ? Colors.black : null,
          ),
          child: Scaffold(
            backgroundColor: Colors.transparent,
            appBar: AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Content Preview',
                    style: TextStyle(
                      color: textColor,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (widget.userName != null)
                    Text(
                      'Requested by @${widget.userName}',
                      style: TextStyle(
                        color: textColor.withOpacity(0.7),
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
              backgroundColor: Colors.transparent,
              elevation: 0,
              iconTheme: IconThemeData(color: textColor),
            ),
            body: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: PostCard(
                  post: mockDoc,
                  postService: PostService(),
                  collection: widget.contentData!['type']
                      ?.toString()
                      .toLowerCase() ??
                      'posts',
                  enableInteractions: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }


  void _onTapOption(String id) {
    if (_voted ||
        _submitting ||
        _isExpired ||
        widget.uploaded == true ||
        widget.uploaded == 'denied') {
      return;
    }

    setState(() {
      if (widget.allowsMultiple) {
        if (_selected.contains(id)) {
          _selected.remove(id);
        } else {
          _selected.add(id);
        }
      } else {
        _selected = {id};
      }
    });
  }

  Future<void> _submitVote() async {
    if (_selected.isEmpty ||
        _voted ||
        _submitting ||
        _isExpired ||
        widget.uploaded == true ||
        widget.uploaded == 'denied') {
      return;
    }

    final selectedOptions = _selected.toList();

    setState(() {
      _submitting = true;
    });

    try {
      if (widget.onVote != null) {
        await widget.onVote!(selectedOptions);
      }

      if (!mounted) return;

      setState(() {
        _voted = true;
        _showResults = true;
        _submitting = false;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _submitting = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to submit vote: $error'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final peach = theme.colorScheme.secondary;

    final expired = _isExpired;
    final isDenied = widget.uploaded == 'denied';
    final isUploaded = widget.uploaded == true;

    final votingDisabled =
        _voted || _submitting || expired || isUploaded || isDenied;

    return SizedBox(
      width: double.infinity,
      child: Card(
        color: theme.brightness == Brightness.dark
            ? const Color(0xFF242424)
            : Colors.white,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Proposed Content',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  GestureDetector(
                    onTap: _viewPreview,
                    child: Text(
                      'Preview',
                      style: TextStyle(
                        color: peach,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                  if (widget.expiresAt != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color:
                            _timeLeft.inMinutes < 1 && _timeLeft.inSeconds > 0
                                ? Colors.red
                                : Colors.black87,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        _formatDuration(_timeLeft),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (widget.previewText != null)
                Text(
                  widget.previewText!,
                  style: const TextStyle(fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              const Divider(),
              if (isDenied)
                const Text(
                  'Denied',
                  style: TextStyle(
                    color: Colors.red,
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
              if (isUploaded)
                const Text(
                  'Uploaded!',
                  style: TextStyle(
                    color: Colors.green,
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
              if (expired && widget.uploaded == false)
                const Text(
                  'Time up! Waiting for Admin.',
                  style: TextStyle(
                    color: Colors.orange,
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
              Text(
                widget.question,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              ..._options.map((option) {
                final percent =
                    _totalVotes == 0 ? 0.0 : option.votes / _totalVotes;

                return PollOptionTile(
                  option: option,
                  isSelected: _selected.contains(option.id),
                  showResults: _showResults,
                  percent: percent,
                  disabled: votingDisabled,
                  onTap: () => _onTapOption(option.id),
                );
              }),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '$_totalVotes votes',
                    style: const TextStyle(fontSize: 11),
                  ),
                  if (!votingDisabled)
                    ElevatedButton(
                      onPressed: _selected.isEmpty ? null : _submitVote,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: ThemeProvider.peach,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 0,
                        ),
                        minimumSize: const Size(60, 30),
                      ),
                      child: _submitting
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                              ),
                            )
                          : const Text(
                              'Vote',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.black,
                              ),
                            ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MockDocument extends DocumentSnapshot {
  final Map<String, dynamic> _data;

  MockDocument(this._data);

  @override
  Map<String, dynamic> data() => _data;

  @override
  String get id => 'mock_id';

  @override
  dynamic get(Object field) => _data[field];

  @override
  dynamic operator [](Object field) => _data[field];

  @override
  bool get exists => true;

  @override
  SnapshotMetadata get metadata => throw UnimplementedError();

  @override
  DocumentReference<Map<String, dynamic>> get reference =>
      throw UnimplementedError();
}
