import "package:flutter/foundation.dart";
import "package:wakelock_plus/wakelock_plus.dart";

/// Keeps the phone awake while a boxing round is on screen.
/// A device without the plugin (tests, web) just continues.
class ScreenAwake {
  static Future<void> hold() async {
    if (kIsWeb) return;
    try {
      await WakelockPlus.enable();
    } catch (e) {
      debugPrint("Screen awake unavailable: $e");
    }
  }

  static Future<void> release() async {
    if (kIsWeb) return;
    try {
      await WakelockPlus.disable();
    } catch (e) {
      debugPrint("Screen awake release skipped: $e");
    }
  }
}
