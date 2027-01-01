import 'package:googleapis_auth/auth_io.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:uuid/uuid.dart';
import 'dart:async';
import 'package:wepree_beta_3/services/global_poll_service.dart';
import 'package:wepree_beta_3/services/anonymous_group_alias_service.dart';
import 'package:wepree_beta_3/services/group_activity_push_service.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;

import 'group_posting_policy.dart';

class GroupService {
  // Fail closed if the current membership cannot be verified online.
  Future<void> verifyMinimumPostingMembers(String groupId) async {
    final snapshot = await _db.collection('groups').doc(groupId)
        .get(const GetOptions(source: Source.server));
    if (!snapshot.exists) {
      throw StateError('This group could not be found.');
    }
    GroupPostingPolicy.requireMinimumMembersForContent(snapshot.data() ?? <String, dynamic>{});
  }

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

// Backend verifies the logged-in actor and the actual Firestore request.
// Failure to send a push must not undo a successful join or approval.
  Future<void> _sendJoinPush({
    required String groupId,
    required String requesterId,
    required String event,
  }) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return;
      final token = await user.getIdToken();
      if (token == null) return;
      final response = await http.post(
        Uri.parse('https://wepreenoti.onrender.com/notify-group-join'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'groupId': groupId,
          'requesterId': requesterId,
          'event': event,
        }),
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode >= 400) {
        print('Group join push request failed: ${response.statusCode} ${response.body}');
      }
    } catch (error) {
      print('Group join saved; push request failed: $error');
    }
  }



// Call this only after writing a post with a real groupId field to
// posts, loops, or quotes. The server validates its group ownership.
  Future<void> notifyPublishedGroupContent({
    required String groupId,
    required String collection,
    required String postId,
  }) => GroupActivityPushService.newGroupContent(
    groupId: groupId, collection: collection, postId: postId,
  );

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

// groups/{groupId}.members is the source of truth.
// Avoid a second users/{uid}.groups write that can fail after
// the group was already created.
  }

  Future<void> joinGroup(String groupId) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('Please sign in to join a group.');
    }

    final groupRef = _db.collection('groups').doc(groupId);
    final requestRef = groupRef.collection('joinRequests').doc(user.uid);
    final groupSnapshot = await groupRef.get();
    if (!groupSnapshot.exists) {
      throw Exception('This group no longer exists.');
    }

    final groupData = groupSnapshot.data()!;
    if (groupData['deleting'] == true) {
      throw Exception('This group is being deleted.');
    }
    final banned = List<String>.from(groupData['bannedMembers'] ?? []);
    if (banned.contains(user.uid)) {
      throw Exception('You cannot rejoin this group.');
    }

    final type = (groupData['type'] ?? 'public').toString().toLowerCase();
    final members = List<String>.from(groupData['members'] ?? []);
    final limitMembers = groupData['limitMembers'] == true;
    final maxMembers = (groupData['maxMembers'] as num?)?.toInt() ?? 100;

// groups/{groupId}.members is authoritative. Do not write the
// users/{uid}.groups mirror: its update may be denied even after joining.
    if (members.contains(user.uid)) return;

    if (limitMembers && members.length >= maxMembers) {
      throw Exception('This group has reached its member limit.');
    }

    if (type == 'public') {
      try {
        await groupRef.update({
          'members': FieldValue.arrayUnion([user.uid]),
        });
// Fire-and-forget: a notification issue must not undo membership.
        unawaited(GroupActivityPushService.memberJoined(groupId: groupId, memberId: user.uid));
      } on FirebaseException catch (e) {
        print('PUBLIC GROUP JOIN FAILED: ${e.code} ${e.message}');
        rethrow;
      }
      return;
    }

