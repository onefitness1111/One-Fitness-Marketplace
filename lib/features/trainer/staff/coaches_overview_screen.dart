import "dart:math";

import "package:flutter/foundation.dart" show kIsWeb;
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/attention_utils.dart";
import "../../../core/utils/booking_utils.dart" show addDaysIso;
import "../../../core/utils/coach_merit_badge_utils.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/domain_labels.dart";
import "../../../core/utils/quiet_nudge.dart";
import "../../../core/utils/report_utils.dart";
import "../../../core/widgets/password_actions.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/client_info.dart";
import "../../../data/models/trainer.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/dashboard_extras.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/trainer_providers.dart";
import "../dashboard/attention_group_section.dart";
import "../shell/trainer_shell_state.dart";
import "coach_permission_switches.dart";
import "staff_card_details.dart";

/// Mirrors CoachesOverview.jsx (owner-only) — a real coach-approval-code
/// generator backed by the `coach_approval_code` table (same singleton row
/// and mark_coach_code_used() RPC that CoachSignupScreen already checks
/// against) and a per-coach oversight list showing client counts and
/// outstanding flags.
///
/// U7: this is the body of the owner's one Staff page. [StaffScreen] passes
/// [onAddTrainer] and [onEditTrainer] so adding a trainer and the full
/// profile / availability / pay editor sit on the same page as the
/// approval code and the coach list.
class CoachesOverviewScreen extends ConsumerStatefulWidget {
  const CoachesOverviewScreen({
    super.key,
    this.onAddTrainer,
    this.onEditTrainer,
    this.editEnabled = true,
  });

  /// "+ Trainer": create a coach account on their behalf.
  final VoidCallback? onAddTrainer;

  /// Opens the full trainer editor (profile, availability, time off, pay,
  /// commission, delete).
  final ValueChanged<Trainer>? onEditTrainer;

  /// False until pay data has loaded, so the editor never saves blank pay.
  final bool editEnabled;

  @override
  ConsumerState<CoachesOverviewScreen> createState() => _CoachesOverviewScreenState();
}

