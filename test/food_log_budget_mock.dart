import "dart:math" as math;

import "package:flutter/material.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/widgets/widgets.dart";

/// Design studies for the coach food log day summary. Not used by the app.
///
/// Fat targets are whole grams. A 30% fat split of 2,200 kcal is 73.33 g;
/// every option here shows 73 g.
enum FoodLogBudgetOption { mirror, rings, status }

class _Budget {
  const _Budget({
    required this.label,
    required this.logged,
    required this.target,
    required this.calories,
  });

  final String label;
  final int logged;
  final int target;
  final bool calories;

  bool get over => logged > target;
  bool get onTarget => logged == target;
  int get delta => (logged - target).abs();
  double get ratio => target <= 0 ? 0 : logged / target;
  int get percent => (ratio * 100).round();

  double get ringProgress => ratio.clamp(0.0, 1.0);
  double get ringOver =>
      over ? ((logged - target) / target).clamp(0.0, 1.0) : 0;

  String get centerNumber {
    if (onTarget) return "$logged";
    return "$delta";
  }

  String get centerCaption => over ? "over" : "left";

  /// "1,940 / 2,200" or "142 / 165 g".
  String get ratioLine {
    if (calories) return "${_commas(logged)} / ${_commas(target)}";
    return "$logged / $target g";
  }

  /// "260 left", "23 g left", "40 g over", or "on target".
  String get statusLine {
    if (onTarget) return "on target";
    final amount = calories ? "$delta" : "$delta g";
    return over ? "$amount over" : "$amount left";
  }

  /// Client macro line, whole grams, no space before g: "142 / 165g".
  String get clientLine {
    if (calories) return "${_commas(logged)} / ${_commas(target)}";
    return "$logged / ${target}g";
  }

  String get chip {
    if (onTarget) return "$percent% · on target";
    final amount = calories ? "$delta" : "$delta g";
    final tail = over ? "$amount over" : "$amount left";
    return "$percent% · $tail";
  }
}

const _calories = _Budget(
  label: "Calories",
  logged: 1940,
  target: 2200,
  calories: true,
);
const _protein = _Budget(
  label: "Protein",
  logged: 142,
  target: 165,
  calories: false,
);
const _carbs = _Budget(
  label: "Carbs",
  logged: 260,
  target: 220,
  calories: false,
);
const _fat = _Budget(label: "Fat", logged: 73, target: 73, calories: false);
const _budgets = [_calories, _protein, _carbs, _fat];
const _macros = [_protein, _carbs, _fat];

const _daySummary = "1,940 of 2,200 kcal · 260 left";

class FoodLogBudgetPreview extends StatelessWidget {
  const FoodLogBudgetPreview({super.key, required this.option});

  final FoodLogBudgetOption option;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
      children: [
        const _DayHeader(),
        const SizedBox(height: 8),
        switch (option) {
          FoodLogBudgetOption.mirror => const _MirrorCard(),
          FoodLogBudgetOption.rings => const _RingsCard(),
          FoodLogBudgetOption.status => const _StatusCard(),
        },
        const SizedBox(height: 12),
        const _Meals(),
      ],
    );
  }
}

/// The three ways a passed budget is drawn, larger than on the phone page.
class FoodLogOverCloseup extends StatelessWidget {
  const FoodLogOverCloseup({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 24),
      children: [
        Text(
          "Over budget",
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: AppColors.txt,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          "Carbs · 260 g logged · 220 g target · 40 g over",
          style: TextStyle(fontSize: 13, color: AppColors.mute, height: 1.35),
        ),
        const SizedBox(height: 18),
        const SectionLabel("Option A · mirror"),
        const AppCard(child: _MacroBar(budget: _carbs, thickness: 8)),
        const SectionLabel("Option B · rings"),
        AppCard(
          child: Column(
            children: [
              const _BudgetRing(
                budget: _carbs,
                box: 148,
                stroke: 8,
                inset: 14,
                numberSize: 28,
              ),
              const SizedBox(height: 8),
              Text(
                "${_carbs.ratioLine} · ${_carbs.statusLine}",
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.statusYellow,
                ),
              ),
            ],
          ),
        ),
        const SectionLabel("Option C · status"),
        const AppCard(child: _StatusRow(budget: _carbs, thickness: 8)),
      ],
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          onPressed: () {},
          icon: Icon(Icons.chevron_left, color: AppColors.txt),
        ),
        Expanded(
          child: Text(
            "Mon Dec 14",
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.txt),
          ),
        ),
        IconButton(
          onPressed: () {},
          icon: Icon(Icons.chevron_right, color: AppColors.txt),
        ),
      ],
    );
  }
}

