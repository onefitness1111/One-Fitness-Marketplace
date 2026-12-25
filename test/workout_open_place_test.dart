import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/live_log/live_log_store.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/features/shared/session_logger_view.dart";
import "package:onefitness/features/trainer/programs/program_builder_screen.dart";
import "package:shared_preferences/shared_preferences.dart";

/// Seven movements, so paging can land on exercise 3 of 7.
ClientRecord _person(String id) {
  return ClientRecord(
    id: id,
    savedPrograms: [
      SavedProgram(
        id: "prog-$id",
        name: "Strength",
        status: "active",
        programDays: [
          ProgramDay(
            id: "day-$id",
            title: "Push",
            exercises: [
              for (var i = 0; i < 7; i++)
                ExercisePrescription(id: "e$i-$id", name: "Move ${i + 1}", sets: 3, reps: 8),
            ],
          ),
        ],
      ),
    ],
  );
}

void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets("a fresh open after paging to exercise 3 shows exercise 1 at the top", (tester) async {
    await _size(tester, const Size(390, 844));
    final store = LiveLogStore();
    await tester.pumpWidget(_app(_logger(_person("view"), store: store, loggedBy: "client")));
    await _settle(tester);

    await _start(tester);
    expect(find.text("EXERCISE 1 OF 7"), findsOneWidget);
    expect(find.text("Move 1"), findsOneWidget);
    _expectTop(tester, "view");

    await _next(tester);
    await _next(tester);
    expect(find.text("EXERCISE 3 OF 7"), findsOneWidget);
    expect(find.text("Move 3"), findsOneWidget);
    expect(find.text("Move 1"), findsNothing);

    await tester.tap(find.text("Days"));
    await _settle(tester);
    await _start(tester);
    expect(find.text("EXERCISE 1 OF 7"), findsOneWidget);
    expect(find.text("Move 1"), findsOneWidget);
    expect(find.text("EXERCISE 3 OF 7"), findsNothing);
    _expectTop(tester, "view");
    _expectNameAndButtons(tester);

    // A brand-new open, even with the same log store, does not resume.
    await tester.pumpWidget(_app(_logger(
      _person("view"),
      store: store,
      loggedBy: "client",
      key: const ValueKey("fresh-open"),
    )));
    await _settle(tester);
    await _start(tester);
    expect(find.text("EXERCISE 1 OF 7"), findsOneWidget);
    expect(find.text("Move 1"), findsOneWidget);
    _expectTop(tester, "view");
    _expectNameAndButtons(tester);
  });

  testWidgets("viewing or editing never resumes a paged exercise", (tester) async {
    await _size(tester, const Size(390, 844));
    await tester.pumpWidget(_app(_logger(_person("edit"), loggedBy: "coach")));
    await _settle(tester);
    await _start(tester);
    await _next(tester);
    await _next(tester);
    expect(find.text("EXERCISE 3 OF 7"), findsOneWidget);

    await tester.tap(find.text("Full list"));
    await _settle(tester);
    // Full list is a compact overview. Shorten the surface so the day still
    // has somewhere to scroll before leaving, then confirm a fresh open
    // starts at the top.
    tester.view.physicalSize = const Size(390 * 3, 420 * 3);
    await tester.pump();
    final scroll = find.byKey(const ValueKey("workout-scroll-edit"));
    await tester.drag(scroll, const Offset(0, -280));
    await tester.pump();
    expect(_offset(tester, "edit"), greaterThan(40));

    await tester.ensureVisible(find.text("Days"));
    await tester.pump();
    await tester.tap(find.text("Days"));
    await _settle(tester);
    await _start(tester);
    expect(find.text("EXERCISE 3 OF 7"), findsNothing);
    expect(_offset(tester, "edit"), 0);
    // Full list stays the chosen layout, and it opens on the first exercise.
    final first = tester.getTopLeft(find.text("Move 1"));
    final third = tester.getTopLeft(find.text("Move 3"));
    expect(first.dy, lessThan(third.dy));
    expect(first.dy, lessThan(360));

    // The program editor opens a day at the top after the day list was scrolled.
    await tester.pumpWidget(_app(const _Editor()));
    await _settle(tester);
    final list = find.byKey(const ValueKey("program-editor-scroll"));
    await tester.drag(list, const Offset(0, -360));
    await tester.pump();
    expect(tester.widget<SingleChildScrollView>(list).controller!.offset, greaterThan(40));
    await tester.ensureVisible(find.text("Push"));
    await tester.pump();
    await tester.tap(find.text("Push"));
    await _settle(tester);
    final day = find.byKey(const ValueKey("program-day-scroll"));
    expect(tester.widget<SingleChildScrollView>(day).controller!.offset, 0);
    final bench = tester.getTopLeft(find.text("Bench Press"));
    expect(bench.dy, greaterThan(0));
    expect(bench.dy, lessThan(420));
  });

  testWidgets("a live session that switches client A to B to A keeps A's page", (tester) async {
    await _size(tester, const Size(390, 520));
    await tester.pumpWidget(_app(const _LiveSwitch()));
    await _settle(tester);

    await _start(tester);
    await _next(tester);
    await _next(tester);
    expect(find.text("EXERCISE 3 OF 7"), findsOneWidget);
    await tester.drag(find.text("EXERCISE 3 OF 7"), const Offset(0, -160));
    await tester.pump();
    final kept = _offset(tester, "a");
    expect(kept, greaterThan(20));

    await tester.tap(find.text("Client B"));
    await _settle(tester);
    await _start(tester);
    expect(find.text("EXERCISE 1 OF 7"), findsOneWidget);
    expect(find.text("Move 1"), findsOneWidget);
    _expectTop(tester, "b");
    await _next(tester);
    expect(find.text("EXERCISE 2 OF 7"), findsOneWidget);

    await tester.tap(find.text("Client A"));
    await _settle(tester);
    expect(find.text("EXERCISE 3 OF 7"), findsOneWidget);
    expect(find.text("Move 3"), findsOneWidget);
    expect(find.text("EXERCISE 1 OF 7"), findsNothing);
    expect(_offset(tester, "a"), closeTo(kept, 1));
  });
}

