import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wepree_beta_3/services/shared_post_payload.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/widgets/shared_post_card.dart' show SharedPostCard;

/// Share a snapshot within We Pree or a canonical link externally.
/// The snapshot is intentionally self-contained so it is still viewable if the
/// original post later becomes unavailable. Cloud-hosted media must remain live.
class PostShareSheet extends StatefulWidget {
  final String postId;
  final String collectionPath;
  final Map<String, dynamic> post;
  const PostShareSheet({super.key, required this.postId, required this.collectionPath, required this.post});

  static Future<void> open(BuildContext context, {required String postId, required String collectionPath, required Map<String, dynamic> post}) async {
    await showModalBottomSheet<void>(
      context: context, isScrollControlled: true, showDragHandle: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF171717) : const Color(0xFFFFFAF6),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => FractionallySizedBox(heightFactor: 0.82,
          child: PostShareSheet(postId: postId, collectionPath: collectionPath, post: post)),
    );
  }

  @override
  State<PostShareSheet> createState() => _PostShareSheetState();
}

class _PostShareSheetState extends State<PostShareSheet> {
  final _db = FirebaseFirestore.instance;
  final _search = TextEditingController();
  String _query = '';
  String? _busy;
  String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';

  Map<String, dynamic> get _payload {
    final d = widget.post;
    final raw = d['mediaUrls'];
    final urls = raw is List ? raw.map((e) => e.toString()).where((e) => e.trim().isNotEmpty).toList() : <String>[];
    if (urls.isEmpty) {
      for (final k in ['imageUrl','videoUrl']) {
        final v = (d[k] ?? '').toString().trim();
        if (v.isNotEmpty) urls.add(v);
      }
    }
    final type = (d['type'] ?? '').toString().toLowerCase();
    final kind = d['videoUrl'] != null || type == 'loops' || type == 'loop' || urls.any((s) => RegExp(r'\.(mp4|mov|webm)(\?|$)', caseSensitive: false).hasMatch(s))
        ? 'video' : urls.isNotEmpty ? 'image' : 'quote';
    // Do not reveal anonymous authors or a deliberately hidden handle.
    final anonymous = (d['groupType'] ?? '').toString().toLowerCase() == 'anonymous' || d['showHandle'] == false;
    final handle = anonymous ? '' : (d['userHandle'] ?? d['user'] ?? '').toString().replaceFirst(RegExp(r'^@+'), '');
    return {
      'kind': kind, 'mediaUrls': urls,
      'text': (d['text'] ?? '').toString(),
      'caption': (d['description'] ?? d['title'] ?? '').toString(),
      'handle': handle,
      'originalPostId': widget.postId,
      'originalCollection': widget.collectionPath,
      'postId': widget.postId,
      'collection': widget.collectionPath,
      'postCollection': widget.collectionPath,
      'postPath': '${widget.collectionPath}/${widget.postId}',
    };
  }

  String get _preview {
    final p = _payload;
    if (p['kind'] == 'image') return '📷 Shared a post';
    if (p['kind'] == 'video') return '🎬 Shared a Loop';
    return '❝ Shared a quote';
  }

