import 'package:wepree_beta_3/services/poll_push_service.dart';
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
  late Stream<DocumentSnapshot<Map<String, dynamic>>> _pollGroupStream;

  void _initPollGroupStream() {
    _pollGroupStream = FirebaseFirestore.instance
        .collection('groups')
        .doc(widget.groupId)
        .snapshots(includeMetadataChanges: true);
  }

  Widget _buildPrivacyAwareAuthor() {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      key: ValueKey(widget.groupId),
      stream: _pollGroupStream,
      builder: (context, snapshot) {
        // Fail closed: never expose an author while privacy is unknown.
        if (snapshot.hasError ||
            snapshot.connectionState == ConnectionState.waiting ||
            !snapshot.hasData ||
            !snapshot.data!.exists) {
          return const SizedBox.shrink();
        }

        final group = snapshot.data!.data();
        final type = (group?['type'] ?? '').toString().trim().toLowerCase();
        final originalType = (widget.contentData?['groupType'] ?? '')
            .toString().trim().toLowerCase();

        if (type == 'anonymous' || originalType == 'anonymous') {
          final realName = (group?['realGroupName'] ?? '').toString().trim();
          final groupName = (group?['groupName'] ?? '').toString().trim();
          final label = realName.isNotEmpty
              ? realName
              : (groupName.isNotEmpty ? groupName : 'Group');
          return Text(
            label,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          );
        }

        if (snapshot.data!.metadata.isFromCache ||
            (type != 'public' && type != 'private')) {
          return const SizedBox.shrink();
        }
        return _buildPollAuthor();
      },
    );
  }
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
    final textColor = Theme.of(context).colorScheme.onSurface;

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
        builder: (dialogContext, updateDialog) {
          final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
          final titleColor = isDark ? Colors.white : const Color(0xFF181818);
          final bodyColor = isDark ? Colors.white70 : const Color(0xFF555555);
          final surfaceColor = isDark ? const Color(0xFF202020) : Colors.white;
          final dividerColor = isDark ? Colors.white12 : Colors.black12;
          final accent = ThemeProvider.peach;

          return AlertDialog(
            backgroundColor: surfaceColor,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: BorderSide(color: dividerColor),
            ),
            titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 0),
            contentPadding: const EdgeInsets.fromLTRB(22, 16, 22, 12),
            actionsPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            title: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: accent.withOpacity(isDark ? 0.18 : 0.14),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(Icons.how_to_vote_rounded, color: accent, size: 21),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    'Your decision is needed',
                    style: TextStyle(
                      color: titleColor,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'The group vote ended in a tie. As an admin, choose whether to publish the proposed content.',
                  style: TextStyle(color: bodyColor, fontSize: 14, height: 1.45),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white.withOpacity(0.06) : const Color(0xFFF6F6F5),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: dividerColor),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            Text('$yes', style: TextStyle(color: titleColor, fontSize: 23, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 2),
                            Text('Yes votes', style: TextStyle(color: bodyColor, fontSize: 12)),
                          ],
                        ),
                      ),
                      Container(width: 1, height: 38, color: dividerColor),
                      Expanded(
                        child: Column(
                          children: [
                            Text('$no', style: TextStyle(color: titleColor, fontSize: 23, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 2),
                            Text('No votes', style: TextStyle(color: bodyColor, fontSize: 12)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.of(dialogContext).pop(),
                style: TextButton.styleFrom(
                  foregroundColor: bodyColor,
                  disabledForegroundColor: bodyColor.withOpacity(0.35),
                ),
                child: const Text('Decide Later'),
              ),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () async {
                  updateDialog(() => busy = true);
                  try {
                    await GroupPollDecisionService()
                        .decideTie(widget.groupId, widget.pollId, false);
                    if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                  } catch (error) {
                    if (dialogContext.mounted) {
                      ScaffoldMessenger.of(dialogContext).showSnackBar(
                        SnackBar(content: Text('Could not deny content: $error')),
                      );
                      updateDialog(() => busy = false);
                    }
                  }
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: isDark ? const Color(0xFFFF9E9E) : const Color(0xFFB42318),
                  side: BorderSide(color: dividerColor),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                ),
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
                    if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                  } catch (error) {
                    if (dialogContext.mounted) {
                      ScaffoldMessenger.of(dialogContext).showSnackBar(
                        SnackBar(content: Text('Could not publish content: $error')),
                      );
                      updateDialog(() => busy = false);
                    }
                  }
                },
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: accent.computeLuminance() > 0.5 ? Colors.black : Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                ),
                child: const Text('Post Content'),
              ),
            ],
          );
        },
      ),
    );
  }

  final GroupService _groupService = GroupService();

  late List<PollOption> _options;

  Set<String> _selected = {};

  bool _voted = false;
  bool _showResults = false;
  bool _submitting = false;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _resultSub;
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
    _initPollGroupStream();

    _pollSenderStream = FirebaseFirestore.instance
        .collection('groups')
        .doc(widget.groupId)
        .collection('messages')
        .doc(widget.pollId)
        .snapshots();

    _options = widget.options.map((option) => option.copyWith()).toList();

    _syncVoteState();
    _startTimer();
    _watchFinalResult();
  }

  @override
  void didUpdateWidget(covariant PollMessage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.groupId != widget.groupId) {
      _initPollGroupStream();
      _senderProfiles.clear();
    }

    if (oldWidget.pollId != widget.pollId ||
        oldWidget.groupId != widget.groupId) {
      _pollSenderStream = FirebaseFirestore.instance
          .collection('groups')
          .doc(widget.groupId)
          .collection('messages')
          .doc(widget.pollId)
          .snapshots();
      _watchFinalResult();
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

  // Opportunistic result dispatch while this poll is being viewed.
  // For guaranteed delivery when nobody has the group chat open, ALSO call
  // PollPushService.pollResult() after the final write in
  // GroupPollDecisionService.resolvePoll/decideTie.
  void _watchFinalResult() {
    _resultSub?.cancel();
    _resultSub = FirebaseFirestore.instance
        .collection('groups').doc(widget.groupId)
        .collection('messages').doc(widget.pollId)
        .snapshots().listen((snapshot) {
      final data = snapshot.data();
      if (data == null || data['type'] != 'poll') return;
      final status = (data['status'] ?? '').toString().toLowerCase();
      if (status == 'awaiting_admin') {
        unawaited(PollPushService.tieNeedsAdmin(widget.groupId, widget.pollId));
      }
      final isFinal = data['uploaded'] == true ||
          data['uploaded'] == 'denied' ||
          status == 'approved' || status == 'denied' ||
          status == 'rejected';
      if (isFinal) {
        unawaited(PollPushService.pollResult(widget.groupId, widget.pollId));
        _resultSub?.cancel();
      }
    });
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

      // GlobalPollService resolves expiry independently of this widget.
      return;
    }

    setState(() {
      _timeLeft = remaining;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _resultSub?.cancel();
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
    final isDark = theme.brightness == Brightness.dark;
    final textColor = theme.colorScheme.onSurface;
    final mutedTextColor = textColor.withOpacity(isDark ? 0.68 : 0.62);
    final statusColor = isDark ? const Color(0xFFFFC77D) : const Color(0xFF935200);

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
        color: isDark ? const Color(0xFF242424) : Colors.white,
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
              _buildPrivacyAwareAuthor(),
              const SizedBox(height: 8),
              Text(
                'Proposed Content',
                style: TextStyle(
                  color: textColor,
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
                        color: isDark ? const Color(0xFFFFC7AB) : const Color(0xFF8E4A2F),
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        decoration: TextDecoration.underline,
                        decorationColor: isDark ? const Color(0xFFFFC7AB) : const Color(0xFF8E4A2F),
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
                  style: TextStyle(fontSize: 12, color: mutedTextColor),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              Divider(color: textColor.withOpacity(0.13)),
              if (isDenied)
                Text(
                  'Denied',
                  style: TextStyle(
                    color: isDark ? const Color(0xFFFF8A80) : const Color(0xFFB3261E),
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
              if (isUploaded)
                Text(
                  'Uploaded!',
                  style: TextStyle(
                    color: isDark ? const Color(0xFF81C995) : const Color(0xFF146C2E),
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
              if (expired &&
                  widget.uploaded == false &&
                  widget.status != 'awaiting_admin')
                Text(
                  'Time up! Processing result.',
                  style: TextStyle(
                    color: statusColor,
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
              if (widget.status == 'approved_missing_content')
                Text('Approved, but no content was attached to publish.',
                    style: TextStyle(color: statusColor)),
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
                      return Text(
                          'Voting tied. Waiting for an admin decision.',
                          style: TextStyle(color: mutedTextColor));
                    }
                    _scheduleTiePopup(true);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Voting tied. Admin: approve or deny?',
                            style: TextStyle(color: textColor)),
                        Row(children: [
                          TextButton(
                            onPressed:
                            _submitting ? null : () => _decideTie(true),
                            child: Text('Approve',
                                style: TextStyle(color: isDark ? const Color(0xFF81C995) : const Color(0xFF146C2E))),
                          ),
                          TextButton(
                            onPressed:
                            _submitting ? null : () => _decideTie(false),
                            child: Text('Deny',
                                style: TextStyle(color: isDark ? const Color(0xFFFF8A80) : const Color(0xFFB3261E))),
                          ),
                        ]),
                      ],
                    );
                  },
                ),
              Text(
                widget.question,
                style: TextStyle(
                  color: textColor,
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
                    style: TextStyle(fontSize: 11, color: mutedTextColor),
                  ),
                  if (!votingDisabled)
                    ElevatedButton(
                      onPressed: _selected.isEmpty ? null : _submitVote,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: peach,
                        foregroundColor: Colors.black,
                        disabledBackgroundColor: isDark ? Colors.white12 : Colors.black12,
                        disabledForegroundColor: mutedTextColor,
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
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final contentColor = theme.colorScheme.onSurface;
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
                        style: theme.textTheme.titleLarge?.copyWith(color: contentColor)),
                  ),
                if (type == 'quotes' && quote.isNotEmpty)
                  Text('“$quote”',
                      style: theme.textTheme.titleMedium?.copyWith(color: contentColor)),
                if (description.isNotEmpty)
                  Text(description,
                      style: theme.textTheme.bodyLarge?.copyWith(color: contentColor.withOpacity(0.82))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
