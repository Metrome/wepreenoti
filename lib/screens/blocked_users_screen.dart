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
          ? const Center(child: Text("Please log in"))
          : StreamBuilder<DocumentSnapshot>(
              stream: FirebaseFirestore.instance.collection('users').doc(uid).snapshots(),
              builder: (context, snapshot) {
                if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
                
                final blockedIds = List<String>.from(snapshot.data!.get('blockedUsers') ?? []);
                if (blockedIds.isEmpty) return const Center(child: Text("No blocked users"));

                return ListView.builder(
                  itemCount: blockedIds.length,
                  itemBuilder: (context, index) {
                    final targetId = blockedIds[index];
                    return FutureBuilder<DocumentSnapshot>(
                      future: FirebaseFirestore.instance.collection('users').doc(targetId).get(),
                      builder: (context, userSnap) {
                        if (!userSnap.hasData) return const ListTile(title: Text("Loading..."));
                        final data = userSnap.data!.data() as Map<String, dynamic>? ?? {};
                        
                        return ListTile(
                          leading: CircleAvatar(
                            backgroundImage: data['profilePic'] != null && data['profilePic'].toString().isNotEmpty
                                ? NetworkImage(data['profilePic'])
                                : null,
                            child: data['profilePic'] == null || data['profilePic'].toString().isEmpty
                                ? const Icon(Icons.person)
                                : null,
                          ),
                          title: Text(data['fullName'] ?? "Unknown User", style: TextStyle(color: isDark ? Colors.white : Colors.black)),
                          trailing: TextButton(
                            onPressed: () => DatabaseService().unblockUser(uid, targetId),
                            child: const Text("Unblock", style: TextStyle(color: Colors.red)),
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
