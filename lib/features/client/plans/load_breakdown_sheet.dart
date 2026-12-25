import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../../core/motion/fluid_sheet.dart";
import "../../../core/motion/motion.dart";
import "../../../core/motion/tactile_press.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/dumbbell_rack.dart";
import "../../../core/utils/load_breakdown.dart";
import "../../../core/utils/plate_math.dart";
import "../../../core/utils/weight_logging_prefs.dart";

/// How long the plate / dumbbell sheet stays up before it tucks away.
const loadBreakdownAutoDismiss = Duration(seconds: 5);

/// Opens the plate or dumbbell loading sheet for a stored total weight.
void showLoadBreakdownSheet(
  BuildContext context, {
  required LoadKind kind,
  required double? totalLbs,
  WeightLoggingPrefs? prefs,
}) {
  final breakdown = loadBreakdownFor(
    kind: kind,
    totalLbs: totalLbs,
    prefs: prefs ?? WeightLoggingStore.instance.prefs,
  );
  if (breakdown == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("Loading breakdown is for a barbell or dumbbells.")),
    );
    return;
  }
  showFluidSheet<void>(
    context: context,
    background: AppColors.card,
    dismissible: true,
    builder: (ctx) => LoadBreakdownSheet(
      kind: kind,
      totalLbs: totalLbs,
      breakdown: breakdown,
    ),
  );
}

/// Visual plate-math, dumbbell-pair, or single-dumbbell sheet with a
/// 5-second auto-dismiss.
class LoadBreakdownSheet extends StatefulWidget {
  const LoadBreakdownSheet({
    super.key,
    required this.kind,
    required this.totalLbs,
    required this.breakdown,
  });

  final LoadKind kind;
  final double? totalLbs;
  final LoadBreakdown breakdown;

  @override
  State<LoadBreakdownSheet> createState() => _LoadBreakdownSheetState();
}

