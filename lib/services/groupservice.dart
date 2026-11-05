import 'package:googleapis_auth/auth_io.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:uuid/uuid.dart';
import 'package:firebase_storage/firebase_storage.dart';

class GroupService {
final FirebaseFirestore _db = FirebaseFirestore.instance;
final FirebaseAuth _auth = FirebaseAuth.instance;
final FirebaseStorage _storage = FirebaseStorage.instance;

Object? get _serviceAccountJson => null;

Future<void> createGroup(String name) async {
final user = _auth.currentUser;
if (user == null) return;

final groupId = const Uuid().v4();

await _db.collection('groups').doc(groupId).set({
'id': groupId,
'groupName': name,
'adminId': user.uid,
'members': [user.uid],
'groupPic': '',
'createdAt': FieldValue.serverTimestamp(),
'lastMessage': '',
'lastMessageTime': FieldValue.serverTimestamp(),
});

await _db.collection('users').doc(user.uid).set({
'groups': FieldValue.arrayUnion([groupId]),
}, SetOptions(merge: true));
}

// Membership in groups/{groupId}.members is authoritative.
// The user profile's groups array is a secondary index only.
Future<void> _syncJoinedGroupOnProfile(String uid, String groupId) async {
try {
await _db.collection('users').doc(uid).update({
'groups': FieldValue.arrayUnion([groupId]),
});
} on FirebaseException catch (e) {
// Joining already succeeded. Don't report a failed join because
// profile rules rejected this nonessential secondary write.
print('JOIN GROUP: profile sync failed (${e.code}): ${e.message}');
}
}

Future<void> joinGroup(String groupId) async {
final user = _auth.currentUser;
if (user == null) throw Exception('Please sign in to join a group.');
if (groupId.trim().isEmpty) throw Exception('Invalid group ID.');

final groupRef = _db.collection('groups').doc(groupId);
final userRef = _db.collection('users').doc(user.uid);
final requestRef = groupRef.collection('joinRequests').doc(user.uid);
final snapshot = await groupRef.get();
if (!snapshot.exists) throw Exception('This group no longer exists.');
final group = snapshot.data()!;
final type = (group['type'] ?? 'public').toString().toLowerCase();
final members = List<String>.from(group['members'] ?? const <String>[]);
final adminIds = List<String>.from(group['adminIds'] ?? const <String>[]);
final alreadyJoined = members.contains(user.uid) ||
group['adminId'] == user.uid || group['admin'] == user.uid ||
adminIds.contains(user.uid);

if (alreadyJoined) {
await _syncJoinedGroupOnProfile(user.uid, groupId);
return;
}
if (group['deleting'] == true) throw StateError('This group is being deleted.');
if (List<String>.from(group['bannedMembers'] ?? const <String>[])
    .contains(user.uid)) {
throw Exception('You have been banned from this group.');
}

if (type == 'public') {
// Always read the group within the transaction. A concurrent join will
// retry against the latest members array, preventing an overfilled group.
try {
await _db.runTransaction((transaction) async {
final freshSnap = await transaction.get(groupRef);
if (!freshSnap.exists) throw Exception('This group no longer exists.');
final fresh = freshSnap.data()!;
if (fresh['deleting'] == true) throw StateError('This group is being deleted.');
if (List<String>.from(fresh['bannedMembers'] ?? const <String>[])
    .contains(user.uid)) {
throw Exception('You have been banned from this group.');
}
if ((fresh['type'] ?? 'public').toString().toLowerCase() != 'public') {
throw StateError('This group now requires administrator approval.');
}
final currentMembers = List<String>.from(fresh['members'] ?? const <String>[]);
if (currentMembers.contains(user.uid)) return;
final limit = fresh['limitMembers'] == true;
final max = (fresh['maxMembers'] as num?)?.toInt() ?? 100;
if (limit && (max < 3 || currentMembers.length >= max)) {
throw Exception('This group has reached its member limit.');
}
transaction.update(groupRef, {
'members': FieldValue.arrayUnion([user.uid]),
});
});
} on FirebaseException catch (e) {
if (e.code == 'permission-denied') {
throw Exception('Firestore rules blocked joining this public group. '
'Check the groups/{groupId} update rule for membership changes.');
}
rethrow;
}
await _syncJoinedGroupOnProfile(user.uid, groupId);
return;
}

// Private and anonymous groups request approval; only approval adds a member.
final limit = group['limitMembers'] == true;
final max = (group['maxMembers'] as num?)?.toInt() ?? 100;
if (limit && (max < 3 || members.length >= max)) {
throw Exception('This group has reached its member limit.');
}
final existingRequest = await requestRef.get();
if (existingRequest.exists && existingRequest.data()?['status'] == 'pending') return;
final userSnapshot = await userRef.get();
final userData = userSnapshot.data() ?? <String, dynamic>{};
final username = (userData['handle'] ?? '').toString();
final fullName = (userData['fullName'] ?? userData['username'] ?? username).toString();
final profilePic = (userData['profilePic'] ?? '').toString();

await requestRef.set({
'uid': user.uid,
'requesterName': fullName,
'requesterHandle': username,
'requesterPic': profilePic,
'timestamp': FieldValue.serverTimestamp(),
'status': 'pending',
}, SetOptions(merge: true));

final adminId = (group['adminId'] ?? group['admin'] ?? '').toString();
if (adminId.isEmpty || adminId == user.uid) return;
final groupName = type == 'anonymous'
? 'Anonymous' : (group['groupName'] ?? 'group').toString();
final groupHandle = (group['groupHandle'] ?? '').toString().trim();
final groupLabel = groupHandle.isEmpty ? groupName : '$groupName (@$groupHandle)';
await _db.collection('users').doc(adminId).collection('notifications').add({
'type': 'join_request',
'message': username.isNotEmpty
? '@$username wants to join $groupLabel'
    : '$fullName wants to join $groupLabel',
'requesterName': fullName,
'requesterHandle': username,
'requesterPic': profilePic,
'requesterId': user.uid,
'groupId': groupId,
'groupName': groupName,
'groupHandle': groupHandle,
'status': 'pending',
'timestamp': FieldValue.serverTimestamp(),
'isRead': false,
});
}

// APPROVE A GROUP JOIN REQUEST.
Future<void> approveJoinRequest(
String groupId,
String requesterId, {
String? notificationId,
}) async {
final currentUser = _auth.currentUser;
if (currentUser == null) throw Exception('Please sign in.');
final groupRef = _db.collection('groups').doc(groupId);
final requestRef = groupRef.collection('joinRequests').doc(requesterId);
final requesterUserRef = _db.collection('users').doc(requesterId);
final notificationRef = notificationId == null ? null : _db
    .collection('users').doc(currentUser.uid)
    .collection('notifications').doc(notificationId);

// All reads precede writes, and the membership count is checked from the
// transaction snapshot. Concurrent approvals cannot claim the same slot.
final groupLabel = await _db.runTransaction<String>((transaction) async {
final groupSnap = await transaction.get(groupRef);
final requestSnap = await transaction.get(requestRef);
final requesterSnap = await transaction.get(requesterUserRef);
if (!groupSnap.exists) throw Exception('This group no longer exists.');
final group = groupSnap.data()!;
final adminId = (group['adminId'] ?? group['admin'] ?? '').toString();
if (adminId != currentUser.uid) {
throw Exception('Only the group admin can approve requests.');
}
if (group['deleting'] == true) throw StateError('This group is being deleted.');
if (!requesterSnap.exists) throw Exception('The requester profile could not be found.');
final status = requestSnap.data()?['status'];
if (!requestSnap.exists || status != 'pending') {
if (status == 'approved') return '';
throw Exception('This join request has already been processed.');
}
final members = List<String>.from(group['members'] ?? const <String>[]);
if (List<String>.from(group['bannedMembers'] ?? const <String>[])
    .contains(requesterId)) {
throw Exception('This user is banned from the group.');
}
final limited = group['limitMembers'] == true;
final max = (group['maxMembers'] as num?)?.toInt() ?? 100;
if (!members.contains(requesterId) && limited &&
(max < 3 || members.length >= max)) {
throw Exception('Group limit reached.');
}
final groupName = (group['groupName'] ?? 'the group').toString();
final handle = (group['groupHandle'] ?? '').toString().trim();
final label = handle.isEmpty ? groupName : '$groupName (@$handle)';
final requesterGroups = List<String>.from(
requesterSnap.data()?['groups'] ?? const <String>[]);

if (!members.contains(requesterId)) {
transaction.update(groupRef, {
'members': FieldValue.arrayUnion([requesterId]),
});
}
transaction.update(requestRef, {
'status': 'approved',
'processedAt': FieldValue.serverTimestamp(),
});
if (!requesterGroups.contains(groupId)) {
transaction.update(requesterUserRef, {
'groups': FieldValue.arrayUnion([groupId]),
'lastApprovedGroupId': groupId,
'lastApprovedBy': currentUser.uid,
});
}
if (notificationRef != null) {
transaction.update(notificationRef, {
'status': 'approved',
'message': 'You approved the request to join $label.',
'groupName': groupName,
'groupHandle': handle,
'isRead': true,
'decisionAt': FieldValue.serverTimestamp(),
});
}
return label;
});

if (groupLabel.isEmpty) return; // Already approved; avoid duplicate alerts.
try {
await requesterUserRef.collection('notifications').add({
'type': 'join_request_approved',
'message': 'Your request to join $groupLabel was approved!',
'groupId': groupId,
'timestamp': FieldValue.serverTimestamp(),
'isRead': false,
});
} catch (e) {
print('Group approval succeeded, but requester notification failed: $e');
}
}

// REJECT A GROUP JOIN REQUEST.
Future<void> rejectJoinRequest(
String groupId,
String requesterId, {
String? notificationId,
}) async {
final currentUser = _auth.currentUser;

if (currentUser == null) {
throw Exception('Please sign in.');
}

final groupRef = _db.collection('groups').doc(groupId);
final requestRef =
groupRef.collection('joinRequests').doc(requesterId);

final groupDoc = await groupRef.get();

if (!groupDoc.exists) {
throw Exception('This group no longer exists.');
}

final groupData = groupDoc.data()!;
final adminId =
(groupData['adminId'] ?? groupData['admin'] ?? '').toString();

if (adminId != currentUser.uid) {
throw Exception('Only the group admin can decline requests.');
}

final requestDoc = await requestRef.get();

if (!requestDoc.exists ||
requestDoc.data()?['status'] != 'pending') {
if (requestDoc.exists &&
requestDoc.data()?['status'] == 'rejected') {
return;
}

throw Exception('This join request has already been processed.');
}

final groupName =
(groupData['groupName'] ?? 'the group').toString();
final groupHandle = (groupData['groupHandle'] ?? '').toString().trim();
final groupLabel = groupHandle.isEmpty
? groupName
    : '$groupName (@$groupHandle)';

final notificationRef = notificationId != null
? _db
    .collection('users')
    .doc(currentUser.uid)
    .collection('notifications')
    .doc(notificationId)
    : null;

final batch = _db.batch();

batch.update(requestRef, {
'status': 'rejected',
'processedAt': FieldValue.serverTimestamp(),
});

if (notificationRef != null) {
batch.update(notificationRef, {
'status': 'rejected',
'message': 'You declined the request to join $groupLabel.',
'groupName': groupName,
'groupHandle': groupHandle,
'isRead': true,
'decisionAt': FieldValue.serverTimestamp(),
});
}

await batch.commit();

try {
await _db
    .collection('users')
    .doc(requesterId)
    .collection('notifications')
    .add({
'type': 'join_request_rejected',
'message':
'Your request to join $groupLabel was declined.',
'groupName': groupName,
'groupHandle': groupHandle,
'groupId': groupId,
'timestamp': FieldValue.serverTimestamp(),
'isRead': false,
});
} catch (e) {
print(
'Request rejection succeeded, but requester notification failed: $e',
);
}
}

Stream<DocumentSnapshot<Map<String, dynamic>>> getUserDoc() {
final uid = _auth.currentUser?.uid;
return _db.collection('users').doc(uid).snapshots();
}

Stream<QuerySnapshot<Map<String, dynamic>>> getAllGroups() =>
_db.collection('groups').snapshots();

Stream<QuerySnapshot<Map<String, dynamic>>> getGroupMessages(
String groupId,
) {
return _db
    .collection('groups')
    .doc(groupId)
    .collection('messages')
    .orderBy('timestamp', descending: true)
    .snapshots();
}

Future<void> sendMessage(
String groupId,
String message,
String userName, {
Map<String, dynamic>? extraData,
}) async {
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

Future<void> editMessage(
String groupId,
String messageId,
String newMessage,
) async {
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

Future<void> deleteMessage(
String groupId,
String messageId,
) async {
await _db
    .collection('groups')
    .doc(groupId)
    .collection('messages')
    .doc(messageId)
    .delete();
}

Future<void> hideMessageForMe(
String groupId,
String messageId,
String userId,
) async {
await _db
    .collection('groups')
    .doc(groupId)
    .collection('messages')
    .doc(messageId)
    .update({
'hiddenBy': FieldValue.arrayUnion([userId]),
});
}

Future<void> reactToMessage(
String groupId,
String messageId,
String userId,
String emojiOrStickerUrl,
) async {
await _db
    .collection('groups')
    .doc(groupId)
    .collection('messages')
    .doc(messageId)
    .set({
'reactions': {
userId: emojiOrStickerUrl,
},
}, SetOptions(merge: true));
}


Future<void> sendPoll(
String groupId,
String question,
List<Map<String, dynamic>> options,
String previewText,
Map<String, dynamic> postData,
String userName,
String senderPic,
) async {
final user = FirebaseAuth.instance.currentUser;

if (user == null) {
throw Exception('Please sign in before posting.');
}

if (groupId.trim().isEmpty) {
throw Exception('A valid group is required.');
}

final db = FirebaseFirestore.instance;
final uid = user.uid;

// Load the user's profile and the target group.
final results = await Future.wait([
db.collection('users').doc(uid).get(),
db.collection('groups').doc(groupId).get(),
]);

final userDoc =
results[0] as DocumentSnapshot<Map<String, dynamic>>;
final groupDoc =
results[1] as DocumentSnapshot<Map<String, dynamic>>;

if (!userDoc.exists) {
throw Exception('Your user profile could not be found.');
}

if (!groupDoc.exists) {
throw Exception('This group could not be found.');
}

final userData = userDoc.data() ?? <String, dynamic>{};
final groupData = groupDoc.data() ?? <String, dynamic>{};

// Private/anonymous groups require accepted membership before sending polls.
final groupType = (groupData['type'] ?? 'public').toString().toLowerCase();
final members = List<String>.from(groupData['members'] ?? const <String>[]);
final adminIds = List<String>.from(groupData['adminIds'] ?? const <String>[]);
final admins = List<String>.from(groupData['admins'] ?? const <String>[]);
final isAdmin = groupData['adminId'] == uid || groupData['admin'] == uid ||
adminIds.contains(uid) || admins.contains(uid);
if (groupData['deleting'] == true) {
throw StateError('This group is being deleted.');
}
if (List<String>.from(groupData['bannedMembers'] ?? const <String>[]).contains(uid)) {
throw StateError('You are banned from this group.');
}
if (groupType != 'public' && !isAdmin && !members.contains(uid)) {
throw StateError('You must be an approved member of this $groupType group to submit a poll.');
}


// -----------------------------------------------
// 1. CHECK GLOBAL POSTING RESTRICTIONS
// -----------------------------------------------

final globallyRestricted =
userData['isRestrictedFromPosting'] == true ||
userData['postingRestricted'] == true ||
userData['canPost'] == false;

final globalRestrictionUntil =
userData['postingRestrictionUntil'];

final globalRestrictionActive =
globalRestrictionUntil is Timestamp &&
globalRestrictionUntil.toDate().isAfter(DateTime.now());

if (globallyRestricted || globalRestrictionActive) {
throw Exception('You are restricted from posting.');
}

// -----------------------------------------------
// 2. CHECK GROUP-SPECIFIC POSTING RESTRICTIONS
// -----------------------------------------------

final restrictedMembers = List<String>.from(
groupData['postingRestrictedMembers'] ?? const <String>[],
);

if (restrictedMembers.contains(uid)) {
throw Exception(
'You are restricted from posting in this group.',
);
}

// -----------------------------------------------
// 3. CHECK GROUP MESSAGE TIMEOUT
// -----------------------------------------------

final rawTimeouts = groupData['messageTimeouts'];

final timeouts = rawTimeouts is Map
? Map<String, dynamic>.from(rawTimeouts)
    : <String, dynamic>{};

final timeoutExpiry = timeouts[uid];

final groupTimeoutActive =
timeoutExpiry is Timestamp &&
timeoutExpiry.toDate().isAfter(DateTime.now());

if (groupTimeoutActive) {
throw Exception(
'You cannot send messages in this group right now.',
);
}

// -----------------------------------------------
// 4. VALIDATE THE POLL
// -----------------------------------------------

if (question.trim().isEmpty) {
throw Exception('The poll question cannot be empty.');
}

if (options.isEmpty) {
throw Exception('Add at least one poll option.');
}

// -----------------------------------------------
// 5. CREATE THE APPROVAL POLL
// -----------------------------------------------

final now = Timestamp.now();
// Use the approval duration chosen in GroupAddPost, rather than
// silently replacing every selection with a fixed 30-minute timeout.
final selectedExpiry = postData['expiresAt'];
if (selectedExpiry != null && selectedExpiry is! Timestamp) {
throw ArgumentError('Invalid approval poll expiration timestamp.');
}
final expiresAt = selectedExpiry is Timestamp
? selectedExpiry
    : Timestamp.fromDate(DateTime.now().add(const Duration(minutes: 30)));
if (!expiresAt.toDate().isAfter(DateTime.now())) {
throw StateError('Approval timer has already expired. Please try again.');
}

final messagesRef =
db.collection('groups').doc(groupId).collection('messages');

final pollMessage = <String, dynamic>{
'type': 'poll',
'question': question.trim(),
'options': options,
'votes': <String, dynamic>{},
'contentData': postData,
'uploaded': false,
'senderId': uid,
'senderName': userName,
'senderPic': senderPic,
'sender': userName,
'message': previewText,
'createdAt': now,
'timestamp': FieldValue.serverTimestamp(),
'expiresAt': expiresAt,
};

// The message write and the group preview update have separate permissions.
// A successful poll must not be deleted if only the preview update is denied.
try {
final pollRef = await messagesRef.add(pollMessage);
print('POLL SUBMIT: Created ${pollRef.path} for $groupType group.');
} on FirebaseException catch (e) {
print('POLL SUBMIT: Message creation failed at ${messagesRef.path}: ${e.code}: ${e.message}');
if (e.code == 'permission-denied') {
throw StateError('Firestore blocked creating the poll message in this group. Check groups/$groupId/messages create rules, group membership, and posting restrictions.');
}
rethrow;
}

try {
await db.collection('groups').doc(groupId).update({
'lastMessage': 'Poll: Approve post?',
'lastMessageTime': now,
'lastMessageSenderId': uid,
'lastMessageSender': userName,
});
} on FirebaseException catch (e) {
// Do not erase a successfully created poll because the group header
// cannot be updated by an ordinary private-group member.
print('POLL SUBMIT: Poll created; group preview sync failed: ${e.code}: ${e.message}');
}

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

final groupRef = _db.collection('groups').doc(groupId);
final groupSnapshot = await groupRef.get();

if (!groupSnapshot.exists) return;

final groupData = groupSnapshot.data() ?? {};
final adminId =
(groupData['adminId'] ?? groupData['admin'] ?? '').toString();

if (adminId.isEmpty || adminId == currentUid) return;

final pollRef = groupRef.collection('messages').doc(pollId);

// Use a fixed notification ID so this poll cannot create
// multiple timeout notifications.
final notificationRef = _db
    .collection('users')
    .doc(adminId)
    .collection('notifications')
    .doc('poll_timeout_${groupId}_$pollId');

await _db.runTransaction((transaction) async {
// Read the poll before making any writes.
final pollSnapshot = await transaction.get(pollRef);

if (!pollSnapshot.exists) return;

final pollData = pollSnapshot.data() ?? {};

// Another widget or call has already handled this timeout.
if (pollData['timeoutNotificationSent'] == true) return;

// Claim the timeout and create the notification atomically.
transaction.update(pollRef, {
'timeoutNotificationSent': true,
});

transaction.set(notificationRef, {
'type': type,
'message': message,
'groupId': groupId,
'pollId': pollId,
'contentData': contentData,
'timestamp': FieldValue.serverTimestamp(),
'isRead': false,
});
});
}

Future<void> approveAndUpload(
String groupId,
String pollId,
Map<String, dynamic> contentData,
) async {
final collectionName =
(contentData['type'] ?? '').toString().toLowerCase();

if (!['images', 'loops', 'quotes'].contains(collectionName)) {
throw Exception('Unsupported post type: $collectionName');
}

final data = Map<String, dynamic>.from(contentData);
data.remove('expiresAt');
data['timestamp'] = FieldValue.serverTimestamp();

await _db.collection(collectionName).add(data);

await _db
    .collection('groups')
    .doc(groupId)
    .collection('messages')
    .doc(pollId)
    .update({'uploaded': true});
}

Future<void> denyPost(String groupId, String pollId) async {
await _db
    .collection('groups')
    .doc(groupId)
    .collection('messages')
    .doc(pollId)
    .update({'uploaded': 'denied'});
}

Future<String> _getAccessToken() async {
final accountCredentials =
ServiceAccountCredentials.fromJson(_serviceAccountJson);
final scopes = [
'https://www.googleapis.com/auth/firebase.messaging',
];
final client =
await clientViaServiceAccount(accountCredentials, scopes);
return client.credentials.accessToken.data;
}
}