  Future<void> _sendToStory() async {
    if (_uid.isEmpty) return;
    setState(() => _busy = 'story');
    try {
      final p = _payload;
      final media = List<String>.from(p['mediaUrls'] as List);
      // Existing StoryViewer/StoryService data model allows one media item per story.
      final selected = media.isEmpty ? <String>[] : [media.first];
      final kind = p['kind'] as String;
      final text = kind == 'quote' ? ((p['text'] as String).trim().isNotEmpty ? p['text'] as String : p['caption'] as String) : '';
      final captionText = (p['caption'] as String).trim().isNotEmpty
          ? (p['caption'] as String).trim()
          : (p['text'] as String).trim();
      final caption = selected.isNotEmpty ? <String>[captionText] : <String>[];
      if (selected.isEmpty && text.trim().isEmpty) throw StateError('No story content to share.');
      await _db.collection('stories').add({
        'uid': _uid,
        'userName': FirebaseAuth.instance.currentUser?.displayName ?? 'User',
        'title': '', 'text': text,
        'mediaUrls': selected,
        'mediaTypes': selected.isEmpty ? <String>[] : [kind == 'video' ? 'video' : 'image'],
        'mediaCaptions': caption,
        'backgroundColor': 0xFF6141A9,
        'timestamp': FieldValue.serverTimestamp(),
        'expiresAt': Timestamp.fromDate(DateTime.now().add(const Duration(hours: 24))),
        'viewers': <String>[], 'likes': <String>[],
        'sharedPost': p,
      });
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(const SnackBar(content: Text('Shared to your Lifeline')));
    } catch (e) { _failure(e); } finally { if (mounted) setState(() => _busy = null); }
  }

  Future<void> _sendToGroup(String groupId) async {
    if (_uid.isEmpty) return;
    setState(() => _busy = groupId);
    try {
      final ref = _db.collection('groups').doc(groupId);
      final group = await ref.get();
      if (!group.exists || !(List<String>.from(group.data()?['members'] ?? const <String>[])).contains(_uid)) {
        throw StateError('You are no longer a member of this group.');
      }
      final user = await _db.collection('users').doc(_uid).get();
      final handle = (user.data()?['handle'] ?? user.data()?['username'] ?? 'User').toString();
      final message = {
        'message': '', 'sender': handle, 'senderId': _uid,
        'senderName': handle, 'senderHandle': handle,
        'senderPic': (user.data()?['profilePic'] ?? '').toString(),
        'timestamp': FieldValue.serverTimestamp(), 'type': 'shared_post',
        'groupId': groupId, 'groupName': group.data()?['groupName'] ?? '',
        'sharedPost': _payload,
      };
      final batch = _db.batch();
      batch.set(ref.collection('messages').doc(), message);
      batch.update(ref, {'lastMessage': _preview, 'lastMessageTime': FieldValue.serverTimestamp()});
      await batch.commit();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(const SnackBar(content: Text('Shared to group chat')));
    } catch (e) { _failure(e); } finally { if (mounted) setState(() => _busy = null); }
  }

  Future<void> _sendToUser(String recipientId) async {
    if (_uid.isEmpty || recipientId == _uid) return;
    setState(() => _busy = recipientId);
    try {
      final chats = await _db.collection('chats').where('users', arrayContains: _uid).get();
      DocumentReference<Map<String, dynamic>>? chatRef;
      for (final doc in chats.docs) {
        final people = List<String>.from(doc.data()['users'] ?? const <String>[]);
        if (people.length == 2 && people.contains(recipientId)) { chatRef = doc.reference; break; }
      }
      chatRef ??= _db.collection('chats').doc();
      final existing = await chatRef.get();
      final batch = _db.batch();
      if (!existing.exists) {
        batch.set(chatRef, {'users': [_uid, recipientId]..sort(), 'lastMessage': _preview, 'lastMessageTime': FieldValue.serverTimestamp()});
      } else {
        batch.update(chatRef, {'lastMessage': _preview, 'lastMessageTime': FieldValue.serverTimestamp()});
      }
      batch.set(chatRef.collection('messages').doc(), {
        'senderId': _uid, 'text': '', 'timestamp': FieldValue.serverTimestamp(),
        'type': 'shared_post', 'sharedPost': _payload,
        'hiddenBy': <String>[],
      });
      await batch.commit();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(const SnackBar(content: Text('Shared in user chat')));
    } catch (e) { _failure(e); } finally { if (mounted) setState(() => _busy = null); }
  }

  String get _shareLink => SharedPostPayload.buildShareLink(
    postId: widget.postId,
    collection: widget.collectionPath,
  );

