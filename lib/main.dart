import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:provider/provider.dart';
import 'package:wepree_beta_3/services/user_activity_service.dart';
import 'package:wepree_beta_3/firebase_options.dart';
import 'package:wepree_beta_3/services/deep_link_service.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/navigationservice.dart';
import 'package:wepree_beta_3/services/notificationservice.dart';
import 'package:wepree_beta_3/services/app_unread_service.dart';
import 'package:wepree_beta_3/splash_screen.dart';
import 'package:wepree_beta_3/services/global_poll_service.dart';

@pragma('vm:entry-point')
Future<void> backgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Instantiate early to capture links that launched the app.
  final links = DeepLinkService.instance;
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await dotenv.load(fileName: '.env');
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await FirebaseAppCheck.instance.activate(
    androidProvider: AndroidProvider.playIntegrity,
    appleProvider: AppleProvider.appAttestWithDeviceCheckFallback,
  );
  FirebaseMessaging.onBackgroundMessage(backgroundHandler);
  GlobalPollService.instance.start();
  await links.initialize(NavigationService.navigatorKey);
  runApp(MultiProvider(
    providers: [ChangeNotifierProvider(create: (_) => ThemeProvider())],
    child: const MyApp(),
  ));
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});
  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  @override
  void initState() {
    super.initState();
    UserActivityService.instance.start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      NotificationService().init();
    });
  }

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