class _CoachesOverviewScreenState extends ConsumerState<CoachesOverviewScreen> {
  Map<String, dynamic>? _codeRow;
  bool _loading = true;
  bool _busy = false;
  bool _justGenerated = false;
  bool _linkCopied = false;
  String? _openId;
  final _daysValid = TextEditingController(text: "7");

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _daysValid.dispose();
    super.dispose();
  }

  /// The same Needs Attention groups the coach and the owner see on the
  /// dashboard, collapsed until the header is tapped. Which clients land in
  /// each group is unchanged.
  List<Widget> _coachAttention(String coachId, List<AttentionItem> flags, List<ClientInfo> roster) {
    final grouped = <String, List<AttentionItem>>{};
    for (final flag in flags) {
      grouped.putIfAbsent(flag.label, () => []).add(flag);
    }
    return [
      const SizedBox(height: 10),
      const Text("Needs attention on their roster:", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      for (final entry in grouped.entries)
        AttentionGroupSection(
          key: ValueKey("$coachId-${entry.key}"),
          label: entry.key,
          items: entry.value,
          roster: roster,
          onOpen: (_, client) => ref.read(trainerModeProvider.notifier).openClient(client.id),
        ),
    ];
  }

  Future<void> _load() async {
    try {
      final row = await SupabaseService.loadCoachApprovalCode();
      if (mounted) setState(() => _codeRow = row);
    } catch (_) {
      // No row yet (owner has never generated one) — fall back to the
      // same DEFAULT_COACH_CODE placeholder the web app shows.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _generate() async {
    final days = max(1, int.tryParse(_daysValid.text.trim()) ?? 7);
    final code = (100000 + Random.secure().nextInt(900000)).toString();
    final generatedAt = isoToday();
    final expiresAt = addDaysIso(generatedAt, days);
    setState(() => _busy = true);
    try {
      await SupabaseService.saveCoachApprovalCode(code: code, expiresAt: expiresAt, generatedAt: generatedAt);
      if (!mounted) return;
      setState(() {
        _codeRow = {"code": code, "expires_at": expiresAt, "generated_at": generatedAt, "used_at": null};
        _justGenerated = true;
      });
      Future.delayed(const Duration(milliseconds: 2500), () {
        if (mounted) setState(() => _justGenerated = false);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyJoinLink() async {
    final code = (_codeRow?["code"] as String?) ?? "000000";
    // Uri.base only resolves to a real, shareable http(s) URL on Flutter
    // web (matches web app's joinLink()); the native build has no hosted
    // page for a brand-new coach to land on, so the code itself — the
    // thing CoachSignupScreen actually asks them to type — is copied.
    final text = kIsWeb ? Uri.base.replace(queryParameters: {"coachCode": code}).toString() : code;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _linkCopied = true);
    Future.delayed(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _linkCopied = false);
    });
  }

  Future<void> _markReviewed(Trainer t) async {
    try {
      await SupabaseService.updateTrainerRow(t.id, reviewedByOwner: true);
    } catch (_) {
      return;
    }
    ref.read(trainersProvider.notifier).upsert(Trainer(
          id: t.id,
          name: t.name,
          photo: t.photo,
          phone: t.phone,
          email: t.email,
          locationName: t.locationName,
          locationAddress: t.locationAddress,
          locations: t.locations,
          bio: t.bio,
          beforeAfters: t.beforeAfters,
          availability: t.availability,
          commissionRate: t.commissionRate,
          disciplines: t.disciplines,
          sessionTypes: t.sessionTypes,
          reviewedByOwner: true,
          signupAt: t.signupAt,
          payoutMode: t.payoutMode,
          payoutRateCents: t.payoutRateCents,
          referralCommissionPercent: t.referralCommissionPercent,
          coachCode: t.coachCode,
          unavailability: t.unavailability,
        ));
  }

  Future<void> _deleteCoach(Trainer t) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text("Delete coach?"),
        content: Text(
          "Delete ${t.name}? This permanently removes their profile and login, and stops every future session/availability of theirs from being offered or bookable — everywhere in the app, immediately. Their past sessions with clients are removed too. They can't be reactivated; to come back, they'd have to sign up again from scratch as a brand-new profile. This can't be undone.",
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text("Cancel")),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text("Delete")),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await SupabaseService.deleteCoachAccount(t.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst("Exception: ", ""))));
      }
      return;
    }
    ref.read(trainersProvider.notifier).remove(t.id);
    // Best-effort freshness — the server-side cleanup already cleared every
    // client's dangling primary/referred trainer id. Pull the roster so
    // those stored ids match the server. They do not hide any client.
    try {
      final freshRoster = await SupabaseService.loadRoster();
      ref.read(trainerRosterProvider.notifier).setAll(freshRoster);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final trainers = ref.watch(trainersProvider);
    final newCount = trainers.where((t) => !t.reviewedByOwner).length;
    final roster = ref.watch(trainerRosterProvider);
    final records = ref.watch(trainerClientRecordsProvider);
    final bookings = ref.watch(allBookingsProvider);
    final nudges = ref.watch(dashboardExtrasProvider).nudges;
    final prEvents = ref.watch(coachPrEventsProvider);
    final challenges = ref.watch(challengesProvider);
    final settings = ref.watch(platformSettingsProvider);

    final code = (_codeRow?["code"] as String?) ?? "000000";
    final expiresAt = _codeRow?["expires_at"] as String?;
    final isUsed = _codeRow?["used_at"] != null;
    final isExpired = expiresAt != null && isoToday().compareTo(expiresAt) > 0;
    final statusText = isUsed ? "Already used" : isExpired ? "Expired" : expiresAt != null ? "Expires ${niceDate(expiresAt)}" : "Never expires";
    final statusColor = isUsed || isExpired ? AppColors.errorText : AppColors.mute;

    // An opened coach card is a step in its own right — back collapses it
    // before leaving the page.
    return LocalBackScope(
      isOpen: _openId != null,
      onBack: () => setState(() => _openId = null),
      child: SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionLabel("Coach Approval Code"),
          AppCard(
            borderColor: AppColors.goldDim,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("Coach Approval Code", style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                const SizedBox(height: 4),
                Text(
                  "Give this code (or the link below) to a coach only after you've met them and approved them. "
                  "It works from their own device, no account needed yet — good for one signup, until it expires or you generate a new one.",
                  style: TextStyle(color: AppColors.mute, fontSize: 12, height: 1.4),
                ),
                const SizedBox(height: 10),
                if (_loading)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.gold)),
                  )
                else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        code,
                        style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: 3, color: AppColors.gold, fontFamily: "monospace"),
                      ),
                      const SizedBox(width: 10),
                      Text(statusText, style: TextStyle(fontSize: 12, color: statusColor)),
                    ],
                  ),
                const SizedBox(height: 10),
                BtnGhost(
                  onPressed: _copyJoinLink,
                  full: true,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(LucideIcons.link, size: 14),
                      const SizedBox(width: 8),
                      Text(_linkCopied ? "Link copied!" : "Copy join link"),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text("Valid for", style: TextStyle(fontSize: 12, color: AppColors.mute)),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 60,
                      child: AppField(controller: _daysValid, keyboardType: TextInputType.number),
                    ),
                    const SizedBox(width: 8),
                    Text("days", style: TextStyle(fontSize: 12, color: AppColors.mute)),
                  ],
                ),
                const SizedBox(height: 10),
                BtnGold(
                  onPressed: _busy ? null : _generate,
                  full: true,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(LucideIcons.refreshCw, size: 15),
                      const SizedBox(width: 6),
                      Text(_busy ? "Generating…" : "Generate New Code"),
                    ],
                  ),
                ),
                if (_justGenerated)
                  Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      "✓ New code generated — old code no longer works",
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.success, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              SectionLabel("All Coaches (${trainers.length})"),
              if (newCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.danger.withValues(alpha: 0.4))),
                  child: Text("$newCount new", style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.danger)),
                ),
              ],
              const Spacer(),
              if (widget.onAddTrainer != null)
                TextButton.icon(
                  key: const Key("staff-add-trainer"),
                  onPressed: widget.onAddTrainer,
                  icon: Icon(LucideIcons.plus, size: 14, color: AppColors.gold),
                  label: Text(
                    "Trainer",
                    style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w700, fontSize: 12),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (trainers.isEmpty) const HintBox(text: "No coaches yet."),
          ...trainers.map((t) {
            final coachedIds = bookings.where((b) => b.trainerId == t.id).map((b) => b.clientId).toSet();
            final myRoster = roster.where((c) => coachedIds.contains(c.id)).toList();
            final theirBookings = bookings.where((b) => b.trainerId == t.id).toList();
            // Program gaps, unlogged attendance and quiet-client alerts match
            // what this coach sees: clients booked with them in the next 7 days.
            final programRoster = needsProgramRoster(roster: myRoster, bookings: theirBookings, isOwner: false, coachId: t.id);
            final flags = [
              ...computeNeedsAttention(programRoster, records),
              ...computeUnloggedAttendance(programRoster, theirBookings),
              ...quietClientAttention(
                nudges: nudges,
                records: records,
                rosterIds: myRoster.map((c) => c.id).toSet(),
                isOwner: false,
                viewerId: t.id,
                bookings: theirBookings,
              ),
            ];
            final isNew = !t.reviewedByOwner;
            final open = _openId == t.id;
            final cardName = t.ownerStaffCardName;
            return AppCard(
              onTap: () {
                setState(() => _openId = open ? null : t.id);
                if (isNew) _markReviewed(t);
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      FluidHero(
                        tag: fluidHeroTag("owner-coach-roster", t.id),
                        child: Avatar(src: t.photo, name: cardName.headline, size: 36),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    cardName.headline,
                                    key: Key("staff-coach-name-${t.id}"),
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (isNew) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(5), border: Border.all(color: AppColors.danger.withValues(alpha: 0.4))),
                                    child: Text("New", style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.danger)),
                                  ),
                                ],
                              ],
                            ),
                            if (cardName.publicTitle != null)
                              Text(
                                cardName.publicTitle!,
                                key: Key("staff-coach-title-${t.id}"),
                                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12, color: AppColors.mute),
                                overflow: TextOverflow.ellipsis,
                              ),
                            RollingNumber.formatted("${myRoster.length} client${myRoster.length == 1 ? '' : 's'}", style: TextStyle(fontSize: 11, color: AppColors.mute)),
                          ],
                        ),
                      ),
                      if (flags.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(LucideIcons.flag, size: 11, color: AppColors.danger),
                              const SizedBox(width: 4),
                              RollingNumber(value: flags.length, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.danger)),
                            ],
                          ),
                        ),
                      const SizedBox(width: 6),
                      AnimatedRotation(
                        turns: open ? 0.5 : 0,
                        duration: const Duration(milliseconds: 150),
                        child: Icon(LucideIcons.chevronDown, size: 16, color: AppColors.mute),
                      ),
                    ],
                  ),
                  if (open) ...[
                    CrispEntrance(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                    const SizedBox(height: 12),
                    Divider(height: 1, color: AppColors.line),
                    const SizedBox(height: 12),
                    if (widget.onEditTrainer != null) ...[
                      BtnGhost(
                        key: Key("staff-edit-${t.id}"),
                        full: true,
                        onPressed: widget.editEnabled ? () => widget.onEditTrainer!(t) : null,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(LucideIcons.edit3, size: 14),
                            const SizedBox(width: 8),
                            Text(widget.editEnabled ? "Edit profile, availability & pay" : "Loading pay…"),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    Text("Email: ${t.email ?? '—'}", style: TextStyle(fontSize: 12, color: AppColors.mute)),
                    const SizedBox(height: 4),
                    Text("Phone: ${t.phone ?? '—'}", style: TextStyle(fontSize: 12, color: AppColors.mute)),
                    // Carried over from the old Staff tab's roster card.
                    if (t.locationName != null)
                      StaffIconLine(icon: LucideIcons.mapPin, text: t.locationName!)
                    else if (settings.locationName.trim().isNotEmpty)
                      StaffIconLine(icon: LucideIcons.mapPin, text: "${settings.locationName} (gym default)"),
                    StaffIconLine(
                      icon: LucideIcons.dollarSign,
                      text: widget.editEnabled ? staffPayoutSummary(t) : "Loading pay…",
                    ),
                    if (t.coachCode != null && t.coachCode!.isNotEmpty)
                      StaffIconLine(icon: LucideIcons.badgePercent, text: "Coach Code: ${t.coachCode}"),
                    const SizedBox(height: 8),
                    StaffAvailSummary(availability: t.offeredAvailability),
                    PasswordActions(
                      profileId: t.id,
                      email: t.email ?? "",
                      name: t.displayTitle,
                    ),
                    CoachPermissionSwitches(coachId: t.id, coachName: t.displayTitle),
                    if (t.signupAt != null) ...[
                      const SizedBox(height: 4),
                      Text("Signed up: ${niceDate(t.signupAt!)}", style: TextStyle(fontSize: 12, color: AppColors.mute)),
                    ],
                    // What this coach offers — from their profile, falling
                    // back to whatever their availability blocks contain so
                    // a coach who only set up availability still reads right.
                    Builder(builder: (context) {
                      final types = (t.sessionTypes.isNotEmpty ? t.offeredSessionTypes : t.offeredAvailability.map((b) => b.sessionType)).toSet().toList();
                      final discs = (t.disciplines.isNotEmpty ? t.offeredDisciplines : t.offeredAvailability.map((b) => b.discipline))
                          .where((d) => !isBlankDiscipline(d))
                          .toSet()
                          .toList();
                      if (types.isEmpty && discs.isEmpty) return const SizedBox.shrink();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 4),
                          Text(
                            "Session types: ${types.isEmpty ? '—' : types.map(sessionTypeLabel).join(', ')}",
                            style: TextStyle(fontSize: 12, color: AppColors.mute),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            "Disciplines: ${discs.isEmpty ? '—' : discs.map(disciplineLabel).join(', ')}",
                            style: TextStyle(fontSize: 12, color: AppColors.mute),
                          ),
                        ],
                      );
                    }),
                    const SizedBox(height: 10),
                    const Text("Coach Merit Badges — this month:", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      children: computeAllCoachBadges(
                        coach: t,
                        roster: roster,
                        clientRecords: records,
                        bookings: bookings,
                        prEvents: prEvents,
                        challenges: challenges,
                        range: presetRange("month"),
                        habitPercent: settings.meritBadgeHabitPercent,
                        habitConsecutiveWeeks: settings.meritBadgeHabitWeeks,
                      ).map((b) => Tooltip(
                            message: "${b.label}: ${b.detail}",
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CoachBadgeShield(badgeKey: b.badgeKey, size: 30, grayscale: !b.qualifies),
                                const SizedBox(height: 2),
                                Text(b.label, style: TextStyle(fontSize: 9, color: b.qualifies ? AppColors.gold : AppColors.mute, fontWeight: FontWeight.w600)),
                              ],
                            ),
                          )).toList(),
                    ),
                    if (flags.isNotEmpty) ..._coachAttention(t.id, flags, roster),
                    const SizedBox(height: 12),
                    Center(
                      child: TextButton(
                        onPressed: () => _deleteCoach(t),
                        style: TextButton.styleFrom(foregroundColor: AppColors.errorText),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [Icon(LucideIcons.trash2, size: 13), SizedBox(width: 6), Text("Remove coach", style: TextStyle(fontSize: 12))],
                        ),
                      ),
                    ),
                        ],
                      ),
                    ),
                  ] else if (flags.isNotEmpty) ..._coachAttention(t.id, flags, roster),
                ],
              ),
            );
          }),
        ],
      ),
      ),
    );
  }
}
