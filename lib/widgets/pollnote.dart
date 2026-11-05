import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
import 'package:wepree_beta_3/model/polloption.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/groupservice.dart';
import 'package:wepree_beta_3/services/group_poll_decision_service.dart';
import 'package:wepree_beta_3/widgets/polloptiontile.dart';
import 'package:video_player/video_player.dart';

typedef OnVoteCallback = Future<void> Function(
  List<String> selectedOptionIds,
);

class PollMessage extends StatefulWidget {
  final String groupId;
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
  final String? status;

// Information about content published from this poll.
  final String? publishedPostId;
  final String? publishedCollection;

  const PollMessage({
    super.key,
    required this.groupId,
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
    this.status,
    this.publishedPostId,
    this.publishedCollection,
  });

  @override
  State<PollMessage> createState() => _PollMessageState();
}

class _PollMessageState extends State<PollMessage> {
// Prevent duplicate dialogs when the same poll is visible in multiple lists.
  static final Set<String> _openTieDialogs = <String>{};
  bool _tiePopupShown = false;

// Cache streams to avoid resubscribing every second as the poll timer ticks.
  late Stream<DocumentSnapshot<Map<String, dynamic>>> _pollSenderStream;
  final Map<String, Stream<DocumentSnapshot<Map<String, dynamic>>>>
      _senderProfiles = {};

