import "dart:convert";

import "package:flutter/foundation.dart";
import "package:flutter_local_notifications/flutter_local_notifications.dart";

import "../chat/chat_formatting.dart";
import "../chat/live_messages.dart";
import "notification_handoff.dart";

/// Shows the banner for a push that arrives while the app is in front.
///
/// iOS and Android both hide an FCM `notification` message in that state.
/// The tap comes back here with the same data map the background tap uses,
/// including a cold start from the banner after the app was killed.
class LocalPush {
  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static const _channelId = "onefitness_alerts";

  static Future<void> ensureReady() async {
    if (_ready || kIsWeb) return;
    try {
      const android = AndroidInitializationSettings("@mipmap/ic_launcher");
      const ios = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _plugin.initialize(
        const InitializationSettings(android: android, iOS: ios),
        onDidReceiveNotificationResponse: _onTap,
      );
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(const AndroidNotificationChannel(
            _channelId,
            "ONE Fitness",
            description: "Bookings, messages, and reminders",
            importance: Importance.high,
          ));
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final payload = launch?.notificationResponse?.payload;
      if (launch?.didNotificationLaunchApp == true && payload != null && payload.isNotEmpty) {
        _deliver(payload);
      }
      _ready = true;
    } catch (e) {
      debugPrint("LocalPush.ensureReady failed: $e");
    }
  }

  static Future<void> present(Map<String, dynamic> data) async {
    if (kIsWeb) return;
    if (!_ready) await ensureReady();
    if (!_ready) return;
    try {
      final title = data["title"]?.toString().trim();
      final rawBody = data["body"]?.toString().trim() ?? "";
      final body = isLiveChatPush(data) ? stripChatFormatting(rawBody) : rawBody;
      final id = DateTime.now().millisecondsSinceEpoch.remainder(100000);
      await _plugin.show(
        id,
        (title == null || title.isEmpty) ? "ONE Fitness" : title,
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            "ONE Fitness",
            channelDescription: "Bookings, messages, and reminders",
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        payload: jsonEncode(data.map((key, value) => MapEntry(key, value?.toString() ?? ""))),
      );
    } catch (e) {
      debugPrint("LocalPush.present failed: $e");
    }
  }

  static void _onTap(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;
    _deliver(payload);
  }

  static void _deliver(String payload) {
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) {
        NotificationHandoff.receive(Map<String, dynamic>.from(decoded));
      }
    } catch (e) {
      debugPrint("LocalPush tap payload: $e");
      NotificationHandoff.receive(const {});
    }
  }
}
