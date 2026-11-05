import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
import 'package:wepree_beta_3/helper/helperfunctions.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/groupprofilescreen.dart';
import 'package:wepree_beta_3/services/PostService.dart';
import 'package:wepree_beta_3/services/groupservice.dart';
import 'package:wepree_beta_3/widgets/commentwidget.dart';
import 'package:wepree_beta_3/widgets/postfullscreen.dart';

class QuoteWidget extends StatefulWidget {
  const QuoteWidget({super.key, required this.title});

  final String title;

  @override
  State<QuoteWidget> createState() => _QuoteWidgetState();
}

class _QuoteWidgetState extends State<QuoteWidget> {
  final PageController _pageController = PageController();

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('quotes')
          .orderBy('timestamp', descending: true)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Center(
              child: CircularProgressIndicator(
                  color: theme.colorScheme.secondary));
        }

        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.format_quote,
                    size: 90, color: isDark ? Colors.white60 : Colors.black54),
                const SizedBox(height: 24),
                Text("No Quotes yet",
                    style: TextStyle(
                        fontSize: 20,
                        color: isDark ? Colors.white70 : Colors.black87)),
                const SizedBox(height: 12),
                Text("Share inspiration!",
                    style: TextStyle(
                        color: isDark ? Colors.white60 : Colors.black54)),
              ],
            ),
          );
        }

        final docs = snapshot.data!.docs;
        return ListView.builder(
          padding: EdgeInsets.zero,
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final doc = docs[index];
            final data = doc.data() as Map<String, dynamic>;
            final postId = doc.id;
            final quote = data['text'] ?? 'No text';
            final user = data['user'] ?? 'Someone';
            final date =
                (data['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now();

            final groupType = data['groupType'] ?? 'public';
            final isAnonymousGroup = groupType == 'anonymous';
            final displayGroupName = isAnonymousGroup
                ? 'Anonymous Group'
                : (data['groupName'] ?? 'Group');
            final displayGroupPic =
                isAnonymousGroup ? '' : (data['groupPic'] ?? '');
            final groupCategory = data['groupCategory'] ?? 'Category';

// FIXED: More robust handle retrieval
            String userHandle = data['userHandle']?.toString() ?? '';
            if (userHandle.isEmpty) userHandle = data['user']?.toString() ?? '';

            final bool showHandle = data['showHandle'] == true;

            final ownerId = data['userId'] ?? '';
            final ownerEmail = data['userEmail'] ?? '';
            final groupId = data['groupId'] ?? '';

            Widget buildQuoteCard(bool isMember) => DynamicQuotePost(
                  key: ValueKey('quote-${doc.id}-$isMember'),
                  postId: postId,
                  groupName: displayGroupName,
                  groupPic: displayGroupPic,
                  groupCategory: groupCategory,
                  groupType: groupType,
                  userHandle: userHandle,
                  showHandle: showHandle,
                  quote: quote,
                  description: (data['caption'] ?? data['description'] ?? quote)
                      .toString(),
                  timestamp: date,
                  ownerId: ownerId,
                  ownerEmail: ownerEmail,
                  groupId: groupId,
                  isMember: isMember,
                  allQuotes: docs,
                  initialIndex: index,
                );
            if (groupId.toString().isEmpty || uid == null) {
              return buildQuoteCard(false);
            }
            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('groups')
                  .doc(groupId.toString())
                  .snapshots(),
              builder: (context, groupSnap) {
                final group = groupSnap.data?.data() ?? <String, dynamic>{};
                final members = List<dynamic>.from(group['members'] ?? []);
                final admins = List<dynamic>.from(group['admins'] ?? []);
                final adminIds = List<dynamic>.from(group['adminIds'] ?? []);
                final isMember = members.contains(uid) ||
                    admins.contains(uid) ||
                    adminIds.contains(uid) ||
                    group['adminId'] == uid ||
                    group['admin'] == uid;
                return buildQuoteCard(isMember);
              },
            );
          },
        );
      },
    );
  }
}

class DynamicQuotePost extends StatefulWidget {
  final String postId,
      groupName,
      groupPic,
      groupCategory,
      groupType,
      userHandle,
      quote,
      description;
  final bool showHandle;
  final DateTime timestamp;
  final String ownerId;
  final String ownerEmail;
  final String groupId;
  final bool isMember;
  final List<QueryDocumentSnapshot>? allQuotes;
  final int? initialIndex;

