import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/creategroup.dart';
import 'package:wepree_beta_3/screens/groupchat.dart';
import 'package:wepree_beta_3/services/groupservice.dart';

class GroupList extends StatefulWidget {
  final Map<String, dynamic>? postData;

  const GroupList({super.key, this.postData});

  @override
  _GroupListState createState() => _GroupListState();
}

class _GroupListState extends State<GroupList> {
  final _groupService = GroupService();
  User? _user;
  late Stream userStream;

  @override
  void initState() {
    super.initState();
    _user = FirebaseAuth.instance.currentUser;
    userStream = _groupService.getUserDoc();
  }

  Future<void> _showJoinDialog() async {
    final ctrl = TextEditingController();
    bool isJoining = false;

    await showDialog(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withOpacity(0.65),
      builder: (dialogContext) {
        final isDark = Theme.of(dialogContext).brightness == Brightness.dark;

        return StatefulBuilder(
          builder: (context, setDialogState) {
            final backgroundColor =
                isDark ? const Color(0xFF171717) : Colors.white;

            final secondaryText = isDark ? Colors.white70 : Colors.black54;

            final fieldBackground =
                isDark ? const Color(0xFF222222) : const Color(0xFFF5F5F5);

            return Dialog(
              backgroundColor: Colors.transparent,
              elevation: 0,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 24,
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: backgroundColor,
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withOpacity(0.08)
                        : Colors.black.withOpacity(0.05),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.25),
                      blurRadius: 35,
                      offset: const Offset(0, 15),
                    ),
                  ],
                ),
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      24,
                      22,
                      24,
                      24,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
// Close button
                        Align(
                          alignment: Alignment.topRight,
                          child: GestureDetector(
                            onTap: () => Navigator.pop(dialogContext),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withOpacity(0.07)
                                    : Colors.black.withOpacity(0.05),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.close_rounded,
                                size: 19,
                                color: isDark ? Colors.white70 : Colors.black54,
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 2),

// Group icon
                        Container(
                          width: 76,
                          height: 76,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                ThemeProvider.peach,
                                ThemeProvider.peach.withOpacity(0.65),
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: ThemeProvider.peach.withOpacity(0.25),
                                blurRadius: 20,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.group_add_rounded,
                            color: Colors.white,
                            size: 36,
                          ),
                        ),

                        const SizedBox(height: 20),

// Title
                        Text(
                          'Join a Group',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),

                        const SizedBox(height: 8),

// Description
                        Text(
                          'Enter the group ID you were given to join the community.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.45,
                            color: secondaryText,
                          ),
                        ),

                        const SizedBox(height: 24),

// Group ID field
                        TextField(
                          controller: ctrl,
                          textInputAction: TextInputAction.done,
                          autocorrect: false,
                          enableSuggestions: false,
                          style: TextStyle(
                            color: isDark ? Colors.white : Colors.black87,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Group ID',
                            hintText: 'Enter group ID',
                            hintStyle: TextStyle(
                              color: isDark ? Colors.white38 : Colors.black38,
                              fontWeight: FontWeight.normal,
                            ),
                            labelStyle: TextStyle(
                              color: isDark ? Colors.white60 : Colors.black54,
                            ),
                            prefixIcon: Container(
                              margin: const EdgeInsets.only(
                                left: 12,
                                right: 8,
                              ),
                              child: Icon(
                                Icons.key_rounded,
                                color: ThemeProvider.peach,
                                size: 22,
                              ),
                            ),
                            prefixIconConstraints: const BoxConstraints(
                              minWidth: 48,
                            ),
                            filled: true,
                            fillColor: fieldBackground,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 17,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18),
                              borderSide: BorderSide.none,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18),
                              borderSide: BorderSide(
                                color: isDark
                                    ? Colors.white.withOpacity(0.06)
                                    : Colors.black.withOpacity(0.05),
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18),
                              borderSide: BorderSide(
                                color: ThemeProvider.peach,
                                width: 1.5,
                              ),
                            ),
                          ),
                          onSubmitted: (_) async {
                            if (ctrl.text.trim().isEmpty || isJoining) {
                              return;
                            }

                            setDialogState(() {
                              isJoining = true;
                            });

                            try {
                              await _groupService.joinGroup(
                                ctrl.text.trim(),
                              );

                              if (!mounted) return;

                              Navigator.pop(dialogContext);

                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: const Row(
                                    children: [
                                      Icon(
                                        Icons.check_circle_rounded,
                                        color: Colors.white,
                                      ),
                                      SizedBox(width: 10),
                                      Text('Successfully joined group'),
                                    ],
                                  ),
                                  behavior: SnackBarBehavior.floating,
                                  backgroundColor: ThemeProvider.peach,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                              );

                              setState(() {});
                            } catch (e) {
                              setDialogState(() {
                                isJoining = false;
                              });

                              if (!mounted) return;

                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Could not join group: $e',
                                  ),
                                  behavior: SnackBarBehavior.floating,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                              );
                            }
                          },
                        ),

                        const SizedBox(height: 22),

