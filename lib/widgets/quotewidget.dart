import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
    final currentUser = FirebaseAuth.instance.currentUser;

    return StreamBuilder<DocumentSnapshot>(
      stream: currentUser != null
          ? FirebaseFirestore.instance.collection('users').doc(currentUser.uid).snapshots()
          : null,
      builder: (context, userSnap) {
        final userData = userSnap.data?.data() as Map<String, dynamic>?;
        final userGroups = List<String>.from(userData?['groups'] ?? []);

        return StreamBuilder<QuerySnapshot>(
          stream: FirebaseFirestore.instance
              .collection('quotes')
              .orderBy('timestamp', descending: true)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return Center(child: CircularProgressIndicator(color: theme.colorScheme.secondary));
            }

            if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.format_quote, size: 90, color: Colors.white60),
                    const SizedBox(height: 24),
                    const Text("No Quotes yet", style: TextStyle(fontSize: 20, color: Colors.white70)),
                    const SizedBox(height: 12),
                    const Text("Share inspiration!", style: TextStyle(color: Colors.white60)),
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
                final date = (data['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now();

                final groupType = data['groupType'] ?? 'public';
                final isAnonymousGroup = groupType == 'anonymous';
                final displayGroupName = isAnonymousGroup ? 'Anonymous Group' : (data['groupName'] ?? 'Group');
                final displayGroupPic = isAnonymousGroup ? '' : (data['groupPic'] ?? '');
                final groupCategory = data['groupCategory'] ?? 'Category';
                
                // FIXED: More robust handle retrieval
                String userHandle = data['userHandle']?.toString() ?? '';
                if (userHandle.isEmpty) userHandle = data['user']?.toString() ?? '';
                
                final bool showHandle = data['showHandle'] == true;
                
                final ownerId = data['userId'] ?? '';
                final ownerEmail = data['userEmail'] ?? '';
                final groupId = data['groupId'] ?? '';
                final isMember = userGroups.contains(groupId);

                return DynamicQuotePost(
                  postId: postId,
                  groupName: displayGroupName,
                  groupPic: displayGroupPic,
                  groupCategory: groupCategory,
                  groupType: groupType,
                  userHandle: userHandle,
                  showHandle: showHandle,
                  quote: quote,
                  description: "$user",
                  timestamp: date,
                  ownerId: ownerId,
                  ownerEmail: ownerEmail,
                  groupId: groupId,
                  isMember: isMember,
                  allQuotes: docs,
                  initialIndex: index,
                );
              },
            );
          },
        );
      },
    );
  }
}

