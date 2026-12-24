import "dart:convert";
import "dart:math" as math;

import "package:flutter/foundation.dart" show kIsWeb;
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../../core/platform/web_fallback.dart";
import "../../../core/nutrition/food_log_view.dart";
import "../../../core/nutrition/ingredient_log.dart";
import "../../../core/nutrition/open_food_facts.dart";
import "../../../core/nutrition/plate_weight.dart";
import "plate_photo_sheet.dart";
import "../../../core/nutrition/quick_add_macros.dart";
import "add_ingredient_form.dart";
import "barcode_scan_screen.dart";
import "capture_mode_sheet.dart";
import "meal_fold.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/food_catalog.dart";
import "../../../core/utils/meal_resize.dart";
import "../../../core/utils/nutrition_helpers.dart";
import "../../../core/utils/photo_picker_utils.dart";
import "../../../core/widgets/swipe_to_delete.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/client_record.dart";
import "../../../data/models/food_log.dart";
import "../../../data/models/nutrition_plan.dart";
import "../../../data/models/meal_def.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/trainer_providers.dart";
import "restaurant_sheet.dart";
import "../../../core/utils/ai_visibility.dart";

/// Which piece of the food log to draw. The nutrition page places each
/// piece on its own so the client can move or hide it. [FoodLogPart.all]
/// is the three pieces together, in today's order.
enum FoodLogPart { all, dial, macros, meals }

/// The client's own food log for one day: the ring and the meal rows.
/// Nothing here changes a meal a coach or the owner uploaded.
///
/// The date and the training/rest choice belong to the nutrition page, so
/// this section does not draw its own arrows or a second day toggle.
class FoodLogSection extends ConsumerStatefulWidget {
  const FoodLogSection({
    super.key,
    required this.day,
    required this.dayType,
    this.part = FoodLogPart.all,
    this.compact = false,
    this.estimateIngredient,
  });

  final DateTime day;

  /// "training" or "rest", shared with the targets above.
  final String dayType;

  final FoodLogPart part;

  /// Half of a shared row. The dial and the bars get smaller so they still read.
  final bool compact;

  /// Quick Add calls this for a name, amount, and unit. Empty uses the server.
  final Future<Map<String, dynamic>> Function(String name, double quantity, String unit)? estimateIngredient;

  @override
  ConsumerState<FoodLogSection> createState() => _FoodLogSectionState();
}

class _FoodLogSectionState extends ConsumerState<FoodLogSection> {
  String get _date => foodLogDate(widget.day);
  String get _dayType => widget.dayType;

  /// Caps for a restaurant search on this row. Snacks and smoothies share
  /// one allotment, then that number is tightened to what is left today
  /// on the training or rest targets this page is showing.
  RestaurantRequest _restaurantRequest(String slot) {
    final record = ref.read(clientRecordProvider);
    return restaurantRequestForPlan(
      plan: record.nutrition,
      dayType: _dayType,
      slot: slot,
      logged: record.foodLog.totalsFor(_date),
      combineSnacksAndSmoothies: true,
    );
  }

  int get _dailyCalories {
    final n = ref.read(clientRecordProvider).nutrition;
    if (n == null) return 0;
    final targets = _dayType == "training" ? n.trainingTargets : n.restTargets;
    return int.tryParse(targets.calories ?? "") ?? 0;
  }

