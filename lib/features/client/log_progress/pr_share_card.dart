import "package:flutter/material.dart";

import "../../../core/theme/app_colors.dart";
import "../../../core/utils/pr_increases.dart";
import "../../../core/widgets/app_buttons.dart";
import "../../../core/widgets/app_card.dart";
import "session_share_card.dart";

/// The client's "You hit new PRs" banner. Empty when nothing went up,
/// so a session that stayed level never prompts them.
class PrShareBanner extends StatelessWidget {
  const PrShareBanner({
    super.key,
    required this.lifts,
    this.clientFirstName,
    this.embedded = false,
  });

  final List<PrLift> lifts;
  final String? clientFirstName;

  /// History already has a card around the session. The dashboard uses
  /// its own card.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    if (lifts.isEmpty) return const SizedBox.shrink();
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          "You hit new PRs",
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 15,
            color: AppColors.txt,
          ),
        ),
        const SizedBox(height: 6),
        for (final lift in lifts)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              lift.line,
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: AppColors.txt,
              ),
            ),
          ),
        const SizedBox(height: 8),
        PrShareButton(lifts: lifts, clientFirstName: clientFirstName),
      ],
    );
    if (embedded) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
        child: body,
      );
    }
    return AppCard(borderColor: shareCardGold, child: body);
  }
}

class PrShareButton extends StatefulWidget {
  const PrShareButton({super.key, required this.lifts, this.clientFirstName});

  final List<PrLift> lifts;
  final String? clientFirstName;

  @override
  State<PrShareButton> createState() => _PrShareButtonState();
}

class _PrShareButtonState extends State<PrShareButton> {
  final _boundary = GlobalKey();
  bool _busy = false;

  Future<void> _open() async {
    if (widget.lifts.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: AppColors.line),
        ),
        contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        content: SingleChildScrollView(
          child: RepaintBoundary(
            key: _boundary,
            child: PrShareFace(
              lifts: widget.lifts,
              clientFirstName: widget.clientFirstName,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Close"),
          ),
          TextButton(
            onPressed: _busy ? null : () => _share(ctx),
            child: Text(_busy ? "Saving…" : "Share"),
          ),
        ],
      ),
    );
  }

  Future<void> _share(BuildContext origin) async {
    setState(() => _busy = true);
    try {
      await shareWidgetPng(
        boundaryKey: _boundary,
        origin: origin,
        filename: "one-fitness-prs.png",
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't open the share sheet.")),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.lifts.isEmpty) return const SizedBox.shrink();
    return BtnGhost(onPressed: _open, full: true, child: const Text("Share"));
  }
}

class PrShareFace extends StatelessWidget {
  const PrShareFace({super.key, required this.lifts, this.clientFirstName});

  final List<PrLift> lifts;
  final String? clientFirstName;

  @override
  Widget build(BuildContext context) {
    return ShareCardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ShareCardBrand(),
          const SizedBox(height: 14),
          if (clientFirstName != null && clientFirstName!.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                clientFirstName!.trim(),
                style: const TextStyle(
                  color: shareCardGold,
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ),
          const Text(
            "You hit new PRs",
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 18,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 12),
          for (final lift in lifts)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                lift.line,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                  height: 1.3,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
