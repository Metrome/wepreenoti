import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/loginscreen.dart';
import 'package:wepree_beta_3/services/account_storage.dart';
import 'package:wepree_beta_3/services/account_session_service.dart';
import 'package:wepree_beta_3/screens/homescreen.dart';

class SwitchAccountsScreen extends StatefulWidget {
  const SwitchAccountsScreen({super.key});

  @override
  State<SwitchAccountsScreen> createState() => _SwitchAccountsScreenState();
}

class _SwitchAccountsScreenState extends State<SwitchAccountsScreen> {
  List<Map<String, dynamic>> _accounts = [];
  bool _isLoading = true;

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  Color get _textColor => _isDark ? Colors.white : const Color(0xFF242424);
  Color get _secondaryColor => _isDark ? Colors.white60 : Colors.black54;
  Color get _cardColor => _isDark ? const Color(0xFF191919) : Colors.white;

  @override
  void initState() {
    super.initState();
    _loadAccounts();
  }

  Future<void> _loadAccounts() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final currentUser = FirebaseAuth.instance.currentUser;
      if (currentUser != null) {
        // Add the currently signed-in account too, including accounts that
        // existed before the saved-account feature was installed.
        final userDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(currentUser.uid)
            .get();
        final data = userDoc.data() ?? <String, dynamic>{};
        await AccountStorage.saveAccount(
          uid: currentUser.uid,
          email: currentUser.email ?? '',
          name: (data['fullName'] ?? data['name'] ?? currentUser.displayName ??
              currentUser.email ?? 'Wepree account')
              .toString(),
          handle: (data['userHandle'] ?? data['handle'] ?? data['username'] ?? '')
              .toString(),
          profilePic: (data['profilePic'] ?? data['profilePicture'] ??
              currentUser.photoURL ?? '')
              .toString(),
        );
      }
      final accounts = await AccountStorage.getAccounts();
      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _isLoading = false;
      });
    } catch (_) {
      final accounts = await AccountStorage.getAccounts();
      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _isLoading = false;
      });
    }
  }

  Future<void> _addAccount() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoginPage()),
    );
    if (mounted) _loadAccounts();
  }

  Future<void> _switchTo(Map<String, dynamic> account) async {
    final uid = (account['uid'] ?? '').toString();
    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    if (uid.isEmpty) return;
    if (uid == currentUid) {
      Navigator.pop(context);
      return;
    }

    if (mounted) setState(() => _isLoading = true);
    try {
      final switched = await AccountSessionService.switchTo(uid);
      if (!mounted) return;
      if (!switched) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => LoginPage(
              initialEmail: (account['email'] ?? '').toString(),
            ),
          ),
        );
        if (mounted) _loadAccounts();
        return;
      }
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const HomeScreen(title: '')),
            (route) => false,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not switch account: $e')),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _removeAccount(Map<String, dynamic> account) async {
    final uid = (account['uid'] ?? '').toString();
    if (uid.isEmpty) return;
    final isCurrent = FirebaseAuth.instance.currentUser?.uid == uid;
    if (isCurrent) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Log out of this account from Settings to remove it.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _cardColor,
        title: Text('Remove account?', style: TextStyle(color: _textColor)),
        content: Text(
          'Remove ${account['email'] ?? 'this account'} from this device? You can add it again by signing in.',
          style: TextStyle(color: _secondaryColor),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('Cancel', style: TextStyle(color: _secondaryColor)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'Remove',
              style: TextStyle(color: Color(0xFFE06C6C)),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await AccountSessionService.forget(uid);
    await AccountStorage.removeAccount(uid);
    if (mounted) _loadAccounts();
  }

  @override
  Widget build(BuildContext context) {
    final currentUid = FirebaseAuth.instance.currentUser?.uid;

    return Container(
      decoration: BoxDecoration(
        color: _isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF8F6F2),
        gradient: _isDark ? null : ThemeProvider.lightGradient,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: _textColor),
          title: Text(
            'Switch account',
            style: TextStyle(
              color: _textColor,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
            ),
          ),
        ),
        body: SafeArea(
          child: _isLoading
              ? const Center(
            child: CircularProgressIndicator(color: ThemeProvider.peach),
          )
              : RefreshIndicator(
            color: ThemeProvider.peach,
            onRefresh: _loadAccounts,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: _cardColor,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: _isDark
                          ? Colors.white.withOpacity(0.06)
                          : Colors.black.withOpacity(0.04),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          color: ThemeProvider.peach.withOpacity(0.16),
                          borderRadius: BorderRadius.circular(17),
                        ),
                        child: const Icon(
                          Icons.switch_account_rounded,
                          color: ThemeProvider.peach,
                          size: 27,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Your accounts',
                              style: TextStyle(
                                color: _textColor,
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Choose an account or add another one.',
                              style: TextStyle(
                                color: _secondaryColor,
                                fontSize: 12,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'SAVED ACCOUNTS',
                  style: TextStyle(
                    color: _secondaryColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 10),
                if (_accounts.isEmpty)
                  _emptyState()
                else
                  ..._accounts.map((account) {
                    final uid = (account['uid'] ?? '').toString();
                    final isCurrent = uid == currentUid;
                    final name = (account['name'] ?? 'Wepree account').toString();
                    final email = (account['email'] ?? '').toString();
                    final handle = (account['handle'] ?? '').toString();
                    final picture = (account['profilePic'] ?? '').toString();

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: _cardColor,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isCurrent
                              ? ThemeProvider.peach.withOpacity(0.65)
                              : (_isDark
                              ? Colors.white.withOpacity(0.055)
                              : Colors.black.withOpacity(0.035)),
                          width: isCurrent ? 1.4 : 1,
                        ),
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        onTap: () => _switchTo(account),
                        leading: CircleAvatar(
                          radius: 25,
                          backgroundColor: ThemeProvider.peach.withOpacity(0.17),
                          backgroundImage: picture.startsWith('http')
                              ? NetworkImage(picture)
                              : null,
                          child: picture.startsWith('http')
                              ? null
                              : Icon(Icons.person_rounded, color: ThemeProvider.peach),
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _textColor,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            if (isCurrent) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: ThemeProvider.peach.withOpacity(0.16),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: const Text(
                                  'Active',
                                  style: TextStyle(
                                    color: ThemeProvider.peach,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            handle.isNotEmpty ? '@$handle' : email,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: _secondaryColor, fontSize: 12),
                          ),
                        ),
                        trailing: isCurrent
                            ? const Icon(Icons.check_circle_rounded, color: ThemeProvider.peach)
                            : PopupMenuButton<String>(
                          icon: Icon(Icons.more_horiz_rounded, color: _secondaryColor),
                          onSelected: (value) {
                            if (value == 'switch') _switchTo(account);
                            if (value == 'remove') _removeAccount(account);
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'switch', child: Text('Switch to this account')),
                            PopupMenuItem(value: 'remove', child: Text('Remove from device')),
                          ],
                        ),
                      ),
                    );
                  }),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _addAccount,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Add account'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ThemeProvider.peach,
                    side: BorderSide(color: ThemeProvider.peach.withOpacity(0.7)),
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(17),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Saved accounts can switch without a password while their sessions are valid.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _secondaryColor, fontSize: 11, height: 1.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyState() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      decoration: BoxDecoration(
        color: _cardColor,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Icon(Icons.person_add_alt_1_rounded, size: 38, color: ThemeProvider.peach),
          const SizedBox(height: 12),
          Text(
            'No saved accounts yet',
            style: TextStyle(color: _textColor, fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            'Sign in to an account and it will appear here for next time.',
            textAlign: TextAlign.center,
            style: TextStyle(color: _secondaryColor, fontSize: 12, height: 1.5),
          ),
        ],
      ),
    );
  }
}
