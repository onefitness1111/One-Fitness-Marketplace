import "package:flutter_riverpod/flutter_riverpod.dart";

/// The program Review & Edit or Assign just opened, so the builder saves
/// back to that id.
class ProgramEditFocus extends Notifier<({String clientId, String programId})?> {
  @override
  ({String clientId, String programId})? build() => null;

  void set(String clientId, String programId) => state = (clientId: clientId, programId: programId);
}

final programEditFocusProvider =
    NotifierProvider<ProgramEditFocus, ({String clientId, String programId})?>(ProgramEditFocus.new);
