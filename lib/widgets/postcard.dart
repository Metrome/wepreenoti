import 'package:cached_network_image/cached_network_image.dart';
import 'package:chewie/chewie.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:wepree_beta_3/services/PostService.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wepree_beta_3/services/groupservice.dart';
import 'package:wepree_beta_3/widgets/commentwidget.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/helper/helperfunctions.dart';
import 'package:wepree_beta_3/screens/groupprofilescreen.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
import 'package:wepree_beta_3/widgets/postfullscreen.dart';

class PostCard extends StatefulWidget {
  final DocumentSnapshot post;
  final PostService postService;
  final String collection;
  final bool isMember;
  final List<QueryDocumentSnapshot>? allPosts;
  final int? initialIndex;

// Set false when displaying a temporary preview document.
  final bool enableInteractions;

  const PostCard({
    super.key,
    required this.post,
    required this.postService,
    required this.collection,
    this.isMember = false,
    this.allPosts,
    this.initialIndex,
    this.enableInteractions = true,
  });

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  late PageController _pageController;

  ChewieController? _chewieController;
  VideoPlayerController? _videoPlayerController;

  final currentUser = FirebaseAuth.instance.currentUser;

  bool isBookmarked = false;
  bool _hasJoinedGroup = false;
  bool _joinRequestSent = false;
  bool _isJoiningGroup = false;

  @override
  void initState() {
    super.initState();
    _hasJoinedGroup = widget.isMember;
    _pageController = PageController();
    _loadBookmarkState();
  }

  @override
  void didUpdateWidget(covariant PostCard oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.post.id != widget.post.id ||
        oldWidget.collection != widget.collection) {
      _hasJoinedGroup = widget.isMember;
      _joinRequestSent = false;
      _isJoiningGroup = false;
      isBookmarked = false;
      _loadBookmarkState();
    } else if (oldWidget.isMember != widget.isMember) {
      _hasJoinedGroup = widget.isMember;
      if (widget.isMember) _joinRequestSent = false;
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    _chewieController?.dispose();
    _videoPlayerController?.dispose();
    super.dispose();
  }

// ------------------------------------------------------------
// BOOKMARKS
// ------------------------------------------------------------

  Future<void> _loadBookmarkState() async {
    if (!widget.enableInteractions) return;

    final prefs = await SharedPreferences.getInstance();
    final bookmarks = prefs.getStringList('bookmarkedPosts') ?? [];

    if (mounted) {
      setState(() {
        isBookmarked = bookmarks.contains(widget.post.id);
      });
    }
  }

  Future<void> _handleBookmark(BuildContext context) async {
    if (!widget.enableInteractions) return;

    final prefs = await SharedPreferences.getInstance();
    final bookmarks = prefs.getStringList('bookmarkedPosts') ?? [];

    setState(() {
      if (isBookmarked) {
        bookmarks.remove(widget.post.id);
        isBookmarked = false;
      } else {
        bookmarks.add(widget.post.id);
        isBookmarked = true;
      }
    });

    await prefs.setStringList('bookmarkedPosts', bookmarks);

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isBookmarked ? 'Post saved' : 'Removed from saved',
        ),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    );
  }

