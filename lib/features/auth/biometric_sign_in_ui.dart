import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../core/auth/biometric_sign_in.dart";
import "../../core/supabase/supabase_service.dart";
import "../../core/theme/app_colors.dart";
import "../../core/utils/auth_error.dart";
import "../../core/widgets/widgets.dart";

/// Gold notice used for every biometric warning. Never red.
class BiometricGoldNotice extends StatelessWidget {
  const BiometricGoldNotice({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.45)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          color: AppColors.gold,
          height: 1.4,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Loads whether this device can show a biometric button for [role].
class BiometricSignInSnapshot {
  const BiometricSignInSnapshot({
    required this.availability,
    required this.enabled,
  });

  final BiometricAvailability availability;
  final bool enabled;

  bool get showButton => availability.supported && enabled;
}

Future<BiometricSignInSnapshot> loadBiometricSignInSnapshot(
  BiometricSignIn biometric,
  BiometricAccountRole role,
) async {
  try {
    final availability = await biometric.availability();
    final enabled = availability.supported && await biometric.isEnabled(role);
    return BiometricSignInSnapshot(availability: availability, enabled: enabled);
  } catch (_) {
    return const BiometricSignInSnapshot(
      availability: BiometricAvailability.unavailable,
      enabled: false,
    );
  }
}

/// After a password sign-in, offer one tap to turn Face ID on.
///
/// Returns after the person enables, declines, or the device cannot use
/// biometrics. Sign-in itself has already succeeded.
Future<void> offerBiometricEnableAfterPasswordSignIn({
  required BuildContext context,
  required BiometricSignIn biometric,
  required BiometricAccountRole role,
  required String email,
  required String password,
}) async {
  if (!context.mounted) return;
  try {
    if (!await biometric.shouldOfferEnable(role: role, email: email)) {
      await biometric.clearIfOtherAccount(role: role, email: email);
      return;
    }
  } catch (_) {
    return;
  }
  if (!context.mounted) return;
  final availability = await biometric.availability();
  if (!context.mounted) return;
  final enable = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      return AlertDialog(
        backgroundColor: AppColors.card,
        title: Text(
          availability.enableLabel,
          style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800),
        ),
        content: Text(
          "Sign in faster next time with ${availability.methodLabel}. Your email and password stay in this device's secure storage, not in the app's ordinary settings.",
          style: TextStyle(color: AppColors.txt, fontSize: 14, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text("Not now", style: TextStyle(color: AppColors.mute)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              availability.enableLabel,
              style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      );
    },
  );
  if (enable != true) {
    await biometric.markDeclined(role);
    await biometric.clearIfOtherAccount(role: role, email: email);
    return;
  }
  final result = await biometric.enable(
    role: role,
    email: email,
    password: password,
  );
  if (!result.ok) {
    await biometric.markDeclined(role);
  }
}

/// Unlock saved credentials. The caller signs into Supabase.
Future<BiometricUnlockResult> unlockBiometricCredentials({
  required BiometricSignIn biometric,
  required BiometricAccountRole role,
}) {
  return biometric.unlock(role);
}

/// Settings row: turn biometric sign-in on or off for [role].
class BiometricSignInSetting extends ConsumerStatefulWidget {
  const BiometricSignInSetting({
    super.key,
    required this.role,
    this.email,
  });

  final BiometricAccountRole role;
  final String? email;

  @override
  ConsumerState<BiometricSignInSetting> createState() =>
      _BiometricSignInSettingState();
}

class _BiometricSignInSettingState extends ConsumerState<BiometricSignInSetting> {
  BiometricAvailability _availability = BiometricAvailability.unavailable;
  bool _enabled = false;
  bool _busy = false;
  String? _notice;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final biometric = ref.read(biometricSignInProvider);
      final availability = await biometric.availability();
      final enabled = availability.supported && await biometric.isEnabled(widget.role);
      if (!mounted) return;
      setState(() {
        _availability = availability;
        _enabled = enabled;
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _availability = BiometricAvailability.unavailable;
        _enabled = false;
        _loaded = true;
      });
    }
  }

  Future<void> _toggle(bool value) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final biometric = ref.read(biometricSignInProvider);
    try {
      if (!value) {
        await biometric.disable(widget.role);
        if (mounted) setState(() => _enabled = false);
        return;
      }
      final password = await _askPassword();
      if (password == null || password.isEmpty) return;
      final email = (widget.email ?? SupabaseService.currentUser?.email ?? "").trim();
      if (email.isEmpty) {
        if (mounted) {
          setState(() => _notice = "Add an email on this profile before turning ${_availability.methodLabel} sign-in on.");
        }
        return;
      }
      try {
        await SupabaseService.signIn(email, password);
      } catch (e) {
        if (mounted) setState(() => _notice = authErrorMessage(e));
        return;
      }
      final result = await biometric.enable(
        role: widget.role,
        email: email,
        password: password,
      );
      if (!result.ok) {
        if (mounted) {
          setState(() {
            _notice = biometricFailureMessage(result.outcome, _availability.methodLabel);
          });
        }
        return;
      }
      if (mounted) setState(() => _enabled = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askPassword() async {
    final controller = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: AppColors.card,
          title: Text(
            "Confirm your password",
            style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800),
          ),
          content: AppField(
            kind: FieldKind.password,
            controller: controller,
            placeholder: "Password",
            obscureText: true,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text("Cancel", style: TextStyle(color: AppColors.mute)),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(controller.text),
              child: Text(
                "Continue",
                style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        );
      },
    );
    controller.dispose();
    return password;
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded || !_availability.supported) return const SizedBox.shrink();
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.scanFace, size: 18, color: AppColors.gold),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _availability.settingLabel,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        _enabled
                            ? "On. Sign in with ${_availability.methodLabel} next time."
                            : "Off. Turn on to sign in with ${_availability.methodLabel}.",
                        style: TextStyle(fontSize: 12, color: AppColors.mute),
                      ),
                    ),
                  ],
                ),
              ),
              ElasticSwitch(
                value: _enabled,
                onChanged: _busy ? null : _toggle,
                activeThumbColor: AppColors.gold,
              ),
            ],
          ),
          if (_notice != null) ...[
            const SizedBox(height: 8),
            BiometricGoldNotice(text: _notice!),
          ],
        ],
      ),
    );
  }
}

IconData biometricIconFor(String methodLabel) {
  if (methodLabel == "Face ID" || methodLabel == "face unlock") {
    return LucideIcons.scanFace;
  }
  if (methodLabel == "Touch ID" || methodLabel == "fingerprint") {
    return LucideIcons.fingerprint;
  }
  return LucideIcons.scanFace;
}
