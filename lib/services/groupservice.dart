import 'package:googleapis_auth/auth_io.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:uuid/uuid.dart';
import 'package:firebase_storage/firebase_storage.dart';

class GroupService {
  final _db = FirebaseFirestore.instance;
  final _auth = FirebaseAuth.instance;
  final _storage = FirebaseStorage.instance;

  Object? get _serviceAccountJson => null;

  Future<void> createGroup(String name) async {
    final user = _auth.currentUser;
    if (user == null) return;

    final groupId = const Uuid().v4();

    await _db.collection('groups').doc(groupId).set({
      'id': groupId,
      'groupName': name,
      'adminId': user.uid, // Unified field name
      'members': [user.uid],
      'groupPic': '',
      'createdAt': FieldValue.serverTimestamp(),
      'lastMessage': '',
      'lastMessageTime': FieldValue.serverTimestamp(),
    });

    await _db.collection('users').doc(user.uid).set({
      'groups': FieldValue.arrayUnion([groupId])
    }, SetOptions(merge: true));
  }


  Future<void> joinGroup(String groupId) async {
    final user = _auth.currentUser;

    if (user == null) {
      throw Exception('Please sign in to join a group.');
    }

    final groupRef = _db.collection('groups').doc(groupId);
    final userRef = _db.collection('users').doc(user.uid);
    final requestRef = groupRef.collection('joinRequests').doc(user.uid);

    final groupSnapshot = await groupRef.get();

    if (!groupSnapshot.exists) {
      throw Exception('This group no longer exists.');
    }

    final data = groupSnapshot.data()!;
    final type = (data['type'] ?? 'public').toString().toLowerCase();
    final members = List<String>.from(data['members'] ?? []);
    final limitMembers = data['limitMembers'] == true;
    final maxMembers = (data['maxMembers'] as num?)?.toInt() ?? 100;

    if (members.contains(user.uid)) {
      // Keep the user's group list in sync if they are already a member.
      await userRef.set({
        'groups': FieldValue.arrayUnion([groupId]),
      }, SetOptions(merge: true));
      return;
    }

    if (limitMembers && members.length >= maxMembers) {
      throw Exception('This group has reached its member limit.');
    }

    if (type == 'public') {
      await groupRef.update({
        'members': FieldValue.arrayUnion([user.uid]),
      });

      await userRef.set({
        'groups': FieldValue.arrayUnion([groupId]),
      }, SetOptions(merge: true));

      return;
    }

    // Private and anonymous groups require approval.
    final existingRequest = await requestRef.get();

    if (existingRequest.exists &&
        existingRequest.data()?['status'] == 'pending') {
      return; // Request already submitted.
    }

    await requestRef.set({
      'uid': user.uid,
      'timestamp': FieldValue.serverTimestamp(),
      'status': 'pending',
    });

    final adminId = data['adminId'] ?? data['admin'];

    if (adminId != null && adminId.toString().isNotEmpty) {
      await _db
          .collection('users')
          .doc(adminId.toString())
          .collection('notifications')
          .add({
        'type': 'join_request',
        'message':
        'New join request for ${type == 'anonymous' ? 'Anonymous' : data['groupName'] ?? 'group'}',
        'groupId': groupId,
        'requesterId': user.uid,
        'timestamp': FieldValue.serverTimestamp(),
        'isRead': false,
      });
    }
  }
  Future<void> approveJoinRequest(String groupId, String requesterId) async {
    final groupDoc = await _db.collection('groups').doc(groupId).get();
    if (!groupDoc.exists) return;

    final data = groupDoc.data()!;
    final members = List<String>.from(data['members'] ?? []);
    final limitMembers = data['limitMembers'] ?? false;
    final maxMembers = data['maxMembers'] ?? 100;

    if (limitMembers && members.length >= maxMembers) {
      throw Exception('Group limit reached');
    }

    await _db.collection('groups').doc(groupId).update({
      'members': FieldValue.arrayUnion([requesterId])
    });

    await _db.collection('users').doc(requesterId).set({
      'groups': FieldValue.arrayUnion([groupId])
    }, SetOptions(merge: true));

    await _db.collection('groups').doc(groupId).collection('joinRequests').doc(requesterId).delete();

    await _db.collection('users').doc(requesterId).collection('notifications').add({
      'type': 'request_approved',
      'message': 'Your request to join ${data['groupName']} was approved!',
      'groupId': groupId,
      'timestamp': FieldValue.serverTimestamp(),
      'isRead': false,
    });
  }

  Stream<DocumentSnapshot> getUserDoc() {
    final uid = _auth.currentUser?.uid;
    return _db.collection('users').doc(uid).snapshots();
  }

  Stream<QuerySnapshot> getAllGroups() =>
      _db.collection('groups').snapshots();