  const DynamicQuotePost({
    super.key,
    required this.postId,
    required this.groupName,
    required this.groupPic,
    required this.groupCategory,
    required this.groupType,
    required this.userHandle,
    required this.showHandle,
    required this.quote,
    required this.description,
    required this.timestamp,
    this.ownerId = '',
    this.ownerEmail = '',
    this.groupId = '',
    this.isMember = false,
    this.allQuotes,
    this.initialIndex,
  });

  @override
  State<DynamicQuotePost> createState() => _DynamicQuotePostState();
}

class _DynamicQuotePostState extends State<DynamicQuotePost> {
  final currentUser = FirebaseAuth.instance.currentUser;
  bool isBookmarked = false;

  @override
  void initState() {
    super.initState();
    _loadBookmark();
  }

  Future<void> _loadBookmark() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('bookmarkedPosts') ?? [];
    if (mounted) {
      setState(() => isBookmarked = list.contains(widget.postId));
    }
  }

  void _toggleBookmark() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('bookmarkedPosts') ?? [];
    setState(() {
      isBookmarked = !isBookmarked;
      isBookmarked ? list.add(widget.postId) : list.remove(widget.postId);
      prefs.setStringList('bookmarkedPosts', list);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isBookmarked ? "Quote saved" : "Removed from saved"),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _handleLike(List<dynamic> likes) {
    PostService().toggleLike('quotes', widget.postId);
  }

  void _handleDelete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Delete Quote"),
        content: const Text("Are you sure you want to delete this quote?"),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text("Cancel")),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Delete", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await PostService().deletePost('quotes', widget.postId);
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text("Quote deleted")));
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(e.toString())));
        }
      }
    }
  }

  void _handleJoinGroup() async {
    if (widget.groupId.isEmpty) return;
    try {
      await GroupService().joinGroup(widget.groupId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(widget.groupType == 'public'
              ? 'Joined group!'
              : 'Join request submitted.'),
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text("Error: $e")));
      }
    }
  }

  void _openAuthorProfile() {
    if (widget.ownerId.isEmpty ||
        widget.groupType == 'anonymous' ||
        !widget.showHandle) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ProfileScreen(userId: widget.ownerId),
    ));
  }

  void _handleShare(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shareText = '“${widget.quote}”';
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: isDark ? const Color(0xFF202020) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Text('Share Quote',
                    style:
                        TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
              ),
              ListTile(
                leading: const Icon(Icons.share_outlined),
                title: const Text('Share with another app'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  Share.share(shareText, subject: 'Wepree Quote');
                },
              ),
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Copy content'),
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: shareText));
                  if (!mounted) return;
                  Navigator.pop(sheetContext);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Copied to clipboard')),
                  );
                },
              ),
              if (widget.groupId.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.groups_outlined),
                  title: const Text('View group'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          GroupProfileScreen(groupId: widget.groupId),
                    ));
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _getGroupTypeIcon() {
    switch (widget.groupType) {
      case 'private':
        return Icons.lock;
      case 'public':
        return Icons.public;
      case 'anonymous':
        return Icons.visibility_off;
      default:
        return Icons.group;
    }
  }

  Widget _buildActionIcons(BuildContext context, Map<String, dynamic> data) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white : const Color(0xFF171717);
    const peach = ThemeProvider.peach;
    final likes = data['likes'] as List<dynamic>? ?? [];
    final commentCount = data['commentCount'] ?? 0;
    final isLiked = currentUser != null && likes.contains(currentUser!.uid);
    final timestampStr =
        "Posted on ${widget.timestamp.day}/${widget.timestamp.month}";

    return Container(
      width: double.infinity,
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: Row(
              children: [
                _FeedActionButton(
                  icon: 'assets/1129059.png',
                  imageIcon: true,
                  color: isLiked ? Colors.red : textColor,
                  count: likes.length * 2,
                  // One like contributes two displayed points.
                  onTap: () => _handleLike(likes),
                ),
                const SizedBox(width: 5),
                StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance
                      .collection('quotes')
                      .doc(widget.postId)
                      .collection('comments')
                      .snapshots(),
                  builder: (context, commentsSnap) {
                    final storedCount = data['commentCount'];
                    final savedCount =
                        storedCount is num ? storedCount.toInt() : 0;
                    final liveCount = commentsSnap.data?.docs.length ?? 0;
                    return _FeedActionButton(
                      icon: Icons.chat_bubble_outline_rounded,
                      color: textColor,
                      count: liveCount > savedCount ? liveCount : savedCount,
                      onTap: () {
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          backgroundColor: Colors.transparent,
                          builder: (context) => DraggableScrollableSheet(
                            expand: false,
                            initialChildSize: 0.7,
                            minChildSize: 0.4,
                            maxChildSize: 0.95,
                            builder: (_, controller) => CommentSection(
                              postId: widget.postId,
                              collectionPath: 'quotes',
                              scrollController: controller,
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
                const SizedBox(width: 5),
                _FeedActionButton(
                  icon: Icons.reply_rounded,
                  flipIcon: true,
                  color: textColor,
                  onTap: () => _handleShare(context),
                ),
                const Spacer(),
                _FeedActionButton(
                  icon: isBookmarked
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  color: isBookmarked ? peach : textColor,
                  onTap: _toggleBookmark,
                ),
              ],
            ),
          ),
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 20.0, vertical: 5.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: _openAuthorProfile,
                  child: RichText(
                    text: TextSpan(
                      style: TextStyle(fontSize: 14.0, color: textColor),
                      children: [
                        TextSpan(text: widget.description),
                        if (widget.groupType != 'anonymous' &&
                            widget.showHandle &&
                            widget.userHandle.trim().isNotEmpty &&
                            widget.userHandle != 'Anonymous') ...[
                          TextSpan(
                            text: ' - ',
                            style: TextStyle(
                                color: textColor,
                                fontWeight: FontWeight.normal),
                          ),
                          TextSpan(
                            text:
                                '@${widget.userHandle.trim().replaceFirst(RegExp(r'^@'), '')}',
                            style: const TextStyle(
                              fontSize: 14,
                              color: Colors.blue,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Text(
              timestampStr,
              style: TextStyle(
                  fontSize: 10.5,
                  color: isDark ? Colors.white60 : Colors.black54),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white : const Color(0xFF171717);

    return FutureBuilder<DocumentSnapshot>(
        future: widget.groupId.isNotEmpty
            ? FirebaseFirestore.instance
                .collection('groups')
                .doc(widget.groupId)
                .get()
            : null,
        builder: (context, groupSnap) {
          final groupData = groupSnap.data?.data() as Map<String, dynamic>?;
          final adminId = groupData?['adminId'] ?? groupData?['admin'];
          final isGroupAdmin =
              currentUser != null && currentUser!.uid == adminId;

          return StreamBuilder<DocumentSnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('quotes')
                  .doc(widget.postId)
                  .snapshots(),
              builder: (context, snapshot) {
                final data =
                    snapshot.data?.data() as Map<String, dynamic>? ?? {};

                return Container(
                  margin: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF171717) : Colors.white,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withOpacity(0.06)
                          : Colors.black.withOpacity(0.055),
                    ),
                    boxShadow: [
                      if (!isDark)
                        BoxShadow(
                          color: Colors.black.withOpacity(0.045),
                          blurRadius: 16,
                          offset: const Offset(0, 5),
                        ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(15, 14, 10, 12),
                        child: Row(
                          children: [
                            GestureDetector(
                              onTap: widget.groupId.isEmpty
                                  ? null
                                  : () {
                                      Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => GroupProfileScreen(
                                                groupId: widget.groupId),
                                          ));
                                    },
                              child: Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: widget.groupPic.isEmpty
                                      ? const LinearGradient(
                                          colors: [
                                            ThemeProvider.peach,
                                            Color(0xFFE7A889)
                                          ],
                                        )
                                      : null,
                                ),
                                child: ClipOval(
                                  child: widget.groupPic.isNotEmpty
                                      ? Image.network(
                                          widget.groupPic,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              const Icon(Icons.groups_rounded,
                                                  color: Colors.white),
                                        )
                                      : const Icon(Icons.groups_rounded,
                                          color: Colors.white),
                                ),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: GestureDetector(
                                          onTap: widget.groupId.isEmpty
                                              ? null
                                              : () {
                                                  Navigator.push(
                                                      context,
                                                      MaterialPageRoute(
                                                        builder: (_) =>
                                                            GroupProfileScreen(
                                                                groupId: widget
                                                                    .groupId),
                                                      ));
                                                },
                                          child: Text(
                                            widget.groupName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 15.5,
                                              fontWeight: FontWeight.w800,
                                              color: isDark
                                                  ? Colors.white
                                                  : const Color(0xFF171717),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Icon(_getGroupTypeIcon(),
                                          size: 14, color: ThemeProvider.peach),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Row(children: [
                                    Flexible(
                                        child: Text(
                                      widget.groupCategory,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: ThemeProvider.peach,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    )),
                                    if (widget.groupType != 'anonymous' &&
                                        widget.showHandle &&
                                        widget.userHandle.isNotEmpty) ...[
                                      const SizedBox(width: 5),
                                      Text('•',
                                          style: TextStyle(
                                              color: isDark
                                                  ? Colors.white60
                                                  : Colors.black54)),
                                      const SizedBox(width: 5),
                                      Flexible(
                                          child: GestureDetector(
                                        onTap: _openAuthorProfile,
                                        child: Text(
                                          '@${widget.userHandle}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              color: Colors.blue,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700),
                                        ),
                                      )),
                                    ],
                                  ]),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${widget.timestamp.day}/${widget.timestamp.month}/${widget.timestamp.year}',
                                    style: TextStyle(
                                      color: (isDark
                                              ? Colors.white60
                                              : Colors.black54)
                                          .withOpacity(0.75),
                                      fontSize: 10.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 5),
                            if (widget.groupId.isNotEmpty) ...[
                              if (widget.isMember)
                                _FeedGroupPill(label: 'Joined')
                              else if (!isGroupAdmin)
                                _FeedGroupPill(
                                    label: 'Join', onTap: _handleJoinGroup),
                            ],
                            if (isGroupAdmin ||
                                (currentUser != null &&
                                    widget.ownerId == currentUser!.uid))
                              IconButton(
                                icon: const Icon(Icons.delete_outline_rounded,
                                    color: Colors.redAccent, size: 21),
                                onPressed: _handleDelete,
                                constraints: const BoxConstraints(
                                    minWidth: 38, minHeight: 38),
                                padding: EdgeInsets.zero,
                              ),
                          ],
                        ),
                      ),

// Quote Area
                      GestureDetector(
                        onTap: () {
                          HelperFunctions.addToHistory(widget.postId, 'quotes');
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => PostFullScreen(
                                type: PostType.quote,
                                initialIndex: widget.initialIndex ?? 0,
                                posts: widget.allQuotes,
                                collectionPath: 'quotes',
                              ),
                            ),
                          );
                        },
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(28),
                          color:
                              isDark ? const Color(0xFF171717) : Colors.white,
                          alignment: Alignment.center,
                          child: Text(
                            '“${widget.quote}”',
                            style: TextStyle(
                                fontSize: 22,
                                fontStyle: FontStyle.italic,
                                fontWeight: FontWeight.w500,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF171717)),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),

                      _buildActionIcons(context, data),
                      const SizedBox(height: 10),
                    ],
                  ),
                );
              });
        });
  }
}

// Identical sizing, icon treatment and spacing to postcard.dart's _ActionButton.
class _FeedActionButton extends StatelessWidget {
  final dynamic icon;
  final bool imageIcon;
  final bool flipIcon;
  final Color color;
  final int? count;
  final VoidCallback? onTap;

  const _FeedActionButton({
    required this.icon,
    required this.color,
    required this.onTap,
    this.imageIcon = false,
    this.flipIcon = false,
    this.count,
  });

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 34,
                  height: 34,
                  child: imageIcon
                      ? Image.asset(icon as String, color: color)
                      : Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.rotationY(flipIcon ? 3.14159 : 0),
                          child: Icon(icon as IconData, color: color, size: 25),
                        ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 2),
                  Text('$count',
                      style: TextStyle(
                        color: color,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      )),
                ],
              ],
            ),
          ),
        ),
      );
}

class _FeedGroupPill extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;

  const _FeedGroupPill({required this.label, this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: ThemeProvider.peach, width: 1.2),
          ),
          child: Text(label,
              style: const TextStyle(
                color: ThemeProvider.peach,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              )),
        ),
      );
}
