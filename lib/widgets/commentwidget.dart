import 'package:wepree_beta_3/services/report_service.dart';
import 'package:wepree_beta_3/widgets/report_menu.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
import 'package:wepree_beta_3/services/PostService.dart';

class CommentSection extends StatefulWidget {
  final String postId;
  final String collectionPath;
  final ScrollController? scrollController;

  const CommentSection({
    super.key,
    required this.postId,
    required this.collectionPath,
    this.scrollController,
  });

  @override
  State<CommentSection> createState() => _CommentSectionState();
}

class _CommentSectionState extends State<CommentSection> {
  final TextEditingController _commentController = TextEditingController();

  final currentUser = FirebaseAuth.instance.currentUser;

  String _username = 'Anonymous';
  String _profilePic = '';

  @override
  void initState() {
    super.initState();
    _fetchUserData();
  }

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _fetchUserData() async {
    if (currentUser == null) return;

    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(currentUser!.uid)
          .get();

      if (!doc.exists || !mounted) return;

      final data = doc.data();

      setState(() {
        _username = data?['fullName'] ?? 'Anonymous';
        _profilePic = data?['profilePic'] ?? '';
      });
    } catch (e) {
      debugPrint('Error fetching user data: $e');
    }
  }

  void _openUserProfile(String userId) {
    if (userId.trim().isEmpty || !mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ProfileScreen(userId: userId),
      ),
    );
  }

  Widget _buildName(
      String? initialName, {
        required String userId,
        required TextStyle style,
      }) {
    if (userId.isEmpty) {
      return Text(
        initialName ?? 'Anonymous',
        style: style,
        overflow: TextOverflow.ellipsis,
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .snapshots(),
      builder: (context, snapshot) {
        final data = snapshot.data?.data();
        final displayName = data?['fullName'] ?? initialName ?? 'Anonymous';

        return InkWell(
          onTap: () => _openUserProfile(userId),
          borderRadius: BorderRadius.circular(6),
          child: Text(
            displayName,
            style: style,
            overflow: TextOverflow.ellipsis,
          ),
        );
      },
    );
  }

  Widget _buildAvatar(
      String? imagePath, {
        double radius = 20,
        String? userId,
      }) {
    if (userId == null || userId.isEmpty) {
      return _AvatarImage(
        imagePath: imagePath,
        radius: radius,
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .snapshots(),
      builder: (context, snapshot) {
        final data = snapshot.data?.data();

        return InkWell(
          onTap: () => _openUserProfile(userId),
          customBorder: const CircleBorder(),
          child: _AvatarImage(
            imagePath: data?['profilePic'] ?? imagePath,
            radius: radius,
          ),
        );
      },
    );
  }

  Widget _buildActionItem({
    required IconData icon,
    required int count,
    required bool isActive,
    required Color activeColor,
    required VoidCallback onTap,
    required bool isDark,
    required Color textColor,
    double iconSize = 18,
    double fontSize = 12,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: 3,
          vertical: 3,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: isActive
                  ? activeColor
                  : (isDark ? Colors.white38 : Colors.black38),
              size: iconSize,
            ),
            const SizedBox(width: 4),
            Text(
              '$count',
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
                color: textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addComment(
      String text, {
        String? username,
        String? profilePic,
      }) async {
    final trimmedText = text.trim();

    if (trimmedText.isEmpty || currentUser == null) return;

    try {
      final postRef = FirebaseFirestore.instance
          .collection(widget.collectionPath)
          .doc(widget.postId);

      final commentRef = await postRef.collection('comments').add({
        'text': trimmedText,
        'userId': currentUser!.uid,
        'username': username ?? _username,
        'profileImage': profilePic ?? _profilePic,
        'timestamp': FieldValue.serverTimestamp(),
        'likes': [],
        'dislikes': [],
      });

// The comment is already saved. Keep notification failures separate
// from the comment-writing flow, so they never show a false error.
      try {
        await postRef.update({
          'commentCount': FieldValue.increment(1),
        });
      } catch (countError) {
        debugPrint('Comment saved but count update failed: $countError');
      }

      if (mounted) {
        _commentController.clear();
      }

      try {
        await PostService().notifyPostEngagement(
          collection: widget.collectionPath,
          postId: widget.postId,
          type: 'comment',
          commentId: commentRef.id,
        );
      } catch (notificationError) {
        debugPrint('Comment saved but notification failed: $notificationError');
      }
    } catch (e) {
      debugPrint('Error adding comment: $e');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to post comment. Please try again.'),
          ),
        );
      }
    }
  }

  Future<void> _addReply(
      String parentCommentId,
      String text,
      ) async {
    final trimmedText = text.trim();

    if (trimmedText.isEmpty || currentUser == null) return;

    try {
      final postRef = FirebaseFirestore.instance
          .collection(widget.collectionPath)
          .doc(widget.postId);

      await postRef
          .collection('comments')
          .doc(parentCommentId)
          .collection('replies')
          .add({
        'text': trimmedText,
        'userId': currentUser!.uid,
        'username': _username,
        'profileImage': _profilePic,
        'timestamp': FieldValue.serverTimestamp(),
        'likes': [],
        'dislikes': [],
      });

      await postRef.update({
        'commentCount': FieldValue.increment(1),
      });
    } catch (e) {
      debugPrint('Error adding reply: $e');
    }
  }

  DocumentReference<Map<String, dynamic>> _commentOrReplyRef(
      String commentId, {
        String? replyId,
      }) {
    final commentRef = FirebaseFirestore.instance
        .collection(widget.collectionPath)
        .doc(widget.postId)
        .collection('comments')
        .doc(commentId);

    if (replyId == null) return commentRef;

    return commentRef.collection('replies').doc(replyId);
  }

// Only the author can remove their own comment or reply. The server must
// enforce the same ownership check in Firestore security rules.
  Future<void> _deleteCommentOrReply(
      String commentId, {
        String? replyId,
      }) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    final isReply = replyId != null;
    final target = _commentOrReplyRef(commentId, replyId: replyId);
    final existing = await target.get();
    if (!mounted) return;
    if (!existing.exists || existing.data()?['userId'] != uid) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You can only delete your own content.')),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF202020) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(isReply ? 'Delete reply?' : 'Delete comment?',
              style: TextStyle(color: isDark ? Colors.white : Colors.black87)),
          content: Text(
            isReply
                ? 'This reply will be permanently deleted.'
                : 'This comment and all its replies will be permanently deleted.',
            style: TextStyle(color: isDark ? Colors.white70 : Colors.black87),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text('Cancel',
                  style: TextStyle(
                      color: isDark ? Colors.white70 : Colors.black54)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Delete',
                  style: TextStyle(
                      color: Colors.redAccent, fontWeight: FontWeight.w700)),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;

    try {
      final db = FirebaseFirestore.instance;
      final postRef = db.collection(widget.collectionPath).doc(widget.postId);
      var deletedCount = 1;

      if (!isReply) {
// Firestore does not cascade-delete subcollections. Remove replies
// before the parent comment so no orphan replies are left behind.
        final replies = target.collection('replies');
        while (true) {
          final page = await replies.limit(200).get();
          if (page.docs.isEmpty) break;
          final batch = db.batch();
          for (final doc in page.docs) {
            batch.delete(doc.reference);
          }
          await batch.commit();
          deletedCount += page.docs.length;
        }
      }

// Delete content before adjusting the cached count. A separate count
// write is attempted because some projects restrict post updates.
      await target.delete();
      try {
        await postRef.update({
          'commentCount': FieldValue.increment(-deletedCount),
        });
      } catch (countError) {
        debugPrint(
            'Comment deleted, but count could not be updated: $countError');
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(isReply ? 'Reply deleted' : 'Comment deleted'),
      ));
    } catch (error) {
      debugPrint('Unable to delete comment or reply: $error');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:
        Text('Unable to delete. Check your permissions and try again.'),
      ));
    }
  }

  void _toggleCommentLike(
      String commentId,
      List<dynamic> likes, {
        String? replyId,
      }) {
    if (currentUser == null) return;

    final ref = _commentOrReplyRef(
      commentId,
      replyId: replyId,
    );
    final uid = currentUser!.uid;

    if (likes.contains(uid)) {
      ref.update({
        'likes': FieldValue.arrayRemove([uid]),
      });
    } else {
      ref.update({
        'likes': FieldValue.arrayUnion([uid]),
        'dislikes': FieldValue.arrayRemove([uid]),
      });
    }
  }

  void _toggleCommentDislike(
      String commentId,
      List<dynamic> dislikes, {
        String? replyId,
      }) {
    if (currentUser == null) return;

    final ref = _commentOrReplyRef(
      commentId,
      replyId: replyId,
    );
    final uid = currentUser!.uid;

    if (dislikes.contains(uid)) {
      ref.update({
        'dislikes': FieldValue.arrayRemove([uid]),
      });
    } else {
      ref.update({
        'dislikes': FieldValue.arrayUnion([uid]),
        'likes': FieldValue.arrayRemove([uid]),
      });
    }
  }

  void _showReplyDialog(String commentId) {
    final replyController = TextEditingController();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF171717) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: Text(
            'Reply',
            style: TextStyle(
              color: isDark ? Colors.white : Colors.black,
              fontWeight: FontWeight.w800,
            ),
          ),
          content: TextField(
            controller: replyController,
            autofocus: true,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            style: TextStyle(
              color: isDark ? Colors.white : Colors.black,
            ),
            decoration: InputDecoration(
              hintText: 'Write a reply...',
              hintStyle: TextStyle(
                color: isDark ? Colors.white38 : Colors.black38,
              ),
              filled: true,
              fillColor: isDark
                  ? Colors.white.withOpacity(0.06)
                  : Colors.black.withOpacity(0.04),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                replyController.dispose();
                Navigator.pop(dialogContext);
              },
              child: Text(
                'Cancel',
                style: TextStyle(
                  color: isDark ? Colors.white70 : Colors.black54,
                ),
              ),
            ),
            TextButton(
              onPressed: () async {
                await _addReply(
                  commentId,
                  replyController.text,
                );

                if (dialogContext.mounted) {
                  Navigator.pop(dialogContext);
                }

                replyController.dispose();
              },
              child: const Text(
                'Send',
                style: TextStyle(
                  color: ThemeProvider.peach,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildCommentComposer(
      BuildContext context,
      bool isDark,
      String currentPic,
      String currentName,
      ) {
    final mediaQuery = MediaQuery.of(context);

// Don't add navigation-bar padding while the keyboard is open.
    final bottomPadding =
    mediaQuery.viewInsets.bottom > 0 ? 0.0 : mediaQuery.viewPadding.bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(
        14,
        10,
        10,
        10 + bottomPadding,
      ),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF101010) : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDark
                ? Colors.white.withOpacity(0.07)
                : Colors.black.withOpacity(0.07),
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          _buildAvatar(currentPic, radius: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              constraints: const BoxConstraints(
                minHeight: 44,
                maxHeight: 120,
              ),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withOpacity(0.07)
                    : Colors.black.withOpacity(0.045),
                borderRadius: BorderRadius.circular(23),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withOpacity(0.06)
                      : Colors.black.withOpacity(0.05),
                ),
              ),
              child: TextField(
                controller: _commentController,
                minLines: 1,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.newline,
                style: TextStyle(
                  color: isDark ? Colors.white : Colors.black,
                  fontSize: 14.5,
                ),
                decoration: InputDecoration(
                  hintText: 'Write a comment...',
                  hintStyle: TextStyle(
                    color: isDark ? Colors.white38 : Colors.black38,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 17,
                    vertical: 11,
                  ),
                  border: InputBorder.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: 5),
          Material(
            color: ThemeProvider.peach,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () {
                _addComment(
                  _commentController.text,
                  username: currentName,
                  profilePic: currentPic,
                );
              },
              child: const SizedBox(
                width: 43,
                height: 43,
                child: Icon(
                  Icons.arrow_upward_rounded,
                  color: Colors.black,
                  size: 22,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyComments(
      BuildContext context,
      bool isDark,
      ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight:
              constraints.maxHeight.isFinite ? constraints.maxHeight : 0,
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withOpacity(0.06)
                            : Colors.black.withOpacity(0.04),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.chat_bubble_outline_rounded,
                        size: 25,
                        color: isDark ? Colors.white38 : Colors.black38,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'No comments yet',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white70 : Colors.black54,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Be the first to say something.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white38 : Colors.black38,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCommentList(
      BuildContext context,
      bool isDark,
      ) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection(widget.collectionPath)
          .doc(widget.postId)
          .collection('comments')
          .orderBy('timestamp', descending: true)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: CircularProgressIndicator(
              color: ThemeProvider.peach,
            ),
          );
        }

        if (snapshot.hasError) {
          return const Center(
            child: Text('Unable to load comments.'),
          );
        }

        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return _buildEmptyComments(context, isDark);
        }

        return ListView.builder(
          controller: widget.scrollController,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 18),
          itemCount: snapshot.data!.docs.length,
          itemBuilder: (context, index) {
            final doc = snapshot.data!.docs[index];
            final data = doc.data();

            final commentId = doc.id;
            final userId = data['userId'] ?? '';
            final username = data['username'] ?? 'Someone';
            final profileImage = data['profileImage'] ?? '';

            final timestamp =
                (data['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now();

            final likes = data['likes'] as List<dynamic>? ?? [];
            final dislikes = data['dislikes'] as List<dynamic>? ?? [];
            final uid = currentUser?.uid;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildAvatar(
                        profileImage,
                        radius: 19,
                        userId: userId,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(child: _buildName(
                                  username,
                                  userId: userId,
                                  style: TextStyle(
                                    color: isDark ? Colors.white : Colors.black,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                  ),
                                )),
                                ReportMenu(target: ReportTarget(collection: widget.collectionPath, id: widget.postId, commentId: commentId), size: 18),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              data['text'] ?? '',
                              style: TextStyle(
                                color: isDark ? Colors.white : Colors.black87,
                                fontSize: 14,
                                height: 1.35,
                              ),
                            ),
                            const SizedBox(height: 7),

// Wrap prevents action-row overflow.
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                Text(
                                  DateFormat('MMM dd, hh:mm a')
                                      .format(timestamp),
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    color: isDark
                                        ? Colors.white38
                                        : Colors.black38,
                                  ),
                                ),
                                _buildActionItem(
                                  icon: Icons.thumb_up_alt_outlined,
                                  count: likes.length,
                                  isActive: uid != null && likes.contains(uid),
                                  activeColor: ThemeProvider.peach,
                                  onTap: () => _toggleCommentLike(
                                    commentId,
                                    likes,
                                  ),
                                  isDark: isDark,
                                  textColor:
                                  isDark ? Colors.white54 : Colors.black45,
                                ),
                                _buildActionItem(
                                  icon: Icons.thumb_down_alt_outlined,
                                  count: dislikes.length,
                                  isActive:
                                  uid != null && dislikes.contains(uid),
                                  activeColor: Colors.redAccent,
                                  onTap: () => _toggleCommentDislike(
                                    commentId,
                                    dislikes,
                                  ),
                                  isDark: isDark,
                                  textColor:
                                  isDark ? Colors.white54 : Colors.black45,
                                ),
                                if (uid != null && uid == userId)
                                  TextButton.icon(
                                    onPressed: () =>
                                        _deleteCommentOrReply(commentId),
                                    icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 14),
                                    label: const Text('Delete'),
                                    style: TextButton.styleFrom(
                                      foregroundColor: Colors.redAccent,
                                      minimumSize: const Size(0, 30),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 5),
                                      textStyle: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                GestureDetector(
                                  onTap: () => _showReplyDialog(commentId),
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(
                                      vertical: 4,
                                    ),
                                    child: Text(
                                      'Reply',
                                      style: TextStyle(
                                        color: ThemeProvider.peach,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

// Replies
                StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance
                      .collection(widget.collectionPath)
                      .doc(widget.postId)
                      .collection('comments')
                      .doc(commentId)
                      .collection('replies')
                      .orderBy('timestamp', descending: false)
                      .snapshots(),
                  builder: (context, replySnap) {
                    if (!replySnap.hasData || replySnap.data!.docs.isEmpty) {
                      return const SizedBox.shrink();
                    }

                    return Padding(
                      padding: const EdgeInsets.only(
                        left: 42,
                        bottom: 4,
                      ),
                      child: Column(
                        children: replySnap.data!.docs.map((replyDoc) {
                          final rData = replyDoc.data();
                          final rLikes = rData['likes'] as List<dynamic>? ?? [];
                          final rDislikes =
                              rData['dislikes'] as List<dynamic>? ?? [];
                          final replyUserId = rData['userId'] ?? '';

                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 6,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildAvatar(
                                  rData['profileImage'],
                                  radius: 14,
                                  userId: replyUserId,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(child: _buildName(
                                            rData['username'],
                                            userId: replyUserId,
                                            style: TextStyle(
                                              color: isDark
                                                  ? Colors.white
                                                  : Colors.black,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          )),
                                          ReportMenu(target: ReportTarget(collection: widget.collectionPath, id: widget.postId, commentId: commentId, replyId: replyDoc.id), size: 18),
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        rData['text'] ?? '',
                                        style: TextStyle(
                                          color: isDark
                                              ? Colors.white70
                                              : Colors.black87,
                                          fontSize: 12,
                                          height: 1.3,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 12,
                                        children: [
                                          _buildActionItem(
                                            icon: Icons.thumb_up_alt_outlined,
                                            count: rLikes.length,
                                            isActive: uid != null &&
                                                rLikes.contains(uid),
                                            activeColor: ThemeProvider.peach,
                                            onTap: () => _toggleCommentLike(
                                              commentId,
                                              rLikes,
                                              replyId: replyDoc.id,
                                            ),
                                            isDark: isDark,
                                            textColor: isDark
                                                ? Colors.white54
                                                : Colors.black45,
                                            iconSize: 14,
                                            fontSize: 10,
                                          ),
                                          _buildActionItem(
                                            icon: Icons.thumb_down_alt_outlined,
                                            count: rDislikes.length,
                                            isActive: uid != null &&
                                                rDislikes.contains(uid),
                                            activeColor: Colors.redAccent,
                                            onTap: () => _toggleCommentDislike(
                                              commentId,
                                              rDislikes,
                                              replyId: replyDoc.id,
                                            ),
                                            isDark: isDark,
                                            textColor: isDark
                                                ? Colors.white54
                                                : Colors.black45,
                                            iconSize: 14,
                                            fontSize: 10,
                                          ),
                                          if (uid != null && uid == replyUserId)
                                            TextButton.icon(
                                              onPressed: () =>
                                                  _deleteCommentOrReply(
                                                      commentId,
                                                      replyId: replyDoc.id),
                                              icon: const Icon(
                                                  Icons.delete_outline_rounded,
                                                  size: 13),
                                              label: const Text('Delete'),
                                              style: TextButton.styleFrom(
                                                foregroundColor:
                                                Colors.redAccent,
                                                minimumSize: const Size(0, 28),
                                                padding:
                                                const EdgeInsets.symmetric(
                                                    horizontal: 4),
                                                textStyle: const TextStyle(
                                                    fontSize: 10,
                                                    fontWeight:
                                                    FontWeight.w700),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    );
                  },
                ),

                Divider(
                  height: 18,
                  color: isDark
                      ? Colors.white.withOpacity(0.06)
                      : Colors.black.withOpacity(0.07),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gradient = isDark ? null : ThemeProvider.lightGradient;

    return Container(
      decoration: BoxDecoration(
        gradient: gradient,
        color: isDark ? const Color(0xFF080808) : null,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(26),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Scaffold(
        backgroundColor: Colors.transparent,

// Avoid applying the keyboard inset twice.
        resizeToAvoidBottomInset: false,

        body: AnimatedPadding(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: Column(
            children: [
// Header
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 7),
                    Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white24 : Colors.black12,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 48,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Text(
                            'Comments',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: isDark ? Colors.white : Colors.black,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

// Remaining height belongs to the comment list.
              Expanded(
                child: _buildCommentList(context, isDark),
              ),

// Composer remains above the keyboard.
              StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: currentUser != null
                    ? FirebaseFirestore.instance
                    .collection('users')
                    .doc(currentUser!.uid)
                    .snapshots()
                    : null,
                builder: (context, userSnap) {
                  String currentPic = _profilePic;
                  String currentName = _username;

                  final data = userSnap.data?.data();

                  if (data != null) {
                    currentPic = data['profilePic'] ?? _profilePic;
                    currentName = data['fullName'] ?? _username;
                  }

                  return _buildCommentComposer(
                    context,
                    isDark,
                    currentPic,
                    currentName,
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AvatarImage extends StatelessWidget {
  final String? imagePath;
  final double radius;

  const _AvatarImage({
    this.imagePath,
    required this.radius,
  });

  @override
  Widget build(BuildContext context) {
    if (imagePath == null || imagePath!.isEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: Colors.grey[300],
        child: Icon(
          Icons.person_rounded,
          size: radius,
          color: Colors.grey[800],
        ),
      );
    }

    if (imagePath!.startsWith('http://') || imagePath!.startsWith('https://')) {
      return CircleAvatar(
        radius: radius,
        backgroundImage: NetworkImage(imagePath!),
      );
    }

    return CircleAvatar(
      radius: radius,
      backgroundImage: AssetImage(imagePath!),
    );
  }
}