  Future<void> _save(FoodLog next) async {
    final id = ref.read(clientInfoProvider).id;
    ref
        .read(clientRecordProvider.notifier)
        .update((r) => r.copyWith(foodLog: next));
    try {
      await SupabaseService.updateClientFoodLog(id, next);
      try {
        final fresh = await SupabaseService.loadMeritBadgesFor(id);
        ref.read(earnedBadgesProvider.notifier).replaceForClient(id, fresh);
      } catch (_) {}
    } catch (e) {
      if (!mounted) return;
      final text = e.toString().replaceFirst("Exception: ", "");
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            clientSafeText(text, fallback: "Couldn't save that. Try again."),
          ),
        ),
      );
    }
  }

  Future<void> _removeLogged(String slot, String id) async {
    final log = ref.read(clientRecordProvider).foodLog;
    final inSlot = log.lines(_date, slot).indexWhere((line) => line.id == id);
    final key = inSlot >= 0 ? slot : "smoothies";
    final lines = log.lines(_date, key);
    final index = lines.indexWhere((line) => line.id == id);
    if (index < 0) return;
    final item = lines[index];
    await _save(log.remove(_date, key, id));
    if (!mounted) return;
    showDeleteUndo(
      context,
      label: item.name,
      onUndo: () {
        final current = ref.read(clientRecordProvider).foodLog;
        _save(current.insertAt(_date, key, index, item));
      },
    );
  }

  Future<void> _add(String slot, LoggedSelection picked) async {
    var log = ref.read(clientRecordProvider).foodLog.add(_date, slot, picked.item);
    for (final line in picked.remember) {
      log = log.rememberIngredient(line);
    }
    if (picked.remember.isEmpty && isCustomIngredientLog(picked.item)) {
      log = log.rememberIngredient(picked.item);
    }
    if (picked.meal != null) log = log.rememberMeal(picked.meal!);
    await _save(log);
  }

  /// Calories allotted to a meal row. Snacks and smoothies share one row, so
  /// that row's budget is the two allotments added together. The reference
  /// budget card still shows the snacks box on its own.
  int? _slotCalories(NutritionPlan? n, String slot) {
    if (n == null) return null;
    final budgets = _dayType == "training"
        ? n.mealBudgets.training
        : n.mealBudgets.rest;
    return allotmentCalories(budgets, slot, combineSnacksAndSmoothies: true);
  }

  @override
  Widget build(BuildContext context) {
    final record = ref.watch(clientRecordProvider);
    final showCalories = record.nutritionDisplay.showCalories;
    final showMacros = record.nutritionDisplay.showMacros;
    final part = widget.part;

    // One card when the pieces are still shown together. On the nutrition
    // page each piece is its own block, so each one carries its own card.
    if (part == FoodLogPart.all) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showCalories || showMacros)
            AppCard(
              child: Column(
                children: [
                  if (showCalories) _dial(record),
                  if (showCalories && showMacros) const SizedBox(height: 14),
                  if (showMacros) _macroBars(record),
                ],
              ),
            ),
          _mealRows(record, compact: widget.compact),
        ],
      );
    }

    if (part == FoodLogPart.dial) {
      return AppCard(margin: EdgeInsets.zero, child: _dial(record));
    }
    if (part == FoodLogPart.macros) {
      return AppCard(margin: EdgeInsets.zero, child: _macroBars(record));
    }
    return _mealRows(record, compact: widget.compact);
  }

  Widget _dial(ClientRecord record) {
    final totals = record.foodLog.totalsFor(_date);
    return _CalorieRing(
      consumed: totals.calories,
      target: _dailyCalories,
      selectionKey: "$_date|$_dayType",
      compact: widget.compact,
    );
  }

  Widget _macroBars(ClientRecord record) {
    final totals = record.foodLog.totalsFor(_date);
    final macros = _macroTargets();
    return Column(
      children: [
        _MacroBar(label: "Protein", grams: totals.protein, target: macros.$1, compact: widget.compact),
        _MacroBar(label: "Carbs", grams: totals.carbs, target: macros.$2, compact: widget.compact),
        _MacroBar(label: "Fat", grams: totals.fats, target: macros.$3, compact: widget.compact),
        _MacroBar(label: "Fiber", grams: record.foodLog.fiberFor(_date), target: null, compact: widget.compact),
      ],
    );
  }

  Widget _mealRows(ClientRecord record, {required bool compact}) {
    final log = record.foodLog;
    final userId = ref.read(clientInfoProvider).id;
    // The old Hide calories switch is gone. Numbers in a meal row stay
    // visible; the client hides the whole meal log instead.
    const showCalories = true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final slot in const [
          ("breakfast", "Breakfast", "Breakfast"),
          ("lunch", "Lunch", "Lunch"),
          ("dinner", "Dinner", "Dinner"),
          // The row combines both slots. The sheet still opens as Snacks,
          // which is the slot the log writes to.
          ("snacks", "Snacks & Smoothies", "Snacks"),
        ])
          compact
              ? _CompactMealSlot(
                  userId: userId,
                  slot: slot.$1,
                  label: slot.$2,
                  lines: [
                    ...log.lines(_date, slot.$1),
                    if (slot.$1 == "snacks") ...log.lines(_date, "smoothies"),
                  ],
                  calories:
                      log.totalsForSlot(_date, slot.$1).calories +
                      (slot.$1 == "snacks" ? log.totalsForSlot(_date, "smoothies").calories : 0),
                  budget: _slotCalories(record.nutrition, slot.$1),
                  onAdd: () => _openAdd(slot.$1, slot.$3),
                  onRemove: (id) => _removeLogged(slot.$1, id),
                )
              : _MealRow(
                  userId: userId,
                  slot: slot.$1,
                  label: slot.$2,
                  lines: [
                    ...log.lines(_date, slot.$1),
                    if (slot.$1 == "snacks") ...log.lines(_date, "smoothies"),
                  ],
                  calories:
                      log.totalsForSlot(_date, slot.$1).calories +
                      (slot.$1 == "snacks" ? log.totalsForSlot(_date, "smoothies").calories : 0),
                  budget: _slotCalories(record.nutrition, slot.$1),
                  showCalories: showCalories,
                  onAdd: () => _openAdd(slot.$1, slot.$3),
                  onRemove: (id) => _removeLogged(slot.$1, id),
                ),
      ],
    );
  }

  (double?, double?, double?) _macroTargets() {
    final n = ref.read(clientRecordProvider).nutrition;
    if (n == null) return (null, null, null);
    final targets = _dayType == "training" ? n.trainingTargets : n.restTargets;
    final calories = int.tryParse(targets.calories ?? "") ?? 0;
    if (calories <= 0) return (null, null, null);
    double? grams(String? pct, double per) {
      final p = double.tryParse((pct ?? "").trim());
      if (p == null || p <= 0) return null;
      return calories * (p / 100) / per;
    }

    return (
      grams(targets.protein, 4),
      grams(targets.carbs, 4),
      grams(targets.fats, 9),
    );
  }

  Future<void> _openAdd(String slot, String label) async {
    final record = ref.read(clientRecordProvider);
    final n = record.nutrition;
    final saved = <NutritionMeal>[
      if (n != null) ..._uploaded(n, slot),
      ...record.myMeals[slot] ?? const <NutritionMeal>[],
      if (slot == "snacks") ...[
        if (n != null) ...n.smoothies,
        ...record.myMeals["smoothies"] ?? const <NutritionMeal>[],
      ],
    ];
    final item = await showFluidSheet<LoggedSelection>(
      context: context,
      background: AppColors.card,
      builder: (ctx) => AddFoodSheet(
        mealLabel: label,
        mealSlot: slot == "smoothies" ? "snacks" : slot,
        recents: record.foodLog.recents,
        myFoods: record.foodLog.myFoods,
        myMeals: record.foodLog.myMeals,
        savedMeals: saved,
        estimateIngredient: widget.estimateIngredient,
        onSnap: () => _snap(ctx),
        onRestaurant: () {
          final request = _restaurantRequest(slot);
          final home = ref.read(clientInfoProvider);
          return showRestaurantSheet(
            ctx,
            slot: slot,
            label: slot == "snacks" ? "Snacks & Smoothies" : label,
            budget: request.budget,
            proteinTarget: request.proteinTarget,
            nothingLeft: request.nothingLeft,
            nothingLeftMessage: restaurantRoomMessage(widget.day),
            homeLat: home.homeLat,
            homeLng: home.homeLng,
          );
        },
      ),
    );
    if (item != null) await _add(slot, item);
  }

  List<NutritionMeal> _uploaded(NutritionPlan n, String slot) => switch (slot) {
    "breakfast" => n.breakfast,
    "lunch" => n.lunch,
    "dinner" => n.dinner,
    "snacks" => n.snacks,
    _ => n.smoothies,
  };

  Future<FoodLogItem?> _snap(BuildContext context) async {
    final source = await showFluidSheet<bool>(
      context: context,
      background: AppColors.card,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text("Take a pic"),
              onTap: () => Navigator.pop(ctx, true),
            ),
            ListTile(
              title: const Text("Choose a photo"),
              onTap: () => Navigator.pop(ctx, false),
            ),
          ],
        ),
      ),
    );
    if (source == null || !context.mounted) return null;
    if (source && kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(kAvailableInMobileApp)));
      return null;
    }
    final bytes = await pickPlatePhotoBytes(camera: source);
    if (bytes == null || !context.mounted) return null;
    final submission = await showFluidSheet<PlatePhotoSubmission>(
      context: context,
      background: AppColors.card,
      builder: (ctx) => PlatePhotoSheet(bytes: bytes),
    );
    if (submission == null || !context.mounted) return null;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) =>
          const Center(child: CircularProgressIndicator(strokeWidth: 2)),
    );
    Map<String, dynamic> res;
    try {
      res = await SupabaseService.estimatePlate(
        base64Encode(bytes),
        totalGrams: submission.grams,
        note: submission.note,
      );
    } catch (e) {
      if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_plain(e))));
      }
      return null;
    }
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    if (res["ok"] != true) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_plain(res["error"] ?? "Couldn't make an estimate.")),
          ),
        );
      }
      return null;
    }
    if (!context.mounted) return null;
    final plate = settlePlateEstimate(res, targetGrams: submission.grams);
    return showFluidSheet<FoodLogItem>(
      context: context,
      background: AppColors.card,
      builder: (ctx) => PlateEstimateConfirm(
        plate: plate,
        weightLabel: submission.amountLabel,
        portionUnit: submission.unit,
        note: submission.note,
      ),
    );
  }

  String _plain(Object e) {
    final text = e.toString().replaceFirst("Exception: ", "");
    return clientSafeText(text, fallback: "Couldn't make an estimate. Try again.");
  }
}

class _RingMetrics {
  const _RingMetrics({
    required this.progress,
    required this.over,
    required this.number,
    required this.isOver,
  });

  final double progress;
  final double over;
  final int number;
  final bool isOver;

  static _RingMetrics of(int consumed, int target) {
    if (target <= 0) {
      return _RingMetrics(
        progress: 0,
        over: 0,
        number: consumed,
        isOver: false,
      );
    }
    if (consumed > target) {
      final extra = consumed - target;
      return _RingMetrics(
        progress: 1,
        over: (extra / target).clamp(0.0, 1.0),
        number: extra,
        isOver: true,
      );
    }
    return _RingMetrics(
      progress: consumed / target,
      over: 0,
      number: target - consumed,
      isOver: false,
    );
  }
}

/// White progress ring. A log change eases the arc and the center number
/// from the previous value. The first paint, and a change of day, jump.
class _CalorieRing extends StatefulWidget {
  const _CalorieRing({
    required this.consumed,
    required this.target,
    required this.selectionKey,
    this.compact = false,
  });

  final int consumed;
  final int target;
  final bool compact;

  /// Date plus training/rest. Changing it snaps the ring instead of animating,
  /// so paging to another day does not play the log animation.
  final String selectionKey;

  @override
  State<_CalorieRing> createState() => _CalorieRingState();
}

