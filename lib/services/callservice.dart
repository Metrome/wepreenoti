import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class CallService {
  final _db = FirebaseFirestore.instance;
  final _auth = FirebaseAuth.instance;

  // Create a call document to signal the recipient
  Future<String> makeCall({
    required String receiverId,
    required String receiverName,
    required String receiverPic,
    required bool isVideo,
  }) async {
    final caller = _auth.currentUser;
    if (caller == null) throw Exception("User not logged in");

    // Fetch latest caller data from Firestore
    final callerDoc = await _db.collection('users').doc(caller.uid).get();
    final callerData = callerDoc.data() ?? {};
    final callerName = callerData['fullName'] ?? caller.displayName ?? "User";
    final callerPic = callerData['profilePic'] ?? caller.photoURL ?? "";

    final callDoc = _db.collection('calls').doc();
    final callId = callDoc.id;

    await callDoc.set({
      'id': callId,
      'callerId': caller.uid,
      'callerName': callerName,
      'callerPic': callerPic,
      'receiverId': receiverId,
      'receiverName': receiverName,
      'receiverPic': receiverPic,
      'isVideo': isVideo,
      'status': 'calling', // status: calling, accepted, declined, ended
      'timestamp': FieldValue.serverTimestamp(),
      'channelName': callId, // Agora channel name
    });

    return callId;
  }

  // Listen for incoming calls
  Stream<QuerySnapshot> listenForIncomingCalls() {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return const Stream.empty();
    
    return _db
        .collection('calls')
        .where('receiverId', isEqualTo: uid)
        .where('status', isEqualTo: 'calling')
        .snapshots();
  }

  // Accept a call
  Future<void> acceptCall(String callId) async {
    await _db.collection('calls').doc(callId).update({
      'status': 'accepted',
    });
  }

  // Decline a call
  Future<void> declineCall(String callId) async {
    await _db.collection('calls').doc(callId).update({
      'status': 'declined',
    });
  }

  // End a call
  Future<void> endCall(String callId) async {
    await _db.collection('calls').doc(callId).update({
      'status': 'ended',
    });
  }

  // Stream to monitor call status
  Stream<DocumentSnapshot> callStream(String callId) {
    return _db.collection('calls').doc(callId).snapshots();
  }
}
