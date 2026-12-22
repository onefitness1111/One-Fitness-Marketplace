import "package:flutter/material.dart";

import "../motion/tactile_press.dart";
import "../theme/app_colors.dart";
import "../widgets/tap_highlight.dart";

/// Inline markers stored in the existing chat text columns.
///
/// `**bold**`, `*italic*`, `__underline__`. Combinations nest, so
/// `***bold italic***`, `__**bold underline**__`, and `**__bold underline__**`
/// all render. Markers that are not a real pair stay in the string.
enum ChatInlineFormat { bold, italic, underline }

/// One run of text after the markers have been read.
class ChatFormatRun {
  const ChatFormatRun(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.underline = false,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool underline;

  ChatFormatRun copyWith({
    String? text,
    bool? bold,
    bool? italic,
    bool? underline,
  }) {
    return ChatFormatRun(
      text ?? this.text,
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ChatFormatRun &&
        other.text == text &&
        other.bold == bold &&
        other.italic == italic &&
        other.underline == underline;
  }

  @override
  int get hashCode => Object.hash(text, bold, italic, underline);

  @override
  String toString() =>
      "ChatFormatRun($text, bold: $bold, italic: $italic, underline: $underline)";
}

/// Reads [input] into styled runs. Unpaired `*`, `**`, and `__` stay as
/// literal characters, so `5 * 3`, `one_fitness_app`, and URLs keep every
/// character.
List<ChatFormatRun> parseChatFormatting(String input) {
  if (input.isEmpty) return const [];
  final parsed = _Parser(input).parse(0, closer: null, flags: const _Flags());
  return _mergeRuns(parsed.runs);
}

/// Drops formatting markers that [parseChatFormatting] would honour.
/// Stray asterisks, snake_case, and URL underscores stay put.
String stripChatFormatting(String text) {
  if (text.isEmpty) return text;
  final buffer = StringBuffer();
  for (final run in parseChatFormatting(text)) {
    buffer.write(run.text);
  }
  return buffer.toString();
}

/// Plain-text body for SMS, email, push, and staff alerts.
String chatOutboundPlainText(String text) => stripChatFormatting(text);

/// [TextSpan]s for [text], starting from [style].
List<InlineSpan> chatFormattingSpans(String text, TextStyle style) {
  final runs = parseChatFormatting(text);
  if (runs.isEmpty) {
    return [TextSpan(text: text, style: style)];
  }
  return [
    for (final run in runs)
      TextSpan(text: run.text, style: _styleFor(style, run)),
  ];
}

TextStyle _styleFor(TextStyle base, ChatFormatRun run) {
  TextDecoration? decoration = base.decoration;
  if (run.underline) {
    decoration = decoration == null || decoration == TextDecoration.none
        ? TextDecoration.underline
        : TextDecoration.combine([decoration, TextDecoration.underline]);
  }
  return base.copyWith(
    fontWeight: run.bold ? FontWeight.w700 : base.fontWeight,
    fontStyle: run.italic ? FontStyle.italic : base.fontStyle,
    decoration: decoration,
  );
}

/// Chat bubble body. Keeps the caller's colour, size, and height, and
/// paints bold / italic / underline from the stored markers.
class FormattedChatText extends StatelessWidget {
  const FormattedChatText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final resolved = style ?? DefaultTextStyle.of(context).style;
    return Text.rich(
      TextSpan(style: resolved, children: chatFormattingSpans(text, resolved)),
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow ?? TextOverflow.clip,
    );
  }
}

String chatFormatMarker(ChatInlineFormat format) {
  switch (format) {
    case ChatInlineFormat.bold:
      return "**";
    case ChatInlineFormat.italic:
      return "*";
    case ChatInlineFormat.underline:
      return "__";
  }
}

/// Wraps or unwraps the current selection, or inserts an empty pair and
/// parks the cursor between the markers.
TextEditingValue applyChatFormat(
  TextEditingValue value,
  ChatInlineFormat format,
) {
  final marker = chatFormatMarker(format);
  final text = value.text;
  var start = value.selection.start;
  var end = value.selection.end;
  if (!value.selection.isValid) {
    start = text.length;
    end = text.length;
  }
  if (start > end) {
    final swap = start;
    start = end;
    end = swap;
  }
  if (start < 0) start = 0;
  if (end < 0) end = 0;
  if (start > text.length) start = text.length;
  if (end > text.length) end = text.length;

  if (start == end) {
    final next = text.replaceRange(start, end, "$marker$marker");
    return TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + marker.length),
    );
  }

  final selected = text.substring(start, end);
  if (_selectionLooksWrapped(selected, marker, format)) {
    final inner = selected.substring(
      marker.length,
      selected.length - marker.length,
    );
    final next = text.replaceRange(start, end, inner);
    return TextEditingValue(
      text: next,
      selection: TextSelection(baseOffset: start, extentOffset: start + inner.length),
    );
  }

  if (_surroundedByMarker(text, start, end, marker, format)) {
    final next = text.replaceRange(end, end + marker.length, "").replaceRange(
          start - marker.length,
          start,
          "",
        );
    final newStart = start - marker.length;
    return TextEditingValue(
      text: next,
      selection: TextSelection(
        baseOffset: newStart,
        extentOffset: newStart + (end - start),
      ),
    );
  }

  final wrapped = "$marker$selected$marker";
  final next = text.replaceRange(start, end, wrapped);
  return TextEditingValue(
    text: next,
    selection: TextSelection(
      baseOffset: start + marker.length,
      extentOffset: start + marker.length + selected.length,
    ),
  );
}