class _CalorieRingState extends State<_CalorieRing>
    with TickerProviderStateMixin {
  static const _moveDuration = Duration(milliseconds: 800);
  static const _glowDuration = Duration(milliseconds: 600);

  late final AnimationController _move;
  late final AnimationController _glow;
  double _fromProgress = 0;
  double _toProgress = 0;
  double _fromOver = 0;
  double _toOver = 0;
  int _fromNumber = 0;
  int _toNumber = 0;
  bool _showOver = false;

  @override
  void initState() {
    super.initState();
    _move = AnimationController(vsync: this, duration: _moveDuration);
    _glow = AnimationController(vsync: this, duration: _glowDuration);
    _snap(_RingMetrics.of(widget.consumed, widget.target), listen: false);
    _move.addListener(_tick);
    _glow.addListener(_tick);
  }

  @override
  void didUpdateWidget(_CalorieRing old) {
    super.didUpdateWidget(old);
    final next = _RingMetrics.of(widget.consumed, widget.target);
    final dayChanged = widget.selectionKey != old.selectionKey;
    if (dayChanged) {
      _snap(next);
      return;
    }
    if (widget.consumed == old.consumed && widget.target == old.target) return;
    final skipMotion = MediaQuery.of(context).disableAnimations;
    if (skipMotion) {
      _snap(next);
      if (widget.consumed > old.consumed) HapticFeedback.lightImpact();
      return;
    }
    // Drop the listener before resetting the controller. Setting the value
    // notifies listeners, and a setState from didUpdateWidget is illegal.
    _move.removeListener(_tick);
    _glow.removeListener(_tick);
    _fromProgress = _shown(_fromProgress, _toProgress);
    _fromOver = _shown(_fromOver, _toOver);
    _fromNumber = _shown(_fromNumber.toDouble(), _toNumber.toDouble()).round();
    _toProgress = next.progress;
    _toOver = next.over;
    _toNumber = next.number;
    _showOver = next.isOver;
    _move.value = 0;
    _glow.value = 0;
    _move.addListener(_tick);
    _glow.addListener(_tick);
    _move.forward();
    _glow.forward();
    if (widget.consumed > old.consumed) HapticFeedback.lightImpact();
  }

  void _snap(_RingMetrics next, {bool listen = true}) {
    if (listen) {
      _move.removeListener(_tick);
      _glow.removeListener(_tick);
    }
    _move.stop();
    _glow.stop();
    _fromProgress = _toProgress = next.progress;
    _fromOver = _toOver = next.over;
    _fromNumber = _toNumber = next.number;
    _showOver = next.isOver;
    _move.value = 1;
    _glow.value = 0;
    if (listen) {
      _move.addListener(_tick);
      _glow.addListener(_tick);
    }
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  double get _t => Curves.easeOutCubic.transform(_move.value.clamp(0.0, 1.0));

  double _shown(double from, double to) => from + (to - from) * _t;

  @override
  void dispose() {
    _move.removeListener(_tick);
    _glow.removeListener(_tick);
    _move.dispose();
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final caption = widget.target <= 0
        ? "logged"
        : (_showOver ? "over" : "left");
    final numberColor = _showOver ? AppColors.mute : AppColors.txt;
    final eaten = widget.target > 0
        ? "Eaten ${_commas(widget.consumed)} of ${_commas(widget.target)} kcal"
        : "Eaten ${_commas(widget.consumed)} kcal";
    final box = widget.compact ? 104.0 : 168.0;
    final numberSize = widget.compact ? 20.0 : 32.0;
    return Column(
      children: [
        SizedBox(
          width: box,
          height: box,
          child: CustomPaint(
            painter: _RingPainter(
              progress: _shown(_fromProgress, _toProgress),
              over: _shown(_fromOver, _toOver),
              glow: math.sin(math.pi * _glow.value.clamp(0.0, 1.0)),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                RollingNumber(
                  key: const Key("calorie-ring-center"),
                  value: _toNumber,
                  groupThousands: true,
                  snap: MediaQuery.disableAnimationsOf(context) ||
                      (_fromNumber == _toNumber && _move.value >= 1),
                  style: TextStyle(
                    fontSize: numberSize,
                    fontWeight: FontWeight.w800,
                    color: numberColor,
                  ),
                ),
                Text(
                  caption,
                  style: TextStyle(fontSize: widget.compact ? 11 : 13, color: AppColors.mute),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          eaten,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: widget.compact ? 10 : 12, color: AppColors.mute),
        ),
      ],
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.over,
    required this.glow,
  });

  final double progress;
  final double over;

  /// 0 at rest, 1 at the middle of the one-shot pulse.
  final double glow;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    // Inset enough that the blurred stroke stays inside the box.
    final radius = size.width / 2 - 16;
    final track = Paint()
      ..color = AppColors.line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8;
    canvas.drawCircle(center, radius, track);
    final rect = Rect.fromCircle(center: center, radius: radius);
    const start = -math.pi / 2;
    if (progress > 0) {
      final glowPaint = Paint()
        ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.35 + 0.5 * glow)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 12
        ..strokeCap = StrokeCap.round
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 + 5 * glow);
      final arc = Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        rect,
        start,
        math.pi * 2 * progress.clamp(0.0, 1.0),
        false,
        glowPaint,
      );
      canvas.drawArc(
        rect,
        start,
        math.pi * 2 * progress.clamp(0.0, 1.0),
        false,
        arc,
      );
    }
    if (over > 0) {
      final overPaint = Paint()
        ..color = AppColors.mute
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        rect,
        start,
        math.pi * 2 * over.clamp(0.0, 1.0),
        false,
        overPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.over != over || old.glow != glow;
}

class _MacroBar extends StatelessWidget {
  const _MacroBar({
    required this.label,
    required this.grams,
    required this.target,
    this.compact = false,
  });
  final String label;
  final double grams;
  final double? target;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final fraction = target == null || target! <= 0
        ? (grams > 0 ? 1.0 : 0.0)
        : (grams / target!).clamp(0.0, 1.0);
    final detail = target == null
        ? "${fmtQty(grams)}g"
        : "${fmtQty(grams)} / ${fmtQty(target)}g";
    final size = compact ? 11.0 : 12.0;
    final detailStyle = TextStyle(fontSize: size, color: AppColors.mute);
    return Padding(
      padding: EdgeInsets.only(bottom: compact ? 6 : 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(fontSize: size, fontWeight: FontWeight.w700, color: AppColors.txt),
                ),
              ),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: RollingNumber.formatted(
                    detail,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: detailStyle,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 3,
              backgroundColor: AppColors.line,
              color: AppColors.txt,
            ),
          ),
        ],
      ),
    );
  }
}

class _MealRow extends StatelessWidget {
  const _MealRow({
    required this.userId,
    required this.slot,
    required this.label,
    required this.lines,
    required this.calories,
    required this.budget,
    required this.showCalories,
    required this.onAdd,
    required this.onRemove,
  });
  final String userId;
  final String slot;
  final String label;
  final List<FoodLogItem> lines;
  final int calories;
  final int? budget;
  final bool showCalories;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;

