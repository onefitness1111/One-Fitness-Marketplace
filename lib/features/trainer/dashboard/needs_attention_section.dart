import "dart:async";

import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../../core/motion/motion.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/tap_highlight.dart";

/// Where the signed-in person's Needs Attention choice is stored on device.
///
/// Nothing is written to the server. A missing value means expanded.
String needsAttentionExpandedKey(String userId) =>
    "needs_attention_expanded_$userId";

/// The Needs Attention block on the coach and owner dashboard.
///
/// The header keeps the muted section style and gains a chevron on the
/// right. It starts expanded. Tapping it hides or shows every category
/// row, with a short size and chevron animation. The choice is remembered
/// for this signed-in user. Each category underneath still opens and
/// closes on its own, starts closed, and is not remembered.
class NeedsAttentionSection extends StatefulWidget {
  const NeedsAttentionSection({
    super.key,
    required this.userId,
    required this.count,
    required this.child,
  });

  /// Signed-in owner or coach. Null while signed out, in which case the
  /// section stays expanded and nothing is stored.
  final String? userId;

  /// Total rows across every category. Null while that total is still
  /// loading. Shown in the header only while the section is collapsed.
  final int? count;

  /// Category rows, the empty line, or the loading skeleton.
  final Widget child;

  /// "NEEDS ATTENTION" while open, "NEEDS ATTENTION (116)" while closed
  /// once [count] is known.
  static String header({required bool expanded, int? count}) {
    if (!expanded && count != null) return "NEEDS ATTENTION ($count)";
    return "NEEDS ATTENTION";
  }

  @override
  State<NeedsAttentionSection> createState() => _NeedsAttentionSectionState();
}

class _NeedsAttentionSectionState extends State<NeedsAttentionSection> {
  /// Expanded until this user's saved choice says otherwise.
  bool _expanded = true;

  /// Bumped on a tap or a user change so a late read cannot overwrite a
  /// newer choice, and a late write cannot replace it.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(NeedsAttentionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId == widget.userId) return;
    _generation++;
    _expanded = true;
    _load();
  }

  Future<void> _load() async {
    final generation = _generation;
    final userId = widget.userId;
    if (userId == null || userId.isEmpty) return;
    try {
      final saved = (await SharedPreferences.getInstance()).getBool(
        needsAttentionExpandedKey(userId),
      );
      if (!mounted || generation != _generation) return;
      final next = saved ?? true;
      if (next == _expanded) return;
      setState(() => _expanded = next);
    } catch (_) {
      // Prefs are unavailable. Stay on the default, which is expanded.
    }
  }

  Future<void> _toggle() async {
    final next = !_expanded;
    final userId = widget.userId;
    final generation = ++_generation;
    setState(() => _expanded = next);
    if (userId == null || userId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (generation != _generation) return;
      await prefs.setBool(needsAttentionExpandedKey(userId), next);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final reduce = reduceMotionOf(context);
    final duration = reduce ? const Duration(milliseconds: 80) : motionExpand;
    final label = NeedsAttentionSection.header(
      expanded: _expanded,
      count: widget.count,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          expanded: _expanded,
          child: TapHighlight(
            key: const Key("needs-attention-header"),
            onTap: () => unawaited(_toggle()),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: AppColors.mute,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: duration,
                    curve: Curves.easeOut,
                    child: Icon(
                      LucideIcons.chevronDown,
                      size: 16,
                      color: AppColors.mute,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: duration,
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          clipBehavior: Clip.hardEdge,
          child: _expanded
              ? widget.child
              : const SizedBox(width: double.infinity, height: 0),
        ),
      ],
    );
  }
}
