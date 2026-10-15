import 'package:flutter/material.dart';

abstract class NavigationService {
  static var navigatorKey;

  // A global key for the navigator state, allowing navigation from anywhere.  static final GlobalKey<NavigatorState> navigatorKey =
  GlobalKey<NavigatorState>();

  // A convenience getter for the current context.
  static BuildContext? get currentContext => navigatorKey.currentContext;
}
 