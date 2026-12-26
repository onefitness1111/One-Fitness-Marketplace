import "dart:async";

import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:url_launcher/url_launcher.dart";

import "../../core/auth/staff_mfa.dart";
import "../../core/motion/motion.dart";
import "../../core/theme/app_colors.dart";
import "../../core/widgets/widgets.dart";
import "biometric_sign_in_ui.dart";

typedef StaffMfaUriLauncher = Future<bool> Function(Uri uri);

Future<bool> launchStaffMfaUri(Uri uri) {
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Settings row for optional staff Two-Factor Authentication.
class StaffTwoFactorSetting extends StatefulWidget {
  const StaffTwoFactorSetting({
    super.key,
    required this.onOpenSetup,
    this.gateway,
    this.onTurnedOff,
  });

  final VoidCallback onOpenSetup;
  final StaffMfaGateway? gateway;
  final VoidCallback? onTurnedOff;

  @override
  State<StaffTwoFactorSetting> createState() => StaffTwoFactorSettingState();
}

class StaffTwoFactorSettingState extends State<StaffTwoFactorSetting> {
  final _code = TextEditingController();
  bool _loaded = false;
  bool _on = false;
  bool _busy = false;
  bool _needsCode = false;
  String? _warning;
  String? _factorId;

  StaffMfaGateway get _gateway => widget.gateway ?? liveStaffMfaGateway();

  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final factors = await _gateway.listTotpFactors();
      final verified = verifiedStaffTotp(factors);
      if (!mounted) return;
      setState(() {
        _on = verified != null;
        _factorId = verified?.id;
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _on = false;
        _factorId = null;
        _loaded = true;
      });
    }
  }

  Future<void> _onTap() async {
    if (_busy || !_loaded || _needsCode) return;
    motionHapticLight(context);
    if (!_on) {
      widget.onOpenSetup();
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: Text(
          "Turn off Two-Factor Authentication?",
          style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800),
        ),
        content: Text(
          "You will sign in with your email and password only. You can turn this back on later in Settings.",
          style: TextStyle(color: AppColors.txt, fontSize: 14, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text("Keep on", style: TextStyle(color: AppColors.mute)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              "Turn off",
              style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _turnOff();
  }

  Future<void> _turnOff({String? code}) async {
    final factorId = _factorId;
    if (factorId == null) return;
    setState(() {
      _busy = true;
      _warning = null;
    });
    try {
      await unenrollVerifiedStaffTotp(
        gateway: _gateway,
        factorId: factorId,
        code: code,
      );
      if (!mounted) return;
      setState(() {
        _on = false;
        _factorId = null;
        _busy = false;
        _needsCode = false;
        _code.clear();
      });
      widget.onTurnedOff?.call();
    } on StaffMfaNeedsCode {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _needsCode = true;
        _warning =
            "Enter the current 6-digit code from your authenticator app, then turn Two-Factor Authentication off.";
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _warning =
            "Could not turn Two-Factor Authentication off. Check the 6-digit code and try again.";
      });
    }
  }

  Future<void> _submitTurnOffCode() async {
    await _turnOff(code: _code.text);
  }

  @override
  Widget build(BuildContext context) {
    return AppCard(
      key: const Key("staff-mfa-setting"),
      onTap: _needsCode ? null : _onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.shieldCheck, size: 18, color: AppColors.gold),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      "Two-Factor Authentication",
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        !_loaded
                            ? "Checking…"
                            : _on
                                ? "On. Sign-in asks for a 6-digit authenticator code."
                                : "Off. Turn on to require a 6-digit authenticator code at sign-in.",
                        style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.35),
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                !_loaded ? "" : (_on ? "On" : "Off"),
                key: const Key("staff-mfa-setting-state"),
                style: TextStyle(
                  color: AppColors.txt,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          if (_needsCode) ...[
            const SizedBox(height: 12),
            AppField(
              key: const Key("staff-mfa-turn-off-code"),
              controller: _code,
              kind: FieldKind.digits,
              placeholder: "6-digit code",
              maxLength: 6,
              onSubmitted: (_) => _busy ? null : _submitTurnOffCode(),
            ),
            const SizedBox(height: 10),
            BtnGold(
              key: const Key("staff-mfa-turn-off-confirm"),
              full: true,
              onPressed: _busy ? null : _submitTurnOffCode,
              child: Text(_busy ? "Checking…" : "Verify and turn off"),
            ),
          ],
          if (_warning != null) ...[
            const SizedBox(height: 8),
            BiometricGoldNotice(text: _warning!),
          ],
        ],
      ),
    );
  }
}

