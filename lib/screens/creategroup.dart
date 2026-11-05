import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';

import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/cloudinary_uploader.dart';

class CreateGroupScreen extends StatefulWidget {
  final String? groupId;

  const CreateGroupScreen({
    this.groupId,
    Key? key,
  }) : super(key: key);

  @override
  State<CreateGroupScreen> createState() => _CreateGroupScreenState();
}

class _CreateGroupScreenState extends State<CreateGroupScreen> {
  bool get isEditing => widget.groupId != null;

  String _groupType = "private";
  String _selectedCategory = "General";
  final TextEditingController _customCategoryCtrl = TextEditingController();
  bool _limitMembers = false;
  int _maxMembers = 100;

  String? _currentPicUrl;
  int? _initialMaxMembers;

  List<String> _currentMembers = [];

  final _groupNameCtrl = TextEditingController();
  final _groupHandleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _linkCtrl = TextEditingController();
  final _maxMembersCtrl = TextEditingController(text: '100');

  File? _imageFile;
  bool _isLoading = false;

  final List<String> categories = [
    'General',
    'Club/Society',
    'Design',
    'Tech',
    'Food',
    'Football',
    'Music',
    'Fashion',
    'Custom',
  ];

  @override
  void initState() {
    super.initState();

    if (isEditing) {
      _loadExistingGroup();
    }
  }

  @override
  void dispose() {
    _groupNameCtrl.dispose();
    _groupHandleCtrl.dispose();
    _descCtrl.dispose();
    _linkCtrl.dispose();
    _maxMembersCtrl.dispose();
    _customCategoryCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadExistingGroup() async {
    final doc = await FirebaseFirestore.instance
        .collection('groups')
        .doc(widget.groupId)
        .get();

    if (!doc.exists || !mounted) return;

    final data = doc.data()!;

    setState(() {
      _groupNameCtrl.text = data['realGroupName'] ?? data['groupName'] ?? '';
      _groupHandleCtrl.text = data['groupHandle'] ?? '';
      _descCtrl.text = data['description'] ?? '';
      _linkCtrl.text = data['link'] ?? '';

      _groupType = data['type'] ?? 'private';

      final savedCategory = (data['category'] ?? 'General').toString().trim();

      if (categories.contains(savedCategory)) {
        _selectedCategory = savedCategory;
        _customCategoryCtrl.clear();
      } else {
        _selectedCategory = 'Custom';
        _customCategoryCtrl.text = savedCategory;
      }

      _limitMembers = data['limitMembers'] == true;

      if (_limitMembers) {
        _maxMembers = (data['maxMembers'] is num)
            ? (data['maxMembers'] as num).toInt()
            : int.tryParse('${data['maxMembers']}') ?? 100;
        _maxMembersCtrl.text = _maxMembers.toString();
      }

      _currentPicUrl = data['groupPic'];

      _currentMembers = List<String>.from(data['members'] ?? <String>[]);
    });

    if (_limitMembers) {
      _initialMaxMembers = _maxMembers;
    }
  }

  Future<void> _pickImage() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 95,
      );
      if (picked == null || !mounted) return;

