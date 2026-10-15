import 'dart:convert';
import 'dart:typed_data';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;

Future<XFile?> pickMedia(ImageSource source, {bool allowVideo = true}) async {
  final ImagePicker imagePicker = ImagePicker();
  if (allowVideo) {
    return await imagePicker.pickMedia();
  } else {
    return await imagePicker.pickImage(source: source);
  }
}

class CloudinaryUploader {
  static const String cloudName = 'dgawxp9ce';
  static const String uploadPreset = 'y_pree_upload';
  static const String imageApiUrl = 'https://api.cloudinary.com/v1_1/$cloudName/image/upload';
  static const String videoApiUrl = 'https://api.cloudinary.com/v1_1/$cloudName/video/upload';
  static const String rawApiUrl = 'https://api.cloudinary.com/v1_1/$cloudName/raw/upload';

  static Future<String?> uploadMedia(Uint8List mediaBytes, String mediaType) async {
    try {
      String apiUrl;
      String filename;
      
      if (mediaType == 'video') {
        apiUrl = videoApiUrl;
        filename = 'video_${DateTime.now().millisecondsSinceEpoch}.mp4';
      } else if (mediaType == 'auto' || mediaType == 'audio') {
        apiUrl = videoApiUrl; // video endpoint supports audio
        filename = 'audio_${DateTime.now().millisecondsSinceEpoch}.m4a';
      } else {
        apiUrl = imageApiUrl;
        filename = 'image_${DateTime.now().millisecondsSinceEpoch}.jpg';
      }
      
      final request = http.MultipartRequest('POST', Uri.parse(apiUrl));
      request.fields['upload_preset'] = uploadPreset;
      request.files.add(http.MultipartFile.fromBytes(
        'file',
        mediaBytes,
        filename: filename,
      ));

      final response = await request.send();
      if (response.statusCode == 200) {
        final responseData = await http.Response.fromStream(response);
        final jsonData = jsonDecode(responseData.body);
        return jsonData['secure_url'] as String?;
      } else {
        throw Exception('Cloudinary upload failed: ${response.statusCode}');
      }
    } catch (e) {
      print('Cloudinary upload error: $e');
      return null;
    }
  }
}