import 'dart:io';
import 'dart:typed_data';
import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_player/video_player.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/groupservice.dart';
import 'package:wepree_beta_3/services/group_posting_policy.dart';
import 'package:wepree_beta_3/services/cloudflare_media_service.dart';
import 'grouplist.dart';
import 'loop_trim_screen.dart';
import 'groupchat.dart';

class GroupAddPost extends StatefulWidget {
  final String postType;
  final String? postId;
  final String? targetGroupId;
  final Map<String, dynamic>? existingData;

  const GroupAddPost({
    super.key,
    required this.postType,
    this.postId,
    this.targetGroupId,
    this.existingData,
  });

  @override
  State<GroupAddPost> createState() => _GroupAddPostState();
}

class _GroupAddPostState extends State<GroupAddPost> {
  final TextEditingController _descriptionController = TextEditingController();

  final TextEditingController _titleController = TextEditingController();

  final TextEditingController _quoteController = TextEditingController();

  File? _mediaFile;
  LoopTrimResult? _ownedLoop;
  File? _loopSource;
  bool _editingLoop = false;

// Keep the preview player alive so tapping the video can play/pause it.
  VideoPlayerController? _loopPreviewController;
  bool _loopPreviewLoading = false;
  String? _loopPreviewError;
  int _loopPreviewRequest = 0;

  String _existingMediaUrl = '';

  bool _isLoading = false;
  bool _showHandle = false;

  double _timerSeconds = 60;

  @override
  void initState() {
    super.initState();

    if (widget.existingData != null) {
      _showHandle = widget.existingData!['showHandle'] ?? true;

      if (widget.postType == 'Posts') {
        _descriptionController.text = widget.existingData!['description'] ?? '';

        _existingMediaUrl = widget.existingData!['imageUrl'] ?? '';
      } else if (widget.postType == 'Loops') {
        _titleController.text = widget.existingData!['title'] ?? '';

        _existingMediaUrl = widget.existingData!['videoUrl'] ?? '';
        if (_existingMediaUrl.isNotEmpty) {
          _loadLoopPreview(url: _existingMediaUrl);
        }
      } else if (widget.postType == 'Quotes') {
        _titleController.text = widget.existingData!['title'] ?? '';

        _quoteController.text = widget.existingData!['text'] ?? '';
      }
    }
  }

// Trigger the device's own photos permission prompt (not an app dialog).
// On Android 14+/iOS 14+ the OS can offer full or selected-media access.
  Future<void> _chooseGalleryAccess({required bool isVideo}) async {
    try {
// Use the same permission options for both calls (photo_manager 3.x).
      const requestOption = PermissionRequestOption();
      final before = await PhotoManager.getPermissionState(
        requestOption: requestOption,
      );
      final permission = await PhotoManager.requestPermissionExtend(
        requestOption: requestOption,
      );
      if (!mounted) return;

      if (permission == PermissionState.limited) {
// On a subsequent visit, reopen the OS's selected-media manager so
// the viewer can add/remove photos or videos permitted for the app.
        if (before == PermissionState.limited) {
          await PhotoManager.presentLimited(
            type: isVideo ? RequestType.video : RequestType.image,
          );
          if (!mounted) return;
        }
        await _selectFromGrantedLibrary(isVideo: isVideo);
        return;
      }

      if (permission == PermissionState.authorized) {
// Full access: the native media picker can show the full gallery.
        if (isVideo) {
          await _pickVideo(ImageSource.gallery);
        } else {
          await _pickImage(ImageSource.gallery);
        }
        return;
      }

// The system picker permits per-item selection without broad access.
// Respect a denial; do not automatically show the system prompt again.
      if (permission == PermissionState.denied ||
          permission == PermissionState.restricted) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Gallery access is off. You can change it in Settings.'),
            action: SnackBarAction(
              label: 'Settings',
              onPressed: () => PhotoManager.openSetting(),
            ),
          ),
        );
      }
    } catch (error) {
      debugPrint('Native gallery permission request failed: $error');
      if (mounted) _showError('Could not open gallery. Please try again.');
    }
  }

