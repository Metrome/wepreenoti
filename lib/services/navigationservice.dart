
import 'package:flutter/material.dart';

abstract class NavigationService {
// Global navigator key used for navigation from anywhere in Wepree.
static final GlobalKey<NavigatorState> navigatorKey =
GlobalKey<NavigatorState>();

// Convenience getter for the current navigation context.
static BuildContext? get currentContext =>
navigatorKey.currentContext;
}
