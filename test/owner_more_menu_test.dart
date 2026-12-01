import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/settings/customize_platform_screen.dart";
import "package:onefitness/features/trainer/shell/trainer_shell.dart";
import "package:onefitness/features/trainer/shell/trainer_shell_state.dart";

/// Owner hamburger: Staff, Reports, Customize Platform, and Waivers sit
/// under More. The two owner Dashboard cards live under Customize Platform
/// → Extras.
void main() {
  void ignoreOverflow() {
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains("overflowed by")) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);
  }

  Future<ProviderContainer> boot(WidgetTester tester, {String? as}) async {
    ignoreOverflow();
    final container = ProviderContainer();
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final who = as ?? container.read(trainersProvider).first.id;
    container.read(trainerAuthProvider.notifier).signIn(who);
    container.read(trainerModeProvider.notifier).reset();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TrainerShell()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Finder inDrawer(String text) =>
      find.descendant(of: find.byType(Drawer), matching: find.text(text));

  Future<void> openDrawer(WidgetTester tester) async {
    await tester.tap(find.byIcon(LucideIcons.menu));
    await tester.pumpAndSettle();
  }

  Future<void> tapMore(WidgetTester tester) async {
    final more = find.descendant(
      of: find.byType(Drawer),
      matching: find.textContaining("More"),
    );
    await tester.scrollUntilVisible(
      more,
      80,
      scrollable: find
          .descendant(
            of: find.byType(Drawer),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
  }

  group("owner More menu", () {
    testWidgets("starts collapsed, then opens and closes those four rows", (
      tester,
    ) async {
      final container = await boot(tester, as: "owner");
      await openDrawer(tester);

      expect(inDrawer("More"), findsOneWidget);
      expect(inDrawer("Dashboard"), findsOneWidget);
      expect(inDrawer("Products"), findsOneWidget);
      expect(inDrawer("Collect Payments"), findsOneWidget);
      expect(inDrawer("Support"), findsOneWidget);
      expect(inDrawer("Sign out"), findsOneWidget);
      expect(inDrawer("Reports"), findsNothing);
      expect(inDrawer("Customize Platform"), findsNothing);
      expect(inDrawer("Waivers & Contracts"), findsNothing);
      expect(inDrawer("Staff"), findsNothing);

      await tapMore(tester);
      expect(
        container.read(trainerModeProvider),
        "dashboard",
        reason: "More only opens the list",
      );
      expect(inDrawer("More"), findsOneWidget);
      expect(inDrawer("Staff"), findsOneWidget);
      expect(inDrawer("Reports"), findsOneWidget);
      expect(inDrawer("Customize Platform"), findsOneWidget);
      expect(inDrawer("Waivers & Contracts"), findsOneWidget);
      expect(inDrawer("Sign out"), findsOneWidget);
      expect(inDrawer("Collect Payments"), findsOneWidget);

      await tapMore(tester);
      expect(inDrawer("More"), findsOneWidget);
      expect(inDrawer("Staff"), findsNothing);
      expect(inDrawer("Reports"), findsNothing);
      expect(inDrawer("Customize Platform"), findsNothing);
      expect(inDrawer("Waivers & Contracts"), findsNothing);
      expect(inDrawer("Sign out"), findsOneWidget);
    });

    testWidgets("More stays More, and Staff still shows the new-coach count", (
      tester,
    ) async {
      final container = await boot(tester, as: "owner");
      container
          .read(trainersProvider.notifier)
          .upsert(
            const Trainer(
              id: "brand-new-coach",
              name: "New Coach",
              reviewedByOwner: false,
            ),
          );
      await tester.pumpAndSettle();
      await openDrawer(tester);

      expect(inDrawer("More"), findsOneWidget);
      expect(inDrawer("More (1 new)"), findsNothing);
      expect(inDrawer("Staff (1 new)"), findsNothing);

      await tapMore(tester);
      expect(inDrawer("More"), findsOneWidget);
      expect(inDrawer("More (1 new)"), findsNothing);
      expect(inDrawer("Staff (1 new)"), findsOneWidget);
      expect(inDrawer("Reports"), findsOneWidget);
      expect(inDrawer("Customize Platform"), findsOneWidget);
      expect(inDrawer("Waivers & Contracts"), findsOneWidget);
      expect(
        tester.getTopLeft(inDrawer("Staff (1 new)")).dy,
        lessThan(tester.getTopLeft(inDrawer("Reports")).dy),
      );
      expect(
        tester.getTopLeft(inDrawer("Reports")).dy,
        lessThan(tester.getTopLeft(inDrawer("Customize Platform")).dy),
      );
      expect(
        tester.getTopLeft(inDrawer("Customize Platform")).dy,
        lessThan(tester.getTopLeft(inDrawer("Waivers & Contracts")).dy),
      );
    });

    testWidgets("a coach still sees Reports on its own, with no More group", (
      tester,
    ) async {
      await boot(tester);
      expect(find.text("Update announcement"), findsNothing);
      expect(find.text("Text opt-in"), findsNothing);
      await openDrawer(tester);
      expect(
        find.descendant(
          of: find.byType(Drawer),
          matching: find.textContaining("More"),
        ),
        findsNothing,
      );
      expect(inDrawer("Reports"), findsOneWidget);
      expect(inDrawer("My Profile"), findsOneWidget);
      expect(inDrawer("Customize Platform"), findsNothing);
      expect(inDrawer("Waivers & Contracts"), findsNothing);
      expect(inDrawer("Staff"), findsNothing);
    });
  });

  group("owner Dashboard cards moved to Extras", () {
    testWidgets("the owner Dashboard no longer shows the two cards", (
      tester,
    ) async {
      await boot(tester, as: "owner");
      expect(find.text("Update announcement"), findsNothing);
      expect(find.text("Text opt-in"), findsNothing);
      expect(find.text("Send update notice"), findsNothing);
      expect(find.text("Ask clients about texts"), findsNothing);
      expect(find.textContaining("Hi, Owner"), findsOneWidget);
      expect(find.text("Sign out"), findsWidgets);
      expect(find.text("Clients"), findsWidgets);
      expect(find.text("Trainers"), findsWidgets);
      expect(find.text("Today"), findsWidgets);
      expect(find.text("NEEDS ATTENTION"), findsOneWidget);
    });

    testWidgets(
      "Customize Platform → Extras keeps the same cards and wording",
      (tester) async {
        ignoreOverflow();
        tester.view.physicalSize = const Size(1200, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);
        final container = ProviderContainer();
        addTearDown(container.dispose);
        container.read(trainerAuthProvider.notifier).signIn("owner");
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(body: CustomizePlatformScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text("Update announcement"), findsNothing);
        await tester.tap(find.byType(DropdownButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text("Extras").last);
        await tester.pumpAndSettle();

        expect(find.text("EXTRAS"), findsOneWidget);
        expect(find.text("Update announcement"), findsOneWidget);
        expect(
          find.text("Draft only. Nothing is sent until you tap Send."),
          findsOneWidget,
        );
        expect(find.text("Send update notice"), findsOneWidget);
        expect(find.text("Text opt-in"), findsOneWidget);
        expect(find.textContaining("does not text them"), findsOneWidget);
        expect(
          find.textContaining("Nothing is sent until you tap the button."),
          findsOneWidget,
        );
        expect(find.text("Ask clients about texts"), findsOneWidget);
        expect(find.text("Sending…"), findsNothing);
      },
    );
  });
}