class _MirrorCard extends StatelessWidget {
  const _MirrorCard();

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        children: [
          const _BudgetRing(
            budget: _calories,
            box: 168,
            stroke: 8,
            inset: 16,
            numberSize: 32,
            captionSize: 13,
          ),
          const SizedBox(height: 8),
          Text(
            "Eaten 1,940 of 2,200 kcal",
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: AppColors.mute),
          ),
          const SizedBox(height: 14),
          const _MacroBar(budget: _protein),
          const _MacroBar(budget: _carbs),
          const _MacroBar(budget: _fat),
        ],
      ),
    );
  }
}

class _RingsCard extends StatelessWidget {
  const _RingsCard();

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final budget in _budgets)
            Expanded(child: _RingColumn(budget: budget)),
        ],
      ),
    );
  }
}

class _RingColumn extends StatelessWidget {
  const _RingColumn({required this.budget});

  final _Budget budget;

  @override
  Widget build(BuildContext context) {
    final statusColor = budget.over ? AppColors.statusYellow : AppColors.txt;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Column(
        children: [
          Text(
            budget.label,
            maxLines: 1,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: AppColors.mute,
            ),
          ),
          const SizedBox(height: 6),
          _BudgetRing(
            budget: budget,
            box: 64,
            stroke: 5,
            inset: 8,
            numberSize: 15,
            captionSize: 9,
            hideOnTargetCaption: true,
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              budget.ratioLine,
              maxLines: 1,
              style: TextStyle(
                fontSize: 10,
                color: AppColors.mute,
                height: 1.2,
              ),
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              budget.statusLine,
              maxLines: 1,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: statusColor,
                height: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard();

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _daySummary,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.txt,
            ),
          ),
          const SizedBox(height: 8),
          const BudgetMeter(ratio: 1940 / 2200, thickness: 6),
          const SizedBox(height: 14),
          for (final budget in _macros) ...[
            _StatusRow(budget: budget),
            if (budget != _fat) const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.budget, this.thickness = 6});

  final _Budget budget;
  final double thickness;

  @override
  Widget build(BuildContext context) {
    final over = budget.over;
    final onTarget = budget.onTarget;
    final chipColor = over ? AppColors.statusYellow : AppColors.txt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                budget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.txt,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: over
                    ? AppColors.statusYellow.withValues(alpha: 0.14)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: over
                      ? AppColors.statusYellow
                      : (onTarget ? AppColors.txt : AppColors.line),
                ),
              ),
              child: Text(
                budget.chip,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: chipColor,
                  height: 1.1,
                ),
              ),
            ),
            const SizedBox(width: BudgetMeter.lane),
          ],
        ),
        const SizedBox(height: 6),
        BudgetMeter(ratio: budget.ratio, thickness: thickness),
      ],
    );
  }
}

class _MacroBar extends StatelessWidget {
  const _MacroBar({required this.budget, this.thickness = 3});

  final _Budget budget;
  final double thickness;

  @override
  Widget build(BuildContext context) {
    final color = budget.over
        ? AppColors.statusYellow
        : (budget.onTarget ? AppColors.txt : AppColors.mute);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  budget.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.txt,
                  ),
                ),
              ),
              Text(
                budget.clientLine,
                style: TextStyle(fontSize: 12, color: color),
              ),
              const SizedBox(width: BudgetMeter.lane),
            ],
          ),
          const SizedBox(height: 4),
          BudgetMeter(ratio: budget.ratio, thickness: thickness),
        ],
      ),
    );
  }
}

/// Horizontal budget. The track ends at the target. A tick marks that end.
/// Anything over the target continues in gold past the tick.
class BudgetMeter extends StatelessWidget {
  const BudgetMeter({super.key, required this.ratio, this.thickness = 3});

  final double ratio;
  final double thickness;

  /// Room past the target tick. Gold fills part of it when the log is over.
  static const lane = 22.0;

