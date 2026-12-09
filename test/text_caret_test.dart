import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/widgets/app_text_field.dart";
import "package:onefitness/core/widgets/mini_field.dart";
import "package:onefitness/core/widgets/sync_controller_text.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/features/trainer/programs/program_builder_screen.dart";

const _title = "Shoulders, Chest & Arms Emphasis";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  test("syncControllerText keeps a caret that is not at the end", () {
    final controller = TextEditingController.fromValue(const TextEditingValue(
      text: _title,
      selection: TextSelection.collapsed(offset: 0),
    ));

    syncControllerText(controller, "A$_title");
    expect(controller.text, "A$_title");
    expect(controller.selection.extentOffset, 0);

    // The same letters coming back from a parent rebuild must not move it.
    syncControllerText(controller, "A$_title");
    expect(controller.selection.extentOffset, 0);

    controller.selection = const TextSelection.collapsed(offset: 1);
    syncControllerText(controller, "AB$_title");
    expect(controller.text, startsWith("AB"));
    expect(controller.selection.extentOffset, 1);
    controller.dispose();
  });

  test("syncControllerText clamps a selection that no longer fits", () {
    final controller = TextEditingController.fromValue(const TextEditingValue(
      text: "Hello",
      selection: TextSelection(baseOffset: 1, extentOffset: 4),
    ));
    syncControllerText(controller, "Hi");
    expect(controller.selection.baseOffset, 1);
    expect(controller.selection.extentOffset, 2);
    controller.dispose();
  });

  test("an unset caret lands at the end of the new text", () {
    final controller = TextEditingController(text: "Hi");
    syncControllerText(controller, "Hello");
    expect(controller.selection.extentOffset, "Hello".length);
    controller.dispose();
  });

  testWidgets("a field that echoes through syncControllerText inserts the next letter where the caret is", (tester) async {
    final host = GlobalKey<_EchoState>();
    await tester.pumpWidget(_Echo(key: host, initial: _title));

    final field = find.byType(TextField);
    await _placeCaret(tester, field, 0);
    await _insert(tester, field, "A");

    expect(_text(tester, field), "A$_title");
    expect(_caret(tester, field), 1);

    await _insert(tester, field, "B");
    expect(_text(tester, field), "AB$_title");
    expect(_caret(tester, field), 2);
    expect(host.currentState!.model, "AB$_title");
  });

  testWidgets("the program day title keeps the caret after the letter just typed", (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: ProgramBuilderScreen(
            libraryEntry: SavedProgram(
              id: "lib",
              name: "Split",
              status: "active",
              programDays: [
                ProgramDay(
                  id: "shoulders",
                  title: _title,
                  exercises: const [
                    ExercisePrescription(id: "press", name: "Overhead Press", sets: 3, reps: 8),
                    ExercisePrescription(id: "raise", name: "Lateral Raise", sets: 3, reps: 12),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    await tester.tap(find.text(_title));
    await tester.pump();
    expect(find.text("All days"), findsOneWidget);
    expect(find.text("Press and hold an exercise to drag it into place."), findsOneWidget);

    await tester.tap(find.byIcon(LucideIcons.edit3));
    await tester.pump();
    expect(find.text("Done"), findsOneWidget);

    final field = find.byWidgetPredicate(
      (w) => w is TextField && (w.controller?.text.contains("Shoulders") ?? false),
    );
    expect(field, findsOneWidget);

    await _placeCaret(tester, field, 0);
    await _insert(tester, field, "A");
    expect(_text(tester, field), "A$_title");
    expect(_caret(tester, field), 1);

    await _insert(tester, field, "B");
    expect(_text(tester, field), "AB$_title");
    expect(_caret(tester, field), 2);
  });

  testWidgets("a sets box keeps the caret when the parent stores the keystroke", (tester) async {
    await tester.pumpWidget(const _SetsHost());
    final field = find.byType(TextField);

    await _placeCaret(tester, field, 0);
    await _insert(tester, field, "1");
    expect(_text(tester, field), "120");
    expect(_caret(tester, field), 1);

    await _insert(tester, field, "9");
    expect(_text(tester, field), "1920");
    expect(_caret(tester, field), 2);
  });
}

String _text(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

int _caret(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.selection.extentOffset;

Future<void> _placeCaret(WidgetTester tester, Finder field, int offset) async {
  await tester.showKeyboard(field);
  final text = _text(tester, field);
  tester.testTextInput.updateEditingValue(TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: offset),
  ));
  await tester.pump();
}

Future<void> _insert(WidgetTester tester, Finder field, String chars) async {
  final controller = tester.widget<TextField>(field).controller!;
  final sel = controller.selection;
  final start = sel.start < 0 ? controller.text.length : sel.start;
  final end = sel.end < 0 ? start : sel.end;
  final next = controller.text.replaceRange(start, end, chars);
  tester.testTextInput.updateEditingValue(TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: start + chars.length),
  ));
  await tester.pump();
}

class _Echo extends StatefulWidget {
  const _Echo({super.key, required this.initial});

  final String initial;

  @override
  State<_Echo> createState() => _EchoState();
}

class _EchoState extends State<_Echo> {
  late final SyncedTextController _text;
  late String model;

  @override
  void initState() {
    super.initState();
    model = widget.initial;
    _text = SyncedTextController(model);
  }

  @override
  void didUpdateWidget(covariant _Echo oldWidget) {
    super.didUpdateWidget(oldWidget);
    _text.sync(model);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: TextField(
          controller: _text.controller,
          focusNode: _text.focusNode,
          onChanged: (v) => setState(() => model = v),
        ),
      ),
    );
  }
}

class _SetsHost extends StatefulWidget {
  const _SetsHost();

  @override
  State<_SetsHost> createState() => _SetsHostState();
}

class _SetsHostState extends State<_SetsHost> {
  String value = "20";

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: MiniField(
          label: "Sets",
          kind: FieldKind.integer,
          value: value,
          onChange: (v) => setState(() => value = v),
        ),
      ),
    );
  }
}
