import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/updates/app_update.dart";

const _appStore = "https://apps.apple.com/app/id000";
const _playStore = "https://play.google.com/store/apps/details?id=com.fitnessworkout.onefitness";

AppUpdateConfig config({
  String min = "1.0.0",
  String latest = "1.2.0",
  bool force = false,
  String url = _appStore,
  String playUrl = _playStore,
  String? iosMin,
  String? iosLatest,
  bool? iosForce,
  String? androidMin,
  String? androidLatest,
  bool? androidForce,
}) =>
    AppUpdateConfig(
      minSupportedVersion: min,
      latestVersion: latest,
      message: AppUpdateConfig.fallbackMessage,
      forceUpdate: force,
      appStoreUrl: url,
      playStoreUrl: playUrl,
      iosMinSupportedVersion: iosMin,
      iosLatestVersion: iosLatest,
      iosForceUpdate: iosForce,
      androidMinSupportedVersion: androidMin,
      androidLatestVersion: androidLatest,
      androidForceUpdate: androidForce,
    );

void main() {
  test("a current install is left alone", () {
    expect(
      updatePromptFor(installed: "1.2.0", config: config(), platform: UpdatePlatform.ios),
      UpdatePrompt.none,
    );
    expect(
      updatePromptFor(installed: "1.2.0", config: config(), platform: UpdatePlatform.android),
      UpdatePrompt.none,
    );
    expect(compareAppVersions("1.0.8+10", "1.0.8"), 0);
  });

  test("an older install gets a dismissible prompt, and a too-old one is blocked", () {
    expect(
      updatePromptFor(installed: "1.1.0", config: config(), platform: UpdatePlatform.ios),
      UpdatePrompt.optional,
    );
    expect(
      updatePromptFor(installed: "0.9.0", config: config(), platform: UpdatePlatform.android),
      UpdatePrompt.blocking,
    );
    expect(
      updatePromptFor(installed: "1.1.0", config: config(force: true), platform: UpdatePlatform.ios),
      UpdatePrompt.blocking,
    );
  });

  test("the placeholder store link is not treated as a real address", () {
    expect(storeLinkReady(AppUpdateConfig.placeholderUrl), isFalse);
    expect(storeLinkReady(AppUpdateConfig.playPlaceholderUrl), isFalse);
    expect(storeLinkReady(""), isFalse);
    expect(storeLinkReady("   "), isFalse);
    expect(appStoreLinkReady(AppUpdateConfig.placeholderUrl), isFalse);
    expect(storeLinkReady(_appStore), isTrue);
    expect(storeLinkReady(_playStore), isTrue);
    final parsed = AppUpdateConfig.fromJson({
      "min_supported_version": "1.0.0",
      "latest_version": "1.0.8",
      "update_message": "",
      "force_update": false,
      "app_store_url": "APP_STORE_LINK",
    });
    expect(parsed.message, AppUpdateConfig.fallbackMessage);
    expect(parsed.appStoreUrl, "APP_STORE_LINK");
    expect(parsed.playStoreUrl, "");
  });

  test("fromJson reads shared fields and per-platform overrides", () {
    final parsed = AppUpdateConfig.fromJson({
      "min_supported_version": "1.0.0",
      "latest_version": "1.1.5",
      "update_message": "Please update.",
      "force_update": false,
      "app_store_url": _appStore,
      "play_store_url": _playStore,
      "ios_min_supported_version": "1.2.14",
      "ios_latest_version": "1.2.14",
      "ios_force_update": true,
      "android_min_supported_version": "1.1.5",
      "android_latest_version": "1.1.5",
      "android_force_update": false,
    });
    expect(parsed.minSupportedVersion, "1.0.0");
    expect(parsed.latestVersion, "1.1.5");
    expect(parsed.message, "Please update.");
    expect(parsed.forceUpdate, isFalse);
    expect(parsed.appStoreUrl, _appStore);
    expect(parsed.playStoreUrl, _playStore);
    expect(parsed.minSupportedVersionFor(UpdatePlatform.ios), "1.2.14");
    expect(parsed.latestVersionFor(UpdatePlatform.ios), "1.2.14");
    expect(parsed.forceUpdateFor(UpdatePlatform.ios), isTrue);
    expect(parsed.minSupportedVersionFor(UpdatePlatform.android), "1.1.5");
    expect(parsed.latestVersionFor(UpdatePlatform.android), "1.1.5");
    expect(parsed.forceUpdateFor(UpdatePlatform.android), isFalse);
    expect(parsed.storeUrlFor(UpdatePlatform.ios), _appStore);
    expect(parsed.storeUrlFor(UpdatePlatform.android), _playStore);
  });

  test("fromJson treats blank platform overrides as missing", () {
    final parsed = AppUpdateConfig.fromJson({
      "min_supported_version": "1.0.0",
      "latest_version": "1.1.0",
      "update_message": "Please update.",
      "force_update": false,
      "app_store_url": _appStore,
      "play_store_url": _playStore,
      "ios_min_supported_version": "  ",
      "ios_latest_version": "",
      "android_min_supported_version": "\t",
      "android_latest_version": " ",
      "ios_force_update": null,
      "android_force_update": null,
    });
    expect(parsed.iosMinSupportedVersion, isNull);
    expect(parsed.iosLatestVersion, isNull);
    expect(parsed.androidMinSupportedVersion, isNull);
    expect(parsed.androidLatestVersion, isNull);
    expect(parsed.iosForceUpdate, isNull);
    expect(parsed.androidForceUpdate, isNull);
    expect(parsed.minSupportedVersionFor(UpdatePlatform.ios), "1.0.0");
    expect(parsed.latestVersionFor(UpdatePlatform.android), "1.1.0");
    expect(parsed.forceUpdateFor(UpdatePlatform.ios), isFalse);
  });

  test("iOS uses ios_* overrides when present and shared fields when they are blank", () {
    final overridden = config(
      min: "1.0.0",
      latest: "1.1.0",
      force: false,
      iosMin: "1.2.14",
      iosLatest: "1.2.14",
      iosForce: true,
    );
    expect(overridden.minSupportedVersionFor(UpdatePlatform.ios), "1.2.14");
    expect(overridden.latestVersionFor(UpdatePlatform.ios), "1.2.14");
    expect(overridden.forceUpdateFor(UpdatePlatform.ios), isTrue);
    expect(
      updatePromptFor(installed: "1.2.13", config: overridden, platform: UpdatePlatform.ios),
      UpdatePrompt.blocking,
    );

    final fallback = config(min: "1.1.5", latest: "1.1.5", force: true);
    expect(fallback.minSupportedVersionFor(UpdatePlatform.ios), "1.1.5");
    expect(fallback.latestVersionFor(UpdatePlatform.ios), "1.1.5");
    expect(fallback.forceUpdateFor(UpdatePlatform.ios), isTrue);
    expect(
      updatePromptFor(installed: "1.1.4", config: fallback, platform: UpdatePlatform.ios),
      UpdatePrompt.blocking,
    );
  });

  test("Android uses android_* overrides when present and shared fields when they are blank", () {
    final overridden = config(
      min: "1.2.14",
      latest: "1.2.14",
      force: true,
      androidMin: "1.1.5",
      androidLatest: "1.1.5",
      androidForce: false,
    );
    expect(overridden.minSupportedVersionFor(UpdatePlatform.android), "1.1.5");
    expect(overridden.latestVersionFor(UpdatePlatform.android), "1.1.5");
    expect(overridden.forceUpdateFor(UpdatePlatform.android), isFalse);
    expect(
      updatePromptFor(installed: "1.1.5", config: overridden, platform: UpdatePlatform.android),
      UpdatePrompt.none,
    );

    final fallback = config(min: "1.0.0", latest: "1.1.5", force: false);
    expect(fallback.minSupportedVersionFor(UpdatePlatform.android), "1.0.0");
    expect(fallback.latestVersionFor(UpdatePlatform.android), "1.1.5");
    expect(fallback.forceUpdateFor(UpdatePlatform.android), isFalse);
    expect(
      updatePromptFor(installed: "1.1.0", config: fallback, platform: UpdatePlatform.android),
      UpdatePrompt.optional,
    );
  });

  test("iOS can be forced to 1.2.14 while Android stays on 1.1.5", () {
    final split = config(
      min: "1.0.0",
      latest: "1.1.5",
      force: false,
      iosMin: "1.2.14",
      iosLatest: "1.2.14",
      iosForce: true,
      androidMin: "1.1.5",
      androidLatest: "1.1.5",
      androidForce: false,
    );
    expect(
      updatePromptFor(installed: "1.2.13", config: split, platform: UpdatePlatform.ios),
      UpdatePrompt.blocking,
    );
    expect(
      updatePromptFor(installed: "1.2.13", config: split, platform: UpdatePlatform.android),
      UpdatePrompt.none,
    );
  });

  test("web and other platforms never ask for a store update", () {
    final forced = config(min: "9.0.0", latest: "9.0.0", force: true);
    expect(
      updatePromptFor(installed: "1.0.0", config: forced, platform: UpdatePlatform.web),
      UpdatePrompt.none,
    );
    expect(
      updatePromptFor(installed: "1.0.0", config: forced, platform: UpdatePlatform.other),
      UpdatePrompt.none,
    );
  });

  test("store URLs stay on the matching platform and Android never uses the Apple link", () {
    final both = config();
    expect(both.storeUrlFor(UpdatePlatform.ios), _appStore);
    expect(both.storeUrlFor(UpdatePlatform.android), _playStore);
    expect(both.storeUrlFor(UpdatePlatform.web), "");
    expect(both.storeUrlFor(UpdatePlatform.other), "");

    final appleOnly = config(playUrl: "");
    expect(appleOnly.storeUrlFor(UpdatePlatform.android), "");
    expect(appleOnly.storeUrlFor(UpdatePlatform.android), isNot(_appStore));
    expect(storeLinkReady(appleOnly.storeUrlFor(UpdatePlatform.android)), isFalse);
  });
}
