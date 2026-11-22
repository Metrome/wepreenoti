import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// A server-visible read marker for scheduled unread-message reminders.
/// Use while a chat is actually visible, and stop it when app is backgrounded.
class ChatReadReceiptService {
  ChatReadReceiptService({required this.kind, required this.roomId});
  final String kind; // private or group
  final String roomId;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _subscription;
  int _lastWrittenMillis = 0;
  bool _writing = false;
  int _pendingMillis = 0;

  void start() {
    if (_subscription != null) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || roomId.isEmpty || !{'private', 'group'}.contains(kind)) return;
    final roomCollection = kind == 'private' ? 'chats' : 'groups';
    _subscription = FirebaseFirestore.instance
        .collection(roomCollection).doc(roomId).collection('messages')
        .orderBy('timestamp', descending: true).limit(30)
        .snapshots().listen((snapshot) {
      var highest = 0;
      for (final doc in snapshot.docs) {
        final data = doc.data();
        if ((data['senderId'] ?? '').toString() == uid) continue;
        final hidden = data['hiddenBy'];
        if (hidden is List && hidden.contains(uid)) continue;
        final ts = data['timestamp'];
        if (ts is Timestamp && ts.millisecondsSinceEpoch > highest) {
          highest = ts.millisecondsSinceEpoch;
        }
      }
      if (highest > _lastWrittenMillis) {
        _pendingMillis = highest > _pendingMillis ? highest : _pendingMillis;
        _flush(uid);
      }
    }, onError: (Object e) => debugPrint('Read receipt listener: $e'));
  }

  Future<void> _flush(String uid) async {
    if (_writing) return;
    _writing = true;
    try {
      while (_pendingMillis > _lastWrittenMillis) {
        final millis = _pendingMillis;
        await FirebaseFirestore.instance.collection('users').doc(uid)
            .collection('chatReadReceipts').doc('${kind}_$roomId').set({
          'kind': kind,
          'roomId': roomId,
          'lastReadAt': Timestamp.fromMillisecondsSinceEpoch(millis),
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        _lastWrittenMillis = millis;
      }
    } catch (e) {
      debugPrint('Could not save server read receipt: $e');
    } finally {
      _writing = false;
    }
  }

  void stop() {
    _subscription?.cancel();
    _subscription = null;
  }

  void dispose() => stop();
}
