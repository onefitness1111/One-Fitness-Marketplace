import "package:flutter/foundation.dart" show kIsWeb;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../core/auth/biometric_sign_in.dart";
import "../../core/auth/password_rules.dart";
import "../../core/supabase/supabase_service.dart";
import "../../core/theme/app_colors.dart";
import "../../core/web/portal_layout.dart";
import "../../core/utils/auth_error.dart";
import "../../core/widgets/widgets.dart";
import "biometric_sign_in_ui.dart";
import "signing_in_label.dart";
import "../../data/providers/client_providers.dart";
import "../../data/providers/supabase_bootstrap_provider.dart";
import "client_signup_screen.dart";

const _businessName = "ONE Fitness";

/// Mirrors ClientView.jsx's unauthenticated state — the client sign-in
/// screen, background photo with a bottom-anchored compact form. Tapping
/// "Create my profile" opens ClientSignupScreen (real self-signup).
class ClientAuthScreen extends ConsumerStatefulWidget {
  const ClientAuthScreen({super.key});

  @override
  ConsumerState<ClientAuthScreen> createState() => _ClientAuthScreenState();
}

class _ClientAuthScreenState extends ConsumerState<ClientAuthScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _error;
  String? _biometricNotice;
  bool _busy = false;
  BiometricSignInSnapshot _biometric = const BiometricSignInSnapshot(
    availability: BiometricAvailability.unavailable,
    enabled: false,
  );

  @override
  void initState() {
    super.initState();
    // Check availability only. Signing out must land here without a Face ID
    // prompt starting on its own — the person taps the button.
    _loadBiometric();
  }

  Future<void> _loadBiometric() async {
    try {
      final snapshot = await loadBiometricSignInSnapshot(
        ref.read(biometricSignInProvider),
        BiometricAccountRole.client,
      );
      if (!mounted) return;
      setState(() => _biometric = snapshot);
    } catch (_) {
      // Missing plugins or a storage miss must not crash the sign-in screen.
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _forgot(String email, void Function(String) show) async {
    final address = email.trim();
    if (address.isEmpty) {
      show("Enter your email, then tap Forgot password.");
      return;
    }
    setState(() => _busy = true);
    try {
      await SupabaseService.sendPasswordReset(address);
      if (mounted) show(passwordResetSentMessage(onWeb: kIsWeb));
    } catch (e) {
      if (mounted) show(authErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signIn() async {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = "Enter your email and password.");
      return;
    }
    setState(() {
      _error = null;
      _biometricNotice = null;
      _busy = true;
    });
    final email = _email.text.trim();
    final password = _password.text;
    try {
      await SupabaseService.signIn(email, password);
      if (mounted) {
        await offerBiometricEnableAfterPasswordSignIn(
          context: context,
          biometric: ref.read(biometricSignInProvider),
          role: BiometricAccountRole.client,
          email: email,
        );
      }
      // The role read overlaps the first data round. loadAndSeedCoreData
      // signs out and throws if this account is not a client.
      final roleF = SupabaseService.currentRole();
      await loadAndSeedCoreData(ref, knownRole: "client", roleGate: roleF);
    } catch (e, st) {
      // ignore: avoid_print
      print("[client sign-in] failed: $e\n$st");
      if (!mounted) return;
      setState(() {
        _error = authErrorMessage(e);
        _busy = false;
      });
      return;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _signInWithBiometrics() async {
    setState(() {
      _error = null;
      _biometricNotice = null;
      _busy = true;
    });
    final biometric = ref.read(biometricSignInProvider);
    final unlocked = await unlockBiometricCredentials(
      biometric: biometric,
      role: BiometricAccountRole.client,
    );
    if (!unlocked.ok) {
      if (!mounted) return;
      setState(() {
        _biometricNotice = unlocked.message;
        _busy = false;
      });
      return;
    }
    final session = unlocked.session!;
    try {
      await restoreUnlockedBiometricSession(session);
      final roleF = SupabaseService.currentRole();
      await loadAndSeedCoreData(ref, knownRole: "client", roleGate: roleF);
    } catch (e, st) {
      // Saved session was rejected (expired, signed out, or MFA needed).
      // Clear it so the next tap does not loop, and let them type a password.
      // ignore: avoid_print
      print("[client biometric sign-in] failed: $e\n$st");
      await biometric.clearSession(BiometricAccountRole.client);
      if (!mounted) return;
      setState(() {
        _biometricNotice = e is BiometricMfaRequired
            ? kBiometricMfaRequired
            : kBiometricCredentialsRejected;
        _biometric = BiometricSignInSnapshot(
          availability: _biometric.availability,
          enabled: false,
        );
        _busy = false;
      });
      return;
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(clientSigningUpProvider)) {
      return ClientSignupScreen(onBack: () => ref.read(clientSigningUpProvider.notifier).set(false));
    }
    // Landing here straight after deleting an account: confirm it happened,
    // rather than looking like an ordinary sign-out.
    if (ref.watch(accountDeletedNoticeProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Your account has been deleted."),
            duration: Duration(seconds: 6),
          ),
        );
        ref.read(accountDeletedNoticeProvider.notifier).clear();
      });
    }
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          image: DecorationImage(
            image: AssetImage("assets/images/login_bg.jpg"),
            fit: BoxFit.cover,
            // Centers the photo's own logo within whatever height the top
            // half ends up being, nudged up slightly per request.
            alignment: Alignment(0, -0.25),
          ),
        ),
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              // Opaque by the midpoint, which is where the form starts (the
              // 0.5 spacer below). The heading used to sit at ~40% opacity
              // over the photo, which washed it out in dark mode and left
              // the subtitle barely legible in light mode — grey text on a
              // half-lit photograph is unreadable in either palette. The
              // photo keeps the top third; everything you have to read sits
              // on the page colour.
              colors: [
                AppColors.bg.withValues(alpha: 0),
                AppColors.bg.withValues(alpha: 0.55),
                AppColors.bg,
                AppColors.bg,
              ],
              stops: const [0.0, 0.34, 0.5, 1.0],
            ),
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                        // Exactly half the screen reserved for the photo
                        // (rather than a flex spacer that shrinks to fit the
                        // form) so the logo lands centered in the top half
                        // and the form — tightened up so it fits in the
                        // bottom half without needing a scroll on a typical
                        // phone — starts right at the midpoint.
                        SizedBox(height: constraints.maxHeight * 0.5),
                        Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: portalIsWide(context) ? 480 : double.infinity),
                            child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Column(
                                children: [
                                  Text(
                                    "Welcome to ${_businessName.toUpperCase()}",
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    // Was hardcoded white, which only ever
                                    // suited the dark palette — in light mode
                                    // it was white-on-near-white. It sits on
                                    // the page colour now, so it takes the
                                    // page's text colour.
                                    style: TextStyle(
                                      fontWeight: FontWeight.w300,
                                      fontSize: 19,
                                      letterSpacing: 0.4,
                                      color: AppColors.txt,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    "Sign in to your account",
                                    style: TextStyle(color: AppColors.mute, fontSize: 12),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              FieldLabeled(
                                label: "Email",
                                child: AppField(
                                  controller: _email,
                                  placeholder: "name@email.com",
                                  keyboardType: TextInputType.emailAddress,
                                  textInputAction: TextInputAction.next,
                                  onChanged: (_) => setState(() => _error = null),
                                ),
                              ),
                              const SizedBox(height: 5),
                              FieldLabeled(
                                label: "Password",
                                child: AppField(kind: FieldKind.password,
                                  controller: _password,
                                  placeholder: "••••••",
                                  obscureText: true,
                                  textInputAction: TextInputAction.go,
                                  onChanged: (_) => setState(() => _error = null),
                                  onSubmitted: (_) {
                                    if (_busy) return;
                                    _signIn();
                                  },
                                ),
                              ),
                              const SizedBox(height: 5),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  onPressed: _busy ? null : () => _forgot(_email.text, (m) => setState(() => _error = m)),
                                  style: TextButton.styleFrom(foregroundColor: AppColors.txt, padding: EdgeInsets.zero, minimumSize: Size.zero),
                                  child: const Text("Forgot password?", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                ),
                              ),
                              if (_error != null) ...[
                                const SizedBox(height: 5),
                                BiometricGoldNotice(text: _error!),
                              ],
                              if (_biometricNotice != null) ...[
                                const SizedBox(height: 5),
                                BiometricGoldNotice(text: _biometricNotice!),
                              ],
                              const SizedBox(height: 6),
                              BtnGold(
                                onPressed: _busy ? null : _signIn,
                                full: true,
                                child: _busy
                                    ? const SigningInLabel()
                                    : const Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Icon(LucideIcons.user, size: 15),
                                          SizedBox(width: 6),
                                          Flexible(child: Text("Sign in", maxLines: 1, overflow: TextOverflow.ellipsis)),
                                        ],
                                      ),
                              ),
                              if (_biometric.showButton) ...[
                                const SizedBox(height: 6),
                                BtnGhost(
                                  onPressed: _busy ? null : _signInWithBiometrics,
                                  full: true,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(biometricIconFor(_biometric.availability.methodLabel), size: 15),
                                      const SizedBox(width: 6),
                                      Text(_biometric.availability.signInLabel),
                                    ],
                                  ),
                                ),
                              ],
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                child: Row(
                                  children: [
                                    Expanded(child: Divider(color: AppColors.line, height: 1)),
                                    Flexible(
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(horizontal: 10),
                                        child: Text(
                                          "NEW HERE?",
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: AppColors.mute, fontSize: 11, letterSpacing: 1.5),
                                        ),
                                      ),
                                    ),
                                    Expanded(child: Divider(color: AppColors.line, height: 1)),
                                  ],
                                ),
                              ),
                              BtnGhost(
                                onPressed: () => ref.read(clientSigningUpProvider.notifier).set(true),
                                full: true,
                                child: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(LucideIcons.plus, size: 15),
                                    SizedBox(width: 6),
                                    Flexible(child: Text("Create my profile", maxLines: 2, textAlign: TextAlign.center)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
              },
            ),
          ),
        ),
      ),
    );
  }
}
