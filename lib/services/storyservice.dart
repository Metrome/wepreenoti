
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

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

  /// Upload an image or video to Cloudinary.
  ///
  /// Returns the secure URL and public ID on success.
  Future<Map<String, String>?> uploadFileToStorage(
      File file,
      String userId,
      String fileType,
      ) async {
    try {
      if (!await file.exists()) {
        debugPrint('Story file not found: ${file.path}');
        return null;
      }

      final cloudName =
          dotenv.env['CLOUDINARY_CLOUD'] ?? 'dgawxp9ce';

      final uploadPreset =
          dotenv.env['CLOUDINARY_UPLOAD_PRESET'] ??
              'y_pree_upload';

      if (cloudName.trim().isEmpty ||
          uploadPreset.trim().isEmpty) {
        debugPrint(
          'Cloudinary cloud name or upload preset is missing.',
        );
        return null;
      }

      final uri = Uri.parse(
        'https://api.cloudinary.com/v1_1/'
            '$cloudName/auto/upload',
      );

      final request = http.MultipartRequest('POST', uri);

      request.files.add(
        await http.MultipartFile.fromPath(
          'file',
          file.path,
          filename: path.basename(file.path),
        ),
      );

      request.fields['upload_preset'] = uploadPreset;

      final response = await request.send();
      final responseBody =
      await response.stream.bytesToString();

      if (response.statusCode == 200) {
        final decoded = jsonDecode(responseBody);

        if (decoded is! Map<String, dynamic> ||
            decoded['secure_url'] is! String) {
          debugPrint(
            'Cloudinary returned an invalid upload response.',
          );
          return null;
        }

        return {
          'url': decoded['secure_url'] as String,
          'public_id':
          decoded['public_id'] as String? ?? '',
        };
      }

      debugPrint(
        'Cloudinary upload failed: '
            '${response.statusCode} - $responseBody',
      );

      return null;
    } catch (e, stackTrace) {
      debugPrint('Error uploading story to Cloudinary: $e');
      debugPrintStack(stackTrace: stackTrace);
      return null;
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


