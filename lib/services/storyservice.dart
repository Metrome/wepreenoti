
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'cloudflare_media_service.dart';

class Story {
  final String id;
  final String uid;
  final String userName;
  final String title;
  final String? text;
// ARGB color of a text-only story, null for legacy/media stories.
  final int? backgroundColor;

// A story can contain at most one media item.
  final List<String> mediaUrls;
  final List<String> mediaTypes;
  final List<String> mediaKeys;
  final String? mediaStorage;

// Caption belonging to the media item.
  final List<String> mediaCaptions;

  final Timestamp timestamp;
  final Timestamp expiresAt;
  final List<String> viewers;
  final List<String> likes;

  Story({
    required this.id,
    required this.uid,
    required this.userName,
    required this.title,
    this.text,
    this.backgroundColor,
    required this.mediaUrls,
    required this.mediaTypes,
    this.mediaKeys = const [],
    this.mediaStorage,
    this.mediaCaptions = const [],
    required this.timestamp,
    required this.expiresAt,
    this.viewers = const [],
    this.likes = const [],
  });

  factory Story.fromDoc(DocumentSnapshot doc) {
    final rawData = doc.data();

    final Map<String, dynamic> data =
    rawData is Map<String, dynamic>
        ? rawData
        : <String, dynamic>{};

    final rawUrls = data['mediaUrls'];
    final rawTypes = data['mediaTypes'];
    final rawKeys = data['mediaKeys'];
    final rawCaptions = data['mediaCaptions'];
    final rawViewers = data['viewers'];
    final rawLikes = data['likes'];

// Limit new reads to one media item.
    final allUrls = rawUrls is List
        ? rawUrls.whereType<String>().toList()
        : <String>[];

    final allTypes = rawTypes is List
        ? rawTypes.whereType<String>().toList()
        : <String>[];

    final allCaptions = rawCaptions is List
        ? rawCaptions.whereType<String>().toList()
        : <String>[];

    final urls = allUrls.take(1).toList();
    final types = allTypes.take(1).toList();

    final captions = urls.isEmpty
        ? <String>[]
        : <String>[
      allCaptions.isNotEmpty
          ? allCaptions.first
          : (data['text'] as String? ?? ''),
    ];

    return Story(
// This is the actual Firestore document ID.
      id: doc.id,
      uid: data['uid'] as String? ?? '',
      userName: data['userName'] as String? ?? '',
      title: data['title'] as String? ?? '',
      text: data['text'] as String?,
      backgroundColor: data['backgroundColor'] is int
          ? data['backgroundColor'] as int
          : null,
      mediaUrls: urls,
      mediaTypes: types,
      mediaKeys: rawKeys is List
          ? rawKeys.whereType<String>().toList()
          : <String>[],
      mediaStorage: data['mediaStorage'] is String
          ? data['mediaStorage'] as String
          : null,
      mediaCaptions: captions,
      timestamp: data['timestamp'] is Timestamp
          ? data['timestamp'] as Timestamp
          : Timestamp.now(),
      expiresAt: data['expiresAt'] is Timestamp
          ? data['expiresAt'] as Timestamp
          : Timestamp.now(),
      viewers: rawViewers is List
          ? rawViewers.whereType<String>().toList()
          : <String>[],
      likes: rawLikes is List
          ? rawLikes.whereType<String>().toList()
          : <String>[],
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'uid': uid,
      'userName': userName,
      'title': title,
      'text': text,
      'backgroundColor': backgroundColor,
      'mediaUrls': mediaUrls.take(1).toList(),
      'mediaTypes': mediaTypes.take(1).toList(),
      if (mediaKeys.isNotEmpty) 'mediaKeys': List<String>.from(mediaKeys),
      if (mediaStorage != null) 'mediaStorage': mediaStorage,
      'mediaCaptions': mediaCaptions.take(1).toList(),
      'timestamp': timestamp,
      'expiresAt': expiresAt,
      'viewers': viewers,
      'likes': likes,
    };
  }

