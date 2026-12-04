import 'package:flutter/material.dart';
import '../services/featured_content_service.dart';

import '../providers/theme_provider.dart';

class _DashboardColors {
  final bool dark;
  final Color error;
  _DashboardColors(BuildContext context)
      : dark = Theme.of(context).brightness == Brightness.dark,
        error = Theme.of(context).colorScheme.error;

  Color get background => dark ? const Color(0xFF0D0D0D) : const Color(0xFFF8F6F2);
  Color get card => dark ? const Color(0xFF191919) : Colors.white;
  Color get text => dark ? Colors.white : const Color(0xFF242424);
  Color get secondary => dark ? Colors.white70 : Colors.black54;
  Color get border => dark ? Colors.white24 : Colors.black12;
  Color get accent => ThemeProvider.peach;
  Color get onAccent => accent.computeLuminance() > 0.179 ? Colors.black : Colors.white;
}

class DeveloperLoginScreen extends StatefulWidget {
  const DeveloperLoginScreen({super.key});
  @override
  State<DeveloperLoginScreen> createState() => _DeveloperLoginScreenState();
}
class _DeveloperLoginScreenState extends State<DeveloperLoginScreen> {
  final _pass = TextEditingController();
  bool _busy = false;
  bool _hide = true;
  String? _error;
  Future<void> _login() async {
    if (_busy || _pass.text.isEmpty) return;
    setState(() { _busy = true; _error = null; });
    final pass = _pass.text;
    try {
      await FeaturedContentService.request('/developer/feature-login', passcode: pass, body: {});
      if (!mounted) return;
      _pass.clear();
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => DeveloperDashboard(passcode: pass)));
    } catch(e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  void dispose() { _pass.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final colors = _DashboardColors(context);
    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(backgroundColor: colors.background, surfaceTintColor: Colors.transparent, elevation: 0, foregroundColor: colors.text),
      body: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(28),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Column(
          children: [
            Icon(Icons.link_rounded, color: colors.accent, size: 90),
            Text('Wepree', style: TextStyle(color: colors.text, fontSize: 48, fontWeight: FontWeight.w800)),
            const SizedBox(height: 36),
            Text('Developer Dashboard', textAlign: TextAlign.center, style: TextStyle(color: colors.text, fontSize: 25, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('Sign in to manage featured content.', textAlign: TextAlign.center, style: TextStyle(color: colors.secondary)),
            const SizedBox(height: 26),
            TextField(controller: _pass, obscureText: _hide, autocorrect: false, enableSuggestions: false,
                style: TextStyle(color: colors.text), onSubmitted: (_) => _login(),
                decoration: InputDecoration(labelText: 'Shared passcode', labelStyle: TextStyle(color: colors.secondary),
                    prefixIcon: Icon(Icons.lock_outline, color: colors.secondary),
                    suffixIcon: IconButton(onPressed: () => setState(() => _hide = !_hide), icon: Icon(_hide ? Icons.visibility : Icons.visibility_off, color: colors.secondary)),
                    filled: true, fillColor: colors.card, border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)), enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: colors.border)), focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: colors.accent, width: 2)))),
            if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: TextStyle(color: colors.error))),
            const SizedBox(height: 16),
            SizedBox(width: double.infinity, height: 52, child: FilledButton(style: FilledButton.styleFrom(backgroundColor: colors.accent, foregroundColor: colors.onAccent), onPressed: _busy ? null : _login,
                child: _busy ? CircularProgressIndicator(color: colors.accent) : const Text('Sign In', style: TextStyle(fontWeight: FontWeight.bold)))),
          ],
        )),
      ))),
    );
  }
}

