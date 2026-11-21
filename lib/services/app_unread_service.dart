import 'dart:async';
import 'dart:io';

import 'package:app_badge_plus/app_badge_plus.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:wepree_beta_3/services/chat_unread_tracker.dart';

/// App-wide unread private + group message count, using the SAME read positions
/// as ListScreen and GroupList. This runs while the Flutter process is alive.
class AppUnreadService with WidgetsBindingObserver {
  AppUnreadService._();
  static final AppUnreadService instance = AppUnreadService._();

  final ValueNotifier<int> unreadCount = ValueNotifier<int>(0);
  StreamSubscription<User?>? _authSubscription;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _chatsSubscription;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _groupsSubscription;
  final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
  _messageSubscriptions = {};
  final Map<String, List<Map<String, dynamic>>> _messages = {};
  String? _uid;
  int _generation = 0;
  bool _started = false;
  bool _calculating = false;
  bool _needsRecalculation = false;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    ChatUnreadTracker.revision.addListener(refresh);
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen(
          (user) => _switchUser(user?.uid),
      onError: (Object e) => debugPrint('Unread auth listener: $e'),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  void _switchUser(String? uid) {
    _generation++;
    _uid = uid;
    _chatsSubscription?.cancel();
    _groupsSubscription?.cancel();
    _chatsSubscription = null;
    _groupsSubscription = null;
    for (final listener in _messageSubscriptions.values) {
      listener.cancel();
    }
    _messageSubscriptions.clear();
    _messages.clear();
    unreadCount.value = 0;
    _setLauncherBadge(0);
    if (uid == null) return;
    final db = FirebaseFirestore.instance;
    _chatsSubscription = db.collection('chats')
        .where('users', arrayContains: uid).snapshots().listen(
          (snapshot) => _updateRooms('private', snapshot.docs),
      onError: (Object e) => debugPrint('Unread private chats: $e'),
    );
    _groupsSubscription = db.collection('groups')
        .where('members', arrayContains: uid).snapshots().listen(
          (snapshot) => _updateRooms('group', snapshot.docs),
      onError: (Object e) => debugPrint('Unread groups: $e'),
    );
  }

  void _updateRooms(
      String kind,
      List<QueryDocumentSnapshot<Map<String, dynamic>>> rooms,
      ) {
    final valid = rooms.map((doc) => '$kind:${doc.id}').toSet();
    for (final key in _messageSubscriptions.keys.toList()) {
      if (key.startsWith('$kind:') && !valid.contains(key)) {
        _messageSubscriptions.remove(key)?.cancel();
        _messages.remove(key);
      }
    }
    final generation = _generation;
    for (final room in rooms) {
      final key = '$kind:${room.id}';
      if (_messageSubscriptions.containsKey(key)) continue;
      final collection = kind == 'private'
          ? FirebaseFirestore.instance.collection('chats').doc(room.id)
          : FirebaseFirestore.instance.collection('groups').doc(room.id);
      _messageSubscriptions[key] = collection.collection('messages')
          .orderBy('timestamp', descending: true).snapshots().listen(
            (snapshot) {
          if (generation != _generation) return;
          _messages[key] = [for (final doc in snapshot.docs) doc.data()];
          refresh();
        },
        onError: (Object e) => debugPrint('Unread messages $key: $e'),
      );
    }
    refresh();
  }

  /// Debounces overlapping refreshes and avoids stale results after logout.
  void refresh() {
    if (_calculating) {
      _needsRecalculation = true;
      return;
    }
    _recalculate();
  }

  Future<void> _recalculate() async {
    _calculating = true;
    do {
      _needsRecalculation = false;
      final uid = _uid;
      final generation = _generation;
      var total = 0;
      if (uid != null) {
        for (final entry in _messages.entries.toList()) {
          final separator = entry.key.indexOf(':');
          final kind = entry.key.substring(0, separator);
          final id = entry.key.substring(separator + 1);
          final cutoff = await ChatUnreadTracker.readAt(uid, kind, id);
          if (generation != _generation) break;
          for (final message in entry.value) {
            if ((message['senderId'] ?? '').toString() == uid) continue;
            final hidden = message['hiddenBy'];
            if (hidden is List && hidden.contains(uid)) continue;
            final ts = message['timestamp'];
            final milliseconds = ts is Timestamp ? ts.millisecondsSinceEpoch :
            ts is DateTime ? ts.millisecondsSinceEpoch : 0;
            if (milliseconds > cutoff) total++;
          }
        }
      }
      if (generation == _generation && uid == _uid) {
        if (unreadCount.value != total) {
          unreadCount.value = total;
        }
        await _setLauncherBadge(total);
      }
    } while (_needsRecalculation);
    _calculating = false;
  }

  Future<void> _setLauncherBadge(int count) async {
    if (kIsWeb || !(Platform.isIOS || Platform.isAndroid)) return;
    try {
      await AppBadgePlus.updateBadge(count);
    } catch (e) {
      debugPrint('Launcher badge unavailable: $e');
    }
  }
}
