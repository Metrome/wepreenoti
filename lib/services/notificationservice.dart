import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:wepree_beta_3/screens/homescreen.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'package:wepree_beta_3/screens/callscreen.dart';
import 'package:wepree_beta_3/screens/chatscreen.dart';
import 'package:wepree_beta_3/screens/groupchat.dart';
import 'package:wepree_beta_3/services/navigationservice.dart';

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();

  factory NotificationService() => _instance;

  NotificationService._internal();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;

  final FlutterLocalNotificationsPlugin _localNotifications =
  FlutterLocalNotificationsPlugin();

// Stream for notification data received by the app.
  final StreamController<Map<String, dynamic>> _notificationController =
  StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get notificationStream =>
      _notificationController.stream;

  bool _isInitialized = false;
  StreamSubscription<User?>? _authSubscription;
  bool _registrationInProgress = false;
  bool _registrationRequestedAgain = false;
  String? _lastSavedToken;
  String? _lastSavedUid;

// Prevent repeated taps from opening multiple screens during navigation.
  bool _isHandlingNotification = false;

  // Cold-start notification taps must wait until SplashScreen has installed
  // the authenticated HomeScreen. Otherwise its delayed navigation can win.
  bool _homeIsReady = false;
  Map<String, dynamic>? _pendingNotification;

  void onInitialScreenReady({required bool isSignedIn}) {
    _homeIsReady = true;
    final pending = _pendingNotification;
    _pendingNotification = null;
    if (isSignedIn && pending != null) {
      _openNotificationDestination(pending);
    }
    if (isSignedIn) {
      unawaited(registerDeviceToken());
    }
  }

  Future<void> init() async {
    if (_isInitialized) return;

// Set this before awaiting initialization to prevent duplicate listeners.
    _isInitialized = true;

    try {
// 1. Request notification permission.
      final NotificationSettings settings = await _messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      if (kDebugMode) {
        print(
          'Notification permission: ${settings.authorizationStatus}',
        );
      }

// 2. Initialize local notifications for Android and iOS.
      const AndroidInitializationSettings androidInit =
      AndroidInitializationSettings('@mipmap/ic_launcher');

      const DarwinInitializationSettings iosInit = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );

      const InitializationSettings initSettings = InitializationSettings(
        android: androidInit,
        iOS: iosInit,
      );

      await _localNotifications.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (response) {
          final String? payload = response.payload;

          if (payload == null || payload.isEmpty) return;

          try {
            final decoded = jsonDecode(payload);

            if (decoded is Map) {
              final data = Map<String, dynamic>.from(decoded);
              _openNotificationDestination(data);
            }
          } catch (e) {
            if (kDebugMode) {
              print('Error decoding local notification payload: $e');
            }
          }
        },
      );

// 3. Create the Android notification channel.
      const AndroidNotificationChannel channel = AndroidNotificationChannel(
        'high_importance_channel',
        'High Importance Notifications',
        description: 'Notifications for Wepree messages and activity.',
        importance: Importance.max,
        playSound: true,
      );

      final androidPlugin =
      _localNotifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

      await androidPlugin?.createNotificationChannel(channel);

// 4. Make iOS foreground notifications local-only, to avoid duplicates.
      if (Platform.isIOS) {
        await _messaging.setForegroundNotificationPresentationOptions(
          alert: false,
          badge: false,
          sound: false,
        );
      }

// 5. Watch token changes and login/account switches.
      _messaging.onTokenRefresh.listen((token) async {
        await _saveTokenToFirestore(token);
      }, onError: (Object error) {
        debugPrint('FCM token refresh error: $error');
      });

      _authSubscription ??= FirebaseAuth.instance.authStateChanges().listen(
            (user) {
          if (user == null) {
            _lastSavedToken = null;
            _lastSavedUid = null;
          } else {
            unawaited(registerDeviceToken());
          }
        },
      );
      // Do not block notification listeners while APNs initializes.
      unawaited(registerDeviceToken());

// 6. Handle notifications received while the app is open.
      FirebaseMessaging.onMessage.listen(_handleForegroundMessage);

// 7. Handle notification taps when the app is in the background.
      FirebaseMessaging.onMessageOpenedApp.listen((message) {
        _openNotificationDestination(message.data);
      });

