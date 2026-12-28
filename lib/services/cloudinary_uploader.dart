
import 'dart:convert';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:firebase_auth/firebase_auth.dart';

Future<XFile?> pickMedia(
ImageSource source, {
bool allowVideo = true,
}) async {
final ImagePicker imagePicker = ImagePicker();

if (allowVideo) {
return await imagePicker.pickMedia();
} else {
return await imagePicker.pickImage(source: source);
}
}

class CloudflareUploader {
// Replace this with your actual Cloudflare Worker URL.
static const String workerUrl =
'wepree-media-api.k3ynot6.workers.dev';

static const int maxUploadSize = 100 * 1024 * 1024;

static Future<String?> uploadMedia(
Uint8List mediaBytes,
String mediaType, {
String category = 'posts',
String? filename,
}) async {
try {
final user = FirebaseAuth.instance.currentUser;

if (user == null) {
throw Exception('User is not signed in.');
}

const allowedCategories = {
'profile',
'posts',
'chats',
'groups',
'loops',
};

if (!allowedCategories.contains(category)) {
throw Exception('Invalid media category.');
}

if (mediaBytes.isEmpty || mediaBytes.length > maxUploadSize) {
throw Exception('Invalid file size or file exceeds 100 MB.');
}

final token = await user.getIdToken();

if (token == null) {
throw Exception('Could not obtain Firebase authentication token.');
}

final String contentType;
final String extension;

switch (mediaType.toLowerCase()) {
case 'video':
contentType = 'video/mp4';
extension = 'mp4';
break;
case 'audio':
case 'auto':
contentType = 'audio/mp4';
extension = 'm4a';
break;
default:
contentType = 'image/jpeg';
extension = 'jpg';
}

final safeFilename = (filename ??
'${mediaType}_${DateTime.now().millisecondsSinceEpoch}.$extension')
.split(RegExp(r'[/\\]'))
.last
.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

final uri = Uri.parse('$workerUrl/upload');

final response = await http.post(
uri,
headers: {
'Authorization': 'Bearer $token',
'Content-Type': contentType,
'Content-Length': mediaBytes.length.toString(),
'X-Media-Category': category,
'X-File-Name': safeFilename,
},
body: mediaBytes,
);

final responseData = jsonDecode(response.body);

if (response.statusCode == 201 &&
responseData['success'] == true) {
return responseData['url'] as String?;
}

throw Exception(
responseData['error'] ?? 'Cloudflare upload failed.',
);
} catch (e) {
print('Cloudflare upload error: $e');
return null;
}
}
}

