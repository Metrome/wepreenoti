import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/services/PostService.dart';
import 'package:wepree_beta_3/widgets/postcard.dart';

class HomeWidget extends StatefulWidget {
  const HomeWidget({super.key, required this.title});

  final String title;

  @override
  State<HomeWidget> createState() => _HomeWidgetState();
}

class _HomeWidgetState extends State<HomeWidget> {
  final PostService _postService = PostService();
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _postsStream;
  final Map<String, Stream<DocumentSnapshot<Map<String, dynamic>>>>
  _groupStreams = {};

  @override
  void initState() {
    super.initState();
    _postsStream = FirebaseFirestore.instance
        .collection('posts')
        .orderBy('timestamp', descending: true)
        .snapshots();
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> _groupStream(
      String groupId,
      ) {
    return _groupStreams.putIfAbsent(
      groupId,
          () => FirebaseFirestore.instance
          .collection('groups')
          .doc(groupId)
          .snapshots(),
    );
  }

  bool _isGroupMember(Map<String, dynamic> group, String uid) {
    final members = group['members'];
    if (members is List && members.any((member) => member.toString() == uid)) {
      return true;
    }

    final adminId = (group['adminId'] ?? group['admin'] ?? '').toString();
    if (adminId == uid) return true;

    final adminIds = group['adminIds'];
    return adminIds is List &&
        adminIds.any((admin) => admin.toString() == uid);
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _postsStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Could not load posts.'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final docs = snapshot.data!.docs;
        if (docs.isEmpty) {
          return const Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.image, size: 90, color: Colors.grey),
                SizedBox(height: 24),
                Text('No Posts yet', style: TextStyle(fontSize: 20)),
                Text('Share your first post!',
                    style: TextStyle(color: Colors.grey)),
              ],
            ),
          );
        }

        return ListView.builder(
          padding: EdgeInsets.zero,
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final doc = docs[index];
            final data = doc.data();
            final groupId = (data['groupId'] ?? '').toString().trim();
            final imageUrl = (data['imageUrl'] ?? '').toString();
            final username = (data['user'] ?? 'Someone').toString();
            final groupName = (data['groupName'] ?? 'Group').toString();

            if (imageUrl.isEmpty) {
              return _buildUploadingCard(groupName, username);
            }

            Widget buildCard(bool isMember) => PostCard(
              // Remount only this card when its membership status changes,
              // in case PostCard stores the initial isMember value.
              key: ValueKey('post-${doc.id}-member-$isMember'),
              post: doc,
              postService: _postService,
              collection: 'posts',
              isMember: isMember,
              allPosts: docs,
              initialIndex: index,
            );

            // An unassociated post has no group to join.
            // PostCard should hide its Join button when groupId is empty.
            if (groupId.isEmpty || uid == null) {
              return buildCard(false);
            }

            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              key: ValueKey('membership-$groupId-${doc.id}'),
              stream: _groupStream(groupId),
              builder: (context, groupSnapshot) {
                final groupData = groupSnapshot.data?.data();
                // Do not claim the user has joined before membership is known.
                final isMember = groupData != null &&
                    _isGroupMember(groupData, uid);
                return buildCard(isMember);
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
        leading: const CircularProgressIndicator(),
        title: Text(groupName),
        subtitle: Text('Posted by $user • Uploading...'),
      ),
    );
  }
}
