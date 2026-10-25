import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:provider/provider.dart';

import 'package:wepree_beta_3/firebase_options.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/services/navigationservice.dart';
import 'package:wepree_beta_3/services/notificationservice.dart';
import 'package:wepree_beta_3/splash_screen.dart';

@pragma('vm:entry-point')
Future<void> backgroundHandler(RemoteMessage message) async {
await Firebase.initializeApp(
options: DefaultFirebaseOptions.currentPlatform,
);


if (kDebugMode) {
print('Background message: ${message.messageId}');
print('Background message data: ${message.data}');
}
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
appleProvider: kDebugMode
? AppleProvider.debug
    : AppleProvider.appAttest,
);

FirebaseMessaging.onBackgroundMessage(backgroundHandler);

runApp(
MultiProvider(
providers: [
ChangeNotifierProvider(
create: (_) => ThemeProvider(),
),
],
child: const MyApp(),
),
);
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

// Start notification setup after the first frame, when the navigator
// has had an opportunity to mount.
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
