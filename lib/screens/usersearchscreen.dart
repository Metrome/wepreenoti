import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/chatscreen.dart';

/// User picker opened from the search icon in ListScreen.
/// Displays public names and handles, never email addresses.
class UserSearchScreen extends StatefulWidget {
  const UserSearchScreen({super.key});

  @override
  State<UserSearchScreen> createState() => _UserSearchScreenState();
}

class _UserSearchScreenState extends State<UserSearchScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  String _query = '';
  String? _openingUid;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _handle(Map<String, dynamic> user) {
    final raw = (user['handle'] ?? user['userHandle'] ?? '')
        .toString()
        .trim()
        .replaceFirst(RegExp(r'^@+'), '');
    return raw;
  }

  Future<void> _openChat(String otherUid, Map<String, dynamic> user) async {
    final ownUid = FirebaseAuth.instance.currentUser?.uid;
    if (ownUid == null || _openingUid != null || ownUid == otherUid) return;

    setState(() => _openingUid = otherUid);
    try {
      // Reuse an existing conversation, if one exists.
      final chats = await _db
          .collection('chats')
          .where('users', arrayContains: ownUid)
          .get();

      String? chatId;
      for (final chat in chats.docs) {
        final participants = (chat.data()['users'] as List?) ?? [];
        if (participants.contains(otherUid)) {
          chatId = chat.id;
          break;
        }
      }

      if (chatId == null) {
        final created = await _db.collection('chats').add({
          'users': [ownUid, otherUid],
          'lastMessage': '',
          'lastMessageTime': FieldValue.serverTimestamp(),
        });
        chatId = created.id;
      }

      if (!mounted) return;
      final handle = _handle(user);
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => UserChatScreen(
            chatId: chatId!,
            recipientId: otherUid,
            recipientName: (user['fullName'] ?? 'User').toString(),
            recipientPhoto: (user['profilePic'] ?? '').toString(),
            recipientHandle: handle.isEmpty ? null : '@$handle',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unable to open chat: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _openingUid = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = isDark ? Colors.white : Colors.black87;
    final secondary = isDark ? Colors.white60 : Colors.black54;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final q = _query.toLowerCase().trim().replaceFirst(RegExp(r'^@+'), '');

    return Container(
      decoration: BoxDecoration(
        gradient: isDark ? null : ThemeProvider.lightGradient,
        color: isDark ? Colors.black : null,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text('Find People', style: TextStyle(color: foreground, fontWeight: FontWeight.w800)),
          iconTheme: IconThemeData(color: foreground),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
              child: Container(
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF202020) : Colors.white.withOpacity(0.92),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
                  boxShadow: [BoxShadow(color: Colors.black.withOpacity(isDark ? 0.16 : 0.06), blurRadius: 14, offset: const Offset(0, 5))],
                ),
                child: TextField(
                  controller: _searchController,
                  autofocus: false,
                  cursorColor: isDark ? Colors.white : Colors.black,
                  textInputAction: TextInputAction.search,
                  onChanged: (value) => setState(() => _query = value),
                  style: TextStyle(color: foreground, fontSize: 15),
                  decoration: InputDecoration(
                    hintText: 'Search by name or @handle',
                    hintStyle: TextStyle(color: secondary),
                    prefixIcon: Icon(Icons.search_rounded, color: ThemeProvider.peach),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                      tooltip: 'Clear search',
                      icon: Icon(Icons.close_rounded, color: secondary),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                    )
                        : null,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 17, horizontal: 12),
                  ),
                ),
              ),
            ),
            Expanded(
              child: uid == null
                  ? Center(child: Text('Sign in to search for people.', style: TextStyle(color: foreground)))
                  : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: _db.collection('users').snapshots(),
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Center(child: Text('Could not load people.', style: TextStyle(color: foreground)));
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator(color: ThemeProvider.peach));
                  }
                  final results = snapshot.data!.docs.where((doc) {
                    if (doc.id == uid) return false;
                    if (q.isEmpty) return true;
                    final user = doc.data();
                    final name = (user['fullName'] ?? '').toString().toLowerCase();
                    return name.contains(q) || _handle(user).toLowerCase().contains(q);
                  }).toList();
                  if (results.isEmpty) {
                    return Center(child: Text('No users found', style: TextStyle(color: secondary)));
                  }
                  return ListView.separated(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                    itemCount: results.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 9),
                    itemBuilder: (context, index) {
                      final doc = results[index];
                      final user = doc.data();
                      final name = (user['fullName'] ?? 'User').toString();
                      final handle = _handle(user);
                      final photo = (user['profilePic'] ?? '').toString();
                      return Material(
                        color: isDark ? const Color(0xFF1B1B1B) : Colors.white.withOpacity(0.88),
                        borderRadius: BorderRadius.circular(16),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: _openingUid == null ? () => _openChat(doc.id, user) : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 25,
                                  backgroundImage: photo.startsWith('https://') || photo.startsWith('http://')
                                      ? NetworkImage(photo)
                                      : null,
                                  child: photo.isEmpty ? const Icon(Icons.person_rounded) : null,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: foreground, fontSize: 15, fontWeight: FontWeight.w700)),
                                      const SizedBox(height: 3),
                                      Text(handle.isEmpty ? 'No handle set' : '@$handle', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: secondary, fontSize: 13)),
                                    ],
                                  ),
                                ),
                                _openingUid == doc.id
                                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: ThemeProvider.peach))
                                    : Icon(Icons.chat_bubble_outline_rounded, color: ThemeProvider.peach),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
