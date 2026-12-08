import "dart:async";

import "package:flutter/material.dart";
import "package:flutter/foundation.dart" show kIsWeb;
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:url_launcher/url_launcher.dart";
import "../calendar/calendar_sync_engine.dart";
import "../calendar/calendar_sync_ui.dart";
import "../calendar/device_calendar_sync.dart";
import "../platform/host_platform.dart";
import "../supabase/supabase_service.dart";
import "../theme/app_colors.dart";
import "../../data/providers/trainer_providers.dart";
import "widgets.dart";

/// Phone calendar sync, plus the older subscribed feed.
///
/// The phone writes each session as soon as it's booked. The feed is the
/// slower option for another device: calendar apps refresh a subscription
/// on their own schedule.
///
/// Clients get the sessions they booked. Coaches and the owner get the
/// sessions they run. The feed scopes itself the same way.
class CalendarSyncSection extends ConsumerStatefulWidget {
  const CalendarSyncSection({super.key});

  @override
  ConsumerState<CalendarSyncSection> createState() => _CalendarSyncSectionState();
}

class _CalendarSyncSectionState extends ConsumerState<CalendarSyncSection> {
  final DeviceCalendarSync _sync = DeviceCalendarSync.instance;
  String? _url;
  bool _busy = false;
  bool _manual = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sync.status.addListener(_onSync);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_sync.refresh());
    });
  }

  @override
  void dispose() {
    _sync.status.removeListener(_onSync);
    super.dispose();
  }

  void _onSync() {
    if (mounted) setState(() {});
  }

  Future<void> _turnOn() async {
    if (!_sync.supported) {
      _showMessage("Phone calendar sync works in the ONE Fitness app on iPhone and Android.");
      return;
    }
    final wasOn = _sync.status.value.accountOn;
    final ok = await runCalendarChoice(context, warnAboutFeed: !wasOn);
    if (!ok && mounted && _sync.status.value.message != null) {
      _showMessage(_sync.status.value.message!);
    }
  }

  Future<void> _change() async {
    await runCalendarChoice(context);
  }

  Future<void> _turnOff() async {
    final remove = await showTurnOffCalendarDialog(context);
    if (remove == null || !mounted) return;
    final error = await _sync.turnOff(removeEvents: remove);
    if (!mounted) return;
    if (error != null) _showMessage(error);
  }

  Future<void> _fix() async {
    final issue = _sync.status.value.issue;
    if (issue == DeviceCalendarIssue.permission) {
      final access = await _sync.requestAccess();
      if (!mounted) return;
      if (access == CalendarAccess.granted) {
        await _sync.refresh();
        final ref = this.ref;
        pokeDeviceCalendar(ref);
        return;
      }
      await _sync.openSystemSettings();
      return;
    }
    await _turnOn();
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<String?> _ensureUrl() async {
    if (_url != null) return _url;
    try {
      final url = await SupabaseService.getCalendarFeedUrl();
      if (mounted) setState(() => _url = url);
      unawaited(_sync.noteFeedUsed());
      return url;
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst("Exception: ", ""));
      return null;
    }
  }

  bool get _offersAppleCalendar => !kIsWeb && hostIsIOS;

  Future<void> _syncFeed() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final url = await _ensureUrl();
    if (url == null) {
      if (mounted) setState(() => _busy = false);
      return;
    }

    var useApple = false;
    if (_offersAppleCalendar && mounted) {
      final choice = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: AppColors.card,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("Which calendar?", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.txt)),
                const SizedBox(height: 4),
                Text(
                  "This subscription updates on the calendar app's own schedule.",
                  style: TextStyle(fontSize: 12, color: AppColors.mute),
                ),
                const SizedBox(height: 14),
                _FeedChoice(
                  icon: LucideIcons.calendar,
                  label: "Google Calendar",
                  hint: "Opens Google Calendar to confirm.",
                  onTap: () => Navigator.pop(ctx, "google"),
                ),
                const SizedBox(height: 8),
                _FeedChoice(
                  icon: LucideIcons.apple,
                  label: "Apple Calendar",
                  hint: "Subscribes on this iPhone.",
                  onTap: () => Navigator.pop(ctx, "apple"),
                ),
              ],
            ),
          ),
        ),
      );
      if (choice == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      useApple = choice == "apple";
    }

    try {
      final target = useApple
          ? Uri.parse(url.replaceFirst(RegExp(r"^https?://"), "webcal://"))
          : Uri.parse("https://calendar.google.com/calendar/r?cid=${Uri.encodeComponent(url)}");
      await launchUrl(target, mode: LaunchMode.externalApplication);
      if (_sync.status.value.accountOn && mounted) {
        await showOldFeedNote(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = useApple
            ? "Couldn't open Apple Calendar — try \"Set it up manually\" below."
            : "Couldn't open Google Calendar — try \"Set it up manually\" below.");
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _showManual() async {
    setState(() => _busy = true);
    await _ensureUrl();
    if (mounted) {
      setState(() {
        _busy = false;
        _manual = true;
      });
    }
  }

  Future<void> _regenerate() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text("Disconnect this calendar?"),
        content: const Text(
          "Your sessions stop updating in any calendar you've subscribed. You can subscribe again afterwards, but you'll "
          "need to add it back.",
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Cancel")),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text("Yes, disconnect")),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final url = await SupabaseService.getCalendarFeedUrl(regenerate: true);
      if (mounted) {
        setState(() => _url = url);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Disconnected. Tap Subscribe to set it up again.")),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst("Exception: ", ""));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final isStaff = ref.watch(trainerAuthProvider) != null;
    final phone = _sync.status.value;
    final on = phone.accountOn && phone.calendarName != null && !phone.needsAttention;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.calendar, size: 17, color: AppColors.gold),
              const SizedBox(width: 10),
              const Expanded(
                child: Text("Sync to your calendar", style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            isStaff
                ? "Sessions you run are added to the calendar you pick, right away. Reschedules move them and "
                    "cancellations take them off."
                : "Sessions you book are added to the calendar you pick, right away. Reschedules move them and "
                    "cancellations take them off.",
            style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.4),
          ),
          if (isOwner) ...[
            const SizedBox(height: 4),
            Text(
              "Only sessions you run yourself — not every coach's.",
              style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.4),
            ),
          ],
          if (phone.message != null) ...[
            const SizedBox(height: 8),
            Text(phone.message!, style: TextStyle(color: AppColors.errorText, fontSize: 12, height: 1.35)),
          ],
          if (on) ...[
            const SizedBox(height: 10),
            Text(
              "On · ${phone.calendarName}",
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            TextButton(
              onPressed: _change,
              style: TextButton.styleFrom(foregroundColor: AppColors.gold, padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
              child: const Text("Change calendar", style: TextStyle(fontSize: 12)),
            ),
            TextButton(
              onPressed: _turnOff,
              style: TextButton.styleFrom(foregroundColor: AppColors.mute, padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
              child: const Text("Turn off", style: TextStyle(fontSize: 12)),
            ),
          ] else ...[
            const SizedBox(height: 12),
            BtnGold(
              full: true,
              onPressed: phone.needsAttention ? _fix : _turnOn,
              child: Text(phone.needsAttention ? "Fix calendar access" : "Add to this phone"),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            "Subscribe (other devices, updates slower)",
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.txt),
          ),
          const SizedBox(height: 4),
          Text(
            "Apple and Google refresh a subscribed calendar on their own, often many minutes later.",
            style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.4),
          ),
          const SizedBox(height: 8),
          BtnGhost(
            full: true,
            onPressed: _busy ? null : _syncFeed,
            child: Text(
              _busy ? "Working…" : "Subscribe",
              textAlign: TextAlign.center,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text("⚠ $_error", style: TextStyle(color: AppColors.errorText, fontSize: 12)),
          ],
          if (!_manual) ...[
            const SizedBox(height: 6),
            TextButton(
              onPressed: _busy ? null : _showManual,
              style: TextButton.styleFrom(foregroundColor: AppColors.mute, padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
              child: const Text("Set it up manually", style: TextStyle(fontSize: 11)),
            ),
          ],
          if (_manual && _url != null) ...[
            const SizedBox(height: 12),
            Text("YOUR CALENDAR LINK", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.bg,
                border: Border.all(color: AppColors.line),
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(_url!, style: TextStyle(fontSize: 10.5, color: AppColors.txt, height: 1.4)),
            ),
            const SizedBox(height: 8),
            BtnGhost(
              full: true,
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: _url!));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Link copied.")));
                }
              },
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.copy, size: 14),
                  SizedBox(width: 6),
                  Text("Copy link"),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              "Add it as a calendar subscription in Apple Calendar or Outlook. Treat it like a password — anyone who has "
              "it can see your schedule.",
              style: TextStyle(fontSize: 10.5, color: AppColors.mute, height: 1.4),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: _busy ? null : _regenerate,
              style: TextButton.styleFrom(foregroundColor: AppColors.errorText, padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
              child: const Text("Disconnect calendar", style: TextStyle(fontSize: 11)),
            ),
          ],
        ],
      ),
    );
  }
}

class _FeedChoice extends StatelessWidget {
  const _FeedChoice({required this.icon, required this.label, required this.hint, required this.onTap});

  final IconData icon;
  final String label;
  final String hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TapHighlight(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.bg,
          border: Border.all(color: AppColors.line),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: AppColors.gold),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 1),
                  Text(hint, style: TextStyle(fontSize: 11, color: AppColors.mute)),
                ],
              ),
            ),
            Icon(LucideIcons.chevronRight, size: 15, color: AppColors.mute),
          ],
        ),
      ),
    );
  }
}
