import "package:flutter/material.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/updates/app_announcement.dart";
import "../../../core/updates/app_update.dart";
import "../../../core/widgets/widgets.dart";

/// A draft the owner can send once, by tapping Send. It does not go out
/// when the screen opens.
class UpdateAnnouncementCard extends StatefulWidget {
  const UpdateAnnouncementCard({
    super.key,
    this.onSend,
    this.loadDefaultUrl,
  });

  /// Test hook. The live card calls [SupabaseService.announceAppUpdate].
  final Future<Map<String, dynamic>> Function({
    required String text,
    required String url,
  })? onSend;

  /// Test hook. The live card reads `app_config.app_store_url`.
  final Future<String> Function()? loadDefaultUrl;

  @override
  State<UpdateAnnouncementCard> createState() => _UpdateAnnouncementCardState();
}

class _UpdateAnnouncementCardState extends State<UpdateAnnouncementCard> {
  final _text = TextEditingController(text: AppUpdateConfig.fallbackMessage);
  final _url = TextEditingController(text: kDefaultAppStoreUrl);
  bool _busy = false;
  String? _note;
  String? _urlIssue;

  @override
  void initState() {
    super.initState();
    _loadDefaultUrl();
  }

  Future<void> _loadDefaultUrl() async {
    try {
      final load = widget.loadDefaultUrl ?? _liveDefaultUrl;
      final next = (await load()).trim();
      if (!mounted || next.isEmpty) return;
      if (_url.text.trim() == kDefaultAppStoreUrl || _url.text.trim().isEmpty) {
        _url.text = resolveAnnouncementUrl(next);
      }
    } catch (_) {}
  }

  Future<String> _liveDefaultUrl() async {
    final row = await SupabaseService.loadAppConfig();
    return resolveAnnouncementUrl(row?["app_store_url"]?.toString());
  }

  @override
  void dispose() {
    _text.dispose();
    _url.dispose();
    super.dispose();
  }

  void _checkUrl(String value) {
    setState(() => _urlIssue = announcementUrlIssue(value));
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    final typed = _url.text.trim();
    final issue = announcementUrlIssue(typed);
    if (text.isEmpty || _busy) return;
    if (issue != null) {
      setState(() {
        _urlIssue = issue;
        _note = null;
      });
      return;
    }
    final url = resolveAnnouncementUrl(typed);
    setState(() {
      _busy = true;
      _note = null;
      _urlIssue = null;
    });
    try {
      final send = widget.onSend ??
          ({required String text, required String url}) =>
              SupabaseService.announceAppUpdate(text: text, url: url);
      final result = await send(text: text, url: url);
      final sent = result["sent"];
      if (mounted) setState(() => _note = sent is num ? "Sent to $sent phones." : "Sent.");
    } catch (_) {
      if (mounted) setState(() => _note = "That announcement didn't send.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("Update announcement", style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 4),
          Text(
            "Draft only. Nothing is sent until you tap Send.",
            style: TextStyle(color: AppColors.mute, fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Message",
            child: AppField(controller: _text, kind: FieldKind.text, minLines: 3, maxLines: 5),
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Update link (URL)",
            child: AppField(
              controller: _url,
              kind: FieldKind.text,
              placeholder: kDefaultAppStoreUrl,
              keyboardType: TextInputType.url,
              autocorrect: false,
              textCapitalization: TextCapitalization.none,
              onChanged: _checkUrl,
            ),
          ),
          if (_urlIssue != null) ...[
            const SizedBox(height: 6),
            Text(_urlIssue!, style: TextStyle(color: AppColors.gold, fontSize: 12, height: 1.35)),
          ],
          const SizedBox(height: 10),
          Text(
            "Clients will see this message with two buttons: Update now, which opens the link above, and Skip, which dismisses the notice.",
            style: TextStyle(color: AppColors.mute, fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 10),
          FluidActionButton(
            busy: _busy,
            onPressed: _send,
            child: const Text("Send update notice"),
          ),
          if (_note != null) ...[
            const SizedBox(height: 8),
            Text(_note!, style: TextStyle(color: AppColors.txt, fontSize: 13)),
          ],
        ],
      ),
    );
  }
}
