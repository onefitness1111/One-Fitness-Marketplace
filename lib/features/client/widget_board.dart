import "package:flutter/gestures.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";

import "../../core/theme/app_colors.dart";
import "../../data/models/widget_board.dart";

/// The client's movable blocks.
///
/// A press and hold anywhere on a block picks it up; a swipe still scrolls
/// the page. Dropping on the gap between blocks moves one. Dropping on
/// another block shares the row. Three taps within about half a second
/// hide the block. A shared row has a Full width control that splits it
/// again.
class ClientWidgetBoard extends StatelessWidget {
  /// The copy of the tile that follows the finger. Tests read its position.
  static const dragFeedbackKey = Key("widget-board-drag-feedback");

  const ClientWidgetBoard({
    super.key,
    required this.units,
    required this.itemBuilder,
    required this.canShare,
    required this.onHide,
    required this.onMove,
    required this.onDrop,
    required this.onFullWidth,
    required this.dragKey,
    required this.itemKey,
    required this.fullWidthKey,
    this.fixedBuilder,
  });

  final List<BoardUnit> units;
  final Widget Function(String id, {required bool compact}) itemBuilder;
  final bool Function(String id) canShare;
  final ValueChanged<String> onHide;
  final void Function(String id, int gapIndex) onMove;
  final void Function(String dragged, String onto) onDrop;
  final ValueChanged<String> onFullWidth;
  final Key Function(String id) dragKey;
  final Key Function(String id) itemKey;
  final Key Function(String id) fullWidthKey;
  final WidgetBuilder? fixedBuilder;

  @override
  Widget build(BuildContext context) {
    if (units.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < units.length; i++) ...[
          _Gap(index: i, onMove: onMove),
          _Unit(
            unit: units[i],
            itemBuilder: itemBuilder,
            canShare: canShare,
            onHide: onHide,
            onMove: onMove,
            onDrop: onDrop,
            onFullWidth: onFullWidth,
            dragKey: dragKey,
            itemKey: itemKey,
            fullWidthKey: fullWidthKey,
            fixedBuilder: fixedBuilder,
            gapIndex: i,
          ),
        ],
        _Gap(index: units.length, onMove: onMove),
      ],
    );
  }
}

class _Gap extends StatelessWidget {
  const _Gap({required this.index, required this.onMove});

  final int index;
  final void Function(String id, int gapIndex) onMove;

  @override
  Widget build(BuildContext context) {
    return DragTarget<String>(
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (details) => onMove(details.data, index),
      builder: (context, candidate, _) {
        final hot = candidate.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: hot ? 28 : 14,
          margin: const EdgeInsets.symmetric(horizontal: 36),
          decoration: BoxDecoration(
            color: hot
                ? AppColors.gold.withValues(alpha: 0.45)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
          ),
        );
      },
    );
  }
}

class _Unit extends StatelessWidget {
  const _Unit({
    required this.unit,
    required this.itemBuilder,
    required this.canShare,
    required this.onHide,
    required this.onMove,
    required this.onDrop,
    required this.onFullWidth,
    required this.dragKey,
    required this.itemKey,
    required this.fullWidthKey,
    required this.fixedBuilder,
    required this.gapIndex,
  });

  final BoardUnit unit;
  final Widget Function(String id, {required bool compact}) itemBuilder;
  final bool Function(String id) canShare;
  final ValueChanged<String> onHide;
  final void Function(String id, int gapIndex) onMove;
  final void Function(String dragged, String onto) onDrop;
  final ValueChanged<String> onFullWidth;
  final Key Function(String id) dragKey;
  final Key Function(String id) itemKey;
  final Key Function(String id) fullWidthKey;
  final WidgetBuilder? fixedBuilder;
  final int gapIndex;

  @override
  Widget build(BuildContext context) {
    if (unit.fixed) {
      return fixedBuilder?.call(context) ?? const SizedBox.shrink();
    }
    if (unit.isPair) {
      return RepaintBoundary(
        key: Key("shared-row-${unit.ids[0]}-${unit.ids[1]}"),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < unit.ids.length; i++)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    left: i == 0 ? 0 : 4,
                    right: i == 0 ? 4 : 0,
                  ),
                  child: _Block(
                    id: unit.ids[i],
                    compact: true,
                    paired: true,
                    itemBuilder: itemBuilder,
                    canShare: canShare,
                    onHide: onHide,
                    onMove: onMove,
                    onDrop: onDrop,
                    onFullWidth: onFullWidth,
                    dragKey: dragKey(unit.ids[i]),
                    itemKey: itemKey(unit.ids[i]),
                    fullWidthKey: fullWidthKey(unit.ids[i]),
                    gapIndex: gapIndex,
                  ),
                ),
              ),
          ],
        ),
      );
    }
    return _Block(
      id: unit.ids.single,
      compact: false,
      paired: false,
      itemBuilder: itemBuilder,
      canShare: canShare,
      onHide: onHide,
      onMove: onMove,
      onDrop: onDrop,
      onFullWidth: onFullWidth,
      dragKey: dragKey(unit.ids.single),
      itemKey: itemKey(unit.ids.single),
      fullWidthKey: fullWidthKey(unit.ids.single),
      gapIndex: gapIndex,
    );
  }
}

