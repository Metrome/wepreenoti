import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/user_block_service.dart';

class BlockedUsersScreen extends StatelessWidget {
  const BlockedUsersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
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
        body: StreamBuilder<User?>(
          stream: FirebaseAuth.instance.authStateChanges(),
          initialData: FirebaseAuth.instance.currentUser,
          builder: (context, auth) {
            final uid = auth.data?.uid;
            if (uid == null) {
              return const Center(child: Text('Please log in'));
            }
            return _BlockedList(key: ValueKey(uid), uid: uid);
          },
        ),
      ),
    );
  }
}

class _BlockedList extends StatefulWidget {
  const _BlockedList({super.key, required this.uid});
  final String uid;

  @override
  State<_BlockedList> createState() => _BlockedListState();
}

class _BlockedListState extends State<_BlockedList> {
  late Stream<DocumentSnapshot<Map<String, dynamic>>> _stream;

  @override
  void initState() {
    super.initState();
    _stream = _watch();
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> _watch() =>
      FirebaseFirestore.instance.collection('users').doc(widget.uid).snapshots();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          debugPrint('Blocked users: ${snapshot.error}');
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Unable to load blocked users.'),
                TextButton(
                  onPressed: () => setState(() => _stream = _watch()),
                  child: const Text('Retry'),
                ),
              ],
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(color: ThemeProvider.peach),
          );
        }
        if (!snapshot.data!.exists) {
          return const Center(child: Text('Your profile is unavailable.'));
        }
        final ids = UserBlockService.blockedIds(snapshot.data!.data())
            .where((id) => id != widget.uid && !id.contains('/'))
            .toList();
        if (ids.isEmpty) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.block, size: 48, color: Colors.grey),
                SizedBox(height: 12),
                Text('No blocked users'),
              ],
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: ids.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (_, index) => _BlockedUserTile(
            key: ValueKey(ids[index]),
            ownerId: widget.uid,
            targetId: ids[index],
          ),
        );
      },
    );
  }
}

class _BlockedUserTile extends StatefulWidget {
  const _BlockedUserTile({
    super.key,
    required this.ownerId,
    required this.targetId,
  });
  final String ownerId;
  final String targetId;

  @override
  State<_BlockedUserTile> createState() => _BlockedUserTileState();
}

class _BlockedUserTileState extends State<_BlockedUserTile> {
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _profile;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _profile = FirebaseFirestore.instance
        .collection('users').doc(widget.targetId).snapshots();
  }

  ImageProvider<Object>? _photo(Object? raw) {
    final value = (raw ?? '').toString().trim();
    final uri = Uri.tryParse(value);
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty) {
      return NetworkImage(value);
    }
    if (value.startsWith('assets/')) return AssetImage(value);
    return null;
  }

  Future<void> _unblock() async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await UserBlockService().unblockUser(widget.ownerId, widget.targetId);
      // The list stream automatically removes this tile, possibly before
      // the server acknowledges the write.
      if (messenger.mounted &&
          FirebaseAuth.instance.currentUser?.uid == widget.ownerId) {
        messenger.showSnackBar(
          const SnackBar(content: Text('User unblocked.')),
        );
      }
    } on FirebaseException catch (e) {
      debugPrint('Unblock failed: ${e.code}: ${e.message}');
      if (messenger.mounted &&
          FirebaseAuth.instance.currentUser?.uid == widget.ownerId) {
        messenger.showSnackBar(SnackBar(
          content: Text(e.code == 'permission-denied'
              ? 'Permission denied. Check Firestore rules.'
              : 'Could not unblock this user (${e.code}).'),
        ));
      }
    } catch (e) {
      debugPrint('Unblock failed: $e');
      if (messenger.mounted &&
          FirebaseAuth.instance.currentUser?.uid == widget.ownerId) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Could not unblock this user.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _profile,
      builder: (context, snapshot) {
        final data = snapshot.data?.data();
        final name = (data?['fullName'] ?? '').toString().trim();
        final handle = (data?['handle'] ?? '').toString().trim()
            .replaceFirst(RegExp(r'^@'), '');
        final photo = _photo(data?['profilePic']);
        final loading = !snapshot.hasData && !snapshot.hasError;
        final fallbackName = snapshot.hasError
            ? 'Profile unavailable'
            : loading ? 'Loading user...' : 'Unknown User';
        return ListTile(
          leading: CircleAvatar(
            foregroundImage: photo,
            onForegroundImageError: photo == null ? null : (_, __) {},
            child: const Icon(Icons.person),
          ),
          title: Text(name.isNotEmpty ? name : fallbackName,
              maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: handle.isNotEmpty
              ? Text('@$handle', maxLines: 1, overflow: TextOverflow.ellipsis)
              : null,
          // Always allow unblocking, even when profile lookup fails.
          trailing: TextButton(
            onPressed: _busy ? null : _unblock,
            child: _busy
                ? const SizedBox(
              width: 18, height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
                : const Text('Unblock', style: TextStyle(color: Colors.red)),
          ),
        );
      },
    );
  }
}
