import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/theme/app_colors.dart";
import "add_client_sheet.dart";
import "../../../core/utils/client_status_utils.dart";
import "../../../core/utils/flag_utils.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/trainer_providers.dart";
import "../shell/trainer_shell_state.dart";
import "../../../core/privacy/client_email_privacy.dart";

/// Mirrors RosterBar.jsx, trimmed to what's built so far: search and the
/// horizontal client-card scroller. Deleting a client lives at the bottom
/// of their Profile tab (profile_tab.dart), not here. Adding a client
/// needs the full IntakeForm (not built yet), so "+ Client" is a placeholder.
class RosterBar extends ConsumerStatefulWidget {
  const RosterBar({super.key});

  @override
  ConsumerState<RosterBar> createState() => _RosterBarState();
}

class _RosterBarState extends ConsumerState<RosterBar> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _fmtEmail(String? email) {
    if (email == null || email.isEmpty) return "";
    final parts = email.split("@");
    if (parts.length < 2) return email;
    final domain = parts[1].length > 4 ? parts[1].substring(0, 4) : parts[1];
    return "${parts[0]}@$domain…com";
  }

  @override
  Widget build(BuildContext context) {
    final roster = ref.watch(trainerRosterProvider);
    final clientRecords = ref.watch(trainerClientRecordsProvider);
    final bookings = ref.watch(allBookingsProvider);
    final activeId = ref.watch(selectedClientIdProvider);
    // One roster-wide load (loadMeritBadgesAll). Each tile only reads
    // this list. It does not ask the server again.
    final earnedBadges = ref.watch(earnedBadgesProvider);

    // Every coach reaches every client from this tab. The schedule is what
    // stays limited to their own sessions. Chat can still be narrowed.
    final scoped = roster;
    final q = _search.text.trim().toLowerCase();
    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final visible = q.isEmpty
        ? scoped
        : scoped.where((c) => clientMatchesSearch(name: c.name, email: c.email, query: q, viewerIsOwner: isOwner)).toList();

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 6),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppField(kind: FieldKind.search,
            controller: _search,
            placeholder: isOwner ? "Search clients by name or email…" : "Search clients by name…",
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 78,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                TapHighlight(
                  onTapFrom: (button) async {
                    final added = await showAddClientSheet(button);
                    if (added == true && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text("Client added.")),
                      );
                    }
                  },
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.goldDim, style: BorderStyle.solid),
                    ),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(LucideIcons.plus, size: 14, color: AppColors.gold),
                        SizedBox(width: 6),
                        Text("Client", style: TextStyle(fontSize: 13, color: AppColors.gold)),
                      ],
                    ),
                  ),
                ),
                ...visible.map((c) {
                  final isActive = activeId == c.id;
                  final rec = clientRecords[c.id];
                  final status = rec != null
                      ? computeClientStatus(rec, bookings: bookings.where((b) => b.clientId == c.id).toList())
                      : ClientStatus.newClient;
                  return Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: TactilePress.card(
                      child: TapHighlight(
                      // Through the shell's history, so back returns to the
                      // client that was open before this one. From another
                      // tab the profile grows out of this card.
                      onTapFrom: (card) => armMorph(
                        card,
                        () => ref.read(trainerModeProvider.notifier).openClient(c.id),
                        radius: BorderRadius.circular(14),
                      ),
                      borderRadius: BorderRadius.circular(14),
                      scaleOnPress: false,
                      child: FluidHero(
                        tag: fluidHeroTag("staff-roster-client", c.id),
                        child: Container(
                        width: 180,
                        padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          color: isActive ? AppColors.gold.withValues(alpha: 0.12) : AppColors.card,
                          border: Border.all(color: isActive ? AppColors.gold : AppColors.line),
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 32,
                              height: 32,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  Avatar(src: c.photo, name: c.name, size: 32, active: isActive),
                                  Positioned(bottom: -1, right: -1, child: StatusDot(status: status, size: 9)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    c.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                      color: isActive ? AppColors.gold : AppColors.txt,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  ClientTileBadges(clientId: c.id, earnedBadges: earnedBadges),
                                  const SizedBox(height: 2),
                                  Row(
                                    children: [
                                      if (clientEmailForViewer(c.email, viewerIsOwner: isOwner) case final email?)
                                        Flexible(
                                          child: Text(
                                            _fmtEmail(email),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(fontSize: 10, color: AppColors.mute),
                                          ),
                                        ),
                                      if (rec != null && getHighestFlag(rec, c) != null) ...[
                                        const SizedBox(width: 4),
                                        FlagAlert(flag: getHighestFlag(rec, c), compact: true),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        ),
                      ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
          if (visible.isEmpty)
            Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                "No clients yet — tap + Client to add your first one.",
                style: TextStyle(fontSize: 12, color: AppColors.mute, fontStyle: FontStyle.italic),
              ),
            ),
        ],
      ),
    );
  }
}