  Stream<DocumentSnapshot<Map<String, dynamic>>> _senderProfile(String uid) =>
      _senderProfiles.putIfAbsent(
        uid,
        () =>
            FirebaseFirestore.instance.collection('users').doc(uid).snapshots(),
      );

// A poll stores its author's UID as senderId. widget.userId is the
// CURRENT VOTER's UID, so it must never be used for the author avatar.
  Widget _buildPollAuthor() {
    final embedded = widget.contentData ?? const <String, dynamic>{};
    final embeddedId =
        (embedded['userId'] ?? embedded['senderId'] ?? '').toString().trim();
    final fallbackName = (embedded['userHandle'] ??
            embedded['user'] ??
            widget.userName ??
            'Member')
        .toString();
    final fallbackPhoto = (embedded['senderPic'] ?? '').toString();

    if (embeddedId.isNotEmpty) {
      return _buildAuthorProfile(embeddedId, fallbackName, fallbackPhoto);
    }

// Older polls and chat-created polls may not carry contentData.
// Read their real senderId from the actual poll message document.
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _pollSenderStream,
      builder: (context, snapshot) {
        final poll = snapshot.data?.data() ?? const <String, dynamic>{};
        final senderId = (poll['senderId'] ?? '').toString().trim();
        final name =
            (poll['senderName'] ?? poll['sender'] ?? fallbackName).toString();
        final photo = (poll['senderPic'] ?? fallbackPhoto).toString();
        if (senderId.isEmpty) {
          return _authorRow(null, name, photo, null);
        }
        return _buildAuthorProfile(senderId, name, photo);
      },
    );
  }

  Widget _buildAuthorProfile(
      String senderId, String fallbackName, String fallbackPhoto) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _senderProfile(senderId),
      builder: (context, snapshot) {
        final data = snapshot.data?.data() ?? const <String, dynamic>{};
        final pic = (data['profilePic'] ?? fallbackPhoto).toString().trim();
        final handle = (data['handle'] ?? '').toString().trim();
        final name = (data['fullName'] ?? data['username'] ?? fallbackName)
            .toString()
            .trim();
        final label = handle.isNotEmpty
            ? '@${handle.replaceFirst(RegExp(r'^@'), '')}'
            : (name.isNotEmpty ? name : 'Member');
        return _authorRow(senderId, label, pic, name);
      },
    );
  }

  Widget _authorRow(
      String? senderId, String label, String photo, String? fullName) {
    final photoUri = Uri.tryParse(photo);
    final validPhoto = photoUri != null &&
        (photoUri.scheme == 'https' || photoUri.scheme == 'http') &&
        photoUri.host.isNotEmpty;
    final textColor = Theme.of(context).brightness == Brightness.dark
        ? Colors.white
        : Colors.black87;

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: senderId == null
          ? null
          : () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ProfileScreen(userId: senderId),
                ),
              );
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundImage: validPhoto ? NetworkImage(photo) : null,
              child: !validPhoto
                  ? const Icon(Icons.person_rounded, size: 22)
                  : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                  if (fullName != null &&
                      fullName.isNotEmpty &&
                      fullName != label)
                    Text(
                      fullName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textColor.withOpacity(0.65),
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
            if (senderId != null)
              Icon(Icons.chevron_right_rounded,
                  size: 18, color: textColor.withOpacity(0.55)),
          ],
        ),
      ),
    );
  }

  void _scheduleTiePopup(bool isAdmin) {
    if (!isAdmin || widget.status != 'awaiting_admin' || _tiePopupShown) return;
    final key = '${widget.groupId}/${widget.pollId}';
    if (_openTieDialogs.contains(key)) return;
    _tiePopupShown = true;
    _openTieDialogs.add(key);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || widget.status != 'awaiting_admin') {
        _openTieDialogs.remove(key);
        return;
      }
      try {
        await _showTiePopup();
      } finally {
        _openTieDialogs.remove(key);
      }
    });
  }

  Future<void> _showTiePopup() async {
    final yes = widget.votesMap.values.where((vote) => vote == 'yes').length;
    final no = widget.votesMap.values.where((vote) => vote == 'no').length;
    bool busy = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => AlertDialog(
          title: const Text('Poll voting is tied'),
          content: Text('The group vote ended in a tie ($yes Yes, $no No). '
              'As an admin, decide whether this content should be posted.'),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.of(dialogContext).pop(),
              child: const Text('Decide Later'),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      updateDialog(() => busy = true);
                      try {
                        await GroupPollDecisionService()
                            .decideTie(widget.groupId, widget.pollId, false);
                        if (dialogContext.mounted)
                          Navigator.of(dialogContext).pop();
                      } catch (error) {
                        if (dialogContext.mounted) {
                          ScaffoldMessenger.of(dialogContext).showSnackBar(
                              SnackBar(
                                  content:
                                      Text('Could not deny content: $error')));
                          updateDialog(() => busy = false);
                        }
                      }
                    },
              child: const Text('Do Not Post'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      updateDialog(() => busy = true);
                      try {
                        await GroupPollDecisionService()
                            .decideTie(widget.groupId, widget.pollId, true);
                        if (dialogContext.mounted)
                          Navigator.of(dialogContext).pop();
                      } catch (error) {
                        if (dialogContext.mounted) {
                          ScaffoldMessenger.of(dialogContext).showSnackBar(
                              SnackBar(
                                  content: Text(
                                      'Could not publish content: $error')));
                          updateDialog(() => busy = false);
                        }
                      }
                    },
              child: const Text('Post Content'),
            ),
          ],
        ),
      ),
    );
  }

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

    _pollSenderStream = FirebaseFirestore.instance
        .collection('groups')
        .doc(widget.groupId)
        .collection('messages')
        .doc(widget.pollId)
        .snapshots();

    _options = widget.options.map((option) => option.copyWith()).toList();

    _syncVoteState();
    _startTimer();
  }

  @override
  void didUpdateWidget(covariant PollMessage oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.pollId != widget.pollId ||
        oldWidget.groupId != widget.groupId) {
      _pollSenderStream = FirebaseFirestore.instance
          .collection('groups')
          .doc(widget.groupId)
          .collection('messages')
          .doc(widget.pollId)
          .snapshots();
    }

    _options = widget.options.map((option) => option.copyWith()).toList();

    _syncVoteState();
    if (oldWidget.pollId != widget.pollId ||
        oldWidget.groupId != widget.groupId ||
        (oldWidget.status == 'awaiting_admin' &&
            widget.status != 'awaiting_admin')) {
      _tiePopupShown = false;
    }

    if (oldWidget.expiresAt != widget.expiresAt) {
      _startTimer();
    }

