import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Stores account labels locally only. Passwords and authentication tokens are
/// deliberately never stored here.
class AccountStorage {
  AccountStorage._();

  static const String _storageKey = 'wepree_saved_accounts_v1';

  static Future<List<Map<String, dynamic>>> getAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .where((item) => (item['uid'] ?? '').toString().isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveAccount({
    required String uid,
    required String email,
    required String name,
    String handle = '',
    String profilePic = '',
  }) async {
    if (uid.trim().isEmpty) return;

    final accounts = await getAccounts();
    final account = <String, dynamic>{
      'uid': uid,
      'email': email.trim(),
      'name': name.trim().isEmpty ? email.trim() : name.trim(),
      'handle': handle.trim(),
      'profilePic': profilePic.trim(),
    };

    final existingIndex = accounts.indexWhere((item) => item['uid'] == uid);
    if (existingIndex >= 0) {
      accounts[existingIndex] = account;
    } else {
      accounts.insert(0, account);
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode(accounts));
  }

  static Future<void> removeAccount(String uid) async {
    final accounts = await getAccounts();
    accounts.removeWhere((item) => item['uid'] == uid);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode(accounts));
  }
}
