import "dart:ui" show SemanticsRole;

import "package:flutter/material.dart";

import "../theme/app_colors.dart";
import "motion.dart";

/// A menu that scales out of the widget that opened it and back into that
/// widget on dismiss.
///
/// Drop-in for the fields these screens already pass to [PopupMenuButton].
/// Items are ordinary [PopupMenuItem]s, so choosing one still pops a value.
class OriginPopupMenuButton<T> extends StatelessWidget {
  const OriginPopupMenuButton({
    super.key,
    required this.itemBuilder,
    this.onSelected,
    this.tooltip,
    this.icon,
    this.child,
    this.enabled = true,
    this.color,
    this.shape,
    this.padding = const EdgeInsets.all(8),
    this.iconSize = 24,
    this.position = PopupMenuPosition.over,
    this.constraints,
  });

  final PopupMenuItemBuilder<T> itemBuilder;
  final PopupMenuItemSelected<T>? onSelected;
  final String? tooltip;
  final Widget? icon;
  final Widget? child;
  final bool enabled;
  final Color? color;
  final ShapeBorder? shape;
  final EdgeInsetsGeometry padding;
  final double iconSize;
  final PopupMenuPosition position;
  final BoxConstraints? constraints;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final items = itemBuilder(context);
    if (items.isEmpty) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final selected = await Navigator.of(context).push<T>(
      _OriginMenuRoute<T>(
        anchor: anchor,
        items: items,
        color: color ?? AppColors.card,
        shape:
            shape ??
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: AppColors.line),
            ),
        constraints: constraints,
        position: position,
        reducedMotion: MediaQuery.disableAnimationsOf(context),
      ),
    );
    if (selected != null) onSelected?.call(selected);
  }

  @override
  Widget build(BuildContext context) {
    if (child != null) {
      final control = InkWell(
        onTap: enabled ? () => _open(context) : null,
        borderRadius: BorderRadius.circular(10),
        child: child,
      );
      if (tooltip == null) return control;
      return Tooltip(message: tooltip!, child: control);
    }
    return IconButton(
      tooltip: tooltip ?? "Show menu",
      padding: padding,
      iconSize: iconSize,
      onPressed: enabled ? () => _open(context) : null,
      icon: icon ?? const Icon(Icons.more_vert),
    );
  }
}

class _OriginMenuRoute<T> extends PopupRoute<T> {
  _OriginMenuRoute({
    required this.anchor,
    required this.items,
    required this.color,
    required this.shape,
    required this.position,
    required this.reducedMotion,
    this.constraints,
  });

  final Rect anchor;
  final List<PopupMenuEntry<T>> items;
  final Color color;
  final ShapeBorder shape;
  final PopupMenuPosition position;
  final bool reducedMotion;
  final BoxConstraints? constraints;

  @override
  Duration get transitionDuration =>
      reducedMotion ? const Duration(milliseconds: 100) : motionMenu;

  @override
  Duration get reverseTransitionDuration => transitionDuration;

  @override
  bool get barrierDismissible => true;

  @override
  Color get barrierColor => const Color(0x52000000);

  @override
  String get barrierLabel => "Dismiss menu";

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final media = MediaQuery.of(context);
    return CustomSingleChildLayout(
      delegate: _MenuPosition(
        anchor: anchor,
        padding: media.padding,
        position: position,
      ),
      child: Semantics(
        role: SemanticsRole.menu,
        explicitChildNodes: true,
        child: Material(
          color: color,
          surfaceTintColor: Colors.transparent,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints:
                (constraints ??
                        const BoxConstraints(minWidth: 160, maxWidth: 280))
                    .copyWith(maxHeight: media.size.height * 0.7),
            child: SingleChildScrollView(
              child: IntrinsicWidth(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: items,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeOutCubic,
    );
    if (reducedMotion || MediaQuery.disableAnimationsOf(context)) {
      return FadeTransition(opacity: curved, child: child);
    }
    final size = MediaQuery.sizeOf(context);
    final alignment = Alignment(
      ((anchor.center.dx / size.width) * 2 - 1).clamp(-1.0, 1.0),
      ((anchor.center.dy / size.height) * 2 - 1).clamp(-1.0, 1.0),
    );
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        alignment: alignment,
        scale: Tween<double>(begin: 0.05, end: 1).animate(curved),
        child: child,
      ),
    );
  }
}

class _MenuPosition extends SingleChildLayoutDelegate {
  _MenuPosition({
    required this.anchor,
    required this.padding,
    required this.position,
  });

  final Rect anchor;
  final EdgeInsets padding;
  final PopupMenuPosition position;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints.loose(constraints.biggest);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    var left = anchor.left;
    if (left + childSize.width > size.width - 8) {
      left = size.width - 8 - childSize.width;
    }
    if (left < 8) left = 8;
    final below = position == PopupMenuPosition.under
        ? anchor.bottom + 4
        : anchor.top;
    var top = below;
    if (top + childSize.height > size.height - padding.bottom - 8) {
      top = anchor.top - 4 - childSize.height;
    }
    if (top < padding.top + 8) top = padding.top + 8;
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(covariant _MenuPosition oldDelegate) {
    return oldDelegate.anchor != anchor ||
        oldDelegate.padding != padding ||
        oldDelegate.position != position;
  }
}
