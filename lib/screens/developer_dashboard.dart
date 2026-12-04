import 'package:flutter/material.dart';
import '../services/featured_content_service.dart';

const _green = Color(0xFF142820);
const _peach = Color(0xFFFFAD88);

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
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _green,
    appBar: AppBar(backgroundColor: _green, foregroundColor: Colors.white),
    body: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(28),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Column(
        children: [
          const Icon(Icons.link_rounded, color: _peach, size: 90),
          const Text('Wepree', style: TextStyle(color: Colors.white, fontSize: 48, fontWeight: FontWeight.w800)),
          const SizedBox(height: 36),
          const Text('Developer Dashboard', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text('Sign in to manage featured content.', style: TextStyle(color: Colors.white70)),
          const SizedBox(height: 26),
          TextField(controller: _pass, obscureText: _hide, autocorrect: false, enableSuggestions: false,
              style: const TextStyle(color: Colors.white), onSubmitted: (_) => _login(),
              decoration: InputDecoration(labelText: 'Shared passcode', labelStyle: const TextStyle(color: Colors.white70),
                  prefixIcon: const Icon(Icons.lock_outline, color: Colors.white70),
                  suffixIcon: IconButton(onPressed: () => setState(() => _hide = !_hide), icon: Icon(_hide ? Icons.visibility : Icons.visibility_off, color: Colors.white70)),
                  filled: true, fillColor: Colors.white10, border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)))),
          if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: const TextStyle(color: _peach))),
          const SizedBox(height: 16),
          SizedBox(width: double.infinity, height: 52, child: FilledButton(style: FilledButton.styleFrom(backgroundColor: _peach, foregroundColor: _green), onPressed: _busy ? null : _login,
              child: _busy ? const CircularProgressIndicator() : const Text('Sign In', style: TextStyle(fontWeight: FontWeight.bold)))),
        ],
      )),
    ))),
  );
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
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF7EFEC),
    appBar: AppBar(backgroundColor: _green, foregroundColor: Colors.white, title: const Text('Content Manager'),
        actions: [IconButton(tooltip: 'Log out of dashboard', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.logout)),]),
    body: SafeArea(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Recommend content to the feed.', style: TextStyle(color: _green, fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, children: [for (final c in {'posts':'Images','loops':'Loops','quotes':'Quotes'}.entries)
          ChoiceChip(label: Text(c.value), selected: _collection == c.key, selectedColor: _peach, onSelected: _busy ? null : (_) { _collection = c.key; _load(); })]),
        Row(children: [const Text('Feature for: ', style: TextStyle(color: _green)), const SizedBox(width: 8),
          DropdownButton<int>(value: _hours, items: const [DropdownMenuItem(value: 24, child: Text('1 day')), DropdownMenuItem(value: 48, child: Text('2 days'))], onChanged: (v) { if (v != null) setState(() => _hours = v); }),
          const Spacer(), IconButton(tooltip: 'Refresh', onPressed: _busy ? null : () => _load(), icon: const Icon(Icons.refresh, color: _green))]),
        if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
      ])),
      if (_busy) const LinearProgressIndicator(color: _green),
      Expanded(child: ListView.builder(padding: const EdgeInsets.symmetric(horizontal: 12), itemCount: _items.length + 1, itemBuilder: (context,i) {
        if (i == _items.length) return Padding(padding: const EdgeInsets.all(12), child: _next != null ? OutlinedButton(onPressed: _busy ? null : () => _load(more: true), child: const Text('Load more')) : Text(_items.isEmpty && !_busy ? 'No content found.' : '', textAlign: TextAlign.center));
        final item = _items[i]; final active = (item['expires'] as num? ?? 0) > DateTime.now().millisecondsSinceEpoch;
        final image = (item['image'] ?? '').toString();
        return Card(color: Colors.white, margin: const EdgeInsets.only(bottom: 10), child: Padding(padding: const EdgeInsets.all(12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(borderRadius: BorderRadius.circular(10), child: image.isEmpty ? Container(width: 70, height: 70, color: _peach.withOpacity(.3), child: Icon(_collection == 'loops' ? Icons.play_circle_outline : Icons.format_quote, color: _green)) : Image.network(image, width: 70, height: 70, fit: BoxFit.cover, errorBuilder: (_,__,___) => const SizedBox(width: 70, height: 70, child: Icon(Icons.image_not_supported)))),
          const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(item['title'].toString(), style: const TextStyle(color: _green, fontWeight: FontWeight.bold)),
            Text(item['text'].toString(), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.black87)),
            if (active) Text('Featured until ${DateTime.fromMillisecondsSinceEpoch((item['expires'] as num).toInt()).toLocal().toString().substring(0,16)}', style: const TextStyle(color: _green, fontSize: 11)),
            if (item['eligible'] == true || active) Align(alignment: Alignment.centerRight, child: FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: active ? _green : _peach, foregroundColor: active ? Colors.white : _green), onPressed: _busy ? null : () => _feature(item, active ? 0 : _hours), icon: Icon(active ? Icons.star : Icons.star_border), label: Text(active ? 'Remove feature' : 'Feature on feed'))) else const Text('Not eligible for public recommendation', style: TextStyle(color: Colors.black54, fontSize: 11)),
          ])),
        ])));
      })),
    ])),
  );
}
