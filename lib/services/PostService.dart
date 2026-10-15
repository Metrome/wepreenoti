import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';

class PostService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseStorage _storage = FirebaseStorage.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  Null get userHandle => null;

  Future<void> createPost({
    required String title,
    required String type,
    String? text,
    required List<File> mediaFiles,
  }) async {
    try {
      final user = _auth.currentUser;
      if (user == null) throw Exception('User not logged in');

      // Determine collection based on type
      String collection;
      if (type == 'Quotes') {
        collection = 'quotes';
      } else if (type == 'Loops') {
        collection = 'loops';
      } else {
        collection = 'posts';  // Default for images/posts
      }

      // Upload media if any
      List<String> mediaUrls = [];
      if (mediaFiles.isNotEmpty) {
        for (var file in mediaFiles) {
          final fileName = '${user.uid}_${DateTime.now().millisecondsSinceEpoch}${file.path.endsWith('.mp4') ? '.mp4' : '.jpg'}';
          final ref = _storage.ref().child('$collection/$fileName');
          final uploadTask = ref.putFile(file);
          final snapshot = await uploadTask.whenComplete(() {});
          final url = await snapshot.ref.getDownloadURL();
          mediaUrls.add(url);
        }
      }

      // Create post in Firestore
      await _firestore.collection(collection).add({
        'title': title,
        'type': type,
        'text': text,
        'mediaUrls': mediaUrls,
        'user': user.displayName ?? 'Guest',  // Or fetch from user profile
        'userId': user.uid,
        'timestamp': FieldValue.serverTimestamp(),
        'likes': [],  // Array for users who liked
        'commentCount': 0,
        'userHandle': userHandle,           // ← Must exist
        'showHandle': true,
      });
    } catch (e) {
      throw Exception('Post creation failed: $e');
    }
  }

  bool isLikedByCurrentUser(DocumentSnapshot post) {
    final data = post.data() as Map<String, dynamic>?;
    final likes = data?['likes'] as List<dynamic>? ?? [];
    return likes.contains(_auth.currentUser?.uid);
  }


  int getLikeCount(DocumentSnapshot post) {
    final data = post.data() as Map<String, dynamic>?;
    final likes = data?['likes'] as List<dynamic>? ?? [];

    return likes.length * 2;
  }


  Future<void> toggleLike(String collection, String postId) async {
    final userId = _auth.currentUser?.uid;
    if (userId == null) return;

    final postRef = _firestore.collection(collection).doc(postId);
    final doc = await postRef.get();
    if (!doc.exists) return;
    
    final data = doc.data() as Map<String, dynamic>?;
    final likes = data?['likes'] as List<dynamic>? ?? [];

    if (likes.contains(userId)) {
      await postRef.update({
        'likes': FieldValue.arrayRemove([userId])
      });
    } else {
      await postRef.update({
        'likes': FieldValue.arrayUnion([userId])
      });
    }
  }

  Future<void> deletePost(String collection, String postId) async {
    try {
      final user = _auth.currentUser;
      if (user == null) throw Exception('User not logged in');

      final postRef = _firestore.collection(collection).doc(postId);
      final doc = await postRef.get();
      
      if (!doc.exists) return;
      
      final data = doc.data() as Map<String, dynamic>;
      
      // Check ownership - handles vary across collections (userEmail vs userId)
      bool isOwner = false;
      if (data.containsKey('userId')) {
        isOwner = data['userId'] == user.uid;
      } else if (data.containsKey('userEmail')) {
        isOwner = data['userEmail'] == user.email;
      }

      if (!isOwner) throw Exception('Not authorized to delete this post');

      await postRef.delete();
      
      // Also delete comments subcollection (Note: Firestore delete() doesn't delete subcollections automatically, 
      // but for small apps we usually just leave them or clean them up via Cloud Functions.
      // Here we just delete the main doc).
    } catch (e) {
      throw Exception('Failed to delete post: $e');
    }
  }
}