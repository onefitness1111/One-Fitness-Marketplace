import "package:flutter/material.dart";

import "button_to_progress.dart";
import "motion.dart";
import "skeleton_handoff.dart";

/// Chains button-to-progress, the program skeleton, and the handoff into
/// the loaded card. Workout and nutrition generation share this sequence.
class ProgramGenerationHandoff extends StatefulWidget {
  const ProgramGenerationHandoff({
    super.key,
    required this.running,
    required this.failed,
    required this.onPressed,
    required this.label,
    required this.skeletonKind,
    this.result,
    this.startedAt,
    this.full = true,
    this.ghost = false,
    this.showIdleButton = true,
    this.showButton = true,
  });

  final bool running;
  final bool failed;
  final VoidCallback? onPressed;
  final Widget label;
  final ProgramSkeletonKind skeletonKind;
  final Widget? result;
  final DateTime? startedAt;
  final bool full;
  final bool ghost;
  final bool showIdleButton;

  /// Training-tab actions already have their own button. Those flows still
  /// share the skeleton and the handoff.
  final bool showButton;

  @override
  State<ProgramGenerationHandoff> createState() =>
      _ProgramGenerationHandoffState();
}

enum _HandoffPhase { idle, loading, finishing, revealed, failed }

class _ProgramGenerationHandoffState extends State<ProgramGenerationHandoff> {
  late _HandoffPhase _phase = _initial(widget);
  bool _sawLoad = false;

  static _HandoffPhase _initial(ProgramGenerationHandoff w) {
    if (w.running) return _HandoffPhase.loading;
    if (w.failed) return _HandoffPhase.failed;
    if (w.result != null) return _HandoffPhase.revealed;
    return _HandoffPhase.idle;
  }

  @override
  void initState() {
    super.initState();
    _sawLoad = widget.running;
  }

  @override
  void didUpdateWidget(covariant ProgramGenerationHandoff oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.running && !oldWidget.running) {
      _sawLoad = true;
      setState(() => _phase = _HandoffPhase.loading);
      return;
    }
    if (!widget.running && oldWidget.running) {
      if (widget.failed) {
        setState(() => _phase = _HandoffPhase.failed);
        return;
      }
      if (reduceMotionOf(context)) {
        setState(() {
          _phase = widget.result != null ? _HandoffPhase.revealed : _HandoffPhase.idle;
        });
        return;
      }
      setState(() => _phase = _HandoffPhase.finishing);
      Future<void>.delayed(const Duration(milliseconds: 340), () {
        if (!mounted || _phase != _HandoffPhase.finishing) return;
        setState(() {
          _phase = widget.result != null ? _HandoffPhase.revealed : _HandoffPhase.idle;
        });
      });
      return;
    }
    if (widget.failed &&
        !widget.running &&
        _phase != _HandoffPhase.failed &&
        _phase != _HandoffPhase.finishing) {
      setState(() => _phase = _HandoffPhase.failed);
      return;
    }
    if (!widget.running &&
        !widget.failed &&
        widget.result != null &&
        _phase != _HandoffPhase.finishing &&
        _phase != _HandoffPhase.revealed) {
      setState(() => _phase = _HandoffPhase.revealed);
    }
    if (!widget.running &&
        !widget.failed &&
        widget.result == null &&
        _phase == _HandoffPhase.revealed) {
      setState(() => _phase = _HandoffPhase.idle);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loading =
        _phase == _HandoffPhase.loading || _phase == _HandoffPhase.finishing;
    final failed = widget.failed || _phase == _HandoffPhase.failed;
    final revealed = widget.result != null && _phase == _HandoffPhase.revealed;
    final buttonVisible =
        widget.showButton &&
        (widget.showIdleButton ||
            loading ||
            failed ||
            _phase == _HandoffPhase.idle);

    return Column(
      key: const Key("program-generation-handoff"),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (buttonVisible)
          ButtonToProgressBar(
            full: widget.full,
            ghost: widget.ghost,
            running: widget.running,
            failed: failed,
            startedAt: widget.startedAt,
            onPressed: widget.running ? null : widget.onPressed,
            child: widget.label,
          ),
        if (loading || (revealed && _sawLoad)) ...[
          if (buttonVisible) const SizedBox(height: 12),
          SkeletonHandoff(
            showResult: revealed,
            skeleton: ProgramCardSkeleton(kind: widget.skeletonKind),
            result: widget.result ?? const SizedBox.shrink(),
          ),
        ] else if (revealed)
          widget.result!,
      ],
    );
  }
}

/// Skeleton slot used when the generate button lives somewhere else.
class ProgramBuildPlaceholder extends StatefulWidget {
  const ProgramBuildPlaceholder({
    super.key,
    required this.running,
    required this.failed,
    required this.kind,
    required this.child,
  });

  final bool running;
  final bool failed;
  final ProgramSkeletonKind kind;
  final Widget child;

  @override
  State<ProgramBuildPlaceholder> createState() =>
      _ProgramBuildPlaceholderState();
}

class _ProgramBuildPlaceholderState extends State<ProgramBuildPlaceholder> {
  bool _sawLoad = false;
  bool _holding = false;

  @override
  void initState() {
    super.initState();
    _sawLoad = widget.running;
    _holding = widget.running;
  }

  @override
  void didUpdateWidget(covariant ProgramBuildPlaceholder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.running && !oldWidget.running) {
      setState(() {
        _sawLoad = true;
        _holding = true;
      });
    } else if (!widget.running && oldWidget.running) {
      if (widget.failed || reduceMotionOf(context)) {
        setState(() => _holding = false);
      } else {
        Future<void>.delayed(const Duration(milliseconds: 340), () {
          if (mounted) setState(() => _holding = false);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_holding) {
      return SkeletonHandoff(
        showResult: false,
        skeleton: ProgramCardSkeleton(kind: widget.kind),
        result: widget.child,
      );
    }
    if (_sawLoad && !widget.failed) {
      return SkeletonHandoff(
        showResult: true,
        skeleton: ProgramCardSkeleton(kind: widget.kind),
        result: widget.child,
      );
    }
    return widget.child;
  }
}
