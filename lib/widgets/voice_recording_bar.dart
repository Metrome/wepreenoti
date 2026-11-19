import 'dart:async';
import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';

/// Compact recording controls shared by direct messages and group chats.
class VoiceRecordingBar extends StatefulWidget {
  const VoiceRecordingBar({
    super.key,
    required this.startedAt,
    required this.onCancel,
    required this.onSend,
    this.busy = false,
  });

  final DateTime startedAt;
  final VoidCallback onCancel;
  final VoidCallback onSend;
  final bool busy;

  @override
  State<VoiceRecordingBar> createState() => _VoiceRecordingBarState();
}

class _VoiceRecordingBarState extends State<VoiceRecordingBar> {
  Timer? _ticker;
  late Duration _elapsed;

  @override
  void initState() {
    super.initState();
    _elapsed = DateTime.now().difference(widget.startedAt);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _elapsed = DateTime.now().difference(widget.startedAt));
      }
    });
  }

  @override
  void didUpdateWidget(covariant VoiceRecordingBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.startedAt != widget.startedAt) {
      _elapsed = DateTime.now().difference(widget.startedAt);
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final seconds = _elapsed.inSeconds.clamp(0, 359999);
    final time = '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final foreground = dark ? Colors.white : const Color(0xFF252525);

    return Container(
      height: 52,
      padding: const EdgeInsets.fromLTRB(10, 4, 5, 4),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF262626) : Colors.white,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: const Color(0xFFE85A5A).withOpacity(0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.fiber_manual_record, size: 13, color: Color(0xFFE24949)),
          const SizedBox(width: 6),
          Text(time, style: TextStyle(color: foreground, fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()])),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.busy ? 'Finishing…' : 'Recording voice note',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: foreground.withOpacity(0.7), fontSize: 12),
            ),
          ),
          IconButton(
            tooltip: 'Cancel and discard recording',
            icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFE24949)),
            onPressed: widget.busy ? null : widget.onCancel,
            constraints: const BoxConstraints(minHeight: 40, minWidth: 40),
            padding: EdgeInsets.zero,
          ),
          const SizedBox(width: 2),
          Material(
            color: const Color(0xFF98A869),
            borderRadius: BorderRadius.circular(22),
            child: InkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: widget.busy ? null : widget.onSend,
              child: SizedBox(
                height: 40,
                width: 40,
                child: widget.busy
                    ? const Padding(
                  padding: EdgeInsets.all(11),
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
                    : const Icon(Icons.send_rounded, color: Colors.white, size: 20),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
