import "package:flutter/widgets.dart";

/// Copies [newText] into [controller] without parking the caret at the end.
///
/// `controller.text = newText` always collapses the selection to an invalid
/// offset, and the field then jumps the caret to the end (or the start) of
/// the string. That is why typing at the front of a name inserts one letter
/// and then appends the rest.
///
/// Does nothing when the text already matches, so a parent that echoes the
/// keystroke back does not touch the caret. Otherwise the current selection
/// is kept and clamped into the new string. An invalid caret (a controller
/// that has not been placed yet) lands at the end.
void syncControllerText(TextEditingController controller, String newText) {
  if (controller.text == newText) return;
  final current = controller.selection;
  final TextSelection selection;
  if (!current.isValid) {
    selection = TextSelection.collapsed(offset: newText.length);
  } else {
    final max = newText.length;
    selection = TextSelection(
      baseOffset: current.baseOffset.clamp(0, max).toInt(),
      extentOffset: current.extentOffset.clamp(0, max).toInt(),
      affinity: current.affinity,
      isDirectional: current.isDirectional,
    );
  }
  controller.value = TextEditingValue(
    text: newText,
    selection: selection,
    composing: TextRange.empty,
  );
}

/// A [TextEditingController] that follows model text only while idle.
///
/// Create it in [State.initState] and [dispose] it in [State.dispose].
/// Call [sync] from [State.didUpdateWidget]. While [focusNode] has focus the
/// caret is left where the person is typing. When focus leaves, the model
/// text is copied in.
class SyncedTextController {
  SyncedTextController(String text)
      : controller = TextEditingController(text: text),
        focusNode = FocusNode(),
        _model = text {
    focusNode.addListener(_applyIfIdle);
  }

  final TextEditingController controller;
  final FocusNode focusNode;
  String _model;

  /// Remembers [text] and copies it in when the field is not focused.
  void sync(String text) {
    _model = text;
    _applyIfIdle();
  }

  void _applyIfIdle() {
    if (focusNode.hasFocus) return;
    syncControllerText(controller, _model);
  }

  void dispose() {
    focusNode.removeListener(_applyIfIdle);
    focusNode.dispose();
    controller.dispose();
  }
}
