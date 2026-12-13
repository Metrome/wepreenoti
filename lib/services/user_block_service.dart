import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Uses the existing users/{uid}.blockedUsers array; no migration is required.
class UserBlockService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  static Set<String> blockedIds(Map<String, dynamic>? data) {
    final value = data?['blockedUsers'];
    return value is List
        ? value.whereType<String>().where((id) => id.isNotEmpty).toSet()
        : <String>{};
  }

  void _validate(String ownerId, String targetId) {
    if (FirebaseAuth.instance.currentUser?.uid != ownerId ||
        ownerId.isEmpty ||
        targetId.isEmpty ||
        ownerId == targetId ||
        targetId.contains('/')) {
      throw StateError('Invalid block operation or signed-out account.');
    }
  }

  Future<void> blockUser(String ownerId, String targetId) async {
    _validate(ownerId, targetId);
    await _db.collection('users').doc(ownerId).update({
      'blockedUsers': FieldValue.arrayUnion([targetId]),
    });
  }

  Future<void> unblockUser(String ownerId, String targetId) async {
    _validate(ownerId, targetId);
    await _db.collection('users').doc(ownerId).update({
      'blockedUsers': FieldValue.arrayRemove([targetId]),
    });
  }

  /// Fresh two-way check for actions such as following and starting a DM.
  Future<bool> isBlockedEitherWay(String ownerId, String targetId) async {
    _validate(ownerId, targetId);
    final docs = await Future.wait([
      _db.collection('users').doc(ownerId)
          .get(const GetOptions(source: Source.server)),
      _db.collection('users').doc(targetId)
          .get(const GetOptions(source: Source.server)),
    ]);
    if (!docs[0].exists || !docs[1].exists) {
      throw StateError('User profile unavailable.');
    }
    return blockedIds(docs[0].data()).contains(targetId) ||
        blockedIds(docs[1].data()).contains(ownerId);
  }
}
