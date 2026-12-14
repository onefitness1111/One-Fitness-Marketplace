import "package:flutter/material.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/gym_membership_notice.dart";
import "../../../core/widgets/widgets.dart";

/// Owner-only addresses for the gym membership note. Shown on Customize
/// Platform, which the menu opens for the owner only.
class GymMembershipMailSettings extends StatefulWidget {
  const GymMembershipMailSettings({super.key, this.load, this.save});

  final Future<GymMembershipMail> Function()? load;
  final Future<void> Function(String gymEmail, String ccEmail)? save;

  @override
  State<GymMembershipMailSettings> createState() =>
      _GymMembershipMailSettingsState();
}

class _GymMembershipMailSettingsState extends State<GymMembershipMailSettings> {
  final _gym = TextEditingController();
  final _cc = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  bool _touched = false;
  String? _error;
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _gym.dispose();
    _cc.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final mail =
          await (widget.load ?? SupabaseService.loadGymMembershipMail)();
      if (!mounted) return;
      setState(() {
        if (!_touched) {
          _gym.text = mail.gymEmail;
          _cc.text = mail.ccEmail;
        }
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = "Couldn't load these settings.";
      });
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    final gym = _gym.text.trim();
    final cc = _cc.text.trim();
    if (gym.isNotEmpty && !looksLikeEmail(gym)) {
      setState(
        () => _error =
            "Enter a full email address for the gym, or leave it blank.",
      );
      return;
    }
    if (cc.isNotEmpty && !looksLikeEmail(cc)) {
      setState(
        () => _error =
            "Enter a full email address for the copy, or leave it blank.",
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _saved = false;
    });
    try {
      final save =
          widget.save ??
          (String gymEmail, String ccEmail) =>
              SupabaseService.saveGymMembershipMail(
                gymEmail: gymEmail,
                ccEmail: ccEmail,
              );
      await save(gym, cc);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _saved = true;
        _touched = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString().replaceFirst("Exception: ", "");
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "EnrichFit gym membership",
            style: TextStyle(
              color: AppColors.txt,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          const HintBox(
            text:
                "ONE Fitness pays EnrichFit \$40 a month for each signed-up client. "
                "These addresses are used when you ask EnrichFit to pause that membership for a freeze, "
                "or to resume it when you unfreeze someone before the end date. "
                "Nothing is sent until you tap Send on the review screen.",
          ),
          const SizedBox(height: 12),
          if (_loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: CircularProgressIndicator(color: AppColors.gold),
              ),
            )
          else ...[
            FieldLabeled(
              label: "Gym email (EnrichFit)",
              child: AppField(
                controller: _gym,
                kind: FieldKind.email,
                placeholder: "Gym address",
                onChanged: (_) => _touched = true,
              ),
            ),
            const SizedBox(height: 10),
            FieldLabeled(
              label: "CC email",
              child: AppField(
                controller: _cc,
                kind: FieldKind.email,
                placeholder: "Copy this owner",
                onChanged: (_) => _touched = true,
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: TextStyle(
                  color: AppColors.errorText,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ],
            if (_saved) ...[
              const SizedBox(height: 10),
              Text(
                "Saved.",
                style: TextStyle(
                  color: AppColors.gold,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 12),
            BtnGold(
              full: true,
              onPressed: _busy ? null : _save,
              child: Text(_busy ? "Saving…" : "Save"),
            ),
          ],
        ],
      ),
    );
  }
}
