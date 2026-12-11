import "package:flutter/material.dart";

import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/session_threshold_copy.dart";

/// Last changed by a staff member, under the remaining-sessions field.
/// Owner only. A miss just leaves the line out.
class SessionAdjustmentNote extends StatefulWidget {
  const SessionAdjustmentNote({
    super.key,
    required this.clientId,
    required this.planId,
    required this.visible,
    this.stamp,
  });

  final String clientId;
  final String planId;
  final bool visible;

  /// Changes after a save so the line reloads.
  final Object? stamp;

  @override
  State<SessionAdjustmentNote> createState() => _SessionAdjustmentNoteState();
}

class _SessionAdjustmentNoteState extends State<SessionAdjustmentNote> {
  String? _line;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(SessionAdjustmentNote oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clientId != widget.clientId ||
        oldWidget.planId != widget.planId ||
        oldWidget.visible != widget.visible ||
        oldWidget.stamp != widget.stamp) {
      _load();
    }
  }

  Future<void> _load() async {
    if (!widget.visible) {
      if (mounted) setState(() => _line = null);
      return;
    }
    try {
      final row = await SupabaseService.latestSessionAdjustment(widget.clientId, widget.planId);
      if (!mounted) return;
      setState(() {
        _line = row == null ? null : lastChangedLine(row.name, row.when);
      });
    } catch (_) {
      if (mounted) setState(() => _line = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final line = _line;
    if (!widget.visible || line == null || line.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        line,
        style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.35),
      ),
    );
  }
}