class _Block extends StatefulWidget {
  const _Block({
    required this.id,
    required this.compact,
    required this.paired,
    required this.itemBuilder,
    required this.canShare,
    required this.onHide,
    required this.onMove,
    required this.onDrop,
    required this.onFullWidth,
    required this.dragKey,
    required this.itemKey,
    required this.fullWidthKey,
    required this.gapIndex,
  });

  final String id;
  final bool compact;
  final bool paired;
  final Widget Function(String id, {required bool compact}) itemBuilder;
  final bool Function(String id) canShare;
  final ValueChanged<String> onHide;
  final void Function(String id, int gapIndex) onMove;
  final void Function(String dragged, String onto) onDrop;
  final ValueChanged<String> onFullWidth;
  final Key dragKey;
  final Key itemKey;
  final Key fullWidthKey;
  final int gapIndex;

  @override
  State<_Block> createState() => _BlockState();
}

class _BlockState extends State<_Block> {
  /// First tap to third tap. A slower series starts over.
  static const _tripleTapWindow = Duration(milliseconds: 500);

  final GlobalKey _bodyKey = GlobalKey();
  Size _size = Size.zero;
  DateTime? _firstTapAt;
  int _taps = 0;
  int? _pointer;
  Offset? _down;
  bool _moved = false;

  /// Set once a press becomes a drag, so the finger lifting does not
  /// also count as a tap.
  bool _ignoreUp = false;

  void _rememberSize() {
    final box = _bodyKey.currentContext?.findRenderObject() as RenderBox?;
    if (!mounted || box == null || !box.hasSize) return;
    final next = box.size;
    if (next == _size) return;
    setState(() => _size = next);
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointer = event.pointer;
    _down = event.position;
    _moved = false;
    _ignoreUp = false;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final origin = _down;
    if (origin == null) return;
    if ((event.position - origin).distance > kTouchSlop) _moved = true;
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    final countIt = !_moved && !_ignoreUp;
    _pointer = null;
    _down = null;
    _moved = false;
    _ignoreUp = false;
    if (countIt) _registerTap();
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _down = null;
    _moved = false;
    _ignoreUp = false;
  }

  void _registerTap() {
    final now = DateTime.now();
    final started = _firstTapAt;
    if (started == null || now.difference(started) > _tripleTapWindow) {
      _firstTapAt = now;
      _taps = 1;
      return;
    }
    _taps += 1;
    if (_taps < 3) return;
    _firstTapAt = null;
    _taps = 0;
    HapticFeedback.lightImpact();
    widget.onHide(widget.id);
  }

  void _onDragStarted() {
    _ignoreUp = true;
    HapticFeedback.lightImpact();
  }

  Widget _body() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.paired)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: widget.fullWidthKey,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.mute,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => widget.onFullWidth(widget.id),
              child: const Text(
                "Full width",
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        widget.itemBuilder(widget.id, compact: widget.compact),
      ],
    );
  }

  Widget _feedback() {
    final width = _size.width > 0
        ? _size.width
        : MediaQuery.sizeOf(context).width;
    return Material(
      key: ClientWidgetBoard.dragFeedbackKey,
      color: Colors.transparent,
      child: SizedBox(
        width: width,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.gold, width: 1.5),
            boxShadow: const [
              BoxShadow(
                color: Color(0x73000000),
                blurRadius: 14,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: _body(),
        ),
      ),
    );
  }

  Widget _leftBehind() {
    final height = _size.height > 0 ? _size.height : null;
    return SizedBox(
      width: _size.width > 0 ? _size.width : null,
      height: height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.card.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.line),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _rememberSize());
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => details.data != widget.id,
      onAcceptWithDetails: (details) {
        final dragged = details.data;
        if (widget.canShare(dragged) && widget.canShare(widget.id)) {
          widget.onDrop(dragged, widget.id);
        } else {
          widget.onMove(dragged, widget.gapIndex);
        }
      },
      builder: (context, candidate, _) {
        String? dragged;
        for (final item in candidate) {
          if (item != null) {
            dragged = item;
            break;
          }
        }
        final pairing =
            dragged != null &&
            widget.canShare(dragged) &&
            widget.canShare(widget.id);
        final moving = dragged != null && !pairing;
        return AnimatedContainer(
          key: widget.itemKey,
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: pairing
                  ? AppColors.gold
                  : moving
                  ? AppColors.line
                  : Colors.transparent,
              width: pairing || moving ? 1.5 : 0,
            ),
          ),
          child: LongPressDraggable<String>(
            key: widget.dragKey,
            data: widget.id,
            delay: kLongPressTimeout,
            // The grabbed point stays under the finger. Anchoring on the
            // pointer instead pins the tile's top-left corner there, so the
            // rest of a full-width tile jumps away.
            dragAnchorStrategy: childDragAnchorStrategy,
            hapticFeedbackOnStart: false,
            onDragStarted: _onDragStarted,
            feedback: _feedback(),
            childWhenDragging: _leftBehind(),
            // Raw pointer events, so a button, link, or food entry inside
            // the block still receives its own tap.
            child: Listener(
              key: _bodyKey,
              behavior: HitTestBehavior.opaque,
              onPointerDown: _onPointerDown,
              onPointerMove: _onPointerMove,
              onPointerUp: _onPointerUp,
              onPointerCancel: _onPointerCancel,
              child: _body(),
            ),
          ),
        );
      },
    );
  }
}