class DynamicQuotePost extends StatefulWidget {
  final String postId, groupName, groupPic, groupCategory, groupType, userHandle, quote, description;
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
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Cancel")),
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
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Quote deleted")));
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
        }
      }
    }
  }

  void _handleJoinGroup() async {
    if (widget.groupId.isEmpty) return;
    try {
      await GroupService().joinGroup(widget.groupId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Joined group!")));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Error: $e")));
      }
    }
  }

  void _handleShare(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gradient = isDark ? null : ThemeProvider.lightGradient;
    final textColor = isDark ? ThemeProvider.peach : Colors.black;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext context) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          builder: (_, controller) => Container(
            decoration: BoxDecoration(
              gradient: gradient,
              color: isDark ? Colors.black : null,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 12),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: textColor.withOpacity(0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: controller,
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text("Share to:", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: textColor)),
                      const SizedBox(height: 10),
                      ListTile(leading: Icon(Icons.person, color: textColor), title: Text("John Doe", style: TextStyle(color: isDark ? Colors.white : Colors.black))),
                      ListTile(leading: Icon(Icons.group, color: textColor), title: Text("Wepree Devs", style: TextStyle(color: isDark ? Colors.white : Colors.black))),
                      ListTile(leading: Icon(Icons.share, color: textColor), title: Text("Other Apps", style: TextStyle(color: isDark ? Colors.white : Colors.black))),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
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
    final textColor = isDark ? ThemeProvider.peach : Colors.black;
    const peach = ThemeProvider.peach;
    final likes = data['likes'] as List<dynamic>? ?? [];
    final commentCount = data['commentCount'] ?? 0;
    final isLiked = currentUser != null && likes.contains(currentUser!.uid);
    final timestampStr = "Posted on ${widget.timestamp.day}/${widget.timestamp.month}";

    return Container(
      width: double.infinity,
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(width: 10),
              GestureDetector(
                onTap: () => _handleLike(likes),
                child: Row(
                  children: [
                    Image.asset(
                      'assets/1129059.png',
                      width: 45,
                      height: 45,
                      color: isLiked ? peach : textColor,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '${likes.length}',
                      style: TextStyle(
                        color: isLiked ? peach : textColor,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              GestureDetector(
                onTap: () {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (BuildContext context) {
                      return DraggableScrollableSheet(
                        expand: false,
                        initialChildSize: 0.7,
                        minChildSize: 0.4,
                        maxChildSize: 0.95,
                        builder: (_, controller) => CommentSection(
                          postId: widget.postId,
                          collectionPath: 'quotes',
                          scrollController: controller,
                        ),
                      );
                    },
                  );
                },
                child: Icon(Icons.comment_outlined, size: 30, color: peach),
              ),
              const SizedBox(width: 5),
              Text("$commentCount", style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: peach)),
              const SizedBox(width: 10),
              GestureDetector(
                onTap: () => _handleShare(context),
                child: Icon(Icons.share_outlined, size: 30, color: peach),
              ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.only(right: 10.0),
                child: GestureDetector(
                  onTap: _toggleBookmark,
                  child: Icon(
                    isBookmarked ? Icons.bookmark : Icons.bookmark_border,
                    size: 30,
                    color: peach,
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 5.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RichText(
                  text: TextSpan(
                    style: TextStyle(fontSize: 14.0, color: textColor),
                    children: [
                      // FIXED: Show handle if available and requested, unless it's an anonymous group
                      if (widget.groupType != 'anonymous' && widget.showHandle && widget.userHandle.isNotEmpty && widget.userHandle != 'Anonymous')
                        TextSpan(
                          text: '@${widget.userHandle}: ',
                          style: TextStyle(fontSize: 14, color: peach, fontWeight: FontWeight.bold),
                        ),
                      TextSpan(text: widget.description),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Text(
              timestampStr,
              style: TextStyle(fontSize: 12, color: peach),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? ThemeProvider.peach : Colors.black;

    return FutureBuilder<DocumentSnapshot>(
      future: widget.groupId.isNotEmpty
          ? FirebaseFirestore.instance.collection('groups').doc(widget.groupId).get()
          : null,
      builder: (context, groupSnap) {
        final groupData = groupSnap.data?.data() as Map<String, dynamic>?;
        final adminId = groupData?['adminId'] ?? groupData?['admin'];
        final isGroupAdmin = currentUser != null && currentUser!.uid == adminId;

        return StreamBuilder<DocumentSnapshot>(
          stream: FirebaseFirestore.instance.collection('quotes').doc(widget.postId).snapshots(),
          builder: (context, snapshot) {
            final data = snapshot.data?.data() as Map<String, dynamic>? ?? {};

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: double.infinity,
                  height: 60,
                  margin: const EdgeInsets.symmetric(horizontal: 2.0, vertical: 2.0),
                  decoration: const BoxDecoration(color: Colors.transparent),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    leading: CircleAvatar(
                      radius: 20,
                      backgroundImage: widget.groupPic.isNotEmpty
                          ? NetworkImage(widget.groupPic)
                          : null,
                      backgroundColor: Colors.grey[300],
                      child: widget.groupPic.isEmpty
                          ? const Icon(Icons.group, size: 24, color: Colors.black54)
                          : null,
                    ),
                    title: Row(
                      children: [
                        CircleAvatar(
                          radius: 8,
                          backgroundColor: Colors.green.shade100,
                          child: Icon(
                            _getGroupTypeIcon(),
                            size: 10,
                            color: Colors.green.shade800,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: GestureDetector(
                            onTap: () {
                              if (widget.groupId.isNotEmpty) {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => GroupProfileScreen(groupId: widget.groupId),
                                  ),
                                );
                              }
                            },
                            child: Text(
                              widget.groupName,
                              style: TextStyle(fontSize: 16.0, color: textColor, fontWeight: FontWeight.bold),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ),
                    subtitle: Text(
                      widget.groupCategory,
                      style: TextStyle(fontSize: 11.0, color: textColor.withOpacity(0.7)),
                    ),
                    trailing: isGroupAdmin
                        ? IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                            onPressed: _handleDelete,
                          )
                        : (widget.isMember
                            ? const Icon(Icons.check_circle, color: Colors.green)
                            : TextButton(
                                onPressed: _handleJoinGroup,
                                child: const Text(
                                  "Join",
                                  style: TextStyle(
                                    fontSize: 14.0,
                                    fontStyle: FontStyle.italic,
                                    color: Colors.green,
                                  ),
                                ),
                              )),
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
                    color: isDark ? Colors.black : Colors.white,
                    alignment: Alignment.center,
                    child: Text(
                      '“${widget.quote}”',
                      style: TextStyle(fontSize: 22, fontStyle: FontStyle.italic, fontWeight: FontWeight.w500, color: ThemeProvider.peach),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),

                _buildActionIcons(context, data),
                const SizedBox(height: 10),
              ],
            );
          }
        );
      }
    );
  }
}