bool _selectionLooksWrapped(
  String selected,
  String marker,
  ChatInlineFormat format,
) {
  if (selected.length < marker.length * 2) return false;
  if (!selected.startsWith(marker) || !selected.endsWith(marker)) return false;
  if (format == ChatInlineFormat.italic) {
    if (selected.startsWith("**") || selected.endsWith("**")) return false;
  }
  if (format == ChatInlineFormat.bold) {
    if (selected.startsWith("***") && selected.endsWith("***")) return false;
  }
  return true;
}

bool _surroundedByMarker(
  String text,
  int start,
  int end,
  String marker,
  ChatInlineFormat format,
) {
  if (start < marker.length || end + marker.length > text.length) return false;
  if (text.substring(start - marker.length, start) != marker) return false;
  if (text.substring(end, end + marker.length) != marker) return false;
  if (format == ChatInlineFormat.italic) {
    final before = start - marker.length;
    final after = end + marker.length;
    if (before > 0 && text[before - 1] == "*") return false;
    if (after < text.length && text[after] == "*") return false;
  }
  if (format == ChatInlineFormat.bold) {
    final before = start - marker.length;
    final after = end + marker.length;
    if (before > 0 && text[before - 1] == "*") return false;
    if (after < text.length && text[after] == "*") return false;
  }
  return true;
}

/// Compact B / I / U pills for a chat composer.
class ChatFormatToolbar extends StatelessWidget {
  const ChatFormatToolbar({
    super.key,
    required this.controller,
    this.focusNode,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;

  void _apply(ChatInlineFormat format) {
    controller.value = applyChatFormat(controller.value, format);
    focusNode?.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return TextFieldTapRegion(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          children: [
            _FormatPill(
              key: const Key("chat-format-bold"),
              label: "B",
              tooltip: "Bold",
              bold: true,
              onTap: () => _apply(ChatInlineFormat.bold),
            ),
            const SizedBox(width: 6),
            _FormatPill(
              key: const Key("chat-format-italic"),
              label: "I",
              tooltip: "Italic",
              italic: true,
              onTap: () => _apply(ChatInlineFormat.italic),
            ),
            const SizedBox(width: 6),
            _FormatPill(
              key: const Key("chat-format-underline"),
              label: "U",
              tooltip: "Underline",
              underline: true,
              onTap: () => _apply(ChatInlineFormat.underline),
            ),
          ],
        ),
      ),
    );
  }
}

class _FormatPill extends StatelessWidget {
  const _FormatPill({
    super.key,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.bold = false,
    this.italic = false,
    this.underline = false,
  });

