import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_native_video_trimmer/flutter_native_video_trimmer.dart';
import 'package:video_player/video_player.dart';
import '../providers/theme_provider.dart';

const loopMaxDuration = Duration(seconds: 30);

Future<Duration> validateLoopFile(File file) async {
  if (!await file.exists() || await file.length() == 0) {
    throw StateError('The video file is missing or empty.');
  }
  final player = VideoPlayerController.file(file);
  try {
    await player.initialize();
    final duration = player.value.duration;
    if (duration <= Duration.zero || duration > loopMaxDuration) {
      throw StateError('The exported loop must be between 0 and 30 seconds.');
    }
    return duration;
  } finally {
    await player.dispose();
  }
}

class LoopTrimResult {
  final File file;
  final bool temporary;
  const LoopTrimResult(this.file, {required this.temporary});

  Future<void> cleanup() async {
    if (!temporary) return;
    try {
      if (await file.exists()) await file.delete();
      if (await file.parent.exists()) await file.parent.delete();
    } catch (e) {
      debugPrint('Loop cache cleanup: $e');
    }
  }
}

class LoopTrimScreen extends StatefulWidget {
  final File source;
  const LoopTrimScreen({super.key, required this.source});

  @override
  State<LoopTrimScreen> createState() => _LoopTrimScreenState();
}

class _LoopTrimScreenState extends State<LoopTrimScreen> {
  late final VideoPlayerController _player;
  bool _ready = false;
  bool _saving = false;
  bool _seeking = false;
  bool _playing = false;
  String? _error;
  int _total = 0;
  double _start = 0;
  double _end = 0;

  int get _max => loopMaxDuration.inMilliseconds;
  double get _minimum => math.min(250, _total).toDouble();

  @override
  void initState() {
    super.initState();
    _player = VideoPlayerController.file(widget.source);
    _init();
  }

  Future<void> _init() async {
    try {
      await _player.initialize();
      if (!mounted) return;
      _total = _player.value.duration.inMilliseconds;
      if (_total <= 0) throw StateError('Video duration unavailable.');
      _end = math.min(_max, _total).toDouble();
      _player.addListener(_onPosition);
      setState(() => _ready = true);
    } catch (e) {
      if (mounted) setState(() => _error = 'Cannot open this video. Try another file.');
    }
  }

  void _onPosition() {
    if (!mounted || !_ready || _saving || _seeking) return;
    if ((_playing || _player.value.isPlaying) &&
        _player.value.position.inMilliseconds >= _end) {
      _stopAtEnd();
    }
    if (_playing != _player.value.isPlaying) {
      setState(() => _playing = _player.value.isPlaying);
    }
  }

  Future<void> _stopAtEnd() async {
    if (_seeking) return;
    _seeking = true;
    try {
      await _player.pause();
      if (mounted) await _player.seekTo(Duration(milliseconds: _start.round()));
    } catch (e) {
      debugPrint('Loop preview: $e');
    } finally {
      _seeking = false;
      if (mounted) setState(() => _playing = false);
    }
  }

  Future<void> _seek(double value) async {
    if (_saving) return;
    try {
      await _player.pause();
      if (mounted) await _player.seekTo(Duration(milliseconds: value.round()));
    } catch (e) {
      debugPrint('Loop seek: $e');
    }
  }

  void _changeRange(RangeValues range) {
    final movedStart = (range.start - _start).abs() > (range.end - _end).abs();
    double start = range.start;
    double end = range.end;
    if (movedStart) {
      start = start.clamp(math.max(0.0, end - _max), math.max(0.0, end - _minimum)).toDouble();
    } else {
      end = end.clamp(start + _minimum, math.min(_total.toDouble(), start + _max)).toDouble();
    }
    setState(() { _start = start; _end = end; _error = null; });
  }

  // Move the entire selected section without changing its length.
  void _moveRange(double start) {
    final length = _end - _start;
    setState(() { _start = start; _end = start + length; _error = null; });
  }

