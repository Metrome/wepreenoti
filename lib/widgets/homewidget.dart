import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/services/PostService.dart';
import 'package:wepree_beta_3/widgets/postcard.dart';
import 'package:cloud_firestore/cloud_firestore.dart';


class HomeWidget extends StatefulWidget {
  const HomeWidget({super.key, required this.title});
  final String title;

  @override
  State<HomeWidget> createState() => _HomeWidgetState();
}

class _HomeWidgetState extends State<HomeWidget> {
  final PageController _pageController = PageController();
  final PostService _postService = PostService();

  get groupType => null;

  get groupName => null;

  get groupPic => null;

  String get groupCategory => 'General';

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentUser = FirebaseAuth.instance.currentUser;
    return StreamBuilder<DocumentSnapshot>(
      stream: currentUser != null
          ? FirebaseFirestore.instance.collection('users').doc(currentUser.uid).snapshots()
          : null,
      builder: (context, userSnap) {
        final userData = userSnap.data?.data() as Map<String, dynamic>?;
        final userGroups = List<String>.from(userData?['groups'] ?? []);

        return StreamBuilder<QuerySnapshot>(
          stream: FirebaseFirestore.instance
              .collection('posts')
              .orderBy('timestamp', descending: true)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator(color: Colors.green));
            }
            if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
              return const Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.image, size: 90, color: Colors.grey),
                    SizedBox(height: 24),
                    Text("No Posts yet", style: TextStyle(fontSize: 20)),
                    Text("Share your first post!", style: TextStyle(color: Colors.grey)),
                  ],
                ),
              );
            }

            final docs = snapshot.data!.docs;
            return ListView.builder(
              padding: EdgeInsets.zero,
              itemCount: docs.length,
              itemBuilder: (context, index) {
                final doc = docs[index];
                final data = doc.data() as Map<String, dynamic>;

                final groupId = data['groupId'] ?? '';
                final isMember = userGroups.contains(groupId);
                final imageUrl = data['imageUrl'] ?? '';
                final user = data['user'] ?? 'Someone';

                if (imageUrl.isEmpty) {
                  return _buildUploadingCard(groupName ?? 'Group', user);
                }

                return PostCard(
                  post: doc,
                  postService: _postService,
                  collection: 'posts',
                  isMember: isMember,
                  allPosts: docs,
                  initialIndex: index,
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildUploadingCard(String groupName, String user) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: ListTile(
        leading: const CircularProgressIndicator(color: Colors.green),
        title: Text(groupName),
        subtitle: Text("Posted by $user • Uploading..."),
      ),
    );
  }
}
