import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:wepree_beta_3/services/report_service.dart';

Future<void> showReportDialog(BuildContext context, ReportTarget target) async {
  if (FirebaseAuth.instance.currentUser == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Please sign in to report content.')),
    );
    return;
  }
  final reporterUid = FirebaseAuth.instance.currentUser!.uid;
  final messenger = ScaffoldMessenger.of(context);
  final result = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ReportDialog(target: target, reporterUid: reporterUid),
  );
  if (result != null && messenger.mounted) {
    messenger.showSnackBar(SnackBar(content: Text(result)));
  }
}

class _ReportDialog extends StatefulWidget {
  final ReportTarget target;
  final String reporterUid;
  const _ReportDialog({required this.target, required this.reporterUid});
  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  String? _reason;
  String? _error;
  bool _sending = false;

  Future<void> _send() async {
    if (_sending || _reason == null) return;
    if (FirebaseAuth.instance.currentUser?.uid != widget.reporterUid) {
      setState(() => _error = 'Your account changed. Reopen this report.');
      return;
    }
    setState(() { _sending = true; _error = null; });
    try {
      final duplicate = await ReportService.submit(widget.target, _reason!);
      if (mounted) Navigator.pop(context, duplicate
          ? 'You have already reported this item for that reason.'
          : 'Report sent. Thank you for letting us know.');
    } catch (e) {
      if (mounted) setState(() {
        _sending = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_sending,
    child: AlertDialog(
      title: const Text('Report'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Align(alignment: Alignment.centerLeft,
              child: Text('Why are you reporting this?')),
          for (final reason in ReportService.reasons.entries)
            RadioListTile<String>(
              contentPadding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              title: Text(reason.value),
              value: reason.key,
              groupValue: _reason,
              onChanged: _sending ? null : (value) => setState(() => _reason = value),
            ),
          if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (_sending) const LinearProgressIndicator(),
        ]),
      ),
      actions: [
        TextButton(onPressed: _sending ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _sending || _reason == null ? null : _send,
            child: Text(_sending ? 'Sending...' : 'Send report')),
      ],
    ),
  );
}

/// A reusable overflow menu. Edit and delete remain available where permitted.
class ReportMenu extends StatelessWidget {
  final ReportTarget target;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final Color? color;
  final Color? backgroundColor;
  final double size;
  const ReportMenu({
    super.key,
    required this.target,
    this.onEdit,
    this.onDelete,
    this.color,
    this.backgroundColor,
    this.size = 22,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'More options',
      padding: EdgeInsets.zero,
      icon: Icon(Icons.more_horiz_rounded, color: color, size: size),
      style: IconButton.styleFrom(backgroundColor: backgroundColor, minimumSize: const Size(40, 40), padding: EdgeInsets.zero),
      onSelected: (action) {
        if (!context.mounted) return;
        if (action == 'report') {
          showReportDialog(context, target);
        } else if (action == 'edit') {
          onEdit?.call();
        } else if (action == 'delete') {
          onDelete?.call();
        }
      },
      itemBuilder: (_) => [
        if (onEdit != null)
          const PopupMenuItem(value: 'edit', child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.edit_outlined), title: Text('Edit'))),
        if (onDelete != null)
          const PopupMenuItem(value: 'delete', child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.delete_outline, color: Colors.redAccent), title: Text('Delete'))),
        const PopupMenuItem(value: 'report', child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.flag_outlined), title: Text('Report'))),
      ],
    );
  }
}
