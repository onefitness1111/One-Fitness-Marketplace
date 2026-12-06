import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/supabase/supabase_service.dart";
import "package:onefitness/core/utils/coach_names.dart";
import "package:onefitness/core/widgets/coach_profile_card.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/booking/booking_picking_screen.dart";
import "package:onefitness/features/trainer/staff/coaches_overview_screen.dart";

void main() {
  const legal = "William Hart";
  const publicTitle = "Coach Will";
  const email = "will@onefitness.test";
  const phone = "555-0199";

  Trainer ownerCoach({String name = legal, String? coachName = publicTitle, String? title = "Head Coach"}) => Trainer(
        id: "will",
        name: name,
        firstName: "William",
        lastName: "Hart",
        coachName: coachName,
        title: title,
        email: email,
        phone: phone,
      );

  test("directory plus profile_contact_for rows fill trainer email and phone", () {
    final directory = [
      {
        "id": "will",
        "role": "coach",
        "name": legal,
        "first_name": "William",
        "last_name": "Hart",
        "coach_name": publicTitle,
      },
      {
        "id": "ana",
        "role": "coach",
        "name": "Ana Cole",
        "coach_name": "Coach Ana",
      },
      {
        "id": "client-1",
        "role": "client",
        "name": "Alex Morgan",
      },
    ];
    final trainerRows = [
      {"profile_id": "will", "title": "Head Coach", "coach_name": publicTitle},
      {"profile_id": "ana", "coach_name": "Coach Ana"},
    ];
    final contacts = [
      {"id": "will", "email": email, "phone": " $phone "},
      {"id": "someone-else", "email": "secret@example.com", "phone": "555-0000"},
    ];

    final copies = [for (final row in directory) Map<String, dynamic>.from(row)];
    SupabaseService.mergeProfileContacts(copies, contacts);
    final trainers = SupabaseService.trainersFromParts(copies, trainerRows);

    expect(trainers.map((t) => t.id), ["will", "ana"]);
    final will = trainers.first;
    expect(will.email, email);
    expect(will.phone, " $phone ");
    expect(will.name, legal);
    expect(will.coachName, publicTitle);
    expect(will.firstName, "William");
    expect(will.lastName, "Hart");

    final ana = trainers[1];
    expect(ana.email, isNull);
    expect(ana.phone, isNull);
    expect(copies.firstWhere((row) => row["id"] == "client-1")["email"], isNull);

    final untouched = [for (final row in directory) Map<String, dynamic>.from(row)];
    SupabaseService.mergeProfileContacts(untouched, const []);
    final blank = SupabaseService.trainersFromParts(untouched, trainerRows).first;
    expect(blank.email, isNull);
    expect(blank.phone, isNull);
  });

  test("a contact refresh keeps pay and replaces email", () {
    final loaded = Trainer(
      id: "will",
      name: legal,
      coachName: publicTitle,
      email: null,
      payoutMode: "perHour",
      payoutRateCents: 4500,
      commissionRate: 20,
      referralCommissionPercent: 5,
    );
    final fresh = Trainer(
      id: "will",
      name: legal,
      coachName: publicTitle,
      email: email,
      phone: phone,
    );
    final kept = trainersKeepingPay([fresh], [loaded]).single;
    expect(kept.email, email);
    expect(kept.phone, phone);
    expect(kept.payoutMode, "perHour");
    expect(kept.payoutRateCents, 4500);
    expect(kept.commissionRate, 20);
    expect(kept.referralCommissionPercent, 5);
  });

  test("a directory refresh without contact does not wipe email or phone already on screen", () {
    final onScreen = Trainer(
      id: "will",
      name: legal,
      coachName: publicTitle,
      email: email,
      phone: phone,
      payoutMode: "perHour",
      payoutRateCents: 4500,
    );
    final fresh = Trainer(id: "will", name: legal, coachName: publicTitle);
    final kept = trainersKeepingPay([fresh], [onScreen]).single;
    expect(kept.email, email);
    expect(kept.phone, phone);
    expect(kept.payoutMode, "perHour");
    expect(kept.payoutRateCents, 4500);
  });

  test("the owner staff lines put the legal name above the public title", () {
    final coach = ownerCoach();
    expect(coach.ownerStaffCardName.headline, legal);
    expect(coach.ownerStaffCardName.publicTitle, publicTitle);
    expect(coach.displayTitle, publicTitle);

    final same = ownerCoach(name: publicTitle, coachName: publicTitle, title: publicTitle);
    expect(same.ownerStaffCardName.headline, publicTitle);
    expect(same.ownerStaffCardName.publicTitle, isNull);

    final legacyOnly = Trainer(id: "old", name: legal, title: "Head Coach");
    expect(legacyOnly.ownerStaffCardName.headline, legal);
    expect(legacyOnly.ownerStaffCardName.publicTitle, "Head Coach");

    final noLegal = Trainer(id: "blank", name: "  ", coachName: "Coach Ana", title: "Lead");
    expect(noLegal.ownerStaffCardName.headline, "Coach Ana");
    expect(noLegal.ownerStaffCardName.publicTitle, isNull);

    final legacyFallback = Trainer(id: "legacy", name: "", title: "Lead");
    expect(legacyFallback.ownerStaffCardName.headline, "Lead");
    expect(legacyFallback.ownerStaffCardName.publicTitle, isNull);

    final unnamed = Trainer(id: "none", name: "");
    expect(unnamed.ownerStaffCardName.headline, "your coach");
    expect(unnamed.displayTitle, coachPublicName());
  });

  test("a non-owner directory never supplies a second legal name", () {
    final directory = [
      {
        "id": "will",
        "role": "coach",
        "name": publicTitle,
        "first_name": null,
        "last_name": null,
        "coach_name": publicTitle,
      },
    ];
    final trainers = SupabaseService.trainersFromParts(directory, [
      {"profile_id": "will", "coach_name": publicTitle, "title": "Head Coach"},
    ]);
    final coach = trainers.single;
    expect(coach.displayTitle, publicTitle);
    expect(coach.ownerStaffCardName.headline, publicTitle);
    expect(coach.ownerStaffCardName.publicTitle, isNull);
    expect(coach.firstName, isNull);
    expect(coach.email, isNull);
    expect(
      exposesLegalCoachName(shown: coach.displayTitle, legalName: legal, coachName: coach.coachName),
      isFalse,
    );
  });

  testWidgets("the owner staff card shows the legal name, then the title, then contact", (tester) async {
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains("overflowed by")) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);

    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(trainerAuthProvider.notifier).signIn("owner");
    container.read(trainersProvider.notifier).setAll([
      ownerCoach(),
      const Trainer(id: "blank", name: " ", coachName: "Coach Ana", title: "Lead"),
    ]);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: CoachesOverviewScreen())),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key("staff-coach-name-will")), findsOneWidget);
    expect(find.text(legal), findsOneWidget);
    expect(find.byKey(const Key("staff-coach-title-will")), findsOneWidget);
    expect(find.text(publicTitle), findsOneWidget);
    expect(find.text("Head Coach"), findsNothing);
    expect(find.text("Lead"), findsNothing);
    expect(find.text("Coach Ana"), findsOneWidget);

    final nameTop = tester.getTopLeft(find.byKey(const Key("staff-coach-name-will"))).dy;
    final titleTop = tester.getTopLeft(find.byKey(const Key("staff-coach-title-will"))).dy;
    expect(nameTop, lessThan(titleTop));

    await tester.scrollUntilVisible(
      find.byKey(const Key("staff-coach-name-will")),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key("staff-coach-name-will")));
    await tester.pumpAndSettle();
    expect(find.text("Email: $email"), findsOneWidget);
    expect(find.text("Phone: $phone"), findsOneWidget);
    final titleAfter = tester.getTopLeft(find.byKey(const Key("staff-coach-title-will"))).dy;
    final emailTop = tester.getTopLeft(find.text("Email: $email")).dy;
    expect(titleAfter, lessThan(emailTop));
  });

  testWidgets("booking confirmation shows the public title only", (tester) async {
    final coach = ownerCoach();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: BookingPickingScreen(
          pick: PendingPick(
            trainer: coach,
            sessionType: "private",
            discipline: "strength",
            slot: 540,
          ),
          date: "2026-12-06",
          onBack: () {},
          onConfirm: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text(publicTitle), findsOneWidget);
    expect(find.text(legal), findsNothing);
    expect(find.text("Head Coach"), findsNothing);
    expect(find.textContaining(email), findsNothing);
    expect(find.textContaining(phone), findsNothing);
    expect(find.text("WH"), findsNothing);
  });

  testWidgets("the client coach profile shows the public title only", (tester) async {
    final coach = ownerCoach();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => CoachProfileCard.show(context, coach),
              child: const Text("open"),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text("open"));
    await tester.pumpAndSettle();

    expect(find.text(publicTitle), findsWidgets);
    expect(find.text(legal), findsNothing);
    expect(find.text("Head Coach"), findsNothing);
    expect(find.textContaining(email), findsNothing);
    expect(find.textContaining(phone), findsNothing);
    expect(find.text("WH"), findsNothing);
  });
}
