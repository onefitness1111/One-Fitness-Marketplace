import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/programs/exchange_exercise.dart";
import "package:onefitness/core/programs/rationale_queue.dart";
import "package:onefitness/core/supabase/supabase_service.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_def.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/providers/platform_settings_provider.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";

const _libraryCue = "Ribs down, drive the floor away.";
const _note = "Keep the elbows tucked.";

ExercisePrescription _curl({String? rationale, String? notes, bool notesByCoach = false}) {
  return ExercisePrescription(
    id: "slot",
    name: "EZ-bar curl",
    exerciseId: "ex-ez-bar-curl",
    group: "Biceps",
    sets: 3,
    reps: 12,
    rest: "90s",
    notes: notes,
    notesByCoach: notesByCoach,
    notesExerciseId: notesByCoach ? "ex-ez-bar-curl" : null,
    notesExerciseName: notesByCoach ? "EZ-bar curl" : null,
    rationale: rationale,
    rationaleExerciseId: rationale == null ? null : "ex-ez-bar-curl",
    rationaleExerciseName: rationale == null ? null : "EZ-bar curl",
  );
}

const _row = ExercisePrescription(
  id: "row",
  name: "Chest-supported row",
  exerciseId: "ex-row",
  rationale: "Upper back.",
  rationaleExerciseId: "ex-row",
  rationaleExerciseName: "Chest-supported row",
);

ClientRecord _client(ExercisePrescription curl) {
  final day = ProgramDay(id: "day-c", title: "Back & Biceps", exercises: [curl, _row]);
  return ClientRecord(
    id: "c",
    programDays: [
      ProgramDay(id: "day-c", title: "Back & Biceps", exercises: [curl, _row]),
    ],
    savedPrograms: [
      SavedProgram(id: "prog", name: "Week", status: "active", programDays: [day]),
      SavedProgram(
        id: "other",
        name: "Old block",
        status: "active",
        programDays: [
          ProgramDay(id: "day-c", title: "Back & Biceps", exercises: [curl, _row]),
        ],
      ),
    ],
  );
}

Widget _host({
  required ExercisePrescription exercise,
  required ClientRecord client,
  String? auth,
  bool coachCanEdit = true,
  List<ExerciseDef>? catalog,
  bool pending = false,
  void Function(ClientProgramCopy copy)? onSave,
}) {
  return ProviderScope(
    key: ValueKey("$auth|$coachCanEdit|$pending|${catalog?.length ?? 0}"),
    overrides: [
      if (auth != null) trainerAuthProvider.overrideWith(() => _Auth(auth)),
      if (!coachCanEdit)
        platformSettingsProvider.overrideWith(
          () => _Settings(const PlatformSettings().copyWith(coachCanEditClientWorkouts: false)),
        ),
      if (catalog != null) exerciseCatalogProvider.overrideWith(() => _Catalog(catalog)),
    ],
    child: MaterialApp(
      theme: AppTheme.themeFor(ThemeMode.dark, Brightness.dark),
      home: Scaffold(
        body: SingleChildScrollView(
          child: ExerciseSetGrid(
            exercise: exercise,
            client: client,
            sessionData: const {},
            onSetChange: (_, _, _, _) {},
            dayId: "day-c",
            programId: "prog",
            rationalePending: pending,
            onSaveCue: onSave,
          ),
        ),
      ),
    ),
  );
}

ExercisePrescription _on(List<ProgramDay> days) =>
    days.singleWhere((day) => day.id == "day-c").exercises.firstWhere((exercise) => exercise.id == "slot");