// 8. Handle notification taps that launch a terminated app.
      final RemoteMessage? initialMessage =
      await _messaging.getInitialMessage();

      if (initialMessage != null) {
        await _openNotificationDestination(initialMessage.data);
      }

// 9. Handle a local notification that launched the app.
      final NotificationAppLaunchDetails? launchDetails =
      await _localNotifications.getNotificationAppLaunchDetails();

      if (initialMessage == null &&
          launchDetails?.didNotificationLaunchApp == true) {
        final String? payload = launchDetails?.notificationResponse?.payload;

        if (payload != null && payload.isNotEmpty) {
          try {
            final decoded = jsonDecode(payload);

            if (decoded is Map) {
              await _openNotificationDestination(
                Map<String, dynamic>.from(decoded),
              );
            }
          } catch (e) {
            if (kDebugMode) {
              print('Error reading notification launch payload: $e');
            }
          }
        }
      }
    } catch (e, stackTrace) {
// Permit a later retry if initialization failed.
      _isInitialized = false;

      if (kDebugMode) {
        print('NotificationService initialization failed: $e');
        print(stackTrace);
      }
    }
  }

  /// Call after sign-in/account switching too, especially if initialization
  /// happened before the user was authenticated.
  Future<void> registerDeviceToken() async {
    if (_registrationInProgress) {
      _registrationRequestedAgain = true;
      return;
    }
    _registrationInProgress = true;
    try {
      if (Platform.isIOS) {
        String? apnsToken;
        for (var attempt = 0; attempt < 10; attempt++) {
          apnsToken = await _messaging.getAPNSToken();
          if (apnsToken != null && apnsToken.isNotEmpty) break;
          await Future<void>.delayed(const Duration(seconds: 2));
        }
        if (apnsToken == null || apnsToken.isEmpty) {
          debugPrint('WEPREE PUSH: APNs token unavailable. Check iOS '
              'Push Notifications entitlement, provisioning and Firebase APNs key.');
          return;
        }
        debugPrint('WEPREE PUSH: APNs token available.');
      }

      final token = await _messaging.getToken();
      if (token == null || token.isEmpty) {
        debugPrint('WEPREE PUSH: FCM returned no token.');
        return;
      }
      debugPrint('WEPREE PUSH: FCM token obtained (${token.length} chars).');
      await _saveTokenToFirestore(token);
    } catch (error, stackTrace) {
      debugPrint('WEPREE PUSH: Registration failed: $error');
      if (kDebugMode) debugPrintStack(stackTrace: stackTrace);
    } finally {
      _registrationInProgress = false;
      if (_registrationRequestedAgain) {
        _registrationRequestedAgain = false;
        unawaited(registerDeviceToken());
      }
    }
  }

  /// Queue cold-start taps until SplashScreen has finished its routing.
  Future<void> _openNotificationDestination(Map<String, dynamic> data) async {
    if (data.isEmpty) return;

    if (!_homeIsReady) {
      _pendingNotification = Map<String, dynamic>.from(data);
      return;
    }

    final navigator = NavigationService.navigatorKey.currentState;
    if (navigator == null || !navigator.mounted) {
      _pendingNotification = Map<String, dynamic>.from(data);
      return;
    }

    await _handleNotificationClick(data);
  }

  /// Also used by the foreground in-app notification action.
  Future<void> openFromNotification(Map<String, dynamic> data) =>
      _openNotificationDestination(data);

  /// Opens the destination described by a notification's data payload.
  Future<void> _handleNotificationClick(
      Map<String, dynamic> data,

      ) async {
    debugPrint('🔔 NAVIGATING FROM NOTIFICATION: $data');
    if (_isHandlingNotification) return;

    _isHandlingNotification = true;

    try {
      final String type = (data['type'] ?? '').toString();

      if (type == 'group_chat') {
        final groupId = (data['groupId'] ?? '').toString().trim();
        final user = FirebaseAuth.instance.currentUser;
        if (groupId.isEmpty || user == null) return;
        final snap = await FirebaseFirestore.instance
            .collection('groups').doc(groupId).get();
        final group = snap.data();
        if (!snap.exists || group == null || group['deleting'] == true) return;
        final members = group['members'];
        if (members is! List || !members.contains(user.uid)) return;
        final groupType = (group['type'] ?? 'public').toString();
        final ownDoc = await FirebaseFirestore.instance
            .collection('users').doc(user.uid).get();
        final rawHandle = (ownDoc.data()?['handle'] ?? '').toString().trim();
        final handle = rawHandle.replaceFirst(RegExp(r'^@'), '');
        final navigator = NavigationService.navigatorKey.currentState;
        if (navigator == null || !navigator.mounted) return;
        // Keep a Home root so back from the group returns to the feed.
        navigator.pushAndRemoveUntil<void>(
          MaterialPageRoute<void>(
            builder: (_) => const HomeScreen(title: ''),
            settings: const RouteSettings(name: '/home'),
          ),
              (route) => false,
        );
        navigator.push<void>(MaterialPageRoute<void>(
          builder: (_) => GroupChatScreen(
            groupId: groupId,
            userName: groupType.toLowerCase() == 'anonymous' || handle.isEmpty
                ? 'Member' : '@$handle',
            groupName: (group['groupName'] ?? 'Group').toString(),
            groupPic: (group['groupPic'] ?? '').toString(),
            groupType: groupType,
            groupCategory: (group['category'] ?? 'General').toString(),
          ),
          settings: RouteSettings(name: '/group/$groupId'),
        ));
      } else if (data['source'] != 'notification_panel' &&
          (type == 'user_chat' ||
              type == 'wepree_request' ||
              type == 'wepree_back')) {
// chatId must be the actual chat document ID.
        final String chatId =
        (data['chatId'] ?? data['groupId'] ?? '').toString();

// For a direct-message notification, senderId identifies the
// other user whose chat should be opened.
        final String senderId = (data['senderId'] ?? '').toString();

        if (chatId.isEmpty || senderId.isEmpty) {
          if (kDebugMode) {
            print(
              'Cannot open chat notification: '
                  'chatId or senderId is missing. Data: $data',
            );
          }
          return;
        }

        final String? currentUserId = FirebaseAuth.instance.currentUser?.uid;

        if (currentUserId == null) {
          if (kDebugMode) {
            print('Cannot open chat: no authenticated user.');
          }
          return;
        }

// Do not open a chat addressed to the currently signed-in user
// as though that user were the recipient.
        if (senderId == currentUserId) {
          if (kDebugMode) {
            print('Ignoring chat notification sent by the current user.');
          }
          return;
        }

// Load the other user's profile for the chat header.
        final DocumentSnapshot<Map<String, dynamic>> userDocument =
        await FirebaseFirestore.instance
            .collection('users')
            .doc(senderId)
            .get();

        final Map<String, dynamic> senderData =
            userDocument.data() ?? <String, dynamic>{};

        final String name = (senderData['fullName'] ?? 'User').toString();

        final String handleValue = (senderData['handle'] ?? '').toString();

        final String? handle = handleValue.isNotEmpty ? '@$handleValue' : null;

        final String photo = (senderData['profilePic'] ?? '').toString();

// The navigator may have changed while the profile was loading.
        final navigator = NavigationService.navigatorKey.currentState;

        if (navigator == null || !navigator.mounted) {
          if (kDebugMode) {
            print('Cannot open chat: navigator is unavailable.');
          }
          return;
        }


        // Install Home as the only root route, then place the chat on top.
        // Back from the chat therefore always returns to Home.
        navigator.pushAndRemoveUntil<void>(
          MaterialPageRoute<void>(
            builder: (_) => const HomeScreen(title: ''),
            settings: const RouteSettings(name: '/home'),
          ),
              (route) => false,
        );

        navigator.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => UserChatScreen(
              chatId: chatId,
              recipientId: senderId,
              recipientName: name,
              recipientPhoto: photo,
              recipientHandle: handle,
            ),
            settings: RouteSettings(name: '/chat/$chatId'),
          ),
        );

      } else if (data['source'] == 'notification_panel' || type != 'call') {
        // Wepree activity notifications (likes, comments, follows,
        // join requests, approvals, etc.) open the existing in-app panel.
        // Rebuild Home as root so the user always has a way back.
        final navigator = NavigationService.navigatorKey.currentState;
        if (navigator == null || !navigator.mounted) return;

        navigator.pushAndRemoveUntil<void>(
          MaterialPageRoute<void>(
            builder: (_) => const HomeScreen(
              title: '',
              openNotifications: true,
            ),
            settings: const RouteSettings(name: '/notifications'),
          ),
              (route) => false,
        );
      } else if (type == 'call') {
        final String callId = (data['callId'] ?? '').toString();

        final String callerName = (data['callerName'] ?? 'Someone').toString();

        final String callerPic = (data['callerPic'] ?? '').toString();

        final String videoValue =
        (data['isVideo'] ?? 'false').toString().toLowerCase();

        final bool isVideo = videoValue == 'true' || videoValue == '1';

        if (callId.isEmpty) {
          if (kDebugMode) {
            print('Cannot open call notification: callId is missing.');
          }
          return;
        }

        final navigator = NavigationService.navigatorKey.currentState;

        if (navigator == null || !navigator.mounted) return;

        await navigator.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => CallScreen(
              callId: callId,
              name: callerName,
              photo: callerPic,
              isVideo: isVideo,
              isIncoming: true,
            ),
          ),
        );
      } else {
        if (kDebugMode) {
          print('No navigation destination for notification type: $type');
        }
      }
    } catch (e, stackTrace) {
      if (kDebugMode) {
        print('Error handling notification tap: $e');
        print(stackTrace);
      }
    } finally {
      _isHandlingNotification = false;
    }
  }

  /// Handles a message received while the app is already open.
  Future<void> _handleForegroundMessage(RemoteMessage message) async {
// Notify any widgets listening to the notification stream.
    _notificationController.add(message.data);

    final RemoteNotification? notification = message.notification;

// Use data fields as a fallback for data-only notifications.
    final String? title =
        notification?.title ?? message.data['title']?.toString();

    final String? body = notification?.body ?? message.data['body']?.toString();

    if ((title == null || title.isEmpty) && (body == null || body.isEmpty)) {
// No visible notification text was provided.
      return;
    }

    const AndroidNotificationDetails androidDetails =
    AndroidNotificationDetails(
      'high_importance_channel',
      'High Importance Notifications',
      channelDescription: 'Notifications for Wepree messages and activity.',
      importance: Importance.max,
      priority: Priority.high,
      playSound: true,
    );

    const DarwinNotificationDetails iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    const NotificationDetails notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    await _localNotifications.show(
      notification.hashCode != 0
          ? notification.hashCode
          : DateTime.now().millisecondsSinceEpoch.remainder(2147483647),
      title ?? 'Wepree',
      body ?? 'You have a new notification.',
      notificationDetails,
      payload: jsonEncode(message.data),
    );
  }

  /// Displays a local notification from supplied notification data.
  Future<void> showLocalNotification(
      Map<String, dynamic> data,
      ) async {
    final String title = (data['title'] ?? 'Wepree').toString();

    final String body =
    (data['body'] ?? 'You have a new notification.').toString();

    const AndroidNotificationDetails androidDetails =
    AndroidNotificationDetails(
      'high_importance_channel',
      'High Importance Notifications',
      channelDescription: 'Notifications for Wepree messages and activity.',
      importance: Importance.max,
      priority: Priority.high,
      playSound: true,
    );

    const DarwinNotificationDetails iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    const NotificationDetails details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    await _localNotifications.show(
      DateTime.now().millisecondsSinceEpoch.remainder(2147483647),
      title,
      body,
      details,
      payload: jsonEncode(data),
    );
  }

  /// Stores the device's FCM token under the authenticated user's account.
  Future<void> _saveTokenToFirestore(String token) async {
    final String? uid = FirebaseAuth.instance.currentUser?.uid;

    if (uid == null) {
      debugPrint('WEPREE PUSH: No signed-in user yet; token not saved.');
      return;
    }
    if (_lastSavedToken == token && _lastSavedUid == uid) return;

    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('tokens')
          .doc(token)
          .set({
        'token': token,
        'platform': Platform.operatingSystem,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      _lastSavedToken = token;
      _lastSavedUid = uid;
      debugPrint('WEPREE PUSH: Token saved to users/$uid/tokens.');
    } catch (e) {
      debugPrint('WEPREE PUSH: Firestore token save failed: $e');
    }
  }
}


