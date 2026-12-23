import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/motion/swipe_to_confirm_slider.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";

/// Every production label on a swipe-to-confirm slider, including the
/// longest dynamic booking copy. Call sites span clients, coaches, owners.
const _productionLabels = <String>[
  "Confirm cancellation",
  "Add charge",
  "Record cash",
  "Take payment",
  "Send",
  "Charge",
  "Approve & Assign",
  "Buy now",
  "Sold out",
  "Pay now",
  "Save & end",
  "End workout",
  "Save session log",
  "Choose this plan",
  "Switch to this plan",
  "Buy package",
  "Subscribe",
  "Add this program",
  "Add this plan",
  "Confirm booking",
  "Pay \$12.00",
  "Pay for this session (\$150)",
  "Save Changes",
  "Save",
];

Widget _app(Widget child, {double width = 280}) {
  return MaterialApp(
    theme: AppTheme.current,
    home: Scaffold(
      body: Center(
        child: SizedBox(width: width, child: child),
      ),
    ),
  );
}

Finder get _fill => find.byKey(const Key("swipe-to-confirm-fill"));
Finder get _thumb => find.byKey(const Key("swipe-to-confirm-thumb"));
Finder get _track => find.byKey(const Key("swipe-to-confirm"));
Finder get _label => find.byKey(const Key("swipe-to-confirm-label"));

void _expectNoThumbLabelOverlap(WidgetTester tester) {
  final thumb = tester.getRect(_thumb);
  final label = tester.getRect(_label);
  expect(
    label.left,
    greaterThanOrEqualTo(thumb.right - 0.5),
    reason: "label must sit to the right of the resting thumb",
  );
  expect(label.overlaps(thumb), isFalse);
}

void _expectLabelFullyVisible(WidgetTester tester, String text) {
  final paragraph = tester.renderObject<RenderParagraph>(_label);
  expect(paragraph.text.toPlainText(), text);
  expect(paragraph.didExceedMaxLines, isFalse);
  final label = tester.getRect(_label);
  final track = tester.getRect(_track);
  expect(label.left, greaterThanOrEqualTo(track.left));
  expect(label.right, lessThanOrEqualTo(track.right + 0.5));
}

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));
  tearDown(() => AppColors.apply(AppPalette.dark));

  testWidgets("resting slider paints zero fill behind the thumb", (tester) async {
    await tester.pumpWidget(
      _app(
        SwipeToConfirmSlider(
          label: "Approve & Assign",
          onConfirmed: () {},
        ),
      ),
    );

    expect(tester.getSize(_fill).width, 0);
    expect(tester.getSize(_fill).height, SwipeToConfirmSliderState.trackHeight);
    _expectNoThumbLabelOverlap(tester);
  });

  testWidgets("fill appears only after a drag and clears when snapped home", (tester) async {
    await tester.pumpWidget(
      _app(
        SwipeToConfirmSlider(
          label: "Confirm booking",
          onConfirmed: () {},
        ),
      ),
    );

    expect(tester.getSize(_fill).width, 0);

    final track = tester.getRect(_track);
    final gesture = await tester.startGesture(track.center);
    await gesture.moveBy(const Offset(48, 0));
    await tester.pump();

    final draggedFill = tester.getRect(_fill);
    expect(draggedFill.width, greaterThan(0));
    expect(draggedFill.left, greaterThanOrEqualTo(track.left - 0.5));
    expect(draggedFill.right, lessThanOrEqualTo(track.right + 0.5));
    expect(draggedFill.top, greaterThanOrEqualTo(track.top - 0.5));
    expect(draggedFill.bottom, lessThanOrEqualTo(track.bottom + 0.5));

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    await tester.pump();

    expect(tester.getSize(_fill).width, 0);
    _expectNoThumbLabelOverlap(tester);
  });

  testWidgets("Approve & Assign stays fully readable at Programs card width", (tester) async {
    // iPhone 14 width 390, minus PlansTab 18px gutters and the 14px card pad.
    const cardInner = 390.0 - 36.0 - 28.0;
    await tester.pumpWidget(
      _app(
        SwipeToConfirmSlider(
          label: "Approve & Assign",
          onConfirmed: () {},
        ),
        width: cardInner,
      ),
    );

    _expectNoThumbLabelOverlap(tester);
    _expectLabelFullyVisible(tester, "Approve & Assign");
    final label = tester.getRect(_label);
    expect(label.width, greaterThan(110));
  });

  testWidgets("half-width track never lets the thumb cover the label", (tester) async {
    await tester.pumpWidget(
      _app(
        SwipeToConfirmSlider(
          label: "Approve & Assign",
          onConfirmed: () {},
        ),
        width: 160,
      ),
    );

    expect(tester.getSize(_fill).width, 0);
    _expectNoThumbLabelOverlap(tester);
    _expectLabelFullyVisible(tester, "Approve & Assign");
  });

  testWidgets("every production label clears the thumb at phone, dialog, and card widths", (tester) async {
    const widths = <double>[
      390.0 - 36.0, // padded phone page
      390.0 - 36.0 - 28.0, // AppCard / Programs card inner
      280.0, // AlertDialog content
      240.0, // compact dialog on a small phone
    ];

    for (final width in widths) {
      for (final label in _productionLabels) {
        await tester.pumpWidget(
          _app(
            SwipeToConfirmSlider(
              label: label,
              onConfirmed: () {},
            ),
            width: width,
          ),
        );

        expect(tester.getSize(_fill).width, 0, reason: "$label at $width rest fill");
        _expectNoThumbLabelOverlap(tester);
        _expectLabelFullyVisible(tester, label);
      }
    }
  });

  testWidgets("start-aligned parents still give the slider the full track width", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.current,
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwipeToConfirmSlider(
                  label: "Save session log",
                  onConfirmed: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(_track).width, 320);
    expect(tester.getSize(_fill).width, 0);
    _expectNoThumbLabelOverlap(tester);
    _expectLabelFullyVisible(tester, "Save session log");
  });
}
