import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Backend verifies membership/ownership and enforces notification cooldown.
class GroupActivityPushService {
  static const _base = 'https://wepreenoti.onrender.com';

  static Future<void> _send(String endpoint, Map<String, String> data) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return;
      final response = await http.post(
        Uri.parse('$_base/$endpoint'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(data),
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode >= 400) {
        debugPrint('Group activity notification HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (error) {
      debugPrint('Group activity saved, push could not be requested: $error');
    }
  }

  static Future<void> memberJoined({
    required String groupId,
    required String memberId,
  }) => _send('notify-group-member-joined', {
    'groupId': groupId, 'memberId': memberId,
  });

  /// For public group content saved to /posts, /loops, /quotes.
  /// Group-chat messages and polls already use /send-group-notification;
  /// do NOT call this method for those messages or polls.
  static Future<void> newGroupContent({
    required String groupId,
    required String collection,
    required String postId,
  }) => _send('send-group-notification', {
    'groupId': groupId,
    'collection': collection,
    'postId': postId,
  });
}
