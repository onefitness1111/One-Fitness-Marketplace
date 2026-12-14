import "package:flutter_test/flutter_test.dart";

import "dart:convert";

import "package:crypto/crypto.dart";
import "package:onefitness/core/utils/chat_channels.dart";
import "package:onefitness/core/utils/merge_token_utils.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/membership_plan.dart";

/// Merge tokens are what let one contract serve every client. The failure
/// that matters is a silent one: a token that doesn't resolve must stay
/// visible in the text rather than vanishing, because a membership
/// agreement that quietly loses the price is worse than one that obviously
/// hasn't been finished.
void main() {
  const client = ClientInfo(
    id: "c1",
    name: "Tina Smith",
    birthday: "1990-04-02",
    billingAnchorDay: 14,
    plans: [
      ClientPlanEnrollment(planId: "p1", status: "active", startDate: "2026-09-01"),
    ],
  );

  const plan = MembershipPlan(
    id: "p1",
    name: "8 Sessions / Month",
    kind: PlanKind.membership,
    priceCents: 48000,
    maxSessions: 8,
  );

  Map<String, String> values({MembershipPlan? forPlan = plan, String? business = "ONE Fitness"}) =>
      buildMergeTokenValues(info: client, businessName: business, plan: forPlan);

  group("the client's own details", () {
    test("name is split and offered whole", () {
      final v = values();
      expect(v["client_full_name"], "Tina Smith");
      expect(v["client_first_name"], "Tina");
      expect(v["client_last_name"], "Smith");
    });

    test("a one-word name leaves the last name blank rather than repeating it", () {
      final v = buildMergeTokenValues(info: const ClientInfo(id: "c1", name: "Cher"));
      expect(v["client_first_name"], "Cher");
      expect(v["client_last_name"], "");
    });
  });

  group("the gym and the plan", () {
    test("business name comes through", () {
      expect(values()["business_name"], "ONE Fitness");
    });

    test("the monthly charge is the plan's price", () {
      expect(values()["billing_amount"], r"$480.00");
    });

    test("a price agreed for this client replaces the plan list price", () {
      const agreed = ClientInfo(
        id: "c1",
        name: "Tina Smith",
        plans: [
          ClientPlanEnrollment(
            planId: "p1",
            status: "active",
            startDate: "2026-09-01",
            priceCents: 42310,
            isCustomPrice: true,
          ),
        ],
      );
      final v = buildMergeTokenValues(info: agreed, plan: plan);
      expect(v["billing_amount"], r"$423.10");
      expect(v["package_price"], r"$423.10");
      expect(v["access_price"], r"$423.10");
      expect(v["program_price"], r"$423.10");
      // $423.10 across 8 sessions.
      expect(v["session_rate"], r"$52.89");
      expect(v["billing_amount"], isNot(contains("432")));
    });

    test("the per-session rate is derived from the allowance", () {
      // $480 across 8 sessions.
      expect(values()["session_rate"], r"$60.00");
    });

    test("sessions per month comes from the plan", () {
      expect(values()["sessions_per_month"], "8");
    });

    test("the billing date reads as an ordinal", () {
      expect(values()["billing_anchor_date"], "14th");
    });

    test("ordinals are right for the awkward numbers", () {
      String anchorFor(int day) => buildMergeTokenValues(
            info: ClientInfo(id: "c1", name: "T", billingAnchorDay: day),
          )["billing_anchor_date"]!;
      expect(anchorFor(1), "1st");
      expect(anchorFor(2), "2nd");
      expect(anchorFor(3), "3rd");
      expect(anchorFor(4), "4th");
      // The teens are the trap: 11th, not 11st.
      expect(anchorFor(11), "11th");
      expect(anchorFor(12), "12th");
      expect(anchorFor(13), "13th");
      expect(anchorFor(21), "21st");
      expect(anchorFor(22), "22nd");
    });

    test("the start date is the client's own enrolment date", () {
      expect(values()["membership_start_date"], "September 1, 2026");
    });
  });

  group("when something isn't known", () {
    test("a general waiver with no plan leaves plan tokens blank", () {
      final v = values(forPlan: null);
      expect(v["billing_amount"], "");
      expect(v["session_rate"], "");
      expect(v["plan_name"], "");
    });

    test("a plan with no session allowance gives no per-session rate", () {
      // An unlimited membership divided by zero sessions would otherwise
      // read "$0.00", as though sessions were free.
      const unlimited = MembershipPlan(
        id: "p2",
        name: "Unlimited",
        kind: PlanKind.membership,
        priceCents: 30000,
      );
      final v = buildMergeTokenValues(info: client, plan: unlimited);
      expect(v["session_rate"], "");
      expect(v["billing_amount"], r"$300.00");
    });

    test("no billing anchor set leaves the date blank", () {
      final v = buildMergeTokenValues(info: const ClientInfo(id: "c1", name: "T"));
      expect(v["billing_anchor_date"], "");
    });

    test("a start date is not invented before the plan is bought", () {
      final v = buildMergeTokenValues(
        info: const ClientInfo(id: "c1", name: "T"),
        plan: plan,
      );
      expect(v["membership_start_date"], kMembershipStartFallback);
      expect(v["membership_start_date"], isNot(contains("2026")));
    });
  });

  group("substitution into a document", () {
    test("a known token is replaced", () {
      expect(
        resolveMergeTokens("Welcome {{client_full_name}}.", values()),
        "Welcome Tina Smith.",
      );
    });

    test("spacing inside the braces is tolerated", () {
      expect(resolveMergeTokens("{{ client_first_name }}", values()), "Tina");
    });

    test("an unknown token stays visible instead of disappearing", () {
      // The whole point: a typo must be obvious to whoever wrote the
      // contract, not silently blank out a clause.
      expect(
        resolveMergeTokens("Charge {{billingamount}} monthly.", values()),
        "Charge {{billingamount}} monthly.",
      );
    });

    test("square brackets are not a token syntax", () {
      // A contract written with [billingamount] renders literally.
      expect(
        resolveMergeTokens("Charge [billingamount] monthly.", values()),
        "Charge [billingamount] monthly.",
      );
    });

    test("a whole clause resolves end to end", () {
      const clause =
          "{{business_name}} will charge {{billing_amount}} on the {{billing_anchor_date}} "
          "for {{sessions_per_month}} sessions at {{session_rate}} each.";
      expect(
        resolveMergeTokens(clause, values()),
        r"ONE Fitness will charge $480.00 on the 14th for 8 sessions at $60.00 each.",
      );
    });
  });

  group("the structural markers", () {
    test("inline initial markers are counted in document order", () {
      const body = "A {{initial_1}} B {{initial_2}} C {{initial_3}}";
      expect(RegExp(r"\{\{\s*initial_\d+\s*\}\}").allMatches(body).length, 3);
    });

    test("readable text points numbered markers at the boxes below", () {
      final text = readableWaiverText("Clause one. {{initial_1}}", values());
      expect(text, contains("initial box 1 below"));
    });

    test("a bare signature marker is removed from the reading text", () {
      // It's captured in its own step, not inline.
      final text = readableWaiverText("Sign here: {{signature}}", values());
      expect(text, isNot(contains("{{signature}}")));
    });
  });

  // 10:30pm Pacific on December 13, 2026. The gym's calendar day, not UTC.
  final signingAt = DateTime.utc(2026, 12, 14, 6, 30);

  const eightSessions = MembershipPlan(
    id: "pkg-8",
    name: "8-Session One-on-One",
    kind: PlanKind.package,
    priceCents: 64000,
    maxSessions: 8,
    allowedTypes: ["one-on-one"],
    expirationEnabled: true,
    expirationDays: 90,
  );

  group("package, access, membership and program agreements", () {
    test("an 8-session package fills price, rate, purchase date and expiration", () {
      final v = buildMergeTokenValues(
        info: const ClientInfo(id: "c1", name: "Jordan Hale"),
        businessName: kMarketplaceName,
        plan: eightSessions,
        now: signingAt,
      );
      expect(v["business_name"], "ONE Fitness Marketplace");
      expect(v["package_price"], r"$640.00");
      expect(v["session_rate"], r"$80.00");
      expect(v["purchase_date"], "December 13, 2026");
      expect(v["package_expiration"], "March 13, 2027");
      const body =
          "{{business_name}} charges {{package_price}} ({{session_rate}} per session) "
          "purchased on {{purchase_date}}, expiring on {{package_expiration}}.";
      expect(
        readableWaiverText(body, v),
        r"ONE Fitness Marketplace charges $640.00 ($80.00 per session) "
        "purchased on December 13, 2026, expiring on March 13, 2027.",
      );
      expect(readableWaiverText(body, v), isNot(contains("{{")));
    });

    test("a package with expiration turned off says there is no expiration date", () {
      const open = MembershipPlan(
        id: "pkg-8",
        name: "8-Session One-on-One",
        kind: PlanKind.package,
        priceCents: 64000,
        maxSessions: 8,
        expirationEnabled: false,
        expirationDays: 90,
      );
      final v = buildMergeTokenValues(
        info: const ClientInfo(id: "c1", name: "Jordan Hale"),
        plan: open,
        now: signingAt,
      );
      expect(v["package_price"], r"$640.00");
      expect(v["package_expiration"], kNoExpirationDate);
      expect(
        readableWaiverText("Expires on {{package_expiration}}.", v),
        "Expires on no expiration date.",
      );
    });

    test("an owner-set custom price is what the package agreement shows", () {
      const agreed = ClientInfo(
        id: "c1",
        name: "Riley Chen",
        plans: [
          ClientPlanEnrollment(
            planId: "pkg-8",
            status: "active",
            startDate: "2026-11-02",
            priceCents: 56000,
            isCustomPrice: true,
          ),
        ],
      );
      final v = buildMergeTokenValues(info: agreed, plan: eightSessions, now: signingAt);
      expect(v["package_price"], r"$560.00");
      expect(v["billing_amount"], r"$560.00");
      expect(v["session_rate"], r"$70.00");
      expect(v["package_price"], isNot(contains("640")));
    });

    test("a cancelled enrollment's old price is not the price being agreed", () {
      const old = ClientInfo(
        id: "c1",
        name: "Riley Chen",
        plans: [
          ClientPlanEnrollment(
            planId: "pkg-8",
            status: "cancelled",
            startDate: "2025-01-01",
            priceCents: 100,
            isCustomPrice: true,
          ),
        ],
      );
      final v = buildMergeTokenValues(info: old, plan: eightSessions, now: signingAt);
      expect(v["package_price"], r"$640.00");
    });

    test("a membership fills the billing tokens from the plan and the client", () {
      final v = buildMergeTokenValues(
        info: const ClientInfo(id: "c1", name: "Tina Smith", billingAnchorDay: 14),
        businessName: "ONE Fitness Marketplace",
        plan: plan,
        now: signingAt,
      );
      expect(v["plan_name"], "8 Sessions / Month");
      expect(v["billing_amount"], r"$480.00");
      expect(v["sessions_per_month"], "8");
      expect(v["billing_anchor_date"], "14th");
      expect(v["membership_start_date"], kMembershipStartFallback);
      expect(v["purchase_date"], "December 13, 2026");
      expect(readableWaiverText("{{billing_amount}} on the {{billing_anchor_date}}", v), isNot(contains("{{")));
    });

    test("the plan's billing day is used when the client does not have one yet", () {
      const membership = MembershipPlan(
        id: "p1",
        name: "8 Sessions / Month",
        kind: PlanKind.membership,
        priceCents: 48000,
        maxSessions: 8,
        renewalDay: 21,
      );
      final v = buildMergeTokenValues(
        info: const ClientInfo(id: "c1", name: "Tina Smith"),
        plan: membership,
        now: signingAt,
      );
      expect(v["billing_anchor_date"], "21st");
    });

    test("the client's billing day wins over the plan's", () {
      const membership = MembershipPlan(
        id: "p1",
        name: "8 Sessions / Month",
        kind: PlanKind.membership,
        priceCents: 48000,
        maxSessions: 8,
        renewalDay: 21,
      );
      final v = buildMergeTokenValues(
        info: const ClientInfo(id: "c1", name: "Tina Smith", billingAnchorDay: 3),
        plan: membership,
      );
      expect(v["billing_anchor_date"], "3rd");
    });

    test("a 6-month access uses the term, and a custom price", () {
      const access = MembershipPlan(
        id: "access-6",
        name: "6-Month Access",
        kind: PlanKind.package,
        priceCents: 90000,
        termMonths: 6,
      );
      final buying = buildMergeTokenValues(
        info: const ClientInfo(id: "c1", name: "Jordan Hale"),
        plan: access,
        now: signingAt,
      );
      expect(buying["access_price"], r"$900.00");
      expect(buying["access_start_date"], "December 13, 2026");
      expect(buying["access_end_date"], "June 13, 2027");
      expect(buying["package_expiration"], kNoExpirationDate);

      const held = ClientInfo(
        id: "c1",
        name: "Jordan Hale",
        plans: [
          ClientPlanEnrollment(
            planId: "access-6",
            status: "active",
            startDate: "2026-07-01",
            endsAt: "2027-01-01",
            priceCents: 75000,
            isCustomPrice: true,
          ),
        ],
      );
      final v = buildMergeTokenValues(info: held, plan: access, now: signingAt);
      expect(v["access_price"], r"$750.00");
      expect(v["program_price"], r"$750.00");
      expect(v["access_start_date"], "July 1, 2026");
      expect(v["access_end_date"], "January 1, 2027");
      expect(readableWaiverText("{{access_price}} from {{access_start_date}} to {{access_end_date}}", v), isNot(contains("{{")));
    });

    test("a program price is the amount the client pays", () {
      const program = MembershipPlan(
        id: "prog",
        name: "Strength Program",
        kind: PlanKind.program,
        priceCents: 29900,
        termMonths: 3,
      );
      final list = buildMergeTokenValues(
        info: const ClientInfo(id: "c1", name: "Jordan Hale"),
        plan: program,
        now: signingAt,
      );
      expect(list["program_price"], r"$299.00");
      const agreed = ClientInfo(
        id: "c1",
        name: "Jordan Hale",
        plans: [
          ClientPlanEnrollment(
            planId: "prog",
            status: "active",
            startDate: "2026-10-01",
            priceCents: 25000,
            isCustomPrice: true,
          ),
        ],
      );
      expect(buildMergeTokenValues(info: agreed, plan: program)["program_price"], r"$250.00");
    });

    test("a missing business name falls back to the marketplace name", () {
      final blank = buildMergeTokenValues(
        info: const ClientInfo(id: "c1", name: "Jordan Hale"),
        businessName: "  ",
        plan: eightSessions,
      );
      final missing = buildMergeTokenValues(
        info: const ClientInfo(id: "c1", name: "Jordan Hale"),
        plan: eightSessions,
      );
      expect(blank["business_name"], kMarketplaceName);
      expect(missing["business_name"], kMarketplaceName);
    });

    test("the version hash is the raw template, and fill-in happens after it", () {
      const raw = "Price {{package_price}} on {{purchase_date}}.";
      final hash = documentVersionHash(raw);
      expect(hash, sha256.convert(utf8.encode(raw)).toString());
      final filled = readableWaiverText(
        raw,
        buildMergeTokenValues(
          info: const ClientInfo(id: "c1", name: "Jordan Hale"),
          plan: eightSessions,
          now: signingAt,
        ),
      );
      expect(filled, isNot(contains("{{")));
      expect(documentVersionHash(raw), isNot(documentVersionHash(filled)));
    });

    test("a token this map does not know stays visible", () {
      final v = buildMergeTokenValues(
        info: const ClientInfo(id: "c1", name: "Jordan Hale"),
        plan: eightSessions,
        now: signingAt,
      );
      expect(resolveMergeTokens("Hello {{not_a_real_token}}.", v), "Hello {{not_a_real_token}}.");
    });
  });
}