  final String label;
  final String tooltip;
  final VoidCallback onTap;
  final bool bold;
  final bool italic;
  final bool underline;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: TactilePress.button(
        child: TapHighlight(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 28,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.line),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                height: 1,
                color: AppColors.txt,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                fontStyle: italic ? FontStyle.italic : FontStyle.normal,
                decoration:
                    underline ? TextDecoration.underline : TextDecoration.none,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Flags {
  const _Flags({
    this.bold = false,
    this.italic = false,
    this.underline = false,
  });

  final bool bold;
  final bool italic;
  final bool underline;

  _Flags withBold() => _Flags(bold: true, italic: italic, underline: underline);
  _Flags withItalic() =>
      _Flags(bold: bold, italic: true, underline: underline);
  _Flags withUnderline() =>
      _Flags(bold: bold, italic: italic, underline: true);
}

class _Opener {
  const _Opener(this.marker, this.apply);
  final String marker;
  final _Flags Function(_Flags flags) apply;
}

class _ParseOutcome {
  const _ParseOutcome(this.runs, this.index, this.closed);
  final List<ChatFormatRun> runs;
  final int index;
  final bool closed;
}

class _Parser {
  _Parser(this.source);
  final String source;

  _ParseOutcome parse(int start, {required String? closer, required _Flags flags}) {
    final runs = <ChatFormatRun>[];
    final buf = StringBuffer();
    var i = start;

    void flush() {
      if (buf.isEmpty) return;
      runs.add(
        ChatFormatRun(
          buf.toString(),
          bold: flags.bold,
          italic: flags.italic,
          underline: flags.underline,
        ),
      );
      buf.clear();
    }

    while (i < source.length) {
      if (closer != null && _closesAt(i, closer)) {
        flush();
        return _ParseOutcome(runs, i + closer.length, true);
      }

      final opener = _openerAt(i);
      if (opener != null) {
        final inner = parse(
          i + opener.marker.length,
          closer: opener.marker,
          flags: opener.apply(flags),
        );
        if (inner.closed && _runsHaveText(inner.runs)) {
          flush();
          runs.addAll(inner.runs);
          i = inner.index;
          continue;
        }
      }

      buf.write(source[i]);
      i += 1;
    }

    flush();
    return _ParseOutcome(runs, i, closer == null);
  }

  _Opener? _openerAt(int i) {
    if (_startsWith(i, "__") && _canOpen(i, "__")) {
      return _Opener("__", (flags) => flags.withUnderline());
    }
    final stars = _starRun(i);
    if (stars >= 3 && _canOpen(i, "***")) {
      return _Opener("***", (flags) => flags.withBold().withItalic());
    }
    if (stars >= 2 && _canOpen(i, "**")) {
      return _Opener("**", (flags) => flags.withBold());
    }
    if (stars >= 1 && _canOpen(i, "*")) {
      return _Opener("*", (flags) => flags.withItalic());
    }
    return null;
  }

  bool _canOpen(int i, String marker) {
    final after = i + marker.length;
    if (after >= source.length) return false;
    final next = source[after];
    if (_isSpace(next)) return false;
    if (marker == "*" && next == "*") return false;
    if (marker == "**" && next == "*") return false;
    return true;
  }

  bool _closesAt(int i, String closer) {
    if (!_startsWith(i, closer)) return false;
    if (i == 0) return false;
    if (_isSpace(source[i - 1])) return false;
    if (closer == "*") {
      if (i + 1 < source.length && source[i + 1] == "*") return false;
      if (source[i - 1] == "*") return false;
    }
    if (closer == "**") {
      // Leave a third star for a surrounding italic or bold-italic pair.
      if (i + 2 < source.length && source[i + 2] == "*" && _starRun(i) >= 3) {
        return false;
      }
    }
    if (closer == "__") {
      if (i + 2 < source.length && source[i + 2] == "_") return false;
    }
    return true;
  }

  bool _startsWith(int i, String marker) {
    if (i + marker.length > source.length) return false;
    return source.startsWith(marker, i);
  }

  int _starRun(int i) {
    var n = 0;
    while (i + n < source.length && source[i + n] == "*") {
      n += 1;
    }
    return n;
  }
}

bool _isSpace(String ch) => ch == " " || ch == "\n" || ch == "\t" || ch == "\r";

bool _runsHaveText(List<ChatFormatRun> runs) {
  for (final run in runs) {
    if (run.text.isNotEmpty) return true;
  }
  return false;
}

List<ChatFormatRun> _mergeRuns(List<ChatFormatRun> runs) {
  if (runs.isEmpty) return runs;
  final out = <ChatFormatRun>[runs.first];
  for (var i = 1; i < runs.length; i++) {
    final prev = out.last;
    final next = runs[i];
    if (prev.bold == next.bold &&
        prev.italic == next.italic &&
        prev.underline == next.underline) {
      out[out.length - 1] = prev.copyWith(text: prev.text + next.text);
    } else {
      out.add(next);
    }
  }
  return out;
}
