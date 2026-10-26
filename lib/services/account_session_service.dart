import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:http/http.dart' as http;

/// Keep a separate, Firebase-managed persisted auth session for each account.
/// Do not store passwords or refresh tokens in SharedPreferences.
class AccountSessionService {
  static const _switchEndpoint =
      'https://wepreenoti.onrender.com/switch-account';

  static String _appName(String uid) => 'wepree_account_$uid';

  static Future<FirebaseAuth> _authFor(String uid) async {
    final name = _appName(uid);
    FirebaseApp app;
    try {
      app = Firebase.app(name);
    } on FirebaseException catch (e) {
      if (e.code != 'no-app') rethrow;
      app = await Firebase.initializeApp(
        name: name,
        options: Firebase.app().options,
      );
    }
    return FirebaseAuth.instanceFor(app: app);
  }

  /// Call immediately after a successful email/password sign-in.
  static Future<void> rememberPasswordLogin({
    required String uid,
    required String email,
    required String password,
  }) async {
    final auth = await _authFor(uid);
    if (auth.currentUser?.uid == uid) return;
    final result = await auth.signInWithEmailAndPassword(
      email: email,
      password: password,
    );
    if (result.user?.uid != uid) {
      await auth.signOut();
      throw StateError('The saved session belongs to a different account.');
    }
  }

  /// Returns false when the user must sign in manually again (for example,
  /// after password reset, session revocation, or reinstall).
  static Future<bool> switchTo(String uid) async {
    final auth = await _authFor(uid);
    final user = auth.currentUser;
    if (user == null || user.uid != uid) return false;

    final idToken = await user.getIdToken(true);
    if (idToken == null || idToken.isEmpty) return false;

    final response = await http.post(
      Uri.parse(_switchEndpoint),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'idToken': idToken}),
    );
    if (response.statusCode == 401 || response.statusCode == 403) {
      return false;
    }
    if (response.statusCode != 200) {
      throw StateError('Account switch failed (${response.statusCode}).');
    }

    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    final customToken = payload['customToken'] as String?;
    if (customToken == null || customToken.isEmpty) {
      throw StateError('The server did not return a sign-in token.');
    }

    final credential =
    await FirebaseAuth.instance.signInWithCustomToken(customToken);
    if (credential.user?.uid != uid) {
      throw StateError('Switched to an unexpected account.');
    }
    return true;
  }

  static Future<void> forget(String uid) async {
    final auth = await _authFor(uid);
    await auth.signOut();
  }
}