  Future<void> _toggle() async {
    if (_saving || _seeking) return;
    try {
      if (_player.value.isPlaying) {
        await _player.pause();
      } else {
        final pos = _player.value.position.inMilliseconds;
        if (pos < _start || pos >= _end) {
          await _player.seekTo(Duration(milliseconds: _start.round()));
        }
        if (mounted) await _player.play();
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Unable to play the selected section.');
    }
  }

  Future<void> _save() async {
    if (!_ready || _saving) return;
    final start = _start.round();
    final end = _end.round();
    if (start < 0 || end > _total || end <= start || end - start > _max) return;
    setState(() { _saving = true; _error = null; });
    LoopTrimResult? result;
    try {
      await _player.pause();
      if (start == 0 && end == _total && _total <= _max) {
        result = LoopTrimResult(widget.source, temporary: false);
      } else {
        final trimmer = VideoTrimmer();
        await trimmer.loadVideo(widget.source.path);
        final path = await trimmer.trimVideo(startTimeMs: start, endTimeMs: end);
        if (path == null || path.isEmpty || File(path).absolute.path == widget.source.absolute.path) {
          throw StateError('No trimmed video was created.');
        }
        // Own a unique output so re-editing cannot overwrite the previous clip.
        final nativeFile = File(path);
        final directory = await Directory.systemTemp.createTemp('wepree_loop_');
        final name = path.split(Platform.pathSeparator).last;
        final output = File('${directory.path}${Platform.pathSeparator}$name');
        result = LoopTrimResult(output, temporary: true);
        try {
          await nativeFile.copy(output.path);
        } finally {
          try { await nativeFile.delete(); } catch (_) {}
        }
      }
      await validateLoopFile(result.file);
      if (!mounted) {
        await result.cleanup();
        return;
      }
      Navigator.of(context).pop(result);
    } catch (e) {
      await result?.cleanup();
      if (mounted) setState(() {
        _saving = false;
        _error = 'Could not export a valid 30-second loop. Try a slightly shorter section or another video.';
      });
    }
  }

  String _time(double ms) {
    final tenths = (ms / 100).floor();
    final minutes = tenths ~/ 600;
    final seconds = (tenths ~/ 10) % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}.${tenths % 10}';
  }

  @override
  void dispose() {
    _player.removeListener(_onPosition);
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = ThemeProvider.peach;
    final canMove = _total - (_end - _start) > 0.01;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Edit loop')),
        body: SafeArea(
          child: !_ready
              ? Center(child: _error == null
              ? const CircularProgressIndicator()
              : Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
              : Column(
            children: [
              Expanded(
                child: ColoredBox(
                  color: Colors.black,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: _player.value.aspectRatio > 0 ? _player.value.aspectRatio : 16 / 9,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          VideoPlayer(_player),
                          IconButton.filled(
                            tooltip: _playing ? 'Pause preview' : 'Play selected section',
                            onPressed: _saving ? null : _toggle,
                            icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .58),
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          const Expanded(child: Text('Select your clip', style: TextStyle(fontWeight: FontWeight.bold))),
                          Text('${((_end - _start) / 1000).toStringAsFixed(1)} / 30 s',
                              style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.bold)),
                        ]),
                        const SizedBox(height: 4),
                        const Text('Drag either handle to trim. Slide the section to select another part of the video.'),
                        RangeSlider(
                          values: RangeValues(_start, _end),
                          max: _total.toDouble(),
                          activeColor: accent,
                          labels: RangeLabels(_time(_start), _time(_end)),
                          onChangeStart: _saving ? null : (_) { _player.pause(); },
                          onChanged: _saving ? null : _changeRange,
                          onChangeEnd: _saving ? null : (_) => _seek(_start),
                        ),
                        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                          Text('Start ${_time(_start)}'),
                          Text('End ${_time(_end)}'),
                        ]),
                        if (canMove) ...[
                          const SizedBox(height: 8),
                          const Text('Move selection'),
                          Slider(
                            value: _start.clamp(0.0, _total - (_end - _start)).toDouble(),
                            max: _total - (_end - _start),
                            activeColor: accent,
                            onChangeStart: _saving ? null : (_) { _player.pause(); },
                            onChanged: _saving ? null : _moveRange,
                            onChangeEnd: _saving ? null : (_) => _seek(_start),
                          ),
                        ],
                        if (_error != null)
                          Text(_error!, style: TextStyle(color: scheme.error)),
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          onPressed: _saving ? null : _save,
                          icon: _saving
                              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.check),
                          label: Text(_saving ? 'Preparing clip…' : 'Use this clip'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
