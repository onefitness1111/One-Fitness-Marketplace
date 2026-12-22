import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/motion/fluid_sheet.dart";
import "package:onefitness/core/motion/sheet_chrome.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/date_utils.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/schedule/session_detail_sheet.dart";

void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets("Semi-Private Coaching session sheet hugs two clients and stays dismissible", (tester) async {
    await _openSessionDetail(tester);

    expect(find.text("Semi-Private Coaching"), findsOneWidget);
    expect(find.text("Matthew Herrera"), findsOneWidget);
    expect(find.text("Jessica Sanmarti"), findsOneWidget);
    expect(find.text("Add a client"), findsOneWidget);
    expect(find.text("Cancel session"), findsOneWidget);
    expect(find.byKey(const Key("sheet-drag-handle")), findsOneWidget);
    expect(find.byKey(const Key("sheet-close-button")), findsOneWidget);

    final screen = _screen(tester);
    final sheet = tester.getRect(_sheetMaterial());
    final cancel = tester.getRect(find.text("Cancel session"));

    expect(sheet.height, lessThan(screen.height * 0.92), reason: "two-client session must not fill the screen");
    expect(sheet.height, lessThan(screen.height), reason: "sheet must not be full-screen");
    expect(sheet.top, greaterThanOrEqualTo(screen.paddingTop + 24 - 0.5), reason: "sheet stays below the status bar");
    expect(sheet.bottom, closeTo(screen.height, 1.5));
    expect(sheet.bottom - cancel.bottom, lessThan(80), reason: "no dead band under Cancel session");

    await tester.tap(find.byKey(const Key("sheet-close-button")));
    await tester.pumpAndSettle();
    expect(find.text("Cancel session"), findsNothing);

    await _openSessionDetail(tester, openOnly: true);
    await tester.tapAt(const Offset(195, 12));
    await tester.pumpAndSettle();
    expect(find.text("Cancel session"), findsNothing);

    await _openSessionDetail(tester, openOnly: true);
    await tester.drag(find.byKey(const Key("sheet-drag-handle")), const Offset(0, 240));
    await tester.pumpAndSettle();
    expect(find.text("Cancel session"), findsNothing);
  });

  testWidgets("showFluidSheet hugs a short child and clamps a tall child below the safe area", (tester) async {
    await _setPhone(tester, paddingTop: 59);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => showFluidSheet<void>(
                    context: context,
                    builder: (_) => const Padding(
                      padding: EdgeInsets.all(18),
                      child: Text("Short sheet"),
                    ),
                  ),
                  child: const Text("Open short"),
                ),
                TextButton(
                  onPressed: () => showFluidSheet<void>(
                    context: context,
                    builder: (_) => const SizedBox(
                      height: 2000,
                      width: double.infinity,
                      child: Text("Tall sheet"),
                    ),
                  ),
                  child: const Text("Open tall"),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text("Open short"));
    await tester.pumpAndSettle();
    expect(find.text("Short sheet"), findsOneWidget);
    expect(find.byKey(const Key("sheet-drag-handle")), findsOneWidget);
    expect(find.byKey(const Key("sheet-close-button")), findsOneWidget);

    final shortScreen = _screen(tester);
    final shortSheet = tester.getRect(_sheetMaterial());
    expect(shortSheet.height, lessThan(shortScreen.height * 0.4));
    expect(shortSheet.top, greaterThan(shortScreen.height * 0.5));
    expect(shortSheet.bottom, closeTo(shortScreen.height, 1.5));

    await tester.tap(find.byKey(const Key("sheet-close-button")));
    await tester.pumpAndSettle();
    expect(find.text("Short sheet"), findsNothing);

    await tester.tap(find.text("Open tall"));
    await tester.pumpAndSettle();
    expect(find.text("Tall sheet"), findsOneWidget);

    final tallScreen = _screen(tester);
    final tallSheet = tester.getRect(_sheetMaterial());
    final maxHeight = tallScreen.height - tallScreen.paddingTop - kSheetTopGap;
    expect(tallSheet.top, greaterThanOrEqualTo(tallScreen.paddingTop + kSheetTopGap - 0.5));
    expect(tallSheet.height, lessThanOrEqualTo(maxHeight + 0.5));
    expect(tallSheet.height, lessThanOrEqualTo(tallScreen.height * 0.90 + 0.5));
    expect(tallSheet.bottom, closeTo(tallScreen.height, 1.5));

    await tester.tapAt(Offset(tallScreen.width / 2, 8));
    await tester.pumpAndSettle();
    expect(find.text("Tall sheet"), findsNothing);
  });
}

class _Screen {
  const _Screen({required this.width, required this.height, required this.paddingTop});
  final double width;
  final double height;
  final double paddingTop;
}

_Screen _screen(WidgetTester tester) {
  final size = tester.view.physicalSize / tester.view.devicePixelRatio;
  final paddingTop = tester.view.padding.top / tester.view.devicePixelRatio;
  return _Screen(width: size.width, height: size.height, paddingTop: paddingTop);
}

Finder _sheetMaterial() {
  return find.byWidgetPredicate(
    (widget) => widget is Material && widget.borderRadius == const BorderRadius.vertical(top: Radius.circular(16)),
  );
}

Future<void> _setPhone(WidgetTester tester, {double paddingTop = 59}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  tester.view.padding = FakeViewPadding(top: paddingTop, bottom: 34);
  addTearDown(tester.view.reset);
}

Future<void> _openSessionDetail(WidgetTester tester, {bool openOnly = false}) async {
  if (!openOnly) {
    await _setPhone(tester);
    final container = _seed();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: TextButton(
                  onPressed: () => showSessionDetailSheet(
                    context,
                    ref,
                    trainerId: "t1",
                    date: _futureDate(),
                    slot: 16 * 60,
                    onOpenClient: (_) {},
                  ),
                  child: const Text("Open session"),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  await tester.tap(find.text("Open session"));
  await tester.pumpAndSettle();
}

String _futureDate() {
  final tomorrow = DateTime.now().add(const Duration(days: 1));
  return isoDate(tomorrow);
}

ProviderContainer _seed() {
  final date = _futureDate();
  final container = ProviderContainer();
  container.read(trainerAuthProvider.notifier).signIn("t1");
  container.read(trainersProvider.notifier).setAll(const [
    Trainer(id: "t1", name: "Chris Hale", coachName: "Coach Chris"),
  ]);
  container.read(trainerRosterProvider.notifier).setAll(const [
    ClientInfo(id: "c1", name: "Matthew Herrera"),
    ClientInfo(id: "c2", name: "Jessica Sanmarti"),
  ]);
  container.read(trainerClientRecordsProvider.notifier).setAll(const {});
  container.read(allBookingsProvider.notifier).setAll([
    Booking(
      id: "b1",
      clientId: "c1",
      trainerId: "t1",
      date: date,
      slot: 16 * 60,
      sessionType: "semi-private",
      discipline: "personal-training",
    ),
    Booking(
      id: "b2",
      clientId: "c2",
      trainerId: "t1",
      date: date,
      slot: 16 * 60,
      sessionType: "semi-private",
      discipline: "personal-training",
    ),
  ]);
  return container;
}
