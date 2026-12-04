import "dart:io";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/models/roster_client.dart";
import "package:onefitness/data/models/squad.dart";
import "package:onefitness/data/models/squad_chat_message.dart";
import "package:onefitness/features/client/squad/squad_chat_tab.dart";

void main() {
  const members = [
    RosterClient(id: "m1", name: "Alex"),
    RosterClient(id: "m2", name: "Jordan"),
  ];
  final squad = Squad(
    id: "morning",
    name: "Morning Crew",
    leadId: "m1",
    memberIds: const ["m1", "m2"],
    chat: [
      SquadChatMessage(
        id: DateTime(2026, 12, 1, 9).microsecondsSinceEpoch.toString(),
        from: "m2",
        at: "9:00 AM",
        text: "See you at 6.",
      ),
    ],
  );

  Future<void> pump(WidgetTester tester, {required bool readOnly}) async {
    AppColors.apply(AppPalette.dark);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: SquadChatTab(squad: squad, members: members, readOnly: readOnly),
        ),
      ),
    ));
    await tester.pump();
  }

  testWidgets("members see the composer and who can view the chat", (tester) async {
    await pump(tester, readOnly: false);
    expect(find.text("See you at 6."), findsOneWidget);
    expect(find.text("Visible to squad members and ONE Fitness staff."), findsOneWidget);
    expect(find.text("Message your Squad…"), findsOneWidget);
    expect(find.text("Squad members only · read-only for ONE Fitness staff"), findsNothing);
  });

  testWidgets("staff open the thread read-only, with no composer", (tester) async {
    await pump(tester, readOnly: true);
    expect(find.text("See you at 6."), findsOneWidget);
    expect(find.text("Squad members only · read-only for ONE Fitness staff"), findsOneWidget);
    expect(find.text("Message your Squad…"), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text("Visible to squad members and ONE Fitness staff."), findsNothing);
  });

  test("only the owner chat screen opens squad threads, and it is read-only", () {
    final src = File("lib/features/trainer/chat/coach_chat_screen.dart").readAsStringSync();
    expect(src, contains("ownerSquadThreads"));
    expect(src, contains("ref.watch(squadsProvider)"));
    expect(src, contains("readOnly: true"));
    expect(src, contains('labels: const ["All chats", kTeamChatLabel]'));
    expect(src.contains("kSquadChatLabel"), isFalse);
  });
}