class _LoadBreakdownSheetState extends State<LoadBreakdownSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress;
  late bool _singleBell;
  bool _closing = false;

  Color get _gold => AppColors.statusYellow;

  bool get _dumbbell => widget.kind.isDumbbell;

  @override
  void initState() {
    super.initState();
    _singleBell = widget.kind == LoadKind.singleDumbbell;
    _progress = AnimationController(vsync: this, duration: loadBreakdownAutoDismiss)
      ..addStatusListener(_onProgressStatus)
      ..forward();
  }

  void _onProgressStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _dismiss();
    }
  }

  void _resetAutoDismiss() {
    if (_closing) return;
    _progress
      ..stop()
      ..forward(from: 0);
  }

  void _setSingleBell(bool single) {
    _resetAutoDismiss();
    if (_singleBell == single) return;
    setState(() => _singleBell = single);
  }

  void _dismiss() {
    if (_closing) return;
    _closing = true;
    _progress.stop();
    if (!mounted) return;
    Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    _progress.removeStatusListener(_onProgressStatus);
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final barbell = widget.kind == LoadKind.barbell;
    final logged = widget.totalLbs;
    final bellLb = _bellLb(logged);
    final displayTotal = _displayTotal(logged, bellLb);
    final plan = barbell && logged != null ? platesPerSide(logged) : null;
    final rack = bellLb == null ? null : matchDumbbellRack(bellLb);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 12, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AutoDismissHairline(progress: _progress, color: _gold),
          const SizedBox(height: 10),
          _HeaderRow(
            title: barbell ? "Plate Math" : (_singleBell ? "Dumbbell" : "Dumbbells"),
            subtitle: _subtitle(barbell: barbell, plan: plan, bellLb: bellLb),
            totalLabel: displayTotal == null || displayTotal <= 0
                ? null
                : "${formatRackLb(displayTotal)} lbs",
            gold: _gold,
            onClose: _dismiss,
          ),
          if (_dumbbell) ...[
            const SizedBox(height: 12),
            _BellModeToggle(
              single: _singleBell,
              onPair: () => _setSingleBell(false),
              onSingle: () => _setSingleBell(true),
            ),
          ],
          const SizedBox(height: 14),
          _DiagramCard(
            child: barbell
                ? _BarbellDiagram(totalLbs: logged, plan: plan, gold: _gold)
                : AnimatedSwitcher(
                    duration: motionLuxury,
                    switchInCurve: motionLuxuryCurve,
                    switchOutCurve: motionLuxuryCurve,
                    child: _singleBell
                        ? _SingleDumbbellDiagram(
                            key: const ValueKey("single-bell"),
                            bellLb: bellLb,
                            gold: _gold,
                          )
                        : _DumbbellDiagram(
                            key: const ValueKey("pair-bells"),
                            perHandLb: bellLb,
                            gold: _gold,
                          ),
                  ),
          ),
          if (_goldNote(barbell: barbell, plan: plan, rack: rack) != null) ...[
            const SizedBox(height: 10),
            Text(
              _goldNote(barbell: barbell, plan: plan, rack: rack)!,
              key: const Key("load-breakdown-gold-note"),
              textAlign: TextAlign.center,
              style: TextStyle(color: _gold, fontSize: 12, fontWeight: FontWeight.w600, height: 1.3),
            ),
          ],
          const SizedBox(height: 12),
          _SummaryPill(
            left: _summaryLeft(barbell: barbell, plan: plan, bellLb: bellLb),
            right: _summaryRight(barbell: barbell, plan: plan, rack: rack),
            gold: _gold,
            rightIsExact: _summaryRightIsExact(barbell: barbell, plan: plan, rack: rack),
          ),
        ],
      ),
    );
  }

  /// One implement. Pair logs store both bells, so the sheet halves them.
  double? _bellLb(double? logged) {
    if (!_dumbbell || logged == null || logged <= 0) return null;
    if (widget.kind == LoadKind.singleDumbbell) return logged;
    return logged / 2;
  }

  double? _displayTotal(double? logged, double? bellLb) {
    if (!_dumbbell) return logged;
    if (bellLb == null) return logged;
    return _singleBell ? bellLb : bellLb * 2;
  }

  String _subtitle({
    required bool barbell,
    required PlatePlan? plan,
    required double? bellLb,
  }) {
    if (!barbell) {
      if (bellLb == null) return widget.breakdown.subtitle;
      if (_singleBell) return "One dumbbell · ${formatRackLb(bellLb)} lb";
      return "Pair of dumbbells · Per hand: ${formatRackLb(bellLb)} lb";
    }
    if (widget.totalLbs == null) return "45 lb barbell · Enter a weight first.";
    if (plan == null) return "45 lb barbell";
    if (plan.tooLight) return "45 lb barbell · Lighter than 45 lb bar";
    if (plan.perSide.isEmpty && plan.remainder == 0) {
      return "45 lb barbell · Just the 45 lb bar";
    }
    if (plan.perSide.isEmpty) return "45 lb barbell · No standard plate fits";
    return "45 lb barbell · Per side: ${_plateJoin(plan.perSide)}";
  }

  String? _goldNote({
    required bool barbell,
    required PlatePlan? plan,
    required DumbbellRackMatch? rack,
  }) {
    if (barbell) return null;
    if (rack == null || rack.exact) return null;
    return rack.noteFor(pair: !_singleBell);
  }

  String _summaryLeft({
    required bool barbell,
    required PlatePlan? plan,
    required double? bellLb,
  }) {
    if (!barbell) {
      if (bellLb == null) return widget.breakdown.body;
      if (_singleBell) return "Dumbbell: ${formatRackLb(bellLb)} lb";
      return "Per hand: ${formatRackLb(bellLb)} lb";
    }
    if (plan == null) return "Enter a weight first.";
    if (plan.tooLight) return "Lighter than 45 lb bar";
    if (plan.perSide.isEmpty && plan.remainder == 0) return "Just the 45 lb bar";
    if (plan.perSide.isEmpty) return "No standard plate fits";
    return "Per side: ${_plateJoin(plan.perSide)}";
  }

  String _summaryRight({
    required bool barbell,
    required PlatePlan? plan,
    required DumbbellRackMatch? rack,
  }) {
    if (!barbell) {
      if (rack == null) return "";
      return rack.noteFor(pair: !_singleBell);
    }
    if (plan == null) return "";
    if (plan.tooLight) return "Lighter than 45 lb bar";
    if (plan.remainder > 0) {
      return "${formatRackLb(plan.remainder)} lb left over";
    }
    return "Exact load";
  }

  bool _summaryRightIsExact({
    required bool barbell,
    required PlatePlan? plan,
    required DumbbellRackMatch? rack,
  }) {
    if (!barbell) return rack?.exact == true;
    return plan != null && !plan.tooLight && plan.remainder == 0;
  }
}