  List<String> get _lines {
    if (lines.isEmpty) {
      return [
        "Nothing logged",
        if (showCalories && budget != null) "$budget kcal budget",
      ];
    }
    if (lines.length == 1) {
      final title = customIngredientTitle(lines.single);
      if (!showCalories) return [title];
      return ["$title · ${lines.single.calories} kcal"];
    }
    final count = "${lines.length} foods";
    if (!showCalories) return [count];
    if (budget != null) return ["$calories of $budget kcal · $count"];
    return ["$calories kcal · $count"];
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: MealFold(
        storageKey: mealFoldStorageKey(userId: userId, surface: "log", slot: slot),
        tapKey: Key("meal-fold-log-$slot"),
        title: label,
        titleStyle: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.txt),
        lines: _lines,
        trailing: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: InkWell(
            key: Key("meal-log-add-$slot"),
            onTap: onAdd,
            customBorder: const CircleBorder(),
            child: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.txt),
              ),
              child: Icon(Icons.add, size: 18, color: AppColors.txt),
            ),
          ),
        ),
        body: lines.isEmpty
            ? const SizedBox.shrink()
            : SmoothListColumn(
                children: [
                  for (final line in lines)
                    SmoothListEntry(
                      id: line.id,
                      child: SwipeToDelete(
                        onDelete: () => onRemove(line.id),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            _loggedLineLabel(line, showCalories: showCalories),
                            style: TextStyle(fontSize: 13, color: AppColors.txt),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

/// One meal slot at half width. The name and the calories used sit on
/// two short lines, with a small + that opens Add food. Tapping the row
/// opens the logged items so each one can still be removed.
class _CompactMealSlot extends StatelessWidget {
  const _CompactMealSlot({
    required this.userId,
    required this.slot,
    required this.label,
    required this.lines,
    required this.calories,
    required this.budget,
    required this.onAdd,
    required this.onRemove,
  });

  final String userId;
  final String slot;
  final String label;
  final List<FoodLogItem> lines;
  final int calories;
  final int? budget;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;

  String get _used {
    if (budget == null) return "$calories kcal";
    return "$calories/$budget";
  }

  List<String> get _lines {
    if (lines.isEmpty) return [_used];
    if (lines.length == 1) {
      return [_used, "${customIngredientTitle(lines.single)} · ${lines.single.calories} kcal"];
    }
    return [_used, "${lines.length} foods"];
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MealFold(
        storageKey: mealFoldStorageKey(userId: userId, surface: "log", slot: slot),
        tapKey: Key("meal-slot-$slot"),
        title: label,
        titleStyle: TextStyle(fontSize: 13, height: 1.15, fontWeight: FontWeight.w800, color: AppColors.txt),
        lines: _lines,
        trailing: InkWell(
          key: Key("meal-add-$slot"),
          onTap: onAdd,
          customBorder: const CircleBorder(),
          child: Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.txt),
            ),
            child: Icon(Icons.add, size: 16, color: AppColors.txt),
          ),
        ),
        body: lines.isEmpty
            ? Text("Nothing logged", style: TextStyle(fontSize: 11, color: AppColors.mute))
            : SmoothListColumn(
                children: [
                  for (final line in lines)
                    SmoothListEntry(
                      id: line.id,
                      child: SwipeToDelete(
                        onDelete: () => onRemove(line.id),
                        child: Padding(
                          key: Key("meal-logged-${line.id}"),
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            customIngredientTitle(line),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, height: 1.2, color: AppColors.txt),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

String _loggedLineLabel(FoodLogItem line, {required bool showCalories}) {
  final title = customIngredientTitle(line);
  final estimated = foodLogEntryIsEstimated(line) ? " · Estimated" : "";
  if (!showCalories) return "$title$estimated";
  return "$title · ${line.calories} kcal$estimated";
}

String _relogId(FoodLogItem line) {
  final stamp = DateTime.now().microsecondsSinceEpoch;
  if (line.unit.trim().toLowerCase() == "plate" || line.id.startsWith("snap-")) return "snap-$stamp";
  if (line.id.startsWith("est-")) return "est-$stamp";
  return "log-$stamp";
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

/// Bottom sheet opened from a meal's + button. Search, quick add, saved
/// meals, a photo, and restaurants all live here instead of on the page.
class AddFoodSheet extends ConsumerStatefulWidget {
  const AddFoodSheet({
    super.key,
    required this.mealLabel,
    required this.mealSlot,
    required this.recents,
    this.myFoods = const [],
    this.myMeals = const [],
    required this.savedMeals,
    required this.onSnap,
    required this.onRestaurant,
    this.estimateMacros,
    this.estimateIngredient,
    this.lookupBarcode,
    this.barcodeCamera,
  });

  final String mealLabel;

  /// breakfast, lunch, dinner, or snacks. This is where the logged line is
  /// saved. Search itself always opens on All.
  final String mealSlot;
  final List<FoodLogItem> recents;
  final List<MyFood> myFoods;
  final List<MyMeal> myMeals;
  final List<NutritionMeal> savedMeals;
  final Future<FoodLogItem?> Function() onSnap;
  final Future<FoodLogItem?> Function() onRestaurant;

  /// Quick add calls this when the food is not on the search list.
  /// Empty means the signed-in estimate on the server.
  final Future<Map<String, dynamic>> Function(String name, int calories)? estimateMacros;

  /// Add ingredient calls this for a name, amount, and unit.
  /// Empty means the signed-in estimate on the server.
  final Future<Map<String, dynamic>> Function(String name, double quantity, String unit)? estimateIngredient;

  /// Barcode scan calls this instead of Open Food Facts. Tests pass a stand-in.
  final Future<BarcodeLookup> Function(String code)? lookupBarcode;

  /// Replaces the camera preview. Tests pass a stand-in.
  final Widget Function(ValueChanged<String> onCode)? barcodeCamera;

  @override
  ConsumerState<AddFoodSheet> createState() => _AddFoodSheetState();
}

class _AddFoodSheetState extends ConsumerState<AddFoodSheet> {
  int _tab = 0;
  final _seen = <int>{};
  var _manualMacros = false;

  static const _tabs = ["Your meals", "Search", "Take a pic", "Restaurant", "Quick add"];
  static const _tipKeys = ["your-meals", "search", "take-a-pic", "restaurant", "quick-add"];
  static const _tips = [
    "Foods you have logged and meals saved on your program. Tap one to add it to this meal.",
    "Search foods and meals. Filter by a diet, or by breakfast, lunch, dinner, or snacks.",
    "Take a picture of your plate. You can correct the estimate, and the log labels it Estimated.",
    "Look up a restaurant and log something from the menu. The numbers are an estimate.",
    "Type a name and the calories. If you leave protein, carbs, or fat blank, those get estimated. Numbers you type stay as you entered them. Use Add ingredient to add each food on your plate, one at a time.",
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tip(0));
  }

  Future<void> _tip(int index) async {
    if (_seen.contains(index)) return;
    final prefs = await SharedPreferences.getInstance();
    final user = ref.read(clientInfoProvider).id;
    final key = "food_tab_tip:${user.isEmpty ? "local" : user}:${_tipKeys[index]}";
    if (prefs.getBool(key) == true) {
      _seen.add(index);
      return;
    }
    if (!mounted || _tab != index) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: Text(_tabs[index], style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800)),
        content: Text(_tips[index], style: TextStyle(color: AppColors.txt, height: 1.4)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text("Dismiss", style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    _seen.add(index);
    await prefs.setBool(key, true);
  }

  void _select(int index) {
    setState(() => _tab = index);
    _tip(index);
  }

  Future<void> _finish(Future<FoodLogItem?> Function() load) async {
    final item = await load();
    if (item != null && mounted) Navigator.pop(context, LoggedSelection.only(item));
  }

  /// Take a pic asks for a photo of the plate or a barcode. Photo is the
  /// camera flow this tab already had. A barcode is looked up, confirmed,
  /// and logged through the same pop this sheet uses for a typed food.
  Future<void> _openCaptureMode() async {
    final mode = await showFluidSheet<CaptureMode>(
      context: context,
      background: AppColors.card,
      builder: (ctx) => const CaptureModeSheet(),
    );
    if (!mounted || mode == null) return;
    if (mode == CaptureMode.photo) {
      await _finish(widget.onSnap);
      return;
    }
    final outcome = await Navigator.of(context).push<BarcodeScanOutcome>(
      MaterialPageRoute(
        builder: (_) => BarcodeScanScreen(
          mealLabel: widget.mealLabel,
          lookup: widget.lookupBarcode ?? lookupOpenFoodFacts,
          camera: widget.barcodeCamera,
        ),
      ),
    );
    if (!mounted || outcome == null) return;
    final item = outcome.item;
    if (item != null) {
      Navigator.pop(context, LoggedSelection.only(item));
      return;
    }
    if (outcome.takePhoto) {
      await _finish(widget.onSnap);
      return;
    }
    if (outcome.enterManually) {
      setState(() {
        _manualMacros = true;
        _tab = 4;
      });
      _tip(4);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.card,
      child: SizedBox(
        height: sheetFillHeight(
          context,
          fraction: MediaQuery.viewInsetsOf(context).bottom > 0 ? 0.88 : 0.78,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
              child: Text("Add to ${widget.mealLabel}", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.txt)),
            ),
            _FoodModeTabs(selected: _tab, onSelected: _select),
            const SizedBox(height: 8),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    switch (_tab) {
      case 1:
        final meals = [...ref.watch(mealCatalogProvider), ...ref.watch(customMealsProvider)];
        return _FoodSearchSheet(meals: meals, myFoods: widget.myFoods);
      case 2:
        return _TakePicTab(onPressed: _openCaptureMode);
      case 3:
        return _TakePicTab(label: "Find a restaurant", onPressed: () => _finish(widget.onRestaurant));
      case 4:
        return _QuickAddSheet(
          estimateMacros: widget.estimateMacros,
          estimateIngredient: widget.estimateIngredient,
          startOnMacros: _manualMacros,
        );
      default:
        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(18),
          children: [
            if (widget.myFoods.isNotEmpty) ...[
              Text("My foods", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.mute)),
              ...widget.myFoods.map((food) => ListTile(
                    key: Key("my-food-${food.name}"),
                    contentPadding: EdgeInsets.zero,
                    title: Text(food.name, style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700)),
                    subtitle: Text("${food.calories.round()} kcal per oz", style: TextStyle(color: AppColors.mute)),
                    onTap: () => Navigator.pop(
                      context,
                      LoggedSelection.only(FoodLogItem(
                        id: "log-${DateTime.now().microsecondsSinceEpoch}",
                        name: food.name,
                        qty: 1,
                        unit: food.unit,
                        calories: food.calories.round(),
                        protein: food.protein,
                        carbs: food.carbs,
                        fats: food.fats,
                        fiber: food.fiber,
                      )),
                    ),
                  )),
              const SizedBox(height: 8),
            ],
            if (widget.myMeals.isNotEmpty) ...[
              Text("My meals", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.mute)),
              ...widget.myMeals.map((meal) => ListTile(
                    key: Key("my-meal-${meal.name}"),
                    contentPadding: EdgeInsets.zero,
                    title: Text(meal.name, style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700)),
                    subtitle: Text("${meal.calories} kcal · ${meal.lines.length} ingredients", style: TextStyle(color: AppColors.mute)),
                    onTap: () => Navigator.pop(
                      context,
                      LoggedSelection.only(foodLogItemFromMeal(meal, idSuffix: "${DateTime.now().microsecondsSinceEpoch}")),
                    ),
                  )),
              const SizedBox(height: 8),
            ],
            Text("Recents", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.mute)),
            if (widget.recents.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 12),
                child: Text("Foods you log will show up here.", style: TextStyle(fontSize: 13, color: AppColors.mute)),
              )
            else
              ...widget.recents.map((line) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(line.name, style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700)),
                    subtitle: Text("${line.calories} kcal", style: TextStyle(color: AppColors.mute)),
                    onTap: () => Navigator.pop(context, LoggedSelection.only(line.copyWith(id: _relogId(line)))),
                  )),
            const SizedBox(height: 8),
            Text("Saved", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.mute)),
            if (widget.savedMeals.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text("Meals from your program show up here.", style: TextStyle(fontSize: 13, color: AppColors.mute)),
              )
            else
              ...widget.savedMeals.map((meal) {
                final macros = effectiveMacros(meal);
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(meal.name, style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700)),
                  subtitle: Text("${macros.calories} kcal", style: TextStyle(color: AppColors.mute)),
                  onTap: () => Navigator.pop(
                    context,
                    LoggedSelection.only(foodLogItemFromPlanMeal(meal, idSuffix: "${DateTime.now().microsecondsSinceEpoch}")),
                  ),
                );
              }),
          ],
        );
    }
  }
}

