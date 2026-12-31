import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/storyservice.dart';

class StoryAddPost extends StatefulWidget {
  const StoryAddPost({super.key});

  @override
  State<StoryAddPost> createState() => _StoryAddPostState();
}

class _StoryAddPostState extends State<StoryAddPost> {
  final TextEditingController _textController = TextEditingController();
  final StoryService _service = StoryService();
  final ImagePicker _picker = ImagePicker();

// A Lifeline can contain only one photo OR one video.
  XFile? _picked;

// Caption belongs to the selected media.
  String _mediaCaption = '';

  int _expiryHours = 24;

// Chosen background for a text-only Lifeline. Persist the ARGB value,
// so viewers can reproduce exactly the same color on any device.
  int _textBackgroundColor = 0xFF6141A9;
  static const List<int> _textBackgroundColors = <int>[
    0xFF6141A9, // purple
    0xFF176B88, // blue
    0xFF146B57, // emerald
    0xFFB43C5C, // rose
    0xFFB75A2B, // orange
    0xFF943B87, // magenta
    0xFF343A68, // navy
    0xFF242424, // charcoal
  ];
  bool _isUploading = false;
  double _progress = 0.0;
  String? _error;

  VideoPlayerController? _videoController;

  bool get _hasMedia => _picked != null;

  String get _currentCaption => _mediaCaption;

  bool _isVideo(XFile file) {
    final path = file.path.toLowerCase();

    return path.endsWith('.mp4') ||
        path.endsWith('.mov') ||
        path.endsWith('.m4v') ||
        path.endsWith('.avi') ||
        (file.mimeType?.contains('video') ?? false);
  }

  @override
  void dispose() {
    _videoController?.dispose();
    _textController.dispose();
    super.dispose();
  }

// =========================================================================
// MEDIA PICKER
// =========================================================================