// Join button
                        SizedBox(
                          width: double.infinity,
                          height: 54,
                          child: ElevatedButton(
                            onPressed: isJoining || ctrl.text.trim().isEmpty
                                ? null
                                : () async {
                                    setDialogState(() {
                                      isJoining = true;
                                    });

                                    try {
                                      await _groupService.joinGroup(
                                        ctrl.text.trim(),
                                      );

                                      if (!mounted) return;

                                      Navigator.pop(dialogContext);

                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: const Row(
                                            children: [
                                              Icon(
                                                Icons.check_circle_rounded,
                                                color: Colors.white,
                                              ),
                                              SizedBox(width: 10),
                                              Text(
                                                'Successfully joined group',
                                              ),
                                            ],
                                          ),
                                          behavior: SnackBarBehavior.floating,
                                          backgroundColor: ThemeProvider.peach,
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(16),
                                          ),
                                        ),
                                      );

                                      setState(() {});
                                    } catch (e) {
                                      setDialogState(() {
                                        isJoining = false;
                                      });

                                      if (!mounted) return;

                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Could not join group: $e',
                                          ),
                                          behavior: SnackBarBehavior.floating,
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(16),
                                          ),
                                        ),
                                      );
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: ThemeProvider.peach,
                              foregroundColor: Colors.white,
                              disabledBackgroundColor:
                                  isDark ? Colors.white10 : Colors.black12,
                              disabledForegroundColor:
                                  isDark ? Colors.white30 : Colors.black26,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18),
                              ),
                            ),
                            child: isJoining
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.group_add_rounded,
                                        size: 21,
                                      ),
                                      SizedBox(width: 9),
                                      Text(
                                        'Join Group',
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ),

                        const SizedBox(height: 12),