String _plateJoin(List<double> plates) => plates.map(formatRackLb).join(" + ");

class _AutoDismissHairline extends StatelessWidget {
  const _AutoDismissHairline({required this.progress, required this.color});

  final Animation<double> progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const Key("load-breakdown-progress"),
      height: 2,
      child: AnimatedBuilder(
        animation: progress,
        builder: (context, _) {
          return Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: progress.value.clamp(0.0, 1.0),
              child: ColoredBox(color: color.withValues(alpha: 0.9)),
            ),
          );
        },
      ),
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({
    required this.title,
    required this.subtitle,
    required this.totalLabel,
    required this.gold,
    required this.onClose,
  });

  final String title;
  final String subtitle;
  final String? totalLabel;
  final Color gold;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 6, right: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800, fontSize: 16),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(color: AppColors.mute, fontSize: 12, height: 1.35),
                ),
              ],
            ),
          ),
        ),
        if (totalLabel != null)
          Padding(
            padding: const EdgeInsets.only(top: 10, right: 2),
            child: Text(
              totalLabel!,
              key: const Key("load-breakdown-total"),
              style: TextStyle(color: gold, fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ),
        TactilePress.button(
          child: IconButton(
            key: const Key("load-breakdown-close"),
            tooltip: "Close",
            onPressed: onClose,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            padding: EdgeInsets.zero,
            icon: Icon(LucideIcons.x, size: 18, color: AppColors.txt),
          ),
        ),
      ],
    );
  }
}

class _DiagramCard extends StatelessWidget {
  const _DiagramCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key("load-breakdown-diagram-card"),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 16, 10, 14),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: child,
    );
  }
}

class _SummaryPill extends StatelessWidget {
  const _SummaryPill({
    required this.left,
    required this.right,
    required this.gold,
    required this.rightIsExact,
  });

