import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/widgets/animated_tab_icon.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/plans/plans_screen.dart";
import "package:onefitness/features/client/shell/client_shell.dart";
import "package:onefitness/features/client/shell/client_shell_state.dart";
import "package:onefitness/features/trainer/clients/clients_screen.dart";
import "package:onefitness/features/trainer/dashboard/trainer_home_screen.dart";
import "package:onefitness/features/trainer/shell/trainer_shell.dart";
import "package:onefitness/features/trainer/shell/trainer_shell_state.dart";

/// Bottom tabs stay alive after the first visit, so coming back is instant
/// and does not rebuild the page from scratch.
void main() {
  void ignoreOverflow() {
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains("overflowed by")) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);
  }

  testWidgets("client tabs stay unbuilt until first visit, then stay alive", (tester) async {
    ignoreOverflow();
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(waiversProvider.notifier).setAll(const []);
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ClientShell()),
      ),
    );
    container.read(clientRecordProvider.notifier).update(
          (r) => r.copyWith(tourSeenDashboard: true, tourSeenDrawer: true),
        );
    await tester.pumpAndSettle();

    expect(find.byType(PlansScreen, skipOffstage: false), findsNothing);

    container.read(clientScreenProvider.notifier).go("plans");
    await tester.pumpAndSettle();
    expect(find.byType(PlansScreen), findsOneWidget);
    final plans = tester.element(find.byType(PlansScreen));

    container.read(clientScreenProvider.notifier).go("dashboard");
    await tester.pumpAndSettle();
    expect(find.byType(PlansScreen), findsNothing);
    expect(find.byType(PlansScreen, skipOffstage: false), findsOneWidget);

    container.read(clientScreenProvider.notifier).go("plans");
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(PlansScreen)), same(plans));
  });

  testWidgets("coach tabs stay alive across Dashboard and Clients", (tester) async {
    ignoreOverflow();
    final container = ProviderContainer();
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final coach = container.read(trainersProvider).first.id;
    container.read(trainerAuthProvider.notifier).signIn(coach);
    container.read(trainerModeProvider.notifier).reset();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TrainerShell()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TrainerHomeScreen), findsOneWidget);
    expect(find.byType(ClientsScreen, skipOffstage: false), findsNothing);

    await tester.tap(find.descendant(of: find.byType(AnimatedTabIcon), matching: find.text("Clients")));
    await tester.pumpAndSettle();
    final clients = tester.element(find.byType(ClientsScreen));

    await tester.tap(find.descendant(of: find.byType(AnimatedTabIcon), matching: find.text("Dashboard")));
    await tester.pumpAndSettle();
    expect(find.byType(ClientsScreen, skipOffstage: false), findsOneWidget);

    await tester.tap(find.descendant(of: find.byType(AnimatedTabIcon), matching: find.text("Clients")));
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(ClientsScreen)), same(clients));
  });
}
