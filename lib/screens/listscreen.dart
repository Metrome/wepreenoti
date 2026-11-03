import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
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
  static const Color peach = Color(0xFFFFD3AC);
  static const Color greenSage = Color(0xFF98A869);

  final Map<String, String> _lastMessages = {};
  String? _currentUserId;

  @override
  void initState() {
    super.initState();
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      _currentUserId = user.uid;
    }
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
          body: Center(
            child: Text('User not logged in', style: TextStyle(color: Colors.white)),
          ),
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
              fontSize: 24.0,
              fontWeight: FontWeight.bold,
            ),
          ),
          backgroundColor: Colors.transparent,
          elevation: 0.0,
          actions: [
            IconButton(
              icon: Icon(
                Icons.search,
                color: isDark ? Colors.white : Colors.black,
                size: 25.0,
              ),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const UserSearchScreen(),
                  ),
                );
              },
            ),
          ],
        ),
        body: StreamBuilder<QuerySnapshot>(
          stream: FirebaseFirestore.instance
              .collection('wepree_interactions')
              .where('users', arrayContains: _currentUserId)
              .where('isMutual', isEqualTo: true)
              .snapshots(),
          builder: (context, interactionSnap) {
            if (interactionSnap.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator(color: ThemeProvider.peach));
            }

            if (!interactionSnap.hasData || interactionSnap.data!.docs.isEmpty) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.message_outlined, size: 80, color: isDark ? Colors.white24 : Colors.black26),
                    const SizedBox(height: 16),
                    Text(
                      "No mutual WEPREE yet",
                      style: TextStyle(color: isDark ? Colors.white70 : Colors.black54, fontSize: 18),
                    ),
                    Text(
                      "WEPREE users to start chatting!",
                      style: TextStyle(color: isDark ? Colors.white38 : Colors.black38, fontSize: 14),
                    ),
                  ],
                ),
              );
            }

            final mutualUserIds = interactionSnap.data!.docs.map((doc) {
              final users = List<String>.from(doc['users']);
              return users.firstWhere((id) => id != _currentUserId);
            }).toList();

            return StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('users')
                  .where(FieldPath.documentId, whereIn: mutualUserIds)
                  .snapshots(),
              builder: (context, userSnapshot) {
                if (!userSnapshot.hasData) return const SizedBox();

                final users = userSnapshot.data!.docs;

                return ListView.builder(
                  itemCount: users.length,
                  itemBuilder: (context, index) {
                    final userDoc = users[index];
                    final data = userDoc.data() as Map<String, dynamic>;
                    final fullName = data['fullName'] ?? 'Unknown';
                    final photo = data['profilePic'] ?? '';
                    final otherUserId = userDoc.id;

                    return StreamBuilder<QuerySnapshot>(
                      stream: FirebaseFirestore.instance
                          .collection('chats')
                          .where('users', arrayContains: _currentUserId)
                          .snapshots(),
                      builder: (context, chatSnap) {
                        String lastMessage = 'Start a conversation';
                        String chatId = '';
                        
                        if (chatSnap.hasData) {
                          for (var doc in chatSnap.data!.docs) {
                            final List<dynamic> usersInChat = doc['users'];
                            if (usersInChat.contains(otherUserId)) {
                              chatId = doc.id;
                              lastMessage = doc['lastMessage'] ?? 'Start a conversation';
                              break;
                            }
                          }
                        }

                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 20),
                          leading: CircleAvatar(
                            radius: 25,
                            backgroundImage: photo.isNotEmpty ? NetworkImage(photo) : null,
                            child: photo.isEmpty ? const Icon(Icons.person) : null,
                          ),
                          title: Text(
                            fullName,
                            style: TextStyle(
                              color: isDark ? Colors.white : Colors.black,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: Text(
                            lastMessage,
                            style: TextStyle(color: isDark ? Colors.white70 : Colors.black54),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () async {
                            if (chatId.isEmpty) {
                              final newChat = await FirebaseFirestore.instance
                                  .collection('chats')
                                  .add({
                                'users': [_currentUserId, otherUserId],
                                'lastMessage': '',
                                'lastMessageTime': FieldValue.serverTimestamp(),
                              });
                              chatId = newChat.id;
                            }

                            if (mounted) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => UserChatScreen(
                                    chatId: chatId,
                                    recipientName: fullName,
                                    recipientPhoto: photo,
                                    recipientId: otherUserId,
                                  ),
                                ),
                              );
                            }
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
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const GroupList()),
            );
          },
          backgroundColor: ThemeProvider.peach,
          child: const Icon(
            Icons.groups_rounded,
            color: Colors.black87,
            size: 28,
          ),
        ),
      ),
    );
  }
}
