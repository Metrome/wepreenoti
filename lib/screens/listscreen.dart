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
  late final Stream<QuerySnapshot<Map<String, dynamic>>>? _interactionsStream;
  late final Stream<QuerySnapshot<Map<String, dynamic>>>? _chatsStream;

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
    } else {
      _interactionsStream = null;
      _chatsStream = null;
    }
  }

  // Uses the same default avatar as UserChatScreen.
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
              icon: Icon(
                Icons.search,
                color: isDark ? Colors.white : Colors.black,
                size: 25,
              ),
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

            // Individual user document streams also work if more than 30 users
            // are mutual, unlike a single whereIn query.
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _chatsStream,
              builder: (context, chatSnap) {
                final chatDocs = chatSnap.data?.docs ?? [];
                return ListView.builder(
                  itemCount: mutualUserIds.length,
                  itemBuilder: (context, index) {
                    final otherUserId = mutualUserIds.elementAt(index);
                    String chatId = '';
                    String lastMessage = 'Start a conversation';
                    for (final chatDoc in chatDocs) {
                      final chatData = chatDoc.data();
                      final chatUsers = chatData['users'];
                      if (chatUsers is List && chatUsers.contains(otherUserId)) {
                        chatId = chatDoc.id;
                        final message = chatData['lastMessage'];
                        if (message is String && message.isNotEmpty) {
                          lastMessage = message;
                        }
                        break;
                      }
                    }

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
                                  'lastMessageTime': FieldValue.serverTimestamp(),
                                });
                                openedChatId = newChat.id;
                              } catch (e) {
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Unable to start chat.'),
                                  ),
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
