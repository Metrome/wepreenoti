import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
import 'package:wepree_beta_3/screens/groupprofilescreen.dart';

class DeepLinkService {
  static final instance = DeepLinkService._();
  DeepLinkService._();
  final AppLinks _links = AppLinks();
  StreamSubscription<Uri>? _subscription;
  StreamSubscription<User?>? _authSubscription;
  GlobalKey<NavigatorState>? _key;
  Uri? _pending;
  Uri? _last;
  DateTime? _lastAt;
  bool _ready = false;
  bool _scheduled = false;

  Future<void> initialize(GlobalKey<NavigatorState> key) async {
    _key = key;
    await _subscription?.cancel();
    await _authSubscription?.cancel();
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (user == null) _ready = false;
      else openPendingLink();
    });
    _subscription = _links.uriLinkStream.listen(_receive,
        onError: (Object e) => debugPrint('Deep link stream: $e'));
    try {
      final initial = await _links.getInitialLink();
      if (initial != null) _receive(initial);
    } catch (e) {
      debugPrint('Initial deep link: $e');
    }
  }

  void _receive(Uri uri) {
    if (uri.scheme != 'https' || uri.host != 'wepreenoti.onrender.com') return;
    final parts = uri.pathSegments;
    if (parts.length != 2 || !['profile', 'group'].contains(parts.first)) return;
    if (parts[1].isEmpty || parts[1].contains('/') || parts[1] == '.' || parts[1] == '..') return;
    _pending = uri;
    openPendingLink();
  }

  void setReady(bool ready) {
    _ready = ready;
    if (ready) openPendingLink();
  }

  void openPendingLink() {
    if (!_ready || _pending == null || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      final uri = _pending;
      final navigator = _key?.currentState;
      if (!_ready || uri == null || navigator == null || FirebaseAuth.instance.currentUser == null) return;
      _pending = null;
      final now = DateTime.now();
      if (_last == uri && _lastAt != null && now.difference(_lastAt!).inSeconds < 2) return;
      _last = uri;
      _lastAt = now;
      final id = uri.pathSegments[1];
      navigator.push(MaterialPageRoute<void>(builder: (_) => uri.pathSegments.first == 'profile'
          ? ProfileScreen(userId: id) : GroupProfileScreen(groupId: id)));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    await _authSubscription?.cancel();
  }
}
