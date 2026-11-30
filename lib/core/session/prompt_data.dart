import "dart:async";

import "package:flutter/foundation.dart";

/// Whether the signed-in client's waiver list, signatures, and tour flags
/// have been loaded from the server (or confirmed empty).
///
/// Starts true so widget tests that never run a bootstrap still work. A
/// real sign-in sets it false until those loads finish, so the waiver and
/// how-to tours cannot run against the built-in sample data or a cache
/// that has not yet been filled in.
class PromptData {
  static final ValueNotifier<bool> ready = ValueNotifier(true);

  static bool _waivers = true;
  static bool _signatures = true;

  /// Call at the start of a signed-in data load.
  static void beginLoad() {
    _waivers = false;
    _signatures = false;
    ready.value = false;
  }

  static void waiversLoaded() {
    _waivers = true;
    _maybeReady();
  }

  static void signaturesLoaded() {
    _signatures = true;
    _maybeReady();
  }

  static void _maybeReady() {
    if (_waivers && _signatures && !ready.value) ready.value = true;
  }

  static Future<void> whenReady() {
    if (ready.value) return Future<void>.value();
    final done = Completer<void>();
    void listener() {
      if (!ready.value) return;
      ready.removeListener(listener);
      if (!done.isCompleted) done.complete();
    }

    ready.addListener(listener);
    return done.future;
  }

  /// Staff shells do not wait on client waiver or tour flags.
  static void markReadyViaStaff() {
    _waivers = true;
    _signatures = true;
    ready.value = true;
  }

  static void reset() {
    _waivers = true;
    _signatures = true;
    ready.value = true;
  }
}