// Private and anonymous groups require approval even if the member
// previously belonged to the group. An old approved/rejected request
// must be deleted first: Firestore allows the requester to create a
// pending request but not overwrite a completed one.
    final existingRequest = await requestRef.get();
    if (existingRequest.exists) {
      if (existingRequest.data()?['status'] == 'pending') return;
      await requestRef.delete();
    }

    final userSnapshot = await _db.collection('users').doc(user.uid).get();
    final userData = userSnapshot.data() ?? <String, dynamic>{};
    final username = (userData['handle'] ?? '').toString();
    final fullName = (userData['fullName'] ?? userData['username'] ?? username)
        .toString();
    final profilePic = (userData['profilePic'] ?? '').toString();

    await requestRef.set({
      'uid': user.uid,
      'requesterName': fullName,
      'requesterHandle': username,
      'requesterPic': profilePic,
      'timestamp': FieldValue.serverTimestamp(),
      'status': 'pending',
    });

    final adminId = (groupData['adminId'] ?? groupData['admin'] ?? '').toString();
    if (adminId.isEmpty || adminId == user.uid) return;

    final groupName = (groupData['groupName'] ?? 'group').toString();

// The join request has already been saved. A notification error should
// never falsely report the request as unsuccessful.
    try {
      await _db.collection('users').doc(adminId)
          .collection('notifications').add({
        'type': 'join_request',
        'message': username.isNotEmpty
            ? '@$username wants to join $groupName'
            : '$fullName wants to join $groupName',
        'requesterName': fullName,
        'requesterHandle': username,
        'requesterPic': profilePic,
        'requesterId': user.uid,
        'groupId': groupId,
        'groupName': groupName,
        'status': 'pending',
        'timestamp': FieldValue.serverTimestamp(),
        'isRead': false,
      });
    } catch (error) {
      print('Join request saved but admin notification failed: $error');
    }

// Push is sent only after the new pending request exists.
    await _sendJoinPush(groupId: groupId, requesterId: user.uid, event: 'requested');
  }

