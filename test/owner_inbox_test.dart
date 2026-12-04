import "dart:io";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/chat/owner_inbox.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/comm_message.dart";
import "package:onefitness/data/models/squad.dart";
import "package:onefitness/data/models/squad_chat_message.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/trainer_providers.dart";

void main() {
  final chris = DateTime(2026, 11, 21, 15, 40);
  final business = DateTime(2026, 11, 21, 14, 15);
  final avery = DateTime(2026, 11, 20, 9);

  const roster = [
    ClientInfo(id: "alex", name: "Alex Rivera"),
    ClientInfo(id: "jordan", name: "Jordan Lee"),
    ClientInfo(id: "sam", name: "Sam Patel"),
    ClientInfo(id: "quiet", name: "Quiet Client"),
  ];
  const coaches = [
    Trainer(id: "chris", name: "Christina Legal", coachName: "Coach Chris"),
    Trainer(id: "avery", name: "Avery Legal", coachName: "Coach Avery"),
  ];

  Map<String, List<CommMessage>> comms() => {
        "alex": [
          CommMessage(id: "1", who: "client", text: "See you at 6.", at: "", trainerId: "chris", createdAt: chris),
          CommMessage(
            id: "2",
            who: "trainer",
            text: "Bring shoes.",
            at: "",
            trainerId: "chris",
            createdAt: chris.subtract(const Duration(hours: 1)),
          ),
        ],
        "jordan": [
          CommMessage(
            id: "3",
            who: "client",
            text: "Got your text about tomorrow.",
            at: "",
            trainerId: "chris",
            routedTo: "business",
            createdAt: business,
            readByCoach: true,
          ),
        ],
        "sam": [
          CommMessage(
            id: "4",
            who: "trainer",
            text: "Your new program is in.",
            at: "",
            trainerId: "avery",
            createdAt: avery,
            readByCoach: true,
          ),
        ],
      };

  List<OwnerInboxRow> inbox({Set<String> unread = const {}}) => ownerClientThreads(
        roster: roster,
        commsByClient: comms(),
        coaches: coaches,
        ownerIds: {"owner-1"},
        unreadKeys: unread,
      );

  test("the owner sees every thread, newest first, with coach names", () {
    final rows = inbox(unread: {"owner:alex:chris"});

    expect(rows.map((row) => row.title).toList(), ["Alex Rivera", "Jordan Lee", "Sam Patel"]);
    expect(rows.map((row) => row.coachLabel).toList(), ["Coach Chris", kOneFitnessLabel, "Coach Avery"]);
    expect(rows.first.preview, "See you at 6.");
    expect(rows.first.unread, isTrue);
    expect(rows[1].unread, isFalse);
    expect(rows.any((row) => row.coachLabel.contains("Legal")), isFalse);
    expect(rows.any((row) => row.title == "Quiet Client"), isFalse);
  });

  test("unread comes from the owner's own read marks, not a shared flag", () {
    // Alex's message has readByCoach false, but the owner has opened it.
    expect(inbox().first.unread, isFalse);
    expect(inbox(unread: {"owner:alex:chris"}).first.unread, isTrue);
  });

  test("a text routed to the business stays with ONE Fitness", () {
    final jordan = inbox().firstWhere((row) => row.clientId == "jordan");
    expect(jordan.coachKey, kOwnerBusinessKey);
    expect(jordan.coachLabel, kOneFitnessLabel);
    final thread = messagesForOwnerThread(
      comms()["jordan"]!,
      coachKey: kOwnerBusinessKey,
      ownerIds: {"owner-1"},
    );
    expect(thread, hasLength(1));
    expect(
      messagesForOwnerThread(comms()["jordan"]!, coachKey: "chris", ownerIds: {"owner-1"}),
      isEmpty,
    );
  });

  test("the coach filter and client search narrow the list", () {
    final rows = inbox();
    final team = OwnerInboxRow(
      id: "pair:chris:avery",
      clientId: null,
      coachKey: "pair:chris:avery",
      title: "Coach Chris ↔ Coach Avery",
      coachLabel: kTeamChatLabel,
      preview: "Can you cover my 5?",
      at: DateTime(2026, 11, 16, 11),
      unread: false,
      team: true,
      participantIds: {"chris", "avery"},
    );
    final all = [...rows, team]..sort((a, b) => b.at.compareTo(a.at));

    expect(filterOwnerInbox(all, coachKey: "chris").map((row) => row.title), ["Alex Rivera", "Coach Chris ↔ Coach Avery"]);
    expect(filterOwnerInbox(all, coachKey: kOwnerBusinessKey).map((row) => row.clientId), ["jordan"]);
    expect(filterOwnerInbox(all, coachKey: kOwnerFilterAll, query: "jor").single.clientId, "jordan");
    expect(filterOwnerInbox(all, coachKey: kOwnerCoachChatsKey).map((row) => row.title), ["Coach Chris ↔ Coach Avery"]);
    expect(kTeamChatLabel, "Coach Chats");
    expect(ownerCoachFilters(coaches).map((option) => option.label), [
      "All coaches",
      "Coach Chats",
      "Squad chats",
      "Coach Avery",
      "Coach Chris",
      kOneFitnessBusinessLabel,
    ]);
    expect(ownerCoachFilters(coaches).map((option) => option.key), [
      kOwnerFilterAll,
      kOwnerCoachChatsKey,
      kOwnerSquadChatsKey,
      "avery",
      "chris",
      kOwnerBusinessKey,
    ]);
  });

  test("squad rows list only squads with messages and hide shared progress", () {
    final textAt = DateTime(2026, 12, 1, 18, 5);
    final shareAt = DateTime(2026, 12, 2, 8, 15);
    final older = DateTime(2026, 11, 30, 12);
    final squads = [
      Squad(
        id: "quiet",
        name: "Quiet Squad",
        leadId: "m1",
        memberIds: const ["m1"],
      ),
      Squad(
        id: "morning",
        name: "Morning Crew",
        leadId: "m1",
        memberIds: const ["m1", "m2", "m3", "m4"],
        chat: [
          SquadChatMessage(
            id: textAt.microsecondsSinceEpoch.toString(),
            from: "m2",
            at: "display only",
            text: "Leg day tomorrow",
          ),
        ],
      ),
      Squad(
        id: "lifts",
        name: "Lift Club",
        leadId: "m1",
        memberIds: const ["m1", "m2"],
        chat: [
          SquadChatMessage(
            id: older.microsecondsSinceEpoch.toString(),
            from: "m1",
            at: "old",
            text: "Ignore this older line",
          ),
          SquadChatMessage(
            id: shareAt.microsecondsSinceEpoch.toString(),
            from: "m2",
            at: "display only",
            text: "170 lbs down, Back Squat, progress photo",
            type: "shared_progress",
            shareKind: "measurements",
            payload: const {
              "values": [180, 175, 170],
              "latestValue": 170,
              "trend": "down",
              "exercises": ["Back Squat", "Bench Press"],
              "series": {"Back Squat": [185, 205]},
              "img": "data:image/png;base64,iVBORw0KGgoAAA",
            },
          ),
        ],
      ),
      const Squad(
        id: "photo-only",
        name: "",
        leadId: "m9",
        memberIds: ["m9"],
        chat: [
          SquadChatMessage(
            id: "not-a-clock",
            from: "m9",
            at: "whenever",
            type: "shared_progress",
            shareKind: "photo",
            payload: {"img": "data:image/jpeg;base64,AAAA"},
          ),
        ],
      ),
    ];

    final rows = ownerSquadThreads(squads);
    expect(rows.map((row) => row.id), ["squad:lifts", "squad:morning", "squad:photo-only"]);
    expect(rows.map((row) => row.title), ["Lift Club", "Morning Crew", "Squad"]);
    expect(rows.every((row) => row.squad && !row.unread && row.clientId == null), isTrue);

    final lifts = rows.first;
    expect(lifts.coachLabel, "Squad · 2 members");
    expect(lifts.at, shareAt);
    expect(lifts.preview, kSquadSharedProgressPreview);
    expect(lifts.preview, isNot(contains("170")));
    expect(lifts.preview, isNot(contains("Squat")));
    expect(lifts.preview, isNot(contains("Bench")));
    expect(lifts.preview, isNot(contains("base64")));
    expect(lifts.preview, isNot(contains("photo")));
    expect(lifts.preview, isNot(contains("lbs")));

    final morning = rows[1];
    expect(morning.coachLabel, "Squad · 4 members");
    expect(morning.preview, "Leg day tomorrow");
    expect(morning.at, textAt);

    final photo = rows[2];
    expect(photo.preview, "Shared progress");
    expect(photo.preview, isNot(contains("AAAA")));
    expect(photo.at, DateTime.fromMillisecondsSinceEpoch(0));
  });

  test("the squad filter shows only squad rows, and All coaches hides them", () {
    final rows = inbox();
    final team = OwnerInboxRow(
      id: "pair:chris:avery",
      clientId: null,
      coachKey: "pair:chris:avery",
      title: "Coach Chris ↔ Coach Avery",
      coachLabel: kTeamChatLabel,
      preview: "Can you cover my 5?",
      at: DateTime(2026, 11, 16, 11),
      unread: true,
      team: true,
      participantIds: {"chris", "avery"},
    );
    final squads = ownerSquadThreads([
      Squad(
        id: "morning",
        name: "Morning Crew",
        leadId: "m1",
        memberIds: const ["m1", "m2"],
        chat: [
          SquadChatMessage(
            id: DateTime(2026, 12, 3, 9).microsecondsSinceEpoch.toString(),
            from: "m1",
            at: "",
            text: "On my way",
          ),
        ],
      ),
    ]);
    final all = [...rows, team, ...squads];

    expect(filterOwnerInbox(all, coachKey: kOwnerFilterAll).any((row) => row.squad), isFalse);
    expect(
      filterOwnerInbox(all, coachKey: kOwnerFilterAll).map((row) => row.title),
      contains("Coach Chris ↔ Coach Avery"),
    );
    expect(filterOwnerInbox(all, coachKey: kOwnerFilterAll, query: "morn"), isEmpty);
    expect(filterOwnerInbox(all, coachKey: kOwnerSquadChatsKey).map((row) => row.title), ["Morning Crew"]);
    expect(filterOwnerInbox(all, coachKey: kOwnerSquadChatsKey).every((row) => row.squad && !row.unread), isTrue);
    expect(filterOwnerInbox(all, coachKey: kOwnerSquadChatsKey, query: "morn").single.id, "squad:morning");
    expect(filterOwnerInbox(all, coachKey: kOwnerCoachChatsKey).any((row) => row.squad), isFalse);
    expect(filterOwnerInbox(all, coachKey: kOwnerCoachChatsKey).single.title, "Coach Chris ↔ Coach Avery");
    expect(filterOwnerInbox(all, coachKey: "chris").any((row) => row.squad), isFalse);
    expect(filterOwnerInbox(all, coachKey: kOwnerBusinessKey).any((row) => row.squad), isFalse);
  });

  test("opening one thread does not pull in the other coach", () {
    final alex = [
      ...comms()["alex"]!,
      CommMessage(id: "9", who: "client", text: "Question for the gym.", at: "", routedTo: "business", createdAt: business),
    ];
    final coachThread = messagesForOwnerThread(alex, coachKey: "chris", ownerIds: {"owner-1"});
    expect(coachThread.map((m) => m.id), ["2", "1"]);
  });

  test("the migration lets the owner read every message and ignores assignment", () {
    final sql = File("supabase/migrations/20261121200000_owner_reads_all_messages.sql").readAsStringSync();
    final code = sql.split("\n").where((line) => !line.trimLeft().startsWith("--")).join("\n");
    expect(code.contains("primary_trainer_id"), isFalse);
    expect(sql, contains("current_user_role()) in ('coach', 'owner')"));
    expect(sql, contains("'owner:' || m.client_id::text"));
    expect(sql, contains("m.routed_to = 'business'"));
    expect(sql, contains("is_owner()"));
  });

  test("a later record refresh keeps the messages already loaded", () {
    clearLoadedComms();
    final container = ProviderContainer();
    addTearDown(() {
      clearLoadedComms();
      container.dispose();
    });
    final notifier = container.read(trainerClientRecordsProvider.notifier);
    notifier.setAll(const {"alex": ClientRecord(id: "alex")});
    notifier.mergeComms({
      "alex": [
        CommMessage(id: "1", who: "client", text: "Hello", at: "", trainerId: "chris", createdAt: chris),
      ],
    });
    notifier.setAll(const {"alex": ClientRecord(id: "alex")});
    expect(container.read(trainerClientRecordsProvider)["alex"]!.comms.single.text, "Hello");
  });
}
