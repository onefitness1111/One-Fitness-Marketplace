import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/platform/social_share_plan.dart";

void main() {
  const realId = "123456789012345";
  const placeholder = "META_APP_ID_PLACEHOLDER";

  test("a placeholder Meta App ID is not treated as real", () {
    expect(metaAppIdIsReal(placeholder), isFalse);
    expect(metaAppIdIsReal(""), isFalse);
    expect(metaAppIdIsReal("  "), isFalse);
    expect(metaAppIdIsReal("abc123456"), isFalse);
    expect(metaAppIdIsReal("12345"), isFalse);
    expect(metaAppIdIsReal(realId), isTrue);
  });

  SharePlan plan({
    required ShareDestination destination,
    bool video = false,
    bool ios = true,
    bool installed = true,
    String metaAppId = realId,
  }) {
    return planShareDestination(
      destination: destination,
      video: video,
      ios: ios,
      installed: installed,
      metaAppId: metaAppId,
    );
  }

  test("More options always opens the share sheet", () {
    final sheet = plan(destination: ShareDestination.more, installed: false);
    expect(sheet.route, ShareRoute.systemSheet);
    expect(sheet.notice, isNull);
  });

  test("Story falls back when Instagram is missing or the App ID is a placeholder", () {
    final missing = plan(
      destination: ShareDestination.story,
      installed: false,
    );
    expect(missing.route, ShareRoute.systemSheet);
    expect(missing.notice, instagramMissingNotice);

    final placeholderPlan = plan(
      destination: ShareDestination.story,
      metaAppId: placeholder,
    );
    expect(placeholderPlan.route, ShareRoute.systemSheet);
    expect(placeholderPlan.notice, storyNotReadyNotice);

    final ready = plan(destination: ShareDestination.story);
    expect(ready.route, ShareRoute.instagramStory);
    expect(ready.notice, isNull);
  });

  test("a photo Reel does not open the Reel composer", () {
    final iphone = plan(destination: ShareDestination.reel);
    expect(iphone.route, ShareRoute.instagramLibrary);
    expect(iphone.notice, reelPhotoNotice);

    final android = plan(destination: ShareDestination.reel, ios: false);
    expect(android.route, ShareRoute.instagramSend);
    expect(android.notice, reelPhotoNotice);

    final missing = plan(destination: ShareDestination.reel, installed: false);
    expect(missing.route, ShareRoute.systemSheet);
    expect(missing.notice, instagramMissingNotice);
  });

  test("a video Reel uses the Reel hand-off only with a real App ID", () {
    final ready = plan(destination: ShareDestination.reel, video: true);
    expect(ready.route, ShareRoute.instagramReel);
    expect(ready.notice, isNull);

    final placeholderPlan = plan(
      destination: ShareDestination.reel,
      video: true,
      metaAppId: placeholder,
    );
    expect(placeholderPlan.route, ShareRoute.systemSheet);
    expect(placeholderPlan.notice, reelNotReadyNotice);
  });

  test("Facebook falls back until the App ID is real and the app is installed", () {
    final missing = plan(
      destination: ShareDestination.facebook,
      installed: false,
    );
    expect(missing.route, ShareRoute.systemSheet);
    expect(missing.notice, facebookMissingNotice);

    final placeholderPlan = plan(
      destination: ShareDestination.facebook,
      metaAppId: placeholder,
    );
    expect(placeholderPlan.route, ShareRoute.systemSheet);
    expect(placeholderPlan.notice, facebookNotReadyNotice);

    final ready = plan(destination: ShareDestination.facebook, video: true);
    expect(ready.route, ShareRoute.facebookStory);
    expect(ready.notice, isNull);
  });

  test("X opens in the app on Android and the share sheet on iPhone", () {
    final android = plan(destination: ShareDestination.x, ios: false);
    expect(android.route, ShareRoute.xSend);
    expect(android.notice, isNull);

    final iphone = plan(destination: ShareDestination.x);
    expect(iphone.route, ShareRoute.systemSheet);
    expect(iphone.notice, isNull);

    final missing = plan(destination: ShareDestination.x, installed: false);
    expect(missing.route, ShareRoute.systemSheet);
    expect(missing.notice, xMissingNotice);
  });
}
