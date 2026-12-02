import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wepree_beta_3/screens/homescreen.dart';
import 'package:wepree_beta_3/screens/onboardingscreen.dart';
import 'package:wepree_beta_3/services/notificationservice.dart';
import 'package:wepree_beta_3/services/deep_link_service.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.title});
  final String title;
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    DeepLinkService.instance.setReady(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive);
    _navigateToNext();
  }

  Future<void> _navigateToNext() async {
    await Future.delayed(const Duration(seconds: 5));
    if (!mounted) return;
    final user = FirebaseAuth.instance.currentUser;
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => user != null
          ? const HomeScreen(title: '')
          : const OnboardingScreen(),
    ));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      NotificationService().onInitialScreenReady(
        isSignedIn: FirebaseAuth.instance.currentUser != null,
      );
      // HomeScreen releases deep links, including after a later login.
    });
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Colors.black, Colors.black],
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
          ),
        ),
        child: const Center(
          child: Image(
            image: AssetImage('assets/ypreesplash.jpg'),
            height: 500,
            width: 500,
          ),
        ),
      ),
    );
  }
}