// APPROVE A GROUP JOIN REQUEST.
  Future<void> approveJoinRequest(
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
    final requesterUserRef =
    _db.collection('users').doc(requesterId);

    final groupDoc = await groupRef.get();

    if (!groupDoc.exists) {
      throw Exception('This group no longer exists.');
    }

    final groupData = groupDoc.data()!;
    final adminId =
    (groupData['adminId'] ?? groupData['admin'] ?? '').toString();

    if (adminId != currentUser.uid) {
      throw Exception('Only the group admin can approve requests.');
    }

    final requestDoc = await requestRef.get();

    if (!requestDoc.exists ||
        requestDoc.data()?['status'] != 'pending') {
// If the request was already approved, don't try to approve
// it again. This prevents duplicate membership operations.
      if (requestDoc.exists &&
          requestDoc.data()?['status'] == 'approved') {
        return;
      }

      throw Exception('This join request has already been processed.');
    }

    final requesterDoc = await requesterUserRef.get();

    if (!requesterDoc.exists) {
      throw Exception('The requester profile could not be found.');
    }

    final members =
    List<String>.from(groupData['members'] ?? []);
    final requesterData = requesterDoc.data() ?? {};
    final requesterGroups =
    List<String>.from(requesterData['groups'] ?? []);

    final limitMembers = groupData['limitMembers'] == true;
    final maxMembers =
        (groupData['maxMembers'] as num?)?.toInt() ?? 100;

    if (!members.contains(requesterId) &&
        limitMembers &&
        members.length >= maxMembers) {
      throw Exception('Group limit reached.');
    }

    final groupName =
    (groupData['groupName'] ?? 'the group').toString();

    final notificationRef = notificationId != null
        ? _db
        .collection('users')
        .doc(currentUser.uid)
        .collection('notifications')
        .doc(notificationId)
        : null;

    final batch = _db.batch();

// 1. Add the requester to the group's members.
    batch.update(groupRef, {
      'members': FieldValue.arrayUnion([requesterId]),
    });

// 2. Mark the join request as approved.
    batch.update(requestRef, {
      'status': 'approved',
      'processedAt': FieldValue.serverTimestamp(),
    });

// 3. Add the group to the requester's profile if needed.
// These approval fields are used by the matching Firestore rule.
    if ((groupData['type'] ?? '').toString().toLowerCase() != 'anonymous' &&
        !requesterGroups.contains(groupId)) {
      batch.update(requesterUserRef, {
        'groups': FieldValue.arrayUnion([groupId]),
        'lastApprovedGroupId': groupId,
        'lastApprovedBy': currentUser.uid,
      });
    }

// 4. Update the admin's notification.
    if (notificationRef != null) {
      batch.update(notificationRef, {
        'status': 'approved',
        'message': 'You approved the request to join $groupName.',
        'isRead': true,
        'decisionAt': FieldValue.serverTimestamp(),
      });
    }

// All essential updates succeed together or fail together.
    await batch.commit();

// Notify existing members that the approved requester joined.
    if ((groupData['type'] ?? '').toString().toLowerCase() != 'anonymous') {
      unawaited(GroupActivityPushService.memberJoined(
        groupId: groupId, memberId: requesterId,
      ));
    }

// 5. Notify the requester after approval has succeeded.
// Notification failure will not undo the completed approval.
    try {
      await requesterUserRef.collection('notifications').add({
        'type': 'join_request_approved',
        'message':
        'Your request to join $groupName was approved!',
        'groupId': groupId,
        'timestamp': FieldValue.serverTimestamp(),
        'isRead': false,
      });
    } catch (e) {
      print(
        'Group approval succeeded, but requester notification failed: $e',
      );
    }

    await _sendJoinPush(groupId: groupId, requesterId: requesterId, event: 'approved');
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
        'message': 'You declined the request to join $groupName.',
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
        'Your request to join $groupName was declined.',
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
      String senderPic, {
        Duration? pollDuration,
      }) async {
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
      db.collection('groups').doc(groupId)
          .get(const GetOptions(source: Source.server)),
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

// Group membership is required for all group types, except administrators.
// A public group is open to join, but posting still requires joining.
    if (groupData['deleting'] == true) {
      throw StateError('This group is being deleted.');
    }
    // Applies to everyone, including the group's owner and administrators.
    GroupPostingPolicy.requireMinimumMembersForContent(groupData);
    final members = List<String>.from(groupData['members'] ?? const <String>[]);
    final admins = List<String>.from(groupData['admins'] ?? const <String>[]);
    final adminIds = List<String>.from(groupData['adminIds'] ?? const <String>[]);
    final isAdmin = groupData['adminId'] == uid ||
        groupData['admin'] == uid || admins.contains(uid) || adminIds.contains(uid);
    if (List<String>.from(groupData['bannedMembers'] ?? const <String>[]).contains(uid)) {
      throw StateError('You are banned from this group.');
    }
    if (!isAdmin && !members.contains(uid)) {
      throw StateError('Join this group before posting.');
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

    if (!isAdmin && (globallyRestricted || globalRestrictionActive)) {
      throw Exception('You are restricted from posting.');
    }

// -----------------------------------------------
// 2. CHECK GROUP-SPECIFIC POSTING RESTRICTIONS
// -----------------------------------------------

    final restrictedMembers = List<String>.from(
      groupData['postingRestrictedMembers'] ?? const <String>[],
    );

    if (!isAdmin && restrictedMembers.contains(uid)) {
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

    if (!isAdmin && groupTimeoutActive) {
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
    final requestedExpiry = postData['expiresAt'];
    final Duration selectedDuration;
    if (pollDuration != null) {
      selectedDuration = pollDuration;
    } else if (requestedExpiry is Timestamp) {
      selectedDuration = requestedExpiry.toDate().difference(now.toDate());
    } else {
// Older callers without a selected expiry retain the original default.
      selectedDuration = const Duration(minutes: 30);
    }
    if (selectedDuration < const Duration(seconds: 5) ||
        selectedDuration > const Duration(hours: 24)) {
      throw ArgumentError('Select a poll duration between 5 seconds and 24 hours.');
    }
    final expiresAt = Timestamp.fromDate(now.toDate().add(selectedDuration));

    final messagesRef =
    db.collection('groups').doc(groupId).collection('messages');

    final anonymous = (groupData['type'] ?? '').toString().toLowerCase() == 'anonymous';
    final storedGroupName = (groupData['groupName'] ?? '').toString().trim();
    final displayGroupName = storedGroupName.isEmpty ? 'Group' : storedGroupName;
    final alias = anonymous ? displayGroupName : userName;
    final safePostData = Map<String, dynamic>.from(postData);
    if (anonymous) {
      safePostData['showHandle'] = false;
      safePostData['userHandle'] = '';
      safePostData['userEmail'] = '';
      safePostData['user'] = alias;
      safePostData['senderPic'] = '';
      safePostData['anonymousAlias'] = alias;
      safePostData['groupType'] = 'anonymous';
      safePostData['groupName'] = displayGroupName;
      for (final key in ['senderHandle', 'profilePic', 'photoURL', 'photoUrl',
        'userPic', 'handle', 'username', 'email', 'fullName', 'userName',
        'senderName', 'sender', 'name', 'displayName']) {
        safePostData[key] = '';
      }
    }
    final pollMessage = <String, dynamic>{
      'type': 'poll',
      'question': question.trim(),
      'options': options,
      'votes': <String, dynamic>{},
      'contentData': safePostData,
      'uploaded': false,
      'senderId': uid,
      'senderName': alias,
      'isAnonymousPoll': anonymous,
      'groupName': displayGroupName,
      'groupId': groupId,
      'senderPic': anonymous ? '' : senderPic,
      'sender': alias,
      'senderHandle': anonymous ? '' : (userData['handle'] ?? '').toString(),
      'anonymousAlias': anonymous ? alias : null,
      'message': previewText,
      'createdAt': now,
      'timestamp': FieldValue.serverTimestamp(),
      'expiresAt': expiresAt,
    };

// Check membership again in the same transaction that creates the poll.
    // If a member leaves during upload, this commit cannot create the poll
    // using the earlier membership count.
    final pollRef = messagesRef.doc();
    final groupRef = db.collection('groups').doc(groupId);
    await db.runTransaction<void>((transaction) async {
      final latestGroup = await transaction.get(groupRef);
      if (!latestGroup.exists) {
        throw StateError('This group could not be found.');
      }
      GroupPostingPolicy.requireMinimumMembersForContent(
        latestGroup.data() ?? <String, dynamic>{},
      );
      transaction.set(pollRef, pollMessage);
    });
    GlobalPollService.instance.registerPoll(groupId, pollRef.id, expiresAt);

// The preview is optional: some Firestore rules only allow admins to
// update groups/{groupId}. Do not erase a successfully created poll.
    try {
      await db.collection('groups').doc(groupId).update({
        'lastMessage': 'Poll: Approve post?',
        'lastMessageTime': now,
        'lastMessageSenderId': anonymous ? '' : uid,
        'lastMessageSender': alias,
      });
    } on FirebaseException catch (e) {
      print('Poll saved; group preview update skipped (${e.code}).');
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

    const collections = <String, String>{
      'posts': 'posts',
      'images': 'posts',
      'loops': 'loops',
      'quotes': 'quotes',
    };
    final destination = collections[collectionName];
    if (destination == null) {
      throw Exception('Unsupported post type: $collectionName');
    }

    final data = Map<String, dynamic>.from(contentData);
// The post's timer is used to time the approval poll; once approved,
// the published post should not inherit an already expired approval timer.
    data.remove('expiresAt');
    data['timestamp'] = FieldValue.serverTimestamp();
    data['type'] = destination == 'posts' ? 'Posts' :
    destination == 'loops' ? 'Loops' : 'Quotes';

// Legacy approval route: verify the current count at the point of
    // publication, and write the published post and poll status atomically.
    data['groupId'] = groupId;
    final groupRef = _db.collection('groups').doc(groupId);
    final pollRef = groupRef.collection('messages').doc(pollId);
    final publishedPost = _db.collection(destination).doc();

    await _db.runTransaction<void>((transaction) async {
      final groupSnapshot = await transaction.get(groupRef);
      final pollSnapshot = await transaction.get(pollRef);
      if (!groupSnapshot.exists || !pollSnapshot.exists) {
        throw StateError('This group or poll could not be found.');
      }
      // A retry of an already published poll must not publish a duplicate.
      if (pollSnapshot.data()?['uploaded'] == true) return;
      GroupPostingPolicy.requireMinimumMembersForContent(
        groupSnapshot.data() ?? <String, dynamic>{},
      );
      transaction.set(publishedPost, data);
      transaction.update(pollRef, {
        'uploaded': true,
        'publishedPostId': publishedPost.id,
        'publishedCollection': destination,
      });
    });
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