// ------------------------------------------------------------
// DELETE
// ------------------------------------------------------------

  Future<void> _handleDelete() async {
    if (!widget.enableInteractions) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;

        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF181818) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: const Text('Delete Post'),
          content: const Text(
            'Are you sure you want to delete this post?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text(
                'Delete',
                style: TextStyle(
                  color: Colors.redAccent,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirm != true) return;

    try {
      await widget.postService.deletePost(
        widget.collection,
        widget.post.id,
      );

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Post deleted'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString()),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

// ------------------------------------------------------------
// GROUP
// ------------------------------------------------------------

  Future<void> _handleJoinGroup(String groupId) async {
    if (!widget.enableInteractions) return;

    if (currentUser == null ||
        groupId.isEmpty ||
        _isJoiningGroup ||
        _hasJoinedGroup ||
        _joinRequestSent) {
      if (currentUser == null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please sign in to join this group.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    setState(() => _isJoiningGroup = true);

    try {
      await GroupService().joinGroup(groupId);

      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(currentUser!.uid)
          .get();

      final userGroups = List<String>.from(
        userDoc.data()?['groups'] ?? const <String>[],
      );

      final groupDoc = await FirebaseFirestore.instance
          .collection('groups')
          .doc(groupId)
          .get();

      final type =
      (groupDoc.data()?['type'] ?? 'public').toString().toLowerCase();

      if (!mounted) return;

      setState(() {
        _hasJoinedGroup = type == 'public' || userGroups.contains(groupId);
        _joinRequestSent = type != 'public' && !_hasJoinedGroup;
      });

      if (type != 'public') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Join request sent to admin'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;

      if (e.toString().contains('Group limit reached')) {
        _showLimitReachedDialog();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isJoiningGroup = false);
      }
    }
  }

  Future<void> _openPostAuthorProfile(
      Map<String, dynamic> postData,
      String handle,
      ) async {
    if (!widget.enableInteractions || handle.trim().isEmpty ||
        handle == 'Guest') return;

    // Prefer the author's UID stored on the post, not the signed-in user's UID.
    String authorId = '';
    for (final field in [
      'userId', 'authorId', 'authorUid', 'uid', 'postedBy', 'createdBy'
    ]) {
      final value = postData[field];
      if (value is String && value.trim().isNotEmpty) {
        authorId = value.trim();
        break;
      }
    }

    try {
      if (authorId.isEmpty) {
        final cleanHandle = handle.trim().replaceFirst(RegExp(r'^@'), '');
        final users = await FirebaseFirestore.instance
            .collection('users')
            .where('handle', isEqualTo: cleanHandle)
            .limit(1)
            .get();
        if (users.docs.isNotEmpty) authorId = users.docs.first.id;
      }

      if (!mounted) return;
      if (authorId.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('User profile could not be found.')),
        );
        return;
      }

      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ProfileScreen(userId: authorId),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to open this profile.')),
      );
    }
  }

  void _showLimitReachedDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
        ),
        title: const Text('Limit Reached'),
        content: const Text(
          'This group has reached the limit of the amount of persons allowed in the group.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

// ------------------------------------------------------------
// GROUP TYPE
// ------------------------------------------------------------

  IconData _getGroupTypeIcon(String? type) {
    switch (type?.toLowerCase()) {
      case 'public':
        return Icons.public_rounded;
      case 'private':
        return Icons.lock_rounded;
      case 'anonymous':
        return Icons.visibility_off_rounded;
      default:
        return Icons.groups_rounded;
    }
  }

// ------------------------------------------------------------
// SHARE
// ------------------------------------------------------------

  Future<void> _handleShare(BuildContext context) async {
    final data = widget.post.data() as Map<String, dynamic>;

    final text = data['text']?.toString().trim() ?? '';
    final description = data['description']?.toString().trim() ?? '';

    final userHandle = data['userHandle'] ?? data['user'] ?? 'Guest';

    final mediaUrls = <String>[
      ...List<String>.from(data['mediaUrls'] ?? []),
    ];

    if (data['imageUrl'] != null && mediaUrls.isEmpty) {
      mediaUrls.add(data['imageUrl'].toString());
    }

    if (data['videoUrl'] != null && mediaUrls.isEmpty) {
      mediaUrls.add(data['videoUrl'].toString());
    }

    final StringBuffer shareText = StringBuffer();

    if (userHandle != 'Guest' && userHandle.toString().isNotEmpty) {
      shareText.write('@$userHandle');
    }

    if (text.isNotEmpty) {
      if (shareText.isNotEmpty) shareText.write('\n\n');
      shareText.write(text);
    }

    if (description.isNotEmpty && description != text) {
      if (shareText.isNotEmpty) shareText.write('\n\n');
      shareText.write(description);
    }

    if (mediaUrls.isNotEmpty) {
      if (shareText.isNotEmpty) shareText.write('\n\n');
      shareText.write(mediaUrls.join('\n'));
    }

    if (shareText.isEmpty) {
      shareText.write('Check out this post on Wepree.');
    }

    try {
      await Share.share(
        shareText.toString(),
        subject: 'A post from Wepree',
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to share post: $e'),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      );
    }
  }

  Widget _shareTile({
    required IconData icon,
    required String title,
    required Color textColor,
    bool flipIcon = false,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: textColor.withOpacity(0.05),
        borderRadius: BorderRadius.circular(16),
      ),
      child: ListTile(
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: textColor.withOpacity(0.08),
            shape: BoxShape.circle,
          ),
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.rotationY(flipIcon ? 3.14159 : 0),
            child: Icon(icon, color: textColor),
          ),
        ),
        title: Text(
          title,
          style: TextStyle(
            color: textColor,
            fontWeight: FontWeight.w600,
          ),
        ),
        trailing: Icon(
          Icons.chevron_right_rounded,
          color: textColor.withOpacity(0.35),
        ),
        onTap: () {},
      ),
    );
  }

