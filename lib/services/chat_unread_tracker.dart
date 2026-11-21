import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';

/// Per-device read positions. User IDs are included so switching accounts
/// never shares read state with another signed-in user.
class ChatUnreadTracker {
  /// Notifies the rest of the app when any conversation is marked as read.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static String _key(String uid, String kind, String id) =>
      'wepree_chat_read_v1_${uid}_${kind}_$id';

  static Future<int> readAt(String uid, String kind, String id) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_key(uid, kind, id)) ?? 0;
  }

  static Future<void> markRead(String uid, String kind, String id,
      {int? atMilliseconds}) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _key(uid, kind, id);
    final next = atMilliseconds ?? DateTime.now().millisecondsSinceEpoch;
    final previous = prefs.getInt(key) ?? 0;
    if (next > previous) {
      await prefs.setInt(key, next);
      revision.value++;
    }
  }
}

class UnreadMessageBadge extends StatelessWidget {
  final int count;
  const UnreadMessageBadge({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      label: '$count unread messages',
      child: Container(
        constraints: const BoxConstraints(minWidth: 23, minHeight: 23),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: ThemeProvider.peach,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.notifications_rounded,
                size: 13,
                color: dark ? const Color(0xFF171717) : Colors.black87),
            const SizedBox(width: 3),
            Text(
              count > 99 ? '99+' : '$count',
              style: TextStyle(
                color: dark ? const Color(0xFF171717) : Colors.black87,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