TextStyle? _spanStyle(WidgetTester tester, String needle) {
  final rich = tester.widget<RichText>(find.byWidgetPredicate(
    (widget) => widget is RichText && widget.text.toPlainText().contains(needle),
  ));
  TextStyle? walk(InlineSpan span) {
    if (span is TextSpan) {
      if ((span.text ?? "").contains(needle)) return span.style;
      for (final child in span.children ?? const <InlineSpan>[]) {
        final found = walk(child);
        if (found != null) return found;
      }
    }
    return null;
  }

  return walk(rich.text);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets("the library cues box stays hidden and the demo stays", (tester) async {
    AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    await tester.pumpWidget(_host(
      exercise: _curl(),
      client: _client(_curl()),
      catalog: const [
        ExerciseDef(
          id: "ex-ez-bar-curl",
          name: "EZ-bar curl",
          movementPattern: "Pull",
          primaryMuscle: "Biceps",
          cues: _libraryCue,
          videoPath: "curl-demo.mp4",
        ),
      ],
    ));
    await tester.pump();

    expect(find.text(_libraryCue), findsNothing);
    expect(find.text("CUES"), findsNothing);
    expect(find.text("Watch demo"), findsOneWidget);
  });

  testWidgets("CUES sits above the note, including while a line is being written", (tester) async {
    AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    await tester.pumpWidget(_host(exercise: _curl(rationale: _note), client: _client(_curl(rationale: _note))));
    await tester.pump();

    expect(find.text("CUES"), findsOneWidget);
    expect(find.text(_note), findsOneWidget);
    final heading = tester.widget<Text>(find.text("CUES"));
    expect(heading.style?.fontSize, 9.5);
    expect(heading.style?.color, AppColors.gold);
    expect(heading.style?.fontWeight, FontWeight.w800);
    expect(heading.style?.letterSpacing, 1);
    expect(tester.getTopLeft(find.text("CUES")).dy, lessThan(tester.getTopLeft(find.text(_note)).dy));
    final noteStyle = _spanStyle(tester, "elbows");
    expect(noteStyle?.fontStyle, FontStyle.italic);
    expect(noteStyle?.color, AppColors.mute);
    expect(find.byTooltip("Edit"), findsNothing);

    await tester.pumpWidget(_host(exercise: _curl(), client: _client(_curl()), pending: true));
    await tester.pump();
    expect(find.text("CUES"), findsOneWidget);
    expect(find.text("Writing a line…"), findsOneWidget);
    expect(tester.getTopLeft(find.text("CUES")).dy, lessThan(tester.getTopLeft(find.text("Writing a line…")).dy));
  });

  testWidgets("the edit control is shown to the owner and a permitted coach, and hidden from a client", (tester) async {
    AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final noted = _curl(rationale: _note);
    final blank = _curl();

    await tester.pumpWidget(_host(exercise: noted, client: _client(noted)));
    await tester.pump();
    expect(find.byTooltip("Edit"), findsNothing);
    expect(find.text("Add cues"), findsNothing);

    await tester.pumpWidget(_host(exercise: blank, client: _client(blank)));
    await tester.pump();
    expect(find.text("Add cues"), findsNothing);

    await tester.pumpWidget(_host(exercise: noted, client: _client(noted), auth: "owner"));
    await tester.pump();
    expect(find.byTooltip("Edit"), findsOneWidget);
    expect(find.text("Add cues"), findsNothing);

    await tester.pumpWidget(_host(exercise: blank, client: _client(blank), auth: "owner"));
    await tester.pump();
    expect(find.text("Add cues"), findsOneWidget);
    expect(find.text("CUES"), findsNothing);

    await tester.pumpWidget(_host(exercise: noted, client: _client(noted), auth: "coach-1"));
    await tester.pump();
    expect(find.byTooltip("Edit"), findsOneWidget);

    await tester.pumpWidget(_host(
      exercise: noted,
      client: _client(noted),
      auth: "coach-1",
      coachCanEdit: false,
    ));
    await tester.pump();
    expect(find.byTooltip("Edit"), findsNothing);
    expect(find.text("Add cues"), findsNothing);
    expect(find.text(_note), findsOneWidget);
  });

  testWidgets("saving a cue writes both copies and a later sentence cannot replace it", (tester) async {
    AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final saved = <ClientProgramCopy>[];
    final curl = _curl(rationale: _note);
    await tester.pumpWidget(_host(
      exercise: curl,
      client: _client(curl),
      auth: "owner",
      onSave: saved.add,
    ));
    await tester.pump();

    await tester.tap(find.byTooltip("Edit"));
    await tester.pumpAndSettle();
    expect(find.text("Cues"), findsOneWidget);
    await tester.enterText(find.byKey(const Key("exercise-cue-editor")), "  Squeeze at the top.  ");
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));
    final copy = saved.single;
    expect(copy.changed, isTrue);
    final live = _on(copy.programDays);
    final stored = _on(copy.savedPrograms.firstWhere((program) => program.id == "prog").programDays);
    final untouched = _on(copy.savedPrograms.firstWhere((program) => program.id == "other").programDays);
    expect(live.rationale, "Squeeze at the top.");
    expect(live.rationaleByCoach, isTrue);
    expect(live.rationaleExerciseId, "ex-ez-bar-curl");
    expect(stored.rationale, "Squeeze at the top.");
    expect(stored.rationaleByCoach, isTrue);
    expect(untouched.rationale, _note);
    expect(untouched.rationaleByCoach, isFalse);
    expect(
      copy.programDays.single.exercises.firstWhere((exercise) => exercise.id == "row").rationale,
      "Upper back.",
    );
    expect(withGeneratedRationale(live, "EZ-bar curl adds biceps work while the back is fresh."), same(live));
    expect(find.textContaining("Squeeze at the top."), findsOneWidget);

    final encoded = SupabaseService.exercisePrescriptionJson(stored);
    expect(encoded["rationaleByCoach"], isTrue);
    final roundTrip = SupabaseService.parseStoredRecord("client", {
      "programDays": [
        {
          "id": "day-c",
          "title": "Back & Biceps",
          "exercises": [encoded],
        },
      ],
      "savedPrograms": [
        {
          "id": "prog",
          "name": "Week",
          "status": "active",
          "programDays": [
            {
              "id": "day-c",
              "title": "Back & Biceps",
              "exercises": [encoded],
            },
          ],
        },
      ],
    });
    expect(roundTrip.programDays.single.exercises.single.rationale, "Squeeze at the top.");
    expect(roundTrip.programDays.single.exercises.single.rationaleByCoach, isTrue);
    expect(roundTrip.savedPrograms.single.programDays.single.exercises.single.rationaleByCoach, isTrue);

    await tester.tap(find.byTooltip("Edit"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key("exercise-cue-editor")), "   ");
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();

    final cleared = _on(saved.last.programDays);
    expect(cleared.rationale, isNull);
    expect(cleared.rationaleByCoach, isTrue);
    expect(withGeneratedRationale(cleared, "A new sentence for the curl."), same(cleared));
    expect(find.textContaining("Squeeze at the top."), findsNothing);
    expect(find.text("Add cues"), findsOneWidget);
    expect(find.text("CUES"), findsNothing);
  });
}

class _Auth extends TrainerAuthNotifier {
  _Auth(this.who);
  final String who;
  @override
  String? build() => who;
}

class _Settings extends PlatformSettingsNotifier {
  _Settings(this.settings);
  final PlatformSettings settings;
  @override
  PlatformSettings build() => settings;
}

class _Catalog extends ExerciseCatalogNotifier {
  _Catalog(this.items);
  final List<ExerciseDef> items;
  @override
  List<ExerciseDef> build() => items;
}