      final cropped = await ImageCropper().cropImage(
        sourcePath: picked.path,
        aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
        maxWidth: 1024,
        maxHeight: 1024,
        compressFormat: ImageCompressFormat.jpg,
        compressQuality: 90,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Crop Group Photo',
            toolbarColor: const Color(0xFF171717),
            toolbarWidgetColor: Colors.white,
            activeControlsWidgetColor: ThemeProvider.peach,
            initAspectRatio: CropAspectRatioPreset.square,
            lockAspectRatio: true,
            cropStyle: CropStyle.rectangle,
          ),
          IOSUiSettings(
            title: 'Crop Group Photo',
            doneButtonTitle: 'Use Photo',
            cancelButtonTitle: 'Cancel',
            aspectRatioLockEnabled: true,
            resetAspectRatioEnabled: false,
            cropStyle: CropStyle.rectangle,
          ),
        ],
      );

      // Canceling the crop leaves the current group photo unchanged.
      if (cropped == null || !mounted) return;
      setState(() => _imageFile = File(cropped.path));
    } catch (e) {
      debugPrint('Group photo cropping failed: $e');
      if (mounted) _showMessage('Could not crop the photo. Please try again.');
    }
  }

  Future<bool> _isGroupHandleAvailable(String handle) async {
    final normalizedHandle = handle.trim().toLowerCase();

    final query = await FirebaseFirestore.instance
        .collection('groups')
        .where('groupHandle', isEqualTo: normalizedHandle)
        .limit(1)
        .get();

    if (!isEditing) return query.docs.isEmpty;
    if (query.docs.isEmpty) return true;
    return query.docs.first.id == widget.groupId;
  }

  Future<void> _saveGroup() async {
    FocusScope.of(context).unfocus();

    final groupName = _groupNameCtrl.text.trim();
    final handle = _groupHandleCtrl.text.trim().toLowerCase();

    if (groupName.isEmpty) {
      _showMessage('Please enter a group name.');
      return;
    }

    if (handle.isEmpty) {
      _showMessage('Please create a group handle.');
      return;
    }
    if (handle.length < 3) {
      _showMessage('Group handles must be at least 3 characters.');
      return;
    }
    if (handle.length > 30) {
      _showMessage('Group handles can be up to 30 characters.');
      return;
    }
    if (!RegExp(r'^[a-z0-9_]+$').hasMatch(handle)) {
      _showMessage(
          'Group handles can only contain lowercase letters, numbers, and underscores.');
      return;
    }

    final categoryToSave = _selectedCategory == 'Custom'
        ? _customCategoryCtrl.text.trim()
        : _selectedCategory;

    if (categoryToSave.isEmpty) {
      _showMessage('Please enter your custom group category.');
      return;
    }

    if (categoryToSave.length > 40) {
      _showMessage('Group categories can be up to 40 characters.');
      return;
    }

// Only private and anonymous groups can have a membership cap.
// Validate the text directly so an empty/invalid field cannot silently
// reuse a previously valid value.
    if (_groupType != 'public' && _limitMembers) {
      final parsedLimit = int.tryParse(_maxMembersCtrl.text.trim());
      if (parsedLimit == null || parsedLimit < 3) {
        _showMessage('Maximum members must be at least 3.');
        return;
      }
      _maxMembers = parsedLimit;
    }

    if (isEditing && _limitMembers && _maxMembers < _currentMembers.length) {
      final toRemove = await _showMemberSelectionDialog();

      if (toRemove != null && toRemove.isNotEmpty) {
        for (final uid in toRemove) {
          _currentMembers.remove(uid);

          await _notifyUserRemoved(
            uid,
            _groupNameCtrl.text.trim(),
          );
        }
      } else if (toRemove == null) {
        return;
      }

// Do not save a cap smaller than the remaining member count.
      if (_currentMembers.length > _maxMembers) {
        _showMessage('Remove enough members to meet the new limit.');
        return;
      }
    }

    if (!mounted) return;

    setState(() {
      _isLoading = true;
    });

    try {
      final handleAvailable = await _isGroupHandleAvailable(handle);
      if (!handleAvailable) {
        _showMessage(
            '@$handle is already taken. Please choose another handle.');
        return;
      }

      String imageUrl = _currentPicUrl ?? '';

      if (_imageFile != null) {
        final Uint8List bytes = await _imageFile!.readAsBytes();

        imageUrl =
            await CloudinaryUploader.uploadMedia(bytes, 'image') ?? imageUrl;
      }

      final Map<String, dynamic> data = {
        'groupName': _groupType == 'anonymous' ? 'Anonymous' : groupName,
        'realGroupName': groupName,
        'groupHandle': handle,
        'description': _descCtrl.text.trim(),
        'link': _linkCtrl.text.trim(),
        'type': _groupType,
        'category': categoryToSave,
        'limitMembers': _groupType == 'public' ? false : _limitMembers,
        if (_groupType != 'public' && _limitMembers) 'maxMembers': _maxMembers,
        'groupPic': imageUrl,
        'needsApproval': _groupType != 'public',
        if (isEditing) 'members': _currentMembers,
      };

      if (isEditing) {
        await FirebaseFirestore.instance
            .collection('groups')
            .doc(widget.groupId)
            .update(data);
      } else {
        final user = FirebaseAuth.instance.currentUser!;

// Diagnostic: run each write separately to identify which rule fails.
// If the second write fails, the group already exists. Avoid retrying
// creation with the same handle until the permissions are corrected.
        final db = FirebaseFirestore.instance;
        final groupRef = db.collection('groups').doc();
        final userRef = db.collection('users').doc(user.uid);

        debugPrint('GROUP CREATE: starting for UID ${user.uid}, '
            'group ID ${groupRef.id}');
        try {
          await groupRef.set({
            ...data,
            'adminId': user.uid,
            'members': [user.uid],
            'createdAt': FieldValue.serverTimestamp(),
            'lastMessage': '',
          });
          debugPrint('GROUP CREATE: SUCCESS (${groupRef.id})');
        } on FirebaseException catch (e) {
          debugPrint('GROUP CREATE FAILED: ${e.code} ${e.message}');
          rethrow;
        }

        try {
          await userRef.update({
            'groups': FieldValue.arrayUnion([groupRef.id]),
          });
          debugPrint('USER PROFILE UPDATE: SUCCESS (${userRef.path})');
        } on FirebaseException catch (e) {
          debugPrint('USER PROFILE UPDATE FAILED: ${e.code} ${e.message} '
              '(profile: ${userRef.path}, group: ${groupRef.id})');
          rethrow;
        }
      }

      if (!mounted) return;

      if (isEditing) {
        Navigator.pop(context);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(
                  Icons.check_circle_rounded,
                  color: Colors.white,
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Group created successfully!',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).brightness == Brightness.dark
                          ? Colors.white
                          : Colors.black,
                    ),
                  ),
                ),
              ],
            ),
            backgroundColor: const Color(0xFF252525),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 3),
            margin: const EdgeInsets.all(16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        );

        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        _showMessage('Error: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<List<String>?> _showMemberSelectionDialog() async {
    List<String> selectedUsers = [];

    final int excess = _currentMembers.length - _maxMembers;

    final currentUser = FirebaseAuth.instance.currentUser!;

    return showDialog<List<String>>(
      context: context,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;

        final background = isDark ? const Color(0xFF171717) : Colors.white;

        final textColor = isDark ? Colors.white : Colors.black;

        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: background,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              title: Text(
                'Reduce Members',
                style: TextStyle(
                  color: textColor,
                  fontWeight: FontWeight.w800,
                ),
              ),
              content: SizedBox(
                width: double.maxFinite,
                height: 420,
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: ThemeProvider.peach.withOpacity(.15),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            color: isDark ? ThemeProvider.peach : Colors.black,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Select at least $excess member${excess == 1 ? '' : 's'} to remove.',
                              style: TextStyle(
                                color: textColor,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.builder(
                        itemCount: _currentMembers.length,
                        itemBuilder: (context, i) {
                          final uid = _currentMembers[i];

                          if (uid == currentUser.uid) {
                            return const SizedBox.shrink();
                          }

                          return FutureBuilder<DocumentSnapshot>(
                            future: FirebaseFirestore.instance
                                .collection('users')
                                .doc(uid)
                                .get(),
                            builder: (context, snap) {
                              if (!snap.hasData) {
                                return const ListTile(
                                  title: Text('Loading...'),
                                );
                              }

                              final userData =
                              snap.data!.data() as Map<String, dynamic>?;

                              final name = userData?['name'] ?? 'Unknown';

                              return CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  name,
                                  style: TextStyle(
                                    color: textColor,
                                  ),
                                ),
                                value: selectedUsers.contains(uid),
                                activeColor: Colors.black,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                onChanged: (value) {
                                  setStateDialog(() {
                                    if (value == true) {
                                      selectedUsers.add(uid);
                                    } else {
                                      selectedUsers.remove(uid);
                                    }
                                  });
                                },
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, null),
                  child: Text(
                    'Cancel',
                    style: TextStyle(
                      color: textColor.withOpacity(.65),
                    ),
                  ),
                ),
                ElevatedButton(
                  onPressed: selectedUsers.length >= excess
                      ? () => Navigator.pop(
                    context,
                    selectedUsers,
                  )
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.black,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.grey.withOpacity(.25),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text('Remove Selected'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _notifyUserRemoved(
      String uid,
      String groupName,
      ) async {
    await FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('notifications')
        .add({
      'type': 'group_removal',
      'message': 'You were removed from $groupName',
      'timestamp': FieldValue.serverTimestamp(),
      'isRead': false,
    });

    await FirebaseFirestore.instance.collection('users').doc(uid).update({
      'groups': FieldValue.arrayRemove([widget.groupId]),
    });
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final backgroundColor =
    isDark ? const Color(0xFF0E0E0E) : const Color(0xFFF7F5F2);

    final cardColor = isDark ? const Color(0xFF171717) : Colors.white;

    final textColor = isDark ? Colors.white : const Color(0xFF111111);

    final secondaryColor = isDark ? Colors.white60 : Colors.black54;

    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: AppBar(
        backgroundColor: backgroundColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(
            Icons.arrow_back_ios_new_rounded,
            color: textColor,
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          isEditing ? 'Edit Group' : 'Create Group',
          style: TextStyle(
            color: textColor,
            fontSize: 21,
            fontWeight: FontWeight.w800,
            letterSpacing: -.4,
          ),
        ),
        centerTitle: false,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            18,
            8,
            18,
            32,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildIntro(
                textColor,
                secondaryColor,
              ),
              const SizedBox(height: 24),
              _buildSection(
                title: 'Group photo',
                subtitle: 'Give your group a recognizable identity.',
                icon: Icons.photo_camera_outlined,
                textColor: textColor,
                secondaryColor: secondaryColor,
                child: _buildPhotoPicker(
                  isDark,
                  cardColor,
                  textColor,
                ),
              ),
              const SizedBox(height: 18),
              _buildSection(
                title: 'Group type',
                subtitle: 'Choose how people can discover and join.',
                icon: Icons.groups_2_outlined,
                textColor: textColor,
                secondaryColor: secondaryColor,
                child: _buildGroupTypes(
                  isDark,
                  cardColor,
                  textColor,
                  secondaryColor,
                ),
              ),
              const SizedBox(height: 18),
              _buildSection(
                title: 'Category',
                subtitle: 'Help people understand what your group is about.',
                icon: Icons.grid_view_rounded,
                textColor: textColor,
                secondaryColor: secondaryColor,
                child: _buildCategories(
                  isDark,
                  textColor,
                ),
              ),
              const SizedBox(height: 18),
              _buildSection(
                title: 'Basic information',
                subtitle: 'Tell people a little about your group.',
                icon: Icons.edit_note_rounded,
                textColor: textColor,
                secondaryColor: secondaryColor,
                child: Column(
                  children: [
                    _buildTextField(
                      controller: _groupNameCtrl,
                      label: 'Display name',
                      hint: 'Your group name',
                      icon: Icons.groups_outlined,
                      isDark: isDark,
                      textColor: textColor,
                    ),
                    const SizedBox(height: 14),
                    _buildTextField(
                      controller: _groupHandleCtrl,
                      label: 'Group handle',
                      hint: 'my_group',
                      icon: Icons.alternate_email_rounded,
                      isDark: isDark,
                      textColor: textColor,
                    ),
                    const SizedBox(height: 7),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(
                          'Your handle must be unique. Use lowercase letters, numbers, and underscores.',
                          style: TextStyle(
                              color: secondaryColor,
                              fontSize: 11.5,
                              height: 1.3),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _buildTextField(
                      controller: _descCtrl,
                      label: 'Description',
                      hint: 'What is this group about?',
                      icon: Icons.notes_rounded,
                      isDark: isDark,
                      textColor: textColor,
                      maxLines: 4,
                    ),
                    const SizedBox(height: 14),
                    _buildTextField(
                      controller: _linkCtrl,
                      label: 'Website',
                      hint: 'www.groupwebsite.com',
                      icon: Icons.link_rounded,
                      isDark: isDark,
                      textColor: textColor,
                      keyboardType: TextInputType.url,
                    ),
                  ],
                ),
              ),
              if (_groupType != "public") ...[
                const SizedBox(height: 18),
                _buildSection(
                  title: 'Membership',
                  subtitle: 'Control how many people can belong to this group.',
                  icon: Icons.people_outline_rounded,
                  textColor: textColor,
                  secondaryColor: secondaryColor,
                  child: _buildMembership(
                    isDark,
                    cardColor,
                    textColor,
                    secondaryColor,
                  ),
                ),
              ],
              const SizedBox(height: 26),
              _buildSaveButton(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIntro(
      Color textColor,
      Color secondaryColor,
      ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          isEditing ? 'Make your group feel fresh.' : 'Build your community.',
          style: TextStyle(
            color: textColor,
            fontSize: 27,
            fontWeight: FontWeight.w900,
            letterSpacing: -.8,
          ),
        ),
        const SizedBox(height: 7),
        Text(
          isEditing
              ? 'Update the details and settings for your group.'
              : 'Set up your group and start bringing people together.',
          style: TextStyle(
            color: secondaryColor,
            fontSize: 14.5,
            height: 1.4,
          ),
        ),
      ],
    );
  }

  Widget _buildSection({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color textColor,
    required Color secondaryColor,
    required Widget child,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final cardColor = isDark ? const Color(0xFF171717) : Colors.white;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: isDark
              ? Colors.white.withOpacity(.07)
              : Colors.black.withOpacity(.055),
        ),
        boxShadow: isDark
            ? []
            : [
          BoxShadow(
            color: Colors.black.withOpacity(.035),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: ThemeProvider.peach.withOpacity(.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  icon,
                  size: 20,
                  color: isDark ? ThemeProvider.peach : Colors.black,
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
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: secondaryColor,
                        fontSize: 12.5,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 17),
          child,
        ],
      ),
    );
  }

  Widget _buildPhotoPicker(
      bool isDark,
      Color cardColor,
      Color textColor,
      ) {
    return Center(
      child: GestureDetector(
        onTap: _pickImage,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 112,
              height: 112,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDark
                    ? Colors.white.withOpacity(.06)
                    : const Color(0xFFF0EFEC),
                border: Border.all(
                  color: isDark ? Colors.white12 : Colors.black12,
                  width: 2,
                ),
                image: _imageFile != null
                    ? DecorationImage(
                  image: FileImage(_imageFile!),
                  fit: BoxFit.cover,
                )
                    : (_currentPicUrl != null && _currentPicUrl!.isNotEmpty
                    ? DecorationImage(
                  image: NetworkImage(
                    _currentPicUrl!,
                  ),
                  fit: BoxFit.cover,
                )
                    : null),
              ),
              child: (_imageFile == null &&
                  (_currentPicUrl == null || _currentPicUrl!.isEmpty))
                  ? Icon(
                Icons.groups_rounded,
                size: 48,
                color: textColor.withOpacity(.25),
              )
                  : null,
            ),
            Positioned(
              right: -2,
              bottom: 2,
              child: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Colors.black,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: cardColor,
                    width: 3,
                  ),
                ),
                child: const Icon(
                  Icons.camera_alt_rounded,
                  color: Colors.white,
                  size: 18,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupTypes(
      bool isDark,
      Color cardColor,
      Color textColor,
      Color secondaryColor,
      ) {
    return Column(
      children: [
        _groupTypeCard(
          type: 'private',
          title: 'Private',
          description: 'Only approved members can join.',
          icon: Icons.lock_rounded,
          isDark: isDark,
          textColor: textColor,
          secondaryColor: secondaryColor,
        ),
        const SizedBox(height: 10),
        _groupTypeCard(
          type: 'public',
          title: 'Public',
          description: 'Anyone can discover and join.',
          icon: Icons.public_rounded,
          isDark: isDark,
          textColor: textColor,
          secondaryColor: secondaryColor,
        ),
        const SizedBox(height: 10),
        _groupTypeCard(
          type: 'anonymous',
          title: 'Anonymous',
          description: 'Members interact without showing the group name.',
          icon: Icons.visibility_off_rounded,
          isDark: isDark,
          textColor: textColor,
          secondaryColor: secondaryColor,
        ),
      ],
    );
  }

  Widget _groupTypeCard({
    required String type,
    required String title,
    required String description,
    required IconData icon,
    required bool isDark,
    required Color textColor,
    required Color secondaryColor,
  }) {
    final selected = _groupType == type;

    return GestureDetector(
      onTap: () {
        setState(() {
          _groupType = type;

          if (type == 'public') {
            _limitMembers = false;
          } else {
            _limitMembers = true;
          }
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: selected
              ? ThemeProvider.peach.withOpacity(
            isDark ? .14 : .16,
          )
              : (isDark
              ? Colors.white.withOpacity(.035)
              : const Color(0xFFF8F8F7)),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? (isDark ? ThemeProvider.peach : Colors.black)
                : (isDark
                ? Colors.white.withOpacity(.07)
                : Colors.black.withOpacity(.07)),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: selected
                    ? (isDark ? ThemeProvider.peach : Colors.black)
                    : (isDark ? Colors.white.withOpacity(.08) : Colors.white),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(
                icon,
                color: selected
                    ? (isDark ? Colors.black : Colors.white)
                    : secondaryColor,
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
                      fontWeight: FontWeight.w800,
                      fontSize: 14.5,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    description,
                    style: TextStyle(
                      color: secondaryColor,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 23,
              height: 23,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? Colors.black : Colors.transparent,
                border: Border.all(
                  color:
                  selected ? Colors.black : secondaryColor.withOpacity(.35),
                  width: 1.5,
                ),
              ),
              child: selected
                  ? const Icon(
                Icons.check_rounded,
                size: 15,
                color: Colors.white,
              )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategories(
      bool isDark,
      Color textColor,
      ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 42,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: categories.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final category = categories[index];
              final selected = category == _selectedCategory;

              return GestureDetector(
                onTap: () {
                  setState(() {
                    _selectedCategory = category;
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: selected
                        ? (isDark ? ThemeProvider.peach : Colors.black)
                        : (isDark
                        ? Colors.white.withOpacity(.06)
                        : const Color(0xFFF2F1EF)),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(
                      color: selected
                          ? (isDark ? ThemeProvider.peach : Colors.black)
                          : (isDark ? Colors.white12 : Colors.black12),
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    category,
                    style: TextStyle(
                      color: selected
                          ? (isDark ? Colors.black : Colors.white)
                          : textColor,
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        if (_selectedCategory == 'Custom') ...[
          const SizedBox(height: 14),
          _buildTextField(
            controller: _customCategoryCtrl,
            label: 'Your category',
            hint: 'e.g. Photography, Gaming, Robotics',
            icon: Icons.add_circle_outline_rounded,
            isDark: isDark,
            textColor: textColor,
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              'Create your own category (up to 40 characters).',
              style: TextStyle(
                color: textColor.withOpacity(.55),
                fontSize: 11.5,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    required bool isDark,
    required Color textColor,
    int maxLines = 1,
    TextInputType? keyboardType,
  }) {
    final fillColor =
    isDark ? Colors.white.withOpacity(.045) : const Color(0xFFF8F8F7);

    return TextField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: keyboardType,
      style: TextStyle(
        color: textColor,
        fontSize: 14,
      ),
      cursorColor: isDark ? ThemeProvider.peach : Colors.black,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: TextStyle(
          color: textColor.withOpacity(.65),
          fontSize: 13,
        ),
        hintStyle: TextStyle(
          color: textColor.withOpacity(.32),
          fontSize: 13,
        ),
        prefixIcon: Padding(
          padding: EdgeInsets.only(
            left: 13,
            right: maxLines > 1 ? 4 : 8,
            top: maxLines > 1 ? 10 : 0,
          ),
          child: Icon(
            icon,
            color: textColor.withOpacity(.5),
            size: 20,
          ),
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 45,
        ),
        filled: true,
        fillColor: fillColor,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 15,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(15),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(15),
          borderSide: BorderSide(
            color: isDark
                ? Colors.white.withOpacity(.06)
                : Colors.black.withOpacity(.05),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(15),
          borderSide: BorderSide(
            color: isDark ? ThemeProvider.peach : Colors.black,
            width: 1.4,
          ),
        ),
      ),
    );
  }

  Widget _buildMembership(
      bool isDark,
      Color cardColor,
      Color textColor,
      Color secondaryColor,
      ) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: 13,
            vertical: 12,
          ),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withOpacity(.045)
                : const Color(0xFFF8F8F7),
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: ThemeProvider.peach.withOpacity(.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.group_rounded,
                  color: isDark ? ThemeProvider.peach : Colors.black,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Limit members',
                      style: TextStyle(
                        color: textColor,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Set a maximum group size.',
                      style: TextStyle(
                        color: secondaryColor,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: _limitMembers,
                activeColor: isDark ? ThemeProvider.peach : Colors.black,
                onChanged: (value) {
                  setState(() {
                    _limitMembers = value;
                  });
                },
              ),
            ],
          ),
        ),
        if (_limitMembers) ...[
          const SizedBox(height: 12),

          _buildTextField(
            controller: _maxMembersCtrl,
            label: 'Maximum members',
            hint: '100',
            icon: Icons.numbers_rounded,
            isDark: isDark,
            textColor: textColor,
            keyboardType: TextInputType.number,
          ),

          const SizedBox(height: 7),

          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Minimum 3 members • Entered: ${_maxMembersCtrl.text.trim().isEmpty ? '—' : _maxMembersCtrl.text.trim()}',
              style: TextStyle(
                color: secondaryColor,
                fontSize: 11.5,
              ),
            ),
          ),

// Keep the value synchronized with the text field.
          Builder(
            builder: (context) {
              _maxMembersCtrl.removeListener(
                _maxMembersListener,
              );
              _maxMembersCtrl.addListener(
                _maxMembersListener,
              );

              return const SizedBox.shrink();
            },
          ),
        ],
      ],
    );
  }

  void _maxMembersListener() {
    final value = int.tryParse(_maxMembersCtrl.text);

    if (value != null && value >= 3) {
      if (_maxMembers != value && mounted) {
        setState(() {
          _maxMembers = value;
        });
      }
    }
  }

  Widget _buildSaveButton() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SizedBox(
      width: double.infinity,
      height: 56,
      child: ElevatedButton(
        onPressed: _isLoading ? null : _saveGroup,
        style: ElevatedButton.styleFrom(
          backgroundColor: isDark ? ThemeProvider.peach : Colors.black,
          foregroundColor: isDark ? Colors.black : Colors.white,
          disabledBackgroundColor: Colors.grey.withOpacity(.3),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: _isLoading
              ? SizedBox(
            key: const ValueKey('loading'),
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: isDark ? Colors.black : Colors.white,
            ),
          )
              : Row(
            key: const ValueKey('button'),
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                isEditing ? Icons.check_rounded : Icons.add_rounded,
                size: 21,
              ),
              const SizedBox(width: 8),
              Text(
                isEditing ? 'Save Changes' : 'Create Group',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
