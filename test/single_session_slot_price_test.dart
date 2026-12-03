import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/booking_utils.dart";
import "package:onefitness/core/utils/date_utils.dart";
import "package:onefitness/core/utils/session_places.dart";
import "package:onefitness/data/models/availability_block.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/membership_plan.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/platform_settings_provider.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/booking/booking_screen.dart";

const _priceLine = "\$45 single session";

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets("a client with no membership sees the single-session price", (
    tester,
  ) async {
    await _pump(
      tester,
      client: const ClientInfo(id: "client-none", name: "Sam"),
      bookings: [_pastBooking("client-none")],
      plans: const [],
    );

    expect(find.text(_priceLine), findsWidgets);
    _expectPriceStyle(tester);
    await _save(tester, "booking-no-access.png");
    await tester.ensureVisible(find.text(_priceLine).first);
    await tester.tap(find.text(_priceLine).first);
    await tester.pumpAndSettle();
    expect(find.text("Pay for this session ($_priceDollars)"), findsOneWidget);
  });

  testWidgets("a client with no sessions left sees the single-session price", (
    tester,
  ) async {
    const plan = MembershipPlan(
      id: "semi",
      name: "Semi-Private Membership",
      kind: PlanKind.membership,
      maxSessions: 1,
      allowedTypes: ["semi-private"],
    );
    await _pump(
      tester,
      client: const ClientInfo(
        id: "client-empty",
        name: "Sam",
        membershipPlanId: "semi",
        plans: [
          ClientPlanEnrollment(
            planId: "semi",
            status: "active",
            startDate: "2026-01-01",
          ),
        ],
      ),
      plans: const [plan],
      bookings: [
        Booking(
          id: "used",
          clientId: "client-empty",
          trainerId: "maya",
          date: isoToday(),
          slot: 0,
          sessionType: "semi-private",
          discipline: "personal-training",
          planId: "semi",
          attendanceStatus: "checked-in",
        ),
      ],
    );

    expect(find.text(_priceLine), findsWidgets);
    _expectPriceStyle(tester);
    await _save(tester, "booking-out-of-sessions.png");
  });

  testWidgets("a member with sessions left sees no single-session price", (
    tester,
  ) async {
    const plan = MembershipPlan(
      id: "semi",
      name: "Semi-Private Membership",
      kind: PlanKind.membership,
      maxSessions: 8,
      allowedTypes: ["semi-private"],
    );
    await _pump(
      tester,
      client: const ClientInfo(
        id: "client-member",
        name: "Sam",
        membershipPlanId: "semi",
        plans: [
          ClientPlanEnrollment(
            planId: "semi",
            status: "active",
            startDate: "2026-01-01",
          ),
        ],
      ),
      plans: const [plan],
      bookings: [_pastBooking("client-member")],
    );

    expect(find.text(_priceLine), findsNothing);
    expect(find.text("Maya"), findsWidgets);
    expect(find.textContaining("of 4 open"), findsWidgets);
    await _save(tester, "booking-member.png");
  });

  testWidgets("staff booking themselves do not see a single-session price", (
    tester,
  ) async {
    await _pump(
      tester,
      client: const ClientInfo(id: "coach-self", name: "Maya", isStaff: true),
      bookings: const [],
      plans: const [],
    );
    expect(find.text(_priceLine), findsNothing);
    expect(find.textContaining("of 4 open"), findsWidgets);
  });
}

const _priceDollars = "\$45";

Future<void> _loadInter() async {
  final loader = FontLoader("Inter");
  for (final name in ["Inter-Regular.ttf", "Inter-Medium.ttf", "Inter-SemiBold.ttf", "Inter-Bold.ttf"]) {
    final bytes = await File("/usr/share/fonts/truetype/macos/$name").readAsBytes();
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

Booking _pastBooking(String clientId) => Booking(
  id: "past-$clientId",
  clientId: clientId,
  trainerId: "maya",
  date: addDaysIso(isoToday(), -40),
  slot: 10 * 60,
  sessionType: "semi-private",
  discipline: "personal-training",
  attendanceStatus: "checked-in",
);

void _expectPriceStyle(WidgetTester tester) {
  final text = tester.widget<Text>(find.text(_priceLine).first);
  expect(text.style?.fontSize, inInclusiveRange(11, 12));
  expect(text.style?.color, AppColors.mute);
}

Future<void> _pump(
  WidgetTester tester, {
  required ClientInfo client,
  required List<Booking> bookings,
  required List<MembershipPlan> plans,
}) async {
  // iPhone-sized. 390×844 logical points at 3× is a 1170×2532 screenshot.
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  final inter = File("/usr/share/fonts/truetype/macos/Inter-Regular.ttf");
  if (inter.existsSync()) await tester.runAsync(_loadInter);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final date = addDaysIso(isoToday(), 2);
  final container = ProviderContainer(
    overrides: [
      clientOriginProvider.overrideWith((ref) async => null),
      placeDistancesProvider.overrideWith((ref) => const {}),
    ],
  );
  addTearDown(container.dispose);

  container.read(clientInfoProvider.notifier).update((_) => client);
  container.read(clientBookingsProvider.notifier).setAll(bookings);
  container.read(allBookingsProvider.notifier).setAll(bookings);
  container.read(membershipPlansProvider.notifier).setAll(plans);
  // The pay sheet is what this test is checking. An unsigned waiver would
  // send the tap to signing instead, which is a separate gate.
  container.read(waiversProvider.notifier).setAll(const []);
  container.read(trainersProvider.notifier).setAll([
    Trainer(
      id: "maya",
      name: "Maya",
      coachName: "Maya",
      availability: [
        AvailabilityBlock(
          sessionType: "semi-private",
          discipline: "personal-training",
          byDay: const {},
          dates: {
            date: [10 * 60, 11 * 60],
          },
        ),
      ],
    ),
    Trainer(
      id: "jordan",
      name: "Jordan",
      coachName: "Jordan",
      availability: [
        AvailabilityBlock(
          sessionType: "semi-private",
          discipline: "personal-training",
          byDay: const {},
          dates: {
            date: [14 * 60],
          },
        ),
      ],
    ),
  ]);
  container
      .read(platformSettingsProvider.notifier)
      .update(
        (s) => s.copyWith(
          offeredSessionTypes: const ["semi-private"],
          offeredDisciplines: const ["personal-training"],
          singleSessionPriceCents: const {"semi-private": 4500},
          singleSessionAllowed: const {"semi-private": true},
        ),
      );

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.themeFor(ThemeMode.dark, Brightness.dark).copyWith(
          textTheme: AppTheme.current.textTheme.apply(fontFamily: "Inter"),
        ),
        home: RepaintBoundary(
          key: const ValueKey("booking-shot"),
          child: Scaffold(
            backgroundColor: AppColors.bg,
            body: DefaultTextStyle.merge(
              style: const TextStyle(fontFamily: "Inter"),
              child: BookingScreen(
                onGoMemberships: () {},
                onGoSignatures: () {},
                initialDate: date,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester, String name) async {
  final dir = Directory("/opt/cursor/artifacts");
  if (!dir.existsSync()) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey("booking-shot")),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File("${dir.path}/$name").writeAsBytes(bytes!.buffer.asUint8List());
  });
}
