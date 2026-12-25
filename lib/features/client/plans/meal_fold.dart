import "package:flutter/material.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../../core/motion/motion.dart";
import "../../../core/theme/app_colors.dart";

/// Where a meal section's open or closed choice is stored on this device.
///
/// One key per client, per surface (the Meals tab or Log food), per slot.
/// Nothing is written to the client record.
String mealFoldStorageKey({
  required String userId,
  required String surface,
  required String slot,
}) {
  final who = userId.trim().isEmpty ? "local" : userId.trim();
  return "meal_fold:$who:$surface:$slot";
}

/// Lines under a Meals-tab header while the cards are hidden.
///
/// A single pick is named. Several picks become a count. With no pick,
/// the line is how many options are in the section.
List<String> mealCategoryFoldLines({
  required int? budgetKcal,
  required bool showCalories,
  required List<({String name, int calories})> picked,
  required int optionCount,
}) {
  final lines = <String>[];
  if (showCalories && budgetKcal != null && budgetKcal > 0) {
    lines.add("~$budgetKcal kcal");
  }
  if (picked.length == 1) {
    final one = picked.single;
    lines.add(showCalories ? "${one.name} · ${one.calories} kcal" : one.name);
  } else if (picked.length > 1) {
    lines.add("${picked.length} picked");
  } else if (optionCount <= 0) {
    lines.add("Nothing yet");
  } else if (optionCount == 1) {
    lines.add("1 option");
  } else {
    lines.add("$optionCount options");
  }
  return lines;
}

/// A meal category that opens and closes from its header.
///
/// The header stays put: the name, the short lines, and [trailing] (the
/// add or Choose control). The body animates. The choice is remembered
/// on the device under [storageKey]. A missing value starts closed.
class MealFold extends StatefulWidget {
  const MealFold({
    super.key,
    required this.storageKey,
    required this.title,
    required this.lines,
    required this.body,
    this.trailing,
    this.tapKey,
    this.titleStyle,
  });

  final String storageKey;
  final String title;
  final List<String> lines;
  final Widget body;
  final Widget? trailing;
  final Key? tapKey;
  final TextStyle? titleStyle;

  @override
  State<MealFold> createState() => _MealFoldState();
}

class _MealFoldState extends State<MealFold> {
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(MealFold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storageKey != widget.storageKey) _load();
  }

  Future<void> _load() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getBool(widget.storageKey);
      if (!mounted || saved == null || saved == _open) return;
      setState(() => _open = saved);
    } catch (_) {}
  }

  Future<void> _toggle() async {
    final next = !_open;
    setState(() => _open = next);
    try {
      await (await SharedPreferences.getInstance()).setBool(widget.storageKey, next);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final titleStyle = widget.titleStyle ??
        TextStyle(
          color: AppColors.txt,
          fontSize: 13,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.1,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: InkWell(
                key: widget.tapKey,
                onTap: _toggle,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1, right: 2),
                        child: AnimatedRotation(
                          turns: _open ? 0 : -0.25,
                          duration: motionDurationOf(context, motionLuxury),
                          curve: motionLuxuryCurve,
                          child: Icon(Icons.expand_more, size: 18, color: AppColors.txt),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(widget.title, style: titleStyle),
                            for (final line in widget.lines)
                              Text(
                                line,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.25,
                                  color: line.startsWith("~") ? AppColors.gold : AppColors.mute,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (widget.trailing != null) widget.trailing!,
          ],
        ),
        AnimatedSize(
          duration: motionDurationOf(context, motionLuxury),
          curve: motionLuxuryCurve,
          alignment: Alignment.topCenter,
          child: _open
              ? Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: widget.body,
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}
