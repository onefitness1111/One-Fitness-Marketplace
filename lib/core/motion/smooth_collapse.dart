import "package:flutter/material.dart";

import "motion.dart";

/// Size + fade + slight slide. Instant when Reduce Motion is on.
class SmoothCollapse extends StatelessWidget {
  const SmoothCollapse({
    super.key,
    required this.child,
    this.visible = true,
    this.alignment = Alignment.topCenter,
  });

  final Widget child;
  final bool visible;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final reduce = reduceMotionOf(context);
    if (reduce) {
      return visible ? child : const SizedBox(width: double.infinity);
    }
    return AnimatedSize(
      duration: motionLuxury,
      curve: motionLuxuryCurve,
      alignment: alignment,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: motionLuxuryFast,
        curve: motionLuxuryCurve,
        child: AnimatedSlide(
          offset: visible ? Offset.zero : const Offset(0, -0.04),
          duration: motionLuxury,
          curve: motionLuxuryCurve,
          child: visible ? child : const SizedBox(width: double.infinity),
        ),
      ),
    );
  }
}

/// One keyed row inside a [SmoothListColumn].
class SmoothListEntry {
  const SmoothListEntry({required this.id, required this.child});

  final String id;
  final Widget child;
}

/// Vertical list whose remaining rows glide into place when an item is
/// added or removed. Reduce Motion inserts and removes instantly.
class SmoothListColumn extends StatefulWidget {
  const SmoothListColumn({
    super.key,
    required this.children,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final List<SmoothListEntry> children;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  State<SmoothListColumn> createState() => _SmoothListColumnState();
}

class _LiveEntry {
  _LiveEntry({
    required this.id,
    required this.child,
    required this.controller,
  });

  final String id;
  Widget child;
  final AnimationController controller;
  bool exiting = false;
}

class _SmoothListColumnState extends State<SmoothListColumn>
    with TickerProviderStateMixin {
  final _live = <_LiveEntry>[];
  bool _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    for (final entry in widget.children) {
      _live.add(_insert(entry, animate: false));
    }
  }

  @override
  void didUpdateWidget(SmoothListColumn old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    for (final entry in _live) {
      entry.controller.dispose();
    }
    super.dispose();
  }

  Duration get _duration =>
      reduceMotionOf(context) ? Duration.zero : motionLuxury;

  _LiveEntry _insert(SmoothListEntry entry, {required bool animate}) {
    final controller = AnimationController(vsync: this, duration: _duration);
    final live = _LiveEntry(id: entry.id, child: entry.child, controller: controller);
    controller.addStatusListener((status) {
      if (status != AnimationStatus.dismissed || !mounted) return;
      if (!live.exiting) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !live.exiting) return;
        setState(() {
          _live.removeWhere((item) {
            if (item.id != live.id || !item.exiting) return false;
            item.controller.dispose();
            return true;
          });
        });
      });
    });
    if (animate && _duration > Duration.zero) {
      controller.forward();
    } else {
      controller.value = 1;
    }
    return live;
  }

  void _sync() {
    final nextIds = widget.children.map((e) => e.id).toList();
    final nextById = {for (final e in widget.children) e.id: e};
    final reduce = reduceMotionOf(context);

    for (final live in List<_LiveEntry>.of(_live)) {
      final next = nextById[live.id];
      if (next != null) {
        live.child = next.child;
        if (live.exiting) {
          live.exiting = false;
          live.controller.duration = _duration;
          if (reduce) {
            live.controller.value = 1;
          } else {
            live.controller.forward();
          }
        }
      } else if (!live.exiting) {
        live.exiting = true;
        live.controller.duration = _duration;
        if (reduce) {
          live.controller.value = 0;
        } else {
          live.controller.reverse();
        }
      }
    }

    final known = {for (final e in _live) e.id};
    var insertAt = 0;
    for (final id in nextIds) {
      if (!known.contains(id)) {
        final live = _insert(nextById[id]!, animate: !reduce);
        final at = insertAt.clamp(0, _live.length);
        _live.insert(at, live);
        known.add(id);
      }
      insertAt = _live.indexWhere((e) => e.id == id) + 1;
    }

    _live.removeWhere((entry) {
      if (!entry.exiting || entry.controller.value > 0) return false;
      entry.controller.dispose();
      return true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduce = reduceMotionOf(context);
    final column = Column(
      crossAxisAlignment: widget.crossAxisAlignment,
      children: [
        for (final entry in _live)
          if (reduce)
            KeyedSubtree(key: ValueKey(entry.id), child: entry.child)
          else
            _SmoothListRow(
              key: ValueKey(entry.id),
              animation: entry.controller,
              child: entry.child,
            ),
      ],
    );
    if (reduce) return column;
    return AnimatedSize(
      duration: motionLuxury,
      curve: motionLuxuryCurve,
      alignment: Alignment.topCenter,
      child: column,
    );
  }
}

class _SmoothListRow extends StatelessWidget {
  const _SmoothListRow({
    super.key,
    required this.animation,
    required this.child,
  });

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(parent: animation, curve: motionLuxuryCurve);
    return SizeTransition(
      sizeFactor: curved,
      alignment: Alignment.topCenter,
      child: FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, -0.04),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      ),
    );
  }
}
