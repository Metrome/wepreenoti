import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

class ReportTarget {
  final String collection;
  final String id;
  final String? commentId;
  final String? replyId;

  const ReportTarget({
    required this.collection,
    required this.id,
    this.commentId,
    this.replyId,
  });

  Map<String, dynamic> toJson() => {
    'collection': collection,
    'id': id,
    if (commentId != null) 'commentId': commentId,
    if (replyId != null) 'replyId': replyId,
  };
}

class ReportService {
  static const reasons = <String, String>{
    'harassment': 'Harassment',
    'nudity': 'Nudity',
    'spam': 'Spam',
    'threat': 'Threat',
    'misinformation': 'Misinformation',
  };

  static const _host = 'wepreenoti.onrender.com';

  static Future<Map<String, dynamic>> request(
      String path, {
        String? passcode,
        Map<String, String>? query,
        Map<String, dynamic>? body,
      }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Please sign in first.');
    final token = await user.getIdToken();
    if (token == null || FirebaseAuth.instance.currentUser?.uid != user.uid) {
      throw Exception('Your session changed. Please try again.');
    }
    final uri = Uri.https(_host, path, query);
    final headers = {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
      if (passcode != null) 'x-feature-passcode': passcode,
    };
    final response = await (body == null
        ? http.get(uri, headers: headers)
        : http.post(uri, headers: headers, body: jsonEncode(body)))
        .timeout(const Duration(seconds: 75));
    dynamic data;
    try { data = jsonDecode(response.body); } catch (_) {
      throw Exception('Reporting service is unavailable. Please try again.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300 ||
        data is! Map<String, dynamic>) {
      throw Exception(data is Map ? data['error'] ?? 'Request failed.' : 'Request failed.');
    }
    return data;
  }

  static Future<bool> submit(ReportTarget target, String reason) async {
    final result = await request('/reports', body: {
      ...target.toJson(), 'reason': reason,
    });
    return result['duplicate'] == true;
  }
}
