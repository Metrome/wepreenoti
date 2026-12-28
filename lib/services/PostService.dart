import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'cloudflare_media_service.dart';

class PostService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseStorage _storage = FirebaseStorage.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final CloudflareMediaService _mediaService = CloudflareMediaService();

  String? get userHandle => null;

  static const String _notificationUrl =
      'https://wepreenoti.onrender.com/notify-post-engagement';

  Future<void> createPost({
    required String title,
    required String type,
    String? text,
    required List<File> mediaFiles,
  }) async {
    final uploadedKeys = <String>[];

    try {
      final user = _auth.currentUser;
      if (user == null) throw StateError('User not logged in');

      final collection = type == 'Quotes'
          ? 'quotes'
          : type == 'Loops'
              ? 'loops'
              : 'posts';

      // Keep your existing Firestore collection names. Quotes are stored
      // under the posts media category; Loops use the loops category.
      final mediaCategory = type == 'Loops' ? 'loops' : 'posts';

      final profile =
          await _firestore.collection('users').doc(user.uid).get();
      final profileData = profile.data() ?? <String, dynamic>{};
      final handle = (profileData['handle'] ?? '').toString().trim();
      final name = (profileData['fullName'] ?? user.displayName ?? 'Guest')
          .toString();

      final mediaUrls = <String>[];
      final mediaKeys = <String>[];
      final mediaTypes = <String>[];

      for (final file in mediaFiles) {
        final uploaded = await _mediaService.uploadFile(
          file,
          category: mediaCategory,
        );

        final key = uploaded['key'] as String;
        uploadedKeys.add(key);

        final url = uploaded['url'];
        if (url is String && url.isNotEmpty) {
          mediaUrls.add(url);
        }

        mediaKeys.add(key);
        mediaTypes.add(uploaded['contentType'] as String);
      }

      await _firestore.collection(collection).add({
        'title': title,
        'type': type,
        'text': text,
        'mediaUrls': mediaUrls,
        'mediaKeys': mediaKeys,
        'mediaTypes': mediaTypes,
        'mediaStorage': 'cloudflare',
        'user': name,
        'userId': user.uid,
        'timestamp': FieldValue.serverTimestamp(),
        'likes': <String>[],
        'commentCount': 0,
        'userHandle': handle,
        'showHandle': true,
      });
    } catch (e) {
      // If Firestore creation fails after uploading, try to remove the
      // newly uploaded R2 objects to avoid leaving orphaned media.
      for (final key in uploadedKeys) {
        try {
          await _mediaService.deleteFile(key);
        } catch (cleanupError) {
          debugPrint('Cloudflare upload cleanup failed: $cleanupError');
        }
      }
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
        debugPrint(
          'Post engagement push returned '
          '${response.statusCode}: ${response.body}',
        );
      }
    } catch (error) {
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

      if (!const {'posts', 'loops', 'quotes'}.contains(collection)) {
        throw ArgumentError.value(collection, 'collection');
      }

      final ref = _firestore.collection(collection).doc(postId);
      final snapshot = await ref.get();
      if (!snapshot.exists) return;

      final data = snapshot.data() ?? <String, dynamic>{};
      final owner = data.containsKey('userId')
          ? data['userId'] == user.uid
          : data['userEmail'] == user.email;
      if (!owner) {
        throw StateError('Not authorized to delete this post');
      }

      final mediaKeys = List<String>.from(
        (data['mediaKeys'] as List<dynamic>?) ?? const [],
      );
      final mediaUrls = List<String>.from(
        (data['mediaUrls'] as List<dynamic>?) ?? const [],
      );

      // Delete Cloudflare R2 objects first.
      for (final key in mediaKeys) {
        await _mediaService.deleteFile(key);
      }

      // Backward compatibility: remove old Firebase Storage media URLs
      // from posts created before the Cloudflare migration.
      for (final mediaUrl in mediaUrls) {
        if (mediaUrl.contains('firebasestorage.googleapis.com') ||
            mediaUrl.contains('firebasestorage.app')) {
          try {
            await _storage.refFromURL(mediaUrl).delete();
          } on FirebaseException catch (e) {
            if (e.code != 'object-not-found') rethrow;
          }
        }
      }

      await ref.delete();
      // Firestore subcollections are not automatically deleted.
    } catch (e) {
      throw Exception('Failed to delete post: $e');
    }
  }
}