// Cancel
                        TextButton(
                          onPressed: isJoining
                              ? null
                              : () => Navigator.pop(dialogContext),
                          style: TextButton.styleFrom(
                            foregroundColor:
                                isDark ? Colors.white60 : Colors.black54,
                          ),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                            ),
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
      },
    );

    ctrl.dispose();
  }

  String _generatePreviewText(Map<String, dynamic> data) {
    final type = data['type'];

    if (type == 'Posts') {
      return 'New Post:\nGroup Name: ${data['groupName'] ?? 'Unknown'}\n'
          'Group Type: ${data['groupType'] ?? 'public'}\n'
          'Description: ${data['description'] ?? ''}';
    } else if (type == 'Loops') {
      return 'New Loop:\nTitle: ${data['title'] ?? ''}';
    } else if (type == 'Quotes') {
      return 'New Quote:\nTitle: ${data['title'] ?? ''}\nQuote: ${data['text'] ?? ''}';
    }

    return 'New Content';
  }

  Future<void> _sendPollToGroup(
    String groupId,
    Map<String, dynamic> postData,
  ) async {
    final previewText = _generatePreviewText(postData);
    final userName = _user!.displayName ?? _user!.email!;

    await _groupService.sendPoll(
      groupId,
      'Approve this post?',
      [
        {'id': 'yes', 'text': 'Yes'},
        {'id': 'no', 'text': 'No'}
      ],
      previewText,
      postData,
      userName,
      _user!.photoURL ?? '',
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final gradient = isDark ? null : ThemeProvider.lightGradient;

    final isSelectingGroup = widget.postData != null;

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
          title: Text(
            isSelectingGroup ? 'Select Group' : 'Groups',
            style: TextStyle(
              color: isDark ? ThemeProvider.peach : Colors.black,
              fontWeight: FontWeight.bold,
            ),
          ),
          iconTheme: IconThemeData(
            color: isDark ? Colors.white : Colors.black,
          ),
          actions: isSelectingGroup
              ? []
              : [
                  IconButton(
                    icon: const Icon(Icons.add),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const CreateGroupScreen(),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.group_add),
                    onPressed: _showJoinDialog,
                  ),
                ],
        ),
        body: StreamBuilder(
          stream: userStream,
          builder: (context, snap) {
            if (!snap.hasData) {
              return const Center(
                child: CircularProgressIndicator(
                  color: Colors.white,
                ),
              );
            }

            final userDoc = snap.data as DocumentSnapshot?;

            if (userDoc == null || !userDoc.exists) {
              return Center(
                child: Text(
                  'User data not found.',
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              );
            }

            final userData = userDoc.data() as Map<String, dynamic>?;

            final groups = List<String>.from(
              userData?['groups'] ?? [],
            );

            if (groups.isEmpty) {
              return Center(
                child: Text(
                  'No groups.',
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              );
            }

            return ListView.builder(
              itemCount: groups.length,
              itemBuilder: (context, i) {
                final gid = groups[i];

                return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance
                      .collection('groups')
                      .doc(gid)
                      .snapshots(),
                  builder: (context, gsnap) {
                    if (gsnap.connectionState == ConnectionState.waiting) {
                      return ListTile(
                        title: Text(
                          'Loading group...',
                          style: TextStyle(
                            color: isDark ? Colors.white70 : Colors.black54,
                          ),
                        ),
                      );
                    }

                    if (!gsnap.hasData || !gsnap.data!.exists) {
                      return const SizedBox();
                    }

                    final g = gsnap.data!.data()!;

                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor:
                            isDark ? Colors.grey[700] : Colors.grey[200],
                        backgroundImage: g['groupPic'] != null &&
                                g['groupPic'].toString().isNotEmpty
                            ? NetworkImage(
                                g['groupPic'],
                              )
                            : null,
                        child: g['groupPic'] == null ||
                                g['groupPic'].toString().isEmpty
                            ? Icon(
                                Icons.group,
                                color: isDark ? Colors.white : Colors.grey,
                              )
                            : null,
                      ),
                      title: Text(
                        g['groupName'] ?? 'Unnamed Group',
                        style: TextStyle(
                          color: isDark ? Colors.white : Colors.black87,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            g['lastMessage']?.toString() ?? 'No messages yet',
                            style: TextStyle(
                              color: isDark ? Colors.white70 : Colors.black54,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (g['lastMessageTime'] != null)
                            Text(
                              '${DateFormat.yMMMd().format((g['lastMessageTime'] as Timestamp).toDate())} • '
                              '${DateFormat.jm().format((g['lastMessageTime'] as Timestamp).toDate())}',
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? Colors.white54 : Colors.grey,
                              ),
                            ),
                        ],
                      ),
                      onTap: () async {
                        if (isSelectingGroup) {
                          final postData = widget.postData!;

                          postData['groupId'] = gid;

                          postData['groupName'] =
                              g['groupName'] ?? 'Unnamed Group';

                          postData['groupPic'] =
                              (g['groupPic'] ?? '').toString();

                          postData['groupCategory'] =
                              g['category'] ?? 'General';

                          postData['groupType'] = g['type'] ?? 'public';

                          await _sendPollToGroup(
                            gid,
                            postData,
                          );

                          ScaffoldMessenger.of(
                            context,
                          ).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Poll sent to group for approval',
                              ),
                            ),
                          );

                          Navigator.pop(
                            context,
                            {
                              'groupId': gid,
                              'groupName': g['groupName'] ?? 'Unnamed Group',
                              'groupPic': (g['groupPic'] ?? '').toString(),
                              'groupCategory': g['category'] ?? 'General',
                              'groupType': g['type'] ?? 'public',
                            },
                          );
                        } else {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => GroupChatScreen(
                                groupId: gid,
                                userName: _user!.displayName ?? _user!.email!,
                                groupName: g['groupName'] ?? 'Unnamed Group',
                                groupPic: (g['groupPic'] ?? '').toString(),
                                groupType: g['type'] ?? 'public',
                                groupCategory: g['category'] ?? 'General',
                              ),
                            ),
                          );
                        }
                      },
                    );
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }
}