  Future<void> _showMediaPicker() async {
    if (_isUploading) return;

    final isDark = Theme.of(context).brightness == Brightness.dark;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) {
        return Container(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF171717) : Colors.white,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(28),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : Colors.black12,
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Add to your Lifeline',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : Colors.black,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _pickerOption(
                        context: sheetContext,
                        icon: Icons.camera_alt_rounded,
                        label: 'Camera',
                        onTap: () async {
                          Navigator.pop(sheetContext);
                          await _takePhoto();
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _pickerOption(
                        context: sheetContext,
                        icon: Icons.photo_library_rounded,
                        label: 'Photo',
                        onTap: () async {
                          Navigator.pop(sheetContext);
                          await _pickPhoto();
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _pickerOption(
                        context: sheetContext,
                        icon: Icons.videocam_rounded,
                        label: 'Video',
                        onTap: () async {
                          Navigator.pop(sheetContext);
                          await _pickVideo();
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _pickerOption({
    required BuildContext context,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Material(
      color: isDark
          ? Colors.white.withOpacity(0.06)
          : Colors.black.withOpacity(0.045),
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        borderRadius: BorderRadius.circular(17),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 15,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                color: ThemeProvider.peach,
                size: 24,
              ),
              const SizedBox(height: 7),
              Text(
                label,
                style: TextStyle(
                  color: isDark ? Colors.white : Colors.black,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickPhoto() async {
    try {
      final image = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 95,
      );

      if (image == null || !mounted) return;

      await _setMedia(image);
    } catch (e) {
      _showError('Unable to select the photo.');
    }
  }

  Future<void> _pickVideo() async {
    try {
      final video = await _picker.pickVideo(
        source: ImageSource.gallery,
      );

      if (video == null || !mounted) return;

      await _setMedia(video);
    } catch (e) {
      _showError('Unable to select the video.');
    }
  }

  Future<void> _takePhoto() async {
    try {
      final image = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 95,
      );

      if (image == null || !mounted) return;

      await _setMedia(image);
    } catch (e) {
      _showError('Unable to open the camera.');
    }
  }

  Future<void> _setMedia(XFile media) async {
    final oldController = _videoController;
    _videoController = null;

    await oldController?.dispose();

    if (!mounted) return;

    setState(() {
      _picked = media;
      _mediaCaption = '';
      _error = null;
    });

    await _updateVideoController();
  }

  Future<void> _removeCurrentMedia() async {
    if (_isUploading || !_hasMedia) return;

    final controller = _videoController;
    _videoController = null;

    await controller?.dispose();

    if (!mounted) return;

    setState(() {
      _picked = null;
      _mediaCaption = '';
      _error = null;
    });
  }

// =========================================================================
// VIDEO PREVIEW
// =========================================================================

  Future<void> _updateVideoController() async {
    final oldController = _videoController;
    _videoController = null;

    await oldController?.dispose();

    final media = _picked;

    if (media == null || !_isVideo(media)) {
      if (mounted) setState(() {});
      return;
    }

    final controller = VideoPlayerController.file(File(media.path));
    _videoController = controller;

    try {
      await controller.initialize();

      if (!mounted || _videoController != controller) {
        await controller.dispose();
        return;
      }

      await controller.setLooping(true);
      await controller.play();

      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('Video preview error: $e');

      if (_videoController == controller) {
        _videoController = null;
      }

      await controller.dispose();

      if (mounted) setState(() {});
    }
  }

// =========================================================================
// CAPTION EDITOR
// =========================================================================

  Future<void> _editText() async {
    if (_isUploading) return;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = ThemeProvider.peach;

    final initialText = _hasMedia ? _mediaCaption : _textController.text;

    final result = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.72),
      builder: (dialogContext) {
        return _StoryTextDialog(
          initialText: initialText,
          isDark: isDark,
          accent: accent,
        );
      },
    );

    if (!mounted || result == null) return;

    setState(() {
      if (_hasMedia) {
        _mediaCaption = result.trim();
      } else {
        _textController.text = result.trim();
      }

      _error = null;
    });
  }

// =========================================================================
// DURATION
// =========================================================================

  Future<void> _selectDuration() async {
    if (_isUploading) return;

    final isDark = Theme.of(context).brightness == Brightness.dark;

    final selected = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return Container(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF171717) : Colors.white,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(28),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : Colors.black12,
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Lifeline duration',
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 15),
                _durationOption(
                  context: sheetContext,
                  hours: 24,
                  label: '24 Hours',
                  icon: Icons.schedule_rounded,
                ),
                const SizedBox(height: 8),
                _durationOption(
                  context: sheetContext,
                  hours: 48,
                  label: '48 Hours',
                  icon: Icons.history_toggle_off_rounded,
                ),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted || selected == null) return;

    setState(() {
      _expiryHours = selected;
    });
  }

  Widget _durationOption({
    required BuildContext context,
    required int hours,
    required String label,
    required IconData icon,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = ThemeProvider.peach;
    final selected = _expiryHours == hours;

    return GestureDetector(
      onTap: () => Navigator.pop(context, hours),
      child: Container(
        height: 58,
        padding: const EdgeInsets.symmetric(horizontal: 15),
        decoration: BoxDecoration(
          color: selected
              ? accent.withOpacity(0.12)
              : isDark
              ? Colors.white.withOpacity(0.05)
              : Colors.black.withOpacity(0.035),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? accent.withOpacity(0.35) : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: selected
                  ? accent
                  : isDark
                  ? Colors.white54
                  : Colors.black45,
            ),
            const SizedBox(width: 13),
            Text(
              label,
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            if (selected) Icon(Icons.check_circle_rounded, color: accent),
          ],
        ),
      ),
    );
  }

// =========================================================================
// UPLOAD
// =========================================================================

  Future<File> _xfileToFile(XFile x) async {
    final file = File(x.path);

    if (await file.exists()) {
      return file;
    }

    final bytes = await x.readAsBytes();
    final directory = await getTemporaryDirectory();

    final tempFile = File(
      '${directory.path}/${DateTime.now().millisecondsSinceEpoch}_${x.name}',
    );

    await tempFile.writeAsBytes(bytes);

    return tempFile;
  }

  Future<void> _uploadStory() async {
    if (_isUploading) return;
    final text = _textController.text.trim();

    if (!_hasMedia && text.isEmpty) {
      _showError('Add a photo, video, or text first.');
      return;
    }

    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      _showError('You are not authenticated.');
      return;
    }

    setState(() {
      _isUploading = true;
      _progress = 0.0;
      _error = null;
    });

    String? uploadedKey;
    bool storyWriteAttempted = false;
    bool storySaved = false;
    try {
      final List<String> urls = [];
      final List<String> types = [];
      final List<String> captions = [];

      if (_picked != null) {
        final media = _picked!;
        final file = await _xfileToFile(media);

        final type = _isVideo(media) ? 'video' : 'image';

        final result = await _service.uploadFileToStorage(
          file,
          user.uid,
          type,
        );

        if (result == null || result['url'] == null) {
          throw Exception('The media upload failed.');
        }

        final url = result['url']!.trim();
        uploadedKey = result['key'];
        if (url.isEmpty || uploadedKey == null || uploadedKey.trim().isEmpty) {
          throw Exception('Cloudflare returned incomplete media details.');
        }

        urls.add(url);
        types.add(type);
        captions.add(_mediaCaption.trim());

        if (!mounted) return;

        setState(() {
          _progress = 0.75;
        });
      }

      final expiresAt = DateTime.now().add(
        Duration(hours: _expiryHours),
      );

      storyWriteAttempted = true;
      await FirebaseFirestore.instance.collection('stories').add({
        'uid': user.uid,
        'userName': user.displayName ?? 'User',
        'title': '',
// Text-only Lifelines use "text".
// Media Lifelines use one matching media caption.
        'text': _picked == null ? text : '',
        if (_picked == null) 'backgroundColor': _textBackgroundColor,
        'mediaUrls': urls,
        'mediaTypes': types,
        if (uploadedKey != null) 'mediaKeys': <String>[uploadedKey],
        if (uploadedKey != null) 'mediaStorage': 'cloudflare',
        'mediaCaptions': captions,
        'timestamp': FieldValue.serverTimestamp(),
        'expiresAt': Timestamp.fromDate(expiresAt),
        'viewers': <String>[],
      });
      storySaved = true;

      if (!mounted) return;

      setState(() {
        _progress = 1.0;
      });

      Navigator.pop(context, true);
    } catch (e, stackTrace) {
      // A definite Firestore rejection cannot have committed the story.
      // For an ambiguous network failure, leave the key intact for server-side
      // reconciliation rather than risk deleting referenced media.
      if (e is FirebaseException &&
          (e.code == 'permission-denied' ||
              e.code == 'invalid-argument' ||
              e.code == 'unauthenticated')) {
        storyWriteAttempted = false;
      }
      debugPrint('Story upload error: $e');
      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) return;

      setState(() {
        _error = 'Could not post your Lifeline. Try again.';
      });
    } finally {
      if (!storySaved && !storyWriteAttempted && uploadedKey != null &&
          FirebaseAuth.instance.currentUser?.uid == user.uid) {
        try {
          await _service.deleteUploadedMedia(uploadedKey, user.uid);
        } catch (cleanupError) {
          debugPrint('Uncommitted Lifeline media cleanup failed: $cleanupError');
        }
      }
      if (mounted) {
        setState(() {
          _isUploading = false;
        });
      }
    }
  }

// =========================================================================
// ERROR
// =========================================================================

  void _showError(String message) {
    if (!mounted) return;

    setState(() {
      _error = message;
    });
  }

// =========================================================================
// BUILD
// =========================================================================

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = ThemeProvider.peach;
    final bottomInset = MediaQuery.of(context).viewPadding.bottom;

    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildPreview(),
          if (_hasMedia) _buildPreviewGradient(),
          _buildTextOverlay(),
          _buildTopControls(),
          if (_error != null) _buildError(),
          if (!_hasMedia)
            Positioned(
              left: 0,
              right: 0,
              bottom: bottomInset + 76,
              child: _buildBackgroundPalette(),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: bottomInset + 8,
            child: _buildBottomControls(accent, isDark),
          ),
          if (_isUploading) _buildUploadingOverlay(accent),
        ],
      ),
    );
  }

