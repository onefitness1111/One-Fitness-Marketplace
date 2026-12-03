import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/features/trainer/settings/customize_platform_screen.dart";

/// The single-session price box used to reformat on every keystroke, which
/// put the old price back and jumped the cursor. While the field is focused
/// it has to behave like a normal text box.
void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  test("parseCents keeps a real price and rejects an empty or messy one", () {
    expect(SingleSessionPriceField.parseCents("45"), 4500);
    expect(SingleSessionPriceField.parseCents("45.5"), 4550);
    expect(SingleSessionPriceField.parseCents("45.00"), 4500);
    expect(SingleSessionPriceField.parseCents("45.50"), 4550);
    expect(SingleSessionPriceField.parseCents(" \$12.50 "), 1250);
    expect(SingleSessionPriceField.parseCents(""), isNull);
    expect(SingleSessionPriceField.parseCents("abc"), isNull);
    expect(SingleSessionPriceField.parseCents("1.234"), isNull);
  });

  testWidgets("backspace, clear, and a new price stick until Done", (
    tester,
  ) async {
    final host = GlobalKey<_HostState>();
    await tester.pumpWidget(_Host(key: host));

    expect(_text(tester), "45.00");

    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();

    final afterBackspace = _text(tester);
    expect(afterBackspace, isNot("45.00"), reason: "backspace was undone");
    expect(afterBackspace.length, lessThan("45.00".length));
    expect(host.currentState!.commits, 0);

    // A parent rebuild (another row, the Allowed switch) used to copy
    // "45.00" back over whatever was just deleted.
    host.currentState!.bump();
    await tester.pump();
    expect(_text(tester), afterBackspace);
    expect(host.currentState!.cents, 4500);

    await tester.enterText(find.byType(TextField), "");
    host.currentState!.bump();
    await tester.pump();
    expect(_text(tester), "");
    expect(host.currentState!.commits, 0);

    await tester.enterText(find.byType(TextField), "30");
    host.currentState!.bump();
    await tester.pump();
    expect(_text(tester), "30");
    expect(host.currentState!.cents, 4500);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(_text(tester), "30.00");
    expect(host.currentState!.cents, 3000);
    expect(host.currentState!.commits, 1);
    expect(find.text("Enter a price"), findsNothing);
  });

  testWidgets("an empty or invalid price reverts and shows a hint", (
    tester,
  ) async {
    final host = GlobalKey<_HostState>();
    await tester.pumpWidget(_Host(key: host));

    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.enterText(find.byType(TextField), "");
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(_text(tester), "45.00");
    expect(host.currentState!.cents, 4500);
    expect(host.currentState!.commits, 0);
    expect(find.text("Enter a price"), findsOneWidget);

    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.enterText(find.byType(TextField), "nope");
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(_text(tester), "45.00");
    expect(find.text("Enter a price"), findsOneWidget);
    expect(host.currentState!.commits, 0);
  });

  testWidgets(
    "a new price from outside replaces the text only when unfocused",
    (tester) async {
      final host = GlobalKey<_HostState>();
      await tester.pumpWidget(_Host(key: host));

      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.enterText(find.byType(TextField), "7");
      host.currentState!.setCents(9900);
      await tester.pump();
      expect(_text(tester), "7");

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(_text(tester), "7.00");
      expect(host.currentState!.cents, 700);

      host.currentState!.setCents(1500);
      await tester.pump();
      expect(_text(tester), "15.00");
    },
  );
}

String _text(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

class _Host extends StatefulWidget {
  const _Host({super.key});

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  int cents = 4500;
  int commits = 0;

  void bump() => setState(() {});

  void setCents(int next) => setState(() => cents = next);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SingleSessionPriceField(
          cents: cents,
          onCommit: (next) {
            commits += 1;
            setState(() => cents = next);
          },
        ),
      ),
    );
  }
}
