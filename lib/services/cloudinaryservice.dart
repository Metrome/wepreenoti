// uploading, deleting, and downloading files with Cloudinary
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import "package:http/http.dart" as http;
import 'package:crypto/crypto.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:external_path/external_path.dart'; // ✅ For real Downloads folder

// =================== UPLOAD ===================
Future<bool> uploadToCloudinary(FilePickerResult? filePickerResult) async {
  if (filePickerResult == null || filePickerResult.files.isEmpty) {
    print("No file selected!");
    return false;
  }

  File file = File(filePickerResult.files.single.path!);

  String cloudName = dotenv.env['CLOUDINARY_CLOUD_NAME'] ?? '';

  // Use auto so Cloudinary detects type (image/video/raw)
  var uri = Uri.parse("https://api.cloudinary.com/v1_1/$cloudName/auto/upload");
  var request = http.MultipartRequest("POST", uri);

  var fileBytes = await file.readAsBytes();
  var multipartFile = http.MultipartFile.fromBytes(
    'file',
    fileBytes,
    filename: file.path.split("/").last,
  );

  request.files.add(multipartFile);
  request.fields['upload_preset'] = "y_pree_upload";

  var response = await request.send();
  var responseBody = await response.stream.bytesToString();
  print(responseBody);

  if (response.statusCode == 200) {
    var jsonResponse = jsonDecode(responseBody);
    Map<String, String> requiredData = {
      "name": filePickerResult.files.first.name,
      "id": jsonResponse["public_id"],
      "extension": filePickerResult.files.first.extension ?? '',
      "size": jsonResponse["bytes"].toString(),
      "url": jsonResponse["secure_url"],
      "created_at": jsonResponse["created_at"],
    };

    await databaseService().saveUploadedFilesData(requiredData);
    print("Upload successful!");
    return true;
  } else {
    print("Upload failed with status: ${response.statusCode}");
    return false;
  }
}

databaseService() {
}

// =================== DELETE ===================
Future<bool> deleteFromCloudinary(String publicId) async {
  String cloudName = dotenv.env['CLOUDINARY_CLOUD_NAME'] ?? '';
  String apiKey = dotenv.env['CLOUDINARY_API_KEY'] ?? '';
  String apiSecret = dotenv.env['CLOUDINARY_SECRET_KEY'] ?? '';

  int timestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  // Correct signature string
  String toSign = 'public_id=$publicId&timestamp=$timestamp';
  var bytes = utf8.encode('$toSign$apiSecret');
  var digest = sha1.convert(bytes);
  String signature = digest.toString();

  var uri = Uri.parse('https://api.cloudinary.com/v1_1/$cloudName/auto/destroy/');

  var response = await http.post(
    uri,
    body: {
      'public_id': publicId,
      'timestamp': timestamp.toString(),
      'api_key': apiKey,
      'signature': signature,
    },
  );

  if (response.statusCode == 200) {
    var responseBody = jsonDecode(response.body);
    print(responseBody);
    if (responseBody['result'] == 'ok') {
      print("File deleted successfully.");
      return true;
    } else {
      print("Failed to delete the file.");
      return false;
    }
  } else {
    print("Failed to delete the file, status: ${response.statusCode} : ${response.reasonPhrase}");
    return false;
  }
}

// =================== DOWNLOAD ===================
Future<bool> downloadFileFromCloudinary(String url, String fileName) async {
  try {
    // Request storage permission
    var status = await Permission.storage.request();
    var manageStatus = await Permission.manageExternalStorage.request();
    if (status != PermissionStatus.granted || manageStatus != PermissionStatus.granted) {
      await openAppSettings();
      return false;
    }

    // ✅ Get actual Downloads directory path
    String downloadsPath = await ExternalPath.getExternalStoragePublicDirectory(
      ExternalPath.DIRECTORY_DOWNLOAD,
    );
    String filePath = "$downloadsPath/$fileName";

    // Download file
    var response = await http.get(Uri.parse(url));
    if (response.statusCode == 200) {
      File file = File(filePath);
      await file.writeAsBytes(response.bodyBytes);
      print("File downloaded successfully! Saved at: $filePath");
      return true;
    } else {
      print("Failed to download file. Status code: ${response.statusCode}");
      return false;
    }
  } catch (e) {
    print("Error downloading file: $e");
    return false;
  }
}