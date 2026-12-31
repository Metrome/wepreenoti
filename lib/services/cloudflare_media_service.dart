import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

class CloudflareMediaService {
  CloudflareMediaService({
    FirebaseAuth? auth,
    http.Client? client,
  })  : _auth = auth ?? FirebaseAuth.instance,
        _client = client ?? http.Client();

  final FirebaseAuth _auth;
  final http.Client _client;

  static const String workerUrl =
      'https://wepree-media-api.k3ynot6.workers.dev';

  static const int maxUploadSize = 100 * 1024 * 1024;

  static const Set<String> allowedCategories = {
    'profile',
    'posts',
    'chats',
    'groups',
    'loops',
    'stories',
  };

  /// Upload a local file and return its HTTPS URL for an existing media field.
  /// The full uploadFile API remains available when the storage key is needed.
  static Future<String> uploadUrl(
      File file, {
        required String category,
      }) async {
    final service = CloudflareMediaService();
    try {
      final result = await service.uploadFile(file, category: category);
      final rawUrl = result['url'];
      if (rawUrl is! String) {
        throw StateError('Cloudflare upload did not return a media URL.');
      }
      final url = rawUrl.trim();
      final parsed = Uri.tryParse(url);
      if (parsed == null || parsed.scheme != 'https' || parsed.host.isEmpty) {
        throw StateError('Cloudflare upload did not return a valid HTTPS URL.');
      }
      return url;
    } finally {
      service.dispose();
    }
  }

  String _contentTypeFor(File file) {
    final extension = file.path.split('.').last.toLowerCase();

    const types = <String, String>{
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'png': 'image/png',
      'webp': 'image/webp',
      'gif': 'image/gif',
      'heic': 'image/heic',
      'heif': 'image/heif',
      'mp4': 'video/mp4',
      'mov': 'video/quicktime',
      'webm': 'video/webm',
      'm4v': 'video/x-m4v',
      'mp3': 'audio/mpeg',
      'm4a': 'audio/mp4',
      'wav': 'audio/wav',
      'aac': 'audio/aac',
      'pdf': 'application/pdf',
    };

    final type = types[extension];
    if (type == null) {
      throw UnsupportedError('Unsupported file extension: .$extension');
    }
    return type;
  }

  Future<String> _getIdToken() async {
    final user = _auth.currentUser;
    if (user == null) {
      throw StateError('User is not logged in.');
    }

    final token = await user.getIdToken();
    if (token == null || token.isEmpty) {
      throw StateError('Could not obtain Firebase authentication token.');
    }
    return token;
  }

  Future<Map<String, dynamic>> uploadFile(
      File file, {
        required String category,
      }) async {
    if (!allowedCategories.contains(category)) {
      throw ArgumentError.value(category, 'category', 'Invalid media category');
    }

    if (!await file.exists()) {
      throw FileSystemException('File does not exist', file.path);
    }

    // Reject oversized files before reading them into memory.
    final length = await file.length();
    if (length == 0 || length > maxUploadSize) {
      throw StateError('File must be larger than 0 bytes and no more than 100 MB.');
    }

    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > maxUploadSize) {
      throw StateError('File must be larger than 0 bytes and no more than 100 MB.');
    }

    final token = await _getIdToken();
    final contentType = _contentTypeFor(file);
    final originalName = file.path.split(Platform.pathSeparator).last;
    final safeHeaderName =
    originalName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

    final response = await _client
        .post(
      Uri.parse('$workerUrl/upload'),
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': contentType,
        'Content-Length': bytes.length.toString(),
        'X-Media-Category': category,
        'X-File-Name': safeHeaderName,
      },
      body: bytes,
    )
        .timeout(const Duration(minutes: 5));

    Map<String, dynamic> data;
    try {
      data = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw Exception(
        'Cloudflare returned an invalid response (${response.statusCode}).',
      );
    }

    if (response.statusCode != 201 || data['success'] != true) {
      throw Exception(data['error'] ?? 'Cloudflare upload failed.');
    }

    return {
      'url': data['url'],
      'key': data['key'],
      'contentType': data['contentType'] ?? contentType,
      'size': data['size'] ?? bytes.length,
      'name': originalName,
    };
  }

  Future<void> deleteFile(String key) async {
    if (key.trim().isEmpty) return;

    final token = await _getIdToken();
    final response = await _client
        .post(
      Uri.parse('$workerUrl/delete'),
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'key': key}),
    )
        .timeout(const Duration(seconds: 30));

    Map<String, dynamic> data;
    try {
      data = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw Exception(
        'Cloudflare returned an invalid delete response (${response.statusCode}).',
      );
    }

    if (response.statusCode != 200 || data['success'] != true) {
      throw Exception(data['error'] ?? 'Cloudflare delete failed.');
    }
  }

  void dispose() {
    _client.close();
  }
}