class _TakePicTab extends StatelessWidget {
  const _TakePicTab({required this.onPressed, this.label = "Take a pic"});
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label == "Take a pic" ? "Photograph the plate. The estimate is labeled Estimated after you log it." : "Search a restaurant and log an estimate.",
            style: TextStyle(fontSize: 13, color: AppColors.mute, height: 1.4),
          ),
          const SizedBox(height: 14),
          OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(foregroundColor: AppColors.txt, side: BorderSide(color: AppColors.txt)),
            child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }
}

class _MiniButton extends StatelessWidget {
  const _MiniButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.txt,
        side: BorderSide(color: AppColors.line),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
    );
  }
}

class _FoodSearchSheet extends StatefulWidget {
  const _FoodSearchSheet({required this.meals, this.myFoods = const []});

  final List<MealDef> meals;
  final List<MyFood> myFoods;

  @override
  State<_FoodSearchSheet> createState() => _FoodSearchSheetState();
}

class _FoodSearchSheetState extends State<_FoodSearchSheet> {
  final _search = TextEditingController();
  FoodItem? _picked;
  final _qty = TextEditingController(text: "1");

  /// All, even when the sheet was opened from Breakfast, Lunch, Dinner,
  /// or Snacks. The chips below still narrow it.
  String _meal = "all";
  String _diet = "";

  static const _meals = [("all", "All"), ("breakfast", "Breakfast"), ("lunch", "Lunch"), ("dinner", "Dinner"), ("snacks", "Snacks")];
  static const _diets = [("", "Any diet"), ("vegetarian", "Vegetarian"), ("vegan", "Vegan"), ("gluten-free", "Gluten-free"), ("dairy-free", "Dairy-free"), ("keto", "Keto")];

