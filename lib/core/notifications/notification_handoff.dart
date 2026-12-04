import "package:flutter/foundation.dart";

import "../feature_flags.dart";
import "notification_router.dart";

/// Holds a tapped notification until the signed-in shell has painted.
///
/// A cold start delivers [FirebaseMessaging.getInitialMessage] before any
/// screen exists. A tap while signed out has to wait for login. Both sit
/// here and run once [markNavigatorReady] says the shell can navigate.
class NotificationHandoff {
  static Map<String, dynamic>? pending;
  static bool navigatorReady = false;
  static String? role;
  static void Function(NotificationTarget target)? _apply;

  static void receive(Map<String, dynamic> data) {
    if (!kBeepYourCoachEnabled && data["type"]?.toString() == "beep") return;
    pending = Map<String, dynamic>.from(data);
    _tryDeliver();
  }

  /// [role] is "client", "coach", or "owner". Call from the shell after its
  /// first frame, once a sign-in reset to the dashboard has finished.
  static void markNavigatorReady({
    required String role,
    required void Function(NotificationTarget target) apply,
  }) {
    navigatorReady = true;
    NotificationHandoff.role = role;
    _apply = apply;
    _tryDeliver();
  }

  static void unarm() {
    navigatorReady = false;
    role = null;
    _apply = null;
  }

  static void reset() {
    pending = null;
    unarm();
  }

  static void _tryDeliver() {
    if (!navigatorReady || role == null || _apply == null || pending == null) return;
    final data = pending!;
    pending = null;
    final apply = _apply!;
    try {
      final target = routeNotification(data, role: role);
      apply(target.fallback && target.screen.isEmpty ? NotificationTarget.home : target);
    } catch (e) {
      debugPrint("NotificationHandoff: $e");
      try {
        apply(NotificationTarget.home);
      } catch (err) {
        debugPrint("NotificationHandoff fallback: $err");
      }
    }
  }
}
