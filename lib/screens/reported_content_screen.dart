import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/report_service.dart';
import '../services/content_moderation_service.dart';

class ReportedContentScreen extends StatefulWidget {
  final String passcode;
  const ReportedContentScreen({super.key, required this.passcode});

  @override
  State<ReportedContentScreen> createState() => _ReportedContentScreenState();
}

class _ReportedContentScreenState extends State<ReportedContentScreen> {
  final _reports = <Map<String, dynamic>>[];
  String? _next;
  String? _error;
  bool _loading = false;
  String? _savingId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    if (_loading || _savingId != null || (more && _next == null)) return;
    setState(() { _loading = true; _error = null; });
    try {
      final result = await ReportService.request('/developer/reports',
          passcode: widget.passcode,
          query: {if (more && _next != null) 'after': _next!});
      if (!mounted) return;
      final incoming = (result['items'] as List).map((e) => Map<String, dynamic>.from(e as Map));
      setState(() {
        if (!more) _reports.clear();
        for (final item in incoming) {
          if (!_reports.any((old) => old['id'] == item['id'])) _reports.add(item);
        }
        _next = result['next'] as String?;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setStatus(Map<String, dynamic> report, String status) async {
    if (_savingId != null || _loading) return;
    setState(() { _savingId = report['id'].toString(); _error = null; });
    try {
      await ReportService.request('/developer/reports',
          passcode: widget.passcode,
          body: {'id': report['id'], 'status': status});
      if (!mounted) return;
      setState(() => report['status'] = status);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Report updated.')));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _savingId = null);
    }
  }

  Future<void> _remove(Map<String, dynamic> report, {bool retry = false}) async {
    if (_savingId != null || _loading) return;
    final target = _map(report['target']);
    final path = (target['path'] ?? '').toString();
    final label = (target['kind'] ?? 'content').toString();
    final reason = retry ? 'Retry child cleanup' : await ContentModerationService.confirm(
        context, target: path, label: label);
    if (!mounted || reason == null || _savingId != null || _loading) return;
    setState(() { _savingId = report['id'].toString(); _error = null; });
    try {
      final result = await ContentModerationService.remove(
          passcode: widget.passcode, reportId: report['id'].toString(), reason: reason);
      if (!mounted) return;
      final cleanupPending = result['cleanupPending'] == true;
      setState(() {
        for (final related in _reports) {
          final otherPath = _map(related['target'])['path']?.toString() ?? '';
          if (otherPath == path || otherPath.startsWith('$path/')) {
            related['removal'] = {
              'state': 'removed',
              'cleanupPending': otherPath == path && cleanupPending,
            };
          }
        }
        report['status'] = 'reviewed';
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          cleanupPending ? 'Content removed. Child cleanup needs retry.' : 'Content deleted.')));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _savingId = null);
    }
  }

  Map<String, dynamic> _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String,dynamic>{};

  String _label(dynamic value) {
    final text = value?.toString() ?? '';
    return text.isEmpty ? '' : text[0].toUpperCase() + text.substring(1);
  }

  Widget _card(Map<String, dynamic> report) {
    final target = _map(report['target']);
    final preview = _map(report['preview']);
    final removal = _map(report['removal']);
    final removalState = removal['state']?.toString() ?? 'unsupported';
    final removed = removalState == 'removed';
    final unavailable = removalState == 'unavailable';
    final cleanupPending = removal['cleanupPending'] == true;
    final status = removed ? 'removed' : unavailable ? 'unavailable' : report['status']?.toString() ?? 'pending';
    final reason = ReportService.reasons[target['reason']] ?? _label(target['reason']);
    final stamp = report['createdAt'] is num ? (report['createdAt'] as num).toInt() : 0;
    final time = stamp > 0 ? DateTime.fromMillisecondsSinceEpoch(stamp).toLocal() : null;
    final rawMedia = preview['media'];
    final media = rawMedia is List ? rawMedia.map(_map).where((x) => x['url'] is String).toList() : <Map<String,dynamic>>[];
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(_label(target['kind']), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold))),
            Chip(label: Text(_label(status)), visualDensity: VisualDensity.compact),
          ]),
          Text(reason, style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w700)),
          if (time != null) Text(time.toString().substring(0,16), style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
          Text((preview['title'] ?? 'Reported item').toString(), style: theme.textTheme.titleMedium),
          if ((preview['text'] ?? '').toString().isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 4), child: SelectableText(preview['text'].toString())),
          if (media.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(spacing: 8, runSpacing: 4, children: [
                for (int i = 0; i < media.length; i++)
                  OutlinedButton.icon(
                    icon: Icon(media[i]['type'] == 'video' ? Icons.play_circle_outline : Icons.image_outlined),
                    label: Text('View media ${i+1}'),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => ReportMediaDialog(url: media[i]['url'].toString(), video: media[i]['type'] == 'video'),
                    ),
                  ),
              ]),
            ),
          const SizedBox(height: 8),
          Text('Recorded target', style: theme.textTheme.labelMedium),
          Row(children: [
            Expanded(child: SelectableText((target['path'] ?? '').toString(), style: theme.textTheme.bodySmall)),
            IconButton(
              tooltip: 'Copy target path',
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: (target['path'] ?? '').toString()));
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Target path copied.')));
              },
              icon: const Icon(Icons.copy, size: 18),
            ),
          ]),
          const Divider(),
          if (_savingId == report['id']) const LinearProgressIndicator(),
          Wrap(spacing: 8, children: [
            if (removalState == 'available')
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: theme.colorScheme.error),
                onPressed: _savingId != null || _loading ? null : () => _remove(report),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete content'),
              ),
            if (removed && cleanupPending)
              OutlinedButton(
                onPressed: _savingId != null || _loading ? null : () => _remove(report, retry: true),
                child: const Text('Retry child cleanup'),
              ),
            if (!removed && !unavailable) ...[
              if (status == 'pending') ...[
                FilledButton.tonal(onPressed: _savingId != null || _loading ? null : () => _setStatus(report,'reviewed'), child: const Text('Mark reviewed')),
                OutlinedButton(onPressed: _savingId != null || _loading ? null : () => _setStatus(report,'dismissed'), child: const Text('Dismiss')),
              ] else
                OutlinedButton(onPressed: _savingId != null || _loading ? null : () => _setStatus(report,'pending'), child: const Text('Reopen')),
            ],
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Reported Content'), actions: [
        IconButton(tooltip: 'Refresh reports', onPressed: _loading || _savingId != null ? null : () => _load(), icon: const Icon(Icons.refresh)),
      ]),
      body: SafeArea(child: Column(children: [
        if (_loading) const LinearProgressIndicator(color: ThemeProvider.peach),
        if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Row(children: [
          Expanded(child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          TextButton(onPressed: _loading ? null : () => _load(), child: const Text('Retry')),
        ])),
        Expanded(child: _reports.isEmpty && !_loading
            ? Center(child: Text(_error == null ? 'No reports to review.' : 'Reports could not be loaded.'))
            : ListView.builder(
          itemCount: _reports.length + (_next != null ? 1 : 0),
          itemBuilder: (context, index) {
            if (index == _reports.length) {
              return Padding(padding: const EdgeInsets.all(16), child: OutlinedButton(
                  onPressed: _loading || _savingId != null ? null : () => _load(more: true),
                  child: const Text('Load more reports')));
            }
            return _card(_reports[index]);
          },
        )),
      ])),
    );
  }
}