// =========================================================================
// PREVIEW
// =========================================================================

  Widget _buildPreview() {
    final media = _picked;

    if (media == null) {
      return Container(
        color: Color(_textBackgroundColor),
        child: _textController.text.trim().isEmpty
            ? Center(child: _buildEmptyComposer())
            : null,
      );
    }

    if (_isVideo(media)) {
      if (_videoController != null && _videoController!.value.isInitialized) {
        return SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: _videoController!.value.size.width,
              height: _videoController!.value.size.height,
              child: VideoPlayer(_videoController!),
            ),
          ),
        );
      }

      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    return SizedBox.expand(
      child: Image.file(
        File(media.path),
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) {
          return const Center(
            child: Icon(
              Icons.broken_image_outlined,
              color: Colors.white,
              size: 50,
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmptyComposer() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 82,
          height: 82,
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.10),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withOpacity(0.15),
            ),
          ),
          child: const Icon(
            Icons.add_a_photo_outlined,
            color: Colors.white,
            size: 36,
          ),
        ),
        const SizedBox(height: 18),
        const Text(
          'Create a Lifeline',
          style: TextStyle(
            color: Colors.white,
            fontSize: 21,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Share a photo, video, or thought',
          style: TextStyle(
            color: Colors.white.withOpacity(0.65),
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 24),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _roundToolButton(
              icon: Icons.text_fields_rounded,
              onTap: _editText,
            ),
            const SizedBox(width: 12),
            _roundToolButton(
              icon: Icons.photo_library_rounded,
              onTap: _showMediaPicker,
            ),
            const SizedBox(width: 12),
            _roundToolButton(
              icon: Icons.camera_alt_rounded,
              onTap: _takePhoto,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPreviewGradient() {
    return IgnorePointer(
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0.0, 0.20, 0.60, 1.0],
            colors: [
              Colors.black.withOpacity(0.55),
              Colors.transparent,
              Colors.transparent,
              Colors.black.withOpacity(0.78),
            ],
          ),
        ),
      ),
    );
  }