  String captionForMedia(int index) {
    if (index >= 0 && index < mediaCaptions.length) {
      return mediaCaptions[index];
    }

// Compatibility with older stories that used the text field.
    if (mediaCaptions.isEmpty) {
      return text ?? '';
    }

    return '';
  }
}

class StoryService {
  final FirebaseFirestore firestore =
      FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>>
  get _storiesCollection =>
      firestore.collection('stories');

  String? get viewerUid =>
      FirebaseAuth.instance.currentUser?.uid;

  /// Upload a Lifeline using the authenticated Cloudflare Worker.
  ///
  /// Lifelines use their own category so R2 retention cannot affect posts.
  /// Returns the URL and the R2 key needed for later owner-authorized deletion.
  Future<Map<String, String>?> uploadFileToStorage(
      File file,
      String userId,
      String fileType,
      ) async {
    if (viewerUid != userId || userId.trim().isEmpty) {
      throw StateError('Please sign in as the Lifeline owner.');
    }
    if (fileType != 'image' && fileType != 'video') {
      throw ArgumentError.value(fileType, 'fileType', 'Expected image or video');
    }

    final media = CloudflareMediaService();
    String? uploadedKey;
    try {
      final result = await media.uploadFile(file, category: 'stories');
      final rawKey = result['key'];
      if (rawKey is String && rawKey.trim().isNotEmpty) {
        uploadedKey = rawKey;
      }
      final rawUrl = result['url'];
      final url = rawUrl is String ? rawUrl.trim() : '';
      final uri = Uri.tryParse(url);
      if (uploadedKey == null ||
          uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        throw StateError('Cloudflare returned incomplete media details.');
      }
      return {
        'url': url,
        'key': uploadedKey,
      };
    } catch (error, stackTrace) {
      // Nothing has been saved to Firestore yet, so this upload is unreferenced.
      if (uploadedKey != null && viewerUid == userId) {
        try {
          await media.deleteFile(uploadedKey);
        } catch (cleanupError) {
          debugPrint('Lifeline upload cleanup failed: $cleanupError');
        }
      }
      debugPrint('Lifeline upload failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      return null;
    } finally {
      media.dispose();
    }
  }

  /// Remove an uncommitted upload or media belonging to this signed-in owner.
  /// The Worker must enforce key ownership independently of the client.
  Future<void> deleteUploadedMedia(String key, String ownerUid) async {
    if (viewerUid != ownerUid || ownerUid.trim().isEmpty) {
      throw StateError('You can only remove your own uploaded media.');
    }
    final media = CloudflareMediaService();
    try {
      await media.deleteFile(key);
    } finally {
      media.dispose();
    }
  }

  /// Save a story with zero or one media item.
  Future<void> addStory({
    required String uid,
    required String userName,
    required String title,
    String? text,
    int? backgroundColor,
    required List<String> mediaUrls,
    required List<String> mediaTypes,
    required Duration duration,
    required DateTime expiresAt,
    List<String> mediaCaptions = const [],
    List<String> mediaKeys = const [],
  }) async {
    if (uid.trim().isEmpty) {
      throw ArgumentError('User ID is required.');
    }

    if (mediaUrls.length > 1 || mediaTypes.length > 1) {
      throw ArgumentError(
        'A story can contain only one image or video.',
      );
    }

    if (mediaUrls.length != mediaTypes.length) {
      throw ArgumentError(
        'The media URL and media type must match.',
      );
    }

    if (mediaUrls.any((url) => url.trim().isEmpty)) {
      throw ArgumentError('The media URL cannot be empty.');
    }
    if (mediaKeys.isNotEmpty &&
        (mediaKeys.length != mediaUrls.length ||
            mediaKeys.any((key) => key.trim().isEmpty))) {
      throw ArgumentError('Each uploaded media URL must have a matching key.');
    }

    final now = DateTime.now();

    final effectiveExpiresAt = expiresAt.isAfter(now)
        ? expiresAt
        : now.add(duration);

    final captions = mediaUrls.isEmpty
        ? <String>[]
        : <String>[
      mediaCaptions.isNotEmpty
          ? mediaCaptions.first
          : '',
    ];

    final storyData = <String, dynamic>{
      'uid': uid,
      'userName': userName,
      'title': title,

// Retain text for text-only stories and old-story compatibility.
      'text': text?.trim() ?? '',
      if (mediaUrls.isEmpty && backgroundColor != null)
        'backgroundColor': backgroundColor,

      'mediaUrls': List<String>.from(mediaUrls),
      'mediaTypes': List<String>.from(mediaTypes),
      if (mediaKeys.isNotEmpty) 'mediaKeys': List<String>.from(mediaKeys),
      if (mediaKeys.isNotEmpty) 'mediaStorage': 'cloudflare',
      'mediaCaptions': captions,

      'timestamp': Timestamp.fromDate(now),
      'expiresAt': Timestamp.fromDate(effectiveExpiresAt),
      'viewers': <String>[],
      'likes': <String>[],
    };

// Firestore creates the document ID automatically.
    final created = await _storiesCollection.add(storyData);
// Push alerts are best-effort; a Render outage must not undo a saved story.
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser != null && currentUser.uid == uid) {
      try {
        final token = await currentUser.getIdToken();
        if (token != null && token.isNotEmpty) {
          final response = await http.post(
            Uri.parse('https://wepreenoti.onrender.com/notify-story-posted'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({'storyId': created.id}),
          ).timeout(const Duration(seconds: 15));
          if (response.statusCode >= 400) {
            debugPrint('Story notification HTTP ${response.statusCode}: ${response.body}');
          }
        }
      } catch (e) {
        debugPrint('Story notification failed (story saved): $e');
      }
    }
  }

  /// Fetch active stories grouped by user ID.
  Stream<Map<String, List<Story>>> fetchActiveStories() {
    return _storiesCollection
        .where(
      'expiresAt',
      isGreaterThan: Timestamp.now(),
    )
        .snapshots()
        .map((snapshot) {
      final Map<String, List<Story>> groupedStories = {};

      for (final doc in snapshot.docs) {
        final story = Story.fromDoc(doc);

        final hasMedia = story.mediaUrls.isNotEmpty;
        final hasText =
            story.text?.trim().isNotEmpty ?? false;

        if (!hasMedia && !hasText) {
          continue;
        }

        groupedStories.putIfAbsent(
          story.uid,
              () => <Story>[],
        );

        groupedStories[story.uid]!.add(story);
      }

      for (final stories in groupedStories.values) {
        stories.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      }

      return groupedStories;
    });
  }

  /// Fetch active stories for a specific user, oldest first.
  Future<List<Story>> fetchUserStories(String uid) async {
    final snapshot = await _storiesCollection
        .where('uid', isEqualTo: uid)
        .where(
      'expiresAt',
      isGreaterThan: Timestamp.now(),
    )
        .orderBy('timestamp', descending: false)
        .get();

    return snapshot.docs
        .map((doc) => Story.fromDoc(doc))
        .where((story) {
      return story.mediaUrls.isNotEmpty ||
          (story.text?.trim().isNotEmpty ?? false);
    }).toList();
  }

  /// Fetch active stories for a specific user.
  Future<List<Story>> fetchUserActiveStories(
      String userId,
      ) async {
    final snapshot = await _storiesCollection
        .where('uid', isEqualTo: userId)
        .where(
      'expiresAt',
      isGreaterThan: Timestamp.now(),
    )
        .get();

    final stories = snapshot.docs
        .map((doc) => Story.fromDoc(doc))
        .where((story) {
      return story.mediaUrls.isNotEmpty ||
          (story.text?.trim().isNotEmpty ?? false);
    }).toList();

    stories.sort(
          (a, b) => a.timestamp.compareTo(b.timestamp),
    );

    return stories;
  }

  /// Real-time story reactions for the viewer button.
  Stream<List<String>> watchStoryLikes(String storyId) {
    return _storiesCollection.doc(storyId).snapshots().map((snapshot) {
      final raw = snapshot.data()?['likes'];
      return raw is List ? raw.whereType<String>().toList() : <String>[];
    });
  }

  /// Like or unlike a story for the currently signed-in user.
  /// Uses a transaction so concurrent reactions are not overwritten.
  Future<void> toggleStoryLike(String storyId) async {
    final uid = viewerUid;
    if (uid == null) {
      throw StateError('Sign in to like a story.');
    }
    final ref = _storiesCollection.doc(storyId);
    await firestore.runTransaction((tx) async {
      final snapshot = await tx.get(ref);
      if (!snapshot.exists) {
        throw StateError('This story no longer exists.');
      }
      final raw = snapshot.data()?['likes'];
      final likes = raw is List ? raw.whereType<String>().toList() : <String>[];
      if (likes.contains(uid)) {
        likes.remove(uid);
      } else {
        likes.add(uid);
      }
      tx.update(ref, {'likes': likes});
    });
  }

  /// Mark a story as viewed without duplicating viewer IDs.
  Future<void> markStoryViewed(
      String storyId,
      String viewerId,
      ) async {
    final id = storyId.trim();

    if (id.isEmpty || viewerId.trim().isEmpty) {
      return;
    }

    final docRef = _storiesCollection.doc(id);

    await firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(docRef);

      if (!snapshot.exists) return;

      final data = snapshot.data();

      if (data == null) return;

      final viewers = List<String>.from(
        data['viewers'] ?? const [],
      );

      if (!viewers.contains(viewerId)) {
        viewers.add(viewerId);

        transaction.update(docRef, {
          'viewers': viewers,
        });
      }
    });

