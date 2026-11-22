import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Best-effort notification after a follow succeeds. The follow itself
/// is authoritative in Firestore; the backend verifies it and rate-limits pushes.
class FollowPushService {
  static const String _endpoint =
      'https://wepreenoti.onrender.com/notify-follow';

  static Future<void> send({required String followedId}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || followedId.isEmpty || followedId == user.uid) return;

    try {
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return;
      final response = await http.post(
        Uri.parse(_endpoint),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'followedId': followedId}),
      ).timeout(const Duration(seconds: 12));

      if (response.statusCode >= 400) {
        debugPrint('Follow push: HTTP ${response.statusCode}: ${response.body}');
      } else {
        debugPrint('Follow push result: ${response.body}');
      }
    } catch (error) {
      debugPrint('Follow push unavailable: $error');
    }
  }
}
