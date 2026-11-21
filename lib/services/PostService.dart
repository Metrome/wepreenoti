import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class PostService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseStorage _storage = FirebaseStorage.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  // Kept for compatibility with any existing calls to this property.
  // createPost now reads the actual user handle from Firestore.
  String? get userHandle => null;

  static const String _notificationUrl =
      'https://wepreenoti.onrender.com/notify-post-engagement';

  Future<void> createPost({
    required String title,
    required String type,
    String? text,
    required List<File> mediaFiles,
  }) async {
    try {
      final user = _auth.currentUser;
      if (user == null) throw StateError('User not logged in');

      final collection = type == 'Quotes'
          ? 'quotes'
          : type == 'Loops'
          ? 'loops'
          : 'posts';

      final profile = await _firestore.collection('users').doc(user.uid).get();
      final profileData = profile.data() ?? <String, dynamic>{};
      final handle = (profileData['handle'] ?? '').toString().trim();
      final name = (profileData['fullName'] ?? user.displayName ?? 'Guest')
          .toString();

      final mediaUrls = <String>[];
      for (var i = 0; i < mediaFiles.length; i++) {
        final file = mediaFiles[i];
        final ext = file.path.toLowerCase().endsWith('.mp4') ? '.mp4' : '.jpg';
        final fileName =
            '${user.uid}_${DateTime.now().microsecondsSinceEpoch}_$i$ext';
        final ref = _storage.ref().child('$collection/$fileName');
        final upload = await ref.putFile(file);
        mediaUrls.add(await upload.ref.getDownloadURL());
      }

      await _firestore.collection(collection).add({
        'title': title,
        'type': type,
        'text': text,
        'mediaUrls': mediaUrls,
        'user': name,
        'userId': user.uid,
        'timestamp': FieldValue.serverTimestamp(),
        'likes': <String>[],
        'commentCount': 0,
        'userHandle': handle,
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
    // Preserves the original app's displayed-count behavior.
    return likes.length * 2;
  }

  Future<void> notifyPostEngagement({
    required String collection,
    required String postId,
    required String type,
    String? commentId,
  }) async {
    final user = _auth.currentUser;
    if (user == null) return;

    try {
      final idToken = await user.getIdToken();
      if (idToken == null || idToken.isEmpty) return;
      final response = await http
          .post(
        Uri.parse(_notificationUrl),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $idToken',
        },
        body: jsonEncode({
          'collection': collection,
          'postId': postId,
          'type': type,
          if (commentId != null) 'commentId': commentId,
        }),
      )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode >= 400) {
        debugPrint('Post engagement push returned '
            '${response.statusCode}: ${response.body}');
      }
    } catch (error) {
      // Never report a successful like/comment as failed because of a push error.
      debugPrint('Post engagement push failed: $error');
    }
  }

  Future<void> toggleLike(String collection, String postId) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    if (!const {'posts', 'loops', 'quotes'}.contains(collection)) {
      throw ArgumentError.value(collection, 'collection');
    }

    final ref = _firestore.collection(collection).doc(postId);
    final newlyLiked = await _firestore.runTransaction<bool>((tx) async {
      final snapshot = await tx.get(ref);
      if (!snapshot.exists) return false;
      final data = snapshot.data() ?? <String, dynamic>{};
      final likes = data['likes'] is List
          ? List<dynamic>.from(data['likes'] as List)
          : <dynamic>[];
      final alreadyLiked = likes.contains(uid);
      tx.update(ref, {
        'likes': alreadyLiked
            ? FieldValue.arrayRemove([uid])
            : FieldValue.arrayUnion([uid]),
      });
      return !alreadyLiked;
    });

    if (newlyLiked) {
      await notifyPostEngagement(
        collection: collection,
        postId: postId,
        type: 'like',
      );
    }
  }

  Future<void> deletePost(String collection, String postId) async {
    try {
      final user = _auth.currentUser;
      if (user == null) throw StateError('User not logged in');

      final ref = _firestore.collection(collection).doc(postId);
      final snapshot = await ref.get();
      if (!snapshot.exists) return;
      final data = snapshot.data() ?? <String, dynamic>{};
      final owner = data.containsKey('userId')
          ? data['userId'] == user.uid
          : data['userEmail'] == user.email;
      if (!owner) throw StateError('Not authorized to delete this post');
      await ref.delete();
      // Firestore subcollections are not automatically deleted.
    } catch (e) {
      throw Exception('Failed to delete post: $e');
    }
  }
}
