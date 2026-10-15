import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:provider/provider.dart';
import 'package:wepree_beta_3/firebase_options.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/navigationservice.dart';
import 'package:wepree_beta_3/services/notificationservice.dart';
import 'package:wepree_beta_3/splash_screen.dart';
import 'package:flutter/services.dart';

@pragma('vm:entry-point')
Future<void> backgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // If it's a data-only message, show local notification
  if (message.notification == null && message.data.isNotEmpty) {
    await NotificationService().showLocalNotification(message.data);
  }

  // Optional: Log or handle other logic
  print('Background message: ${message.messageId}');
}

Future<void> main() async {
  
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  await dotenv.load(fileName: '.env');

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  await FirebaseAppCheck.instance.activate(
    androidProvider: kDebugMode
        ? AndroidProvider.debug
        : AndroidProvider.playIntegrity,
          appleProvider: !kDebugMode
        ? AppleProvider.appAttest:
        AppleProvider.debug,
  );

  FirebaseMessaging.onBackgroundMessage(backgroundHandler);

  await NotificationService().init();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
      ],
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: NavigationService.navigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'Wepree',
      theme: Provider.of<ThemeProvider>(context).themeData,
      home: const SplashScreen(title: 'Wepree'),
    );
  }
}
