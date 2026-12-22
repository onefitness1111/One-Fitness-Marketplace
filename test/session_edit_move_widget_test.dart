import "package:flutter/gestures.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/schedule/booking_move_store.dart";
import "package:onefitness/features/trainer/schedule/day_view.dart";
import "package:onefitness/features/trainer/schedule/session_detail_sheet.dart";
import "package:onefitness/features/trainer/schedule/session_drag.dart";

void main() {
  const date = "2099-06-10";
  const five = 17 * 60;
  const six = 18 * 60;

  late BookingMoveStore previousStore;
  late MemoryBookingMoveStore store;

  Booking booking({
    required String id,
    required String clientId,
    required int slot,
  }) =>
      Booking(
        id: id,
        clientId: clientId,
        trainerId: "t1",
        date: date,
        slot: slot,
        sessionType: "semi-private",
        discipline: "personal-training",
        planId: "pack",
        durationMin: 60,
        locationName: "Main Studio",
      );

  ProviderContainer seeded(List<Booking> bookings) {
    final container = ProviderContainer();
    container.read(trainerAuthProvider.notifier).signIn("owner");
    container.read(trainersProvider.notifier).setAll([
      const Trainer(id: "t1", name: "Alex Rivera"),
    ]);
    container.read(trainerRosterProvider.notifier).setAll([
      const ClientInfo(id: "c1", name: "Tamara Cole"),
      const ClientInfo(id: "c2", name: "Marcus Lee"),
      const ClientInfo(id: "c3", name: "Dana Whitfield"),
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

  testWidgets("dragging a client chip onto another session moves only that client", (tester) async {
    final bookings = [
      booking(id: "b1", clientId: "c1", slot: five),
      booking(id: "b2", clientId: "c2", slot: five),
      booking(id: "b3", clientId: "c3", slot: six),
    ];
    store.bookings.addAll(bookings);
    final container = seeded(bookings);
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: DayView(date: date, onOpenClient: (_) {}, onPickDate: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text("Tamara"), findsOneWidget);
    expect(find.text("Marcus"), findsOneWidget);
    expect(find.text("Dana"), findsOneWidget);

    final gesture = await tester.startGesture(tester.getCenter(find.text("Tamara")));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 60));
    // Drop onto Dana's card. The 5:00 PM session also prints "6:00 PM" as
    // its end time, so aiming at that clock reading would miss the target.
    await gesture.moveTo(tester.getCenter(find.text("Dana")));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    final moved = container.read(allBookingsProvider);
    expect(moved.firstWhere((b) => b.id == "b1").slot, six);
    expect(moved.firstWhere((b) => b.id == "b1").planId, "pack");
    expect(moved.firstWhere((b) => b.id == "b2").slot, five);
    expect(moved.firstWhere((b) => b.id == "b3").slot, six);
    expect(find.textContaining("Moved Tamara Cole to 6:00 PM"), findsOneWidget);
    expect(find.text("Undo"), findsOneWidget);
  });

  testWidgets("Edit Session can change a session's time and duration", (tester) async {
    final bookings = [
      booking(id: "b1", clientId: "c1", slot: five),
      booking(id: "b2", clientId: "c2", slot: five),
    ];
    store.bookings.addAll(bookings);
    final container = seeded(bookings);
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Column(
                children: [
                  TextButton(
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
                  TextButton(
                    onPressed: () => performSessionEdit(
                      context,
                      ref,
                      group: container.read(allBookingsProvider),
                      toDate: date,
                      toSlot: six,
                      toDurationMin: 45,
                      toSessionType: "semi-private",
                      toDiscipline: "personal-training",
                      toLocationName: "Main Studio",
                    ),
                    child: const Text("Apply edit"),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text("Open session"));
    await tester.pumpAndSettle();
    expect(find.text("Edit Session"), findsOneWidget);
    expect(find.text("Edit / Move"), findsNWidgets(2));
    expect(find.byKey(const Key("sheet-drag-handle")), findsOneWidget);
    expect(find.byKey(const Key("sheet-close-button")), findsOneWidget);

    await tester.tap(find.text("Edit Session"));
    await tester.pumpAndSettle();
    expect(find.text("Save session"), findsOneWidget);
    expect(find.textContaining("Capacity follows the session type"), findsOneWidget);

    await tester.tap(find.byKey(const Key("sheet-close-button")).last);
    await tester.pumpAndSettle();
    if (find.text("Cancel session").evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key("sheet-close-button")));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text("Apply edit"));
    await tester.pumpAndSettle();

    final edited = container.read(allBookingsProvider);
    expect(edited.every((b) => b.slot == six), isTrue);
    expect(edited.every((b) => b.durationMin == 45), isTrue);
    expect(edited.every((b) => b.planId == "pack"), isTrue);
    expect(edited.map((b) => b.id).toSet(), {"b1", "b2"});
    expect(find.textContaining("Session updated"), findsOneWidget);
  });

  testWidgets("Edit / Move opens a sheet that can send one client to a new time", (tester) async {
    final bookings = [
      booking(id: "b1", clientId: "c1", slot: five),
      booking(id: "b2", clientId: "c2", slot: five),
    ];
    store.bookings.addAll(bookings);
    final container = seeded(bookings);
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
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
    await tester.tap(find.byKey(const Key("edit-move-client-b1")));
    await tester.pumpAndSettle();

    expect(find.text("Edit / Move Tamara Cole"), findsOneWidget);
    expect(find.text("Move to this time"), findsOneWidget);
    expect(find.textContaining("Moves only Tamara Cole"), findsOneWidget);
  });
}
