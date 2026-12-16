import "dart:async";

import "package:app_tracking_transparency/app_tracking_transparency.dart";
import "package:facebook_app_events/facebook_app_events.dart";
import "package:flutter/foundation.dart" show kIsWeb;
import "package:shared_preferences/shared_preferences.dart";

import "../platform/host_platform.dart";

/// Meta App ID. Must match `FacebookAppID` in `ios/Runner/Info.plist` and
/// `facebook_app_id` in `android/app/src/main/res/values/strings.xml`.
///
/// Left as a placeholder on purpose. While it is empty or still this value,
/// nothing in this file talks to the Facebook SDK.
const kMetaAppId = "META_APP_ID_PLACEHOLDER";

/// Meta client token. Must match `FacebookClientToken` and
/// `facebook_client_token`. Same placeholder rule as [kMetaAppId].
const kMetaClientToken = "META_CLIENT_TOKEN_PLACEHOLDER";

const _kAttAsked = "meta_att_prompted";

/// Client-only Meta App Events. Every call is silent: it never throws, and
/// the screens that call it do not wait on it.
///
/// Nothing is sent on web, or until both [kMetaAppId] and [kMetaClientToken]
/// are replaced with the real values. No names, emails, phones, or health
/// data are included in any event.
class MetaEvents {
  MetaEvents._();

  static final FacebookAppEvents _events = FacebookAppEvents();
  static Future<void>? _starting;
  static bool _ready = false;
  static Future<void>? _trackingAsk;
  static final Set<String> _loggedPurchases = <String>{};

  static const contentMembership = "membership";
  static const contentPackage = "package";
  static const contentSingleSession = "single_session";
  static const contentProduct = "product";

  /// True only when this build has a real App ID and client token.
  static bool get isConfigured {
    final id = kMetaAppId.trim();
    final token = kMetaClientToken.trim();
    if (id.isEmpty || token.isEmpty) return false;
    if (id == "META_APP_ID_PLACEHOLDER") return false;
    if (token == "META_CLIENT_TOKEN_PLACEHOLDER") return false;
    return true;
  }

  static bool get _enabled => !kIsWeb && isConfigured;

  /// After the first frame. Safe to call more than once.
  static void start() {
    if (!_enabled) return;
    _starting ??= _start();
  }

  static Future<void> _start() async {
    try {
      // iOS rejects every other call until this has succeeded.
      await _events.initializeSdk();
      // Limited Data Use, geolocation mode (country 0, state 0).
      await _events.setDataProcessingOptions(["LDU"], country: 0, state: 0);
      // Deep links (password reset, checkout return) must not ride along
      // on events. The native flags are the default; this keeps them off
      // after a manual init.
      await _events.setAutoLogMetaDataEnabled(false);
      _ready = true;
    } catch (_) {
      _ready = false;
    }
  }

  static void _fire(Future<void> Function() send) {
    if (!_enabled) return;
    unawaited(() async {
      try {
        final starting = _starting ??= _start();
        await starting;
        if (!_ready) return;
        await send();
      } catch (_) {}
    }());
  }

  /// After a client creates their own account. Not coach signup, and not
  /// an account a coach created for someone.
  static void logCompletedRegistration() {
    _fire(() => _events.logCompletedRegistration(registrationMethod: "email"));
  }

  /// After a coach application is submitted. No fields from the form.
  static void logSubmitApplication() {
    _fire(() => _events.logSubmitApplication());
  }

  /// When a client's Payment Sheet is about to open. [amountCents] is the
  /// amount the server returned, in cents, sent as dollars.
  static void logInitiateCheckout({
    required int? amountCents,
    required String contentType,
  }) {
    _fire(
      () => _events.logInitiatedCheckout(
        totalPrice: amountCents == null ? null : amountCents / 100,
        currency: "USD",
        contentType: contentType,
      ),
    );
  }

  /// One confirmed card charge. [cardSettled] is false for a cancel, a
  /// failure, a free enroll, or a bank debit that is still processing.
  /// [chargeId] is only used so the same payment is not logged twice. It
  /// is not sent to Meta.
  static void logCardPurchase({
    required bool cardSettled,
    required int? amountCents,
    required String? chargeId,
  }) {
    if (!_enabled || !cardSettled) return;
    if (amountCents == null || amountCents <= 0) return;
    final key = chargeId?.trim() ?? "";
    if (key.isNotEmpty && !_loggedPurchases.add(key)) return;
    final dollars = amountCents / 100;
    _fire(() => _events.logPurchase(amount: dollars, currency: "USD"));
  }

  /// A client booked a session. No date, coach, or location.
  static void logSchedule() {
    _fire(() => _events.logSchedule());
  }

  /// iOS App Tracking Transparency, once per install.
  ///
  /// Call only after the notification permission request has finished.
  /// No-ops on web and Android, when measurement is off, when the system
  /// has already decided, and after the first attempt. Failure is silent.
  static Future<void> requestTrackingIfNeeded() {
    if (!_enabled || !hostIsIOS) return Future<void>.value();
    return _trackingAsk ??= _askTracking();
  }

  static Future<void> _askTracking() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_kAttAsked) == true) return;
      final status = await AppTrackingTransparency.trackingAuthorizationStatus;
      if (status != TrackingStatus.notDetermined) {
        await prefs.setBool(_kAttAsked, true);
        return;
      }
      // Remember before the dialog so a failure cannot ask again.
      await prefs.setBool(_kAttAsked, true);
      await AppTrackingTransparency.requestTrackingAuthorization();
    } catch (_) {}
  }
}
