import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// An alias private to the member. Only the alias string is copied to messages.
/// Requires the Firestore rules supplied with this update.
class AnonymousGroupAliasService {
  static final _db = FirebaseFirestore.instance;
  static final _random = Random.secure();
  static final Map<String, String> _cache = {};

  static Future<String> forGroup(String groupId) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Sign in to use an anonymous group.');
    final key = '$uid:$groupId';
    if (_cache.containsKey(key)) return _cache[key]!;
    final ref = _db.collection('users').doc(uid)
        .collection('anonymousGroupAliases').doc(groupId);
    final existing = await ref.get();
    final previous = existing.data()?['alias'];
    if (previous is String && previous.isNotEmpty) {
      _cache[key] = previous;
      return previous;
    }
    const adjectives = ['Quiet','Silver','Amber','Hidden','Misty','Swift',
      'Blue','Calm','Bright','Wild','Gentle','Golden'];
    const nouns = ['Fox','Owl','Heron','River','Panda','Echo','Cedar',
      'Robin','Orchid','Moon','Cloud','Falcon'];
    final alias = '${adjectives[_random.nextInt(adjectives.length)]}'
        '${nouns[_random.nextInt(nouns.length)]}'
        '${1000 + _random.nextInt(9000)}';
    try {
      await ref.set({'alias': alias, 'createdAt': FieldValue.serverTimestamp()});
      _cache[key] = alias;
      return alias;
    } on FirebaseException catch (_) {
      final after = await ref.get();
      final saved = after.data()?['alias'];
      if (saved is String && saved.isNotEmpty) {
        _cache[key] = saved;
        return saved;
      }
      rethrow;
    }
  }
}
