import "package:flutter/material.dart";
import "package:flutter/services.dart";

import "../../core/theme/app_colors.dart";
import "../../data/models/widget_board.dart";

/// The client's movable blocks.
///
/// The handle starts a drag. Dropping on the gap between blocks moves one.
/// Dropping on another block shares the row, unless that block cannot
/// (the meal log). A press that stays on the block hides it. A shared row
/// has a Full width control that splits it again.
class ClientWidgetBoard extends StatelessWidget {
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

class _Block extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => details.data != id,
      onAcceptWithDetails: (details) {
        final dragged = details.data;
        if (canShare(dragged) && canShare(id)) {
          onDrop(dragged, id);
        } else {
          onMove(dragged, gapIndex);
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
        final pairing = dragged != null && canShare(dragged) && canShare(id);
        final moving = dragged != null && !pairing;
        return AnimatedContainer(
          key: itemKey,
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (paired)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: fullWidthKey,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.mute,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => onFullWidth(id),
                    child: const Text(
                      "Full width",
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.center,
                child: Draggable<String>(
                  data: id,
                  dragAnchorStrategy: pointerDragAnchorStrategy,
                  onDragStarted: () => HapticFeedback.mediumImpact(),
                  feedback: Material(
                    color: Colors.transparent,
                    child: Icon(
                      Icons.drag_handle,
                      color: AppColors.gold,
                      size: 28,
                    ),
                  ),
                  childWhenDragging: Icon(
                    Icons.drag_handle,
                    size: 20,
                    color: AppColors.line,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Icon(
                      Icons.drag_handle,
                      key: dragKey,
                      size: 20,
                      color: AppColors.mute,
                      semanticLabel: "Drag to move",
                    ),
                  ),
                ),
              ),
              GestureDetector(
                onLongPress: () {
                  HapticFeedback.mediumImpact();
                  onHide(id);
                },
                behavior: HitTestBehavior.translucent,
                child: itemBuilder(id, compact: compact),
              ),
            ],
          ),
        );
      },
    );
  }
}
