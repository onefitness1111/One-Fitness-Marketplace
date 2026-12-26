import "package:flutter/foundation.dart" show kIsWeb;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/auth/biometric_sign_in.dart";
import "../../../core/auth/password_rules.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/web/portal_layout.dart";
import "../../../core/utils/auth_error.dart";
import "../../../core/widgets/widgets.dart";
import "../../auth/biometric_sign_in_ui.dart";
import "../../auth/signing_in_label.dart";
import "../../../data/providers/supabase_bootstrap_provider.dart";
import "coach_signup_screen.dart";

/// Mirrors TrainerLogin.jsx: coach sign-in, real coach self-signup (gated
/// by the staff approval code — see CoachSignupScreen), and Owner/Admin
/// sign-in.
class TrainerAuthScreen extends ConsumerStatefulWidget {
  const TrainerAuthScreen({super.key});

  @override
  ConsumerState<TrainerAuthScreen> createState() => _TrainerAuthScreenState();
}

class _TrainerAuthScreenState extends ConsumerState<TrainerAuthScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _error;
  String? _biometricNotice;
  bool _busy = false;
  bool _signingUp = false;
  BiometricSignInSnapshot _coachBiometric = const BiometricSignInSnapshot(
    availability: BiometricAvailability.unavailable,
    enabled: false,
  );

  bool _ownerOpen = false;
  final _ownerEmail = TextEditingController();
  final _ownerPassword = TextEditingController();
  String? _ownerError;
  String? _ownerBiometricNotice;
  bool _ownerBusy = false;
  BiometricSignInSnapshot _ownerBiometric = const BiometricSignInSnapshot(
    availability: BiometricAvailability.unavailable,
    enabled: false,
  );

  @override
  void initState() {
    super.initState();
    // Availability only — never auto-prompt after sign-out.
    _loadBiometric();
  }

  Future<void> _loadBiometric() async {
    try {
      final biometric = ref.read(biometricSignInProvider);
      final coach = await loadBiometricSignInSnapshot(biometric, BiometricAccountRole.coach);
      final owner = await loadBiometricSignInSnapshot(biometric, BiometricAccountRole.owner);
      if (!mounted) return;
      setState(() {
        _coachBiometric = coach;
        _ownerBiometric = owner;
      });
    } catch (_) {
      // Missing plugins or a storage miss must not crash the sign-in screen.
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _ownerEmail.dispose();
    _ownerPassword.dispose();
    super.dispose();
  }

  Future<void> _sendReset(String email, void Function(String) show) async {
    final address = email.trim();
    if (address.isEmpty) {
      show("Enter your email, then tap Forgot password.");
      return;
    }
    try {
      await SupabaseService.sendPasswordReset(address);
      if (mounted) show(passwordResetSentMessage(onWeb: kIsWeb));
    } catch (e) {
      if (mounted) show(authErrorMessage(e));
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
          role: BiometricAccountRole.coach,
          email: email,
        );
      }
      // The role read overlaps the first data round. A non-coach account
      // is signed out inside loadAndSeedCoreData.
      final roleF = SupabaseService.currentRole();
      await loadAndSeedCoreData(ref, knownRole: "coach", roleGate: roleF);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = authErrorMessage(e);
        _busy = false;
      });
      return;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _signInCoachWithBiometrics() async {
    setState(() {
      _error = null;
      _biometricNotice = null;
      _busy = true;
    });
    final biometric = ref.read(biometricSignInProvider);
    final unlocked = await unlockBiometricCredentials(
      biometric: biometric,
      role: BiometricAccountRole.coach,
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
      await loadAndSeedCoreData(ref, knownRole: "coach", roleGate: roleF);
    } catch (e) {
      // Face ID restored the session. A verified authenticator still needs
      // the 6-digit code on StaffMfaScreen — do not drop Face ID for that.
      if (e is BiometricMfaRequired) {
        try {
          final roleF = SupabaseService.currentRole();
          await loadAndSeedCoreData(ref, knownRole: "coach", roleGate: roleF);
          if (mounted) setState(() => _busy = false);
          return;
        } catch (_) {}
      }
      await biometric.clearSession(BiometricAccountRole.coach);
      if (!mounted) return;
      setState(() {
        _biometricNotice = kBiometricCredentialsRejected;
        _coachBiometric = BiometricSignInSnapshot(
          availability: _coachBiometric.availability,
          enabled: false,
        );
        _busy = false;
      });
      return;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _ownerSignIn() async {
    if (_ownerEmail.text.trim().isEmpty || _ownerPassword.text.isEmpty) {
      setState(() => _ownerError = "Enter the owner email and password.");
      return;
    }
    setState(() {
      _ownerError = null;
      _ownerBiometricNotice = null;
      _ownerBusy = true;
    });
    final email = _ownerEmail.text.trim();
    final password = _ownerPassword.text;
    try {
      await SupabaseService.signIn(email, password);
      if (mounted) {
        await offerBiometricEnableAfterPasswordSignIn(
          context: context,
          biometric: ref.read(biometricSignInProvider),
          role: BiometricAccountRole.owner,
          email: email,
        );
      }
      final roleF = SupabaseService.currentRole();
      await loadAndSeedCoreData(ref, knownRole: "owner", roleGate: roleF);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ownerError = authErrorMessage(e);
        _ownerBusy = false;
      });
      return;
    }
    if (mounted) setState(() => _ownerBusy = false);
  }

  Future<void> _signInOwnerWithBiometrics() async {
    setState(() {
      _ownerError = null;
      _ownerBiometricNotice = null;
      _ownerBusy = true;
      _ownerOpen = true;
    });
    final biometric = ref.read(biometricSignInProvider);
    final unlocked = await unlockBiometricCredentials(
      biometric: biometric,
      role: BiometricAccountRole.owner,
    );
    if (!unlocked.ok) {
      if (!mounted) return;
      setState(() {
        _ownerBiometricNotice = unlocked.message;
        _ownerBusy = false;
      });
      return;
    }
    final session = unlocked.session!;
    try {
      await restoreUnlockedBiometricSession(session);
      final roleF = SupabaseService.currentRole();
      await loadAndSeedCoreData(ref, knownRole: "owner", roleGate: roleF);
    } catch (e) {
      // Face ID restored the session. A verified authenticator still needs
      // the 6-digit code on StaffMfaScreen — do not drop Face ID for that.
      if (e is BiometricMfaRequired) {
        try {
          final roleF = SupabaseService.currentRole();
          await loadAndSeedCoreData(ref, knownRole: "owner", roleGate: roleF);
          if (mounted) setState(() => _ownerBusy = false);
          return;
        } catch (_) {}
      }
      await biometric.clearSession(BiometricAccountRole.owner);
      if (!mounted) return;
      setState(() {
        _ownerBiometricNotice = kBiometricCredentialsRejected;
        _ownerBiometric = BiometricSignInSnapshot(
          availability: _ownerBiometric.availability,
          enabled: false,
        );
        _ownerBusy = false;
      });
      return;
    }
    if (mounted) setState(() => _ownerBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_signingUp) {
      return CoachSignupScreen(onBack: () => setState(() => _signingUp = false));
    }
    return Container(
      decoration: const BoxDecoration(
        image: DecorationImage(
          image: AssetImage("assets/images/login_bg.jpg"),
          fit: BoxFit.cover,
          // Centers the photo's own logo within the top half's box.
          alignment: Alignment(0, -0.25),
        ),
      ),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            // Opaque by the midpoint, where the form starts — see the same
            // gradient on the client sign-in screen: text at ~40% over a
            // photograph is unreadable in both palettes.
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
                    // Forces the sign-in card to occupy at least a full
                    // screen, so the Owner section below stays off-screen
                    // until the user swipes up to reveal it.
                    ConstrainedBox(
                      constraints: BoxConstraints(minHeight: constraints.maxHeight),
                      child: Column(
                        children: [
                          // Exactly half the screen reserved for the photo, so
                          // the logo lands centered in the top half regardless
                          // of how tall the staff sign-in form is below it.
                          SizedBox(height: constraints.maxHeight * 0.5),
                          Align(
                            alignment: Alignment.topCenter,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: portalIsWide(context) ? 480 : double.infinity),
                              child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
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
                                  child: AppField(kind: FieldKind.password, controller: _password, placeholder: "••••••", obscureText: true, textInputAction: TextInputAction.go, onChanged: (_) => setState(() => _error = null), onSubmitted: (_) { if (_busy) return; _signIn(); }),
                                ),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                    onPressed: _busy ? null : () => _sendReset(_email.text, (m) => setState(() => _error = m)),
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
                                          mainAxisSize: MainAxisSize.min,
                                          children: [Icon(LucideIcons.user, size: 15), SizedBox(width: 6), Text("Sign in")],
                                        ),
                                ),
                                if (_coachBiometric.showButton) ...[
                                  const SizedBox(height: 6),
                                  BtnGhost(
                                    onPressed: _busy ? null : _signInCoachWithBiometrics,
                                    full: true,
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(biometricIconFor(_coachBiometric.availability.methodLabel), size: 15),
                                        const SizedBox(width: 6),
                                        Text(_coachBiometric.availability.signInLabel),
                                      ],
                                    ),
                                  ),
                                ],
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  child: Row(
                                    children: [
                                      Expanded(child: Divider(color: AppColors.line, height: 1)),
                                      Padding(
                                        padding: EdgeInsets.symmetric(horizontal: 10),
                                        child: Text("NEW COACH?", style: TextStyle(color: AppColors.mute, fontSize: 11, letterSpacing: 1.5)),
                                      ),
                                      Expanded(child: Divider(color: AppColors.line, height: 1)),
                                    ],
                                  ),
                                ),
                                BtnGhost(
                                  onPressed: () => setState(() => _signingUp = true),
                                  full: true,
                                  child: const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [Icon(LucideIcons.plus, size: 15), SizedBox(width: 6), Text("Create coach profile")],
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Center(
                                  child: Icon(LucideIcons.chevronUp, color: AppColors.mute, size: 18),
                                ),
                                Center(
                                  child: Text(
                                    "Swipe up for owner login",
                                    style: TextStyle(color: AppColors.mute, fontSize: 11, letterSpacing: 0.5),
                                  ),
                                ),
                              ],
                            ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: portalIsWide(context) ? 480 : double.infinity),
                        child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                Expanded(child: Divider(color: AppColors.line, height: 1)),
                                Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 10),
                                  child: Text("OWNER", style: TextStyle(color: AppColors.mute, fontSize: 11, letterSpacing: 1.5)),
                                ),
                                Expanded(child: Divider(color: AppColors.line, height: 1)),
                              ],
                            ),
                          ),
                          if (_ownerOpen)
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: AppColors.card,
                                border: Border.all(color: AppColors.line),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const Text("Owner / Admin access", style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 8),
                                  FieldLabeled(
                                    label: "Email",
                                    child: AppField(
                                      controller: _ownerEmail,
                                      placeholder: "name@email.com",
                                      keyboardType: TextInputType.emailAddress,
                                      textInputAction: TextInputAction.next,
                                      onChanged: (_) => setState(() => _ownerError = null),
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  FieldLabeled(
                                    label: "Password",
                                    child: AppField(kind: FieldKind.password,
                                      controller: _ownerPassword,
                                      placeholder: "••••••",
                                      obscureText: true,
                                      textInputAction: TextInputAction.go,
                                      onChanged: (_) => setState(() => _ownerError = null),
                                      onSubmitted: (_) {
                                        if (_ownerBusy) return;
                                        _ownerSignIn();
                                      },
                                    ),
                                  ),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      onPressed: _ownerBusy ? null : () => _sendReset(_ownerEmail.text, (m) => setState(() => _ownerError = m)),
                                      style: TextButton.styleFrom(foregroundColor: AppColors.txt, padding: EdgeInsets.zero, minimumSize: Size.zero),
                                      child: const Text("Forgot password?", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                    ),
                                  ),
                                  if (_ownerError != null) ...[
                                    const SizedBox(height: 8),
                                    BiometricGoldNotice(text: _ownerError!),
                                  ],
                                  if (_ownerBiometricNotice != null) ...[
                                    const SizedBox(height: 8),
                                    BiometricGoldNotice(text: _ownerBiometricNotice!),
                                  ],
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: BtnGold(
                                          onPressed: _ownerBusy ? null : _ownerSignIn,
                                          full: true,
                                          child: Row(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (!_ownerBusy) const Icon(LucideIcons.lock, size: 14),
                                              if (!_ownerBusy) const SizedBox(width: 6),
                                              _ownerBusy ? const SigningInLabel(label: "Signing in…") : const Text("Enter"),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      BtnGhost(onPressed: () => setState(() => _ownerOpen = false), child: const Text("Cancel")),
                                    ],
                                  ),
                                  if (_ownerBiometric.showButton) ...[
                                    const SizedBox(height: 8),
                                    BtnGhost(
                                      onPressed: _ownerBusy ? null : _signInOwnerWithBiometrics,
                                      full: true,
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(biometricIconFor(_ownerBiometric.availability.methodLabel), size: 15),
                                          const SizedBox(width: 6),
                                          Text(_ownerBiometric.availability.signInLabel),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            )
                          else
                            BtnGhost(
                              onPressed: () => setState(() => _ownerOpen = true),
                              full: true,
                              child: const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                mainAxisSize: MainAxisSize.min,
                                children: [Icon(LucideIcons.lock, size: 14), SizedBox(width: 6), Text("Owner / Admin login")],
                              ),
                            ),
                            if (_ownerBiometric.showButton) ...[
                              const SizedBox(height: 8),
                              if (_ownerBiometricNotice != null) ...[
                                BiometricGoldNotice(text: _ownerBiometricNotice!),
                                const SizedBox(height: 8),
                              ],
                              BtnGhost(
                                onPressed: _ownerBusy ? null : _signInOwnerWithBiometrics,
                                full: true,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(biometricIconFor(_ownerBiometric.availability.methodLabel), size: 15),
                                    const SizedBox(width: 6),
                                    Text(_ownerBiometric.availability.signInLabel),
                                  ],
                                ),
                              ),
                            ],
                          Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                              "Owner access manages all clients, staff, and the schedule.",
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.4),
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
    );
  }
}