// ------------------------------------------------------------
// MEDIA
// ------------------------------------------------------------

  bool _isVideo(String url) {
    final lower = url.toLowerCase();

    return lower.contains('.mp4') ||
        lower.contains('.mov') ||
        lower.contains('.m4v') ||
        lower.contains('.webm');
  }

  void _openFullscreen() {
    HelperFunctions.addToHistory(
      widget.post.id,
      widget.collection,
    );

    if (widget.allPosts == null) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PostFullScreen(
          type: PostType.image,
          initialIndex: widget.initialIndex ?? 0,
          posts: widget.allPosts!,
          collectionPath: widget.collection,
        ),
      ),
    );
  }

// ------------------------------------------------------------
// BUILD
// ------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final backgroundColor = isDark ? const Color(0xFF171717) : Colors.white;

    final textColor = isDark ? Colors.white : const Color(0xFF171717);

    final secondaryTextColor = isDark ? Colors.white60 : Colors.black54;

    const peach = ThemeProvider.peach;

    final data = widget.post.data() as Map<String, dynamic>;

    final String groupType = data['type'] ?? 'public';

    final bool isAnonymousGroup = groupType == 'anonymous';

    final String groupName = isAnonymousGroup
        ? 'Anonymous Group'
        : (data['groupName'] ?? 'No Group');

    final String groupPic = isAnonymousGroup ? '' : (data['groupPic'] ?? '');

    final String groupCategory =
        data['groupCategory'] ?? data['groupType'] ?? 'General';

    final String groupId = data['groupId'] ?? '';

    final List<String> mediaUrls = List<String>.from(data['mediaUrls'] ?? []);

    if (data['imageUrl'] != null && mediaUrls.isEmpty) {
      mediaUrls.add(data['imageUrl'].toString());
    }

    if (data['videoUrl'] != null && mediaUrls.isEmpty) {
      mediaUrls.add(data['videoUrl'].toString());
    }

    final String userHandle = data['userHandle'] ?? data['user'] ?? 'Guest';

    final timestamp =
        (data['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now();

// A preview uses a fake document. Do not query likes for it.
    final bool isLiked = widget.enableInteractions &&
        widget.postService.isLikedByCurrentUser(widget.post);

    final int likeCount = widget.enableInteractions
        ? widget.postService.getLikeCount(widget.post)
        : 0;

    return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      key: ValueKey<String>('group-admin-$groupId'),
      future: groupId.isNotEmpty
          ? FirebaseFirestore.instance.collection('groups').doc(groupId).get()
          : null,
      builder: (context, groupSnap) {
        final groupData = groupSnap.connectionState == ConnectionState.done &&
            !groupSnap.hasError &&
            groupSnap.data?.exists == true
            ? groupSnap.data!.data()
            : null;

        // Use the group's current handle in the post header instead of the
        // author's handle. Personal posts still show the author's handle.
        final groupHandle = (groupData?['groupHandle'] ??
            groupData?['handle'] ??
            data['groupHandle'] ??
            data['handle'] ??
            '')
            .toString()
            .trim()
            .replaceFirst(RegExp(r'^@+'), '');
        final headerHandle = groupId.isNotEmpty ? groupHandle : userHandle;

        // Prefer the current group's privacy setting over the saved post value.
        // Posts may contain an outdated 'type' after a group changes privacy.
        final currentGroupType = (groupData?['type'] ??
            groupData?['groupType'] ??
            data['groupType'] ??
            data['type'] ??
            'public')
            .toString()
            .toLowerCase()
            .trim();
        final groupPrivacyIcon = groupId.isEmpty
            ? Icons.groups_rounded
            : _getGroupTypeIcon(currentGroupType);

        final adminId = groupData?['adminId'] ?? groupData?['admin'];

        final bool isGroupAdmin = widget.enableInteractions &&
            currentUser != null &&
            adminId is String &&
            adminId.isNotEmpty &&
            currentUser!.uid == adminId;

        return Container(
          margin: const EdgeInsets.fromLTRB(10, 7, 10, 7),
          decoration: BoxDecoration(
            color: backgroundColor,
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
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
// POST HEADER
              Padding(
                padding: const EdgeInsets.fromLTRB(15, 14, 10, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    GestureDetector(
                      onTap: !widget.enableInteractions || groupId.isEmpty
                          ? null
                          : () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => GroupProfileScreen(
                              groupId: groupId,
                            ),
                          ),
                        );
                      },
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: groupPic.isEmpty
                              ? const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              ThemeProvider.peach,
                              Color(0xFFE7A889),
                            ],
                          )
                              : null,
                        ),
                        child: ClipOval(
                          child: groupPic.isNotEmpty
                              ? CachedNetworkImage(
                            imageUrl: groupPic,
                            fit: BoxFit.cover,
                            placeholder: (context, url) => Icon(
                              groupPrivacyIcon,
                              color: Colors.white,
                            ),
                            errorWidget: (context, url, error) =>
                                Icon(
                                  groupPrivacyIcon,
                                  color: Colors.white,
                                ),
                          )
                              : Icon(
                            groupPrivacyIcon,
                            color: Colors.white,
                            size: 24,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Container(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: GestureDetector(
                                    onTap: !widget.enableInteractions || groupId.isEmpty
                                        ? null
                                        : () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => GroupProfileScreen(groupId: groupId),
                                      ),
                                    ),
                                    child: Text(
                                      groupName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: textColor,
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.2,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Icon(
                                  _getGroupTypeIcon(currentGroupType),
                                  size: 14,
                                  color: peach,
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),

                            Row(
                              children: [
                                Text(
                                  groupCategory,
                                  style: const TextStyle(
                                    color: peach,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),

                                if ((groupId.isNotEmpty && groupHandle.isNotEmpty) ||
                                    (groupId.isEmpty &&
                                        data['showHandle'] != false &&
                                        headerHandle != 'Guest' &&
                                        headerHandle.toString().trim().isNotEmpty)) ...[
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 5),
                                    child: Text('•', style: TextStyle(color: secondaryTextColor)),
                                  ),
                                  Flexible(
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: !widget.enableInteractions
                                          ? null
                                          : groupId.isNotEmpty
                                          ? () => Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => GroupProfileScreen(groupId: groupId),
                                        ),
                                      )
                                          : () => _openPostAuthorProfile(data, userHandle),
                                      child: Text(
                                        '@${headerHandle.toString().replaceFirst(RegExp(r'^@+'), '')}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.blue,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _formatDate(timestamp),
                              style: TextStyle(
                                color: secondaryTextColor.withOpacity(0.75),
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),

// RIGHT SIDE ACTION
                    if (widget.enableInteractions)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_hasJoinedGroup)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 13,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.transparent,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: peach,
                                  width: 1.2,
                                ),
                              ),
                              child: Text(
                                'Joined',
                                style: TextStyle(
                                  color: peach,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            )
                          else if (!isGroupAdmin)
                            GestureDetector(
                              onTap: _isJoiningGroup || _joinRequestSent
                                  ? null
                                  : () => _handleJoinGroup(groupId),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 13,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.transparent,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: peach,
                                    width: 1.2,
                                  ),
                                ),
                                child: _isJoiningGroup
                                    ? SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: peach,
                                  ),
                                )
                                    : Text(
                                  _joinRequestSent ? 'Requested' : 'Join',
                                  style: TextStyle(
                                    color: peach,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                          if (isGroupAdmin) ...[
                            const SizedBox(width: 6),
                            _headerIconButton(
                              icon: Icons.delete_outline_rounded,
                              color: Colors.redAccent,
                              onPressed: _handleDelete,
                            ),
                          ],
                        ],
                      ),
                  ],
                ),
              ),

