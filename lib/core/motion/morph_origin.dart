import "dart:ui";

import "package:flutter/widgets.dart";

import "motion.dart";

/// Where a card or button sat on screen when it was tapped.
///
/// Rects are global. Nothing here uses a [Hero] tag, so duplicate list items
/// and a card that has scrolled away cannot throw the way a shared tag would.
class MorphOrigin {
  const MorphOrigin({
    required this.rect,
    this.radius = const BorderRadius.all(Radius.circular(12)),
  });

  final Rect rect;
  final BorderRadius radius;

  bool get hasSize =>
      rect.width >= 8 &&
      rect.height >= 8 &&
      rect.left.isFinite &&
      rect.top.isFinite &&
      rect.width.isFinite &&
      rect.height.isFinite;

  /// True when enough of the source is still inside [screen] to expand from.
  /// A card that has scrolled fully off uses a fade instead.
  bool usableWithin(Size screen) {
    if (!hasSize || screen.width <= 0 || screen.height <= 0) return false;
    final visible = rect.intersect(Offset.zero & screen);
    if (visible.width <= 0 || visible.height <= 0) return false;
    final area = rect.width * rect.height;
    return visible.width * visible.height / area >= 0.35;
  }

  /// The same rectangle in [context]'s coordinate space.
  Rect toLocal(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return rect;
    final origin = box.localToGlobal(Offset.zero);
    if (!origin.dx.isFinite || !origin.dy.isFinite) return rect;
    return rect.shift(-origin);
  }

  /// The painted bounds of [context], or null when they can't drive a morph.
  static MorphOrigin? capture(
    BuildContext context, {
    BorderRadius radius = const BorderRadius.all(Radius.circular(12)),
  }) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final topLeft = box.localToGlobal(Offset.zero);
    if (!topLeft.dx.isFinite || !topLeft.dy.isFinite) return null;
    final origin = MorphOrigin(rect: topLeft & box.size, radius: radius);
    final screen = MediaQuery.sizeOf(context);
    if (!origin.usableWithin(screen)) return null;
    return origin;
  }
}

/// Remembers one source rect long enough for the next screen change to use
/// it, then forgets it if nothing navigates.
///
/// Call [arm] and change screens in the same turn. A later, unrelated
/// navigation does not inherit the rect.
class MorphFlights {
  MorphFlights._();

  static MorphOrigin? _armed;
  static int _token = 0;
  static final Map<Object, ({MorphOrigin origin, Object from})> _returns = {};

  /// Screen we just left, so a route that mounts on the way in can shrink
  /// back to the right place. Cleared on the next frame if nobody claims it.
  static Object? handoffFrom;

  static void handoff(Object from) {
    handoffFrom = from;
    final mark = from;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(handoffFrom, mark)) handoffFrom = null;
    });
  }

  static void arm(MorphOrigin origin) {
    _armed = origin;
    final token = ++_token;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_token == token) _armed = null;
    });
  }

  static MorphOrigin? takeArmed() {
    final origin = _armed;
    if (origin == null) return null;
    _armed = null;
    _token++;
    return origin;
  }

  static void remember(
    Object screen,
    MorphOrigin origin, {
    required Object from,
  }) {
    _returns[screen] = (origin: origin, from: from);
  }

  /// The rect to shrink into when leaving [from] and landing on [to].
  static MorphOrigin? matchReturn({required Object from, required Object to}) {
    final remembered = _returns[from];
    if (remembered == null || remembered.from != to) return null;
    return remembered.origin;
  }

  static void forget(Object screen) => _returns.remove(screen);

  static Object? consumeHandoff() {
    final from = handoffFrom;
    handoffFrom = null;
    return from;
  }
}

/// Captures [context] and runs [navigate] immediately.
///
/// Reduced motion and an off-screen source skip the flight, so the
/// destination still opens.
void armMorph(
  BuildContext context,
  VoidCallback navigate, {
  BorderRadius radius = const BorderRadius.all(Radius.circular(12)),
}) {
  if (!reduceMotionOf(context)) {
    final origin = MorphOrigin.capture(context, radius: radius);
    if (origin != null) MorphFlights.arm(origin);
  }
  navigate();
}
