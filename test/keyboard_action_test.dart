import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/widgets/app_text_field.dart";
import "package:onefitness/core/widgets/change_password_form.dart";
import "package:onefitness/core/widgets/delete_account_screen.dart";
import "package:onefitness/core/widgets/mini_field.dart";
import "package:onefitness/data/models/challenge.dart";
import "package:onefitness/features/auth/client_auth_screen.dart";
import "package:onefitness/features/auth/client_signup_screen.dart";
import "package:onefitness/features/client/challenges/pr_join_gate.dart";
import "package:onefitness/features/client/drawer_screens/add_phone_screen.dart";
import "package:onefitness/features/client/plans/add_ingredient_form.dart";

/// Keyboard Go / Next should do the same work as the on-screen button:
/// advance through a form, submit a finished answer, and still refuse
/// empty, invalid, or in-flight input.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> sendAction(WidgetTester tester, TextInputAction action) async {
    await tester.testTextInput.receiveAction(action);
    await tester.pump();
  }

  bool fieldHasFocus(WidgetTester tester, Finder field) {
    final editable = find.descendant(of: field, matching: find.byType(EditableText));
    return tester.widget<EditableText>(editable).focusNode.hasFocus;
  }

  testWidgets("Go on a single field runs the same submit handler as the button", (tester) async {
    var submitted = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AppField(
          onSubmitted: (_) => submitted += 1,
        ),
      ),
    ));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.enterText(find.byType(TextField), "Deadlift");
    await sendAction(tester, TextInputAction.go);
    expect(submitted, 1);
  });

  testWidgets("Next moves focus to the following field", (tester) async {
    final first = FocusNode();
    final second = FocusNode();
    addTearDown(first.dispose);
    addTearDown(second.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            AppField(focusNode: first, textInputAction: TextInputAction.next),
            AppField(focusNode: second, textInputAction: TextInputAction.go),
          ],
        ),
      ),
    ));

    await tester.showKeyboard(find.byType(TextField).first);
    await tester.pump();
    expect(first.hasFocus, isTrue);

    await sendAction(tester, TextInputAction.next);
    expect(second.hasFocus, isTrue);
    expect(first.hasFocus, isFalse);
  });

  testWidgets("MiniField Next walks to the next compact box", (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            MiniField(label: "Chest", value: "", onChange: (_) {}),
            MiniField(label: "Waist", value: "", onChange: (_) {}),
          ],
        ),
      ),
    ));

    await tester.showKeyboard(find.byType(TextField).first);
    await tester.pump();
    await sendAction(tester, TextInputAction.next);

    expect(fieldHasFocus(tester, find.byType(TextField).at(1)), isTrue);
  });

  testWidgets("client sign-in Next moves from email to password, Go submits and still validates", (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: ClientAuthScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(2));
    expect(tester.widget<TextField>(fields.at(0)).textInputAction, TextInputAction.next);
    expect(tester.widget<TextField>(fields.at(1)).textInputAction, TextInputAction.go);

    await tester.showKeyboard(fields.at(0));
    await tester.pump();
    await sendAction(tester, TextInputAction.next);
    expect(fieldHasFocus(tester, fields.at(1)), isTrue);

    await sendAction(tester, TextInputAction.go);
    await tester.pump();
    expect(find.text("Enter your email and password."), findsOneWidget);
  });

  testWidgets("client sign-in Go stays on the same validation path as the button", (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: ClientAuthScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), "pat@example.com");
    await tester.showKeyboard(find.byType(TextField).at(1));
    await tester.pump();
    await sendAction(tester, TextInputAction.go);
    await tester.pump();
    expect(find.text("Enter your email and password."), findsOneWidget);
    expect(find.text("Sign in"), findsOneWidget);
  });

  testWidgets("signup Next walks the form and Go still requires the same fields as Create", (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ClientSignupScreen(onBack: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final first = find.byType(TextField).first;
    expect(tester.widget<TextField>(first).textInputAction, TextInputAction.next);

    await tester.showKeyboard(first);
    await tester.pump();
    await sendAction(tester, TextInputAction.next);
    expect(fieldHasFocus(tester, find.byType(TextField).at(1)), isTrue);

    final last = find.byType(TextField).last;
    expect(tester.widget<TextField>(last).textInputAction, TextInputAction.go);
    await tester.showKeyboard(last);
    await tester.pump();
    await sendAction(tester, TextInputAction.go);
    await tester.pump();
    expect(find.text("First name, last name, email, and password are all required."), findsOneWidget);
  });

  testWidgets("add-phone Go uses the same validation as Save", (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: AddPhoneScreen(onBack: () {}, onSaved: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), "12");
    await tester.showKeyboard(find.byType(TextField));
    await tester.pump();
    await sendAction(tester, TextInputAction.go);
    await tester.pump();
    expect(find.text("Enter a phone number your coach can reach you on."), findsOneWidget);
  });

  testWidgets("delete-account Go does nothing until DELETE is typed", (tester) async {
    var deleted = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: DeleteAccountScreen(
              onBack: () {},
              onDeleted: () => deleted += 1,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), "NOPE");
    await tester.showKeyboard(find.byType(TextField));
    await tester.pump();
    await sendAction(tester, TextInputAction.go);
    await tester.pump();
    expect(deleted, 0);
    expect(find.text("Delete Account"), findsWidgets);
  });

  testWidgets("PR join Go confirms a typed lift and ignores an empty one", (tester) async {
    PrJoinChoice? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await confirmPrJoin(
                context,
                const Challenge(
                  id: "ch-pr-open",
                  name: "Open PR",
                  template: "pr",
                  metric: "Best lift (lbs)",
                  startDate: "2026-01-01",
                  endDate: "2026-01-30",
                ),
              );
            },
            child: const Text("Join"),
          ),
        ),
      ),
    ));
    await tester.tap(find.text("Join"));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key("pr-join-lift-field")));
    await tester.pump();
    await sendAction(tester, TextInputAction.go);
    await tester.pump();
    expect(result, isNull);
    expect(find.byKey(const Key("pr-join-gate")), findsOneWidget);

    await tester.enterText(find.byKey(const Key("pr-join-lift-field")), "Bench Press");
    await tester.pump();
    await tester.tap(find.byKey(const Key("pr-join-lift-field")));
    await tester.pump();
    await sendAction(tester, TextInputAction.go);
    await tester.pumpAndSettle();
    expect(result?.exercise, "Bench Press");
  });

  testWidgets("change-password Next then Go still rejects a mismatch", (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: ChangePasswordForm()),
    ));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    expect(tester.widget<TextField>(fields.at(0)).textInputAction, TextInputAction.next);
    expect(tester.widget<TextField>(fields.at(1)).textInputAction, TextInputAction.go);

    await tester.enterText(fields.at(0), "abcdef");
    await tester.showKeyboard(fields.at(0));
    await tester.pump();
    await sendAction(tester, TextInputAction.next);
    expect(fieldHasFocus(tester, fields.at(1)), isTrue);

    await tester.enterText(fields.at(1), "other1");
    await sendAction(tester, TextInputAction.go);
    await tester.pump();
    expect(find.textContaining("match"), findsOneWidget);
  });

  testWidgets("ingredient form Go does not add a line until name and amount are valid", (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: AddIngredientForm()),
    ));
    await tester.pumpAndSettle();

    final fiber = find.byKey(const Key("ingredient-fiber"));
    await tester.ensureVisible(fiber);
    await tester.tap(fiber);
    await tester.pump();
    await sendAction(tester, TextInputAction.go);
    await tester.pump();
    expect(find.byKey(const Key("ingredient-submit")), findsOneWidget);
    expect(find.text("Estimate"), findsOneWidget);
  });
}
