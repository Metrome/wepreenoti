import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/screens/profilescreen.dart';
import 'package:wepree_beta_3/screens/groupprofilescreen.dart';
import 'package:wepree_beta_3/widgets/shared_post_detail_screen.dart';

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
    bool validId(String id) =>
        id.isNotEmpty && !id.contains('/') && id != '.' && id != '..';
    final profileOrGroup = parts.length == 2 &&
        ['profile', 'group'].contains(parts[0]) && validId(parts[1]);
    final post = parts.length == 3 && parts[0] == 'post' &&
        ['posts', 'loops', 'quotes'].contains(parts[1]) && validId(parts[2]);
    if (!profileOrGroup && !post) return;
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
      final parts = uri.pathSegments;
      navigator.push(MaterialPageRoute<void>(builder: (_) {
        if (parts[0] == 'post') {
          return SharedPostDetailScreen(
            postId: parts[2],
            collection: parts[1],
            exactCollection: true,
          );
        }
        return parts[0] == 'profile'
            ? ProfileScreen(userId: parts[1])
            : GroupProfileScreen(groupId: parts[1]);
      }));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    await _authSubscription?.cancel();
  }
}
