import "package:flutter/material.dart";

import "motion.dart";

/// Collision-free [Hero] tag. Always include a section prefix and the entity
/// id. Pass [scope] when the same entity can appear twice on one route
/// (two booking slots for one coach, a roster chip and a dashboard row).
Object fluidHeroTag(
  String section,
  Object id, {
  Object? scope,
  Object? slot,
}) {
  final parts = <String>["fh", section, "$id"];
  if (scope != null) parts.add("$scope");
  if (slot != null) parts.add("$slot");
  return parts.join(":");
}

/// True when every tag in [tags] is unique. Used by tests and debug checks.
bool fluidHeroTagsAreUnique(Iterable<Object> tags) {
  final seen = <Object>{};
  for (final tag in tags) {
    if (!seen.add(tag)) return false;
  }
  return true;
}

/// Shared-element wrapper. Reduce Motion and a disabled hero skip the flight
/// so nested or reused cards never throw duplicate-tag exceptions.
class FluidHero extends StatelessWidget {
  const FluidHero({
    super.key,
    required this.tag,
    required this.child,
    this.enabled = true,
  });

  final Object tag;
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled || reduceMotionOf(context)) return child;
    return Hero(
      tag: tag,
      child: Material(
        type: MaterialType.transparency,
        child: child,
      ),
    );
  }
}