  @override
  void dispose() {
    _search.dispose();
    _qty.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hits = searchFoods(_search.text).where((food) => foodMatchesMeal(food, _meal) && foodMatchesDiet(food, _diet)).take(12).toList();
    final myHits = [
      for (final food in widget.myFoods)
        if (foodNameMatchesQuery(food.name, _search.text))
          FoodItem(
            name: food.name,
            unit: "oz",
            calories: food.calories,
            protein: food.protein,
            carbs: food.carbs,
            fats: food.fats,
          ),
    ].where((food) => foodMatchesDiet(food, _diet)).toList();
    final mealHits = widget.meals.where((meal) {
      final q = _search.text.trim().toLowerCase();
      if (q.isNotEmpty && !meal.name.toLowerCase().contains(q)) return false;
      return mealMatchesSlot(meal, _meal) && mealMatchesDiet(meal, _diet);
    }).take(12).toList();
    final qty = double.tryParse(_qty.text.trim()) ?? 0;
    return Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionLabel("Search"),
                SizedBox(
                  height: 34,
                  child: ListView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final meal in _meals)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            key: Key("food-search-meal-${meal.$1}"),
                            label: Text(meal.$2),
                            selected: _meal == meal.$1,
                            onSelected: (_) => setState(() => _meal = meal.$1),
                            selectedColor: AppColors.txt,
                            backgroundColor: AppColors.bg,
                            labelStyle: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _meal == meal.$1 ? AppColors.bg : AppColors.txt),
                            side: BorderSide(color: AppColors.line),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 34,
                  child: ListView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final diet in _diets)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(diet.$2),
                            selected: _diet == diet.$1,
                            onSelected: (_) => setState(() => _diet = diet.$1),
                            selectedColor: AppColors.txt,
                            backgroundColor: AppColors.bg,
                            labelStyle: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _diet == diet.$1 ? AppColors.bg : AppColors.txt),
                            side: BorderSide(color: AppColors.line),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                AppField(kind: FieldKind.search, controller: _search, placeholder: "Food name", onChanged: (_) => setState(() {})),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.zero,
                    children: [
                      if (myHits.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text("My foods", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.mute)),
                        ),
                        ...myHits.map((food) => AppCard(
                              key: Key("my-food-search-${food.name}"),
                              margin: const EdgeInsets.only(bottom: 8),
                              borderColor: _picked == food ? AppColors.gold : null,
                              onTap: () => setState(() => _picked = food),
                              child: Text(
                                "${food.name} · ${fmtQty(food.calories)} kcal per oz",
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            )),
                      ],
                      ...mealHits.map((meal) => AppCard(
                            margin: const EdgeInsets.only(bottom: 8),
                            onTap: () => Navigator.pop(
                              context,
                              LoggedSelection.only(foodLogItemFromCatalogMeal(meal, idSuffix: "${DateTime.now().microsecondsSinceEpoch}")),
                            ),
                            child: Text("${meal.name} · ${meal.calories} kcal", style: const TextStyle(fontWeight: FontWeight.w600)),
                          )),
                      ...hits
                        .map((food) => AppCard(
                              margin: const EdgeInsets.only(bottom: 8),
                              borderColor: _picked == food ? AppColors.gold : null,
                              onTap: () => setState(() => _picked = food),
                              child: Text(
                                "${food.name} · ${fmtQty(food.calories)} kcal per ${food.unit}",
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ))
                        .toList(),
                    ],
                  ),
                ),
                if (_picked != null) ...[
                  Row(
                    children: [
                      SizedBox(
                        width: 80,
                        child: AppField(
                          controller: _qty,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          textInputAction: TextInputAction.go,
                          onChanged: (_) => setState(() {}),
                          onSubmitted: (_) {
                            if (qty <= 0) return;
                            Navigator.pop(
                              context,
                              LoggedSelection.only(FoodLogItem(
                                id: "log-${DateTime.now().microsecondsSinceEpoch}",
                                name: _picked!.name,
                                qty: qty,
                                unit: _picked!.unit,
                                calories: (_picked!.calories * qty).round(),
                                protein: _picked!.protein * qty,
                                carbs: _picked!.carbs * qty,
                                fats: _picked!.fats * qty,
                              )),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(_picked!.unit, style: TextStyle(color: AppColors.mute)),
                      const Spacer(),
                      FluidActionButton(
                        onPressed: qty <= 0
                            ? null
                            : () => Navigator.pop(
                                  context,
                                  LoggedSelection.only(FoodLogItem(
                                    id: "log-${DateTime.now().microsecondsSinceEpoch}",
                                    name: _picked!.name,
                                    qty: qty,
                                    unit: _picked!.unit,
                                    calories: (_picked!.calories * qty).round(),
                                    protein: _picked!.protein * qty,
                                    carbs: _picked!.carbs * qty,
                                    fats: _picked!.fats * qty,
                                  )),
                                ),
                        child: const Text("Log"),
                      ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }
}

/// The five ways to log a food. Labels stay whole. The row uses a slightly
/// smaller font and tighter gaps so every tab fits on a normal phone. On a
/// very narrow phone, or when text is enlarged, the row scrolls and a fade
/// plus arrow shows that another tab is past the edge.
class _FoodModeTabs extends StatefulWidget {
  const _FoodModeTabs({required this.selected, required this.onSelected});

  final int selected;
  final ValueChanged<int> onSelected;

  @override
  State<_FoodModeTabs> createState() => _FoodModeTabsState();
}

class _FoodModeTabsState extends State<_FoodModeTabs> {
  static const _labels = _AddFoodSheetState._tabs;
  static const _baseFont = 12.0;
  static const _minFont = 10.0;
  static const _outer = 8.0;

  final _baseKey = GlobalKey();
  final _minKey = GlobalKey();
  double? _widthAtBase;
  double? _widthAtMin;
  double? _rowHeight;
  TextScaler? _scaler;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _readSize());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scaler = MediaQuery.textScalerOf(context);
    if (_scaler == scaler) return;
    _scaler = scaler;
    _widthAtBase = null;
    _widthAtMin = null;
    _rowHeight = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => _readSize());
  }

  void _readSize() {
    if (!mounted) return;
    final base = _baseKey.currentContext?.findRenderObject() as RenderBox?;
    final minBox = _minKey.currentContext?.findRenderObject() as RenderBox?;
    if (base == null || !base.hasSize || minBox == null || !minBox.hasSize) {
      return;
    }
    final widthAtBase = base.size.width;
    final widthAtMin = minBox.size.width;
    final height = math.max(base.size.height, minBox.size.height);
    if (_widthAtBase != null &&
        (_widthAtBase! - widthAtBase).abs() < 0.5 &&
        _widthAtMin != null &&
        (_widthAtMin! - widthAtMin).abs() < 0.5) {
      return;
    }
    setState(() {
      _widthAtBase = widthAtBase;
      _widthAtMin = widthAtMin;
      _rowHeight = height;
    });
  }

  /// Width of the chip row at [font], from the two measured sizes.
  /// Padding stays put; only the letters change size, and that change is linear.
  double _widthFor(double font) {
    final span = _baseFont - _minFont;
    final t = span == 0 ? 1.0 : (font - _minFont) / span;
    return _widthAtMin! + (_widthAtBase! - _widthAtMin!) * t;
  }

  /// Largest font in [_minFont, _baseFont] whose row fits in [available].
  double _fontFor(double available) {
    if (_widthFor(_baseFont) <= available) return _baseFont;
    if (_widthFor(_minFont) > available) return _minFont;
    var lo = _minFont;
    var hi = _baseFont;
    for (var i = 0; i < 10; i++) {
      final mid = (lo + hi) / 2;
      if (_widthFor(mid) <= available) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  List<Widget> _chips(double fontSize) {
    return [
      for (var i = 0; i < _labels.length; i++)
        Padding(
          // One child per tab, so a selected index lines up with that tab.
          padding: EdgeInsets.only(left: i == 0 ? 0 : 4),
          child: ChoiceChip(
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
            labelPadding: const EdgeInsets.symmetric(horizontal: 4),
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 0),
            label: Text(_labels[i], maxLines: 1, softWrap: false),
            selected: widget.selected == i,
            onSelected: (_) => widget.onSelected(i),
            selectedColor: AppColors.txt,
            backgroundColor: AppColors.bg,
            checkmarkColor: AppColors.bg,
            color: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) return AppColors.txt;
              return AppColors.bg;
            }),
            labelStyle: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              color: widget.selected == i ? AppColors.bg : AppColors.txt,
            ),
            side: BorderSide(
              color: widget.selected == i ? AppColors.txt : AppColors.line,
            ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final measured = _widthAtBase != null && _widthAtMin != null;
        final available = math.max(0.0, constraints.maxWidth - _outer * 2);
        final font = measured ? _fontFor(available) : _baseFont;
        final fits = measured && _widthFor(font) <= available + 0.5;
        final height = math.max(40.0, _rowHeight ?? 40);
        return SizedBox(
          width: constraints.maxWidth,
          height: height,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (!measured) ...[
                Positioned(
                  left: 0,
                  top: 0,
                  child: Offstage(
                    child: Row(
                      key: _baseKey,
                      mainAxisSize: MainAxisSize.min,
                      children: _chips(_baseFont),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  child: Offstage(
                    child: Row(
                      key: _minKey,
                      mainAxisSize: MainAxisSize.min,
                      children: _chips(_minFont),
                    ),
                  ),
                ),
              ] else if (fits)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _outer),
                  child: SizedBox(
                    key: const Key("food-mode-chips"),
                    width: available,
                    height: height,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: _chips(font),
                      ),
                    ),
                  ),
                )
              else
                _FadingChipRow(
                  id: "food-mode-chips",
                  selectedIndex: widget.selected,
                  height: height,
                  padding: const EdgeInsets.symmetric(horizontal: _outer),
                  children: _chips(_minFont),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// One horizontal line of chips. A fade on the right edge, with a small
/// arrow, means more chips are past the screen. Both go away once the row
/// is scrolled to the end. A fade on the left shows once the row has left
/// the start. [selectedIndex] is scrolled into view when it changes.
class _FadingChipRow extends StatefulWidget {
  const _FadingChipRow({
    required this.id,
    required this.children,
    this.selectedIndex,
    this.height = 40,
    this.padding = const EdgeInsets.symmetric(horizontal: 12),
  });

  final String id;
  final List<Widget> children;
  final int? selectedIndex;
  final double height;
  final EdgeInsetsGeometry padding;

  @override
  State<_FadingChipRow> createState() => _FadingChipRowState();
}

class _FadingChipRowState extends State<_FadingChipRow> {
  final _controller = ScrollController();
  final _chipKeys = <GlobalKey>[];
  var _more = false;
  var _fromStart = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_sync);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sync();
      final index = widget.selectedIndex;
      if (index != null && index > 0) _reveal(index);
    });
  }

  @override
  void didUpdateWidget(covariant _FadingChipRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final index = widget.selectedIndex;
    if (index != null && index != oldWidget.selectedIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(index));
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_sync);
    _controller.dispose();
    super.dispose();
  }

  void _sync() {
    if (!mounted || !_controller.hasClients) return;
    final position = _controller.position;
    final more = position.maxScrollExtent - position.pixels > 2;
    final fromStart = position.pixels > 2;
    if (more == _more && fromStart == _fromStart) return;
    setState(() {
      _more = more;
      _fromStart = fromStart;
    });
  }

  void _toEnd() {
    if (!_controller.hasClients) return;
    final target = _controller.position.maxScrollExtent;
    if ((_controller.offset - target).abs() < 1) return;
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  void _reveal(int index) {
    if (!mounted || !_controller.hasClients) return;
    if (index < 0 || index >= widget.children.length) return;
    if (index == widget.children.length - 1) {
      _toEnd();
      return;
    }
    final ctx = index < _chipKeys.length
        ? _chipKeys[index].currentContext
        : null;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.5,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    while (_chipKeys.length < widget.children.length) {
      _chipKeys.add(GlobalKey());
    }
    final children = widget.selectedIndex == null
        ? widget.children
        : [
            for (var i = 0; i < widget.children.length; i++)
              KeyedSubtree(key: _chipKeys[i], child: widget.children[i]),
          ];
    return SizedBox(
      height: widget.height,
      child: Stack(
        children: [
          SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            key: Key(widget.id),
            controller: _controller,
            scrollDirection: Axis.horizontal,
            padding: widget.padding,
            child: Row(children: children),
          ),
          if (_fromStart)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 28,
              child: IgnorePointer(
                child: DecoratedBox(
                  key: Key("${widget.id}-fade-left"),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerRight,
                      end: Alignment.centerLeft,
                      colors: [
                        AppColors.card.withValues(alpha: 0),
                        AppColors.card,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (_more)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: 44,
              child: Stack(
                alignment: Alignment.centerRight,
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        key: Key("${widget.id}-fade"),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            colors: [
                              AppColors.card.withValues(alpha: 0),
                              AppColors.card,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Semantics(
                    button: true,
                    label: "More tabs",
                    child: GestureDetector(
                      key: Key("${widget.id}-arrow"),
                      behavior: HitTestBehavior.opaque,
                      onTap: _toEnd,
                      child: SizedBox(
                        width: 32,
                        height: widget.height,
                        child: Icon(
                          LucideIcons.chevronRight,
                          size: 18,
                          color: AppColors.gold,
                        ),
                      ),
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

/// Small label that stays put after the box is filled. One line, scaled
/// down only if a large text size would otherwise wrap the row.
Widget _labeled(String label, Widget field) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, height: 1.1, color: AppColors.mute),
        ),
      ),
      const SizedBox(height: 3),
      field,
    ],
  );
}

/// Food, calories, and the three macros, in that order. Photo estimates,
/// typed estimates, and the hot-bar photo path all use this so a filled
/// box still says what the number is.
Widget _estimateFields({
  required TextEditingController name,
  required TextEditingController calories,
  required TextEditingController protein,
  required TextEditingController carbs,
  required TextEditingController fat,
  VoidCallback? onSubmit,
}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _labeled(
        "Food",
        AppField(
          key: const Key("estimate-food"),
          kind: FieldKind.name,
          controller: name,
          placeholder: "What you ate",
          textInputAction: TextInputAction.next,
        ),
      ),
      const SizedBox(height: 8),
      _labeled(
        "Calories",
        AppField(
          key: const Key("estimate-calories"),
          controller: calories,
          placeholder: "kcal",
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.next,
        ),
      ),
      const SizedBox(height: 8),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _labeled(
              "Protein (g)",
              AppField(
                key: const Key("estimate-protein"),
                controller: protein,
                placeholder: "grams",
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                textInputAction: TextInputAction.next,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _labeled(
              "Carbs (g)",
              AppField(
                key: const Key("estimate-carbs"),
                controller: carbs,
                placeholder: "grams",
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                textInputAction: TextInputAction.next,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _labeled(
              "Fat (g)",
              AppField(
                key: const Key("estimate-fat"),
                controller: fat,
                placeholder: "grams",
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                textInputAction: TextInputAction.go,
                onSubmitted: (_) => onSubmit?.call(),
              ),
            ),
          ),
        ],
      ),
    ],
  );
}

class _QuickAddSheet extends StatefulWidget {
  const _QuickAddSheet({this.estimateMacros, this.estimateIngredient, this.startOnMacros = false});

  final Future<Map<String, dynamic>> Function(String name, int calories)? estimateMacros;
  final Future<Map<String, dynamic>> Function(String name, double quantity, String unit)? estimateIngredient;

  /// When true, the name, calories, protein, carbs, and fat boxes are showing
  /// and empty. Used when a barcode was not found.
  final bool startOnMacros;

  @override
  State<_QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends State<_QuickAddSheet> {
  final _name = TextEditingController();
  final _cal = TextEditingController();
  final _p = TextEditingController();
  final _c = TextEditingController();
  final _f = TextEditingController();
  bool _busy = false;
  bool _failed = false;
  bool _review = false;
  bool _ingredient = true;
  String? _notice;

  @override
  void initState() {
    super.initState();
    if (widget.startOnMacros) _ingredient = false;
  }

  @override
  void dispose() {
    _name.dispose();
    _cal.dispose();
    _p.dispose();
    _c.dispose();
    _f.dispose();
    super.dispose();
  }

  void _pop(QuickAddMacros macros) {
    final name = _name.text.trim();
    final calories = int.tryParse(_cal.text.trim());
    if (name.isEmpty || calories == null) return;
    Navigator.pop(
      context,
      LoggedSelection.only(foodLogItemFromQuickAdd(
        name: name,
        calories: calories,
        macros: macros,
        idSuffix: "${DateTime.now().microsecondsSinceEpoch}",
      )),
    );
  }

  Future<void> _submit() async {
    if (_busy) return;
    final name = _name.text.trim();
    final calories = int.tryParse(_cal.text.trim());
    if (name.isEmpty || calories == null) return;
    final protein = readQuickAddMacro(_p.text);
    final carbs = readQuickAddMacro(_c.text);
    final fats = readQuickAddMacro(_f.text);
    final local = localQuickAddMacros(name: name, calories: calories, protein: protein, carbs: carbs, fats: fats);
    if (local != null && !local.estimated) {
      _pop(local);
      return;
    }
    if (local != null) {
      _showEstimate(local);
      return;
    }
    setState(() {
      _busy = true;
      _failed = false;
      _review = false;
      _notice = null;
    });
    try {
      final response = await (widget.estimateMacros ?? _serverEstimate)(name, calories);
      final merged = macrosFromServerEstimate(
        calories: calories,
        protein: protein,
        carbs: carbs,
        fats: fats,
        response: response,
      );
      if (!mounted) return;
      if (merged == null) {
        _fail();
        return;
      }
      _showEstimate(merged);
    } catch (_) {
      if (!mounted) return;
      _fail();
    }
  }

  Future<Map<String, dynamic>> _serverEstimate(String name, int calories) {
    return SupabaseService.estimateFoodMacros(name: name, calories: calories);
  }

  void _showEstimate(QuickAddMacros macros) {
    if (readQuickAddMacro(_p.text) == null) syncControllerText(_p, formatQuickAddGrams(macros.protein));
    if (readQuickAddMacro(_c.text) == null) syncControllerText(_c, formatQuickAddGrams(macros.carbs));
    if (readQuickAddMacro(_f.text) == null) syncControllerText(_f, formatQuickAddGrams(macros.fats));
    setState(() {
      _busy = false;
      _failed = false;
      _review = true;
      _notice = null;
    });
  }

  void _fail() {
    setState(() {
      _busy = false;
      _failed = true;
      _review = false;
      _notice = quickAddEstimateFailedMessage;
    });
  }

  void _logReviewed() {
    _pop(QuickAddMacros(
      protein: readQuickAddMacro(_p.text) ?? 0,
      carbs: readQuickAddMacro(_c.text) ?? 0,
      fats: readQuickAddMacro(_f.text) ?? 0,
      estimated: true,
    ));
  }

  void _logAsEntered() {
    if (_busy) return;
    _pop(QuickAddMacros(
      protein: readQuickAddMacro(_p.text) ?? 0,
      carbs: readQuickAddMacro(_c.text) ?? 0,
      fats: readQuickAddMacro(_f.text) ?? 0,
      estimated: false,
    ));
  }

  Widget _modeChips() {
    Widget chip(String label, bool selected, VoidCallback onTap) {
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          key: Key(label == "Add ingredient" ? "add-ingredient-mode" : "quick-add-mode"),
          label: Text(label),
          selected: selected,
          onSelected: (_) => onTap(),
          selectedColor: AppColors.txt,
          backgroundColor: AppColors.bg,
          checkmarkColor: AppColors.bg,
          color: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return AppColors.txt;
            return AppColors.bg;
          }),
          labelStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: selected ? AppColors.bg : AppColors.txt),
          side: BorderSide(color: selected ? AppColors.txt : AppColors.line),
        ),
      );
    }

    return _FadingChipRow(
      id: "quick-add-mode-row",
      children: [
        chip("Quick add", !_ingredient, () => setState(() => _ingredient = false)),
        chip("Add ingredient", _ingredient, () => setState(() => _ingredient = true)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_ingredient) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
            child: _modeChips(),
          ),
          Expanded(child: AddIngredientForm(estimateIngredient: widget.estimateIngredient)),
        ],
      );
    }
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _modeChips(),
          const SizedBox(height: 12),
          SectionLabel(_review ? "Estimate" : "Quick add"),
          if (_review) ...[
            Text(
              "Check the numbers and change anything that looks off, then log it. The log labels this Estimated.",
              style: TextStyle(fontSize: 12.5, color: AppColors.mute, height: 1.35),
            ),
            const SizedBox(height: 10),
          ],
          IgnorePointer(
            ignoring: _busy,
            child: _estimateFields(
              name: _name,
              calories: _cal,
              protein: _p,
              carbs: _c,
              fat: _f,
              onSubmit: _busy ? null : (_review ? _logReviewed : _submit),
            ),
          ),
          if (_notice != null) ...[
            const SizedBox(height: 10),
            Text(_notice!, style: TextStyle(fontSize: 13, color: AppColors.txt, height: 1.35)),
          ],
          if (_busy) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.txt)),
                const SizedBox(width: 8),
                Expanded(child: Text("Estimating the missing numbers.", style: TextStyle(fontSize: 13, color: AppColors.mute))),
              ],
            ),
          ],
          const SizedBox(height: 12),
          FluidActionButton(
            full: true,
            busy: _busy,
            failed: _failed,
            onPressed: _review ? _logReviewed : _submit,
            child: Text(_review ? "Log this estimate" : "Log"),
          ),
          if (_failed && !_busy) ...[
            const SizedBox(height: 8),
            BtnGhost(full: true, onPressed: _logAsEntered, child: const Text("Log what I entered")),
          ],
        ],
      ),
    );
  }
}

