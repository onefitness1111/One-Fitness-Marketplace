import "package:firebase_messaging/firebase_messaging.dart";
import "package:flutter/foundation.dart";
import "package:flutter/material.dart";
import "package:shared_preferences/shared_preferences.dart";
import "../platform/host_platform.dart";
import "../theme/app_colors.dart";
import "../widgets/widgets.dart";

/// iPhones can hide message previews on the lock screen ("When Unlocked" or
/// "Never"), so a coach's message shows up as just "Notification". Right
/// after someone allows notifications on iOS we show this once, and the
/// Notification Preferences screen keeps a small note with the same steps.
/// Not shown on the web or Android.

const kIosPreviewTipTitle = "See full messages on your lock screen";
const kIosPreviewTipBody =
    "Your iPhone may hide message previews on the lock screen. To see them, open "
    "the Settings app > Notifications > ONE Fitness > Show Previews > Always.";
const kIosPreviewTipShownKey = "ios_preview_tip_shown";

/// Tests set this to pretend to be (or not be) an iPhone.
@visibleForTesting
bool? debugIosPreviewTipPlatformOverride;

bool get iosPreviewTipApplies =>
    debugIosPreviewTipPlatformOverride ?? (!kIsWeb && hostIsIOS);

/// True the first time it is called on an iPhone, false after that and
/// everywhere else. Remembered in local prefs.
Future<bool> takeIosPreviewTipOnce() async {
  if (!iosPreviewTipApplies) return false;
  try {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(kIosPreviewTipShownKey) == true) return false;
    await prefs.setBool(kIosPreviewTipShownKey, true);
    return true;
  } catch (_) {
    return false;
  }
}

Future<AuthorizationStatus?> _pushStatus() async {
  if (!iosPreviewTipApplies) return null;
  try {
    return (await FirebaseMessaging.instance.getNotificationSettings()).authorizationStatus;
  } catch (_) {
    return null;
  }
}

/// Runs [request] (which may show the system permission prompt) and, when
/// that turned an undecided iPhone into an allowed one, shows the tip once.
Future<void> requestPushThenIosTip(BuildContext context, Future<void> Function() request) async {
  final before = await _pushStatus();
  await request();
  if (before != AuthorizationStatus.notDetermined) return;
  final after = await _pushStatus();
  final allowed = after == AuthorizationStatus.authorized || after == AuthorizationStatus.provisional;
  if (!allowed || !context.mounted) return;
  await showIosPreviewTipOnce(context);
}

Future<void> showIosPreviewTipOnce(BuildContext context) async {
  if (!await takeIosPreviewTipOnce() || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.line),
      ),
      title: Text(kIosPreviewTipTitle,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.txt)),
      content: Text(kIosPreviewTipBody,
          style: TextStyle(fontSize: 13, color: AppColors.txt, height: 1.45)),
      actions: [
        BtnGold(onPressed: () => Navigator.of(ctx).pop(), child: const Text("Got it")),
      ],
    ),
  );
}

/// The small note under App notifications. Nothing off iOS.
class IosPreviewTipNote extends StatelessWidget {
  const IosPreviewTipNote({super.key});

  @override
  Widget build(BuildContext context) {
    if (!iosPreviewTipApplies) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        "Tip: $kIosPreviewTipBody",
        style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.4),
      ),
    );
  }
}
