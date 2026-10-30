import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wepree_beta_3/helper/helperfunctions.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/screens/blocked_users_screen.dart';
import 'package:wepree_beta_3/screens/loginscreen.dart';
import 'package:wepree_beta_3/screens/switch_accounts_screen.dart';
import 'package:wepree_beta_3/services/account_storage.dart';
import 'package:wepree_beta_3/services/PostService.dart' show PostService;
import '../widgets/postcard.dart';
import 'package:wepree_beta_3/screens/push_notification_diagnostics_screen.dart';

// ============================================================
// SETTINGS SCREEN
// ============================================================

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isLoggingOut = false;

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;

  Color get _backgroundColor =>
      _isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF8F6F2);

  Color get _cardColor => _isDark ? const Color(0xFF191919) : Colors.white;

  Color get _primaryText => _isDark ? Colors.white : const Color(0xFF242424);

  Color get _secondaryText =>
      _isDark ? Colors.white60 : const Color(0xFF858585);

  Color get _accentColor => ThemeProvider.peach;

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();

    return Container(
      decoration: BoxDecoration(
        color: _backgroundColor,
        gradient: _isDark ? null : ThemeProvider.lightGradient,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          leading: IconButton(
            icon: Icon(
              Icons.arrow_back_ios_new_rounded,
              color: _primaryText,
              size: 20,
            ),
            onPressed: () => Navigator.maybePop(context),
          ),
          title: Text(
            'Settings',
            style: TextStyle(
              color: _primaryText,
              fontSize: 23,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
            ),
          ),
          centerTitle: false,
        ),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 36),
            children: [
              _buildWelcomeHeader(),
              const SizedBox(height: 30),
              _buildSectionLabel('PREFERENCES'),
              const SizedBox(height: 12),
              _SettingsCard(
                backgroundColor: _cardColor,
                children: [
                  _SettingsTile(
                    icon: Icons.dark_mode_rounded,
                    title: 'Dark appearance',
                    subtitle: 'Make Wepree easier on your eyes',
                    iconColor: const Color(0xFF9384D9),
                    iconBackground: const Color(0xFF9384D9).withOpacity(0.13),
                    textColor: _primaryText,
                    subtitleColor: _secondaryText,
                    trailing: Switch.adaptive(
                      value: themeProvider.isDark,
                      onChanged: themeProvider.setDark,
                      activeColor: ThemeProvider.peach,
                    ),
                    showArrow: false,
                  ),
                ],
              ),
              const SizedBox(height: 28),
              _buildSectionLabel('YOUR ACCOUNT'),
              const SizedBox(height: 12),
              _SettingsCard(
                backgroundColor: _cardColor,
                children: [
                  _SettingsTile(
                    icon: Icons.person_add_alt_1_rounded,
                    title: 'Add account',
                    subtitle: 'Sign in to another account',
                    iconColor: const Color(0xFF5D9C78),
                    iconBackground: const Color(0xFF5D9C78).withOpacity(0.13),
                    textColor: _primaryText,
                    subtitleColor: _secondaryText,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const LoginPage(),
                        ),
                      );
                    },
                  ),
                  _buildTileDivider(),
                  _SettingsTile(
                    icon: Icons.swap_horiz_rounded,
                    title: 'Switch account',
                    subtitle: 'Manage your signed-in accounts',
                    iconColor: const Color(0xFF5997D5),
                    iconBackground: const Color(0xFF5997D5).withOpacity(0.13),
                    textColor: _primaryText,
                    subtitleColor: _secondaryText,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const SwitchAccountsScreen(),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 28),
              _buildSectionLabel('YOUR ACTIVITY'),
              const SizedBox(height: 12),
              _SettingsCard(
                backgroundColor: _cardColor,
                children: [
                  _SettingsTile(
                    icon: Icons.history_rounded,
                    title: 'Viewing history',
                    subtitle: 'Revisit content you have viewed',
                    iconColor: const Color(0xFF5997D5),
                    iconBackground: const Color(0xFF5997D5).withOpacity(0.13),
                    textColor: _primaryText,
                    subtitleColor: _secondaryText,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const HistoryScreen(),
                        ),
                      );
                    },
                  ),
                  _buildTileDivider(),
                  _SettingsTile(
                    icon: Icons.favorite_rounded,
                    title: 'Liked items',
                    subtitle: 'Posts you have liked',
                    iconColor: const Color(0xFFE77D91),
                    iconBackground: const Color(0xFFE77D91).withOpacity(0.13),
                    textColor: _primaryText,
                    subtitleColor: _secondaryText,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const ActivityListScreen(
                            title: 'Liked Items',
                            type: 'likes',
                          ),
                        ),
                      );
                    },
                  ),
                  _buildTileDivider(),
                  _SettingsTile(
                    icon: Icons.bookmark_rounded,
                    title: 'Saved items',
                    subtitle: 'Your personal collection',
                    iconColor: const Color(0xFFD5A14B),
                    iconBackground: const Color(0xFFD5A14B).withOpacity(0.13),
                    textColor: _primaryText,
                    subtitleColor: _secondaryText,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const ActivityListScreen(
                            title: 'Saved Items',
                            type: 'bookmarks',
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 28),
              _buildSectionLabel('PRIVACY & SECURITY'),
              const SizedBox(height: 12),
              _SettingsCard(
                backgroundColor: _cardColor,
                children: [
                  _SettingsTile(
                    icon: Icons.lock_outline_rounded,
                    title: 'Privacy settings',
                    subtitle: 'Control your privacy preferences',
                    iconColor: const Color(0xFF8A82CF),
                    iconBackground: const Color(0xFF8A82CF).withOpacity(0.13),
                    textColor: _primaryText,
                    subtitleColor: _secondaryText,
                    onTap: () {
                      _showComingSoon('Privacy settings');
                    },
                  ),
                  _buildTileDivider(),
                  _SettingsTile(
                    icon: Icons.verified_user_outlined,
                    title: 'Security checkup',
                    subtitle: 'Keep your account secure',
                    iconColor: const Color(0xFF5D9C78),
                    iconBackground: const Color(0xFF5D9C78).withOpacity(0.13),
                    textColor: _primaryText,
                    subtitleColor: _secondaryText,
                    onTap: () {
                      _showComingSoon('Security checkup');
                    },
                  ),
                  _buildTileDivider(),
                  _SettingsTile(
                    icon: Icons.block_rounded,
                    title: 'Blocked users',
                    subtitle: 'Manage people you have blocked',
                    iconColor: const Color(0xFFE08B64),
                    iconBackground: const Color(0xFFE08B64).withOpacity(0.13),
                    textColor: _primaryText,
                    subtitleColor: _secondaryText,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const BlockedUsersScreen(),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 28),
              _buildSectionLabel('NOTIFICATIONS'),
              const SizedBox(height: 12),
              _SettingsCard(
                backgroundColor: _cardColor,
                children: [
                  _SettingsTile(
                    icon: Icons.notifications_active_outlined,
                    title: 'Push notification diagnostics',
                    subtitle:
                        'Check iPhone registration and Firebase token saving',
                    iconColor: const Color(0xFF5997D5),
                    iconBackground: const Color(0xFF5997D5).withOpacity(0.13),
                    textColor: _primaryText,
                    subtitleColor: _secondaryText,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              const PushNotificationDiagnosticsScreen(),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 28),
              _buildSectionLabel('MORE'),
              const SizedBox(height: 12),
              _SettingsCard(
                backgroundColor: _cardColor,
                children: [
                  _SettingsTile(
                    icon: Icons.help_outline_rounded,
                    title: 'Help & support',
                    subtitle: 'Get help with Wepree',
                    iconColor: const Color(0xFF5997D5),
                    iconBackground: const Color(0xFF5997D5).withOpacity(0.13),
                    textColor: _primaryText,
                    subtitleColor: _secondaryText,
                    onTap: () {
                      _showComingSoon('Help & support');
                    },
                  ),
                  _buildTileDivider(),
                  _SettingsTile(
                    icon: Icons.info_outline_rounded,
                    title: 'About Wepree',
                    subtitle: 'Learn more about the app',
                    iconColor: _accentColor,
                    iconBackground: _accentColor.withOpacity(0.13),
                    textColor: _primaryText,
                    subtitleColor: _secondaryText,
                    onTap: () {
                      showAboutDialog(
                        context: context,
                        applicationName: 'Wepree',
                        applicationVersion: 'Beta 3',
                        applicationIcon: const Icon(
                          Icons.auto_awesome_rounded,
                          size: 36,
                        ),
                        children: const [
                          Text(
                            'A social app for sharing images, '
                            'loops, quotes, and stories.',
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 28),
              _buildSectionLabel('ACCOUNT ACTIONS'),
              const SizedBox(height: 12),
              _SettingsCard(
                backgroundColor: _cardColor,
                children: [
                  _SettingsTile(
                    icon: Icons.logout_rounded,
                    title: 'Log out',
                    subtitle: 'Sign out of your Wepree account',
                    iconColor: const Color(0xFFE06C6C),
                    iconBackground: const Color(0xFFE06C6C).withOpacity(0.12),
                    textColor: const Color(0xFFE06C6C),
                    subtitleColor: _secondaryText,
                    showArrow: false,
                    trailing: _isLoggingOut
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                            ),
                          )
                        : Icon(
                            Icons.arrow_forward_rounded,
                            color: const Color(0xFFE06C6C).withOpacity(0.7),
                            size: 20,
                          ),
                    onTap: _isLoggingOut ? null : _confirmLogout,
                  ),
                ],
              ),
              const SizedBox(height: 32),
              Center(
                child: Column(
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      color: _accentColor.withOpacity(0.8),
                      size: 22,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Wepree',
                      style: TextStyle(
                        color: _primaryText,
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Beta 3',
                      style: TextStyle(
                        color: _secondaryText,
                        fontSize: 12,
                        letterSpacing: 1,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWelcomeHeader() {
    final user = FirebaseAuth.instance.currentUser;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: _isDark
              ? [
                  const Color(0xFF29211F),
                  const Color(0xFF1D2520),
                ]
              : [
                  const Color(0xFFFFE1D3),
                  const Color(0xFFE1EBDD),
                ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: _isDark
              ? Colors.white.withOpacity(0.05)
              : Colors.white.withOpacity(0.7),
        ),
      ),
      child: Row(
        children: [
          Container(
            height: 58,
            width: 58,
            decoration: BoxDecoration(
              color: _isDark
                  ? ThemeProvider.peach.withOpacity(0.15)
                  : Colors.white.withOpacity(0.8),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.settings_rounded,
              color: _accentColor,
              size: 29,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Make it yours',
                  style: TextStyle(
                    color: _primaryText,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  user?.email ?? 'Personalize your Wepree experience',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _isDark ? Colors.white70 : const Color(0xFF686868),
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionLabel(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title,
        style: TextStyle(
          color: _secondaryText,
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.5,
        ),
      ),
    );
  }

  Widget _buildTileDivider() {
    return Padding(
      padding: const EdgeInsets.only(left: 70),
      child: Divider(
        height: 1,
        thickness: 0.7,
        color: _isDark
            ? Colors.white.withOpacity(0.07)
            : Colors.black.withOpacity(0.055),
      ),
    );
  }

  void _showComingSoon(String feature) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$feature is coming soon.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _confirmLogout() async {
    final shouldLogout = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: _cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: Text(
            'Log out?',
            style: TextStyle(
              color: _primaryText,
              fontWeight: FontWeight.w800,
            ),
          ),
          content: Text(
            'Are you sure you want to log out of Wepree?',
            style: TextStyle(color: _secondaryText),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(
                'Cancel',
                style: TextStyle(color: _secondaryText),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text(
                'Log out',
                style: TextStyle(
                  color: Color(0xFFE06C6C),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (shouldLogout == true) {
      await _logout();
    }
  }

  Future<void> _logout() async {
    if (_isLoggingOut) return;

    setState(() => _isLoggingOut = true);

    try {
      final currentUid = FirebaseAuth.instance.currentUser?.uid;
      if (currentUid != null) {
        await AccountStorage.removeAccount(currentUid);
      }
      await FirebaseAuth.instance.signOut();
      await HelperFunctions.saveUserLoggedInSharedPreference(false);

      if (!mounted) return;

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) => const SwitchAccountsScreen(),
        ),
        (route) => false,
      );
    } catch (e) {
      if (!mounted) return;

      setState(() => _isLoggingOut = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to log out: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}

// ============================================================
// REUSABLE SETTINGS CARD
// ============================================================

class _SettingsCard extends StatelessWidget {
  final Color backgroundColor;
  final List<Widget> children;

  const _SettingsCard({
    required this.backgroundColor,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: Theme.of(context).brightness == Brightness.dark
              ? Colors.white.withOpacity(0.055)
              : Colors.black.withOpacity(0.035),
        ),
        boxShadow: [
          if (Theme.of(context).brightness == Brightness.light)
            BoxShadow(
              color: Colors.black.withOpacity(0.025),
              blurRadius: 18,
              offset: const Offset(0, 5),
            ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: children,
      ),
    );
  }
}

// ============================================================
// REUSABLE SETTINGS TILE
// ============================================================

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Color iconColor;
  final Color iconBackground;
  final Color textColor;
  final Color subtitleColor;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool showArrow;

  const _SettingsTile({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.iconColor,
    required this.iconBackground,
    required this.textColor,
    required this.subtitleColor,
    this.onTap,
    this.trailing,
    this.showArrow = true,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 15,
          ),
          child: Row(
            children: [
              Container(
                height: 43,
                width: 43,
                decoration: BoxDecoration(
                  color: iconBackground,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  icon,
                  color: iconColor,
                  size: 21,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: textColor,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.15,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          color: subtitleColor,
                          fontSize: 11.5,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (trailing != null)
                trailing!
              else if (showArrow)
                Icon(
                  Icons.chevron_right_rounded,
                  color: subtitleColor.withOpacity(0.7),
                  size: 23,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// VIEWING HISTORY SCREEN
// ============================================================

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<Map<String, dynamic>> _history = [];
  bool _isLoading = true;

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;

  Color get _textColor => _isDark ? Colors.white : const Color(0xFF242424);

  Color get _secondaryColor => _isDark ? Colors.white60 : Colors.black54;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final historyJson = prefs.getString('viewing_history') ?? '[]';

      final List<dynamic> list = json.decode(historyJson);

      if (!mounted) return;

      setState(() {
        _history = list.map((e) => Map<String, dynamic>.from(e)).toList();
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _history = [];
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _buildScaffold(
      title: 'Viewing History',
      child: _isLoading
          ? const Center(
              child: CircularProgressIndicator(),
            )
          : _history.isEmpty
              ? _buildEmptyState(
                  icon: Icons.history_rounded,
                  title: 'No history yet',
                  message: 'Posts you view will appear here so you '
                      'can easily find them again.',
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(
                    16,
                    12,
                    16,
                    30,
                  ),
                  itemCount: _history.length,
                  itemBuilder: (context, index) {
                    final item = _history[index];

                    return FutureBuilder<DocumentSnapshot>(
                      future: FirebaseFirestore.instance
                          .collection(item['collection'])
                          .doc(item['id'])
                          .get(),
                      builder: (context, snapshot) {
                        if (snapshot.connectionState ==
                            ConnectionState.waiting) {
                          return const SizedBox(
                            height: 100,
                            child: Center(
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                              ),
                            ),
                          );
                        }

                        if (!snapshot.hasData || !snapshot.data!.exists) {
                          return const SizedBox.shrink();
                        }

                        return PostCard(
                          post: snapshot.data!,
                          postService: PostService(),
                          collection: item['collection'],
                        );
                      },
                    );
                  },
                ),
    );
  }

  Widget _buildScaffold({
    required String title,
    required Widget child,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: _isDark ? Colors.black : null,
        gradient: _isDark ? null : ThemeProvider.lightGradient,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            title,
            style: TextStyle(
              color: _textColor,
              fontWeight: FontWeight.w800,
              fontSize: 21,
            ),
          ),
          iconTheme: IconThemeData(color: _textColor),
        ),
        body: child,
      ),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String message,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 88,
              width: 88,
              decoration: BoxDecoration(
                color: ThemeProvider.greenSage.withOpacity(0.13),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Icon(
                icon,
                size: 40,
                color: ThemeProvider.greenSage,
              ),
            ),
            const SizedBox(height: 22),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _textColor,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _secondaryColor,
                fontSize: 13,
                height: 1.6,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// LIKED / SAVED ITEMS SCREEN
// ============================================================

class ActivityListScreen extends StatelessWidget {
  final String title;
  final String type;

  const ActivityListScreen({
    super.key,
    required this.title,
    required this.type,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final textColor = isDark ? Colors.white : const Color(0xFF242424);

    final secondaryColor = isDark ? Colors.white60 : Colors.black54;

    final uid = FirebaseAuth.instance.currentUser?.uid;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? Colors.black : null,
        gradient: isDark ? null : ThemeProvider.lightGradient,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(
            title,
            style: TextStyle(
              color: textColor,
              fontWeight: FontWeight.w800,
              fontSize: 21,
            ),
          ),
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: textColor),
        ),
        body: FutureBuilder<List<DocumentSnapshot>>(
          future: _fetchItems(uid),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(
                child: CircularProgressIndicator(),
              );
            }

            if (snapshot.hasError) {
              return _buildMessage(
                icon: Icons.error_outline_rounded,
                title: 'Something went wrong',
                message: 'We couldn’t load your items.',
                textColor: textColor,
                secondaryColor: secondaryColor,
              );
            }

            if (!snapshot.hasData || snapshot.data!.isEmpty) {
              return _buildMessage(
                icon: type == 'likes'
                    ? Icons.favorite_border_rounded
                    : Icons.bookmark_border_rounded,
                title: type == 'likes'
                    ? 'No liked items yet'
                    : 'Nothing saved yet',
                message: type == 'likes'
                    ? 'Posts you like will show up here.'
                    : 'Save posts you love and find them here.',
                textColor: textColor,
                secondaryColor: secondaryColor,
              );
            }

            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(
                16,
                12,
                16,
                30,
              ),
              itemCount: snapshot.data!.length,
              itemBuilder: (context, index) {
                final doc = snapshot.data![index];

                return PostCard(
                  post: doc,
                  postService: PostService(),
                  collection: doc.reference.parent.id,
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildMessage({
    required IconData icon,
    required String title,
    required String message,
    required Color textColor,
    required Color secondaryColor,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 88,
              width: 88,
              decoration: BoxDecoration(
                color: ThemeProvider.peach.withOpacity(0.15),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Icon(
                icon,
                color: ThemeProvider.peach,
                size: 40,
              ),
            ),
            const SizedBox(height: 22),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: textColor,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: secondaryColor,
                fontSize: 13,
                height: 1.6,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<List<DocumentSnapshot>> _fetchItems(
    String? uid,
  ) async {
    if (uid == null) return [];

    if (type == 'bookmarks') {
      final prefs = await SharedPreferences.getInstance();

      final bookmarks = prefs.getStringList('bookmarkedPosts') ?? [];

      final List<DocumentSnapshot> results = [];

      for (final id in bookmarks) {
        for (final collection in [
          'posts',
          'loops',
          'quotes',
        ]) {
          final doc = await FirebaseFirestore.instance
              .collection(collection)
              .doc(id)
              .get();

          if (doc.exists) {
            results.add(doc);
            break;
          }
        }
      }

      return results;
    }

    final List<DocumentSnapshot> results = [];

    for (final collection in [
      'posts',
      'loops',
      'quotes',
    ]) {
      final snapshot = await FirebaseFirestore.instance
          .collection(collection)
          .where('likes', arrayContains: uid)
          .get();

      results.addAll(snapshot.docs);
    }

    return results;
  }
}