// Recheck when the poll status changes, such as after approval.
    if (oldWidget.status != widget.status ||
        oldWidget.uploaded != widget.uploaded ||
        oldWidget.pollId != widget.pollId ||
        oldWidget.groupId != widget.groupId) {
      _notified = false;
      _updateTime();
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

      unawaited(_notifyAdminIfNeeded());
      return;
    }

    setState(() {
      _timeLeft = remaining;
    });
  }

  Future<void> _notifyAdminIfNeeded() async {
    if (_notified || widget.uploaded != false || !_isExpired) return;
    _notified = true;
    try {
      await GroupPollDecisionService()
          .resolvePoll(widget.groupId, widget.pollId);
    } catch (error) {
      debugPrint('Poll resolution failed: $error');
      _notified = false;
    }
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

  void _viewPreview() {
    final content = widget.contentData;
    if (content == null) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          backgroundColor: Theme.of(context).brightness == Brightness.dark
              ? Colors.black
              : const Color(0xFFF9F6F2),
          appBar: AppBar(
            title: const Text('Content Preview'),
            backgroundColor: Colors.transparent,
            elevation: 0,
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: _PollContentPreview(content: content),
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

  Future<void> _decideTie(bool approve) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await GroupPollDecisionService()
          .decideTie(widget.groupId, widget.pollId, approve);
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not decide tie: $error')),
        );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final peach = ThemeProvider.peach;

    final expired = _isExpired;
    final isDenied = widget.uploaded == 'denied';
    final isUploaded = widget.uploaded == true;

    final votingDisabled = _voted ||
        _submitting ||
        expired ||
        isUploaded ||
        isDenied ||
        widget.status == 'awaiting_admin' ||
        widget.status == 'approved_missing_content';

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
              _buildPollAuthor(),
              const SizedBox(height: 8),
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
              if (expired &&
                  widget.uploaded == false &&
                  widget.status != 'awaiting_admin')
                const Text(
                  'Time up! Waiting for Admin.',
                  style: TextStyle(
                    color: Colors.orange,
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
              if (widget.status == 'approved_missing_content')
                const Text('Approved, but no content was attached to publish.',
                    style: TextStyle(color: Colors.orange)),
              if (widget.status == 'awaiting_admin')
                StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance
                      .collection('groups')
                      .doc(widget.groupId)
                      .snapshots(),
                  builder: (context, snapshot) {
                    final group = snapshot.data?.data() ?? <String, dynamic>{};
                    final admins = <String>{
                      (group['adminId'] ?? group['admin'] ?? '').toString(),
                      if (group['adminIds'] is Iterable)
                        ...(group['adminIds'] as Iterable)
                            .map((e) => e.toString()),
                    };
                    if (!admins.contains(widget.userId)) {
                      return const Text(
                          'Voting tied. Waiting for an admin decision.');
                    }
                    _scheduleTiePopup(true);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Voting tied. Admin: approve or deny?'),
                        Row(children: [
                          TextButton(
                            onPressed:
                                _submitting ? null : () => _decideTie(true),
                            child: const Text('Approve'),
                          ),
                          TextButton(
                            onPressed:
                                _submitting ? null : () => _decideTie(false),
                            child: const Text('Deny'),
                          ),
                        ]),
                      ],
                    );
                  },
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

// Read-only preview: deliberately has no like, comment, share, or favorite actions.
class _PollContentPreview extends StatefulWidget {
  final Map<String, dynamic> content;

  const _PollContentPreview({required this.content});

  @override
  State<_PollContentPreview> createState() => _PollContentPreviewState();
}

class _PollContentPreviewState extends State<_PollContentPreview> {
  VideoPlayerController? _videoController;

  @override
  void initState() {
    super.initState();
    final type = (widget.content['type'] ?? '').toString().toLowerCase();
    final videoUrl = (widget.content['videoUrl'] ?? '').toString();
    if (type == 'loops' && videoUrl.isNotEmpty) {
      final controller = VideoPlayerController.networkUrl(Uri.parse(videoUrl));
      _videoController = controller;
      controller.initialize().then((_) {
        if (mounted) setState(() {});
      }).catchError((Object error) {
        debugPrint('Preview video could not load: $error');
      });
    }
  }

  @override
  void dispose() {
    _videoController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.content;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final type = (data['type'] ?? 'Posts').toString().toLowerCase();
    final title = (data['title'] ?? '').toString().trim();
    final description = (data['description'] ?? '').toString().trim();
    final quote = (data['text'] ?? '').toString().trim();
    final imageUrl = (data['imageUrl'] ?? '').toString();
    final controller = _videoController;

    return Card(
      color: isDark ? const Color(0xFF242424) : Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (type == 'posts' && imageUrl.isNotEmpty)
            Image.network(
              imageUrl,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const SizedBox(
                height: 180,
                child: Center(child: Icon(Icons.broken_image_outlined)),
              ),
            ),
          if (type == 'loops')
            if (controller != null && controller.value.isInitialized)
              Stack(
                alignment: Alignment.center,
                children: [
                  AspectRatio(
                    aspectRatio: controller.value.aspectRatio,
                    child: VideoPlayer(controller),
                  ),
                  IconButton.filled(
                    icon: Icon(controller.value.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded),
                    onPressed: () {
                      setState(() {
                        if (controller.value.isPlaying) {
                          controller.pause();
                        } else {
                          controller.play();
                        }
                      });
                    },
                  ),
                ],
              )
            else
              const SizedBox(
                height: 180,
                child: Center(child: Icon(Icons.play_circle_outline, size: 48)),
              ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(title,
                        style: Theme.of(context).textTheme.titleLarge),
                  ),
                if (type == 'quotes' && quote.isNotEmpty)
                  Text('“$quote”',
                      style: Theme.of(context).textTheme.titleMedium),
                if (description.isNotEmpty)
                  Text(description,
                      style: Theme.of(context).textTheme.bodyLarge),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
