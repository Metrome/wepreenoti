
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

class DatabaseService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  // ============================================================
  // UPDATE PROFILE
  // ============================================================

  Future<void> updateProfile({
    required String uid,
    required String fullName,
    required String handle,
    required String bio,
    required String link,
    required String profilePic,
  }) async {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      throw StateError(
        'You must be signed in to edit your profile.',
      );
    }

    debugPrint('PROFILE UPDATE: Auth UID = ${user.uid}');
    debugPrint('PROFILE UPDATE: Target UID = $uid');
    debugPrint(
      'PROFILE UPDATE: Firebase project = ${_db.app.options.projectId}',
    );

    if (user.uid != uid) {
      throw StateError(
        'You cannot edit another user\'s profile.',
      );
    }

    final docRef = _db.collection('users').doc(uid);

    try {
      final snapshot = await docRef.get();

      if (!snapshot.exists) {
        throw StateError(
          'Your user profile document does not exist.',
        );
      }

      final updates = <String, dynamic>{
        'fullName': fullName.trim(),
        'handle': handle.trim(),
        'bio': bio.trim(),
        'link': link.trim(),
        'profilePic': profilePic.trim(),
      };

      debugPrint('PROFILE UPDATE: Saving editable fields');

      await docRef.update(updates);

      debugPrint('PROFILE UPDATE SUCCESS');
    } on FirebaseException catch (e) {
      debugPrint('PROFILE UPDATE FAILED');
      debugPrint('Firebase code: ${e.code}');
      debugPrint('Firebase message: ${e.message}');
      debugPrint('Firebase plugin: ${e.plugin}');

      rethrow;
    } catch (e) {
      debugPrint('PROFILE UPDATE ERROR: $e');
      rethrow;
    }
  }

  // ============================================================
  // UPLOAD FILES
  // ============================================================

  Future<void> saveUploadFile(
      String uid,
      String fileName,
      String url,
      int size,
      ) async {
    await _db
        .collection('uploads')
        .doc(uid)
        .collection('userFiles')
        .add({
      'fileName': fileName,
      'url': url,
      'size': size,
      'uploadedAt': FieldValue.serverTimestamp(),
      'uid': uid,
    });
  }

  Stream<QuerySnapshot> getUserUploads(String uid) {
    return _db
        .collection('uploads')
        .doc(uid)
        .collection('userFiles')
        .orderBy('uploadedAt', descending: true)
        .snapshots();
  }

  // ============================================================
  // USER DATA
  // ============================================================

  Future<void> addUserData(
      Map<String, dynamic> userData,
      String uid,
      ) async {
    try {
      await _db.collection('users').doc(uid).set(userData);

      debugPrint('User data saved to Firestore');
    } catch (e) {
      debugPrint('Firestore error saving user data: $e');
      rethrow;
    }
  }

  Future<QuerySnapshot> getUserByEmail(String email) async {
    return await _db
        .collection('users')
        .where('email', isEqualTo: email)
        .get();
  }

  Future<QuerySnapshot> getUserByUid(String uid) async {
    return await _db
        .collection('users')
        .where('uid', isEqualTo: uid)
        .get();
  }

  Future<QuerySnapshot> searchUsers(String query) async {
    return await _db
        .collection('users')
        .where('fullName', isGreaterThanOrEqualTo: query)
        .get();
  }

  // ============================================================
  // CHAT DATA
  // ============================================================

  Future<void> addChatData(
      Map<String, dynamic> userData,
      String uid,
      ) async {
    try {
      await _db.collection('chats').doc(uid).set(userData);

      debugPrint('Chat data saved to Firestore');
    } catch (e) {
      debugPrint('Firestore error saving chat data: $e');
      rethrow;
    }
  }

  Future<QuerySnapshot> getUserByChatId(String chatId) async {
    return await _db
        .collection('chats')
        .where('chatId', isEqualTo: chatId)
        .get();
  }

  // ============================================================
  // BLOCK USER
  // ============================================================

  Future<void> blockUser(
      String currentUid,
      String targetUid,
      ) async {
    await _db.collection('users').doc(currentUid).update({
      'blockedUsers': FieldValue.arrayUnion([targetUid]),
    });

    debugPrint('User blocked successfully');
  }

  // ============================================================
  // UNBLOCK USER
  // ============================================================

  Future<void> unblockUser(
      String currentUid,
      String targetUid,
      ) async {
    await _db.collection('users').doc(currentUid).update({
      'blockedUsers': FieldValue.arrayRemove([targetUid]),
    });

    debugPrint('User unblocked successfully');
  }

  // ============================================================
  // CHECK BLOCK STATUS
  // ============================================================

  Future<bool> isBlocked(
      String currentUid,
      String targetUid,
      ) async {
    final doc = await _db
        .collection('users')
        .doc(currentUid)
        .get();

    final blocked = List<String>.from(
      doc.data()?['blockedUsers'] ?? [],
    );

    return blocked.contains(targetUid);
  }
}
