import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:local_auth/local_auth.dart";
import "package:onefitness/core/auth/biometric_sign_in.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/features/auth/client_auth_screen.dart";
import "package:shared_preferences/shared_preferences.dart";

class FakeBiometricAuth implements BiometricAuthBackend {
  FakeBiometricAuth({
    this.canCheck = true,
    this.deviceSupported = true,
    this.types = const [BiometricType.face],
    this.next = BiometricAuthOutcome.success,
  });

  bool canCheck;
  bool deviceSupported;
  List<BiometricType> types;
  BiometricAuthOutcome next;
  int prompts = 0;
  bool throwOnCheck = false;

  @override
  Future<bool> canCheckBiometrics() async {
    if (throwOnCheck) throw Exception("plugin missing");
    return canCheck;
  }

  @override
  Future<bool> isDeviceSupported() async => deviceSupported;

  @override
  Future<List<BiometricType>> availableBiometrics() async => types;

  @override
  Future<BiometricAuthResult> authenticate({required String reason}) async {
    prompts += 1;
    return BiometricAuthResult(next);
  }
}

const sampleSession = BiometricSession(
  email: "pat@example.com",
  refreshToken: "refresh-token",
  accessToken: "access-token",
  sessionJson: '{"refresh_token":"refresh-token"}',
);

