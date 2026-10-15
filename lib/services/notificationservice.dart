import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:wepree_beta_3/screens/callscreen.dart';
import 'package:wepree_beta_3/screens/chatscreen.dart';
import 'package:wepree_beta_3/services/navigationservice.dart';


class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
  FlutterLocalNotificationsPlugin();

  // Notification Receiver Stream
  final _notificationController = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get notificationStream => _notificationController.stream;

  get senderData => null;

  Future<void> init() async {
    // 1️⃣ Request permission
    NotificationSettings settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    if (settings.authorizationStatus == AuthorizationStatus.authorized) {
      if (kDebugMode) print('User granted permission');
    }

    // 2️⃣ Initialize local notifications
    const AndroidInitializationSettings androidInit =
    AndroidInitializationSettings('@mipmap/ic_launcher');

    const InitializationSettings initSettings =
    InitializationSettings(android: androidInit);

    await _localNotifications.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload != null) {
          try {
            final Map<String, dynamic> data = jsonDecode(payload);
            _handleNotificationClick(data);
          } catch (e) {
            if (kDebugMode) print('Error decoding notification payload: $e');
          }
        }
      },
    );

    // 3️⃣ Get FCM token & save immediately
    try {
      String? token = await _messaging.getToken();
      if (token != null) {
        await _saveTokenToFirestore(token);
      }
    } catch (e) {
      if (kDebugMode) print("FCM Token error: $e");
    }

    // 4️⃣ Listen for token refresh
    _messaging.onTokenRefresh.listen(_saveTokenToFirestore);

    // 5️⃣ Foreground message handler
    FirebaseMessaging.onMessage.listen(_handleForegroundMessage);

    // 6️⃣ App opened from background
    FirebaseMessaging.onMessageOpenedApp.listen(_navigateToScreen);

    // 7️⃣ App opened from terminated state
    final initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) {
      _navigateToScreen(initialMessage);
    }
  }

  void _navigateToScreen(RemoteMessage message) {
    _handleNotificationClick(message.data);
  }


  void _handleNotificationClick(Map<String, dynamic> data) async {
    final navigator = NavigationService.navigatorKey.currentState;
    if (navigator == null) return;

    final String? type = data['type'];
    if (type == 'user_chat' || type == 'wepree_request' || type == 'wepree_back') {
      final String? chatId = data['chatId'] ?? data['groupId']; 
      final String? senderId = data['senderId'];

      if (chatId != null && senderId != null) {
        // Fetch sender data to get correct name and handle
        final doc = await FirebaseFirestore.instance.collection('users').doc(senderId).get();
        final senderData = doc.data() ?? {};
        final name = senderData['fullName'] ?? 'User';
        final handle = senderData['handle'] != null ? '@${senderData['handle']}' : null;
        final photo = senderData['profilePic'] ?? '';

        navigator.push(MaterialPageRoute(
          builder: (_) => UserChatScreen(
            chatId: chatId,
            recipientId: senderId,
            recipientName: name,
            recipientPhoto: photo,
            recipientHandle: handle,
          ),
        ));
      }
    } else if (type == 'call') {
      final String? callId = data['callId'];
      final String? callerName = data['callerName'];
      final String? callerPic = data['callerPic'];
      final bool isVideo = data['isVideo'] == 'true';

      if (callId != null) {
        navigator.push(MaterialPageRoute(
          builder: (_) => CallScreen(
            callId: callId,
            name: callerName ?? 'Someone',
            photo: callerPic ?? '',
            isVideo: isVideo,
            isIncoming: true,
          ),
        ));
      }
    }
  }

  Future<void> _saveTokenToFirestore(String token) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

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
      });
    } catch (e) {
      if (kDebugMode) print('❌ Failed to save FCM token: $e');
    }
  }

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    RemoteNotification? notification = message.notification;
    AndroidNotification? android = message.notification?.android;

    if (notification != null) {
      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'high_importance_channel',
        'High Importance Notifications',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
      );

      // Broadcast the data to listeners
      _notificationController.add(message.data);

      await _localNotifications.show(
        notification.hashCode,
        notification.title,
        notification.body,
        const NotificationDetails(android: androidDetails),
        payload: jsonEncode(message.data),
      );
    }
  }

  Future<void> showLocalNotification(Map<String, dynamic> data) async {}
}
