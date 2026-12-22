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

BiometricSignIn helper({
  FakeBiometricAuth? auth,
  MemoryBiometricStore? secrets,
  MemoryBiometricFlags? flags,
  bool isWeb = false,
  TargetPlatform platform = TargetPlatform.iOS,
}) {
  return BiometricSignIn(
    auth: auth ?? FakeBiometricAuth(),
    secrets: secrets ?? MemoryBiometricStore(),
    flags: flags ?? MemoryBiometricFlags(),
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

  group("enable, unlock, and fallbacks", () {
    test("enable stores credentials only after a successful prompt", () async {
      final secrets = MemoryBiometricStore();
      final auth = FakeBiometricAuth();
      final biometric = helper(auth: auth, secrets: secrets);

      final result = await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        password: "secret-password",
      );

      expect(result.ok, isTrue);
      expect(auth.prompts, 1);
      expect(await biometric.isEnabled(BiometricAccountRole.client), isTrue);
      expect(secrets.values[BiometricSignIn.emailKey(BiometricAccountRole.client)], "pat@example.com");
      expect(secrets.values[BiometricSignIn.passwordKey(BiometricAccountRole.client)], "secret-password");
    });

    test("a cancelled prompt does not store credentials", () async {
      final secrets = MemoryBiometricStore();
      final biometric = helper(
        auth: FakeBiometricAuth(next: BiometricAuthOutcome.canceled),
        secrets: secrets,
      );

      final result = await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        password: "secret-password",
      );

      expect(result.outcome, BiometricAuthOutcome.canceled);
      expect(secrets.values, isEmpty);
    });

    test("unlock returns saved credentials after Face ID succeeds", () async {
      final biometric = helper();
      await biometric.enable(
        role: BiometricAccountRole.coach,
        email: "coach@example.com",
        password: "coach-password",
      );

      final unlocked = await biometric.unlock(BiometricAccountRole.coach);
      expect(unlocked.ok, isTrue);
      expect(unlocked.credentials!.email, "coach@example.com");
      expect(unlocked.credentials!.password, "coach-password");
    });

    test("cancelled Face ID asks the person to use email and password", () async {
      final auth = FakeBiometricAuth();
      final biometric = helper(auth: auth);
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        password: "secret-password",
      );
      auth.next = BiometricAuthOutcome.canceled;

      final unlocked = await biometric.unlock(BiometricAccountRole.client);
      expect(unlocked.ok, isFalse);
      expect(unlocked.message, contains("cancelled"));
      expect(unlocked.message, contains("email and password"));
      expect(await biometric.isEnabled(BiometricAccountRole.client), isTrue);
    });

    test("failed Face ID keeps credentials and returns a fallback message", () async {
      final auth = FakeBiometricAuth();
      final biometric = helper(auth: auth);
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        password: "secret-password",
      );
      auth.next = BiometricAuthOutcome.failed;

      final unlocked = await biometric.unlock(BiometricAccountRole.client);
      expect(unlocked.ok, isFalse);
      expect(unlocked.message, contains("didn't work"));
    });

    test("turning Face ID off clears stored credentials", () async {
      final secrets = MemoryBiometricStore();
      final biometric = helper(secrets: secrets);
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        password: "secret-password",
      );
      await biometric.disable(BiometricAccountRole.client);
      expect(await biometric.isEnabled(BiometricAccountRole.client), isFalse);
      expect(secrets.values, isEmpty);
    });

    test("client and coach credentials stay in separate slots", () async {
      final biometric = helper();
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        password: "client-password",
      );
      await biometric.enable(
        role: BiometricAccountRole.coach,
        email: "pat.coach@example.com",
        password: "coach-password",
      );

      expect((await biometric.unlock(BiometricAccountRole.client)).credentials!.email, "pat@example.com");
      expect((await biometric.unlock(BiometricAccountRole.coach)).credentials!.email, "pat.coach@example.com");

      await biometric.disable(BiometricAccountRole.client);
      expect(await biometric.isEnabled(BiometricAccountRole.client), isFalse);
      expect(await biometric.isEnabled(BiometricAccountRole.coach), isTrue);
    });

    test("signing in as a different account on the same form drops the old slot", () async {
      final biometric = helper();
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "first@example.com",
        password: "one",
      );
      await biometric.clearIfOtherAccount(
        role: BiometricAccountRole.client,
        email: "second@example.com",
      );
      expect(await biometric.isEnabled(BiometricAccountRole.client), isFalse);
    });

    test("password change updates every slot that used that email", () async {
      final biometric = helper();
      await biometric.enable(
        role: BiometricAccountRole.client,
        email: "pat@example.com",
        password: "old-password",
      );
      await biometric.syncPasswordForEmail("pat@example.com", "new-password");
      expect((await biometric.unlock(BiometricAccountRole.client)).credentials!.password, "new-password");
    });

    test("rejected stored credentials message tells the person to sign in normally", () {
      expect(kBiometricCredentialsRejected, contains("email and password"));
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
        password: "secret-password",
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
        password: "secret-password",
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
        password: "secret-password",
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
