import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Posts a verified event to the existing Render backend.
/// The backend decides who can receive it and prevents duplicate results.
class PollPushService {
  static const _base = 'https://wepreenoti.onrender.com';

  static Future<void> newPoll(String groupId, String pollId) async {
    await _send('/send-group-notification', {
      'groupId': groupId, 'messageId': pollId,
    });
  }

  /// Alert the group admin once when a finalized count is tied and
  /// GroupPollDecisionService has set status='awaiting_admin'.
  static Future<void> tieNeedsAdmin(String groupId, String pollId) async {
    await _send('/notify-poll-tie', {
      'groupId': groupId, 'pollId': pollId,
    });
  }

  static Future<void> pollResult(String groupId, String pollId) async {
    await _send('/notify-poll-result', {
      'groupId': groupId, 'pollId': pollId,
    });
  }

  static Future<void> _send(String endpoint, Map<String, String> payload) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return;
      final response = await http.post(Uri.parse('$_base$endpoint'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode >= 400) {
        debugPrint('Poll notification HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      debugPrint('Poll notification failed (poll remains saved): $e');
    }
  }
}
