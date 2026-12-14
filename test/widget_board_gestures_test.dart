import "package:flutter/gestures.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/models/widget_board.dart";
import "package:onefitness/features/client/hidden_widgets.dart";
import "package:onefitness/features/client/widget_board.dart";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  testWidgets("the instruction text says how to drag and how to hide", (
    tester,
  ) async {
    expect(
      WidgetLayoutHint.text,
      "Press and hold a tile to drag it. Triple tap a tile to hide it. Drop one on another to share a row.",
    );
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: WidgetLayoutHint())),
    );
    expect(find.text(WidgetLayoutHint.text), findsOneWidget);
    expect(find.byIcon(Icons.drag_handle), findsNothing);
  });

  testWidgets("a long press then a drag moves a tile", (tester) async {
    final board = await _pumpBoard(tester);
    expect(board.order, ["one", "two", "three"]);

    final start = tester.getCenter(find.text("one"));
    final gapY =
        tester.getBottomLeft(find.byKey(const Key("item-three"))).dy + 6;
    await _holdAndDrag(tester, start, Offset(start.dx, gapY));

    expect(board.order, ["two", "three", "one"]);
    expect(board.pairs, isEmpty);
    expect(board.hidden, isEmpty);
    expect(
      tester.getTopLeft(find.text("one")).dy,
      greaterThan(tester.getTopLeft(find.text("three")).dy),
    );
  });

  testWidgets("dropping one tile on another still shares the row", (
    tester,
  ) async {
    final board = await _pumpBoard(tester);
    final from = tester.getCenter(find.text("one"));
    final onto = tester.getCenter(find.text("two"));
    await _holdAndDrag(tester, from, onto);

    expect(board.pairs, [
      ["two", "one"],
    ]);
    expect(find.byKey(const Key("shared-row-two-one")), findsOneWidget);
    expect(find.text("Full width"), findsNWidgets(2));

    await tester.tap(find.byKey(const Key("full-one")));
    await tester.pump();
    expect(board.pairs, isEmpty);
    expect(find.byKey(const Key("shared-row-two-one")), findsNothing);
  });

  testWidgets("triple tap hides a tile and Show puts it back", (tester) async {
    final board = await _pumpBoard(tester);
    await _tapTimes(tester, find.text("two"), 3);

    expect(board.hidden, ["two"]);
    expect(find.text("two"), findsNothing);
    expect(find.text("Show two"), findsOneWidget);
    expect(
      tester.getTopLeft(find.text("HIDDEN WIDGETS")).dy,
      greaterThan(tester.getBottomLeft(find.text("three")).dy),
    );

    await tester.tap(find.text("Show two"));
    await tester.pump();
    expect(board.hidden, isEmpty);
    expect(find.text("two"), findsOneWidget);
  });

  testWidgets("single and double tap do not hide a tile", (tester) async {
    final board = await _pumpBoard(tester);
    await tester.tap(find.text("two"));
    await tester.pump();
    expect(board.hidden, isEmpty);
    expect(find.text("Show two"), findsNothing);

    await tester.tap(find.text("two"));
    await tester.pump();
    expect(board.hidden, isEmpty);
    expect(find.text("two"), findsOneWidget);
    expect(find.text("Show two"), findsNothing);

    await tester.tap(find.text("Open"));
    await tester.pump();
    expect(board.presses, 1);
    expect(board.hidden, isEmpty);
  });

  testWidgets("a press and hold does not hide a tile", (tester) async {
    final board = await _pumpBoard(tester);
    await tester.longPress(find.text("three"));
    await tester.pump();
    expect(board.hidden, isEmpty);
    expect(find.text("three"), findsOneWidget);
    expect(find.text("Show three"), findsNothing);
  });

  testWidgets("a lifted tile stays under the finger at the grab point", (
    tester,
  ) async {
    await _pumpBoard(tester);
    final tile = find.byKey(const Key("drag-one"));
    final origin = tester.getTopLeft(tile);
    final size = tester.getSize(tile);
    // Not the corner, so a top-left anchor would fail this check.
    final grabOffset = Offset(size.width * 0.62, size.height * 0.4);
    final pointer = origin + grabOffset;

    final gesture = await tester.startGesture(pointer);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 80));

    _expectFeedbackUnderFinger(tester, pointer, grabOffset, size);
    expect(tester.getTopLeft(tile), origin);

    const delta = Offset(36, -22);
    await gesture.moveBy(delta);
    await tester.pump();
    _expectFeedbackUnderFinger(tester, pointer + delta, grabOffset, size);

    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets("a lifted tile stays under the finger after the page scrolls", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pumpBoard(tester, tall: true);

    await tester.drag(find.text("two"), const Offset(0, -180));
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.pixels, greaterThan(20));

    final tile = find.byKey(const Key("drag-two"));
    final origin = tester.getTopLeft(tile);
    final size = tester.getSize(tile);
    final grabOffset = Offset(48, size.height * 0.7);
    final pointer = origin + grabOffset;
    final pixels = scrollable.position.pixels;

    final gesture = await tester.startGesture(pointer);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 80));

    _expectFeedbackUnderFinger(tester, pointer, grabOffset, size);
    expect(scrollable.position.pixels, pixels);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, pixels);
  });

  testWidgets("a swipe scrolls the page and does not move a tile", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final board = await _pumpBoard(tester, tall: true);

    await tester.drag(find.text("two"), const Offset(0, -200));
    await tester.pumpAndSettle();

    expect(board.order, ["one", "two", "three"]);
    expect(board.hidden, isEmpty);
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.pixels, greaterThan(20));
  });
}

