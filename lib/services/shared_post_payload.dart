import 'package:cloud_firestore/cloud_firestore.dart';

/// Builds a shareable preview that always carries the original document ID.
/// This does not send messages; PostShareSheet must persist this map as sharedPost.
class SharedPostPayload {
  static const allowedCollections = {'posts', 'loops', 'quotes'};

  static Map<String, dynamic> fromData({
    required String postId,
    required String collection,
    required Map<String, dynamic> post,
  }) {
    final id = postId.trim();
    final name = collection.trim().toLowerCase();
    if (id.isEmpty || id.contains('/') || id == '.' || id == '..') {
      throw ArgumentError.value(postId, 'postId', 'Invalid Firestore document ID');
    }
    if (!allowedCollections.contains(name)) {
      throw ArgumentError.value(collection, 'collection', 'Unsupported post collection');
    }

    final kind = name == 'loops'
        ? 'loop'
        : name == 'quotes'
        ? 'quote'
        : (post['kind'] ?? post['type'] ?? 'post').toString();

    // Avoid overwriting the canonical ID with unrelated IDs in post metadata.
    return <String, dynamic>{
      ...post,
      'postId': id,
      'originalPostId': id,
      'collection': name,
      'postCollection': name,
      'postPath': '$name/$id',
      'kind': kind,
    };
  }

  static Map<String, dynamic> fromDocument(
      DocumentSnapshot<Map<String, dynamic>> document,
      ) {
    if (!document.exists) {
      throw StateError('Cannot share a missing post');
    }
    return fromData(
      postId: document.id,
      collection: document.reference.parent.id,
      post: document.data() ?? <String, dynamic>{},
    );
  }

  static Future<Map<String, dynamic>> fromPostId({
    required String postId,
    String collection = 'posts',
  }) async {
    final id = postId.trim();
    final name = collection.trim().toLowerCase();
    if (id.isEmpty || id.contains('/') || !allowedCollections.contains(name)) {
      throw ArgumentError('Invalid original post ID or collection');
    }
    final doc = await FirebaseFirestore.instance.collection(name).doc(id).get();
    return fromDocument(doc);
  }
}
