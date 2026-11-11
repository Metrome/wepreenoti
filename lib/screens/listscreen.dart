import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/chatscreen.dart';
import 'package:wepree_beta_3/screens/grouplist.dart';
import 'package:wepree_beta_3/screens/usersearchscreen.dart';

class ListScreen extends StatefulWidget {
  const ListScreen({super.key});

  @override
  ListScreenState createState() => ListScreenState();
}

class ListScreenState extends State<ListScreen> {
  String? _currentUserId;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _interactionsStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _chatsStream;

  // These listeners watch the messages themselves, not stale `lastMessage`
  // metadata on the parent chat. This handles deletions and hide-for-me.
  final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
  _messageSubscriptions = {};
  final Map<String, _ChatPreview> _previews = {};

  @override
  void initState() {
    super.initState();
    _currentUserId = FirebaseAuth.instance.currentUser?.uid;
    if (_currentUserId != null) {
      _interactionsStream = FirebaseFirestore.instance
          .collection('wepree_interactions')
          .where('users', arrayContains: _currentUserId)
          .where('isMutual', isEqualTo: true)
          .snapshots();
      _chatsStream = FirebaseFirestore.instance
          .collection('chats')
          .where('users', arrayContains: _currentUserId)
          .snapshots();
    }
  }

  @override
  void dispose() {
    for (final subscription in _messageSubscriptions.values) {
      subscription.cancel();
    }
    _messageSubscriptions.clear();
    super.dispose();
  }

  DateTime? _messageDate(Object? value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    return null;
  }

  String _messagePreview(Map<String, dynamic> data) {
    final text = (data['text'] ?? data['message'] ?? '').toString().trim();
    if (text.isNotEmpty) return text;
    if ((data['imageUrl'] ?? '').toString().isNotEmpty) return '📷 Image';
    if ((data['voiceUrl'] ?? '').toString().isNotEmpty) return '🎤 Voice message';
    if ((data['stickerUrl'] ?? '').toString().isNotEmpty) return '🎨 Sticker';
    if (data['type'] == 'poll') return '📊 Poll';
    return 'Message';
  }

  void _syncMessageListeners(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> chats) {
    final validIds = chats.map((chat) => chat.id).toSet();
    for (final chatId in _messageSubscriptions.keys.toList()) {
      if (!validIds.contains(chatId)) {
        _messageSubscriptions.remove(chatId)?.cancel();
        _previews.remove(chatId);
      }
    }

    for (final chat in chats) {
      if (_messageSubscriptions.containsKey(chat.id)) continue;
      _messageSubscriptions[chat.id] = FirebaseFirestore.instance
          .collection('chats')
          .doc(chat.id)
          .collection('messages')
          .orderBy('timestamp', descending: true)
          .snapshots()
          .listen((snapshot) {
        final uid = _currentUserId;
        if (uid == null) return;
        _ChatPreview latest = const _ChatPreview('Start a conversation', null);
        for (final message in snapshot.docs) {
          final data = message.data();
          final hiddenBy = data['hiddenBy'];
          if (hiddenBy is List && hiddenBy.contains(uid)) continue;
          latest = _ChatPreview(
            _messagePreview(data),
            _messageDate(data['timestamp']),
          );
          break;
        }
        if (!mounted) return;
        final previous = _previews[chat.id];
        if (previous?.text == latest.text &&
            previous?.timestamp == latest.timestamp) return;
        setState(() => _previews[chat.id] = latest);
      }, onError: (Object error) {
        debugPrint('ListScreen message preview (${chat.id}): $error');
      });
    }
  }

