import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

class FeaturedContentService {
  static Future<Map<String, dynamic>> request(String path, {
    String? passcode, Map<String, dynamic>? body,
    Map<String, String>? query,
  }) async {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    if (token == null) throw Exception('Sign in first.');
    final uri = Uri.https('wepreenoti.onrender.com', path, query);
    final headers = {'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
      if (passcode != null) 'X-Feature-Passcode': passcode};
    final result = await (body == null ? http.get(uri, headers: headers)
        : http.post(uri, headers: headers, body: jsonEncode(body)))
        .timeout(const Duration(seconds: 25));
    final data = Map<String, dynamic>.from(jsonDecode(result.body) as Map);
    if (result.statusCode < 200 || result.statusCode >= 300) {
      throw Exception(data['error'] ?? 'Request failed.');
    }
    return data;
  }
}
