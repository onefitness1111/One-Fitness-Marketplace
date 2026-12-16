# Meta App Events

Client-side measurement so Meta Ads can optimize for installs and registrations. Nothing here runs until the placeholder App ID and client token are replaced. Until then the app behaves as it did before: the SDK is not initialized, no events are logged, and the tracking prompt is not shown.

Supabase auth, Firebase push, Stripe, Apple Health, bookings, and the web build are unchanged aside from the logging calls and the purchase amount carried back on `PaymentResult`.

## What was added

- `facebook_app_events` 0.35.0 and `app_tracking_transparency` 2.0.7. No native SDK was added by hand. The Flutter plugin brings Facebook SDK 19.
- `lib/core/analytics/meta_events.dart` wraps every call. Each one is fire-and-forget, catches its own errors, and does nothing on web or while the App ID or client token is still the placeholder.
- The SDK does not start by itself. iOS `FacebookAutoInitEnabled` and Android `com.facebook.sdk.AutoInitEnabled` are false. Dart calls `initializeSdk` after the first frame, and only when the IDs are real.
- Limited Data Use is set to geolocation mode (`LDU`, country 0, state 0) immediately after init.
- Automatic metadata logging is off (`FBSDKAutoLogMetaDataEnabled` / `com.facebook.sdk.AutoLogMetaDataEnabled`), so password-reset and checkout-return URLs are not attached to events. Install logging (`fb_mobile_activate_app`) stays on, which is the SDK default, and fires after init.
- App Tracking Transparency is iOS only. It is asked once, only after the notification permission request has finished, and only if the system status is still not determined. That is the sign-in path in `PushService.registerForCurrentUser` and the Turn on notifications tap. It is not asked on first launch before sign-in. The answer is remembered in SharedPreferences (`meta_att_prompted`).
- Events, from client screens only, with no name, email, phone, or health data:
  - `CompleteRegistration` with method `email`, after a client signs themselves up.
  - `SubmitApplication`, after a coach application is submitted.
  - `fb_mobile_initiated_checkout` with the amount in dollars, currency USD, and `fb_content_type` of `membership`, `package`, `single_session`, or `product`, when that client's Payment Sheet opens. A program or nutrition program is reported as `package`.
  - `Purchase` in dollars, currency USD, only after a card charge that is not a bank debit still processing. Not for staff purchase-for-client, balance fees, a free plan, or cash. The same charge is logged once.
  - `Schedule` with no parameters when a client books a session.

`fb_login_protocol_scheme` was not added. This app does not use Facebook Login, and the plugin does not require that string. No `SKAdNetworkItems` and no `UIApplicationSceneManifest` were added.

## Placeholders to replace

Use the App ID and client token from the Meta app. Do not leave the placeholder text in a store build if you want events. Replace every one of these with the same pair of values:

| Where | Key | Replace |
| --- | --- | --- |
| `ios/Runner/Info.plist` | `FacebookAppID` | `META_APP_ID_PLACEHOLDER` |
| `ios/Runner/Info.plist` | `FacebookClientToken` | `META_CLIENT_TOKEN_PLACEHOLDER` |
| `ios/Runner/Info.plist` | URL scheme inside `CFBundleURLTypes` | `fbMETA_APP_ID_PLACEHOLDER` (keep the `fb` prefix, then the App ID) |
| `android/app/src/main/res/values/strings.xml` | `facebook_app_id` | `META_APP_ID_PLACEHOLDER` |
| `android/app/src/main/res/values/strings.xml` | `facebook_client_token` | `META_CLIENT_TOKEN_PLACEHOLDER` |
| `lib/core/analytics/meta_events.dart` | `kMetaAppId` | `META_APP_ID_PLACEHOLDER` |
| `lib/core/analytics/meta_events.dart` | `kMetaClientToken` | `META_CLIENT_TOKEN_PLACEHOLDER` |

The Dart constants are what turn measurement on. The native keys are what the SDK reads. All of them have to match.

App identity already in the stores, for the Meta dashboard: iOS bundle `com.onefitness.onefitness`, Android application id `com.fitnessworkout.onefitness`, App Store ID `6811959585`.

## Before the next iOS build

On the Mac, from the project folder, after pulling this branch:

```bash
flutter pub get
cd ios && pod install
```

`pod install` is required. The Facebook and tracking pods are not in the repo until that runs. Android picks the SDK up from Gradle on the next build. No server change and no deploy is part of this.