  Widget _userAvatar(String? picture, bool isDark) {
    final photo = (picture ?? '').trim();
    return CircleAvatar(
      radius: 25,
      backgroundColor: isDark ? Colors.grey.shade800 : Colors.grey.shade200,
      backgroundImage: photo.isEmpty
          ? const AssetImage('assets/user_icon.png')
          : NetworkImage(photo) as ImageProvider,
      onBackgroundImageError: (_, __) {},
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gradient = isDark ? null : ThemeProvider.lightGradient;

    if (_currentUserId == null) {
      return Container(
        decoration: BoxDecoration(
          gradient: gradient,
          color: isDark ? Colors.black : null,
        ),
        child: const Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(child: Text('User not logged in')),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        gradient: gradient,
        color: isDark ? Colors.black : null,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          centerTitle: true,
          title: Text(
            'Messages',
            style: TextStyle(
              color: isDark ? ThemeProvider.peach : Colors.black,
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
          ),
          backgroundColor: Colors.transparent,
          elevation: 0,
          actions: [
            IconButton(
              icon: Icon(Icons.search,
                  color: isDark ? Colors.white : Colors.black, size: 25),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const UserSearchScreen()),
              ),
            ),
          ],
        ),
        body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _interactionsStream,
          builder: (context, interactionSnap) {
            if (interactionSnap.hasError) {
              return const Center(child: Text('Unable to load messages.'));
            }
            if (!interactionSnap.hasData) {
              return const Center(
                child: CircularProgressIndicator(color: ThemeProvider.peach),
              );
            }

            final mutualUserIds = <String>{};
            for (final doc in interactionSnap.data!.docs) {
              final users = doc.data()['users'];
              if (users is List) {
                for (final id in users) {
                  if (id is String && id != _currentUserId) {
                    mutualUserIds.add(id);
                  }
                }
              }
            }

            if (mutualUserIds.isEmpty) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.message_outlined,
                        size: 80,
                        color: isDark ? Colors.white24 : Colors.black26),
                    const SizedBox(height: 16),
                    Text('No mutual WEPREE yet',
                        style: TextStyle(
                            color: isDark ? Colors.white70 : Colors.black54,
                            fontSize: 18)),
                    Text('WEPREE users to start chatting!',
                        style: TextStyle(
                            color: isDark ? Colors.white38 : Colors.black38,
                            fontSize: 14)),
                  ],
                ),
              );
            }

            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _chatsStream,
              builder: (context, chatSnap) {
                if (chatSnap.hasError) {
                  return const Center(child: Text('Unable to load chats.'));
                }
                if (!chatSnap.hasData) {
                  return const Center(
                    child: CircularProgressIndicator(color: ThemeProvider.peach),
                  );
                }

                final chatDocs = chatSnap.data!.docs;
                _syncMessageListeners(chatDocs);

                // Choose the latest VISIBLE message per mutual user.
                final selectedChats =
                <String, QueryDocumentSnapshot<Map<String, dynamic>>>{};
                final selectedPreviews = <String, _ChatPreview?>{};
                for (final chatDoc in chatDocs) {
                  final users = chatDoc.data()['users'];
                  if (users is! List) continue;
                  final preview = _previews[chatDoc.id];
                  for (final id in users) {
                    if (id is! String || !mutualUserIds.contains(id)) continue;
                    final previous = selectedPreviews[id];
                    if (!selectedChats.containsKey(id) ||
                        (preview?.timestamp != null &&
                            (previous?.timestamp == null ||
                                preview!.timestamp!.isAfter(previous!.timestamp!)))) {
                      selectedChats[id] = chatDoc;
                      selectedPreviews[id] = preview;
                    }
                  }
                }

                final orderedUserIds = mutualUserIds.toList()
                  ..sort((a, b) {
                    final aTime = selectedPreviews[a]?.timestamp;
                    final bTime = selectedPreviews[b]?.timestamp;
                    if (aTime == null && bTime == null) return a.compareTo(b);
                    if (aTime == null) return 1;
                    if (bTime == null) return -1;
                    final compared = bTime.compareTo(aTime);
                    return compared != 0 ? compared : a.compareTo(b);
                  });

                return ListView.builder(
                  itemCount: orderedUserIds.length,
                  itemBuilder: (context, index) {
                    final otherUserId = orderedUserIds[index];
                    final chatDoc = selectedChats[otherUserId];
                    final chatId = chatDoc?.id ?? '';
                    final lastMessage = selectedPreviews[otherUserId]?.text ??
                        (chatDoc == null ? 'Start a conversation' : 'Loading messages...');

                    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                      stream: FirebaseFirestore.instance
                          .collection('users')
                          .doc(otherUserId)
                          .snapshots(),
                      builder: (context, userSnapshot) {
                        final userData = userSnapshot.data?.data();
                        if (userData == null) return const SizedBox.shrink();
                        final fullName =
                        (userData['fullName'] ?? 'Unknown').toString();
                        final photo = (userData['profilePic'] ?? '').toString();

                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              vertical: 4, horizontal: 20),
                          leading: _userAvatar(photo, isDark),
                          title: Text(
                            fullName,
                            style: TextStyle(
                              color: isDark ? Colors.white : Colors.black,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: Text(
                            lastMessage,
                            style: TextStyle(
                                color: isDark ? Colors.white70 : Colors.black54),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () async {
                            var openedChatId = chatId;
                            if (openedChatId.isEmpty) {
                              try {
                                final newChat = await FirebaseFirestore.instance
                                    .collection('chats')
                                    .add({
                                  'users': [_currentUserId, otherUserId],
                                  'lastMessage': '',
                                });
                                openedChatId = newChat.id;
                              } catch (e) {
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text('Unable to start chat.')),
                                );
                                return;
                              }
                            }
                            if (!mounted) return;
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => UserChatScreen(
                                  chatId: openedChatId,
                                  recipientName: fullName,
                                  recipientPhoto: photo,
                                  recipientId: otherUserId,
                                ),
                              ),
                            );
                          },
                        );
                      },
                    );
                  },
                );
              },
            );
          },
        ),
        floatingActionButton: FloatingActionButton(
          tooltip: 'Groups',
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const GroupList()),
          ),
          backgroundColor: ThemeProvider.peach,
          child: const Icon(Icons.groups_rounded,
              color: Colors.black87, size: 28),
        ),
      ),
    );
  }
}

class _ChatPreview {
  final String text;
  final DateTime? timestamp;
  const _ChatPreview(this.text, this.timestamp);
}
