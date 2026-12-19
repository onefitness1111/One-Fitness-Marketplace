import "package:flutter/material.dart";
import "package:flutter/services.dart";

import "../theme/app_colors.dart";
import "tap_highlight.dart";

/// Action ids returned by [showChatMessageMenu].
const chatCopyAction = "copy";
const chatHeartAction = "heart";
const chatThumbAction = "thumb";
const chatReportAction = "report";

/// True when [text] has something a person can paste.
bool chatMessageHasCopyText(String? text) => (text ?? "").trim().isNotEmpty;

/// Copies the full message body. Empty or missing text is left alone.
Future<bool> copyChatMessageText(String? text) async {
  if (!chatMessageHasCopyText(text)) return false;
  await Clipboard.setData(ClipboardData(text: text!));
  return true;
}

/// Brief confirmation after a successful copy. Uses the app card snackbar,
/// never a red warning.
void showChatCopiedSnackBar(BuildContext context, {required bool copied}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  final keyboard = MediaQuery.viewInsetsOf(context).bottom;
  messenger.showSnackBar(
    SnackBar(
      content: Text(copied ? "Copied" : "Nothing to copy"),
      duration: const Duration(seconds: 2),
      behavior: SnackBarBehavior.floating,
      margin: EdgeInsets.fromLTRB(16, 0, 16, 16 + keyboard),
    ),
  );
}

/// Compact popover next to the pressed bubble, like a right-click menu.
///
/// Stays above the keyboard when it is open. Copy is always listed; it is
/// disabled when there is no text to put on the clipboard.
Future<String?> showChatMessageMenu(
  BuildContext context, {
  required bool canCopy,
  bool canReact = false,
  bool canReport = false,
  Offset? pressPosition,
}) {
  final overlay = Overlay.of(context).context.findRenderObject();
  if (overlay is! RenderBox || !overlay.hasSize) {
    return Future<String?>.value();
  }

  final media = MediaQuery.of(context);
  final keyboard = media.viewInsets.bottom;
  final padding = media.padding;
  final size = overlay.size;

  Offset origin;
  if (pressPosition != null) {
    origin = overlay.globalToLocal(pressPosition);
  } else {
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      origin = box.localToGlobal(Offset.zero, ancestor: overlay);
    } else {
      origin = Offset(size.width / 2, size.height / 3);
    }
  }

  final minY = padding.top + 8;
  final maxY = size.height - keyboard - padding.bottom - 8;
  final x = origin.dx.clamp(8.0, size.width - 8);
  final y = origin.dy.clamp(minY, maxY < minY ? minY : maxY);

  return showMenu<String>(
    context: context,
    position: RelativeRect.fromLTRB(x, y, size.width - x, size.height - y),
    color: AppColors.card,
    surfaceTintColor: Colors.transparent,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: AppColors.line),
    ),
    items: [
      PopupMenuItem<String>(
        value: chatCopyAction,
        enabled: canCopy,
        child: Text(
          "Copy",
          style: TextStyle(color: canCopy ? AppColors.txt : AppColors.mute),
        ),
      ),
      if (canReact) ...[
        const PopupMenuItem<String>(
          value: chatHeartAction,
          child: Text("❤️  Heart"),
        ),
        const PopupMenuItem<String>(
          value: chatThumbAction,
          child: Text("👍  Thumbs up"),
        ),
      ],
      if (canReport)
        const PopupMenuItem<String>(
          value: chatReportAction,
          child: Text("Report"),
        ),
    ],
  );
}

/// Opens the hold menu, copies when Copy is chosen, and returns any other
/// action so the caller can react or report.
Future<String?> openChatMessageMenu(
  BuildContext context, {
  required String? copyText,
  bool canReact = false,
  bool canReport = false,
  Offset? pressPosition,
}) async {
  HapticFeedback.mediumImpact();
  final action = await showChatMessageMenu(
    context,
    canCopy: chatMessageHasCopyText(copyText),
    canReact: canReact,
    canReport: canReport,
    pressPosition: pressPosition,
  );
  if (!context.mounted || action == null) return null;
  if (action == chatCopyAction) {
    final copied = await copyChatMessageText(copyText);
    if (context.mounted) showChatCopiedSnackBar(context, copied: copied);
    return chatCopyAction;
  }
  return action;
}

/// Press-and-hold target for a chat bubble.
///
/// The bubble sits in the same tap group as the composer so a hold does
/// not dismiss the keyboard before the menu can open. A short tap still
/// reaches [onTap] (heart, and so on).
class ChatMessageHoldTarget extends StatelessWidget {
  const ChatMessageHoldTarget({
    super.key,
    required this.child,
    required this.copyText,
    this.onTap,
    this.canReact = false,
    this.canReport = false,
    this.onAction,
    this.borderRadius,
  });

  final Widget child;
  final String? copyText;
  final VoidCallback? onTap;
  final bool canReact;
  final bool canReport;
  final void Function(String action)? onAction;
  final BorderRadius? borderRadius;

  Future<void> _onHold(
    BuildContext context,
    LongPressStartDetails details,
  ) async {
    final action = await openChatMessageMenu(
      context,
      copyText: copyText,
      canReact: canReact,
      canReport: canReport,
      pressPosition: details.globalPosition,
    );
    if (action == null || action == chatCopyAction) return;
    onAction?.call(action);
  }

  @override
  Widget build(BuildContext context) {
    return TapRegion(
      groupId: EditableText,
      child: TapHighlight(
        onTap: onTap,
        onLongPressStart: (details) => _onHold(context, details),
        borderRadius: borderRadius,
        child: child,
      ),
    );
  }
}

/// Visible text for a squad message, including shared-progress cards.
String squadChatCopyText({
  required String type,
  String? text,
  String? shareKind,
  Map<String, dynamic>? payload,
}) {
  final body = (text ?? "").trim();
  if (type != "shared_progress") return text ?? "";
  if (body.isNotEmpty) return text!;
  switch (shareKind) {
    case "photo":
      return "Shared a progress photo";
    case "exercises":
      final exercises =
          (payload?["exercises"] as List?)?.whereType<String>().toList() ??
          const [];
      if (exercises.isEmpty) return "Shared lift progress";
      return "Shared lift progress: ${exercises.join(', ')}";
    case "measurements":
      return "Shared body progress";
    default:
      return "";
  }
}