  @override
  Widget build(BuildContext context) {
    final over = ratio > 1.001;
    final onTarget = !over && ratio >= 0.999;
    final tick = over
        ? AppColors.statusYellow
        : (onTarget ? AppColors.txt : AppColors.mute);
    final barHeight = thickness + 8;
    final span = over ? ((ratio - 1).clamp(0.0, 0.5) / 0.5) : 0.0;
    // Left gap of 3, then the gold run. The run stays inside [lane].
    final overPx = over ? 12 + span * (lane - 4 - 12) : 0.0;
    return SizedBox(
      height: barHeight,
      child: Row(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final fill = width * ratio.clamp(0.0, 1.0);
                return Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        width: width,
                        height: thickness,
                        decoration: BoxDecoration(
                          color: AppColors.line,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        width: fill,
                        height: thickness,
                        decoration: BoxDecoration(
                          color: AppColors.txt,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 0,
                      top: 0,
                      child: Container(
                        width: 2,
                        height: barHeight,
                        color: tick,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          SizedBox(
            width: lane,
            child: over
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 3),
                      child: Container(
                        width: overPx,
                        height: thickness,
                        decoration: BoxDecoration(
                          color: AppColors.statusYellow,
                          borderRadius: const BorderRadius.horizontal(
                            right: Radius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _BudgetRing extends StatelessWidget {
  const _BudgetRing({
    required this.budget,
    required this.box,
    required this.stroke,
    required this.inset,
    required this.numberSize,
    this.captionSize = 11,
    this.hideOnTargetCaption = false,
  });

  final _Budget budget;
  final double box;
  final double stroke;
  final double inset;
  final double numberSize;
  final double captionSize;
  final bool hideOnTargetCaption;

  @override
  Widget build(BuildContext context) {
    final over = budget.over;
    final numberColor = over ? AppColors.statusYellow : AppColors.txt;
    final caption = budget.onTarget
        ? (hideOnTargetCaption ? "" : "on target")
        : budget.centerCaption;
    return SizedBox(
      width: box,
      height: box,
      child: CustomPaint(
        painter: _RingPainter(
          progress: budget.ringProgress,
          over: budget.ringOver,
          stroke: stroke,
          inset: inset,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              budget.centerNumber,
              style: TextStyle(
                fontSize: numberSize,
                fontWeight: FontWeight.w800,
                color: numberColor,
                height: 1,
              ),
            ),
            if (caption.isNotEmpty)
              Text(
                caption,
                style: TextStyle(
                  fontSize: captionSize,
                  color: over ? AppColors.statusYellow : AppColors.mute,
                  height: 1.1,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.over,
    required this.stroke,
    required this.inset,
  });

  final double progress;
  final double over;
  final double stroke;
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - inset;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = AppColors.line
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    final rect = Rect.fromCircle(center: center, radius: radius);
    const start = -math.pi / 2;
    if (progress > 0) {
      final sweep = math.pi * 2 * progress.clamp(0.0, 1.0);
      canvas.drawArc(
        rect,
        start,
        sweep,
        false,
        Paint()
          ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke + 4
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
      canvas.drawArc(
        rect,
        start,
        sweep,
        false,
        Paint()
          ..color = const Color(0xFFFFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round,
      );
    }
    if (over > 0) {
      canvas.drawArc(
        rect,
        start,
        math.pi * 2 * over.clamp(0.0, 1.0),
        false,
        Paint()
          ..color = AppColors.statusYellow
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress ||
      old.over != over ||
      old.stroke != stroke ||
      old.inset != inset;
}

class _Meal {
  const _Meal({
    required this.slot,
    required this.name,
    required this.detail,
    this.lines = const [],
    this.open = false,
  });

  final String slot;
  final String name;
  final String detail;
  final List<(String, String)> lines;
  final bool open;
}

const _meals = [
  _Meal(
    slot: "Breakfast",
    name: "Greek yogurt bowl",
    detail: "1 meal · 420 kcal · P 32g · C 48g · F 12g · 7:42 AM",
    open: true,
    lines: [
      ("Greek yogurt", "8 oz · 165 kcal · P 26g · C 6g · F 4g"),
      ("Granola", "1 oz · 125 kcal · P 4g · C 16g · F 5g"),
      ("Blueberries", "4 oz · 50 kcal · P 1g · C 12g · F 0g"),
      ("Honey", "1 tbsp · 50 kcal · P 0g · C 13g · F 0g"),
      ("Walnuts", "0.25 oz · 30 kcal · P 1g · C 1g · F 3g"),
    ],
  ),
  _Meal(
    slot: "Lunch",
    name: "Chicken rice bowl",
    detail: "1 meal · 610 kcal · P 48g · C 70g · F 22g · 12:18 PM",
    lines: [("Chicken", "6 oz")],
  ),
  _Meal(
    slot: "Dinner",
    name: "Salmon and potatoes",
    detail: "1 meal · 640 kcal · P 45g · C 72g · F 24g · 6:35 PM",
    lines: [("Salmon", "6 oz")],
  ),
  _Meal(
    slot: "Snacks",
    name: "Banana and rice cakes",
    detail: "1 meal · 270 kcal · P 17g · C 70g · F 15g · 3:10 PM",
    lines: [("Banana", "1 quantity")],
  ),
];

class _Meals extends StatelessWidget {
  const _Meals();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final meal in _meals)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    meal.slot,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppColors.txt,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                meal.name,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.txt,
                                ),
                              ),
                            ),
                            Icon(
                              meal.open ? Icons.expand_less : Icons.expand_more,
                              size: 18,
                              color: AppColors.gold,
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          meal.detail,
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.mute,
                            height: 1.35,
                          ),
                        ),
                        if (meal.open)
                          for (final line in meal.lines)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    line.$1,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.txt,
                                    ),
                                  ),
                                  Text(
                                    line.$2,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppColors.mute,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

String _commas(int n) {
  final raw = n.abs().toString();
  final out = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    if (i > 0 && (raw.length - i) % 3 == 0) out.write(",");
    out.write(raw[i]);
  }
  return n < 0 ? "-$out" : out.toString();
}
