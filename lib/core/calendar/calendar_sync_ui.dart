import "dart:async";

import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../theme/app_colors.dart";
import "../widgets/widgets.dart";
import "calendar_sync_engine.dart";
import "device_calendar_sync.dart";

/// Asks once, on a phone that already has sync turned on, for the calendar
/// to use. A new phone does not know which calendar was picked before.
class DeviceCalendarSyncHost extends StatefulWidget {
  const DeviceCalendarSyncHost({super.key});

  @override
  State<DeviceCalendarSyncHost> createState() => _DeviceCalendarSyncHostState();
}

class _DeviceCalendarSyncHostState extends State<DeviceCalendarSyncHost> {
  @override
  void initState() {
    super.initState();
    if (!DeviceCalendarSync.instance.supported) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(offerDeviceCalendarSetup(context));
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

Future<void> offerDeviceCalendarSetup(BuildContext context) async {
  final sync = DeviceCalendarSync.instance;
  if (!sync.supported || sync.offeredThisSession) return;
  await sync.refresh();
  if (!context.mounted) return;
  final state = sync.status.value;
  if (!state.accountOn || !state.needsAttention) return;
  sync.offeredThisSession = true;
  await runCalendarChoice(context, warnAboutFeed: true);
}

/// Permission, then the list of writable calendars. Returns true when a
/// calendar was saved.
Future<bool> runCalendarChoice(BuildContext context, {bool warnAboutFeed = false}) async {
  final sync = DeviceCalendarSync.instance;
  if (!sync.supported) return false;
  if (!sync.beginPrompt()) return false;
  try {
    final access = await sync.requestAccess();
    if (!context.mounted) return false;
    if (access != CalendarAccess.granted) {
      sync.markIssue(DeviceCalendarIssue.permission);
      return false;
    }
    final List<DeviceCalendarChoice> calendars;
    try {
      calendars = await sync.writableCalendars();
    } catch (_) {
      sync.markIssue(DeviceCalendarIssue.readFailed);
      return false;
    }
    if (!context.mounted) return false;
    final pick = await showDeviceCalendarPicker(context, calendars: calendars, currentName: sync.status.value.calendarName);
    if (!context.mounted) return false;
    if (pick == null) {
      if (sync.status.value.accountOn) sync.markIssue(DeviceCalendarIssue.needsChoice);
      return false;
    }
    final DeviceCalendarChoice choice;
    if (pick.create) {
      try {
        choice = await sync.createOneFitnessCalendar();
      } catch (_) {
        sync.markIssue(DeviceCalendarIssue.createFailed);
        return false;
      }
    } else {
      choice = pick.choice!;
    }
    final error = await sync.useCalendar(choice);
    if (!context.mounted) return error == null;
    if (error != null) {
      sync.markIssue(DeviceCalendarIssue.saveFailed);
      return false;
    }
    if (warnAboutFeed && !sync.feedNoteShown && await sync.subscribedFeed()) {
      sync.feedNoteShown = true;
      if (context.mounted) await showOldFeedNote(context);
    }
    return true;
  } finally {
    sync.endPrompt();
  }
}

class CalendarPick {
  const CalendarPick.existing(this.choice) : create = false;
  const CalendarPick.create() : create = true, choice = null;

  final bool create;
  final DeviceCalendarChoice? choice;
}

Future<CalendarPick?> showDeviceCalendarPicker(
  BuildContext context, {
  required List<DeviceCalendarChoice> calendars,
  String? currentName,
}) {
  return showModalBottomSheet<CalendarPick>(
    context: context,
    backgroundColor: AppColors.card,
    isScrollControlled: true,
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
              "Sessions are added here as soon as they're booked.",
              style: TextStyle(fontSize: 12, color: AppColors.mute),
            ),
            const SizedBox(height: 14),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.55),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final calendar in calendars) ...[
                    _CalendarRow(
                      icon: LucideIcons.calendar,
                      label: calendar.name,
                      hint: calendar.name == currentName ? "Current" : "On this phone",
                      onTap: () => Navigator.pop(ctx, CalendarPick.existing(calendar)),
                    ),
                    const SizedBox(height: 8),
                  ],
                  _CalendarRow(
                    icon: LucideIcons.plus,
                    label: "Create a ONE Fitness calendar",
                    hint: "A new calendar just for your sessions",
                    onTap: () => Navigator.pop(ctx, const CalendarPick.create()),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CalendarRow extends StatelessWidget {
  const _CalendarRow({required this.icon, required this.label, required this.hint, required this.onTap});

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

Future<void> showOldFeedNote(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.card,
      title: const Text("Avoid a double calendar"),
      content: const Text(
        "Delete the subscribed ONE Fitness calendar so sessions don't show twice.\n\n"
        "iPhone: open Calendar, tap Calendars, tap the i next to ONE Fitness, then Delete Calendar.\n\n"
        "Google: open calendar.google.com, go to Settings, choose ONE Fitness, then Remove calendar.",
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("Got it")),
      ],
    ),
  );
}

/// True removes the events. False keeps them. Null leaves sync on.
Future<bool?> showTurnOffCalendarDialog(BuildContext context) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.card,
      title: const Text("Turn off phone calendar?"),
      content: const Text(
        "New sessions won't be added. Remove the ones ONE Fitness already put on your calendar?",
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Keep them")),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text("Remove them")),
      ],
    ),
  );
}
