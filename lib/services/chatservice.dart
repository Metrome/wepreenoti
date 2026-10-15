import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class ChatService {
static final FirebaseFirestore _db = FirebaseFirestore.instance;

static const String _notificationEndpoint =
'https://wepreenoti.onrender.com/send-notification';

String generateChatKey(String uid1, String uid2) {
final sorted = [uid1, uid2]..sort();
return '${sorted[0]}_${sorted[1]}';
}

Future<String> getChatId(String uid1, String uid2) async {
final users = [uid1, uid2]..sort();

final query = await _db
    .collection('chats')
    .where('users', arrayContains: uid1)
    .get();

for (final doc in query.docs) {
final chatUsers = List<String>.from(doc['users'] ?? []);
chatUsers.sort();

if (chatUsers.length == 2 &&
chatUsers[0] == users[0] &&
chatUsers[1] == users[1]) {
return doc.id;
}
}

final docRef = await _db.collection('chats').add({
'users': users,
'lastMessage': '',
'lastMessageTime': FieldValue.serverTimestamp(),
});

return docRef.id;
}

/// Requests a push notification from the trusted Render backend.
///
/// Notification errors are logged but do not undo a saved message.
Future<void> _requestPushNotification({
required String chatId,
required String messageId,
}) async {
try {
final user = FirebaseAuth.instance.currentUser;

if (user == null) {
if (kDebugMode) {
debugPrint('Notification skipped: no signed-in user.');
}
return;
}

// Refresh the Firebase ID token when necessary.
final idToken = await user.getIdToken();

if (idToken == null || idToken.isEmpty) {
if (kDebugMode) {
debugPrint('Notification skipped: no Firebase ID token.');
}
return;
}

final response = await http
    .post(
Uri.parse(_notificationEndpoint),
headers: {
'Content-Type': 'application/json',
'Authorization': 'Bearer $idToken',
},
body: jsonEncode({
'chatId': chatId,
'messageId': messageId,
}),
)
    .timeout(const Duration(seconds: 12));

if (kDebugMode) {
debugPrint(
'Notification backend status: ${response.statusCode}',
);

if (response.statusCode != 200) {
debugPrint('Notification response: ${response.body}');
}
}
} catch (e) {
// Keep messaging usable if Render is sleeping or unavailable.
if (kDebugMode) {
debugPrint('Push notification request failed: $e');
}
}
}

Future<void> sendMessage({
required String chatId,
required String senderId,
required String text,
Map<String, dynamic>? extraData,
String? imageUrl,
String? voiceUrl,
String? stickerUrl,
}) async {
final currentUser = FirebaseAuth.instance.currentUser;

if (currentUser == null || currentUser.uid != senderId) {
throw Exception('You must be signed in as the message sender.');
}

final messageData = {
'senderId': senderId,
'text': text,
'timestamp': FieldValue.serverTimestamp(),
if (imageUrl != null) 'imageUrl': imageUrl,
if (voiceUrl != null) 'voiceUrl': voiceUrl,
if (stickerUrl != null) 'stickerUrl': stickerUrl,
if (extraData != null) ...extraData,
};

// Save the message first.
final messageRef = await _db
    .collection('chats')
    .doc(chatId)
    .collection('messages')
    .add(messageData);

String lastMsg = text;

if (text.isEmpty) {
if (imageUrl != null) {
lastMsg = '📷 Image';
} else if (voiceUrl != null) {
lastMsg = '🎤 Voice Message';
} else if (stickerUrl != null) {
lastMsg = '🎨 Sticker';
}
}

await _db.collection('chats').doc(chatId).update({
'lastMessage': lastMsg,
'lastMessageTime': FieldValue.serverTimestamp(),
});

// Ask the backend to notify the other chat participant.
// The backend independently verifies the chat and message.
await _requestPushNotification(
chatId: chatId,
messageId: messageRef.id,
);
}

Future<void> editMessage(
String chatId,
String messageId,
String newMessage,
) async {
await _db
    .collection('chats')
    .doc(chatId)
    .collection('messages')
    .doc(messageId)
    .update({
'text': newMessage,
'isEdited': true,
'editTimestamp': FieldValue.serverTimestamp(),
});
}

Future<void> deleteMessage(
String chatId,
String messageId,
) async {
await _db
    .collection('chats')
    .doc(chatId)
    .collection('messages')
    .doc(messageId)
    .delete();
}

Future<void> hideMessageForMe(
String chatId,
String messageId,
String userId,
) async {
await _db
    .collection('chats')
    .doc(chatId)
    .collection('messages')
    .doc(messageId)
    .update({
'hiddenBy': FieldValue.arrayUnion([userId]),
});
}

Future<void> reactToMessage(
String chatId,
String messageId,
String userId,
String emojiOrStickerUrl,
) async {
await _db
    .collection('chats')
    .doc(chatId)
    .collection('messages')
    .doc(messageId)
    .set({
'reactions': {
userId: emojiOrStickerUrl,
},
}, SetOptions(merge: true));
}

Stream<QuerySnapshot> getMessages(String chatId) {
return _db
    .collection('chats')
    .doc(chatId)
    .collection('messages')
    .orderBy('timestamp', descending: false)
    .snapshots();
}

FirebaseFirestore get firestore => _db;
}
