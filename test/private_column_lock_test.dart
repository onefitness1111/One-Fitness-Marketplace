import "dart:io";

import "package:flutter_test/flutter_test.dart";

/// The signed-in app must not ask PostgREST for a private column. The
/// migration allow-list is what `authenticated` may SELECT.
void main() {
  final migration = File(
    "supabase/migrations/20261204200000_lock_private_profile_columns.sql",
  ).readAsStringSync();
  final service = File("lib/core/supabase/supabase_service.dart").readAsStringSync();

  const privateColumns = [
    "email",
    "phone",
    "billing_address",
    "commission_rate",
    "stripe_customer_id",
    "stripe_subscription_id",
    "emergency_contact_phone",
    "payout_rate_cents",
    "payout_mode",
    "referral_commission_percent",
    "calendar_token",
    "secondary_coach_name",
    "balance_cents",
  ];

  test("the migration revokes table select and does not grant private columns", () {
    expect(
      migration,
      contains(
        "revoke select on table public.profiles, public.clients, public.trainers",
      ),
    );
    expect(migration, contains("from public, anon, authenticated"));
    expect(migration, contains("primary_trainer_id must stay readable"));
    expect(migration, contains("service_role is not changed"));
    expect(migration.contains("primary_trainer_id = auth.uid()"), isFalse);
    expect(migration.contains("primary_trainer_id = (select auth.uid())"), isFalse);

    final allow = _allowList(migration);
    expect(allow, contains("clients.primary_trainer_id"));
    expect(allow, contains("clients.booking_location"));
    expect(allow, contains("trainers.coach_name"));
    expect(allow, isNot(contains("profiles.email")));
    expect(allow, isNot(contains("profiles.phone")));
    expect(allow, isNot(contains("profiles.name")));
    expect(allow, isNot(contains("clients.billing_address")));
    expect(allow, isNot(contains("trainers.commission_rate")));
    for (final column in privateColumns) {
      expect(
        allow.any((entry) => entry.endsWith(".$column")),
        isFalse,
        reason: "$column is on the allow list",
      );
    }
  });

  test("app selects stay inside the allow list", () {
    final allow = _allowList(migration);
    for (final listName in ["_clientColumns", "_trainerColumns", "dashboardTrainerColumns"]) {
      final cols = _quotedColumnList(listName == "dashboardTrainerColumns"
          ? File("lib/data/providers/dashboard_load.dart").readAsStringSync()
          : service, listName);
      expect(cols, isNotEmpty, reason: listName);
      for (final col in cols) {
        final table = listName.contains("trainer") || listName.contains("Trainer")
            ? "trainers"
            : "clients";
        expect(allow, contains("$table.$col"), reason: "$listName selects $col");
        expect(privateColumns, isNot(contains(col)));
      }
    }

    final selects = RegExp(
      r"""from\("(profiles|clients|trainers)"\)\s*\.select\("([^"]*)"\)""",
    ).allMatches(service);
    expect(selects, isNotEmpty);
    for (final match in selects) {
      final table = match.group(1)!;
      final raw = match.group(2)!;
      expect(raw, isNot("*"));
      for (final col in raw.split(",").map((part) => part.trim()).where((part) => part.isNotEmpty)) {
        expect(allow, contains("$table.$col"), reason: "$table select $col");
      }
    }
  });

  test("directory and contact functions keep an explicit auth check", () {
    expect(migration, contains("function public.profile_directory()"));
    expect(migration, contains("function public.profile_contact_for(p_ids uuid[])"));
    expect(migration, contains("function public.client_billing_address(p_client uuid)"));
    expect(migration, contains("function public.trainer_pay_for(p_ids uuid[])"));
    expect(migration, contains("function public.blocked_people_names()"));
    expect(migration, contains("set search_path = public"));
    expect(migration, contains("security definer"));
    expect(migration, contains("Not allowed to read that billing address."));
    expect(service, contains('rpc("blocked_people_names")'));
  });
}

Set<String> _allowList(String migration) {
  final body = migration.split("insert into _private_lock_allow").last.split(";").first;
  return RegExp(r"\('([a-z0-9_]+)', '([a-z0-9_]+)'\)")
      .allMatches(body)
      .map((m) => "${m.group(1)}.${m.group(2)}")
      .toSet();
}

List<String> _quotedColumnList(String source, String constName) {
  final match = RegExp(
    '$constName\\s*=\\s*"([^"]+)"',
    dotAll: true,
  ).firstMatch(source);
  if (match == null) return const [];
  return match
      .group(1)!
      .split(",")
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();
}
