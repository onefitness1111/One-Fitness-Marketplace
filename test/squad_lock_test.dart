import "dart:io";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/models/squad.dart";
import "package:onefitness/data/models/squad_chat_append.dart";
import "package:onefitness/data/models/squad_chat_message.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/clients/squad_tab.dart";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  const lead = "11111111-1111-1111-1111-111111111111";
  const other = "22222222-2222-2222-2222-222222222222";

  Squad squad({List<SquadChatMessage> chat = const []}) => Squad(
        id: "1730000000000000",
        name: "Morning crew",
        leadId: lead,
        memberIds: [lead, other],
        memberMeta: {lead: const SquadMemberMeta(paymentEnabled: true)},
        pendingInvites: [SquadInvite(clientId: other, sentAt: "Dec 1", status: "pending")],
        activity: [
          SquadActivityEntry(id: "a1", type: "squad_created", at: "Dec 1", description: "Created"),
        ],
        chat: chat,
      );

  SquadChatMessage message({String id = "m2", String from = lead, String text = "hello"}) =>
      SquadChatMessage(id: id, from: from, at: "Dec 4, 1:00 PM", text: text);

  test("a chat send is one prepended message and nothing else", () {
    final before = squad(chat: [message(id: "m1", text: "older")]);
    final entry = message();
    final after = before.copyWith(chat: [entry, ...before.chat]);

    expect(isSquadChatPrepend(before, after), isTrue);
    expect(after.chat.first.text, "hello");
    expect(after.chat[1].id, "m1");
  });

  test("an invite, an activity note, or a rewritten thread is not a chat append", () {
    final before = squad(chat: [message(id: "m1")]);
    final entry = message();

    expect(
      isSquadChatPrepend(
        before,
        before.copyWith(pendingInvites: const []),
      ),
      isFalse,
    );
    expect(
      isSquadChatPrepend(
        before,
        before.copyWith(chat: [entry, ...before.chat]).withActivity("invite_sent", description: "Invited"),
      ),
      isFalse,
    );
    expect(
      isSquadChatPrepend(
        before,
        before.copyWith(chat: [entry]),
      ),
      isFalse,
    );
    expect(
      isSquadChatPrepend(
        before,
        before.copyWith(memberMeta: {lead: const SquadMemberMeta(relationship: "spouse")}),
      ),
      isFalse,
    );
    expect(sameSquadChat(before.chat, before.copyWith(pendingInvites: const []).chat), isTrue);
  });

  test("the chat send path calls append_squad_chat_message and an empty load stays empty", () {
    final bootstrap = File("lib/data/providers/supabase_bootstrap_provider.dart").readAsStringSync();
    final service = File("lib/core/supabase/supabase_service.dart").readAsStringSync();
    final chatTab = File("lib/features/client/squad/squad_chat_tab.dart").readAsStringSync();
    final lifts = File("lib/features/client/log_progress/exercise_lifts_tab.dart").readAsStringSync();
    final measurements = File("lib/features/client/log_progress/measurements_tab.dart").readAsStringSync();
    final photos = File("lib/features/client/log_progress/progress_photos_tab.dart").readAsStringSync();

    expect(bootstrap, contains("isSquadChatPrepend(squad, next)"));
    expect(bootstrap, contains("appendSquadChatMessage(squad.id, next.chat.first)"));
    expect(bootstrap, contains("sameSquadChat(squad.chat, next.chat) ? null : next.chat"));
    expect(service, contains('rpc("append_squad_chat_message"'));
    expect(service, contains('"p_squad_id": squadId'));
    expect(service, contains("if (rows.isEmpty) return const <Squad>[]"));

    for (final src in [chatTab, lifts, measurements, photos]) {
      expect(src, contains("chat: [entry, ..."));
    }
  });

  test("the migration locks squads to members and the owner", () {
    final sql = File("supabase/migrations/20261205100000_lock_squads.sql").readAsStringSync();

    expect(sql, contains("(select public.is_owner())"));
    expect(sql, contains("drop policy if exists squads_select_authenticated on public.squads"));
    expect(sql, contains("drop policy if exists squads_update_authenticated on public.squads"));
    expect(sql, contains("drop policy if exists squads_insert_authenticated on public.squads"));
    expect(sql, contains("create policy squads_select_member_or_owner"));
    expect(sql, contains("create policy squads_update_member_or_owner"));
    expect(sql, contains("create policy squads_insert_lead_or_owner"));
    expect(sql, contains("public.caller_is_squad_member(lead_id, member_ids)"));
    expect(sql, contains("(select public.current_user_role()) = 'client'"));
    expect(sql, contains("lead_id = (select auth.uid())"));
    expect(sql, contains("with check ("));
    expect(sql, contains("revoke truncate, trigger, references on table public.squads from authenticated, anon"));
    expect(sql, contains("function public.append_squad_chat_message(p_squad_id text, p_message jsonb)"));
    expect(sql, contains("jsonb_build_object('from', v_uid::text)"));
    expect(sql, contains("revoke all on function public.append_squad_chat_message(text, jsonb) from public, anon"));
    expect(sql, contains("grant execute on function public.append_squad_chat_message(text, jsonb) to authenticated, service_role"));
    expect(sql, contains("squads_delete_staff_only is missing"));
    expect(sql.contains("drop policy if exists squads_delete_staff_only"), isFalse);
    expect(sql, contains("member_ids is jsonb"));
    expect(sql, isNot(contains("append_squad_chat_message(p_squad_id uuid")));

    final selectPolicy = sql.split("create policy squads_select_member_or_owner").last.split("drop policy if exists squads_update_member_or_owner").first;
    expect(selectPolicy.contains("'coach'"), isFalse);

    final rollback = sql.split("-- Rollback.").last;
    expect(rollback, contains("create policy squads_select_authenticated"));
    expect(rollback, contains("grant truncate, trigger, references on table public.squads to authenticated, anon"));
    expect(rollback, contains("drop function if exists public.append_squad_chat_message(text, jsonb)"));
  });

  test("account deletion still updates squads with the service role", () {
    for (final path in [
      "supabase/functions/delete-account/index.ts",
      "supabase/functions/delete-client-account/index.ts",
    ]) {
      final src = File(path).readAsStringSync();
      expect(src, contains("createClient(SUPABASE_URL, SERVICE_ROLE_KEY)"), reason: path);
      expect(src, contains('admin.from("squads")'), reason: path);
      expect(src.contains('authed.from("squads")') || src.contains('authedClient.from("squads")'), isFalse, reason: path);
      final serviceAt = src.indexOf("SERVICE_ROLE_KEY");
      final squadAt = src.indexOf('admin.from("squads")');
      expect(serviceAt, greaterThanOrEqualTo(0), reason: path);
      expect(serviceAt, lessThan(squadAt), reason: path);
    }
  });

  testWidgets("a coach with no squad rows sees a plain empty state", (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(trainerAuthProvider.notifier).signIn("demo-marcus");
    container.read(squadsProvider.notifier).setAll(const []);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: SquadTab(clientId: "demo-alex")),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text("No squad to show"), findsOneWidget);
    expect(find.text("Squad chats stay with the members and the owner."), findsOneWidget);
    expect(find.text("Create Squad for Alex"), findsNothing);
    expect(find.text("Will this Squad share a membership or session package?"), findsNothing);
  });

  testWidgets("the owner still gets the create form when the client has no squad", (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(trainerAuthProvider.notifier).signIn("owner");
    container.read(squadsProvider.notifier).setAll(const []);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: SquadTab(clientId: "demo-alex")),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text("No squad to show"), findsNothing);
    expect(find.text("Alex Morgan isn't in a Squad yet"), findsOneWidget);
    expect(find.text("Create Squad for Alex"), findsOneWidget);
  });
}
