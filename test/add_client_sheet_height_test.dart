import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/date_utils.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/schedule/add_manual_booking_sheet.dart";
import "package:onefitness/features/trainer/schedule/client_search_picker.dart";
import "package:onefitness/features/trainer/schedule/session_detail_sheet.dart";

/// The compact client list is 260pt. The sheet around it used to stretch to
/// most of the screen and leave a large empty band under that list.
void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets("Add a client sheet hugs the compact list", (tester) async {
    await _openAddClient(tester);

    expect(find.text("Add a client"), findsOneWidget);
    expect(find.text("Search clients…"), findsOneWidget);
    expect(find.byType(ClientSearchPicker), findsOneWidget);
    expect(find.text("Alex Rivera"), findsOneWidget);

    _expectHugsContent(tester, find.byType(ClientSearchPicker));

    await tester.drag(
      find.descendant(of: find.byType(ClientSearchPicker), matching: find.byType(ListView)),
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();
    expect(find.text("Sam Patel"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("Add a client sheet stays above the keyboard", (tester) async {
    await _openAddClient(tester);

    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();

    final screenHeight = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final search = tester.getRect(find.text("Search clients…"));
    expect(search.bottom, lessThan(screenHeight - 280 + 1));
    _expectHugsContent(tester, find.byType(ClientSearchPicker), keyboard: 280);
  });

  testWidgets("booking client picker sheet hugs the compact list", (tester) async {
    await _setPhone(tester);
    final container = _seed();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: _reduceMotion,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: TextButton(
                  onPressed: () => showAddManualBookingSheet(
                    context,
                    ref,
                    initialDate: _futureDate(),
                  ),
                  child: const Text("Book"),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text("Book"));
    await tester.pumpAndSettle();

    expect(find.text("BOOK A SESSION"), findsOneWidget);
    expect(find.byType(ClientSearchPicker), findsOneWidget);
    _expectHugsContent(tester, find.byType(ClientSearchPicker));
  });
}

Future<void> _openAddClient(WidgetTester tester) async {
  await _setPhone(tester);
  final container = _seed();
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder: _reduceMotion,
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => Center(
              child: TextButton(
                onPressed: () => showSessionDetailSheet(
                  context,
                  ref,
                  trainerId: "t1",
                  date: _futureDate(),
                  slot: 17 * 60,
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
  await tester.tap(find.text("Open session"));
  await tester.pumpAndSettle();
  await tester.tap(find.text("Add a client"));
  await tester.pumpAndSettle();
}

void _expectHugsContent(WidgetTester tester, Finder content, {double keyboard = 0}) {
  final screenHeight = tester.view.physicalSize.height / tester.view.devicePixelRatio;
  final sheet = tester.getRect(_sheetMaterial());
  final body = tester.getRect(content);

  expect(sheet.height, lessThan(screenHeight * 0.75), reason: "sheet should not keep the old tall empty band");
  expect(sheet.bottom, closeTo(screenHeight, 1.5));
  expect(sheet.bottom - keyboard - body.bottom, lessThan(36), reason: "no dead space under the compact list");
  expect(body.height, lessThan(400));
}

Finder _sheetMaterial() {
  return find.byWidgetPredicate(
    (widget) => widget is Material && widget.borderRadius == const BorderRadius.vertical(top: Radius.circular(16)),
  );
}

Future<void> _setPhone(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
}

Widget _reduceMotion(BuildContext context, Widget? child) {
  return MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: child!,
  );
}

String _futureDate() {
  final tomorrow = DateTime.now().add(const Duration(days: 1));
  return isoDate(tomorrow);
}

ProviderContainer _seed() {
  final container = ProviderContainer();
  container.read(trainerAuthProvider.notifier).signIn("t1");
  container.read(trainersProvider.notifier).setAll(const [
    Trainer(id: "t1", name: "Chris Hale", coachName: "Coach Chris"),
  ]);
  container.read(trainerRosterProvider.notifier).setAll(const [
    ClientInfo(id: "c1", name: "Jessica Sanmarti"),
    ClientInfo(id: "c2", name: "Alex Rivera"),
    ClientInfo(id: "c3", name: "Blair Chen"),
    ClientInfo(id: "c4", name: "Casey Nguyen"),
    ClientInfo(id: "c5", name: "Drew Okonkwo"),
    ClientInfo(id: "c6", name: "Eden Walsh"),
    ClientInfo(id: "c7", name: "Finley Brooks"),
    ClientInfo(id: "c8", name: "Gray Molina"),
    ClientInfo(id: "c9", name: "Harper Singh"),
    ClientInfo(id: "c10", name: "Sam Patel"),
  ]);
  container.read(trainerClientRecordsProvider.notifier).setAll(const {});
  container.read(allBookingsProvider.notifier).setAll([
    Booking(
      id: "b1",
      clientId: "c1",
      trainerId: "t1",
      date: _futureDate(),
      slot: 17 * 60,
      sessionType: "one-on-one",
      discipline: "personal-training",
    ),
  ]);
  return container;
}
