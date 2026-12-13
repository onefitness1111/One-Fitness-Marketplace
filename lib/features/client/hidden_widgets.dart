import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/theme/app_colors.dart";
import "../../core/widgets/app_buttons.dart";
import "../../core/widgets/app_card.dart";
import "../../core/widgets/section_label.dart";

/// One short line under the day toggle, and under Connected devices.
class WidgetLayoutHint extends StatelessWidget {
  const WidgetLayoutHint({super.key});

  static const text =
      "Press and hold a tile to drag it. Triple tap a tile to hide it. Drop one on another to share a row.";

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, height: 1.35, color: AppColors.mute),
      ),
    );
  }
}

/// The blocks a client has hidden, each with a way to put it back. Shown
/// at the bottom of the page when some blocks are still up, and inside
/// the sheet opened by [HiddenWidgetsPrompt].
class HiddenWidgetsList extends StatelessWidget {
  const HiddenWidgetsList({
    super.key,
    required this.ids,
    required this.labelOf,
    required this.onShow,
    required this.showKeyFor,
  });

  final List<String> ids;
  final String Function(String id) labelOf;
  final ValueChanged<String> onShow;
  final Key Function(String id) showKeyFor;

  @override
  Widget build(BuildContext context) {
    if (ids.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionLabel("Hidden widgets"),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final id in ids)
                ActionChip(
                  key: showKeyFor(id),
                  label: Text("Show ${labelOf(id)}"),
                  labelStyle: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.txt,
                  ),
                  backgroundColor: AppColors.card,
                  side: BorderSide(color: AppColors.line),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => onShow(id),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// What the page shows once every block is hidden. The button opens the
/// Hidden widgets list so each one can be put back.
class HiddenWidgetsPrompt extends StatelessWidget {
  const HiddenWidgetsPrompt({
    super.key,
    required this.onAdd,
    required this.buttonKey,
  });

  final VoidCallback onAdd;
  final Key buttonKey;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "Everything on this page is hidden.",
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            "Add a widget to put one back on this page.",
            style: TextStyle(fontSize: 12, height: 1.35, color: AppColors.mute),
          ),
          const SizedBox(height: 12),
          BtnGold(
            key: buttonKey,
            onPressed: onAdd,
            full: true,
            child: const Text("Add a widget"),
          ),
        ],
      ),
    );
  }
}

/// Opens the Hidden widgets list. [readIds] is read inside the sheet, so
/// the list shrinks as each block is put back. Keys here are not the same
/// as the list on the page, so both can be up at once.
Future<void> showHiddenWidgetsSheet({
  required BuildContext context,
  required List<String> Function(WidgetRef ref) readIds,
  required String Function(String id) labelOf,
  required void Function(WidgetRef ref, String id) onShow,
  required Key Function(String id) showKeyFor,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (sheetContext) {
      return Consumer(
        builder: (context, ref, _) {
          final ids = readIds(ref);
          if (ids.isEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (sheetContext.mounted) Navigator.of(sheetContext).maybePop();
            });
          }
          return SafeArea(
            child: SingleChildScrollView(
              key: const Key("hidden-widgets-sheet"),
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: AppColors.line,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  HiddenWidgetsList(
                    ids: ids,
                    labelOf: labelOf,
                    showKeyFor: showKeyFor,
                    onShow: (id) => onShow(ref, id),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}