class ReportMediaDialog extends StatefulWidget {
  final String url;
  final bool video;
  const ReportMediaDialog({required this.url, required this.video});
  @override
  State<ReportMediaDialog> createState() => ReportMediaDialogState();
}

class ReportMediaDialogState extends State<ReportMediaDialog> {
  VideoPlayerController? _video;
  String? _error;
  @override
  void initState() {
    super.initState();
    if (widget.video) _initVideo();
  }

  Future<void> _initVideo() async {
    try {
      final controller = VideoPlayerController.networkUrl(Uri.parse(widget.url));
      _video = controller;
      await controller.initialize();
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _error = 'Media is no longer available or cannot be played.');
    }
  }

  @override
  void dispose() {
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;
    return AlertDialog(
      title: const Text('Content preview'),
      content: SizedBox(width: 500, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (_error != null) Text(_error!)
        else if (widget.video) ...[
          if (video == null || !video.value.isInitialized) const Center(child: CircularProgressIndicator())
          else ...[
            AspectRatio(aspectRatio: video.value.aspectRatio > 0 ? video.value.aspectRatio : 16/9, child: VideoPlayer(video)),
            TextButton.icon(icon: Icon(video.value.isPlaying ? Icons.pause : Icons.play_arrow),
                label: Text(video.value.isPlaying ? 'Pause' : 'Play'),
                onPressed: () async {
                  if (video.value.isPlaying) { await video.pause(); } else { await video.play(); }
                  if (mounted) setState(() {});
                }),
          ]
        ] else Image.network(widget.url, fit: BoxFit.contain, errorBuilder: (_,__,___) => const Text('Media is no longer available.')),
        const SizedBox(height: 8),
        TextButton.icon(onPressed: () => Clipboard.setData(ClipboardData(text: widget.url)), icon: const Icon(Icons.copy), label: const Text('Copy media URL')),
      ]))),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}
