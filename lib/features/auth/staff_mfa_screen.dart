import "package:flutter/material.dart";
import "package:supabase_flutter/supabase_flutter.dart";

import "../../core/auth/staff_mfa.dart";
import "../../core/theme/app_colors.dart";
import "../../core/widgets/widgets.dart";

/// Blocks the staff shell until a coach or the owner enrolls or completes
/// authenticator MFA. Face ID cannot skip this step.
class StaffMfaScreen extends StatefulWidget {
  const StaffMfaScreen({
    super.key,
    required this.status,
    required this.onSatisfied,
    required this.onSignOut,
  });

  final StaffMfaStatus status;
  final VoidCallback onSatisfied;
  final VoidCallback onSignOut;

  @override
  State<StaffMfaScreen> createState() => _StaffMfaScreenState();
}

class _StaffMfaScreenState extends State<StaffMfaScreen> {
  final _code = TextEditingController();
  String? _error;
  String? _secret;
  String? _factorId;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _factorId = widget.status.factorId;
    if (widget.status.needsEnrollment) {
      _startEnroll();
    }
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _startEnroll() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final enrolled = await Supabase.instance.client.auth.mfa.enroll(
        factorType: FactorType.totp,
        issuer: "ONE Fitness",
        friendlyName: "ONE Fitness staff",
      );
      if (!mounted) return;
      setState(() {
        _factorId = enrolled.id;
        _secret = enrolled.totp?.secret;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = "Could not start authenticator setup. Try again.";
        _busy = false;
      });
    }
  }

  Future<void> _submit() async {
    final factorId = _factorId;
    final code = _code.text.trim();
    if (factorId == null || code.length < 6) {
      setState(() => _error = "Enter the 6-digit authenticator code.");
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.auth.mfa.challengeAndVerify(
        factorId: factorId,
        code: code,
      );
      if (!mounted) return;
      widget.onSatisfied();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = "That code did not match. Try the current authenticator code.";
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final enroll = widget.status.needsEnrollment;
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                enroll ? "Set up authenticator" : "Authenticator code",
                style: TextStyle(
                  color: AppColors.txt,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                enroll
                    ? "Coach and owner accounts need a second sign-in step. Add this account to an authenticator app, then enter the 6-digit code."
                    : "Enter the 6-digit code from the authenticator app for this staff account.",
                style: TextStyle(color: AppColors.mute, fontSize: 14, height: 1.4),
              ),
              if (_secret != null) ...[
                const SizedBox(height: 20),
                Text("Setup key", style: TextStyle(color: AppColors.mute, fontSize: 12)),
                const SizedBox(height: 6),
                SelectableText(
                  _secret!,
                  style: TextStyle(color: AppColors.txt, fontSize: 16, letterSpacing: 1.1),
                ),
              ],
              const SizedBox(height: 20),
              AppField(
                controller: _code,
                kind: FieldKind.code,
                placeholder: "6-digit code",
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: AppColors.gold, fontSize: 13)),
              ],
              const Spacer(),
              BtnGold(
                full: true,
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? "Checking…" : "Continue"),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: _busy ? null : widget.onSignOut,
                child: Text("Sign out", style: TextStyle(color: AppColors.mute)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
