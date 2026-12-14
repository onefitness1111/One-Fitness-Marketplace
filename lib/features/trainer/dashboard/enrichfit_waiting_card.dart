import "package:flutter/material.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/gym_membership_notice.dart";
import "../../../core/widgets/widgets.dart";

/// Owner dashboard. Cancel notes that are waiting for Send or Skip.
class EnrichFitWaitingCard extends StatefulWidget {
  const EnrichFitWaitingCard({super.key, required this.onOpen, this.preview});

  final ValueChanged<GymPendingNotice> onOpen;

  /// When set, the card does not read the database. An empty list hides it.
  final List<GymPendingNotice>? preview;

  @override
  State<EnrichFitWaitingCard> createState() => _EnrichFitWaitingCardState();
}

class _EnrichFitWaitingCardState extends State<EnrichFitWaitingCard> {
  List<GymPendingNotice> _rows = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    final preview = widget.preview;
    if (preview != null) {
      _rows = preview;
      _loading = false;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    if (!SupabaseService.isReady) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final rows = await SupabaseService.loadGymPendingNotices();
      if (mounted) {
        setState(() {
          _rows = rows;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: AppCard(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "EnrichFit email waiting",
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              "Nothing is sent until you tap Send.",
              style: TextStyle(color: AppColors.mute, fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 8),
            for (final row in _rows)
              TapHighlight(
                onTap: () => widget.onOpen(row),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          "${row.clientName} · Canceled",
                          style: TextStyle(color: AppColors.txt, fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