class DeveloperDashboard extends StatefulWidget {
  final String passcode;
  const DeveloperDashboard({super.key, required this.passcode});
  @override
  State<DeveloperDashboard> createState() => _DeveloperDashboardState();
}
class _DeveloperDashboardState extends State<DeveloperDashboard> {
  String _collection = 'posts';
  int _hours = 24;
  bool _busy = false;
  String? _next;
  String? _error;
  final _items = <Map<String,dynamic>>[];
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load({bool more = false}) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; if (!more) { _items.clear(); _next = null; } });
    try {
      final result = await FeaturedContentService.request('/developer/feature-content', passcode: widget.passcode,
          query: {'collection': _collection, if (more && _next != null) 'after': _next!});
      if (!mounted) return;
      setState(() { _items.addAll((result['items'] as List).map((e) => Map<String,dynamic>.from(e as Map))); _next = result['next'] as String?; });
    } catch(e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _feature(Map<String,dynamic> item, int hours) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final result = await FeaturedContentService.request('/developer/feature-content', passcode: widget.passcode,
          body: {'collection': item['collection'], 'id': item['id'], 'hours': hours});
      if (!mounted) return;
      setState(() => item['expires'] = result['expires']);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(hours == 0 ? 'Recommendation removed.' : 'Featured for $hours hours.')));
    } catch(e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  Widget build(BuildContext context) {
    final colors = _DashboardColors(context);
    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(backgroundColor: colors.background, surfaceTintColor: Colors.transparent, elevation: 0, foregroundColor: colors.text, title: const Text('Content Manager'),
          actions: [IconButton(tooltip: 'Log out of dashboard', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.logout)),]),
      body: SafeArea(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Recommend content to the feed.', style: TextStyle(color: colors.text, fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: [for (final c in {'posts':'Images','loops':'Loops','quotes':'Quotes'}.entries)
            ChoiceChip(label: Text(c.value), selected: _collection == c.key, selectedColor: colors.accent, backgroundColor: colors.card, side: BorderSide(color: colors.border), checkmarkColor: colors.onAccent, labelStyle: TextStyle(color: _collection == c.key ? colors.onAccent : colors.text), onSelected: _busy ? null : (_) { _collection = c.key; _load(); })]),
          Row(children: [Text('Feature for: ', style: TextStyle(color: colors.text)), const SizedBox(width: 8),
            DropdownButton<int>(value: _hours, dropdownColor: colors.card, style: TextStyle(color: colors.text), iconEnabledColor: colors.text, items: const [DropdownMenuItem(value: 24, child: Text('1 day')), DropdownMenuItem(value: 48, child: Text('2 days'))], onChanged: (v) { if (v != null) setState(() => _hours = v); }),
            const Spacer(), IconButton(tooltip: 'Refresh', onPressed: _busy ? null : () => _load(), icon: Icon(Icons.refresh, color: colors.text))]),
          if (_error != null) Text(_error!, style: TextStyle(color: colors.error)),
        ])),
        if (_busy) LinearProgressIndicator(color: colors.accent),
        Expanded(child: ListView.builder(padding: const EdgeInsets.symmetric(horizontal: 12), itemCount: _items.length + 1, itemBuilder: (context,i) {
          if (i == _items.length) return Padding(padding: const EdgeInsets.all(12), child: _next != null ? OutlinedButton(style: OutlinedButton.styleFrom(foregroundColor: colors.text, side: BorderSide(color: colors.border)), onPressed: _busy ? null : () => _load(more: true), child: const Text('Load more')) : Text(_items.isEmpty && !_busy ? 'No content found.' : '', textAlign: TextAlign.center, style: TextStyle(color: colors.secondary)));
          final item = _items[i]; final active = (item['expires'] as num? ?? 0) > DateTime.now().millisecondsSinceEpoch;
          final image = (item['image'] ?? '').toString();
          return Card(color: colors.card, surfaceTintColor: Colors.transparent, margin: const EdgeInsets.only(bottom: 10), child: Padding(padding: const EdgeInsets.all(12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(borderRadius: BorderRadius.circular(10), child: image.isEmpty ? Container(width: 70, height: 70, color: colors.accent.withOpacity(.18), child: Icon(_collection == 'loops' ? Icons.play_circle_outline : Icons.format_quote, color: colors.text)) : Image.network(image, width: 70, height: 70, fit: BoxFit.cover, errorBuilder: (_,__,___) => SizedBox(width: 70, height: 70, child: Icon(Icons.image_not_supported, color: colors.secondary)))),
            const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item['title'].toString(), style: TextStyle(color: colors.text, fontWeight: FontWeight.bold)),
              Text(item['text'].toString(), maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: colors.text)),
              if (active) Text('Featured until ${DateTime.fromMillisecondsSinceEpoch((item['expires'] as num).toInt()).toLocal().toString().substring(0,16)}', style: TextStyle(color: colors.text, fontSize: 11)),
              if (item['eligible'] == true || active) Align(alignment: Alignment.centerRight, child: FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: active ? (colors.dark ? const Color(0xFF303030) : const Color(0xFFE7E3DE)) : colors.accent, foregroundColor: active ? colors.text : colors.onAccent), onPressed: _busy ? null : () => _feature(item, active ? 0 : _hours), icon: Icon(active ? Icons.star : Icons.star_border), label: Text(active ? 'Remove feature' : 'Feature on feed'))) else Text('Not eligible for public recommendation', style: TextStyle(color: colors.secondary, fontSize: 11)),
            ])),
          ])));
        })),
      ])),
    );
  }
}
