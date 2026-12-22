import "package:flutter/material.dart";

import "../theme/app_colors.dart";
import "motion.dart";

/// Left-to-right shimmer used on program-generation placeholders.
///
/// Reduce Motion holds a still surface block.
class ShimmerSweep extends StatefulWidget {
  const ShimmerSweep({super.key, required this.child});

  final Widget child;

  @override
  State<ShimmerSweep> createState() => _ShimmerSweepState();
}

class _ShimmerSweepState extends State<ShimmerSweep>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (reduceMotionOf(context)) {
      return KeyedSubtree(
        key: const Key("skeleton-shimmer"),
        child: widget.child,
      );
    }
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          return ShaderMask(
            key: const Key("skeleton-shimmer"),
            blendMode: BlendMode.srcATop,
            shaderCallback: (bounds) {
              final t = _c.value;
              return LinearGradient(
                begin: Alignment(-1.4 + 2.8 * t, 0),
                end: Alignment(-0.4 + 2.8 * t, 0),
                colors: [AppColors.line, AppColors.card, AppColors.line],
                stops: const [0.15, 0.5, 0.85],
              ).createShader(bounds);
            },
            child: child,
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// Rounded placeholder bar used inside program skeletons.
class SkeletonBone extends StatelessWidget {
  const SkeletonBone({
    super.key,
    this.width,
    this.height = 12,
    this.radius = 8,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.line,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

enum ProgramSkeletonKind { workout, nutrition }

/// Placeholder that matches the draft program card: title pill, tags, and
/// day or meal blocks.
class ProgramCardSkeleton extends StatelessWidget {
  const ProgramCardSkeleton({super.key, required this.kind});

  final ProgramSkeletonKind kind;

  @override
  Widget build(BuildContext context) {
    return ShimmerSweep(
      child: Container(
        key: const Key("program-skeleton"),
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.gold.withValues(alpha: 0.08),
          border: Border.all(color: AppColors.goldDim),
          borderRadius: BorderRadius.circular(12),
        ),
        child: kind == ProgramSkeletonKind.nutrition
            ? _nutrition()
            : _workout(),
      ),
    );
  }

  Widget _workout() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SkeletonBone(width: 168, height: 16, radius: 99),
        const SizedBox(height: 10),
        const Row(
          children: [
            SkeletonBone(width: 72, height: 18, radius: 99),
            SizedBox(width: 6),
            SkeletonBone(width: 88, height: 18, radius: 99),
            SizedBox(width: 6),
            SkeletonBone(width: 64, height: 18, radius: 99),
          ],
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _block(),
        ],
      ],
    );
  }

  Widget _nutrition() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SkeletonBone(width: 196, height: 16, radius: 99),
        const SizedBox(height: 10),
        const Row(
          children: [
            SkeletonBone(width: 80, height: 18, radius: 99),
            SizedBox(width: 6),
            SkeletonBone(width: 70, height: 18, radius: 99),
          ],
        ),
        const SizedBox(height: 12),
        _block(lines: 2),
        const SizedBox(height: 8),
        _block(lines: 2),
        const SizedBox(height: 8),
        const Row(
          children: [
            Expanded(child: SkeletonBone(height: 36, radius: 10)),
            SizedBox(width: 6),
            Expanded(child: SkeletonBone(height: 36, radius: 10)),
            SizedBox(width: 6),
            Expanded(child: SkeletonBone(height: 36, radius: 10)),
            SizedBox(width: 6),
            Expanded(child: SkeletonBone(height: 36, radius: 10)),
          ],
        ),
      ],
    );
  }

  Widget _block({int lines = 3}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SkeletonBone(width: 92, height: 10, radius: 99),
          const SizedBox(height: 8),
          const SkeletonBone(width: 140, height: 14, radius: 8),
          for (var i = 1; i < lines; i++) ...[
            const SizedBox(height: 6),
            SkeletonBone(
              width: i == lines - 1 ? 110 : double.infinity,
              height: 10,
              radius: 8,
            ),
          ],
        ],
      ),
    );
  }
}

/// Crossfades a skeleton bounding box into the loaded content.
class SkeletonHandoff extends StatefulWidget {
  const SkeletonHandoff({
    super.key,
    required this.showResult,
    required this.skeleton,
    required this.result,
  });

  final bool showResult;
  final Widget skeleton;
  final Widget result;

  @override
  State<SkeletonHandoff> createState() => _SkeletonHandoffState();
}

class _SkeletonHandoffState extends State<SkeletonHandoff>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: motionSkeletonHandoff,
    value: widget.showResult ? 1 : 0,
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _c,
    curve: Curves.easeInOut,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c.duration = reduceMotionOf(context)
        ? Duration.zero
        : motionSkeletonHandoff;
  }

  @override
  void didUpdateWidget(covariant SkeletonHandoff oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reduce = reduceMotionOf(context);
    _c.duration = reduce ? Duration.zero : motionSkeletonHandoff;
    if (widget.showResult && !oldWidget.showResult) {
      if (reduce) {
        _c.value = 1;
      } else {
        _c.forward();
      }
    } else if (!widget.showResult && oldWidget.showResult) {
      if (reduce) {
        _c.value = 0;
      } else {
        _c.reverse();
      }
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curve,
      builder: (context, _) {
        final t = reduceMotionOf(context) && widget.showResult
            ? 1.0
            : _curve.value;
        return Stack(
          alignment: Alignment.topCenter,
          children: [
            if (t < 1) Opacity(opacity: 1 - t, child: widget.skeleton),
            if (t > 0) Opacity(opacity: t, child: widget.result),
          ],
        );
      },
    );
  }
}