  Future<void> _external() async {
    if (_busy != null) return;
    try {
      final link = _shareLink;
      final render = context.findRenderObject();
      final origin = render is RenderBox && render.hasSize
          ? render.localToGlobal(Offset.zero) & render.size
          : null;
      await Share.share(
        'Check out this post on We Pree!\n\n$link',
        subject: 'A post from We Pree',
        sharePositionOrigin: origin,
      );
    } catch (e) {
      _failure(e);
    }
  }

  Future<void> _copyLink() async {
    if (_busy != null) return;
    try {
      await Clipboard.setData(ClipboardData(text: _shareLink));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Post link copied')),
      );
    } catch (e) {
      _failure(e);
    }
  }

  void _failure(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Unable to share: $error')));
  }

  bool _matches(Map<String, dynamic> d, String id, bool group) {
    if (_query.isEmpty) return true;
    final fields = group ? ['groupName','groupHandle','handle'] : ['fullName','displayName','username','handle'];
    return id.toLowerCase().contains(_query) || fields.any((k) => (d[k] ?? '').toString().toLowerCase().contains(_query));
  }

  @override
  void dispose() { _search.dispose(); super.dispose(); }

  Widget _sectionHeading(String label, Color foreground) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
    child: Align(alignment: Alignment.centerLeft,
        child: Text(label, style: TextStyle(color: foreground, fontSize: 13, fontWeight: FontWeight.w800))),
  );

  Widget _userResults(Color foreground, Color secondary) =>
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _db.collection('users').limit(150).snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('Unable to load people. Check your Firestore permissions.', style: TextStyle(color: secondary)));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator(color: ThemeProvider.peach));
          final docs = snap.data!.docs.where((d) => d.id != _uid && _matches(d.data(), d.id, false)).toList();
          if (docs.isEmpty) return Center(child: Text('No people found', style: TextStyle(color: secondary)));
          return ListView.builder(itemCount: docs.length, itemBuilder: (context, i) {
            final doc = docs[i]; final data = doc.data();
            final pic = (data['profilePic'] ?? '').toString();
            final handle = (data['handle'] ?? data['username'] ?? '').toString().replaceFirst(RegExp(r'^@'), '');
            return ListTile(
              leading: CircleAvatar(backgroundColor: ThemeProvider.peach.withOpacity(.20),
                  backgroundImage: pic.startsWith('http') ? NetworkImage(pic) : null,
                  child: pic.startsWith('http') ? null : const Icon(Icons.person_rounded, color: ThemeProvider.peach)),
              title: Text((data['fullName'] ?? data['displayName'] ?? 'User').toString(),
                  style: TextStyle(color: foreground, fontWeight: FontWeight.w700)),
              subtitle: handle.isEmpty ? null : Text('@$handle', style: TextStyle(color: secondary)),
              trailing: _busy == doc.id
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: ThemeProvider.peach))
                  : const Icon(Icons.send_rounded, color: ThemeProvider.peach, size: 20),
              enabled: _busy == null, onTap: () => _sendToUser(doc.id),
            );
          });
        },
      );

  Widget _groupResults(Color foreground, Color secondary) =>
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _db.collection('groups').where('members', arrayContains: _uid).snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('Unable to load groups. Check your Firestore permissions.', style: TextStyle(color: secondary)));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator(color: ThemeProvider.peach));
          final docs = snap.data!.docs.where((d) => d.data()['deleting'] != true && _matches(d.data(), d.id, true)).toList();
          if (docs.isEmpty) return Center(child: Text('No groups found', style: TextStyle(color: secondary)));
          return ListView.builder(itemCount: docs.length, itemBuilder: (context, i) {
            final doc = docs[i]; final data = doc.data();
            final pic = (data['groupPic'] ?? '').toString();
            final handle = (data['groupHandle'] ?? data['handle'] ?? '').toString().replaceFirst(RegExp(r'^@'), '');
            return ListTile(
              leading: CircleAvatar(backgroundColor: ThemeProvider.peach.withOpacity(.20),
                  backgroundImage: pic.startsWith('http') ? NetworkImage(pic) : null,
                  child: pic.startsWith('http') ? null : const Icon(Icons.groups_rounded, color: ThemeProvider.peach)),
              title: Text((data['groupName'] ?? 'Group').toString(), style: TextStyle(color: foreground, fontWeight: FontWeight.w700)),
              subtitle: handle.isEmpty ? null : Text('@$handle', style: TextStyle(color: secondary)),
              trailing: _busy == doc.id
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: ThemeProvider.peach))
                  : const Icon(Icons.send_rounded, color: ThemeProvider.peach, size: 20),
              enabled: _busy == null, onTap: () => _sendToGroup(doc.id),
            );
          });
        },
      );

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final foreground = dark ? Colors.white : const Color(0xFF191919);
    final secondary = dark ? Colors.white60 : Colors.black54;
    final surface = dark ? const Color(0xFF171717) : const Color(0xFFFFFAF6);
    final tile = dark ? const Color(0xFF242424) : Colors.white;
    final border = dark ? Colors.white12 : Colors.black12;

    return Theme(
      data: Theme.of(context).copyWith(
        scaffoldBackgroundColor: surface,
        colorScheme: Theme.of(context).colorScheme.copyWith(primary: ThemeProvider.peach,
            surface: surface, onSurface: foreground),
        tabBarTheme: TabBarThemeData(
          labelColor: ThemeProvider.peach, unselectedLabelColor: secondary,
          indicatorColor: ThemeProvider.peach,
        ),
      ),
      child: Material(color: surface, child: SafeArea(top: false, child: Column(children: [
        const SizedBox(height: 5),
        Padding(padding: const EdgeInsets.fromLTRB(18, 5, 8, 5), child: Row(children: [
          Expanded(child: Text('Share on We Pree', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: foreground))),
          IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: Icon(Icons.close_rounded, color: foreground)),
        ])),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxHeight: 162),
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(color: tile, borderRadius: BorderRadius.circular(18), border: Border.all(color: border)),
          child: SingleChildScrollView(child: Align(alignment: Alignment.centerLeft, child: SharedPostCard(post: _payload))),
        )),
        Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Material(
          color: tile, borderRadius: BorderRadius.circular(16),
          child: ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            leading: const Icon(Icons.auto_stories_rounded, color: ThemeProvider.peach),
            title: Text('Add to my Lifeline', style: TextStyle(color: foreground, fontWeight: FontWeight.w700)),
            subtitle: Text('Repost the content to your story', style: TextStyle(color: secondary, fontSize: 12)),
            trailing: _busy == 'story'
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: ThemeProvider.peach))
                : Icon(Icons.chevron_right_rounded, color: secondary),
            enabled: _busy == null, onTap: _sendToStory,
          ),
        )),
        _sectionHeading('SEND TO A CHAT', foreground),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: TextField(
          controller: _search,
          onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
          style: TextStyle(color: foreground),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search_rounded, color: ThemeProvider.peach),
            hintText: 'Search people, groups or @handles', hintStyle: TextStyle(color: secondary),
            filled: true, fillColor: tile,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          ),
        )),
        Expanded(child: DefaultTabController(length: 2, child: Column(children: [
          TabBar(tabs: const [Tab(text: 'User chats'), Tab(text: 'Group chats')],
              dividerColor: border),
          Expanded(child: TabBarView(children: [_userResults(foreground, secondary), _groupResults(foreground, secondary)])),
        ]))),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy == null ? _copyLink : null,
              icon: const Icon(Icons.link_rounded),
              label: const Text('Copy link'),
              style: OutlinedButton.styleFrom(
                foregroundColor: foreground,
                side: BorderSide(color: border),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: SizedBox(width: double.infinity, child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: foreground, side: BorderSide(color: border),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: _busy == null ? _external : null,
          icon: const Icon(Icons.ios_share_rounded, size: 19),
          label: const Text('Share outside We Pree'),
        ))),
      ]))),
    );
  }
}
