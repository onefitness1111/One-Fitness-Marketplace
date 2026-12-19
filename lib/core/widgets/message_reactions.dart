import "package:flutter/material.dart";

import "../../data/models/comm_message.dart";
import "chat_message_menu.dart";

export "chat_message_menu.dart";

/// Tap picks a heart. Long-press opens a compact menu with Copy, and with
/// heart, thumbs-up, and report when those actions apply.
Future<String?> showMessageActions(
  BuildContext context, {
  required bool canReport,
  bool canReact = true,
  String? copyText,
  Offset? pressPosition,
}) {
  return openChatMessageMenu(
    context,
    copyText: copyText,
    canReact: canReact,
    canReport: canReport,
    pressPosition: pressPosition,
  );
}

class ReactionMarks extends StatelessWidget {
  const ReactionMarks({super.key, required this.reactions});

  final List<MessageReaction> reactions;

  @override
  Widget build(BuildContext context) {
    if (reactions.isEmpty) return const SizedBox.shrink();
    final hearts = reactions.where((r) => r.reaction != "thumb").length;
    final thumbs = reactions.where((r) => r.reaction == "thumb").length;
    final parts = <String>[
      if (hearts > 0) hearts == 1 ? "❤️" : "❤️ $hearts",
      if (thumbs > 0) thumbs == 1 ? "👍" : "👍 $thumbs",
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(parts.join("  "), style: const TextStyle(fontSize: 12)),
    );
  }
}
