import 'package:flutter/material.dart';
import 'report_service.dart';

class ContentModerationService {
  static Future<Map<String, dynamic>> remove({
    required String passcode,
    required String reason,
    String? reportId,
    String? collection,
    String? id,
  }) async {
    final result = await ReportService.request(
      '/developer/remove-content',
      passcode: passcode,
      body: {
        'confirmed': true,
        'reason': reason,
        if (reportId != null) 'reportId': reportId,
        if (reportId == null) 'collection': collection,
        if (reportId == null) 'id': id,
      },
    );
    if (result['ok'] != true) {
      throw Exception('Removal was not confirmed. Refresh before trying again.');
    }
    return result;
  }

  static Future<String?> confirm(
      BuildContext context, {required String target, required String label}) {
    return showDialog<String>(
      context: context,
      builder: (_) => _RemovalDialog(target: target, label: label),
    );
  }
}

class _RemovalDialog extends StatefulWidget {
  final String target;
  final String label;
  const _RemovalDialog({required this.target, required this.label});

  @override
  State<_RemovalDialog> createState() => _RemovalDialogState();
}

class _RemovalDialogState extends State<_RemovalDialog> {
  final _reason = TextEditingController();
  bool get _valid => _reason.text.trim().isNotEmpty && _reason.text.trim().length <= 500;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text('Delete ${widget.label}?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('This will permanently remove the selected content from the app. Its child comments or replies will also be removed where applicable. This cannot be undone from the dashboard.'),
            const SizedBox(height: 12),
            Text(widget.target, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 16),
            TextField(
              controller: _reason,
              maxLength: 500,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Reason for removal',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: colors.error, foregroundColor: colors.onError),
          onPressed: !_valid ? null : () => Navigator.pop(context, _reason.text.trim()),
          child: const Text('Delete'),
        ),
      ],
    );
  }
}
