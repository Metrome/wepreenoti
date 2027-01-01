import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';
import 'group_poll_decision_service.dart';
import 'group_posting_policy.dart';
import 'poll_push_service.dart';

class GlobalPollService with WidgetsBindingObserver {
  GlobalPollService._();
  static final instance = GlobalPollService._();
  final _db = FirebaseFirestore.instance;
  final _auth = FirebaseAuth.instance;
  final _decision = GroupPollDecisionService();
  final _groups = <StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>[];
  final _memberships = <int, Set<String>>{};
  final _polls = <String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>{};
  final _timers = <String, Timer>{};
  final _deadlines = <String, DateTime>{};
  final _busy = <String>{};
  StreamSubscription<User?>? _authSub;
  bool _started = false;
  int _generation = 0;
  String? _uid;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    debugPrint('GLOBAL POLL: service started');
    _authSub = _auth.authStateChanges().listen(_watchUser);
  }

  void _clear() {
    _generation++;
    for (final sub in _groups) { unawaited(sub.cancel()); }
    for (final sub in _polls.values) { unawaited(sub.cancel()); }
    for (final timer in _timers.values) { timer.cancel(); }
    _groups.clear(); _polls.clear(); _memberships.clear();
    _timers.clear(); _deadlines.clear(); _busy.clear();
  }

  void _watchUser(User? user) {
    _clear();
    _uid = user?.uid;
    if (!_started || user == null) return;
    final generation = _generation;
    final uid = user.uid;
    final groups = _db.collection('groups');
    final queries = [
      groups.where('members', arrayContains: uid),
      groups.where('adminId', isEqualTo: uid),
      groups.where('adminIds', arrayContains: uid),
      groups.where('admin', isEqualTo: uid),
      groups.where('admins', arrayContains: uid),
    ];
    for (var i = 0; i < queries.length; i++) {
      final index = i;
      _groups.add(queries[i].snapshots().listen((snap) {
        if (generation != _generation) return;
        _memberships[index] = snap.docs.where((d) => d.data()['deleting'] != true).map((d) => d.id).toSet();
        _syncGroups(generation);
      }, onError: (Object e) => debugPrint('GLOBAL POLL: membership query $index failed: $e')));
    }
  }

  void _syncGroups(int generation) {
    final ids = _memberships.values.expand((s) => s).toSet();
    for (final id in _polls.keys.toList()) {
      if (ids.contains(id)) continue;
      unawaited(_polls.remove(id)!.cancel());
      for (final key in _deadlines.keys.where((k) => k.startsWith('$id/')).toList()) { _remove(key); }
    }
    for (final id in ids) {
      if (_polls.containsKey(id)) continue;
      debugPrint('GLOBAL POLL: watching group $id');
      _polls[id] = _db.collection('groups').doc(id).collection('messages')
          .where('uploaded', isEqualTo: false)
          .snapshots().listen((snap) {
        if (generation != _generation || !_polls.containsKey(id)) return;
        final active = <String>{};
        for (final doc in snap.docs) {
          final data = doc.data();
          final expiry = data['expiresAt'];
          if (data['type'] != 'poll' || expiry is! Timestamp || ['awaiting_admin', 'approved_missing_content', 'approved', 'denied'].contains(data['status'])) continue;
          final key = '$id/${doc.id}';
          active.add(key);
          final deadline = expiry.toDate();
          if (_deadlines[key] != deadline) {
            _deadlines[key] = deadline;
            _schedule(key, generation);
            debugPrint('GLOBAL POLL: scheduled $key at $deadline');
          }
        }
        for (final key in _deadlines.keys.where((k) => k.startsWith('$id/') && !active.contains(k)).toList()) { _remove(key); }
      }, onError: (Object e) => debugPrint('GLOBAL POLL: poll query $id failed: $e'));
    }
  }

  // Called immediately after a new poll is saved, independent of query delivery.
  void registerPoll(String groupId, String pollId, Timestamp expiry) {
    if (!_started || _uid == null || _auth.currentUser?.uid != _uid) return;
    final key = '$groupId/$pollId';
    _deadlines[key] = expiry.toDate();
    _schedule(key, _generation);
    debugPrint('GLOBAL POLL: registered $key at ${expiry.toDate()}');
  }

  void _remove(String key) {
    _timers.remove(key)?.cancel();
    _deadlines.remove(key);
  }

  void _schedule(String key, int generation, {Duration? retry}) {
    _timers.remove(key)?.cancel();
    final deadline = _deadlines[key];
    if (deadline == null) return;
    final remaining = retry ?? deadline.difference(DateTime.now());
    _timers[key] = Timer(remaining.isNegative ? Duration.zero : remaining, () {
      _timers.remove(key);
      unawaited(_resolve(key, generation));
    });
  }

  Future<void> _resolve(String key, int generation) async {
    if (generation != _generation || _uid == null || _auth.currentUser?.uid != _uid || !_deadlines.containsKey(key) || !_busy.add(key)) return;
    final parts = key.split('/');
    try {
      debugPrint('GLOBAL POLL: resolving $key');
      final groupRef = _db.collection('groups').doc(parts[0]);
      final pollRef = groupRef.collection('messages').doc(parts[1]);
      final currentPoll = await pollRef.get(
        const GetOptions(source: Source.server),
      );
      if (generation != _generation || _auth.currentUser?.uid != _uid) return;
      if (!currentPoll.exists) {
        _remove(key);
        return;
      }
      final pollData = currentPoll.data() ?? <String, dynamic>{};
      final contentData = pollData['contentData'];
      if (pollData['uploaded'] == false &&
          contentData is Map && contentData.isNotEmpty) {
        final currentGroup = await groupRef.get(
          const GetOptions(source: Source.server),
        );
        if (generation != _generation || _auth.currentUser?.uid != _uid) return;
        if (!currentGroup.exists) {
          _remove(key);
          return;
        }
        if (!GroupPostingPolicy.hasEnoughMembersForContent(
            currentGroup.data() ?? <String, dynamic>{})) {
          // Do not auto-publish while the group is below the minimum.
          // The existing retry timer can resolve the pending content after
          // membership recovers. Do not delete or deny content automatically.
          debugPrint('GLOBAL POLL: waiting for minimum members $key');
          return;
        }
      }
      await _decision.resolvePoll(parts[0], parts[1]);
      if (generation != _generation || _auth.currentUser?.uid != _uid) return;
      final snap = await _db.collection('groups').doc(parts[0])
          .collection('messages').doc(parts[1]).get(const GetOptions(source: Source.server));
      final data = snap.data();
      debugPrint('GLOBAL POLL: transaction completed $key status=${data?['status']}');
      if (data == null) { _remove(key); return; }
      if (data['status'] == 'awaiting_admin') {
        await PollPushService.tieNeedsAdmin(parts[0], parts[1]);
        _remove(key);
      } else if (data['uploaded'] == true || data['uploaded'] == 'denied') {
        await PollPushService.pollResult(parts[0], parts[1]);
        _remove(key);
      } else if (data['status'] == 'approved_missing_content') {
        _remove(key);
      }
    } catch (e) {
      debugPrint('GLOBAL POLL: resolution failed $key: $e');
    } finally {
      if (generation == _generation) {
        _busy.remove(key);
        // Retry if the live snapshot has not yet confirmed closure.
        if (_deadlines.containsKey(key)) _schedule(key, generation, retry: const Duration(seconds: 30));
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      for (final key in _deadlines.keys.toList()) { _schedule(key, _generation); }
    }
  }

  void stop() {
    if (!_started) return;
    _started = false;
    WidgetsBinding.instance.removeObserver(this);
    final sub = _authSub;
    if (sub != null) unawaited(sub.cancel());
    _authSub = null;
    _clear();
    _uid = null;
  }
}