  Stream<QuerySnapshot> getGroupMessages(String groupId) {
    return _db
        .collection('groups')
        .doc(groupId)
        .collection('messages')
        .orderBy('timestamp', descending: true)
        .snapshots();
  }

  Future<void> sendMessage(String groupId, String message, String userName, {Map<String, dynamic>? extraData}) async {
    final user = _auth.currentUser;
    if (user == null) return;

    final msg = {
      'message': message,
      'sender': userName,
      'senderId': user.uid,
      'timestamp': FieldValue.serverTimestamp(),
      ...?extraData,
    };

    await _db
        .collection('groups')
        .doc(groupId)
        .collection('messages')
        .add(msg);

    await _db.collection('groups').doc(groupId).update({
      'lastMessage': message,
      'lastMessageTime': FieldValue.serverTimestamp(),
    });
  }

  Future<void> editMessage(String groupId, String messageId, String newMessage) async {
    await _db
        .collection('groups')
        .doc(groupId)
        .collection('messages')
        .doc(messageId)
        .update({
      'message': newMessage,
      'isEdited': true,
      'editTimestamp': FieldValue.serverTimestamp(),
    });
  }

  Future<void> deleteMessage(String groupId, String messageId) async {
    await _db
        .collection('groups')
        .doc(groupId)
        .collection('messages')
        .doc(messageId)
        .delete();
  }

  Future<void> hideMessageForMe(String groupId, String messageId, String userId) async {
    await _db
        .collection('groups')
        .doc(groupId)
        .collection('messages')
        .doc(messageId)
        .update({
      'hiddenBy': FieldValue.arrayUnion([userId])
    });
  }

  Future<void> reactToMessage(String groupId, String messageId, String userId, String emojiOrStickerUrl) async {
    await _db
        .collection('groups')
        .doc(groupId)
        .collection('messages')
        .doc(messageId)
        .set({
      'reactions': {
        userId: emojiOrStickerUrl,
      }
    }, SetOptions(merge: true));
  }

  Future<void> sendPoll(
      String groupId,
      String question,
      List<Map<String, String>> options,
      String previewText,
      Map<String, dynamic> postData,
      String userName,
      String senderPic,
      ) async {
    final uid = FirebaseAuth.instance.currentUser!.uid;

    final msg = {
      'type': 'poll',
      'question': question,
      'options': options,
      'votes': {},
      'previewText': previewText,
      'contentData': postData,
      'expiresAt': postData['expiresAt'], 
      'uploaded': false,
      'sender': userName,
      'senderId': uid,
      'senderPic': senderPic,
      'timestamp': FieldValue.serverTimestamp(),
    };

    await FirebaseFirestore.instance
        .collection('groups')
        .doc(groupId)
        .collection('messages')
        .add(msg);

    await FirebaseFirestore.instance.collection('groups').doc(groupId).update({
      'lastMessage': 'Poll: Approve post?',
      'lastMessageTime': FieldValue.serverTimestamp(),
    });
  }

  Future<void> notifyAdmin(
      String groupId,
      String message, {
        required String pollId,
        required Map<String, dynamic> contentData,
        String type = 'poll_approval',
      }) async {
    final currentUid = _auth.currentUser?.uid;
    if (currentUid == null) return;

    final gSnap = await _db.collection('groups').doc(groupId).get();
    final adminId = gSnap.data()?['adminId'] ?? gSnap.data()?['admin'];
    if (adminId == null) return;

    // 1️⃣ Do not notify the admin if they are the requester
    if (currentUid == adminId) return;

    // 2️⃣ No duplicate query – it causes permission errors and is unnecessary.
    //    The notification is created exactly once per poll.

    await _db.collection('users').doc(adminId).collection('notifications').add({
      'type': type,
      'message': message,
      'groupId': groupId,
      'pollId': pollId,
      'contentData': contentData,
      'timestamp': FieldValue.serverTimestamp(),
      'isRead': false,
    });
  }

  Future<void> approveAndUpload(String groupId, String pollId, Map<String, dynamic> contentData) async {
    final coll = contentData['type'].toString().toLowerCase();
    final data = Map<String, dynamic>.from(contentData);
    data.remove('expiresAt');
    data['timestamp'] = FieldValue.serverTimestamp();

    await _db.collection(coll).add(data);
    await _db.collection('groups').doc(groupId).collection('messages').doc(pollId).update({'uploaded': true});
  }

  Future<void> denyPost(String groupId, String pollId) async {
    await _db.collection('groups').doc(groupId).collection('messages').doc(pollId).update({'uploaded': 'denied'});
  }

  Future<String> _getAccessToken() async {
    final accountCredentials = ServiceAccountCredentials.fromJson(_serviceAccountJson);
    final scopes = ['https://www.googleapis.com/auth/firebase.messaging'];
    final client = await clientViaServiceAccount(accountCredentials, scopes);
    return client.credentials.accessToken.data;
  }
}
