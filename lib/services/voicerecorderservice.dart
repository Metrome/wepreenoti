import 'dart:io';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

class VoiceRecorderService {
  final _audioRecorder = AudioRecorder();
  String? _path;

  Future<bool> startRecording() async {
    final status = await Permission.microphone.request();
    if (status != PermissionStatus.granted) return false;

    final dir = await getTemporaryDirectory();
    _path = '${dir.path}/voice_note_${DateTime.now().millisecondsSinceEpoch}.m4a';

    await _audioRecorder.start(const RecordConfig(), path: _path!);
    return true;
  }

  Future<String?> stopRecording() async {
    final path = await _audioRecorder.stop();
    return path;
  }

  Future<void> dispose() async {
    await _audioRecorder.dispose();
  }
}
