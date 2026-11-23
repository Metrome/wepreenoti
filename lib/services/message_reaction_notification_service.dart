import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Saves reactions in the existing `reactions: {uid: emoji}` message format.
/// A push failure never rolls back a reaction that Firestore has already saved.
class MessageReactionNotificationService {
  static const _url = 'https://wepreenoti.onrender.com/notify-message-reaction';
  static const _allowed = {'👍', '❤️', '😂', '😮', '😢', '🔥'};

  static Future<void> react({
    required String kind, // 'private' or 'group'
    required String roomId,
    required String messageId,
    required String emoji,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in to react.');
    if (kind != 'private' && kind != 'group') {
      throw ArgumentError.value(kind, 'kind');
    }
    if (!_allowed.contains(emoji)) throw ArgumentError.value(emoji, 'emoji');
    if (roomId.isEmpty || messageId.isEmpty ||
        roomId.contains('/') || messageId.contains('/')) {
      throw ArgumentError('Invalid conversation or message ID.');
    }

    final db = FirebaseFirestore.instance;
    final messageRef = (kind == 'private'
        ? db.collection('chats').doc(roomId)
        : db.collection('groups').doc(roomId))
        .collection('messages').doc(messageId);

    // Atomic comparison ensures that pressing the same emoji again is a no-op.
    // Also keeps all other participants' reactions intact.
    final changed = await db.runTransaction<bool>((transaction) async {
      final snapshot = await transaction.get(messageRef);
      if (!snapshot.exists) throw StateError('Message no longer exists.');
      final data = snapshot.data() ?? <String, dynamic>{};
      final sender = (data['senderId'] ?? '').toString();
      if (sender == user.uid) return false; // no self-reaction alert
      final current = data['reactions'];
      final reactions = current is Map
          ? Map<String, dynamic>.from(current)
          : <String, dynamic>{};
      if (reactions[user.uid] == emoji) return false;
      reactions[user.uid] = emoji;
      // The server verifies this marker before notifying the author.
      transaction.update(messageRef, {
        'reactions': reactions,
        'reactionEvents.${user.uid}': {
          'emoji': emoji,
          'at': FieldValue.serverTimestamp(),
        },
      });
      return true;
    });
    if (!changed) return;

    try {
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return;
      final response = await http.post(
        Uri.parse(_url),
        headers: {'Content-Type': 'application/json',
          'Authorization': 'Bearer $token'},
        body: jsonEncode({
          'kind': kind,
          'roomId': roomId,
          'messageId': messageId,
          'emoji': emoji,
        }),
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode >= 400) {
        debugPrint('Reaction notification HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (error) {
      debugPrint('Reaction saved but push failed: $error');
    }
  }
}
