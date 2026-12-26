import "../../data/models/saved_program.dart";

/// Keep one current active workout program. Approving or making a program
/// current archives every other active program. Drafts stay drafts.
List<SavedProgram> withSingleActiveProgram({
  required List<SavedProgram> programs,
  required String activeId,
}) {
  return [
    for (final program in programs)
      if (program.id == activeId)
        program.copyWith(status: "active")
      else if (program.status == "active")
        program.copyWith(status: "archived")
      else
        program,
  ];
}

/// True when more than one workout program is marked active.
bool hasMultipleActivePrograms(List<SavedProgram> programs) {
  return programs.where((p) => p.status == "active").length > 1;
}