// =========================================================================
// CAPTION PREVIEW
// =========================================================================

  Widget _buildTextOverlay() {
    final text = (_hasMedia ? _currentCaption : _textController.text).trim();

    if (text.isEmpty) {
      return const SizedBox.shrink();
    }

    if (!_hasMedia) {
      return Positioned.fill(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            26,
            MediaQuery.of(context).padding.top + 70,
            26,
            MediaQuery.of(context).padding.bottom + 170,
          ),
          child: Center(
            child: GestureDetector(
              onTap: _isUploading ? null : _editText,
              child: SingleChildScrollView(
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    height: 1.3,
                    shadows: [Shadow(color: Colors.black38, blurRadius: 5)],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Positioned(
      left: 25,
      right: 25,
      bottom: MediaQuery.of(context).viewPadding.bottom + 105,
      child: GestureDetector(
        onTap: _isUploading ? null : _editText,
        child: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 350),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.42),
              borderRadius: BorderRadius.circular(17),
            ),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w700,
                height: 1.25,
                shadows: [Shadow(color: Colors.black54, blurRadius: 8)],
              ),
            ),
          ),
        ),
      ),
    );
  }

// =========================================================================
// TEXT-ONLY STORY BACKGROUND PICKER
// =========================================================================

  Widget _buildBackgroundPalette() {
    return SizedBox(
      height: 46,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        scrollDirection: Axis.horizontal,
        itemCount: _textBackgroundColors.length,
        separatorBuilder: (_, __) => const SizedBox(width: 11),
        itemBuilder: (context, index) {
          final value = _textBackgroundColors[index];
          final selected = value == _textBackgroundColor;
          return Semantics(
            button: true,
            label: 'Story background color ${index + 1}',
            selected: selected,
            child: GestureDetector(
              onTap: _isUploading
                  ? null
                  : () => setState(() => _textBackgroundColor = value),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Color(value),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? Colors.white : Colors.white54,
                    width: selected ? 3 : 1,
                  ),
                  boxShadow: const [
                    BoxShadow(color: Colors.black26, blurRadius: 5),
                  ],
                ),
                child: selected
                    ? const Icon(Icons.check_rounded, color: Colors.white)
                    : null,
              ),
            ),
          );
        },
      ),
    );
  }

// =========================================================================
// TOP CONTROLS
// =========================================================================

  Widget _buildTopControls() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(
            children: [
              _glassButton(
                icon: Icons.close_rounded,
                onTap: _isUploading ? null : () => Navigator.pop(context),
              ),
              const Spacer(),
              if (_hasMedia)
                _glassButton(
                  icon: Icons.delete_outline_rounded,
                  onTap: _isUploading ? null : _removeCurrentMedia,
                ),
              if (_hasMedia) const SizedBox(width: 8),
              _glassButton(
                icon: Icons.schedule_rounded,
                onTap: _isUploading ? null : _selectDuration,
              ),
            ],
          ),
        ),
      ),
    );
  }