BiometricSignIn helper({
  FakeBiometricAuth? auth,
  MemoryBiometricStore? secrets,
  MemoryBiometricFlags? flags,
  MemoryBiometricSessions? sessions,
  bool isWeb = false,
  TargetPlatform platform = TargetPlatform.iOS,
}) {
  return BiometricSignIn(
    auth: auth ?? FakeBiometricAuth(),
    secrets: secrets ?? MemoryBiometricStore(),
    flags: flags ?? MemoryBiometricFlags(),
    sessions: sessions ?? (MemoryBiometricSessions()..current = sampleSession),
    isWeb: isWeb,
    platform: platform,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group("availability and labels", () {
    test("web never offers biometrics", () async {
      final biometric = helper(isWeb: true);
      final availability = await biometric.availability();
      expect(availability.supported, isFalse);
      expect(await biometric.canOfferSignIn(BiometricAccountRole.client), isFalse);
    });

    test("a device with no enrolled biometrics hides the feature", () async {
      final biometric = helper(auth: FakeBiometricAuth(types: const []));
      expect((await biometric.availability()).supported, isFalse);
    });

    test("plugin errors hide the feature instead of crashing", () async {
      final auth = FakeBiometricAuth()..throwOnCheck = true;
      expect((await helper(auth: auth).availability()).supported, isFalse);
    });

    test("iOS face hardware is labeled Face ID", () {
      expect(
        biometricMethodLabel(const [BiometricType.face], TargetPlatform.iOS),
        "Face ID",
      );
    });

    test("iOS fingerprint hardware is labeled Touch ID", () {
      expect(
        biometricMethodLabel(const [BiometricType.fingerprint], TargetPlatform.iOS),
        "Touch ID",
      );
    });

    test("Android fingerprint is labeled fingerprint", () {
      expect(
        biometricMethodLabel(const [BiometricType.fingerprint], TargetPlatform.android),
        "fingerprint",
      );
    });
  });

  group("session unlock, zero passwords, sign-out, expiry, MFA", () {
    test("enable stores a session and never a password", () async {
      final secrets = MemoryBiometricStore();
      secrets.values[BiometricSignIn.passwordKey(BiometricAccountRole.client)] = "legacy-password";
      final auth = FakeBiometricAuth();
      final biometric = helper(auth: auth, secrets: secrets);

      final result = await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        session: sampleSession,
      );

      expect(result.ok, isTrue);
      expect(auth.prompts, 1);
      expect(await biometric.isEnabled(BiometricAccountRole.client), isTrue);
      expect(secrets.values[BiometricSignIn.emailKey(BiometricAccountRole.client)], "pat@example.com");
      expect(secrets.values[BiometricSignIn.sessionKey(BiometricAccountRole.client)], contains("refresh-token"));
      expect(secrets.values.containsKey(BiometricSignIn.passwordKey(BiometricAccountRole.client)), isFalse);
    });

    test("a cancelled prompt does not store a session", () async {
      final secrets = MemoryBiometricStore();
      final biometric = helper(
        auth: FakeBiometricAuth(next: BiometricAuthOutcome.canceled),
        secrets: secrets,
      );

      final result = await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        session: sampleSession,
      );

      expect(result.outcome, BiometricAuthOutcome.canceled);
      expect(secrets.values[BiometricSignIn.sessionKey(BiometricAccountRole.client)], isNull);
    });

    test("unlock returns the saved session after Face ID succeeds", () async {
      final biometric = helper();
      await biometric.enable(
        role: BiometricAccountRole.coach,
        email: "coach@example.com",
        session: const BiometricSession(email: "coach@example.com", refreshToken: "coach-refresh"),
      );

      final unlocked = await biometric.unlock(BiometricAccountRole.coach);
      expect(unlocked.ok, isTrue);
      expect(unlocked.session!.email, "coach@example.com");
      expect(unlocked.session!.refreshToken, "coach-refresh");
    });

    test("legacy password keys are scrubbed on availability and enable", () async {
      final secrets = MemoryBiometricStore();
      secrets.values[BiometricSignIn.passwordKey(BiometricAccountRole.coach)] = "old";
      secrets.values[BiometricSignIn.passwordKey(BiometricAccountRole.owner)] = "old";
      final biometric = helper(secrets: secrets);
      await biometric.availability();
      expect(secrets.values.containsKey(BiometricSignIn.passwordKey(BiometricAccountRole.coach)), isFalse);
      expect(secrets.values.containsKey(BiometricSignIn.passwordKey(BiometricAccountRole.owner)), isFalse);
    });

    test("sign-out clears the stored session so Face ID cannot unlock", () async {
      final secrets = MemoryBiometricStore();
      final biometric = helper(secrets: secrets);
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        session: sampleSession,
      );
      await biometric.clearSessionsOnSignOut();
      expect(await biometric.isEnabled(BiometricAccountRole.client), isFalse);
      expect(secrets.values[BiometricSignIn.sessionKey(BiometricAccountRole.client)], isNull);
      final unlocked = await biometric.unlock(BiometricAccountRole.client);
      expect(unlocked.ok, isFalse);
    });

    test("an expired restore clears the session path", () async {
      final sessions = MemoryBiometricSessions()
        ..current = sampleSession
        ..restoreFails = true;
      final biometric = helper(sessions: sessions);
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        session: sampleSession,
      );
      final unlocked = await biometric.unlock(BiometricAccountRole.client);
      expect(unlocked.ok, isTrue);
      await expectLater(
        biometric.restoreUnlockedSession(unlocked.session!),
        throwsA(isA<Exception>()),
      );
    });

    test("MFA still required after a biometric restore", () async {
      final sessions = MemoryBiometricSessions()
        ..current = sampleSession
        ..mfaRequired = true;
      final biometric = helper(sessions: sessions);
      await expectLater(
        biometric.restoreUnlockedSession(sampleSession),
        throwsA(isA<BiometricMfaRequired>()),
      );
    });

    test("cancelled Face ID asks the person to use email and password", () async {
      final auth = FakeBiometricAuth();
      final biometric = helper(auth: auth);
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        session: sampleSession,
      );
      auth.next = BiometricAuthOutcome.canceled;

      final unlocked = await biometric.unlock(BiometricAccountRole.client);
      expect(unlocked.ok, isFalse);
      expect(unlocked.message, contains("cancelled"));
      expect(unlocked.message, contains("email and password"));
      expect(await biometric.isEnabled(BiometricAccountRole.client), isTrue);
    });

    test("turning Face ID off clears stored sessions", () async {
      final secrets = MemoryBiometricStore();
      final biometric = helper(secrets: secrets);
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        session: sampleSession,
      );
      await biometric.disable(BiometricAccountRole.client);
      expect(await biometric.isEnabled(BiometricAccountRole.client), isFalse);
      expect(secrets.values[BiometricSignIn.sessionKey(BiometricAccountRole.client)], isNull);
    });

    test("client and coach sessions stay in separate slots", () async {
      final biometric = helper();
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        session: sampleSession,
      );
      await biometric.enable(
        role: BiometricAccountRole.coach,
        email: "pat.coach@example.com",
        session: const BiometricSession(email: "pat.coach@example.com", refreshToken: "coach-refresh"),
      );

      expect((await biometric.unlock(BiometricAccountRole.client)).session!.email, "pat@example.com");
      expect((await biometric.unlock(BiometricAccountRole.coach)).session!.email, "pat.coach@example.com");

      await biometric.disable(BiometricAccountRole.client);
      expect(await biometric.isEnabled(BiometricAccountRole.client), isFalse);
      expect(await biometric.isEnabled(BiometricAccountRole.coach), isTrue);
    });

    test("signing in as a different account on the same form drops the old slot", () async {
      final biometric = helper();
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "first@example.com",
        session: const BiometricSession(email: "first@example.com", refreshToken: "one"),
      );
      await biometric.clearIfOtherAccount(
        role: BiometricAccountRole.client,
        email: "second@example.com",
      );
      expect(await biometric.isEnabled(BiometricAccountRole.client), isFalse);
    });

    test("rejected stored session message tells the person to sign in normally", () {
      expect(kBiometricCredentialsRejected, contains("email and password"));
      expect(kBiometricMfaRequired, contains("second sign-in step"));
    });

    test("offer enable is skipped after Not now, and after it is already on", () async {
      final flags = MemoryBiometricFlags();
      final biometric = helper(flags: flags);
      expect(
        await biometric.shouldOfferEnable(role: BiometricAccountRole.client, email: "pat@example.com"),
        isTrue,
      );
      await biometric.markDeclined(BiometricAccountRole.client);
      expect(
        await biometric.shouldOfferEnable(role: BiometricAccountRole.client, email: "pat@example.com"),
        isFalse,
      );

      final enabled = helper();
      await enabled.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        session: sampleSession,
      );
      expect(
        await enabled.shouldOfferEnable(role: BiometricAccountRole.client, email: "pat@example.com"),
        isFalse,
      );
    });

    test("unlock does not run until asked — constructing the helper is not a prompt", () async {
      final auth = FakeBiometricAuth();
      helper(auth: auth);
      expect(auth.prompts, 0);
    });
  });

  group("sign-in screen", () {
    testWidgets("hides the Face ID button when biometrics are unavailable", (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            biometricSignInProvider.overrideWithValue(helper(isWeb: true)),
          ],
          child: const MaterialApp(home: ClientAuthScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text("Sign in"), findsOneWidget);
      expect(find.text("Sign in with Face ID"), findsNothing);
    });

    testWidgets("shows Sign in with Face ID when it is enabled, without prompting", (tester) async {
      final auth = FakeBiometricAuth();
      final biometric = helper(auth: auth);
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        session: sampleSession,
      );
      auth.prompts = 0;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            biometricSignInProvider.overrideWithValue(biometric),
          ],
          child: const MaterialApp(home: ClientAuthScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text("Sign in with Face ID"), findsOneWidget);
      expect(auth.prompts, 0);
    });

    testWidgets("cancelled Face ID shows a gold fallback message", (tester) async {
      final auth = FakeBiometricAuth();
      final biometric = helper(auth: auth);
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        session: sampleSession,
      );
      auth.next = BiometricAuthOutcome.canceled;

      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            biometricSignInProvider.overrideWithValue(biometric),
          ],
          child: const MaterialApp(home: ClientAuthScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text("Sign in with Face ID"));
      await tester.tap(find.text("Sign in with Face ID"));
      await tester.pumpAndSettle();

      expect(find.textContaining("cancelled"), findsOneWidget);
      expect(find.textContaining("email and password"), findsOneWidget);
      final notice = tester.widget<Text>(find.textContaining("cancelled"));
      expect(notice.style?.color, AppColors.gold);
    });
  });
}
