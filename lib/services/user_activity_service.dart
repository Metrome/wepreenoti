
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';

class UserActivityService with WidgetsBindingObserver {
  UserActivityService._();

  static final instance = UserActivityService._();

  Timer? _heartbeat;
  StreamSubscription<User?>? _authSubscription;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;

    WidgetsBinding.instance.addObserver(this);

    _authSubscription =
        FirebaseAuth.instance.authStateChanges().listen((user) {
          if (user == null) {
            _heartbeat?.cancel();
            _heartbeat = null;
          } else {
            _startTracking();
          }
        });

    if (FirebaseAuth.instance.currentUser != null) {
      _startTracking();
    }
  }

  void _startTracking() {
    _heartbeat?.cancel();
    unawaited(updateLastActive());

    _heartbeat = Timer.periodic(
      const Duration(minutes: 5),
          (_) {
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          unawaited(updateLastActive());
        }
      },
    );
  }

  Future<void> updateLastActive() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .update({
        'lastActive': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('Could not update lastActive: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(updateLastActive());
    }
  }

  void dispose() {
    _heartbeat?.cancel();
    _authSubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _started = false;
  }
}
