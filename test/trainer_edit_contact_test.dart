import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/supabase/contact_reads.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/staff/coaches_overview_screen.dart";
import "package:onefitness/features/trainer/staff/trainer_edit_form.dart";

void main() {
  const email = "will@onefitness.test";
  const phone = "8185550100";

  Trainer coach({String? email, String? phone}) => Trainer(
        id: "will",
        name: "William Hart",
        coachName: "Coach Will",
        email: email,
        phone: phone,
        disciplines: const ["personal-training"],
        sessionTypes: const ["one-on-one"],
      );

  Future<void> pumpForm(
    WidgetTester tester, {
    required Trainer initial,
    required Future<ProfileContact> Function(String id) loadContact,
    void Function(Trainer trainer)? onSave,
    ProviderContainer? container,
  }) async {
    final scope = container == null
        ? ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: TrainerEditForm(
                  initial: initial,
                  isOwnerEditing: true,
                  onCancel: () {},
                  onSave: (trainer, _) => onSave?.call(trainer),
                  loadContact: loadContact,
                ),
              ),
            ),
          )
        : UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(
                body: TrainerEditForm(
                  initial: initial,
                  isOwnerEditing: true,
                  onCancel: () {},
                  onSave: (trainer, _) => onSave?.call(trainer),
                  loadContact: loadContact,
                ),
              ),
            ),
          );
    await tester.pumpWidget(scope);
  }

  ElevatedButton saveButton(WidgetTester tester) {
    return tester.widget<ElevatedButton>(find.descendant(
      of: find.byKey(const Key("trainer-save")),
      matching: find.byType(ElevatedButton),
    ));
  }

  String fieldText(WidgetTester tester, Key key) {
    final field = tester.widget<TextField>(find.descendant(
      of: find.byKey(key),
      matching: find.byType(TextField),
    ));
    return field.controller!.text;
  }

  testWidgets("a form opened without contact loads it and shows no required error first", (tester) async {
    final gate = Completer<ProfileContact>();
    Trainer? saved;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final initial = coach();
    container.read(trainersProvider.notifier).setAll([initial]);
    container.read(trainerAuthProvider.notifier).signIn("owner");

    await pumpForm(
      tester,
      initial: initial,
      container: container,
      loadContact: (_) => gate.future,
      onSave: (trainer) {
        saved = trainer;
        container.read(trainersProvider.notifier).upsert(trainer);
      },
    );
    await tester.pump();

    expect(find.byKey(const Key("trainer-contact-loading")), findsOneWidget);
    expect(find.byKey(const Key("trainer-email")), findsNothing);
    expect(find.byKey(const Key("trainer-phone")), findsNothing);
    expect(find.text("A valid email is required."), findsNothing);
    expect(find.text("Phone number is required."), findsNothing);
    expect(find.text(trainerContactLoadError), findsNothing);
    expect(saveButton(tester).onPressed, isNull);

    gate.complete(const ProfileContact(email: email, phone: phone));
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key("trainer-contact-loading")), findsNothing);
    expect(find.text("A valid email is required."), findsNothing);
    expect(find.text("Phone number is required."), findsNothing);
    expect(fieldText(tester, const Key("trainer-email")), email);
    expect(fieldText(tester, const Key("trainer-phone")), phone);
    expect(saveButton(tester).onPressed, isNotNull);

    final formScroll = find.descendant(
      of: find.byKey(const Key("trainer-edit-scroll")),
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(find.text("Save changes"), 400, scrollable: formScroll);
    await tester.tap(find.text("Save changes"));
    await tester.pump();

    expect(saved?.email, email);
    expect(saved?.phone, phone);
    expect(container.read(trainersProvider).single.email, email);
    expect(container.read(trainersProvider).single.phone, phone);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: CoachesOverviewScreen())),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.scrollUntilVisible(
      find.byKey(const Key("staff-coach-name-will")),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key("staff-coach-name-will")));
    await tester.pump();
    expect(find.text("Email: $email"), findsOneWidget);
    expect(find.text("Phone: $phone"), findsOneWidget);
    expect(find.text("William Hart"), findsWidgets);
    expect(find.text("Coach Will"), findsOneWidget);
  });

  testWidgets("a failed contact read does not show the required-field errors", (tester) async {
    final gate = Completer<ProfileContact>();
    await pumpForm(
      tester,
      initial: coach(),
      loadContact: (_) => gate.future,
    );
    await tester.pump();
    expect(find.text("A valid email is required."), findsNothing);
    expect(find.text("Phone number is required."), findsNothing);
    expect(saveButton(tester).onPressed, isNull);

    gate.completeError(Exception("offline"));
    await tester.pump();
    await tester.pump();

    expect(find.text(trainerContactLoadError), findsWidgets);
    expect(find.text("A valid email is required."), findsNothing);
    expect(find.text("Phone number is required."), findsNothing);
    expect(find.byKey(const Key("trainer-email")), findsNothing);
    expect(saveButton(tester).onPressed, isNull);
  });

  testWidgets("a coach who already has contact is not held for a fetch", (tester) async {
    var called = false;
    await pumpForm(
      tester,
      initial: coach(email: email, phone: phone),
      loadContact: (_) {
        called = true;
        return Future.value(const ProfileContact(email: "other@example.com", phone: "000"));
      },
    );
    await tester.pump();
    expect(called, isFalse);
    expect(find.byKey(const Key("trainer-contact-loading")), findsNothing);
    expect(find.text("A valid email is required."), findsNothing);
    expect(fieldText(tester, const Key("trainer-email")), email);
    expect(fieldText(tester, const Key("trainer-phone")), phone);
    expect(saveButton(tester).onPressed, isNotNull);
  });
}
