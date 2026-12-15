import 'dart:convert';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

class FeedbackService {
  static const _host = 'wepreenoti.onrender.com';
  static const categories = <String, String>{
    'general': 'General feedback',
    'bug': 'Bug report',
    'suggestion': 'Feature suggestion',
  };

  // Keep this ID when retrying the same message after a timeout.
  static String newRequestId() {
    final random = Random.secure();
    return List.generate(16,
            (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  static Future<Map<String, dynamic>> request(
      String path, {
        required String expectedUid,
        String? passcode,
        Map<String, String>? query,
        Map<String, dynamic>? body,
      }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.uid != expectedUid) {
      throw Exception('Your session changed. Please sign in again.');
    }
    final token = await user.getIdToken();
    if (token == null || FirebaseAuth.instance.currentUser?.uid != expectedUid) {
      throw Exception('Your session changed. Please sign in again.');
    }
    final uri = Uri.https(_host, path, query);
    final headers = {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
      if (passcode != null) 'x-feature-passcode': passcode,
    };
    final http.Response response;
    try {
      response = await (body == null
          ? http.get(uri, headers: headers)
          : http.post(uri, headers: headers, body: jsonEncode(body)))
          .timeout(const Duration(seconds: 75));
    } catch (_) {
      throw Exception('Could not connect to the feedback service. Please retry.');
    }
    if (FirebaseAuth.instance.currentUser?.uid != expectedUid) {
      throw Exception('Your session changed. Please sign in again.');
    }
    dynamic result;
    try {
      result = jsonDecode(response.body);
    } catch (_) {
      throw Exception('Feedback service is unavailable. Please try again.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300 ||
        result is! Map<String, dynamic>) {
      throw Exception(result is Map
          ? result['error'] ?? 'Feedback request failed.'
          : 'Feedback request failed.');
    }
    return result;
  }

  static Future<void> submit({
    required String uid,
    required String category,
    required String message,
    required String requestId,
  }) async {
    final result = await request('/feedback', expectedUid: uid, body: {
      'category': category,
      'message': message.trim(),
      'requestId': requestId,
    });
    if (result['ok'] != true) {
      throw Exception('Feedback was not confirmed. Please retry.');
    }
  }
}
