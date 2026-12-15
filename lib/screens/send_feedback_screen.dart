import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../providers/theme_provider.dart';
import '../services/feedback_service.dart';

class SendFeedbackScreen extends StatefulWidget {
  const SendFeedbackScreen({super.key});

  @override
  State<SendFeedbackScreen> createState() => _SendFeedbackScreenState();
}

class _SendFeedbackScreenState extends State<SendFeedbackScreen> {
  final _form = GlobalKey<FormState>();
  final _message = TextEditingController();
  final _uid = FirebaseAuth.instance.currentUser?.uid;
  String _category = 'general';
  String? _requestId;
  String? _error;
  bool _sending = false;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending || !_form.currentState!.validate()) return;
    final uid = _uid;
    if (uid == null || FirebaseAuth.instance.currentUser?.uid != uid) {
      setState(() => _error = 'Please reopen this screen after signing in.');
      return;
    }
    FocusScope.of(context).unfocus();
    final requestId = _requestId ??= FeedbackService.newRequestId();
    setState(() { _sending = true; _error = null; });
    try {
      await FeedbackService.submit(
        uid: uid, category: _category,
        message: _message.text, requestId: requestId,
      );
      if (!mounted) return;
      _message.clear();
      setState(() {
        _requestId = null;
        _sending = false;
        _error = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Feedback sent. Thank you for helping improve We Pree!'),
      ));
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() {
        _sending = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
      // Keep the same request ID on retries, so a lost response will not
      // cause duplicate submissions. Editing the form starts a new request.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF191919) : Colors.white;
    final primary = isDark ? Colors.white : const Color(0xFF242424);
    final secondary = isDark ? Colors.white70 : const Color(0xFF686868);

    return PopScope(
      canPop: !_sending,
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF8F6F2),
          gradient: isDark ? null : ThemeProvider.lightGradient,
        ),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            title: const Text('Send feedback'),
            foregroundColor: primary,
            backgroundColor: Colors.transparent,
            elevation: 0,
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(20),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                Text('Help us improve We Pree',
                    style: theme.textTheme.headlineSmall?.copyWith(color: primary, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text('Tell us about a problem, suggest a feature or share your experience.',
                    style: TextStyle(color: secondary)),
                const SizedBox(height: 20),
                Form(
                  key: _form,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: cardColor,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text('Feedback type', style: TextStyle(color: primary, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 4, children: [
                        for (final category in FeedbackService.categories.entries)
                          ChoiceChip(
                            label: Text(category.value),
                            selected: _category == category.key,
                            selectedColor: ThemeProvider.peach,
                            labelStyle: TextStyle(color: _category == category.key
                                ? const Color(0xFF242424) : primary),
                            onSelected: _sending ? null : (selected) {
                              if (!selected || _category == category.key) return;
                              setState(() { _category = category.key; _requestId = null; _error = null; });
                            },
                          ),
                      ]),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _message,
                        enabled: !_sending,
                        minLines: 5,
                        maxLines: 10,
                        maxLength: 2000,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          labelText: 'Your feedback',
                          hintText: 'Tell us what you think…',
                          alignLabelWithHint: true,
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) {
                          final text = (value ?? '').trim();
                          if (text.isEmpty) return 'Please enter your feedback.';
                          if (text.length > 2000) return 'Please use 2,000 characters or fewer.';
                          return null;
                        },
                        onChanged: (_) {
                          if (_requestId != null || _error != null) {
                            setState(() { _requestId = null; _error = null; });
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      Text('Your feedback and account ID will be visible to the developers. Please do not include passwords or other sensitive information.',
                          style: theme.textTheme.bodySmall?.copyWith(color: secondary)),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                      ],
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: ThemeProvider.peach,
                          foregroundColor: const Color(0xFF242424),
                          minimumSize: const Size.fromHeight(50),
                        ),
                        onPressed: _sending ? null : _send,
                        icon: _sending
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.send_outlined),
                        label: Text(_sending ? 'Sending…' : 'Send feedback'),
                      ),
                    ]),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
