import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/widgets/app_card.dart";
import "package:onefitness/core/widgets/app_text_field.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/features/trainer/schedule/client_search_picker.dart";
import "package:onefitness/features/trainer/schedule/coach_search_picker.dart";

/// iPhone Dynamic Island / status bar inset. A ListView with no padding
/// copies this into its scroll padding, which opens a gap under the search
/// field when the picker sits in a bottom sheet.
const _iphoneTopInset = 59.0;

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  testWidgets("ClientSearchPicker keeps the first client flush under the search field with a 59pt top inset", (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: _iphoneTopInset),
            ),
            child: Scaffold(
              body: ClientSearchPicker(
                roster: const [
                  ClientInfo(id: "c1", name: "Alex Rivera"),
                  ClientInfo(id: "c2", name: "Sam Patel"),
                ],
                onSelect: (_) {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text("Search clients…"), findsOneWidget);
    expect(find.text("Alex Rivera"), findsOneWidget);
    _expectZeroListTopInset(tester);
    _expectSearchToFirstItemGap(tester, designedGap: 10);
  });

  testWidgets("CoachSearchPicker keeps the first coach flush under the search field with a 59pt top inset", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            padding: EdgeInsets.only(top: _iphoneTopInset),
          ),
          child: Scaffold(
            body: CoachSearchPicker(
              trainers: const [
                Trainer(id: "t1", name: "Chris Hale", coachName: "Coach Chris"),
                Trainer(id: "t2", name: "Pat Nguyen", coachName: "Coach Pat"),
              ],
              onSelect: (_) {},
            ),
          ),
        ),
      ),
    );

    expect(find.text("Search coaches…"), findsOneWidget);
    expect(find.text("Coach Chris"), findsOneWidget);
    _expectZeroListTopInset(tester);
    _expectSearchToFirstItemGap(tester, designedGap: 6);
  });
}

void _expectZeroListTopInset(WidgetTester tester) {
  final list = tester.widget<ListView>(find.byType(ListView));
  expect(list.padding, EdgeInsets.zero);

  final listTop = tester.getTopLeft(find.byType(ListView)).dy;
  final firstItemTop = tester.getTopLeft(find.byType(AppCard).first).dy;
  expect(firstItemTop, closeTo(listTop, 0.5), reason: "first row should sit at the top of the list, not below a safe-area inset");
}

void _expectSearchToFirstItemGap(WidgetTester tester, {required double designedGap}) {
  final searchBottom = tester.getBottomLeft(find.byType(AppField)).dy;
  final firstItemTop = tester.getTopLeft(find.byType(AppCard).first).dy;
  final gap = firstItemTop - searchBottom;
  expect(gap, closeTo(designedGap, 1), reason: "gap should be the spacer under the search field, not the spacer plus the 59pt status-bar inset");
  expect(gap, lessThan(_iphoneTopInset), reason: "the status-bar inset must not appear between the search field and the first row");
}
