import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Call AFTER the share sheet has saved a chat/group message with `sharedPost`.
/// The backend verifies sender ownership and reads the saved Firestore message.
class SharedPostPushService {
  static const _base = 'https://wepreenoti.onrender.com';

  static Future<void> forUserChat({
    required String chatId,
    required String messageId,
  }) => _notify('/send-notification', {
    'chatId': chatId,
    'messageId': messageId,
  });

  static Future<void> forGroupChat({
    required String groupId,
    required String messageId,
  }) => _notify('/send-group-notification', {
    'groupId': groupId,
    'messageId': messageId,
  });

  static Future<void> _notify(String path, Map<String, String> payload) async {
    try {
      final current = FirebaseAuth.instance.currentUser;
      if (current == null) return;
      final token = await current.getIdToken();
      if (token == null || token.isEmpty) return;
      final response = await http.post(
        Uri.parse('$_base$path'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode >= 400) {
        debugPrint('Shared post notification HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (error) {
      // Saving the share must never fail because the notification did.
      debugPrint('Shared post notification failed: $error');
    }
  }
}