  final String left;
  final String right;
  final Color gold;
  final bool rightIsExact;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key("load-breakdown-summary"),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              left,
              style: TextStyle(color: AppColors.txt, fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
          if (right.isNotEmpty)
            Text(
              right,
              key: const Key("load-breakdown-summary-right"),
              style: TextStyle(
                color: gold,
                fontSize: 12,
                fontWeight: rightIsExact ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }
}

class _BarbellDiagram extends StatelessWidget {
  const _BarbellDiagram({
    required this.totalLbs,
    required this.plan,
    required this.gold,
  });

  final double? totalLbs;
  final PlatePlan? plan;
  final Color gold;

  @override
  Widget build(BuildContext context) {
    if (totalLbs == null) {
      return _EmptyDiagramMessage(text: "Enter a weight first.", gold: gold);
    }
    if (plan?.tooLight == true) {
      return Column(
        key: const Key("barbell-diagram"),
        children: [
          const _EmptyBarGraphic(),
          const SizedBox(height: 10),
          Text(
            "Lighter than 45 lb bar",
            style: TextStyle(color: gold, fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ],
      );
    }

    final plates = plan?.perSide ?? const <double>[];
    return SizedBox(
      key: const Key("barbell-diagram"),
      height: 118,
      width: double.infinity,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          height: 118,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned(
                left: 0,
                right: 0,
                child: Container(
                  height: 8,
                  decoration: BoxDecoration(
                    color: AppColors.mute.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _Collar(),
                  ...plates.reversed.map((plate) => _PlateBlock(weight: plate, gold: gold)),
                  const _BarPill(),
                  ...plates.map((plate) => _PlateBlock(weight: plate, gold: gold)),
                  const _Collar(),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyBarGraphic extends StatelessWidget {
  const _EmptyBarGraphic();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 72,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            height: 8,
            margin: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
              color: AppColors.mute.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _Collar(),
              SizedBox(width: 10),
              _BarPill(),
              SizedBox(width: 10),
              _Collar(),
            ],
          ),
        ],
      ),
    );
  }
}

class _BarPill extends StatelessWidget {
  const _BarPill();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key("barbell-bar-pill"),
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.line),
      ),
      child: Text(
        "45 lb bar",
        style: TextStyle(color: AppColors.txt, fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _Collar extends StatelessWidget {
  const _Collar();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 6,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        color: AppColors.line,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

class _PlateBlock extends StatelessWidget {
  const _PlateBlock({required this.weight, required this.gold});

  final double weight;
  final Color gold;

  @override
  Widget build(BuildContext context) {
    final look = _plateLook(weight, gold);
    return Container(
      width: look.width,
      height: look.height,
      margin: const EdgeInsets.symmetric(horizontal: 1.5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: look.fill,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: look.border, width: look.borderWidth),
      ),
      child: Text(
        formatRackLb(weight),
        style: TextStyle(
          color: look.fg,
          fontSize: look.fontSize,
          fontWeight: FontWeight.w800,
          height: 1,
        ),
      ),
    );
  }
}

class _PlateLook {
  const _PlateLook({
    required this.height,
    required this.width,
    required this.fill,
    required this.border,
    required this.borderWidth,
    required this.fg,
    required this.fontSize,
  });

  final double height;
  final double width;
  final Color fill;
  final Color border;
  final double borderWidth;
  final Color fg;
  final double fontSize;
}

_PlateLook _plateLook(double weight, Color gold) {
  if (weight == 45) {
    return const _PlateLook(
      height: 92,
      width: 22,
      fill: Colors.white,
      border: Colors.white,
      borderWidth: 1,
      fg: Colors.black,
      fontSize: 11,
    );
  }
  if (weight == 25) {
    return _PlateLook(
      height: 76,
      width: 18,
      fill: const Color(0xFF1C1C1E),
      border: gold.withValues(alpha: 0.7),
      borderWidth: 1.2,
      fg: AppColors.txt,
      fontSize: 10,
    );
  }
  if (weight == 10) {
    return _PlateLook(
      height: 60,
      width: 15,
      fill: const Color(0xFF141416),
      border: AppColors.txt.withValues(alpha: 0.55),
      borderWidth: 1,
      fg: AppColors.txt,
      fontSize: 9,
    );
  }
  if (weight == 5) {
    return _PlateLook(
      height: 48,
      width: 13,
      fill: const Color(0xFF121214),
      border: gold.withValues(alpha: 0.45),
      borderWidth: 1,
      fg: AppColors.txt,
      fontSize: 8,
    );
  }
  return _PlateLook(
    height: 38,
    width: 12,
    fill: const Color(0xFF101012),
    border: AppColors.txt.withValues(alpha: 0.4),
    borderWidth: 1,
    fg: AppColors.txt,
    fontSize: 7.5,
  );
}

class _BellModeToggle extends StatelessWidget {
  const _BellModeToggle({
    required this.single,
    required this.onPair,
    required this.onSingle,
  });

  final bool single;
  final VoidCallback onPair;
  final VoidCallback onSingle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        key: const Key("load-breakdown-bell-toggle"),
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AppColors.bg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _BellModeChip(
              key: const Key("load-breakdown-bell-pair"),
              label: "Pair",
              selected: !single,
              onTap: onPair,
            ),
            _BellModeChip(
              key: const Key("load-breakdown-bell-single"),
              label: "Single",
              selected: single,
              onTap: onSingle,
            ),
          ],
        ),
      ),
    );
  }
}