// Limited access is enforced by querying photo_manager's authorized assets.
// This only shows the photos/videos the OS granted to Wepree.
  Future<void> _selectFromGrantedLibrary({required bool isVideo}) async {
    try {
      final albums = await PhotoManager.getAssetPathList(
        type: isVideo ? RequestType.video : RequestType.image,
        onlyAll: true,
      );
      if (!mounted) return;
      final items = albums.isEmpty
          ? <AssetEntity>[]
          : await albums.first.getAssetListPaged(page: 0, size: 500);
      if (!mounted) return;

      final selected = await showModalBottomSheet<AssetEntity>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        builder: (sheetContext) => SafeArea(
          child: FractionallySizedBox(
            heightFactor: 0.78,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          isVideo ? 'Allowed videos' : 'Allowed photos',
                          style: Theme.of(sheetContext).textTheme.titleMedium,
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          await PhotoManager.presentLimited(
                            type: isVideo ? RequestType.video : RequestType.image,
                          );
                          if (sheetContext.mounted) Navigator.pop(sheetContext);
                          if (mounted) _selectFromGrantedLibrary(isVideo: isVideo);
                        },
                        child: const Text('Manage access'),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: items.isEmpty
                      ? const Center(child: Text('No permitted items. Tap Manage access.'))
                      : GridView.builder(
                    padding: const EdgeInsets.all(8),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 5,
                      crossAxisSpacing: 5,
                    ),
                    itemCount: items.length,
                    itemBuilder: (ctx, i) => InkWell(
                      onTap: () => Navigator.pop(sheetContext, items[i]),
                      child: FutureBuilder<Uint8List?>(
                        future: items[i].thumbnailDataWithSize(
                          const ThumbnailSize(180, 180),
                        ),
                        builder: (ctx, snapshot) => Stack(
                          fit: StackFit.expand,
                          children: [
                            if (snapshot.data != null)
                              Image.memory(snapshot.data!, fit: BoxFit.cover)
                            else
                              const ColoredBox(
                                color: Colors.black12,
                                child: Icon(Icons.image_outlined),
                              ),
                            if (isVideo)
                              const Center(
                                child: Icon(Icons.play_circle_fill,
                                    color: Colors.white, size: 30),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (selected == null || !mounted) return;
      final file = await selected.file;
      if (file == null || !mounted) {
        if (mounted) _showError('This item is no longer available.');
        return;
      }
      if (isVideo) {
        await _useSelectedVideo(file);
      } else {
        setState(() => _mediaFile = file);
      }
    } catch (error) {
      debugPrint('Limited gallery selection failed: $error');
      if (mounted) _showError('Could not load the permitted gallery items.');
    }
  }

  Future<void> _useSelectedVideo(File file) async {
    if (_editingLoop || _isLoading || !mounted) return;
    setState(() => _editingLoop = true);
    try {
      await _loopPreviewController?.pause();
      if (!mounted) return;
      final result = await Navigator.of(context).push<LoopTrimResult>(
        MaterialPageRoute(builder: (_) => LoopTrimScreen(source: file)),
      );
      if (result == null) return;
      if (!mounted) {
        await result.cleanup();
        return;
      }
      final previous = _ownedLoop;
      setState(() {
        _ownedLoop = result;
        _loopSource = file;
        _mediaFile = result.file;
      });
      await _loadLoopPreview(file: result.file);
      if (previous != null && previous.file.path != result.file.path) {
        await previous.cleanup();
      }
    } catch (e) {
      if (mounted) _showError('Unable to prepare this loop. Please try again.');
    } finally {
      if (mounted) setState(() => _editingLoop = false);
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    final picker = ImagePicker();

    final picked = await picker.pickImage(
      source: source,
      imageQuality: 90,
      requestFullMetadata: false,
    );

    if (picked != null) {
      setState(() {
        _mediaFile = File(picked.path);
      });
    }
  }

  Future<void> _loadLoopPreview({File? file, String? url}) async {
    final request = ++_loopPreviewRequest;
    final previous = _loopPreviewController;
    _loopPreviewController = null;
    if (mounted) {
      setState(() {
        _loopPreviewLoading = true;
        _loopPreviewError = null;
      });
    }
// Dispose the old player before making another to avoid decoder exhaustion.
    await previous?.dispose();
    if (!mounted || request != _loopPreviewRequest) return;

    VideoPlayerController? controller;
    try {
      if (file != null) {
        controller = VideoPlayerController.file(file);
      } else if (url != null && url.isNotEmpty) {
        controller = VideoPlayerController.networkUrl(Uri.parse(url));
      } else {
        return;
      }
      await controller.initialize();
      if (!mounted || request != _loopPreviewRequest) {
        await controller.dispose();
        return;
      }
      await controller.setLooping(true);
      await controller.pause();
      if (!mounted || request != _loopPreviewRequest) {
        await controller.dispose();
        return;
      }
      setState(() {
        _loopPreviewController = controller;
        _loopPreviewLoading = false;
      });
    } catch (e) {
      debugPrint('Loop preview initialization failed: $e');
      await controller?.dispose();
      if (mounted && request == _loopPreviewRequest) {
        setState(() {
          _loopPreviewLoading = false;
          _loopPreviewError = 'Could not play this video. Please try another format.';
        });
      }
    }
  }

  Future<void> _toggleLoopPreviewPlayback() async {
    final player = _loopPreviewController;
    if (player == null || !player.value.isInitialized) return;
    try {
      if (player.value.isPlaying) {
        await player.pause();
      } else {
        await player.play();
      }
    } catch (e) {
      debugPrint('Loop preview playback failed: $e');
      if (mounted) _showError('Unable to play this video on this device.');
    }
  }

  Future<void> _pickVideo(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickVideo(source: source);
      if (picked == null || !mounted) return;

      await _useSelectedVideo(File(picked.path));
    } catch (e) {
      debugPrint('Unable to select Loop video: $e');
      if (mounted) _showError('Unable to load that video. Try an MP4 (H.264).');
    }
  }

  Future<Map<String, String>> _uploadMediaFile(File file) async {
    if (widget.postType == 'Loops') {
      await validateLoopFile(file);
    }

    final uploader = CloudflareMediaService();
    final ownerUid = FirebaseAuth.instance.currentUser?.uid;
    String? uploadedKey;
    try {
      final uploaded = await uploader.uploadFile(file, category: 'groups');
      final rawKey = uploaded['key'];
      if (rawKey is String && rawKey.trim().isNotEmpty) {
        uploadedKey = rawKey;
      }
      final rawUrl = uploaded['url'];
      final url = rawUrl is String ? rawUrl.trim() : '';
      final uri = Uri.tryParse(url);
      if (uploadedKey == null ||
          uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        throw StateError('Cloudflare returned incomplete media details.');
      }
      return {
        'url': url,
        'key': uploadedKey,
      };
    } catch (_) {
      if (uploadedKey != null && ownerUid != null &&
          FirebaseAuth.instance.currentUser?.uid == ownerUid) {
        try {
          await uploader.deleteFile(uploadedKey);
        } catch (cleanupError) {
          debugPrint('Group media upload cleanup failed: $cleanupError');
        }
      }
      rethrow;
    } finally {
      uploader.dispose();
    }
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        content: Text(msg),
      ),
    );
  }

  Future<bool> _isUserRestrictedFromPosting(
      String uid, {
        String? groupId,
      }) async {
    final db = FirebaseFirestore.instance;

    // Verify the selected group's live membership before media is uploaded.
    // Already-published content can still be edited; this is a posting rule.
    final DocumentSnapshot<Map<String, dynamic>>? groupDoc =
    groupId != null && groupId.isNotEmpty
        ? await db.collection('groups').doc(groupId)
        .get(const GetOptions(source: Source.server))
        : null;
    if (groupDoc != null) {
      if (!groupDoc.exists) {
        throw StateError('This group could not be found.');
      }
      if (widget.postId == null) {
        GroupPostingPolicy.requireMinimumMembersForContent(
          groupDoc.data() ?? <String, dynamic>{},
        );
      }
    }

// Check global posting restrictions.
    final userDoc = await db.collection('users').doc(uid).get();

    if (!userDoc.exists) {
      throw Exception('Your user profile could not be found.');
    }

    final userData = userDoc.data() ?? {};

    final globallyRestricted = userData['isRestrictedFromPosting'] == true ||
        userData['postingRestricted'] == true ||
        userData['canPost'] == false;

    if (globallyRestricted) return true;

    final restrictionUntil = userData['postingRestrictionUntil'];

    if (restrictionUntil is Timestamp &&
        restrictionUntil.toDate().isAfter(DateTime.now())) {
      return true;
    }

// Check restrictions specific to this group.
    if (groupDoc != null) {
      final groupData = groupDoc.data() ?? <String, dynamic>{};
      final groupType = (groupData['type'] ?? 'public').toString().toLowerCase();
      final members = List<String>.from(groupData['members'] ?? const <String>[]);
      final admins = List<String>.from(groupData['admins'] ?? const <String>[]);
      final adminIds = List<String>.from(groupData['adminIds'] ?? const <String>[]);
      final isAdmin = groupData['adminId'] == uid || groupData['admin'] == uid ||
          admins.contains(uid) || adminIds.contains(uid);
      if (groupData['deleting'] == true) {
        throw StateError('This group is being deleted.');
      }
      if (List<String>.from(groupData['bannedMembers'] ?? const <String>[]).contains(uid)) {
        throw StateError('You are banned from this group.');
      }
      if (!isAdmin && !members.contains(uid)) {
        throw StateError('Join this group before posting.');
      }

      final restrictedMembers = List<String>.from(
        groupData['postingRestrictedMembers'] ?? [],
      );

      if (restrictedMembers.contains(uid)) {
        return true;
      }

// Also block posting while the member's group-message timeout is active.
      final timeouts = Map<String, dynamic>.from(
        groupData['messageTimeouts'] ?? {},
      );

      final timeoutExpiry = timeouts[uid];

      if (timeoutExpiry is Timestamp &&
          timeoutExpiry.toDate().isAfter(DateTime.now())) {
        return true;
      }
    }

    return false;
  }

  Future<void> _submitPost() async {
    if (_isLoading || _editingLoop) return;

    FocusScope.of(context).unfocus();

    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      _showError('Please sign in before creating a post.');
      return;
    }

    setState(() => _isLoading = true);

    String? newMediaKey;
    bool mediaHandedOff = false;
    try {
      final selectedMedia = _mediaFile;
      final title = _titleController.text.trim();
      final quote = _quoteController.text.trim();
      if (widget.postType == 'Loops' && title.isEmpty) {
        _showError('Title is required.');
        return;
      }
      if ((widget.postType == 'Posts' || widget.postType == 'Loops') &&
          selectedMedia == null && _existingMediaUrl.isEmpty) {
        _showError(widget.postType == 'Loops'
            ? 'Please upload a video.'
            : 'Please upload an image.');
        return;
      }
      if (widget.postType == 'Quotes' && (title.isEmpty || quote.isEmpty)) {
        _showError('Title and quote are required.');
        return;
      }

      String? targetGroupId = widget.targetGroupId;
      bool selectedInPicker = false;
      if (widget.postId == null &&
          (targetGroupId == null || targetGroupId.trim().isEmpty)) {
        // Selection alone neither uploads nor creates a poll.
        // Cancelling here leaves R2 and Firestore untouched.
        final selected = await Navigator.push<Map<String, dynamic>>(
          context,
          MaterialPageRoute<Map<String, dynamic>>(
            builder: (_) => const GroupList(selectOnly: true),
          ),
        );
        if (!mounted || selected == null) return;
        targetGroupId = (selected['groupId'] ?? '').toString().trim();
        if (targetGroupId.isEmpty) {
          throw StateError('No group was selected.');
        }
        selectedInPicker = true;
      }
      final groupId = targetGroupId;

// Check the actual selected group's restrictions BEFORE uploading or writing.
      final restricted = await _isUserRestrictedFromPosting(
        user.uid,
        groupId: groupId,
      );

      if (restricted) {
        if (mounted) {
          _showError(
            'You are currently restricted from posting. You cannot create or edit posts.',
          );
        }
        return;
      }

      if (!mounted) return;
      if (FirebaseAuth.instance.currentUser?.uid != user.uid) {
        throw StateError('Your account changed. Please try again.');
      }
      String? newMediaUrl;
      if (selectedMedia != null && widget.postType != 'Quotes') {
        final uploaded = await _uploadMediaFile(selectedMedia);
        newMediaUrl = uploaded['url'];
        newMediaKey = uploaded['key'];
      }
      if (!mounted) return;
      if (FirebaseAuth.instance.currentUser?.uid != user.uid) {
        throw StateError('Your account changed. Please try again.');
      }

      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();

      final userData = userDoc.data() ?? {};
      final userHandle = userData['handle'] ?? '';
      final userEmail = user.email ?? 'user';
      final userName = userData['fullName'] ??
          userData['name'] ??
          user.displayName ??
          userEmail.split('@')[0];
      final userPic = userData['profilePic'] ?? user.photoURL ?? '';

      String groupName = 'Wepree Group';
      String groupCategory = 'General';
      String groupType = 'public';
      String groupPic = '';

      if (groupId != null && groupId.isNotEmpty) {
        final gDoc = await FirebaseFirestore.instance
            .collection('groups')
            .doc(groupId)
            .get();

        if (gDoc.exists) {
          final gData = gDoc.data()!;
          groupName = (gData['realGroupName'] ?? gData['groupName'] ?? groupName).toString();
          groupCategory = gData['category'] ?? groupCategory;
          groupType = gData['type'] ?? groupType;
          groupPic = gData['groupPic'] ?? '';
        }
      }

      final anonymous = groupType.toLowerCase() == 'anonymous';
      final alias = anonymous ? groupName : '';
      final data = <String, dynamic>{
        'user': anonymous ? alias : userName,
        'userHandle': anonymous ? '' : userHandle,
        'userEmail': anonymous ? '' : userEmail,
        'userId': user.uid,
        'showHandle': anonymous ? false : _showHandle,
        'anonymousAlias': anonymous ? alias : null,
        'senderPic': anonymous ? '' : userPic,
        'likes': [],
        'commentCount': 0,
        'timestamp': FieldValue.serverTimestamp(),
// Timer dial values are stored in seconds: 30 = 30s, 1800 = 30m.
// GroupService.sendPoll reads this exact expiry for the poll.
        'expiresAt': Timestamp.fromDate(
          DateTime.now().add(Duration(seconds: _timerSeconds.round())),
        ),
        'groupId': groupId ?? '',
        'groupName': groupName,
        'groupCategory': groupCategory,
        'groupType': groupType,
        'groupPic': groupPic,
      };

      if (widget.postType == 'Posts') {
        data['description'] = _descriptionController.text.trim();
        data['imageUrl'] = newMediaUrl ?? _existingMediaUrl;

        if ((data['imageUrl'] as String).isEmpty) {
          _showError('Please upload an image.');
          return;
        }
      } else if (widget.postType == 'Loops') {
        data['title'] = title;
        data['videoUrl'] = newMediaUrl ?? _existingMediaUrl;

        if ((data['videoUrl'] as String).isEmpty) {
          _showError('Please upload a video.');
          return;
        }
      } else if (widget.postType == 'Quotes') {
        data['title'] = title;
        data['text'] = quote;
      }

      data['type'] = widget.postType;
      if (newMediaKey != null) {
        // Retain one storage key alongside the existing imageUrl/videoUrl.
        // GroupService forwards this metadata with the rest of contentData.
        data['mediaKeys'] = <String>[newMediaKey];
        data['mediaStorage'] = 'cloudflare';
      }

      if (!mounted) return;
      if (FirebaseAuth.instance.currentUser?.uid != user.uid) {
        throw StateError('Your account changed. Please try again.');
      }

      if (widget.postId != null) {
        final collection = widget.postType == 'Posts'
            ? 'posts'
            : widget.postType.toLowerCase();

        // The old media metadata remains untouched if no new file was selected.
        mediaHandedOff = true;
        await FirebaseFirestore.instance
            .collection(collection)
            .doc(widget.postId)
            .update(data);

        if (mounted) Navigator.pop(context);
      } else if (groupId != null && groupId.isNotEmpty) {
        mediaHandedOff = true;
        await GroupService().sendPoll(
          groupId,
          widget.postType == 'Quotes'
              ? 'Approve this quote?'
              : widget.postType == 'Loops'
              ? 'Approve this loop?'
              : 'Approve this post?',
          [
            {'id': 'yes', 'text': 'Yes'},
            {'id': 'no', 'text': 'No'},
          ],
          data['description'] ?? data['title'] ?? 'Group Message Poll',
          data,
          anonymous ? alias : userName.toString(),
          anonymous ? '' : userPic.toString(),
          pollDuration: Duration(seconds: _timerSeconds.round()),
        );

        if (!mounted) return;
        if (selectedInPicker) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => GroupChatScreen(
                groupId: groupId,
                groupName: groupName,
                userName: userName.toString(),
                groupPic: groupPic,
                groupType: groupType,
                groupCategory: groupCategory,
              ),
            ),
          );
        } else {
          Navigator.pop(context, true);
        }
      } else {
        throw StateError('Select a group before submitting.');
      }
    } on GroupMinimumMembersException {
      // The service throws this before committing a new approval poll.
      // It is safe to clean up an upload if membership fell during upload.
      mediaHandedOff = false;
      if (mounted) _showError(GroupPostingPolicy.minimumMembersMessage);
    } on FirebaseException catch (e) {
      if (mounted) _showError(
        e.code == 'permission-denied'
            ? 'Posting was blocked by Firestore permissions. Check group membership and rules for groups/{groupId}/messages.'
            : 'Posting failed: ${e.message ?? e.code}',
      );
    } catch (e) {
      if (mounted) _showError('Error: $e');
    } finally {
      // Only remove media that was never handed to a Firestore write or poll.
      // Once handed off, reconcile ambiguous failures on the backend instead.
      if (!mediaHandedOff && newMediaKey != null &&
          FirebaseAuth.instance.currentUser?.uid == user.uid) {
        final uploader = CloudflareMediaService();
        try {
          await uploader.deleteFile(newMediaKey);
        } catch (cleanupError) {
          debugPrint('Uncommitted group media cleanup failed: $cleanupError');
        } finally {
          uploader.dispose();
        }
      }
      if (mounted) setState(() => _isLoading = false);
    }
  }

  String _getAppBarTitle() {
    final action = widget.postId != null ? 'Edit' : 'Create';

    switch (widget.postType) {
      case 'Posts':
        return '$action Photo Post';

      case 'Loops':
        return '$action Loop';

      case 'Quotes':
        return '$action Quote';

      default:
        return '$action ${widget.postType}';
    }
  }

  String _getPostTypeLabel() {
    switch (widget.postType) {
      case 'Posts':
        return 'PHOTO POST';

      case 'Loops':
        return 'LOOP';

      case 'Quotes':
        return 'QUOTE';

      default:
        return widget.postType.toUpperCase();
    }
  }

  IconData _getPostTypeIcon() {
    switch (widget.postType) {
      case 'Posts':
        return Icons.image_rounded;

      case 'Loops':
        return Icons.play_circle_rounded;

      case 'Quotes':
        return Icons.format_quote_rounded;

      default:
        return Icons.edit_rounded;
    }
  }

  Color _cardColor(bool isDark) {
    return isDark ? const Color(0xFF181818) : Colors.white.withOpacity(0.88);
  }

  Color _borderColor(bool isDark) {
    return isDark
        ? Colors.white.withOpacity(0.07)
        : Colors.black.withOpacity(0.07);
  }

  Widget _sectionCard({
    required bool isDark,
    required Widget child,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardColor(isDark),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: _borderColor(isDark),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(
              isDark ? 0.18 : 0.05,
            ),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _sectionHeader({
    required bool isDark,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final textColor = isDark ? Colors.white : Colors.black;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: isDark
                ? ThemeProvider.peach.withOpacity(0.12)
                : ThemeProvider.peach.withOpacity(0.18),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(
            icon,
            color: isDark ? Colors.white : Colors.black,
            size: 21,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: textColor,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: TextStyle(
                  color: isDark ? Colors.white54 : Colors.black54,
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  InputDecoration _inputDecoration({
    required bool isDark,
    required String label,
    required String hint,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      floatingLabelBehavior: FloatingLabelBehavior.auto,
      labelStyle: TextStyle(
        color: isDark ? Colors.white60 : Colors.black54,
      ),
      hintStyle: TextStyle(
        color: isDark ? Colors.white30 : Colors.black38,
      ),
      filled: true,
      fillColor: isDark
          ? Colors.white.withOpacity(0.045)
          : Colors.black.withOpacity(0.035),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 15,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide(
          color: _borderColor(isDark),
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide(
          color: ThemeProvider.peach,
          width: 1.3,
        ),
      ),
    );
  }

  Widget _mediaPreview(bool isDark) {
    if (widget.postType == 'Posts') {
      if (_mediaFile == null && _existingMediaUrl.isEmpty) {
        return _emptyMediaPreview(
          isDark,
          Icons.image_outlined,
          'Add a photo',
          'Choose from your gallery or camera',
        );
      }

      return ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Stack(
          children: [
            SizedBox(
              width: double.infinity,
              height: 250,
              child: _mediaFile != null
                  ? Image.file(
                _mediaFile!,
                fit: BoxFit.cover,
              )
                  : Image.network(
                _existingMediaUrl,
                fit: BoxFit.cover,
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: _changeMediaButton(
                isDark,
                onTap: () => _showImagePicker(),
              ),
            ),
          ],
        ),
      );
    }

    if (widget.postType == 'Loops') {
      if (_mediaFile == null && _existingMediaUrl.isEmpty) {
        return _emptyMediaPreview(
          isDark,
          Icons.video_library_outlined,
          'Add a loop',
          'Select and trim a video to 30 seconds',
        );
      }

      final controller = _loopPreviewController;
      return ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: SizedBox(
          width: double.infinity,
          height: 250,
          child: Stack(
            alignment: Alignment.center,
            children: [
              ColoredBox(
                color: Colors.black,
                child: SizedBox.expand(
                  child: controller != null && controller.value.isInitialized
                      ? GestureDetector(
                    onTap: _toggleLoopPreviewPlayback,
                    behavior: HitTestBehavior.opaque,
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: controller.value.aspectRatio,
                        child: VideoPlayer(controller),
                      ),
                    ),
                  )
                      : Center(
                    child: _loopPreviewLoading
                        ? const CircularProgressIndicator(
                      color: ThemeProvider.peach,
                    )
                        : Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        _loopPreviewError ?? 'Video unavailable',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
              if (controller != null && controller.value.isInitialized)
                ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: controller,
                  builder: (_, value, __) => value.isPlaying
                      ? const SizedBox.shrink()
                      : IgnorePointer(
                    child: Container(
                      decoration: const BoxDecoration(
                        color: Colors.black54,
                        shape: BoxShape.circle,
                      ),
                      padding: const EdgeInsets.all(12),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        size: 38,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              if (controller != null && controller.value.isInitialized)
                Positioned(
                  bottom: 5,
                  left: 8,
                  right: 8,
                  child: ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: controller,
                    builder: (_, value, __) => VideoProgressIndicator(
                      controller,
                      allowScrubbing: true,
                      colors: const VideoProgressColors(
                        playedColor: ThemeProvider.peach,
                        bufferedColor: Colors.white38,
                        backgroundColor: Colors.white24,
                      ),
                    ),
                  ),
                ),
              Positioned(
                top: 12,
                right: 12,
                child: _changeMediaButton(
                  isDark,
                  onTap: _showVideoPicker,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _emptyMediaPreview(
      bool isDark,
      IconData icon,
      String title,
      String subtitle,
      ) {
    return GestureDetector(
      onTap: widget.postType == 'Posts' ? _showImagePicker : _showVideoPicker,
      child: Container(
        width: double.infinity,
        height: 220,
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withOpacity(0.035)
              : Colors.black.withOpacity(0.025),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isDark ? Colors.white12 : Colors.black12,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: ThemeProvider.peach.withOpacity(0.13),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                color: ThemeProvider.peach,
                size: 30,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.white54 : Colors.black54,
                fontSize: 12.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _changeMediaButton(
      bool isDark, {
        required VoidCallback onTap,
      }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.65),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.edit_rounded,
          color: Colors.white,
          size: 18,
        ),
      ),
    );
  }

  void _showImagePicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      useSafeArea: true,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;

        return Container(
          padding: EdgeInsets.fromLTRB(
            20,
            14,
            20,
            20 + MediaQuery.of(context).viewPadding.bottom,
          ),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF181818) : Colors.white,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(26),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black12,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Add photo',
                style: TextStyle(
                  color: isDark ? Colors.white : Colors.black,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _pickerOption(
                      isDark: isDark,
                      icon: Icons.photo_library_rounded,
                      title: 'Gallery',
                      onTap: () {
                        Navigator.pop(context);
                        _chooseGalleryAccess(isVideo: false);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _pickerOption(
                      isDark: isDark,
                      icon: Icons.camera_alt_rounded,
                      title: 'Camera',
                      onTap: () {
                        Navigator.pop(context);
                        _pickImage(
                          ImageSource.camera,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _showVideoPicker() {
    if (_editingLoop || _isLoading) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      useSafeArea: true,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;

        return Container(
          padding: EdgeInsets.fromLTRB(
            20,
            14,
            20,
            20 + MediaQuery.of(context).viewPadding.bottom,
          ),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF181818) : Colors.white,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(26),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black12,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Add loop',
                style: TextStyle(
                  color: isDark ? Colors.white : Colors.black,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _pickerOption(
                      isDark: isDark,
                      icon: Icons.video_library_rounded,
                      title: 'Gallery',
                      onTap: () {
                        Navigator.pop(context);
                        _chooseGalleryAccess(isVideo: true);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _pickerOption(
                      isDark: isDark,
                      icon: Icons.videocam_rounded,
                      title: 'Camera',
                      onTap: () {
                        Navigator.pop(context);
                        _pickVideo(
                          ImageSource.camera,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _pickerOption({
    required bool isDark,
    required IconData icon,
    required String title,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
          vertical: 20,
        ),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withOpacity(0.05)
              : Colors.black.withOpacity(0.04),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              color: isDark ? Colors.white : Colors.black,
              size: 30,
            ),
            const SizedBox(height: 8),
            Text(
              title,
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _timerSection(bool isDark) {
    const timerStops = <double>[
      15,
      30,
      60,
      120,
      300,
      600,
      900,
      1200,
      1800,
      2400,
      3000,
      3600,
    ];

    int closestStopIndex(double seconds) {
      int best = 0;
      for (int i = 1; i < timerStops.length; i++) {
        if ((timerStops[i] - seconds).abs() <
            (timerStops[best] - seconds).abs()) {
          best = i;
        }
      }
      return best;
    }

    void selectIndex(int index) {
      final next = timerStops[index.clamp(0, timerStops.length - 1)];
      if (next != _timerSeconds) {
        setState(() => _timerSeconds = next);
      }
    }

// Use a 270-degree dial instead of a full 360-degree circle. This avoids
// the sudden jump from 1 hour back to 15 seconds at the top of the dial.
    void selectFromPosition(Offset position) {
      const center = Offset(110, 110);
      final dx = position.dx - center.dx;
      final dy = position.dy - center.dy;
      const startAngle = 3 * math.pi / 4; // bottom-left
      const sweepAngle = 3 * math.pi / 2;

// Ignore touches far from the circle's ring (such as the center label).
      final distance = math.sqrt(dx * dx + dy * dy);
      if (distance < 54 || distance > 112) return;

      var angle = math.atan2(dy, dx) - startAngle;
      if (angle < 0) angle += 2 * math.pi;
// Bottom quarter is an inactive gap. Clamp to its nearest endpoint.
      if (angle > sweepAngle) {
        angle = angle < (sweepAngle + math.pi / 4) ? sweepAngle : 0;
      }
      final fraction = (angle / sweepAngle).clamp(0.0, 1.0);
      selectIndex((fraction * (timerStops.length - 1)).round());
    }

    final selectedIndex = closestStopIndex(_timerSeconds);
    final progress = selectedIndex / (timerStops.length - 1);
    final textColor = isDark ? Colors.white : Colors.black;

    return _sectionCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            isDark: isDark,
            icon: Icons.timer_outlined,
            title: 'Approval timer',
            subtitle: 'Choose how long the group has to approve',
          ),
          const SizedBox(height: 18),
          Center(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (details) =>
                  selectFromPosition(details.localPosition),
              onPanUpdate: (details) =>
                  selectFromPosition(details.localPosition),
              onTapUp: (details) => selectFromPosition(details.localPosition),
              child: SizedBox(
                width: 220,
                height: 220,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: const Size(220, 220),
                      painter: _TimerKnobPainter(
                        progress: progress,
                        notchCount: timerStops.length,
                        isDark: isDark,
                      ),
                    ),
                    IgnorePointer(
                      child: Container(
                        width: 132,
                        height: 132,
                        decoration: BoxDecoration(
                          color:
                          isDark ? const Color(0xFF202020) : Colors.white,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black
                                  .withOpacity(isDark ? 0.25 : 0.10),
                              blurRadius: 18,
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.timer_outlined,
                                color: textColor, size: 27),
                            const SizedBox(height: 6),
                            Text(
                              _formatTimerLabel(_timerSeconds),
                              style: TextStyle(
                                color: textColor,
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${selectedIndex + 1} of ${timerStops.length}',
                              style: TextStyle(
                                color: isDark ? Colors.white54 : Colors.black54,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: Text(
              'Drag the dial, tap a mark, or use the buttons',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.white54 : Colors.black54,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              IconButton.filledTonal(
                onPressed: selectedIndex > 0
                    ? () => selectIndex(selectedIndex - 1)
                    : null,
                icon: const Icon(Icons.remove_rounded),
                tooltip: 'Shorter approval time',
              ),
              Expanded(
                child: Slider(
                  value: selectedIndex.toDouble(),
                  min: 0,
                  max: (timerStops.length - 1).toDouble(),
                  divisions: timerStops.length - 1,
                  activeColor: ThemeProvider.peach,
                  inactiveColor: isDark ? Colors.white24 : Colors.black12,
                  label: _formatTimerLabel(_timerSeconds),
                  onChanged: (value) => selectIndex(value.round()),
                ),
              ),
              IconButton.filledTonal(
                onPressed: selectedIndex < timerStops.length - 1
                    ? () => selectIndex(selectedIndex + 1)
                    : null,
                icon: const Icon(Icons.add_rounded),
                tooltip: 'Longer approval time',
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('15s',
                    style: TextStyle(
                        color: isDark ? Colors.white38 : Colors.black38,
                        fontSize: 11)),
                Text('1 hour',
                    style: TextStyle(
                        color: isDark ? Colors.white38 : Colors.black38,
                        fontSize: 11)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _visibilitySection(bool isDark) {
    return _sectionCard(
      isDark: isDark,
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: _showHandle
                  ? ThemeProvider.peach.withOpacity(0.13)
                  : isDark
                  ? Colors.white10
                  : Colors.black.withOpacity(0.05),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              _showHandle
                  ? Icons.alternate_email_rounded
                  : Icons.visibility_off_outlined,
              color: isDark ? Colors.white : Colors.black,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Show my handle',
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black,
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  _showHandle
                      ? 'Your username will be visible'
                      : 'Post anonymously',
                  style: TextStyle(
                    color: isDark ? Colors.white54 : Colors.black54,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: _showHandle,
            activeColor: ThemeProvider.peach,
            onChanged: (value) {
              setState(() {
                _showHandle = value;
              });
            },
          ),
        ],
      ),
    );
  }

  String _formatTimerLabel(double seconds) {
    if (seconds < 60) {
      return "${seconds.toInt()}s";
    }

    if (seconds >= 3600 && seconds % 3600 == 0) {
      return "${(seconds / 3600).toInt()}h";
    }

    final minutes = (seconds / 60).floor();

    final remainingSeconds = seconds.toInt() % 60;

    if (remainingSeconds == 0) {
      return "${minutes}m";
    }

    return "${minutes}m ${remainingSeconds}s";
  }

  @override
  void dispose() {
    _loopPreviewRequest++;
    final player = _loopPreviewController;
    final owned = _ownedLoop;
    Future<void> releaseLoop() async {
      try { await player?.dispose(); } finally { await owned?.cleanup(); }
    }
    releaseLoop();
    _descriptionController.dispose();
    _titleController.dispose();
    _quoteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final textColor = isDark ? Colors.white : Colors.black;

    final gradient = isDark ? null : ThemeProvider.lightGradient;

    return Container(
      decoration: BoxDecoration(
        gradient: gradient,
        color: isDark ? Colors.black : null,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: false,
          leading: IconButton(
            onPressed: () => Navigator.pop(context),
            icon: Icon(
              Icons.arrow_back_rounded,
              color: textColor,
            ),
          ),
          title: Text(
            _getAppBarTitle(),
            style: TextStyle(
              color: textColor,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  keyboardDismissBehavior:
                  ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(
                    16,
                    8,
                    16,
                    24,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
// POST TYPE HEADER
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(
                          18,
                        ),
                        decoration: BoxDecoration(
                          color: _cardColor(
                            isDark,
                          ),
                          borderRadius: BorderRadius.circular(
                            22,
                          ),
                          border: Border.all(
                            color: _borderColor(
                              isDark,
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: ThemeProvider.peach.withOpacity(
                                  0.14,
                                ),
                                borderRadius: BorderRadius.circular(
                                  16,
                                ),
                              ),
                              child: Icon(
                                _getPostTypeIcon(),
                                color: isDark ? Colors.white : Colors.black,
                                size: 26,
                              ),
                            ),
                            const SizedBox(
                              width: 14,
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _getPostTypeLabel(),
                                    style: TextStyle(
                                      color: ThemeProvider.peach,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.1,
                                    ),
                                  ),
                                  const SizedBox(
                                    height: 4,
                                  ),
                                  Text(
                                    widget.postId != null
                                        ? 'Update your post'
                                        : 'Create something to share',
                                    style: TextStyle(
                                      color: textColor,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 16),

// CONTENT
                      if (widget.postType == 'Posts') ...[
                        _sectionCard(
                          isDark: isDark,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _sectionHeader(
                                isDark: isDark,
                                icon: Icons.edit_note_rounded,
                                title: 'Your post',
                                subtitle: 'Add a description and photo',
                              ),
                              const SizedBox(
                                height: 18,
                              ),
                              TextField(
                                controller: _descriptionController,
                                maxLines: 4,
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) =>
                                    FocusScope.of(context).unfocus(),
                                onTapOutside: (_) =>
                                    FocusScope.of(context).unfocus(),
                                style: TextStyle(
                                  color: textColor,
                                ),
                                decoration: _inputDecoration(
                                  isDark: isDark,
                                  label: 'Description',
                                  hint: 'What do you want to share?',
                                ),
                              ),
                              const SizedBox(
                                height: 16,
                              ),
                              _mediaPreview(
                                isDark,
                              ),
                              const SizedBox(
                                height: 12,
                              ),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  onPressed: _showImagePicker,
                                  icon: Icon(
                                    Icons.add_photo_alternate_outlined,
                                    color: isDark ? Colors.white : Colors.black,
                                  ),
                                  label: Text(
                                    _mediaFile != null ||
                                        _existingMediaUrl.isNotEmpty
                                        ? 'Change photo'
                                        : 'Add photo',
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: textColor,
                                    side: BorderSide(
                                      color: _borderColor(
                                        isDark,
                                      ),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 13,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        14,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      if (widget.postType == 'Loops') ...[
                        _sectionCard(
                          isDark: isDark,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _sectionHeader(
                                isDark: isDark,
                                icon: Icons.play_circle_outline_rounded,
                                title: 'Your loop',
                                subtitle: 'Add a title and a video up to 30 seconds',
                              ),
                              const SizedBox(
                                height: 18,
                              ),
                              TextField(
                                controller: _titleController,
                                onTapOutside: (_) =>
                                    FocusScope.of(context).unfocus(),
                                style: TextStyle(
                                  color: textColor,
                                ),
                                decoration: _inputDecoration(
                                  isDark: isDark,
                                  label: 'Title',
                                  hint: 'Give your loop a title',
                                ),
                              ),
                              const SizedBox(
                                height: 16,
                              ),
                              _mediaPreview(
                                isDark,
                              ),
                              if (_loopSource != null)
                                TextButton.icon(
                                  onPressed: _isLoading || _editingLoop ? null : () => _useSelectedVideo(_loopSource!),
                                  icon: const Icon(Icons.content_cut),
                                  label: const Text('Edit clip'),
                                ),
                              const SizedBox(
                                height: 12,
                              ),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  onPressed: _isLoading || _editingLoop ? null : _showVideoPicker,
                                  icon: Icon(
                                    Icons.video_call_outlined,
                                    color: isDark ? Colors.white : Colors.black,
                                  ),
                                  label: Text(
                                    _mediaFile != null ||
                                        _existingMediaUrl.isNotEmpty
                                        ? 'Change video'
                                        : 'Add video',
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: textColor,
                                    side: BorderSide(
                                      color: _borderColor(
                                        isDark,
                                      ),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 13,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        14,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      if (widget.postType == 'Quotes') ...[
                        _sectionCard(
                          isDark: isDark,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _sectionHeader(
                                isDark: isDark,
                                icon: Icons.format_quote_rounded,
                                title: 'Your quote',
                                subtitle:
                                'Share your thoughts or an inspiring quote',
                              ),
                              const SizedBox(
                                height: 18,
                              ),
                              TextField(
                                controller: _titleController,
                                onTapOutside: (_) =>
                                    FocusScope.of(context).unfocus(),
                                style: TextStyle(
                                  color: textColor,
                                ),
                                decoration: _inputDecoration(
                                  isDark: isDark,
                                  label: 'Title',
                                  hint: 'Give your quote a title',
                                ),
                              ),
                              const SizedBox(
                                height: 14,
                              ),
                              TextField(
                                controller: _quoteController,
                                onTapOutside: (_) =>
                                    FocusScope.of(context).unfocus(),
                                maxLines: 7,
                                style: TextStyle(
                                  color: textColor,
                                  fontSize: 16,
                                  height: 1.5,
                                ),
                                decoration: _inputDecoration(
                                  isDark: isDark,
                                  label: 'Quote',
                                  hint: 'Write something meaningful...',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 16),

// TIMER
                      _timerSection(isDark),

                      const SizedBox(height: 16),

// VISIBILITY
                      _visibilitySection(
                        isDark,
                      ),
                    ],
                  ),
                ),
              ),

// BOTTOM ACTION
              Container(
                padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  12 + MediaQuery.of(context).viewPadding.bottom,
                ),
                decoration: BoxDecoration(
                  color: isDark ? Colors.black : Colors.white.withOpacity(0.94),
                  border: Border(
                    top: BorderSide(
                      color: _borderColor(isDark),
                    ),
                  ),
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: ElevatedButton(
                    onPressed: _isLoading || _editingLoop ? null : _submitPost,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ThemeProvider.peach,
                      foregroundColor: Colors.black,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          17,
                        ),
                      ),
                    ),
                    child: _isLoading
                        ? const SizedBox(
                      width: 23,
                      height: 23,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.black,
                      ),
                    )
                        : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          widget.postId != null
                              ? Icons.check_rounded
                              : Icons.arrow_forward_rounded,
                          size: 21,
                        ),
                        const SizedBox(
                          width: 8,
                        ),
                        Text(
                          widget.postId != null
                              ? 'Save Changes'
                              : 'Continue',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TimerKnobPainter extends CustomPainter {
  final double progress;
  final int notchCount;
  final bool isDark;

  _TimerKnobPainter({
    required this.progress,
    required this.notchCount,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 21;
    const startAngle = 3 * math.pi / 4;
    const sweepAngle = 3 * math.pi / 2;

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round
      ..color = isDark ? Colors.white12 : Colors.black12;
    final active = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round
      ..color = ThemeProvider.peach;

    final circle = Rect.fromCircle(center: center, radius: radius);
    canvas.drawArc(circle, startAngle, sweepAngle, false, track);
    if (progress > 0) {
      canvas.drawArc(circle, startAngle, sweepAngle * progress, false, active);
    }

    for (int i = 0; i < notchCount; i++) {
      final notchProgress = notchCount <= 1 ? 0.0 : i / (notchCount - 1);
      final angle = startAngle + sweepAngle * notchProgress;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = i <= (progress * (notchCount - 1)).round() ? 3.5 : 2.5
        ..strokeCap = StrokeCap.round
        ..color = i <= (progress * (notchCount - 1)).round()
            ? ThemeProvider.peach
            : (isDark ? Colors.white38 : Colors.black26);
      canvas.drawLine(
        Offset(center.dx + (radius - 4) * math.cos(angle),
            center.dy + (radius - 4) * math.sin(angle)),
        Offset(center.dx + (radius + 9) * math.cos(angle),
            center.dy + (radius + 9) * math.sin(angle)),
        paint,
      );
    }

    final angle = startAngle + sweepAngle * progress;
    final knob = Offset(center.dx + radius * math.cos(angle),
        center.dy + radius * math.sin(angle));
    canvas.drawCircle(knob, 16, Paint()..color = ThemeProvider.peach);
    canvas.drawCircle(
      knob,
      16,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = isDark ? Colors.white : Colors.black,
    );
  }

  @override
  bool shouldRepaint(covariant _TimerKnobPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.notchCount != notchCount ||
        oldDelegate.isDark != isDark;
  }
}