// MEDIA
              if (mediaUrls.isNotEmpty)
                GestureDetector(
                  onTap: _openFullscreen,
                  child: SizedBox(
                    height: 370,
                    width: double.infinity,
                    child: PageView.builder(
                      controller: _pageController,
                      itemCount: mediaUrls.length,
                      itemBuilder: (context, index) {
                        final url = mediaUrls[index];

                        if (_isVideo(url)) {
                          return _buildVideo(url);
                        }

                        return CachedNetworkImage(
                          imageUrl: url,
                          fit: BoxFit.cover,
                          placeholder: (context, url) => Container(
                            color: isDark
                                ? const Color(0xFF222222)
                                : const Color(0xFFF2F2F2),
                            child: const Center(
                              child: CircularProgressIndicator(
                                color: ThemeProvider.peach,
                                strokeWidth: 2.2,
                              ),
                            ),
                          ),
                          errorWidget: (context, url, error) => Container(
                            color: isDark
                                ? const Color(0xFF222222)
                                : const Color(0xFFF2F2F2),
                            child: Icon(
                              Icons.broken_image_outlined,
                              size: 42,
                              color: secondaryTextColor,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),

              if (mediaUrls.length > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 9),
                  child: Center(
                    child: _PageIndicator(
                      controller: _pageController,
                      count: mediaUrls.length,
                      activeColor: peach,
                      inactiveColor: secondaryTextColor.withOpacity(0.25),
                    ),
                  ),
                ),

// TEXT / CAPTION
              if (data['text'] != null &&
                  data['text'].toString().trim().isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    mediaUrls.isEmpty ? 4 : 10,
                    16,
                    4,
                  ),
                  child: _buildText(
                    data['text'].toString(),
                    userHandle,
                    data['showHandle'] == true,
                    groupType,
                    textColor,
                    data,
                  ),
                ),

// DESCRIPTION
              if (data['description'] != null &&
                  data['description'].toString().trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                  child: _buildText(
                    data['description'].toString(),
                    userHandle,
                    data['showHandle'] == true,
                    groupType,
                    isDark ? Colors.white70 : Colors.black87,
                    data,
                  ),
                ),

// ACTION BAR
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                child: Row(
                  children: [
// LIKE
                    _ActionButton(
                      icon: 'assets/1129059.png',
                      imageIcon: true,
                      isActive: isLiked,
                      color: isLiked ? Colors.red : textColor,
                      count: likeCount,
                      onTap: !widget.enableInteractions
                          ? null
                          : () async {
                        await widget.postService.toggleLike(
                          widget.collection,
                          widget.post.id,
                        );

                        if (mounted) {
                          setState(() {});
                        }
                      },
                    ),
                    const SizedBox(width: 5),

// COMMENTS
                    if (widget.enableInteractions)
                      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                        stream: FirebaseFirestore.instance
                            .collection(widget.collection)
                            .doc(widget.post.id)
                            .collection('comments')
                            .snapshots(),
                        builder: (context, commentsSnap) {
                          final storedValue = data['commentCount'] ??
                              data['commentsCount'] ??
                              0;

                          final storedCommentCount =
                          storedValue is num ? storedValue.toInt() : 0;

                          final liveCommentCount =
                              commentsSnap.data?.docs.length ?? 0;

                          final commentCount =
                          liveCommentCount > storedCommentCount
                              ? liveCommentCount
                              : storedCommentCount;

                          return _ActionButton(
                            icon: Icons.chat_bubble_outline_rounded,
                            color: textColor,
                            count: commentCount,
                            onTap: () {
                              showModalBottomSheet(
                                context: context,
                                isScrollControlled: true,
                                backgroundColor: Colors.transparent,
                                builder: (context) {
                                  return DraggableScrollableSheet(
                                    expand: false,
                                    initialChildSize: 0.7,
                                    minChildSize: 0.4,
                                    maxChildSize: 0.95,
                                    builder: (_, controller) {
                                      return CommentSection(
                                        postId: widget.post.id,
                                        collectionPath: widget.collection,
                                        scrollController: controller,
                                      );
                                    },
                                  );
                                },
                              );
                            },
                          );
                        },
                      )
                    else
                      _ActionButton(
                        icon: Icons.chat_bubble_outline_rounded,
                        color: secondaryTextColor,
                        count: 0,
                        onTap: null,
                      ),

                    const SizedBox(width: 5),

// SHARE
                    _ActionButton(
                      icon: Icons.reply_rounded,
                      flipIcon: true,
                      color: textColor,
                      onTap: () => _handleShare(context),
                    ),

                    const Spacer(),

// SAVE
                    _ActionButton(
                      icon: isBookmarked
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      color: isBookmarked ? peach : textColor,
                      onTap: widget.enableInteractions
                          ? () => _handleBookmark(context)
                          : null,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

// ------------------------------------------------------------
// TEXT BUILDER
// ------------------------------------------------------------

  Widget _buildText(
      String text,
      String userHandle,
      bool showHandle,
      String groupType,
      Color textColor,
      Map<String, dynamic> postData,
      ) {
    return RichText(
      text: TextSpan(
        style: TextStyle(
          fontSize: 14.5,
          height: 1.45,
          color: textColor,
        ),
        children: [
          TextSpan(text: text),
          if (showHandle && userHandle != 'Guest' && groupType != 'anonymous') ...[
            const TextSpan(text: ' -'),
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.enableInteractions
                    ? () => _openPostAuthorProfile(postData, userHandle)
                    : null,
                child: Text(
                  '@$userHandle',
                  style: const TextStyle(
                    color: Colors.blue,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

// ------------------------------------------------------------
// VIDEO
// ------------------------------------------------------------

  Widget _buildVideo(String url) {
    _videoPlayerController ??= VideoPlayerController.networkUrl(
      Uri.parse(url),
    );

    _chewieController ??= ChewieController(
      videoPlayerController: _videoPlayerController!,
      autoPlay: false,
      looping: false,
      aspectRatio: 16 / 9,
      showControls: true,
      allowFullScreen: true,
      errorBuilder: (context, errorMessage) {
        return const Center(
          child: Icon(
            Icons.error_outline_rounded,
            color: Colors.white,
            size: 40,
          ),
        );
      },
    );

    return Chewie(controller: _chewieController!);
  }

// ------------------------------------------------------------
// HEADER BUTTON
// ------------------------------------------------------------

  Widget _headerIconButton({
    required IconData icon,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onPressed,
        child: SizedBox(
          width: 38,
          height: 38,
          child: Icon(
            icon,
            color: color,
            size: 21,
          ),
        ),
      ),
    );
  }

// ------------------------------------------------------------
// DATE
// ------------------------------------------------------------

  String _formatDate(DateTime date) {
    final now = DateTime.now();
    final difference = now.difference(date);

    if (difference.inMinutes < 1) {
      return 'Just now';
    }

    if (difference.inMinutes < 60) {
      return '${difference.inMinutes}m ago';
    }

    if (difference.inHours < 24) {
      return '${difference.inHours}h ago';
    }

    if (difference.inDays < 7) {
      return '${difference.inDays}d ago';
    }

    return '${date.day}/${date.month}/${date.year}';
  }
}

// ================================================================
// ACTION BUTTON
// ================================================================

class _ActionButton extends StatelessWidget {
  final dynamic icon;
  final bool imageIcon;
  final bool isActive;
  final bool flipIcon;
  final Color color;
  final int? count;
  final VoidCallback? onTap;

  const _ActionButton({
    required this.icon,
    required this.color,
    required this.onTap,
    this.imageIcon = false,
    this.isActive = false,
    this.flipIcon = false,
    this.count,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 5,
            vertical: 5,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 34,
                height: 34,
                child: imageIcon
                    ? Image.asset(
                  icon as String,
                  color: color,
                )
                    : Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.rotationY(
                    flipIcon ? 3.14159 : 0,
                  ),
                  child: Icon(
                    icon as IconData,
                    color: color,
                    size: 25,
                  ),
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 2),
                Text(
                  '$count',
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ================================================================
// PAGE INDICATOR
// ================================================================

class _PageIndicator extends StatefulWidget {
  final PageController controller;
  final int count;
  final Color activeColor;
  final Color inactiveColor;

  const _PageIndicator({
    required this.controller,
    required this.count,
    required this.activeColor,
    required this.inactiveColor,
  });

  @override
  State<_PageIndicator> createState() => _PageIndicatorState();
}

class _PageIndicatorState extends State<_PageIndicator> {
  int currentPage = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_pageChanged);
  }

  void _pageChanged() {
    final page =
    widget.controller.hasClients ? widget.controller.page?.round() ?? 0 : 0;

    if (page != currentPage && mounted) {
      setState(() {
        currentPage = page;
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_pageChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(
        widget.count,
            (index) {
          final active = index == currentPage;

          return AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            margin: const EdgeInsets.symmetric(horizontal: 2.5),
            width: active ? 16 : 6,
            height: 6,
            decoration: BoxDecoration(
              color: active ? widget.activeColor : widget.inactiveColor,
              borderRadius: BorderRadius.circular(10),
            ),
          );
        },
      ),
    );
  }
}
