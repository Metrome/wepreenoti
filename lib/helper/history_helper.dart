import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';

class HistoryHelper {
  static const String _historyKey = 'viewing_history';
  static const String _bookmarkKey = 'bookmarkedPosts';

  static Future<void> addToHistory(String id, String collection) async {
    final prefs = await SharedPreferences.getInstance();
    final historyJson = prefs.getString(_historyKey) ?? '[]';
    List<dynamic> history = json.decode(historyJson);

    // Remove if already exists to move to top
    history.removeWhere((item) => item['id'] == id && item['collection'] == collection);

    history.insert(0, {'id': id, 'collection': collection, 'timestamp': DateTime.now().toIso8601String()});

    // Keep only last 50 items
    if (history.length > 50) {
      history = history.sublist(0, 50);
    }

    await prefs.setString(_historyKey, json.encode(history));
  }

  static Future<bool> toggleBookmark(String id) async {
    final prefs = await SharedPreferences.getInstance();
    List<String> bookmarks = prefs.getStringList(_bookmarkKey) ?? [];

    bool isBookmarked;
    if (bookmarks.contains(id)) {
      bookmarks.remove(id);
      isBookmarked = false;
    } else {
      bookmarks.add(id);
      isBookmarked = true;
    }

    await prefs.setStringList(_bookmarkKey, bookmarks);
    return isBookmarked;
  }

  static Future<bool> isBookmarked(String id) async {
    final prefs = await SharedPreferences.getInstance();
    List<String> bookmarks = prefs.getStringList(_bookmarkKey) ?? [];
    return bookmarks.contains(id);
  }
}
