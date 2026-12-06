import 'package:cloud_firestore/cloud_firestore.dart';

class SharedPostPayload {
  static const allowedCollections = {'posts', 'loops', 'quotes'};

  static void _validate(String id, String collection) {
    if (id.isEmpty || id.contains('/') || id == '.' || id == '..') {
      throw ArgumentError.value(id, 'postId', 'Invalid Firestore document ID');
    }
    if (!allowedCollections.contains(collection)) {
      throw ArgumentError.value(collection, 'collection', 'Unsupported collection');
    }
  }

  static String buildShareLink({
    required String postId,
    required String collection,
  }) {
    final id = postId.trim();
    final name = collection.trim().toLowerCase();
    _validate(id, name);
    return Uri(scheme: 'https', host: 'wepreenoti.onrender.com',
        pathSegments: ['post', name, id]).toString();
  }

  static Map<String, dynamic> fromData({
    required String postId,
    required String collection,
    required Map<String, dynamic> post,
  }) {
    final id = postId.trim();
    final name = collection.trim().toLowerCase();
    _validate(id, name);
    final kind = name == 'loops' ? 'loop' : name == 'quotes' ? 'quote'
        : (post['kind'] ?? post['type'] ?? 'post').toString();
    return <String, dynamic>{
      ...post,
      'postId': id,
      'originalPostId': id,
      'collection': name,
      'postCollection': name,
      'postPath': '$name/$id',
      'kind': kind,
      'shareUrl': buildShareLink(postId: id, collection: name),
    };
  }

  static Map<String, dynamic> fromDocument(
      DocumentSnapshot<Map<String, dynamic>> document) {
    if (!document.exists) throw StateError('Cannot share a missing post');
    return fromData(postId: document.id, collection: document.reference.parent.id,
        post: document.data() ?? <String, dynamic>{});
  }

  static Future<Map<String, dynamic>> fromPostId({
    required String postId,
    String collection = 'posts',
  }) async {
    final id = postId.trim();
    final name = collection.trim().toLowerCase();
    _validate(id, name);
    final doc = await FirebaseFirestore.instance.collection(name).doc(id).get();
    return fromDocument(doc);
  }
}