class _BoardHandle {
  _BoardHandle(this.state);
  final _BoardState state;

  List<String> get order => state.order;
  List<String> get hidden => state.hidden;
  List<List<String>> get pairs => state.pairs;
  int get presses => state.presses;
}

class _Board extends StatefulWidget {
  const _Board({required this.tall});

  final bool tall;

  @override
  State<_Board> createState() => _BoardState();
}

class _BoardState extends State<_Board> {
  List<String> order = ["one", "two", "three"];
  List<String> hidden = [];
  List<List<String>> pairs = [];
  int presses = 0;

  List<String> get _visible => [
    for (final id in order)
      if (!hidden.contains(id)) id,
  ];

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final units = boardUnits(visible: visible, pairs: pairs);
    return MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const WidgetLayoutHint(),
              ClientWidgetBoard(
                units: units,
                canShare: (_) => true,
                itemBuilder: (id, {required compact}) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      key: Key("label-$id"),
                      height: 72,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(id),
                      ),
                    ),
                    if (id == "one")
                      TextButton(
                        key: const Key("inside-button"),
                        onPressed: () => setState(() => presses += 1),
                        child: const Text("Open"),
                      ),
                  ],
                ),
                onHide: (id) => setState(() => hidden = [...hidden, id]),
                onMove: (id, gap) {
                  final next = moveWidgetToGap(
                    order: order,
                    visible: visible,
                    pairs: pairs,
                    units: units,
                    id: id,
                    gapIndex: gap,
                  );
                  setState(() {
                    order = next.order;
                    pairs = next.pairs;
                  });
                },
                onDrop: (dragged, onto) {
                  final next = dropWidgetOnto(
                    order: order,
                    visible: visible,
                    pairs: pairs,
                    units: units,
                    dragged: dragged,
                    onto: onto,
                    canShare: (_) => true,
                  );
                  setState(() {
                    order = next.order;
                    pairs = next.pairs;
                  });
                },
                onFullWidth: (id) {
                  setState(() {
                    pairs = unpairWidget(
                      order: order,
                      pairs: pairs,
                      id: id,
                    ).pairs;
                  });
                },
                dragKey: (id) => Key("drag-$id"),
                itemKey: (id) => Key("item-$id"),
                fullWidthKey: (id) => Key("full-$id"),
              ),
              if (widget.tall) const SizedBox(height: 900),
              HiddenWidgetsList(
                ids: hidden,
                labelOf: (id) => id,
                showKeyFor: (id) => Key("show-$id"),
                onShow: (id) => setState(() {
                  hidden = [
                    for (final item in hidden)
                      if (item != id) item,
                  ];
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<_BoardHandle> _pumpBoard(
  WidgetTester tester, {
  bool tall = false,
}) async {
  final board = _Board(tall: tall);
  await tester.pumpWidget(board);
  await tester.pumpAndSettle();
  final state = tester.state<_BoardState>(find.byType(_Board));
  return _BoardHandle(state);
}

void _expectFeedbackUnderFinger(
  WidgetTester tester,
  Offset pointer,
  Offset grabOffset,
  Size size,
) {
  final feedback = find.byKey(ClientWidgetBoard.dragFeedbackKey);
  expect(feedback, findsOneWidget);
  final topLeft = tester.getTopLeft(feedback);
  final expected = pointer - grabOffset;
  expect(topLeft.dx, closeTo(expected.dx, 0.5));
  expect(topLeft.dy, closeTo(expected.dy, 0.5));
  final feedbackSize = tester.getSize(feedback);
  expect(feedbackSize.width, closeTo(size.width, 1));
  expect(feedbackSize.height, closeTo(size.height, 1));
}

Future<void> _holdAndDrag(WidgetTester tester, Offset from, Offset to) async {
  final gesture = await tester.startGesture(from);
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 80));
  await gesture.moveTo(to);
  await tester.pump(const Duration(milliseconds: 200));
  await gesture.up();
  await tester.pumpAndSettle();
}

Future<void> _tapTimes(WidgetTester tester, Finder finder, int times) async {
  for (var i = 0; i < times; i++) {
    await tester.tap(finder);
    await tester.pump(const Duration(milliseconds: 30));
  }
}