class _BellModeChip extends StatelessWidget {
  const _BellModeChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TactilePress.button(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: motionLuxury,
          curve: motionLuxuryCurve,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? AppColors.txt.withValues(alpha: 0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? AppColors.txt.withValues(alpha: 0.35) : Colors.transparent,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? AppColors.txt : AppColors.mute,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _DumbbellDiagram extends StatelessWidget {
  const _DumbbellDiagram({super.key, required this.perHandLb, required this.gold});

  final double? perHandLb;
  final Color gold;

  @override
  Widget build(BuildContext context) {
    if (perHandLb == null) {
      return _EmptyDiagramMessage(text: "Enter a weight first.", gold: gold);
    }
    final scale = _dumbbellScale(perHandLb!);
    final label = formatRackLb(perHandLb!);
    return SizedBox(
      key: const Key("dumbbell-diagram"),
      height: 118,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _DumbbellBell(label: label, hand: "Left", scale: scale, gold: gold),
            const SizedBox(width: 28),
            _DumbbellBell(label: label, hand: "Right", scale: scale, gold: gold),
          ],
        ),
      ),
    );
  }
}

class _SingleDumbbellDiagram extends StatelessWidget {
  const _SingleDumbbellDiagram({super.key, required this.bellLb, required this.gold});

  final double? bellLb;
  final Color gold;

  @override
  Widget build(BuildContext context) {
    if (bellLb == null) {
      return _EmptyDiagramMessage(text: "Enter a weight first.", gold: gold);
    }
    final scale = _dumbbellScale(bellLb!) * 1.08;
    final label = formatRackLb(bellLb!);
    return SizedBox(
      key: const Key("single-dumbbell-diagram"),
      height: 118,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: _DumbbellBell(
          label: label,
          hand: "Single",
          caption: "",
          scale: scale,
          gold: gold,
        ),
      ),
    );
  }
}

double _dumbbellScale(double perHandLb) {
  if (perHandLb < 5) return 0.82;
  if (perHandLb <= 20) return 0.88;
  if (perHandLb <= 50) return 0.96;
  if (perHandLb <= 100) return 1.04;
  return 1.12;
}

class _DumbbellBell extends StatelessWidget {
  const _DumbbellBell({
    required this.label,
    required this.hand,
    required this.scale,
    required this.gold,
    this.caption,
  });

  final String label;
  final String hand;
  final String? caption;
  final double scale;
  final Color gold;

  @override
  Widget build(BuildContext context) {
    final headH = 54.0 * scale;
    final headW = 16.0 * scale;
    final innerH = 40.0 * scale;
    final handleW = 46.0 * scale;
    final foot = caption ?? hand;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _BellHead(width: headW, height: headH, gold: gold),
            _BellHead(width: headW * 0.78, height: innerH, gold: gold),
            Container(
              width: handleW,
              height: 12 * scale,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: gold.withValues(alpha: 0.45)),
              ),
              child: Text(
                label,
                key: Key("dumbbell-label-$hand"),
                style: TextStyle(
                  color: AppColors.txt,
                  fontSize: 11 * scale.clamp(0.9, 1.15),
                  fontWeight: FontWeight.w800,
                  height: 1,
                ),
              ),
            ),
            _BellHead(width: headW * 0.78, height: innerH, gold: gold),
            _BellHead(width: headW, height: headH, gold: gold),
          ],
        ),
        if (foot.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            foot,
            style: TextStyle(color: AppColors.mute, fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ],
    );
  }
}

class _BellHead extends StatelessWidget {
  const _BellHead({required this.width, required this.height, required this.gold});

  final double width;
  final double height;
  final Color gold;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      margin: const EdgeInsets.symmetric(horizontal: 1.5),
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: gold.withValues(alpha: 0.4)),
      ),
    );
  }
}

class _EmptyDiagramMessage extends StatelessWidget {
  const _EmptyDiagramMessage({required this.text, required this.gold});

  final String text;
  final Color gold;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(color: gold, fontSize: 13, fontWeight: FontWeight.w600),
      ),
    );
  }
}