// =========================================================================
// BOTTOM CONTROLS
// =========================================================================

  Widget _buildBottomControls(Color accent, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          _bottomTool(
            icon: Icons.closed_caption_rounded,
            label: _hasMedia ? 'Caption' : 'Text',
            onTap: _editText,
          ),
          const SizedBox(width: 8),
          _bottomTool(
            icon: Icons.photo_library_outlined,
            label: 'Gallery',
            onTap: _showMediaPicker,
          ),
          const SizedBox(width: 8),
          _bottomTool(
            icon: Icons.camera_alt_outlined,
            label: 'Camera',
            onTap: _takePhoto,
          ),
          const SizedBox(width: 8),
          _bottomTool(
            icon: Icons.schedule_rounded,
            label: '${_expiryHours}h',
            onTap: _selectDuration,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _postButton(accent, isDark),
          ),
        ],
      ),
    );
  }

  Widget _postButton(Color accent, bool isDark) {
    return SizedBox(
      height: 50,
      child: Material(
        color: accent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: _isUploading ? null : _uploadStory,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.send_rounded,
                size: 18,
                color: isDark ? Colors.black : Colors.white,
              ),
              const SizedBox(width: 6),
              Text(
                'Post',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.black : Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomTool({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: _isUploading ? null : onTap,
      child: Container(
        width: 50,
        height: 50,
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.48),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: Colors.white.withOpacity(0.12),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 18),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 7.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _roundToolButton({
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: _isUploading ? null : onTap,
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.12),
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white.withOpacity(0.18),
          ),
        ),
        child: Icon(icon, color: Colors.white, size: 23),
      ),
    );
  }

  Widget _glassButton({
    required IconData icon,
    required VoidCallback? onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.45),
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white.withOpacity(0.14),
          ),
        ),
        child: Icon(icon, color: Colors.white, size: 21),
      ),
    );
  }

// =========================================================================
// ERROR
// =========================================================================

  Widget _buildError() {
    return Positioned(
      top: MediaQuery.of(context).padding.top + 58,
      left: 18,
      right: 18,
      child: GestureDetector(
        onTap: () {
          setState(() {
            _error = null;
          });
        },
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: 13,
            vertical: 11,
          ),
          decoration: BoxDecoration(
            color: Colors.red.withOpacity(0.85),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.error_outline_rounded,
                color: Colors.white,
                size: 19,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _error!,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Icon(
                Icons.close_rounded,
                color: Colors.white70,
                size: 17,
              ),
            ],
          ),
        ),
      ),
    );
  }

// =========================================================================
// UPLOADING OVERLAY
// =========================================================================

  Widget _buildUploadingOverlay(Color accent) {
    return Positioned.fill(
      child: Container(
        color: Colors.black.withOpacity(0.68),
        child: Center(
          child: Container(
            width: 275,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: const Color(0xFF171717),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: Colors.white.withOpacity(0.08),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    color: accent.withOpacity(0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.cloud_upload_rounded,
                    color: accent,
                    size: 26,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Posting your Lifeline',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  'Uploading ${(_progress * 100).toStringAsFixed(0)}%',
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 17),
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: LinearProgressIndicator(
                    value: _progress,
                    minHeight: 7,
                    backgroundColor: Colors.white10,
                    color: accent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// CAPTION DIALOG
// =============================================================================

class _StoryTextDialog extends StatefulWidget {
  final String initialText;
  final bool isDark;
  final Color accent;

  const _StoryTextDialog({
    required this.initialText,
    required this.isDark,
    required this.accent,
  });

  @override
  State<_StoryTextDialog> createState() => _StoryTextDialogState();
}

class _StoryTextDialogState extends State<_StoryTextDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();

    _controller = TextEditingController(text: widget.initialText);
    _controller.selection = TextSelection.fromPosition(
      TextPosition(offset: _controller.text.length),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: 20,
        vertical: 24,
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
        decoration: BoxDecoration(
          color: widget.isDark ? const Color(0xFF171717) : Colors.white,
          borderRadius: BorderRadius.circular(25),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(
                  'Add caption',
                  style: TextStyle(
                    color: widget.isDark ? Colors.white : Colors.black,
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(
                    Icons.close_rounded,
                    color: widget.isDark ? Colors.white70 : Colors.black54,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controller,
              autofocus: true,
              maxLines: 5,
              minLines: 2,
              maxLength: 500,
              textCapitalization: TextCapitalization.sentences,
              keyboardType: TextInputType.multiline,
              style: TextStyle(
                color: widget.isDark ? Colors.white : Colors.black,
                fontSize: 17,
              ),
              decoration: InputDecoration(
                hintText: 'Write a caption...',
                hintStyle: TextStyle(
                  color: widget.isDark ? Colors.white38 : Colors.black38,
                ),
                filled: true,
                fillColor: widget.isDark
                    ? Colors.white.withOpacity(0.06)
                    : Colors.black.withOpacity(0.04),
                contentPadding: const EdgeInsets.all(15),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(17),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(17),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(17),
                  borderSide: BorderSide(
                    color: widget.accent.withOpacity(0.6),
                    width: 1.5,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: () {
                  Navigator.of(context).pop(_controller.text.trim());
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: widget.accent,
                  foregroundColor: widget.isDark ? Colors.black : Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15),
                  ),
                ),
                child: const Text(
                  'Done',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
