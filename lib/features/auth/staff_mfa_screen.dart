import "package:flutter/material.dart";

import "../../core/auth/staff_mfa.dart";
import "../../core/motion/motion.dart";
import "../../core/theme/app_colors.dart";
import "../../core/widgets/widgets.dart";

/// Asks a coach or the owner who already opted in for the 6-digit
/// authenticator code. Face ID can restore the session; this screen still
/// asks for the code. Staff who never turned Two-Factor Authentication on
/// never see this screen.
class StaffMfaScreen extends StatefulWidget {
  const StaffMfaScreen({
    super.key,
    required this.status,
    required this.onSatisfied,
    required this.onSignOut,
    this.gateway,
  });

  final StaffMfaStatus status;
  final VoidCallback onSatisfied;
  final VoidCallback onSignOut;
  final StaffMfaGateway? gateway;

  @override
  State<StaffMfaScreen> createState() => _StaffMfaScreenState();
}

class _StaffMfaScreenState extends State<StaffMfaScreen> {
  final _code = TextEditingController();
  String? _error;
  bool _busy = false;

  StaffMfaGateway get _gateway => widget.gateway ?? liveStaffMfaGateway();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final factorId = widget.status.factorId;
    final code = _code.text.trim();
    if (factorId == null || code.length < 6) {
      setState(() => _error = "Enter the 6-digit code from your authenticator app.");
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _gateway.challengeAndVerify(factorId: factorId, code: code);
      await _gateway.ensureAal2();
      if (!mounted) return;
      motionHapticSuccess(context);
      setState(() => _busy = false);
      widget.onSatisfied();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = "That code did not match. Try the current 6-digit code from Apple Passwords, Google Authenticator, or Authy.";
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
          child: CrispEntrance(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Authenticator code",
                  style: TextStyle(
                    color: AppColors.txt,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  "Two-Factor Authentication is on for this account. Open Apple Passwords, Google Authenticator, or Authy and enter the 6-digit code.",
                  style: TextStyle(color: AppColors.mute, fontSize: 14, height: 1.4),
                ),
                const SizedBox(height: 20),
                AppField(
                  key: const Key("staff-mfa-challenge-code"),
                  controller: _code,
                  kind: FieldKind.digits,
                  placeholder: "6-digit code",
                  maxLength: 6,
                  onSubmitted: (_) => _busy ? null : _submit(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: AppColors.gold, fontSize: 13, height: 1.4)),
                ],
                const Spacer(),
                BtnGold(
                  full: true,
                  onPressed: _busy ? null : _submit,
                  child: Text(_busy ? "Checking…" : "Continue"),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          motionHapticLight(context);
                          widget.onSignOut();
                        },
                  child: Text("Sign out", style: TextStyle(color: AppColors.mute)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
