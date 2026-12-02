import "package:flutter_riverpod/flutter_riverpod.dart";

import "../models/boxing_program.dart";

/// Boxing programs saved for reuse. The phone keeps a copy after a save
/// so the next setup can load it even if the library read is slow.
class BoxingTemplatesNotifier extends Notifier<List<BoxingTemplate>> {
  @override
  List<BoxingTemplate> build() => const [];

  void setAll(List<BoxingTemplate> next) => state = next;

  void upsert(BoxingTemplate template) {
    state = [
      for (final existing in state)
        if (existing.id != template.id) existing,
      template,
    ];
  }
}

final boxingTemplatesProvider =
    NotifierProvider<BoxingTemplatesNotifier, List<BoxingTemplate>>(BoxingTemplatesNotifier.new);
