import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/session/login_prompts.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/dashboard/attention_group_section.dart";
import "package:onefitness/features/trainer/dashboard/needs_attention_section.dart";
import "package:onefitness/features/trainer/dashboard/trainer_home_screen.dart";

void main() {
  setUp(() {
    LoginPrompts.reset();
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(LoginPrompts.reset);

  test(
    "the stored key is per signed-in user and the count is collapsed-only",
    () {
      expect(
        needsAttentionExpandedKey("owner"),
        "needs_attention_expanded_owner",
      );
      expect(
        needsAttentionExpandedKey("demo-marcus"),
        "needs_attention_expanded_demo-marcus",
      );
      expect(
        NeedsAttentionSection.header(expanded: true, count: 116),
        "NEEDS ATTENTION",
      );
      expect(
        NeedsAttentionSection.header(expanded: false, count: 116),
        "NEEDS ATTENTION (116)",
      );
      expect(
        NeedsAttentionSection.header(expanded: false, count: null),
        "NEEDS ATTENTION",
      );
    },
  );

  testWidgets("the section starts expanded with categories collapsed", (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await _pump(tester, container, "owner");

    for (final userId in const ["owner", "demo-marcus"]) {
      container.read(trainerAuthProvider.notifier).signIn(userId);
      await tester.pump();
      await tester.pumpAndSettle();

      _expectExpandedHeader(tester);
      expect(_sectionTurns(tester), 0.5);
      _expectCategoriesCollapsed(tester);
      expect(
        (await SharedPreferences.getInstance()).getBool(
          needsAttentionExpandedKey(userId),
        ),
        isNull,
      );
    }
  });

  testWidgets(
    "tapping the header collapses it and the saved choice comes back",
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await _pump(tester, container, "owner");
      final total = _categoryTotal(tester);
      expect(total, greaterThan(0));

      await tester.ensureVisible(
        find.byKey(const Key("needs-attention-header")),
      );
      await tester.tap(find.byKey(const Key("needs-attention-header")));
      await tester.pumpAndSettle();

      _expectCollapsed(tester, total);
      expect(_sectionTurns(tester), 0);
      expect(
        (await SharedPreferences.getInstance()).getBool(
          "needs_attention_expanded_owner",
        ),
        isFalse,
      );

      await _reopen(tester, container);
      _expectCollapsed(tester, total);
      expect(
        (await SharedPreferences.getInstance()).getBool(
          "needs_attention_expanded_owner",
        ),
        isFalse,
      );

      // A different person has their own choice, which starts expanded.
      container.read(trainerAuthProvider.notifier).signIn("demo-marcus");
      await tester.pump();
      await tester.pumpAndSettle();
      _expectExpandedHeader(tester);
      _expectCategoriesCollapsed(tester);

      container.read(trainerAuthProvider.notifier).signIn("owner");
      await tester.pump();
      await tester.pumpAndSettle();
      _expectCollapsed(tester, total);
    },
  );

  testWidgets("categories start collapsed again each time the screen opens", (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await _pump(tester, container, "owner");
    _expectCategoriesCollapsed(tester);

    final workout = find.byKey(
      const Key("attention-header-No workout program"),
    );
    await tester.ensureVisible(workout);
    await tester.tap(workout);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key("needs-attention-groups")),
        matching: find.text("Taylor Brooks"),
      ),
      findsOneWidget,
    );

    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where((key) => key.startsWith("needs_attention_")),
      isEmpty,
    );

    await _reopen(tester, container);
    _expectExpandedHeader(tester);
    _expectCategoriesCollapsed(tester);
    expect(
      find.descendant(
        of: find.byKey(const Key("needs-attention-groups")),
        matching: find.text("Taylor Brooks"),
      ),
      findsNothing,
    );
  });
}

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container,
  String userId,
) async {
  container.read(trainerAuthProvider.notifier).signIn(userId);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: TrainerHomeScreen())),
    ),
  );
  await tester.pump();
}

Future<void> _reopen(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: TrainerHomeScreen())),
    ),
  );
  // The saved choice is read after the first frame.
  await tester.pump();
  await tester.pump();
  await tester.pumpAndSettle();
}

void _expectExpandedHeader(WidgetTester tester) {
  expect(find.text("NEEDS ATTENTION"), findsOneWidget);
  expect(find.textContaining("NEEDS ATTENTION ("), findsNothing);
  final text = tester.widget<Text>(find.text("NEEDS ATTENTION"));
  expect(text.style?.color, AppColors.mute);
  expect(text.style?.fontSize, 11);
  expect(text.style?.fontWeight, FontWeight.w700);
  expect(text.style?.letterSpacing, 1.5);
}

void _expectCollapsed(WidgetTester tester, int total) {
  final label = "NEEDS ATTENTION ($total)";
  expect(find.text(label), findsOneWidget);
  expect(find.text("NEEDS ATTENTION"), findsNothing);
  final text = tester.widget<Text>(find.text(label));
  expect(text.style?.color, AppColors.mute);
  expect(text.style?.fontSize, 11);
  expect(text.style?.fontWeight, FontWeight.w700);
  expect(text.style?.letterSpacing, 1.5);
  expect(find.byType(AttentionGroupSection), findsNothing);
  expect(find.byKey(const Key("needs-attention-groups")), findsNothing);
}

void _expectCategoriesCollapsed(WidgetTester tester) {
  final groups = find.byKey(const Key("needs-attention-groups"));
  expect(groups, findsOneWidget);
  final sections = tester.widgetList<AttentionGroupSection>(
    find.descendant(of: groups, matching: find.byType(AttentionGroupSection)),
  );
  expect(sections, isNotEmpty);
  for (final section in sections) {
    expect(
      find.byKey(Key("attention-header-${section.label}")),
      findsOneWidget,
    );
    for (final item in section.items) {
      final matches = section.roster.where(
        (client) => client.id == item.clientId,
      );
      if (matches.isEmpty) continue;
      expect(
        find.descendant(of: groups, matching: find.text(matches.first.name)),
        findsNothing,
      );
    }
  }
}

int _categoryTotal(WidgetTester tester) {
  final sections = tester.widgetList<AttentionGroupSection>(
    find.byType(AttentionGroupSection),
  );
  return sections.fold<int>(0, (sum, section) => sum + section.items.length);
}

double _sectionTurns(WidgetTester tester) {
  final rotation = tester.widget<AnimatedRotation>(
    find.descendant(
      of: find.byKey(const Key("needs-attention-header")),
      matching: find.byType(AnimatedRotation),
    ),
  );
  return rotation.turns;
}
