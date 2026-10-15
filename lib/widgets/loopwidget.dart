import 'package:chewie/chewie.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:wepree_beta_3/helper/helperfunctions.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/groupprofilescreen.dart';
import 'package:wepree_beta_3/services/PostService.dart';
import 'package:wepree_beta_3/services/groupservice.dart';
import 'package:wepree_beta_3/widgets/commentwidget.dart';
import 'package:wepree_beta_3/widgets/postfullscreen.dart';

class LoopWidget extends StatefulWidget {
  const LoopWidget({super.key, required this.title});
  final String title;

  @override
  State<LoopWidget> createState() => _LoopWidgetState();
}

class _LoopWidgetState extends State<LoopWidget> {
  final PageController _pageController = PageController();

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
              .collection('loops')
              .orderBy('timestamp', descending: true)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator(color: Colors.green));
            }
            if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
              return const Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.loop, size: 90, color: Colors.grey),
                    SizedBox(height: 24),
                    Text("No Loops yet", style: TextStyle(fontSize: 20)),
                    Text("Share your first loop!", style: TextStyle(color: Colors.grey)),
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

                final title = data['title'] ?? 'Loop';
                final videoUrl = data['videoUrl'] ?? '';
                final user = data['user'] ?? 'Someone';
                final timestamp = (data['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now();

                // Group fields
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

                if (videoUrl.isEmpty) {
                  return _buildUploadingCard(title, user);
                }

                return LoopPostCard(
                  postId: postId,
                  title: title,
                  videoUrl: videoUrl,
                  user: user,
                  timestamp: timestamp,
                  groupName: displayGroupName,
                  groupPic: displayGroupPic,
                  groupCategory: groupCategory,
                  groupType: groupType,
                  userHandle: userHandle,
                  showHandle: showHandle,
                  ownerId: ownerId,
                  ownerEmail: ownerEmail,
                  groupId: groupId,
                  isMember: isMember,
                  allLoops: docs,
                  initialIndex: index,
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildUploadingCard(String title, String user) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: ListTile(
        leading: const CircularProgressIndicator(color: Colors.green),
        title: Text(title),
        subtitle: Text("Looped by $user • Uploading..."),
      ),
    );
  }
}

class LoopPostCard extends StatefulWidget {
  final String postId, title, videoUrl, user;
  final DateTime timestamp;
  final String groupName, groupPic, groupCategory, groupType, userHandle;
  final bool showHandle;
  final String ownerId;
  final String ownerEmail;
  final String groupId;
  final bool isMember;
  final List<QueryDocumentSnapshot>? allLoops;
  final int? initialIndex;

  const LoopPostCard({
    super.key,
    required this.postId,
    required this.title,
    required this.videoUrl,
    required this.user,
    required this.timestamp,
    required this.groupName,
    required this.groupPic,
    required this.groupCategory,
    required this.groupType,
    required this.userHandle,
    required this.showHandle,
    this.ownerId = '',
    this.ownerEmail = '',
    this.groupId = '',
    this.isMember = false,
    this.allLoops,
    this.initialIndex,
  });

  @override
  State<LoopPostCard> createState() => _LoopPostCardState();
}

class _LoopPostCardState extends State<LoopPostCard> {
  late VideoPlayerController _videoController;
  ChewieController? _chewieController;
  final currentUser = FirebaseAuth.instance.currentUser;
  bool isBookmarked = false;

  @override
  void initState() {
    super.initState();
    _loadBookmark();
    _initVideo();
  }

  void _initVideo() {
    _videoController = VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl));
    _videoController.initialize().then((_) {
      _videoController.setLooping(true);
      _videoController.setVolume(1.0);
      _chewieController = ChewieController(
        videoPlayerController: _videoController,
        autoPlay: false,
        looping: true,
        allowMuting: true,
        showControls: true,
        materialProgressColors: ChewieProgressColors(
          playedColor: Colors.green,
          handleColor: Colors.green,
        ),
      );
      setState(() {});
    });
  }

  @override
  void dispose() {
    _videoController.dispose();
    _chewieController?.dispose();
    super.dispose();
  }

  Future<void> _loadBookmark() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('bookmarkedPosts') ?? [];
    if (mounted) {
      setState(() => isBookmarked = list.contains(widget.postId));
    }
  }

  Future<void> _toggleBookmark() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('bookmarkedPosts') ?? [];
    setState(() {
      isBookmarked = !isBookmarked;
      isBookmarked ? list.add(widget.postId) : list.remove(widget.postId);
      prefs.setStringList('bookmarkedPosts', list);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isBookmarked ? "Loop saved" : "Removed from saved"),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _handleLike(List<dynamic> likes) {
    PostService().toggleLike('loops', widget.postId);
  }

  void _handleDelete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Delete Loop"),
        content: const Text("Are you sure you want to delete this loop?"),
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
        await PostService().deletePost('loops', widget.postId);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Loop deleted")));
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
    const peach = ThemeProvider.peach;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? ThemeProvider.peach : Colors.black;
    final likes = data['likes'] as List<dynamic>? ?? [];
    final commentCount = data['commentCount'] ?? 0;
    final isLiked = currentUser != null && likes.contains(currentUser!.uid);

    final textStyle = TextStyle(color: textColor);

    return Container(
      width: double.infinity,
      color: Colors.transparent,
      padding: const EdgeInsets.symmetric(vertical: 8),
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
                      style: textStyle.copyWith(fontWeight: FontWeight.bold),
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
                          collectionPath: 'loops',
                          scrollController: controller,
                        ),
                      );
                    },
                  );
                },
                child: Icon(Icons.comment_outlined, size: 30, color: peach),
              ),
              const SizedBox(width: 5),
              Text(
                "$commentCount",
                style: textStyle.copyWith(color: peach, fontWeight: FontWeight.bold),
              ),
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
                    style: textStyle,
                    children: [
                      // FIXED: Show handle if available and requested, unless it's an anonymous group
                      if (widget.groupType != 'anonymous' && widget.showHandle && widget.userHandle.isNotEmpty && widget.userHandle != 'Anonymous')
                        TextSpan(
                          text: '@${widget.userHandle}: ',
                          style: textStyle.copyWith(color: peach, fontWeight: FontWeight.bold),
                        ),
                      TextSpan(text: widget.title),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Text(
              "Posted on ${widget.timestamp.day}/${widget.timestamp.month}",
              style: textStyle.copyWith(fontSize: 12, color: peach),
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
          stream: FirebaseFirestore.instance.collection('loops').doc(widget.postId).snapshots(),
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
                
                // Video Player with Overlays
                SizedBox(
                  height: MediaQuery.of(context).size.height * 0.55,
                  width: double.infinity,
                  child: _chewieController != null && _chewieController!.videoPlayerController.value.isInitialized
                    ? AspectRatio(
                        aspectRatio: _videoController.value.aspectRatio,
                        child: InkWell(
                        onTap: () {
                          HelperFunctions.addToHistory(widget.postId, 'loops');
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => PostFullScreen(
                                type: PostType.loop,
                                initialIndex: widget.initialIndex ?? 0,
                                posts: widget.allLoops,
                                collectionPath: 'loops',
                              ),
                            ),
                          );
                        },
                        child: Chewie(controller: _chewieController!),
                      )
                      )
                    : Container(
                        color: Colors.black12,
                        child: const Center(child: CircularProgressIndicator(color: Colors.green)),
                      ),
                ),
                _buildActionIcons(context, data),
                const SizedBox(height: 10),
              ],
            );
          },
        );
      },
    );
  }
}
