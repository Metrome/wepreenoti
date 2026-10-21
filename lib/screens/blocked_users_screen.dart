
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/databaseservice.dart';

class BlockedUsersScreen extends StatelessWidget {
  const BlockedUsersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final uid = FirebaseAuth.instance.currentUser?.uid;

    return Container(
      decoration: BoxDecoration(
        gradient: isDark ? null : ThemeProvider.lightGradient,
        color: isDark ? Colors.black : null,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('Blocked Users'),
          backgroundColor: Colors.transparent,
          elevation: 0,
        ),
        body: uid == null
            ? const Center(child: Text('Please log in'))
            : StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('users')
              .doc(uid)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Center(
                child: Text('Unable to load blocked users.'),
              );
            }

            if (snapshot.connectionState ==
                ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Center(
                child: CircularProgressIndicator(
                  color: ThemeProvider.peach,
                ),
              );
            }

            if (!snapshot.hasData ||
                !snapshot.data!.exists) {
              return const Center(
                child: Text('No blocked users'),
              );
            }

            // Safely handle a missing or incorrectly typed field.
            final userData = snapshot.data!.data() ?? {};
            final rawBlockedUsers = userData['blockedUsers'];

            final blockedIds = rawBlockedUsers is List
                ? rawBlockedUsers
                .whereType<String>()
                .where((id) => id.isNotEmpty)
                .toList()
                : <String>[];

            if (blockedIds.isEmpty) {
              return const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.block,
                      size: 48,
                      color: Colors.grey,
                    ),
                    SizedBox(height: 12),
                    Text('No blocked users'),
                  ],
                ),
              );
            }

            return ListView.builder(
              itemCount: blockedIds.length,
              itemBuilder: (context, index) {
                final targetId = blockedIds[index];

                return FutureBuilder<
                    DocumentSnapshot<Map<String, dynamic>>>(
                  key: ValueKey(targetId),
                  future: FirebaseFirestore.instance
                      .collection('users')
                      .doc(targetId)
                      .get(),
                  builder: (context, userSnap) {
                    if (userSnap.hasError) {
                      return const ListTile(
                        leading: Icon(Icons.person_off),
                        title: Text('Unable to load user'),
                      );
                    }

                    if (userSnap.connectionState ==
                        ConnectionState.waiting &&
                        !userSnap.hasData) {
                      return const ListTile(
                        leading: CircularProgressIndicator(
                          color: ThemeProvider.peach,
                        ),
                        title: Text('Loading user...'),
                      );
                    }

                    if (!userSnap.hasData ||
                        !userSnap.data!.exists) {
                      return ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.person),
                        ),
                        title: const Text('Unknown User'),
                        trailing: TextButton(
                          onPressed: () async {
                            try {
                              await DatabaseService()
                                  .unblockUser(uid, targetId);
                            } catch (e) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context)
                                  .showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Could not unblock this user.',
                                  ),
                                ),
                              );
                            }
                          },
                          child: const Text(
                            'Unblock',
                            style: TextStyle(color: Colors.red),
                          ),
                        ),
                      );
                    }

                    final data = userSnap.data!.data() ?? {};
                    final photo =
                        data['profilePic']?.toString() ?? '';
                    final name =
                        data['fullName']?.toString() ??
                            'Unknown User';

                    return ListTile(
                      leading: CircleAvatar(
                        backgroundImage: photo.isNotEmpty
                            ? NetworkImage(photo)
                            : null,
                        child: photo.isEmpty
                            ? const Icon(Icons.person)
                            : null,
                      ),
                      title: Text(
                        name,
                        style: TextStyle(
                          color: isDark
                              ? Colors.white
                              : Colors.black,
                        ),
                      ),
                      trailing: TextButton(
                        onPressed: () async {
                          try {
                            await DatabaseService()
                                .unblockUser(uid, targetId);

                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context)
                                .showSnackBar(
                              const SnackBar(
                                content: Text('User unblocked.'),
                              ),
                            );
                          } catch (e) {
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context)
                                .showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Could not unblock this user.',
                                ),
                              ),
                            );
                          }
                        },
                        child: const Text(
                          'Unblock',
                          style: TextStyle(color: Colors.red),
                        ),
                      ),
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
