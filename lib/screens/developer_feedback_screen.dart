import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../providers/theme_provider.dart';
import '../services/feedback_service.dart';

class DeveloperFeedbackScreen extends StatefulWidget {
  final String passcode;
  const DeveloperFeedbackScreen({super.key, required this.passcode});

  @override
  State<DeveloperFeedbackScreen> createState() => _DeveloperFeedbackScreenState();
}

class _DeveloperFeedbackScreenState extends State<DeveloperFeedbackScreen> {
  final _uid = FirebaseAuth.instance.currentUser?.uid;
  final _items = <Map<String, dynamic>>[];
  StreamSubscription<User?>? _authSub;
  bool _sessionEnded = false;
  bool _loading = false;
  String? _savingId;
  String? _error;
  String? _next;

  bool get _busy => _loading || _savingId != null;

  @override
  void initState() {
    super.initState();
    _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (!mounted || user?.uid == _uid || _sessionEnded) return;
      setState(() {
        _sessionEnded = true;
        _items.clear();
        _next = null;
        _loading = false;
        _savingId = null;
        _error = null;
      });
    });
    if (_uid == null) {
      _sessionEnded = true;
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    final uid = _uid;
    if (uid == null || _sessionEnded || _busy || (more && _next == null)) return;
    setState(() { _loading = true; _error = null; });
    try {
      final result = await FeedbackService.request('/developer/feedback',
          expectedUid: uid, passcode: widget.passcode,
          query: {if (more && _next != null) 'after': _next!});
      if (!mounted || _sessionEnded) return;
      final incoming = (result['items'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map)).toList();
      setState(() {
        if (!more) _items.clear();
        final ids = _items.map((item) => item['id']).toSet();
        _items.addAll(incoming.where((item) => ids.add(item['id'])));
        _next = result['next'] as String?;
      });
    } catch (e) {
      if (mounted && !_sessionEnded) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted && !_sessionEnded) setState(() => _loading = false);
    }
  }

  Future<void> _update(Map<String, dynamic> item, String status) async {
    final uid = _uid;
    if (uid == null || _sessionEnded || _busy) return;
    setState(() { _savingId = item['id'].toString(); _error = null; });
    try {
      final result = await FeedbackService.request('/developer/feedback',
          expectedUid: uid, passcode: widget.passcode,
          body: {'id': item['id'], 'status': status});
      if (result['ok'] != true || result['status'] != status) {
        throw Exception('Status update was not confirmed.');
      }
      if (!mounted || _sessionEnded) return;
      setState(() => item['status'] = status);
    } catch (e) {
      if (mounted && !_sessionEnded) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted && !_sessionEnded) setState(() => _savingId = null);
    }
  }

  String _formatDate(dynamic stamp) {
    if (stamp is! num || stamp <= 0) return 'Date unavailable';
    final date = DateTime.fromMillisecondsSinceEpoch(stamp.toInt()).toLocal();
    final material = MaterialLocalizations.of(context);
    return '${material.formatMediumDate(date)} · ${material.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
  }

  Widget _card(Map<String, dynamic> item) {
    final theme = Theme.of(context);
    final isReviewed = item['status'] == 'reviewed';
    final isDark = theme.brightness == Brightness.dark;
    final uid = item['senderUid']?.toString() ?? 'Unavailable';
    return Card(
      color: isDark ? const Color(0xFF191919) : Colors.white,
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(FeedbackService.categories[item['category']] ?? 'Feedback',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
              Text(_formatDate(item['createdAt']), style: theme.textTheme.bodySmall),
            ])),
            Chip(
              label: Text(isReviewed ? 'Reviewed' : 'New'),
              visualDensity: VisualDensity.compact,
              backgroundColor: isReviewed ? null : ThemeProvider.peach,
              labelStyle: isReviewed ? null : const TextStyle(color: Color(0xFF242424)),
            ),
          ]),
          const SizedBox(height: 12),
          SelectableText((item['message'] ?? '').toString()),
          const SizedBox(height: 12),
          Text('Submitted by (account ID)', style: theme.textTheme.labelMedium),
          SelectableText(uid, style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
          const Divider(),
          Align(
            alignment: Alignment.centerRight,
            child: _savingId == item['id']
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                : OutlinedButton.icon(
              icon: Icon(isReviewed ? Icons.undo : Icons.check),
              label: Text(isReviewed ? 'Mark as new' : 'Mark reviewed'),
              onPressed: _busy ? null : () => _update(item, isReviewed ? 'new' : 'reviewed'),
            ),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: dark ? const Color(0xFF0D0D0D) : const Color(0xFFF8F6F2),
      appBar: AppBar(title: const Text('Feedback'), actions: [
        IconButton(tooltip: 'Refresh feedback',
            onPressed: _busy || _sessionEnded ? null : () => _load(),
            icon: const Icon(Icons.refresh)),
      ]),
      body: SafeArea(
        child: _sessionEnded
            ? const Center(child: Padding(padding: EdgeInsets.all(20), child: Text(
            'Your session changed. Please sign in to the developer dashboard again.',
            textAlign: TextAlign.center)))
            : Column(children: [
          if (_loading) const LinearProgressIndicator(color: ThemeProvider.peach),
          if (_error != null)
            Padding(padding: const EdgeInsets.all(12), child: Row(children: [
              Expanded(child: Text(_error!, style: TextStyle(color: theme.colorScheme.error))),
              TextButton(onPressed: _busy ? null : () => _load(), child: const Text('Retry')),
            ])),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _load(),
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: _items.isEmpty ? 1 : _items.length + (_next != null ? 1 : 0),
                itemBuilder: (context, index) {
                  if (_items.isEmpty) {
                    return Padding(padding: const EdgeInsets.all(32), child: Center(child: Text(
                        _loading ? 'Loading feedback…' :
                        _error != null ? 'Feedback could not be loaded.' : 'No feedback yet.',
                        textAlign: TextAlign.center)));
                  }
                  if (index == _items.length) {
                    return Padding(padding: const EdgeInsets.all(16), child: OutlinedButton(
                      onPressed: _busy ? null : () => _load(more: true),
                      child: const Text('Load more feedback'),
                    ));
                  }
                  return _card(_items[index]);
                },
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