Widget _logger(ClientRecord client, {LiveLogStore? store, String loggedBy = "client", Key? key}) {
  return SessionLoggerView(
    key: key,
    client: client,
    loggedBy: loggedBy,
    liveSync: false,
    offerBoxingTimer: false,
    logStore: store,
    onSave: (_) async {},
  );
}

class _LiveSwitch extends StatefulWidget {
  const _LiveSwitch();

  @override
  State<_LiveSwitch> createState() => _LiveSwitchState();
}

class _LiveSwitchState extends State<_LiveSwitch> {
  String _active = "a";
  final List<String> _opened = ["a"];

  void _show(String id) {
    setState(() {
      if (!_opened.contains(id)) _opened.add(id);
      _active = id;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            TextButton(onPressed: () => _show("a"), child: const Text("Client A")),
            TextButton(onPressed: () => _show("b"), child: const Text("Client B")),
          ],
        ),
        Expanded(
          child: IndexedStack(
            index: _opened.indexOf(_active),
            sizing: StackFit.expand,
            children: [
              for (final id in _opened)
                _logger(_person(id), loggedBy: "coach"),
            ],
          ),
        ),
      ],
    );
  }
}

class _Editor extends StatelessWidget {
  const _Editor();

  @override
  Widget build(BuildContext context) {
    return ProgramBuilderScreen(
      libraryEntry: SavedProgram(
        id: "lib",
        name: "Split",
        status: "active",
        programDays: [
          ProgramDay(
            id: "push",
            title: "Push",
            exercises: const [
              ExercisePrescription(id: "bench", name: "Bench Press", sets: 3, reps: 8),
              ExercisePrescription(id: "press", name: "Overhead Press", sets: 3, reps: 8),
            ],
          ),
          for (var i = 0; i < 12; i++)
            ProgramDay(id: "d$i", title: "Extra $i", exercises: const [
              ExercisePrescription(id: "x", name: "Filler", sets: 3, reps: 8),
            ]),
        ],
      ),
    );
  }
}

Future<void> _size(WidgetTester tester, Size logical) async {
  tester.view.physicalSize = Size(logical.width * 3, logical.height * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app(Widget body) {
  return ProviderScope(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        );
      },
      home: Scaffold(backgroundColor: AppColors.bg, body: body),
    ),
  );
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _start(WidgetTester tester) async {
  await tester.tap(find.text("Start workout"));
  await _settle(tester);
}

Future<void> _next(WidgetTester tester) async {
  await tester.ensureVisible(find.text("Next"));
  await tester.pump();
  await tester.tap(find.text("Next"));
  await _settle(tester);
}

double _offset(WidgetTester tester, String clientId) {
  final view = tester.widget<SingleChildScrollView>(find.byKey(ValueKey("workout-scroll-$clientId")));
  return view.controller!.offset;
}

void _expectTop(WidgetTester tester, String clientId) {
  expect(_offset(tester, clientId), 0);
}

void _expectNameAndButtons(WidgetTester tester) {
  final view = tester.getRect(find.byKey(const ValueKey("workout-scroll-view")));
  final label = tester.getRect(find.text("EXERCISE 1 OF 7"));
  final name = tester.getRect(find.text("Move 1"));
  final previous = tester.getRect(find.text("Previous"));
  final next = tester.getRect(find.text("Next"));
  expect(label.top, greaterThanOrEqualTo(view.top));
  expect(label.bottom, lessThanOrEqualTo(view.bottom + 1));
  expect(name.top, greaterThanOrEqualTo(view.top));
  expect(name.bottom, lessThanOrEqualTo(view.bottom + 1));
  expect(previous.top, greaterThan(label.top));
  expect(next.top, greaterThan(label.top));
  expect(previous.bottom, lessThanOrEqualTo(view.bottom + 1));
  expect(next.bottom, lessThanOrEqualTo(view.bottom + 1));
}