/// The estimate a client checks after a plate photo, including a hot-bar photo.
class PlateEstimateConfirm extends StatefulWidget {
  const PlateEstimateConfirm({
    super.key,
    required this.plate,
    this.weightLabel,
    this.portionUnit = plateWeightDefaultUnit,
    this.note,
  });

  final SettledPlateEstimate plate;
  final String? weightLabel;
  final String portionUnit;

  /// The note typed under the photo. Saved on the logged line. Blank stays off.
  final String? note;

  @override
  State<PlateEstimateConfirm> createState() => _PlateEstimateConfirmState();
}

class _PlateEstimateConfirmState extends State<PlateEstimateConfirm> {
  late final _name = TextEditingController(text: widget.plate.name);
  late final _cal = TextEditingController(text: "${widget.plate.calories}");
  late final _p = TextEditingController(text: trimPlateNumber(widget.plate.protein));
  late final _c = TextEditingController(text: trimPlateNumber(widget.plate.carbs));
  late final _f = TextEditingController(text: trimPlateNumber(widget.plate.fats));

  @override
  void dispose() {
    _name.dispose();
    _cal.dispose();
    _p.dispose();
    _c.dispose();
    _f.dispose();
    super.dispose();
  }

  void _log() {
    final calories = int.tryParse(_cal.text.trim());
    if (_name.text.trim().isEmpty || calories == null) return;
    Navigator.pop(
      context,
      FoodLogItem(
        id: "snap-${DateTime.now().microsecondsSinceEpoch}",
        name: _name.text.trim(),
        qty: 1,
        unit: "plate",
        calories: calories,
        protein: double.tryParse(_p.text.trim()) ?? 0,
        carbs: double.tryParse(_c.text.trim()) ?? 0,
        fats: double.tryParse(_f.text.trim()) ?? 0,
        lines: foodLogLinesFromPlateFoods(widget.plate.foods, widget.portionUnit),
        note: plateNoteText(widget.note ?? ""),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        shrinkWrap: true,
        padding: const EdgeInsets.all(18),
        children: [
            const SectionLabel("Estimate"),
            Text(
              "Check the numbers and change anything that looks off, then log it.",
              style: TextStyle(fontSize: 12.5, color: AppColors.mute, height: 1.35),
            ),
            if (widget.weightLabel != null) ...[
              const SizedBox(height: 8),
              Text(
                "Total weight ${widget.weightLabel}",
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.txt),
              ),
            ],
            if (widget.plate.foods.length > 1) ...[
              const SizedBox(height: 8),
              for (final food in widget.plate.foods)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    "${food.name} · ${formatFoodPortion(food.grams, widget.portionUnit)} · ${food.calories} kcal",
                    style: TextStyle(fontSize: 13, height: 1.35, fontWeight: FontWeight.w600, color: AppColors.txt),
                  ),
                ),
            ],
            if (widget.plate.matchedToWeight) ...[
              const SizedBox(height: 6),
              Text(
                widget.plate.foods.length > 1
                    ? "Matched to the weight you entered, split across the foods on the plate."
                    : "Matched to the weight you entered.",
                style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.mute),
              ),
            ],
            const SizedBox(height: 10),
            _estimateFields(name: _name, calories: _cal, protein: _p, carbs: _c, fat: _f, onSubmit: _log),
            const SizedBox(height: 12),
            FluidActionButton(
              full: true,
              onPressed: _log,
              child: const Text("Log this estimate"),
            ),
          ],
    );
  }
}
