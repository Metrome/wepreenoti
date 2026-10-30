import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';

/// Temporary TestFlight diagnostic screen. No token is printed or shared.
class PushNotificationDiagnosticsScreen extends StatefulWidget {
  const PushNotificationDiagnosticsScreen({super.key});

  @override
  State<PushNotificationDiagnosticsScreen> createState() =>
      _PushNotificationDiagnosticsScreenState();
}

class _PushNotificationDiagnosticsScreenState
    extends State<PushNotificationDiagnosticsScreen> {
  bool _running = false;
  String _permission = 'Not checked';
  String _apns = 'Not checked';
  String _fcm = 'Not checked';
  String _firestore = 'Not checked';
  String _explanation = 'Tap Run diagnostics to check registration on this device.';

  Future<void> _run() async {
    if (_running) return;
    setState(() {
      _running = true;
      _permission = 'Checking…';
      _apns = 'Not checked';
      _fcm = 'Not checked';
      _firestore = 'Not checked';
      _explanation = 'Checking push notification registration…';
    });

    void update({String? permission, String? apns, String? fcm,
      String? firestore, String? explanation}) {
      if (!mounted) return;
      setState(() {
        if (permission != null) _permission = permission;
        if (apns != null) _apns = apns;
        if (fcm != null) _fcm = fcm;
        if (firestore != null) _firestore = firestore;
        if (explanation != null) _explanation = explanation;
      });
    }

    try {
      final messaging = FirebaseMessaging.instance;
      final permission = await messaging.requestPermission(
        alert: true, badge: true, sound: true,
      ).timeout(const Duration(seconds: 20));
      update(permission: permission.authorizationStatus.name);

      if (Platform.isIOS) {
        String? apnsToken;
        for (var i = 0; i < 10; i++) {
          apnsToken = await messaging.getAPNSToken()
              .timeout(const Duration(seconds: 10));
          if (apnsToken != null && apnsToken.isNotEmpty) break;
          if (i != 9) await Future<void>.delayed(const Duration(seconds: 2));
        }
        if (apnsToken == null || apnsToken.isEmpty) {
          update(
            apns: 'Missing',
            fcm: 'Cannot request before APNs registration',
            explanation: 'Apple has not supplied an APNs token. Check the signed '
                'app’s Push Notifications entitlement, provisioning profile, '
                'bundle ID, and iPhone connectivity. Rebuild in Codemagic after fixing signing.',
          );
          return;
        }
        update(apns: 'Available');
      } else {
        update(apns: 'Not applicable (${Platform.operatingSystem})');
      }

      final token = await messaging.getToken()
          .timeout(const Duration(seconds: 25));
      if (token == null || token.isEmpty) {
        update(fcm: 'Missing',
          explanation: 'Firebase Messaging did not return an FCM token. '
              'Check Firebase iOS configuration, APNs key, and bundle ID.');
        return;
      }
      update(fcm: 'Available (${token.length} characters)');

      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        update(firestore: 'Not signed in',
          explanation: 'Sign in to We Pree, then run diagnostics again.');
        return;
      }

      final doc = FirebaseFirestore.instance
          .collection('users').doc(user.uid)
          .collection('tokens').doc(token);
      update(firestore: 'Saving…');
      await doc.set({
        'token': token,
        'platform': Platform.operatingSystem,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true)).timeout(const Duration(seconds: 20));

      // Force a server read so an offline cache cannot be mistaken for success.
      final check = await doc.get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 20));
      final data = check.data();
      if (check.exists && data?['token'] == token &&
          data?['platform'] == Platform.operatingSystem) {
        update(firestore: 'Saved and verified',
          explanation: 'This device’s FCM token is saved in users/${user.uid}/tokens. '
              'If notifications still do not arrive, check Render token selection, '
              'FCM send errors, and the iPhone’s notification settings.');
      } else {
        update(firestore: 'Verification failed',
          explanation: 'Firestore did not return the token document with the expected values.');
      }
    } on FirebaseException catch (e) {
      update(explanation: 'Firebase error (${e.plugin}/${e.code}): ${e.message ?? 'No additional details'}');
    } on TimeoutException catch (_) {
      update(explanation: 'A request timed out. Check connectivity and retry. '
          'If Firestore was saving, verify its document in the Firebase console.');
    } catch (e) {
      update(explanation: 'Registration error: $e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = isDark ? Colors.white : const Color(0xFF242424);
    final background = isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF8F6F2);
    final surface = isDark ? const Color(0xFF191919) : Colors.white;
    final accent = const Color(0xFFE9A78D);

    Widget status(String title, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(children: [
        Expanded(child: Text(title, style: TextStyle(color: foreground,
          fontWeight: FontWeight.w600))),
        const SizedBox(width: 12),
        Flexible(child: Text(value, textAlign: TextAlign.end,
          style: TextStyle(color: isDark ? Colors.white70 : Colors.black54))),
      ]),
    );

    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        title: const Text('Push diagnostics'),
        backgroundColor: background,
        foregroundColor: foreground,
      ),
      body: SafeArea(child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('Check this device', style: TextStyle(fontSize: 23,
            fontWeight: FontWeight.w800, color: foreground)),
          const SizedBox(height: 8),
          Text('Test Apple registration, Firebase Messaging, and the '
            'Firestore token write from this phone.',
            style: TextStyle(color: isDark ? Colors.white60 : Colors.black54)),
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            decoration: BoxDecoration(color: surface,
              borderRadius: BorderRadius.circular(22)),
            child: Column(children: [
              status('Platform', Platform.operatingSystem),
              const Divider(height: 1),
              status('Permission', _permission),
              const Divider(height: 1),
              status('Apple APNs', _apns),
              const Divider(height: 1),
              status('Firebase FCM', _fcm),
              const Divider(height: 1),
              status('Firestore token', _firestore),
            ]),
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: surface,
              borderRadius: BorderRadius.circular(18)),
            child: SelectableText(_explanation,
              style: TextStyle(color: foreground, height: 1.5)),
          ),
          const SizedBox(height: 22),
          FilledButton.icon(
            onPressed: _running ? null : _run,
            icon: _running
                ? const SizedBox(width: 18, height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh_rounded),
            label: Text(_running ? 'Checking…' : 'Run diagnostics & register token'),
            style: FilledButton.styleFrom(backgroundColor: accent,
              foregroundColor: Colors.black87,
              padding: const EdgeInsets.symmetric(vertical: 16)),
          ),
          const SizedBox(height: 14),
          Text('Only the token status and length are displayed; the full '
            'token is not shown. Run this screen on the TestFlight iPhone.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12,
              color: isDark ? Colors.white54 : Colors.black54)),
        ],
      )),
    );
  }
}
