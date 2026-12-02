import "package:flutter/material.dart";

/// The action sitting behind a swipe-to-reveal row.
///
/// Put the result directly in a [Stack]. While [offset] is zero the row is
/// at rest and this paints nothing, so a rounded card cannot show a sliver
/// of the action. Once the row moves, the action is clipped to
/// [borderRadius] (the card's own corners) and inset by [margin] (the gap
/// the card itself leaves, usually under it) so the panel is the card's
/// exact box — not a taller square that sticks out past the corner.
Widget swipeActionLayer({
  required double offset,
  required BorderRadius borderRadius,
  EdgeInsets margin = EdgeInsets.zero,
  required Widget child,
}) {
  if (offset == 0) return const SizedBox.shrink();
  return Positioned(
    top: margin.top,
    bottom: margin.bottom,
    left: margin.left,
    right: margin.right,
    child: ClipRRect(
      key: const Key("swipe-action-clip"),
      borderRadius: borderRadius,
      child: child,
    ),
  );
}
