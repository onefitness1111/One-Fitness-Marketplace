import "../../core/motion/smooth_collapse.dart";
import "../../core/motion/stagger_in.dart";
import "../../core/widgets/tap_highlight.dart";
import "package:flutter/material.dart";
import "../../core/theme/app_colors.dart";
import "../../core/utils/date_utils.dart";
import "../../core/utils/program_utils.dart";

/// One card per saved workout. Black, gray and white, matching the rest of
/// the app. Tapping a card opens every set.
class WorkoutHistoryList extends StatelessWidget {
  const WorkoutHistoryList({
    super.key,
    required this.cards,
    this.commentBuilder,
    this.bannerBuilder,
    this.shareBuilder,
  });

  final List<WorkoutHistoryCard> cards;

  /// Coach Logged tab adds a comment box under the sets.
  final Widget Function(WorkoutHistoryCard card)? commentBuilder;

  /// Shown under the header, outside the expand tap. The client's history
  /// uses this for a PR banner. Empty widgets take no space.
  final Widget Function(WorkoutHistoryCard card)? bannerBuilder;

  /// Share control for this session. The client's history passes one.
  /// The coach's Logged tab does not.
  final Widget Function(WorkoutHistoryCard card)? shareBuilder;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < cards.length; i++)
          StaggerIn(
            index: i,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _HistoryCard(
                card: cards[i],
                comment: commentBuilder?.call(cards[i]),
                banner: bannerBuilder?.call(cards[i]),
                share: shareBuilder?.call(cards[i]),
              ),
            ),
          ),
      ],
    );
  }
}

class _HistoryCard extends StatefulWidget {
  const _HistoryCard({
    required this.card,
    this.comment,
    this.banner,
    this.share,
  });
  final WorkoutHistoryCard card;
  final Widget? comment;
  final Widget? banner;
  final Widget? share;

  @override
  State<_HistoryCard> createState() => _HistoryCardState();
}

class _HistoryCardState extends State<_HistoryCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final marks = [
      if (card.cycleCheck) "Done",
      if (card.pr) "PR",
      if (card.improved && !card.pr) "Up",
    ];
    return Container(
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TapHighlight(
            onTap: () => setState(() => _open = !_open),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          card.dayTitle.isEmpty ? "Workout" : card.dayTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppColors.txt,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        _open ? Icons.expand_less : Icons.expand_more,
                        size: 18,
                        color: AppColors.mute,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "${niceDate(card.date)} · Logged by ${card.who}",
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.mute,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        card.roundsLogged == null
                            ? "${card.exerciseCount} exercise${card.exerciseCount == 1 ? "" : "s"}, ${card.setCount} set${card.setCount == 1 ? "" : "s"}"
                            : "${card.exerciseCount} drill${card.exerciseCount == 1 ? "" : "s"}, ${card.roundsLogged} round${card.roundsLogged == 1 ? "" : "s"}",
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.txt,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (card.roundsLogged == null)
                        Text(
                          "${_fmt(card.volume)} lb volume",
                          style: TextStyle(fontSize: 12, color: AppColors.mute),
                        ),
                      for (final mark in marks)
                        Text(
                          mark,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: mark == "Up" || mark == "PR"
                                ? AppColors.statusYellow
                                : AppColors.txt,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (widget.banner != null) widget.banner!,
          if (widget.share != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: widget.share!,
            ),
          SmoothCollapse(
            visible: _open,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Divider(height: 1, color: AppColors.line),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final ex in card.exercises) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 4),
                          child: Text(
                            ex.roundsPlanned == null
                                ? ex.name
                                : "${ex.name} — ${ex.roundsCompleted ?? 0} of ${ex.roundsPlanned} rounds",
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: AppColors.txt,
                            ),
                          ),
                        ),
                        if (ex.roundsPlanned == null)
                          for (final s in ex.sets)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Text(
                                "Set ${s.setNum}  ${_fmt(s.weight)} lb × ${s.reps}"
                                "${_change("weight", s.weightMark, s.prevWeight, s.weight)}"
                                "${_change("reps", s.repsMark, s.prevReps?.toDouble(), s.reps.toDouble())}",
                                style: TextStyle(
                                  fontSize: 13,
                                  color: AppColors.txt,
                                  height: 1.35,
                                ),
                              ),
                            ),
                      ],
                      if (widget.comment != null) widget.comment!,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _fmt(double n) =>
    n % 1 == 0 ? n.toInt().toString() : n.toStringAsFixed(1);

String _change(String label, String mark, double? prev, double current) {
  if (mark.isEmpty || prev == null) return "";
  final arrow = mark == "up" ? "↑" : (mark == "down" ? "↓" : "=");
  return "  $label $arrow ${_fmt(prev)} to ${_fmt(current)}";
}
