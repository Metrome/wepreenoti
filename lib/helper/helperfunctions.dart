import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class HelperFunctions{

  static String sharedPreferenceUserLoggedInKey = "ISLOGGEDIN";
  static String sharedPreferenceUserNameKey = "USERNAMEKEY";
  static String sharedPreferenceUserEmailKey = "USEREMAILKEY";

  // saving data to sharedpreference
  static Future<bool> saveUserLoggedInSharedPreference(bool isUserLoggedIn) async{

    SharedPreferences preferences = await SharedPreferences.getInstance();
    return await preferences.setBool(sharedPreferenceUserLoggedInKey, isUserLoggedIn);
  }

  static Future<bool> saveUserNameSharedPreference(String userName) async{
    SharedPreferences preferences = await SharedPreferences.getInstance();
    return await preferences.setString(sharedPreferenceUserNameKey, userName);
  }

  static Future<bool> saveUserEmailSharedPreference(String userEmail) async{
    SharedPreferences preferences = await SharedPreferences.getInstance();
    return await preferences.setString(sharedPreferenceUserEmailKey, userEmail);
  }


  // fetching data from sharedpreference
  static Future<bool?> getUserLoggedInSharedPreference() async{
    SharedPreferences preferences = await SharedPreferences.getInstance();
    return preferences.getBool(sharedPreferenceUserLoggedInKey);
  }

  static Future<String?> getUserNameSharedPreference() async{
    SharedPreferences preferences = await SharedPreferences.getInstance();
    return preferences.getString(sharedPreferenceUserNameKey);
  }

  static Future<String?> getUserEmailSharedPreference() async{
    SharedPreferences preferences = await SharedPreferences.getInstance();
    return preferences.getString(sharedPreferenceUserEmailKey);
  }

  static const String sharedPreferenceThemeKey = "DARK_THEME";

  static Future<bool> saveThemePreference(bool isDark) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.setBool(sharedPreferenceThemeKey, isDark);
  }

  static Future<bool?> getThemePreference() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(sharedPreferenceThemeKey);
  }

  // History tracking
  static Future<void> addToHistory(String id, String collection) async {
    final prefs = await SharedPreferences.getInstance();
    final historyJson = prefs.getString('viewing_history') ?? '[]';
    List<dynamic> history = json.decode(historyJson);

    // Remove if exists (no duplicates)
    history.removeWhere((item) => item['id'] == id);

    // Add to top
    history.insert(0, {'id': id, 'collection': collection, 'timestamp': DateTime.now().toIso8601String()});

    // Keep max 30
    if (history.length > 30) {
      history = history.sublist(0, 30);
    }

    await prefs.setString('viewing_history', json.encode(history));
  }
}