/// Optional opt-in setup: numbered steps, copyable setup key, 6-digit verify.
class StaffMfaSetupScreen extends StatefulWidget {
  const StaffMfaSetupScreen({
    super.key,
    required this.onBack,
    required this.onEnabled,
    this.gateway,
    this.previewSecret,
    this.previewFactorId,
    this.previewUri,
    this.launchUri,
  });

  final VoidCallback onBack;
  final VoidCallback onEnabled;
  final StaffMfaGateway? gateway;

  /// Sample setup key for labeled preview screenshots. Skips live enroll.
  final String? previewSecret;
  final String? previewFactorId;
  final String? previewUri;
  final StaffMfaUriLauncher? launchUri;

  @override
  State<StaffMfaSetupScreen> createState() => _StaffMfaSetupScreenState();
}

class _StaffMfaSetupScreenState extends State<StaffMfaSetupScreen> {
  final _code = TextEditingController();
  String? _secret;
  String? _uri;
  String? _factorId;
  String? _error;
  bool _busy = true;
  bool _copied = false;
  bool _finished = false;
  Timer? _copiedTimer;

  StaffMfaGateway get _gateway => widget.gateway ?? liveStaffMfaGateway();

  bool get _preview => widget.previewSecret != null;

  @override
  void initState() {
    super.initState();
    if (_preview) {
      _secret = widget.previewSecret;
      _factorId = widget.previewFactorId ?? "preview-factor";
      _uri = widget.previewUri ??
          "otpauth://totp/ONE%20Fitness:sample.preview?secret=SAMPLESETUPKEYFORPREVIEW&issuer=ONE%20Fitness";
      _busy = false;
    } else {
      _start();
    }
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _code.dispose();
    if (!_finished && !_preview) {
      unawaited(cancelStaffTotpEnrollment(_gateway, _factorId));
    }
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final enrolled = await startStaffTotpEnrollment(_gateway);
      if (!mounted) return;
      setState(() {
        _factorId = enrolled.factorId;
        _secret = enrolled.secret;
        _uri = enrolled.uri;
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = "Could not start authenticator setup. Try again.";
        _busy = false;
      });
    }
  }

  Future<void> _copyKey() async {
    final secret = _secret;
    if (secret == null || secret.isEmpty) return;
    motionHapticLight(context);
    await Clipboard.setData(ClipboardData(text: secret));
    if (!mounted) return;
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _openAuthenticator() async {
    final raw = _uri;
    if (raw == null || raw.isEmpty) {
      setState(() {
        _error =
            "Could not open an authenticator app. Copy the setup key and paste it into Apple Passwords or Google Authenticator.";
      });
      return;
    }
    motionHapticLight(context);
    final uri = Uri.tryParse(raw);
    var opened = false;
    if (uri != null) {
      try {
        opened = await (widget.launchUri ?? launchStaffMfaUri)(uri);
      } catch (_) {
        opened = false;
      }
    }
    if (!mounted) return;
    if (!opened) {
      setState(() {
        _error =
            "No authenticator app opened. Copy the setup key and paste it into Apple Passwords or Google Authenticator.";
      });
    }
  }

  Future<void> _verify() async {
    final factorId = _factorId;
    final code = _code.text.trim();
    if (factorId == null || code.length < 6) {
      setState(() => _error = "Enter the 6-digit code from your authenticator app.");
      return;
    }
    if (_preview) {
      setState(() => _error = "This is a sample preview. Live setup is not running.");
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
      _finished = true;
      motionHapticSuccess(context);
      widget.onEnabled();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = "That code did not match. Try the current 6-digit code.";
        _busy = false;
      });
    }
  }

  Future<void> _cancel() async {
    if (_busy && _secret == null) {
      widget.onBack();
      return;
    }
    setState(() => _busy = true);
    if (!_preview) {
      await cancelStaffTotpEnrollment(_gateway, _factorId);
    }
    _finished = true;
    if (!mounted) return;
    widget.onBack();
  }

  @override
  Widget build(BuildContext context) {
    return CrispEntrance(
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
        children: [
          BackBar(onBack: _busy && _secret == null ? null : _cancel, title: "Setup"),
          const SizedBox(height: 12),
          Text(
            "Turn on Two-Factor Authentication",
            style: TextStyle(
              color: AppColors.txt,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            "This is optional. After it is on, sign-in asks for a 6-digit code from your authenticator app.",
            style: TextStyle(color: AppColors.mute, fontSize: 14, height: 1.4),
          ),
          const SizedBox(height: 18),
          const _SetupStep(
            number: "1",
            text: "On iPhone, open Settings, then Passwords, then Verification Codes, then Enter Setup Key. Or open Google Authenticator and tap +.",
          ),
          const _SetupStep(
            number: "2",
            text: "Tap Open in Passwords / Authenticator, or copy the setup key and paste it into that app.",
          ),
          const _SetupStep(
            number: "3",
            text: "Apple Passwords: paste the setup key and save. Google Authenticator: choose Enter a setup key, paste it, and add the account.",
          ),
          const _SetupStep(
            number: "4",
            text: "Come back here and enter the 6-digit code from Apple Passwords or Google Authenticator.",
          ),
          const SizedBox(height: 16),
          BtnGold(
            key: const Key("staff-mfa-open-authenticator"),
            full: true,
            onPressed: _uri == null || _uri!.isEmpty ? null : _openAuthenticator,
            child: const Text("Open in Passwords / Authenticator"),
          ),
          const SizedBox(height: 16),
          Text("Setup key", style: TextStyle(color: AppColors.mute, fontSize: 12)),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.card,
              border: Border.all(color: AppColors.line),
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(
              _secret == null || _secret!.isEmpty
                  ? (_busy ? "Preparing setup key…" : "Setup key unavailable")
                  : _secret!,
              key: const Key("staff-mfa-setup-key"),
              style: TextStyle(
                color: AppColors.txt,
                fontSize: 16,
                letterSpacing: 1.1,
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(height: 10),
          BtnGhost(
            key: const Key("staff-mfa-copy-key"),
            full: true,
            onPressed: _secret == null || _secret!.isEmpty ? null : _copyKey,
            child: Text(_copied ? "Copied" : "Copy setup key"),
          ),
          const SizedBox(height: 18),
          AppField(
            key: const Key("staff-mfa-setup-code"),
            controller: _code,
            kind: FieldKind.digits,
            placeholder: "6-digit code",
            maxLength: 6,
            onSubmitted: (_) => _busy ? null : _verify(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            BiometricGoldNotice(text: _error!),
          ],
          const SizedBox(height: 20),
          BtnGold(
            key: const Key("staff-mfa-verify"),
            full: true,
            onPressed: _busy ? null : _verify,
            child: Text(_busy ? "Checking…" : "Turn on"),
          ),
          const SizedBox(height: 10),
          BtnGhost(
            key: const Key("staff-mfa-cancel"),
            full: true,
            onPressed: _busy && _secret == null ? null : _cancel,
            child: const Text("Cancel"),
          ),
        ],
      ),
    );
  }
}

class _SetupStep extends StatelessWidget {
  const _SetupStep({required this.number, required this.text});

  final String number;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.line),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Text(
              number,
              style: TextStyle(
                color: AppColors.txt,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: AppColors.txt, fontSize: 14, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
