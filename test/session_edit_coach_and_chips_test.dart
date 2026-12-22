import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/schedule/booking_move_store.dart";
import "package:onefitness/features/trainer/schedule/session_detail_sheet.dart";

void main() {
  const date = "2099-06-10";
  const five = 17 * 60;

  late BookingMoveStore previousStore;
  late MemoryBookingMoveStore store;

  Booking booking({required String id, required String clientId}) => Booking(
        id: id,
        clientId: clientId,
        trainerId: "t1",
        date: date,
        slot: five,
        sessionType: "semi-private",
        discipline: "personal-training",
        planId: "pack",
        durationMin: 60,
        locationName: "Main Studio",
      );

  ProviderContainer seeded(List<Booking> bookings) {
    final container = ProviderContainer();
    container.read(trainerAuthProvider.notifier).signIn("owner");
    container.read(trainersProvider.notifier).setAll(const [
      Trainer(id: "t1", name: "Chris Hale", coachName: "Coach Chris"),
      Trainer(id: "t2", name: "Pat Nguyen", coachName: "Coach Pat"),
    ]);
    container.read(trainerRosterProvider.notifier).setAll(const [
      ClientInfo(id: "c1", name: "Tamara Cole"),
      ClientInfo(id: "c2", name: "Marcus Lee"),
    ]);
    container.read(trainerClientRecordsProvider.notifier).setAll(const {});
    container.read(allBookingsProvider.notifier).setAll(bookings);
    container.read(blockedTimesProvider.notifier).setAll([]);
    return container;
  }

  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
    previousStore = bookingMoveStore;
    store = MemoryBookingMoveStore();
    bookingMoveStore = store;
  });

  tearDown(() {
    bookingMoveStore = previousStore;
  });

  Future<void> openEditSession(WidgetTester tester, ProviderContainer container) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.themeFor(ThemeMode.dark, Brightness.dark),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showSessionDetailSheet(
                  context,
                  ref,
                  trainerId: "t1",
                  date: date,
                  slot: five,
                  onOpenClient: (_) {},
                ),
                child: const Text("Open session"),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text("Open session"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Edit Session"));
    await tester.pumpAndSettle();
  }

  testWidgets("Edit Session selected chips keep dark text on the light selected pill", (tester) async {
    final bookings = [
      booking(id: "b1", clientId: "c1"),
      booking(id: "b2", clientId: "c2"),
    ];
    store.bookings.addAll(bookings);
    final container = seeded(bookings);
    addTearDown(container.dispose);

    await openEditSession(tester, container);

    expect(find.text("END TIME"), findsOneWidget);
    expect(find.text("DURATION"), findsNothing);

    final selected = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip)).where((c) => c.selected).toList();
    expect(selected, isNotEmpty);
    for (final chip in selected) {
      final label = chip.label as Text;
      expect(label.style?.color, AppColors.onGold);
      expect(label.style!.color!.computeLuminance(), lessThan(0.2), reason: "selected chip text must stay dark on the light pill");
      expect(chip.checkmarkColor, AppColors.onGold);
      expect(chip.selectedColor, AppColors.gold);
    }

    final idle = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip)).where((c) => !c.selected).toList();
    expect(idle, isNotEmpty);
    for (final chip in idle) {
      final label = chip.label as Text;
      expect(label.style?.color, AppColors.txt);
    }
  });

  testWidgets("Edit Session pre-selects the current coach and can reassign every booked row", (tester) async {
    final bookings = [
      booking(id: "b1", clientId: "c1"),
      booking(id: "b2", clientId: "c2"),
    ];
    store.bookings.addAll(bookings);
    final container = seeded(bookings);
    addTearDown(container.dispose);

    await openEditSession(tester, container);

    expect(find.text("COACH"), findsOneWidget);
    expect(find.text("Coach Chris"), findsOneWidget);

    await tester.tap(find.text("Coach Chris"));
    await tester.pumpAndSettle();
    expect(find.text("Search coaches…"), findsOneWidget);
    expect(find.text("Coach Pat"), findsOneWidget);

    await tester.tap(find.text("Coach Pat"));
    await tester.pumpAndSettle();
    expect(find.text("Coach Pat"), findsOneWidget);
    expect(find.text("Save session"), findsOneWidget);

    await tester.tap(find.text("Save session"));
    await tester.pumpAndSettle();

    final edited = container.read(allBookingsProvider);
    expect(edited, hasLength(2));
    expect(edited.every((b) => b.trainerId == "t2"), isTrue);
    expect(edited.every((b) => b.planId == "pack"), isTrue);
    expect(edited.map((b) => b.id).toSet(), {"b1", "b2"});
    expect(store.bookings.every((b) => b.trainerId == "t2"), isTrue);
  });
}
