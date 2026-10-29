import 'package:cloud_firestore/cloud_firestore.dart';

class DatabaseService {

  final FirebaseFirestore _db = FirebaseFirestore.instance;

  /// Persist editable profile fields in the signed-in user's Firestore document.
  Future<void> updateProfile({
    required String uid,
    required String fullName,
    required String handle,
    required String bio,
    required String link,
    required String profilePic,
  }) async {
    await _db.collection('users').doc(uid).update({
      'fullName': fullName,
      'handle': handle,
      'bio': bio,
      'link': link,
      'profilePic': profilePic,
    });
  }

  Future<void> saveUploadFile(String uid, String fileName, String url, int size) async {
    await _db.collection('uploads').doc(uid).collection('userFiles').add({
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



  Future addUserData(Map<String, dynamic> userData, String uid) async {
    try {
      await FirebaseFirestore.instance
          .collection("users")
          .doc(uid)
          .set(userData);
      print("User data saved to Firestore");
    } catch (e) {
      print("Firestore error: $e");
    }
  }

  Future<QuerySnapshot> getUserByEmail(String email) async {
    return await FirebaseFirestore.instance.collection('users').where('email', isEqualTo: email).get();
  }

  Future<QuerySnapshot> getUserByUid(String uid) async {
    return await FirebaseFirestore.instance.collection('users').where('uid', isEqualTo: uid).get();
  }


  Future<QuerySnapshot> searchUsers(String query) async {
    return await FirebaseFirestore.instance.collection('users').where('fullName', isGreaterThanOrEqualTo: query).get();
  }

  Future addChatData(Map<String, dynamic> userData, String uid) async {
    try {
      await FirebaseFirestore.instance
          .collection("chats")
          .doc(uid)
          .set(userData);
      print("User data saved to Firestore");
    } catch (e) {
      print("Firestore error: $e");
    }
  }

  Future<QuerySnapshot> getUserByChatId(String chatId) async {
    return await FirebaseFirestore.instance.collection('chats').where('chatId', isEqualTo: chatId).get();
  }

  Future<void> blockUser(String currentUid, String targetUid) async {
    await _db.collection('users').doc(currentUid).update({
      'blockedUsers': FieldValue.arrayUnion([targetUid])
    });
  }

  Future<void> unblockUser(String currentUid, String targetUid) async {
    await _db.collection('users').doc(currentUid).update({
      'blockedUsers': FieldValue.arrayRemove([targetUid])
    });
  }

  Future<bool> isBlocked(String currentUid, String targetUid) async {
    final doc = await _db.collection('users').doc(currentUid).get();
    final blocked = List<String>.from(doc.data()?['blockedUsers'] ?? []);
    return blocked.contains(targetUid);
  }
}

