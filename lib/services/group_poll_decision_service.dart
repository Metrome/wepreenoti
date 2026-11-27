import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Single transactional path for voting, expiry, tie-breaking and publication.
/// Firestore rules must authorize the corresponding document writes.
class GroupPollDecisionService {
  GroupPollDecisionService({FirebaseFirestore? firestore, FirebaseAuth? auth})
      : _db = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  Future<void> castVote(String groupId, String pollId, String choice) async {
    if (choice != 'yes' && choice != 'no') {
      throw StateError('Invalid vote.');
    }
    await _process(groupId, pollId, choice: choice);
  }

  Future<void> resolvePoll(String groupId, String pollId) async {
    await _process(groupId, pollId);
  }

  Future<void> decideTie(String groupId, String pollId, bool approve) async {
    await _process(groupId, pollId, adminDecision: approve);
  }

  Future<void> _process(String groupId, String pollId,
      {String? choice, bool? adminDecision}) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('Sign in to vote.');

    final groupRef = _db.collection('groups').doc(groupId);
    final pollRef = groupRef.collection('messages').doc(pollId);

    await _db.runTransaction<void>((tx) async {
      // Read all documents before making transaction writes.
      final groupSnap = await tx.get(groupRef);
      final pollSnap = await tx.get(pollRef);
      if (!groupSnap.exists || !pollSnap.exists) {
        throw StateError('Group or poll not found.');
      }
      final group = groupSnap.data() ?? <String, dynamic>{};
      final poll = pollSnap.data() ?? <String, dynamic>{};
      if (poll['type'] != 'poll') throw StateError('Not a poll.');

      final members = <String>{};
      final rawMembers = group['members'];
      if (rawMembers is Iterable) {
        members.addAll(rawMembers.map((e) => e.toString()).where((e) => e.isNotEmpty));
      }
      final adminId = (group['adminId'] ?? group['admin'] ?? '').toString();
      if (adminId.isNotEmpty) members.add(adminId);
      final rawAdmins = group['adminIds'];
      final admins = <String>{if (adminId.isNotEmpty) adminId};
      if (rawAdmins is Iterable) {
        admins.addAll(rawAdmins.map((e) => e.toString()));
      }
      // Count group members (including admins stored separately) only once.
      members.addAll(admins);
      if (members.isEmpty) throw StateError('No eligible group members.');

      final currentStatus = poll['uploaded'];
      final closed = currentStatus == true || currentStatus == 'denied' ||
          poll['status'] == 'approved_missing_content';
      if (closed) {
        if (choice != null) throw StateError('Voting has closed.');
        if (adminDecision != null) throw StateError('Poll already decided.');
        return;
      }
      final expiry = poll['expiresAt'];
      final expired = expiry is Timestamp &&
          !expiry.toDate().isAfter(DateTime.now());
      final rawVotes = poll['votes'];
      final votes = rawVotes is Map
          ? Map<String, dynamic>.from(rawVotes)
          : <String, dynamic>{};

      if (choice != null) {
        if (expired || poll['status'] == 'awaiting_admin') {
          throw StateError('Voting has closed.');
        }
        if (!members.contains(uid)) {
          throw StateError('Only current group members may vote.');
        }
        if (votes.containsKey(uid)) throw StateError('You have already voted.');
        votes[uid] = choice;
      }

      final yes = members.where((member) => votes[member] == 'yes').length;
      final no = members.where((member) => votes[member] == 'no').length;
      final totalMembers = members.length;
      final allVoted = yes + no == totalMembers;
      // Early decision needs > 50% of ALL group members.
      // At expiry/all-voted, whichever side has more votes wins.
      final majorityYes = yes * 2 > totalMembers;
      final majorityNo = no * 2 > totalMembers;
      final finished = expired || allVoted || majorityYes || majorityNo ||
          poll['status'] == 'awaiting_admin';

      if (adminDecision != null) {
        if (!admins.contains(uid)) throw StateError('Only an admin can break a tie.');
        if (!finished || yes != no) throw StateError('There is no completed tie to decide.');
      }

      // Keep votes and closed timer in the same transaction.
      final changes = <String, dynamic>{
        if (choice != null) 'votes': votes,
        if (finished) 'expiresAt': null,
        if (finished) 'votingClosedAt': FieldValue.serverTimestamp(),
        if (finished) 'yesCount': yes,
        if (finished) 'noCount': no,
        if (finished) 'eligibleMemberCount': totalMembers,
      };

      if (!finished) {
        if (changes.isNotEmpty) tx.update(pollRef, changes);
        return;
      }

      if (yes == no && adminDecision == null) {
        changes['status'] = 'awaiting_admin';
        tx.update(pollRef, changes);
        return;
      }

      final approve = adminDecision ?? yes > no;
      changes['status'] = approve ? 'approved' : 'denied';
      changes['uploaded'] = approve ? true : 'denied';
      changes['decidedAt'] = FieldValue.serverTimestamp();
      if (adminDecision != null) {
        changes['decidedBy'] = uid;
        changes['decisionReason'] = 'admin_tiebreak';
      } else {
        changes['decisionReason'] = expired && !allVoted && !majorityYes && !majorityNo
            ? 'timer_expired' : 'member_vote';
      }

      if (approve) {
        final rawContent = poll['contentData'];
        if (rawContent is! Map || rawContent.isEmpty) {
          // Do not falsely mark content as posted if it has no publication payload.
          changes['status'] = 'approved_missing_content';
          changes['uploaded'] = false;
          tx.update(pollRef, changes);
          return;
        }
        final content = Map<String, dynamic>.from(rawContent);
        final collection = (content['type'] ?? 'posts').toString().toLowerCase();
        if (!{'posts', 'loops', 'quotes'}.contains(collection)) {
          throw StateError('Unsupported content type: $collection');
        }
        if ((group['type'] ?? '').toString().toLowerCase() == 'anonymous') {
          content['showHandle'] = false;
          content['userHandle'] = '';
          content['userEmail'] = '';
          content['senderPic'] = '';
          content['user'] = (content['anonymousAlias'] ?? 'Anonymous member').toString();
          content['groupType'] = 'anonymous';
        }
        content.remove('expiresAt');
        content['timestamp'] = FieldValue.serverTimestamp();
        // Deterministic ID plus a single atomic transaction prevents duplicate posts.
        final postRef = _db.collection(collection).doc('poll_${groupId}_$pollId');
        tx.set(postRef, content);
        changes['publishedPostId'] = postRef.id;
        changes['publishedCollection'] = collection;
      }
      tx.update(pollRef, changes);
    });
  }
}
