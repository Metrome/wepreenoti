import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError(
        'Web platform not configured.',
      );
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      case TargetPlatform.macOS:
        return ios;
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  /// 🔹 ANDROID (from google-services.json)
  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyBNXWujEcPhxkwMupAT9Y5N6KcqSU-TVhE',
    appId: '1:456113672470:android:38051780c2a512dbc34037',
    messagingSenderId: '456113672470',
    projectId: 'ypree3-606c1',
    storageBucket: 'ypree3-606c1.firebasestorage.app',
  );


  // 🔹 iOS (from GoogleService-Info.plist)
  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyBJY-YESfTh7YTxTsZVefZq_h8yk8pA2xA',
    appId: '1:456113672470:ios:0487608100f96785c34037',
    messagingSenderId: '456113672470',
    projectId: 'ypree3-606c1',
    storageBucket: 'ypree3-606c1.firebasestorage.app',
    iosBundleId: 'com.example.yPreeBeta3',
  );

}