    try {
      await docRef.collection('views').doc(viewerId).set({
        'viewedAt': Timestamp.now(),
      });
    } catch (e) {
      debugPrint('Error recording story view: $e');
    }
  }

  /// Delete a story owned by the currently signed-in user.
  ///
  /// Pass the Firestore document ID, not the user's UID.
  Future<void> deleteStory(String storyId) async {
    final currentUser = FirebaseAuth.instance.currentUser;

    if (currentUser == null) {
      throw Exception(
        'You must be signed in to delete a story.',
      );
    }

    final id = storyId.trim();

    if (id.isEmpty) {
      throw ArgumentError(
        'Story ID is missing. Pass the Firestore document ID.',
      );
    }

    final storyRef = _storiesCollection.doc(id);
    final snapshot = await storyRef.get();

    if (!snapshot.exists) {
      throw Exception('This story no longer exists.');
    }

    final data = snapshot.data();

    if (data == null || data['uid'] != currentUser.uid) {
      throw Exception(
        'You can only delete your own stories.',
      );
    }

// Delete only the stored R2 keys of this owner's Cloudflare Lifeline.
    // Keep the Firestore document available for retry if a media deletion fails.
    if (data['mediaStorage'] == 'cloudflare' && data['mediaKeys'] is List) {
      final keys = (data['mediaKeys'] as List)
          .whereType<String>()
          .where((key) => key.trim().isNotEmpty)
          .toSet();
      for (final key in keys) {
        await deleteUploadedMedia(key, currentUser.uid);
      }
    }

// Delete view records in batches.
    final viewsSnapshot =
    await storyRef.collection('views').get();

    for (var i = 0; i < viewsSnapshot.docs.length; i += 400) {
      final batch = firestore.batch();

      final end = (i + 400 < viewsSnapshot.docs.length)
          ? i + 400
          : viewsSnapshot.docs.length;

      for (final view
      in viewsSnapshot.docs.sublist(i, end)) {
        batch.delete(view.reference);
      }

      await batch.commit();
    }

// Delete the story document itself.
    await storyRef.delete();
  }
}


