import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/programs/program_edit.dart";
import "package:onefitness/data/models/boxing_program.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";

void main() {
  ProgramDay day(String id, String title) => ProgramDay(id: id, title: title);

  final push = day("d1", "Push");
  final pull = day("d2", "Pull");
  final legs = day("d3", "Legs");
  final three = [push, pull, legs];
  final boxing = ProgramDay(
    id: "box",
    title: "Boxing",
    boxing: const BoxingProgram(totalRounds: 15, roundSeconds: 180, breakSeconds: 60),
  );

  SavedProgram split(List<ProgramDay> days, {String id = "p1", String status = "active", String? source, String? sourceLibraryId}) =>
      SavedProgram(
        id: id,
        name: "Push / Pull / Legs",
        status: status,
        source: source,
        programDays: days,
        sourceLibraryId: sourceLibraryId,
      );

  List<SavedProgram> libraryAfter(List<SavedProgram> library, SavedProgram? update) {
    if (update == null) return library;
    return [for (final entry in library) if (entry.id != update.id) entry, update];
  }

  group("save updates the same program", () {
    test("a second save keeps the id and does not add a library row", () {
      final program = split(three);
      final renamed = applyProgramEdit(
        programs: [program],
        library: [program],
        previousDays: three,
        nextDays: three,
        createIfMissing: true,
        publishLibrary: true,
        name: "Push / Pull / Legs",
        modifiedAt: "Dec 2, 4:08 PM",
      );

      expect(renamed.created, isFalse);
      expect(renamed.persistDays, isTrue);
      expect(renamed.persistPrograms, isTrue);
      expect(renamed.days, renamed.updated!.programDays);
      expect(renamed.programs, hasLength(1));
      expect(renamed.updated!.id, "p1");
      expect(renamed.libraryUpdate!.id, "p1");
      expect(libraryAfter([program], renamed.libraryUpdate), hasLength(1));
      expect(libraryAfter([program], renamed.libraryUpdate).single.modifiedAt, "Dec 2, 4:08 PM");
    });

    test("the first save creates one program and one library row", () {
      final created = applyProgramEdit(
        programs: const [],
        library: const [],
        previousDays: three,
        nextDays: three,
        createIfMissing: true,
        publishLibrary: true,
        name: "Push / Pull / Legs",
        newId: "p1",
      );

      expect(created.created, isTrue);
      expect(created.persistDays, isTrue);
      expect(created.persistPrograms, isTrue);
      expect(created.days, created.programs.single.programDays);
      expect(created.programs.single.id, "p1");
      expect(created.libraryUpdate!.id, "p1");
      expect(libraryAfter(const [], created.libraryUpdate), hasLength(1));
    });

    test("Save as new is the action that adds a program", () {
      final program = split(three);
      final created = applyProgramEdit(
        programs: [program],
        library: [program],
        previousDays: three,
        nextDays: three,
        createNew: true,
        publishLibrary: true,
        name: "Push / Pull / Legs (copy)",
        newId: "p2",
      );

      expect(created.created, isTrue);
      expect(created.persistDays, isTrue);
      expect(created.persistPrograms, isTrue);
      expect(created.days, created.updated!.programDays);
      expect(created.programs.map((p) => p.id), ["p1", "p2"]);
      expect(created.programs.first.programDays, hasLength(3));
      expect(created.libraryUpdate!.id, "p2");
      expect(libraryAfter([program], created.libraryUpdate).map((p) => p.id), ["p1", "p2"]);
    });
  });

  group("Close after Save", () {
    test("an empty day list does not replace the live split or the program", () {
      final program = split(three);
      final closed = applyProgramEdit(
        programs: [program],
        library: [program],
        previousDays: three,
        nextDays: const [],
      );

      expect(closed.persistDays, isFalse);
      expect(closed.persistPrograms, isFalse);
      expect(closed.days, hasLength(3));
      expect(closed.programs.single.programDays, hasLength(3));
      expect(closed.libraryUpdate, isNull);
      expect(
        shouldWriteProgramDays(existingNonEmpty: true, next: const [], allowEmpty: false),
        isFalse,
      );
    });

    test("a confirmed clear is the write that may empty the live split", () {
      final program = split(three);
      final cleared = applyProgramEdit(
        programs: [program],
        library: [program],
        previousDays: three,
        nextDays: const [],
        explicitClear: true,
      );

      expect(cleared.persistDays, isTrue);
      expect(cleared.days, isEmpty);
      expect(cleared.persistPrograms, isFalse);
      expect(cleared.programs.single.programDays, hasLength(3));
      expect(
        shouldWriteProgramDays(existingNonEmpty: true, next: const [], allowEmpty: true),
        isTrue,
      );
    });
  });

  group("days land on the current program", () {
    test("a 3-day program plus a boxing day is one program with 4 days", () {
      final program = split(three);
      final edited = applyProgramEdit(
        programs: [program],
        library: [program],
        previousDays: three,
        nextDays: [...three, boxing],
        modifiedAt: "Dec 2, 4:08 PM",
      );

      expect(edited.created, isFalse);
      expect(edited.programs, hasLength(1));
      expect(edited.programs.single.id, "p1");
      expect(edited.programs.single.programDays.map((d) => d.id), ["d1", "d2", "d3", "box"]);
      expect(edited.days, hasLength(4));
      expect(edited.libraryUpdate!.id, "p1");
      expect(edited.libraryUpdate!.programDays, hasLength(4));
      expect(libraryAfter([program], edited.libraryUpdate), hasLength(1));
    });

    test("a boxing day still appends when the live split was emptied", () {
      final program = split(three);
      final edited = applyProgramEdit(
        programs: [program],
        library: [program],
        previousDays: const [],
        nextDays: [boxing],
      );

      expect(edited.programs, hasLength(1));
      expect(edited.programs.single.id, "p1");
      expect(edited.programs.single.programDays.map((d) => d.title), ["Push", "Pull", "Legs", "Boxing"]);
      expect(edited.libraryUpdate!.programDays, hasLength(4));
      expect(libraryAfter([program], edited.libraryUpdate), hasLength(1));
    });

    test("removing a day updates that program", () {
      final program = split(three);
      final edited = applyProgramEdit(
        programs: [program],
        library: [program],
        previousDays: three,
        nextDays: [push, pull],
      );

      expect(edited.programs, hasLength(1));
      expect(edited.programs.single.id, "p1");
      expect(edited.programs.single.programDays.map((d) => d.id), ["d1", "d2"]);
    });

    test("editing a day keeps the id", () {
      final program = split(three);
      final edited = applyProgramEdit(
        programs: [program],
        library: [program],
        previousDays: three,
        nextDays: [push.copyWith(title: "Push A"), pull, legs],
      );

      expect(edited.programs.single.id, "p1");
      expect(edited.programs.single.programDays.first.title, "Push A");
      expect(edited.programs.single.programDays, hasLength(3));
    });

    test("the library row the program came from is the one that changes", () {
      final clientProgram = split(three, id: "client-copy", sourceLibraryId: "lib");
      final libraryRow = split(three, id: "lib");
      final edited = applyProgramEdit(
        programs: [clientProgram],
        library: [libraryRow],
        previousDays: three,
        nextDays: [...three, boxing],
      );

      expect(edited.programs.single.id, "client-copy");
      expect(edited.programs.single.programDays, hasLength(4));
      expect(edited.libraryUpdate!.id, "lib");
      expect(edited.libraryUpdate!.programDays, hasLength(4));
      expect(libraryAfter([libraryRow], edited.libraryUpdate).map((p) => p.id), ["lib"]);
    });
  });

  group("Review & Edit and Assign", () {
    test("Review & Edit saves an AI draft back to that draft", () {
      final active = split([day("a", "Active")], id: "active");
      final draft = split([push, pull], id: "draft", status: "draft", source: "ai");
      final edited = applyProgramEdit(
        programs: [active, draft],
        library: const [],
        previousDays: draft.programDays,
        nextDays: [...draft.programDays, boxing],
        preferredId: "draft",
      );

      expect(edited.created, isFalse);
      expect(edited.programs, hasLength(2));
      expect(edited.programs.first.id, "active");
      expect(edited.programs.first.programDays, hasLength(1));
      expect(edited.updated!.id, "draft");
      expect(edited.updated!.status, "draft");
      expect(edited.updated!.source, "ai");
      expect(edited.updated!.programDays, hasLength(3));
      expect(edited.libraryUpdate, isNull);
    });

    test("Assign loads a template the client already has instead of copying it", () {
      final template = split(three, id: "lib");
      final held = split(three, id: "client-copy");
      final assigned = assignLibraryProgram(programs: [held], template: template);

      expect(assigned.created, isFalse);
      expect(assigned.programs, hasLength(1));
      expect(assigned.program.id, "client-copy");
      expect(assigned.program.programDays, hasLength(3));
      expect(assigned.program.sourceLibraryId, "lib");

      final saved = applyProgramEdit(
        programs: assigned.programs,
        library: [template],
        previousDays: assigned.program.programDays,
        nextDays: [...three, boxing],
        preferredId: assigned.program.id,
        createIfMissing: true,
        publishLibrary: true,
      );
      expect(saved.programs, hasLength(1));
      expect(saved.updated!.id, "client-copy");
      expect(saved.updated!.programDays, hasLength(4));
      expect(saved.libraryUpdate!.id, "lib");
      expect(libraryAfter([template], saved.libraryUpdate), hasLength(1));
    });

    test("the first Assign uses the template id, and a second Assign does not add one", () {
      final template = split(three, id: "lib");
      final first = assignLibraryProgram(programs: const [], template: template);
      expect(first.created, isTrue);
      expect(first.programs.single.id, "lib");
      expect(first.program.programDays, hasLength(3));

      final second = assignLibraryProgram(programs: first.programs, template: template);
      expect(second.created, isFalse);
      expect(second.programs, hasLength(1));
      expect(second.program.id, "lib");
    });
  });
}
