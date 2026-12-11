import 'package:flutter/material.dart';
import '../services/featured_content_service.dart';
import '../providers/theme_provider.dart';

const _peach = ThemeProvider.peach;
const _buttonText = Color(0xFF242424);

class _DashboardColors {
  _DashboardColors(BuildContext context)
      : isDark = Theme.of(context).brightness == Brightness.dark;

  final bool isDark;
  Color get background => isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF8F6F2);
  Color get card => isDark ? const Color(0xFF191919) : Colors.white;
  Color get primary => isDark ? Colors.white : const Color(0xFF242424);
  Color get secondary => isDark ? Colors.white70 : const Color(0xFF686868);
  Color get border => isDark ? const Color(0xFF383838) : const Color(0xFFDEDAD5);
  Color get control => isDark ? const Color(0xFF292929) : const Color(0xFFEDEAE6);
  Color get active => isDark ? const Color(0xFF382B25) : const Color(0xFFEDEAE6);
  Color get activeText => isDark ? _peach : _buttonText;
  Color get error => isDark ? const Color(0xFFFF9B9B) : const Color(0xFFB3261E);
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
      appBar: AppBar(backgroundColor: colors.background, foregroundColor: colors.primary),
      body: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(28),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Column(
          children: [
            const Icon(Icons.link_rounded, color: _peach, size: 90),
            Text('Wepree', style: TextStyle(color: colors.primary, fontSize: 48, fontWeight: FontWeight.w800)),
            const SizedBox(height: 36),
            Text('Developer Dashboard', textAlign: TextAlign.center, style: TextStyle(color: colors.primary, fontSize: 25, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('Sign in to manage featured content.', style: TextStyle(color: colors.secondary)),
            const SizedBox(height: 26),
            TextField(controller: _pass, obscureText: _hide, autocorrect: false, enableSuggestions: false,
                style: TextStyle(color: colors.primary), cursorColor: _peach, onSubmitted: (_) => _login(),
                decoration: InputDecoration(labelText: 'Shared passcode', labelStyle: TextStyle(color: colors.secondary),
                    prefixIcon: Icon(Icons.lock_outline, color: colors.secondary),
                    suffixIcon: IconButton(onPressed: () => setState(() => _hide = !_hide), icon: Icon(_hide ? Icons.visibility : Icons.visibility_off, color: colors.secondary)),
                    filled: true, fillColor: colors.card,
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: colors.border)),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: _peach, width: 2)),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)))),
            if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: TextStyle(color: colors.error))),
            const SizedBox(height: 16),
            SizedBox(width: double.infinity, height: 52, child: FilledButton(style: FilledButton.styleFrom(backgroundColor: _peach, foregroundColor: _buttonText), onPressed: _busy ? null : _login,
                child: _busy ? const CircularProgressIndicator(color: _peach) : const Text('Sign In', style: TextStyle(fontWeight: FontWeight.bold)))),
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
  String _scope = 'all';
  bool _activeOnly = false;
  String _filter = '';
  final _filterController = TextEditingController();
  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }
  int _hours = 24;
  bool _busy = false;
  String? _next;
  String? _error;
  final _items = <Map<String,dynamic>>[];
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load({bool more = false}) async {
    if (_busy || (!_activeOnly && _scope != 'all' && _filter.isEmpty)) return;
    setState(() { _busy = true; _error = null; if (!more) { _items.clear(); _next = null; } });
    try {
      final fetched = <Map<String,dynamic>>[];
      String? next = more ? _next : null;
      final cursors = <String>{};
      do {
        final result = await FeaturedContentService.request(
            _activeOnly ? '/developer/active-recommendations' : '/developer/feature-content',
            passcode: widget.passcode,
            query: {
              if (!_activeOnly) 'collection': _collection,
              if (!_activeOnly) 'scope': _scope,
              if (!_activeOnly && _scope != 'all') 'filter': _filter,
              if (next != null) 'after': next,
            });
        if (!mounted) return;
        fetched.addAll((result['items'] as List).map((e) => Map<String,dynamic>.from(e as Map)));
        next = result['next'] as String?;
        if (next != null && !cursors.add(next)) throw StateError('Repeated content cursor');
      } while (_activeOnly && next != null);
      if (!mounted) return;
      setState(() {
        _items.addAll(fetched);
        _next = next;
      });
    } catch(e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _feature(Map<String,dynamic> item, int hours) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final result = await FeaturedContentService.request('/developer/feature-content', passcode: widget.passcode,
          body: {'collection': item['collection'], 'id': item['id'], 'hours': hours, 'showBadge': item['showBadge'] != false});
      if (!mounted) return;
      setState(() {
        item['expires'] = result['expires'];
        if (_activeOnly && hours == 0) _items.remove(item);
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(hours == 0 ? 'Recommendation removed.' : 'Featured for $hours hours.')));
    } catch(e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _badge(Map<String,dynamic> item, bool value, bool active) async {
    if (_busy) return;
    if (!active) {
      setState(() => item['showBadge'] = value);
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      await FeaturedContentService.request('/developer/feature-content',
          passcode: widget.passcode, body: {
            'collection': item['collection'], 'id': item['id'],
            'badgeOnly': true, 'showBadge': value,
          });
      if (mounted) setState(() => item['showBadge'] = value);
    } catch(e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _applyFilter() {
    if (_busy) return;
    if (_scope != 'all' && _filterController.text.trim().isEmpty) return;
    _filter = _filterController.text.trim();
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final colors = _DashboardColors(context);
    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(backgroundColor: colors.background, foregroundColor: colors.primary, title: const Text('Content Manager'),
          actions: [IconButton(tooltip: 'Log out of dashboard', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.logout)),]),
      body: SafeArea(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Recommend content to the feed.', style: TextStyle(color: colors.primary, fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: [
            ChoiceChip(label: const Text('Browse content'), selected: !_activeOnly,
                onSelected: _busy ? null : (_) {
                  if (!_activeOnly) return;
                  setState(() { _activeOnly = false; _scope = 'all'; _filter = ''; _filterController.clear(); });
                  _load();
                }),
            ChoiceChip(label: const Text('Active recommendations'), selected: _activeOnly,
                onSelected: _busy ? null : (_) {
                  if (_activeOnly) return;
                  setState(() => _activeOnly = true);
                  _load();
                }),
          ]),
          if (_activeOnly) Text('${_items.length} active recommendations across all content types',
              style: TextStyle(color: colors.secondary)),
          if (!_activeOnly) Wrap(spacing: 8, children: [for (final c in {'posts':'Images','loops':'Loops','quotes':'Quotes'}.entries)
            ChoiceChip(label: Text(c.value), selected: _collection == c.key, selectedColor: _peach, backgroundColor: colors.control, disabledColor: colors.control,
                labelStyle: TextStyle(color: _collection == c.key && !_busy ? _buttonText : colors.primary),
                checkmarkColor: _buttonText, side: BorderSide(color: colors.border), onSelected: _busy ? null : (_) { _collection = c.key; _load(); })]),
          const SizedBox(height: 8),
          if (!_activeOnly) Row(children: [
            DropdownButton<String>(
              value: _scope, dropdownColor: colors.card,
              style: TextStyle(color: colors.primary),
              items: const [
                DropdownMenuItem(value: 'all', child: Text('All content')),
                DropdownMenuItem(value: 'user', child: Text('By user')),
                DropdownMenuItem(value: 'group', child: Text('By group')),
              ],
              onChanged: _busy ? null : (value) {
                if (value == null) return;
                setState(() { _scope = value; _filter = ''; _filterController.clear(); _items.clear(); _next = null; });
                if (value == 'all') _load();
              },
            ),
            if (_scope != 'all') ...[
              const SizedBox(width: 8),
              Expanded(child: TextField(
                controller: _filterController, enabled: !_busy,
                style: TextStyle(color: colors.primary),
                decoration: InputDecoration(hintText: _scope == 'user' ? '@handle or UID' : 'Group name or ID',
                    hintStyle: TextStyle(color: colors.secondary), isDense: true),
                onSubmitted: (_) => _applyFilter(),
              )),
              IconButton(onPressed: _busy ? null : _applyFilter,
                  tooltip: 'Search', icon: const Icon(Icons.search)),
            ],
          ]),
          Row(children: [Text('Feature for: ', style: TextStyle(color: colors.primary)), const SizedBox(width: 8),
            DropdownButton<int>(value: _hours, dropdownColor: colors.card, style: TextStyle(color: colors.primary), iconEnabledColor: colors.primary, items: const [DropdownMenuItem(value: 24, child: Text('1 day')), DropdownMenuItem(value: 48, child: Text('2 days'))], onChanged: (v) { if (v != null) setState(() => _hours = v); }),
            const Spacer(), IconButton(tooltip: 'Refresh', onPressed: _busy ? null : () => _load(), icon: Icon(Icons.refresh, color: colors.primary))]),
          if (_error != null) Text(_error!, style: TextStyle(color: colors.error)),
        ])),
        if (_busy) const LinearProgressIndicator(color: _peach),
        Expanded(child: ListView.builder(padding: const EdgeInsets.symmetric(horizontal: 12), itemCount: _items.length + 1, itemBuilder: (context,i) {
          if (i == _items.length) return Padding(padding: const EdgeInsets.all(12), child: _next != null ? OutlinedButton(onPressed: _busy ? null : () => _load(more: true), style: OutlinedButton.styleFrom(foregroundColor: colors.primary, side: BorderSide(color: colors.border)), child: const Text('Load more')) : Text(_items.isEmpty && !_busy ? 'No content found.' : '', textAlign: TextAlign.center, style: TextStyle(color: colors.secondary)));
          final item = _items[i]; final active = (item['expires'] as num? ?? 0) > DateTime.now().millisecondsSinceEpoch;
          final image = (item['image'] ?? '').toString();
          return Card(color: colors.card, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: colors.border)), margin: const EdgeInsets.only(bottom: 10), child: Padding(padding: const EdgeInsets.all(12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(borderRadius: BorderRadius.circular(10), child: image.isEmpty ? Container(width: 70, height: 70, color: _peach.withOpacity(.3), child: Icon(item['collection'] == 'loops' ? Icons.play_circle_outline : Icons.format_quote, color: colors.activeText)) : Image.network(image, width: 70, height: 70, fit: BoxFit.cover, errorBuilder: (_,__,___) => SizedBox(width: 70, height: 70, child: Icon(Icons.image_not_supported, color: colors.secondary)))),
            const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item['title'].toString(), style: TextStyle(color: colors.primary, fontWeight: FontWeight.bold)),
              Text(item['text'].toString(), maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: colors.secondary)),
              if (active) Text('Featured until ${DateTime.fromMillisecondsSinceEpoch((item['expires'] as num).toInt()).toLocal().toString().substring(0,16)}', style: TextStyle(color: colors.activeText, fontSize: 11)),
              if (item['eligible'] == true || active)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text('Recommended by Wepree badge',
                      style: TextStyle(color: colors.primary, fontSize: 12)),
                  value: item['showBadge'] != false,
                  onChanged: _busy ? null : (value) {
                    if (value != null) _badge(item, value, active);
                  },
                ),
              if (item['eligible'] == true || active) Align(alignment: Alignment.centerRight, child: FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: active ? colors.active : _peach, foregroundColor: active ? colors.activeText : _buttonText), onPressed: _busy ? null : () => _feature(item, active ? 0 : _hours), icon: Icon(active ? Icons.star : Icons.star_border), label: Text(active ? 'Remove feature' : 'Feature on feed'))) else Text('Not eligible for public recommendation', style: TextStyle(color: colors.secondary, fontSize: 11)),
            ])),
          ])));
        })),
      ])),
    );
  }
}
