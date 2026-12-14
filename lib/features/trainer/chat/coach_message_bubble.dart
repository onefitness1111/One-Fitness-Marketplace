import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/chat_channels.dart";
import "../../../core/widgets/message_reactions.dart";
import "../../../core/widgets/tap_highlight.dart";
import "../../../data/models/comm_message.dart";

String _timeOnly(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final ampm = d.hour < 12 ? "AM" : "PM";
  return "$h:${d.minute.toString().padLeft(2, "0")} $ampm";
}

/// One bubble in the coach's 1:1 chat. [smsNotice] is the small gray line
/// under the coach's own message: a "Not texted" note, or Sent / Delivered
/// by text / Not delivered on the latest outgoing text.
class CoachMessageBubble extends StatelessWidget {
  const CoachMessageBubble({super.key, required this.message, required this.isPending, this.onReact, this.smsNotice});
  final CommMessage message;
  final bool isPending;
  final String? smsNotice;
  final void Function(String reaction)? onReact;

  @override
  Widget build(BuildContext context) {
    final isMine = message.who == "trainer";
    final radius = BorderRadius.only(
      topLeft: const Radius.circular(14),
      topRight: const Radius.circular(14),
      bottomLeft: Radius.circular(isMine ? 14 : 4),
      bottomRight: Radius.circular(isMine ? 4 : 14),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        crossAxisAlignment: isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.76),
            child: TapHighlight(
              onTap: onReact == null ? null : () => onReact!("heart"),
              onLongPress: () async {
                final action = await showMessageActions(context, canReport: false);
                if (!context.mounted || action == null) return;
                if (action == "heart" || action == "thumb") onReact?.call(action);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                decoration: BoxDecoration(
                  color: isMine ? AppColors.gold : AppColors.card,
                  border: isMine ? null : Border.all(color: AppColors.line),
                  borderRadius: radius,
                ),
                child: Text(
                  message.text,
                  style: TextStyle(color: isMine ? AppColors.onGold : AppColors.txt, fontSize: 14, height: 1.35),
                ),
              ),
            ),
          ),
          ReactionMarks(reactions: message.reactions),
          const SizedBox(height: 3),
          isPending
              ? Text("Sending…", style: TextStyle(fontSize: 10.5, color: AppColors.mute, fontStyle: FontStyle.italic))
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_timeOnly(message.sentAt), style: TextStyle(fontSize: 10.5, color: AppColors.mute)),
                    if (message.channel != null) ...[
                      const SizedBox(width: 4),
                      _ChannelBadge(channel: message.channel!),
                    ],
                  ],
                ),
          if (!isPending && smsNotice != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                smsNotice!,
                style: TextStyle(fontSize: 10.5, color: AppColors.mute, fontStyle: FontStyle.italic),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChannelBadge extends StatelessWidget {
  const _ChannelBadge({required this.channel});

  /// As stored on the row: the comma-joined form, or one of the older
  /// single values — including the "sms" that sms-inbound writes for a
  /// client's texted reply. [decodeChannels] reads them all.
  final String channel;

  @override
  Widget build(BuildContext context) {
    final channels = decodeChannels(channel);
    final icons = <IconData>[
      if (channels.contains(ChatChannel.inapp)) LucideIcons.smartphone,
      if (channels.contains(ChatChannel.sms)) LucideIcons.messageSquare,
      if (channels.contains(ChatChannel.email)) LucideIcons.mail,
    ];
    if (icons.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final i in icons)
          Padding(padding: const EdgeInsets.only(left: 2), child: Icon(i, size: 9, color: AppColors.mute)),
      ],
    );
  }
}
