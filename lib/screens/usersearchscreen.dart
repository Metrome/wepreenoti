import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/chatscreen.dart';
import 'package:wepree_beta_3/services/chatservice.dart';


class UserSearchScreen extends StatefulWidget {
  const UserSearchScreen({super.key});

  @override
  State<UserSearchScreen> createState() => _UserSearchScreenState();
}

class _UserSearchScreenState extends State<UserSearchScreen> {
  final TextEditingController _searchController = TextEditingController();
  final String currentUserId = FirebaseAuth.instance.currentUser!.uid;
  final ChatService chatService = ChatService();
  String searchQuery = '';
  bool hasStreamData = false;

  Stream<QuerySnapshot> _userStream() {
    return FirebaseFirestore.instance.collection('users').snapshots();
  }

  List<DocumentSnapshot> filterUsers(List<DocumentSnapshot> docs) {
    if (searchQuery.isEmpty) return []; // Hide users until input
    return docs.where((doc) {
      final data = doc.data() as Map<String, dynamic>;
      final fullName = (data['fullName'] ?? '').toString().toLowerCase();
      final uid = data['uid'] ?? '';
      return uid != currentUserId &&
          fullName.startsWith(searchQuery.toLowerCase()); // strict startsWith
    }).toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gradient = isDark ? null : ThemeProvider.lightGradient;
    final textColor = isDark ? ThemeProvider.peach : Colors.black;

    return Container(
      decoration: BoxDecoration(
        gradient: gradient,
        color: isDark ? Colors.black : null,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text("Search Users", style: TextStyle(color: textColor)),
          backgroundColor: Colors.transparent,
          elevation: 0,
          iconTheme: IconThemeData(color: textColor),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12.0),
              child: TextField(
                controller: _searchController,
                style: TextStyle(color: isDark ? Colors.white : Colors.black),
                onChanged: (value) {
                  setState(() {
                    searchQuery = value.trim();
                  });
                },
                decoration: InputDecoration(
                  hintText: "Search by name...",
                  hintStyle: TextStyle(color: isDark ? Colors.white54 : Colors.black54),
                  filled: true,
                  fillColor: isDark ? Colors.white10 : Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  suffixIcon: IconButton(
                    icon: Icon(Icons.clear, color: textColor),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => searchQuery = '');
                    },
                  ),
                ),
              ),
            ),
            Expanded(
              child: StreamBuilder<QuerySnapshot>(
                stream: _userStream(),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return ListView.builder(
                      itemCount: 1,
                      itemBuilder: (_, __) => const UserShimmer(),
                    );
                  }

                  if (snapshot.hasError) {
                    return Center(child: Text("Something went wrong.", style: TextStyle(color: textColor)));
                  }

                  if (snapshot.hasData) {
                    hasStreamData = true;
                    final allUsers = snapshot.data!.docs;
                    final filteredUsers = filterUsers(allUsers);

                    if (searchQuery.isEmpty) {
                      return Center(child: Text("Start typing to search users...", style: TextStyle(color: textColor)));
                    }

                    if (filteredUsers.isEmpty) {
                      return Center(child: Text("No users match your search.", style: TextStyle(color: textColor)));
                    }

                    return ListView.builder(
                      itemCount: filteredUsers.length,
                      itemBuilder: (context, index) {
                        final user = filteredUsers[index].data() as Map<String, dynamic>;
                        final uid = user['uid'] ?? '';
                        final name = user['fullName'] ?? 'Unknown';
                        final handle = user['handle'] ?? '';
                        final email = user['email'] ?? '';
                        final photo = (user['profilePic'] ?? user['Photo'] ?? '').toString();

                        ImageProvider avatar;
                        if (photo.isNotEmpty && Uri.tryParse(photo)?.hasAbsolutePath == true) {
                          avatar = NetworkImage(photo);
                        } else {
                          avatar = const AssetImage('assets/user_icon.png');
                        }

                        return ListTile(
                          leading: CircleAvatar(
                            backgroundImage: avatar,
                          ),
                          title: Text(name, style: TextStyle(color: isDark ? Colors.white : Colors.black)),
                          subtitle: Text(email, style: TextStyle(color: isDark ? Colors.white70 : Colors.black54)),
                          onTap: () async {
                            try {
                              final chatId = await chatService.getChatId(currentUserId, uid);
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => UserChatScreen(
                                    chatId: chatId,
                                    recipientName: name,
                                    recipientPhoto: photo,
                                    recipientId: uid,
                                    recipientHandle: handle.isNotEmpty ? '@$handle' : name,
                                  ),
                                ),
                              );
                            } catch (e) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text("Failed to start chat: $e")),
                              );
                            }
                          },
                        );
                      },
                    );
                  }

                  return hasStreamData
                      ? Center(child: Text("No users found.", style: TextStyle(color: textColor)))
                      : const SizedBox();
                },
              ),
            )
          ],
        ),
      ),
    );
  }
}

class UserShimmer extends StatelessWidget {
  const UserShimmer({super.key});

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: Colors.grey.shade300,
      highlightColor: Colors.white,
      child: ListTile(
        leading: const CircleAvatar(radius: 24, backgroundColor: Colors.grey),
        title: Container(height: 12, color: Colors.grey, margin: const EdgeInsets.only(bottom: 6)),
        subtitle: Container(height: 10, color: Colors.grey),
      ),
    );
  }
}
