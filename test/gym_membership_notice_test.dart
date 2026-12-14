import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/ai_visibility.dart";
import "package:onefitness/core/utils/gym_membership_notice.dart";
import "package:onefitness/core/widgets/widgets.dart";
import "package:onefitness/features/trainer/clients/enrichfit_quick_send.dart";
import "package:onefitness/features/trainer/clients/gym_membership_notice_screen.dart";
import "package:onefitness/features/trainer/dashboard/enrichfit_waiting_card.dart";
import "package:onefitness/features/trainer/settings/gym_membership_mail_settings.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadReadableFont();
  });

  final freeze = gymFreezeDraft(
    clientId: "client-1",
    clientName: "  Alex   Morgan ",
    startOn: "2026-12-15",
    endOn: "2027-01-12",
  );
  final early = gymEarlyUnfreezeDraft(
    clientId: "client-1",
    clientName: "Alex Morgan",
    startOn: "2026-12-15",
    endOn: "2027-01-12",
    resumeOn: "2026-12-20",
  );

  void expectSafe(String text) {
    expect(text.toLowerCase().contains("automatic"), isFalse);
    expect(text.toLowerCase().contains("generated"), isFalse);
    expect(mentionsAi(text), isFalse);
    expect(text.contains("818"), isFalse);
    expect(text.contains("@example"), isFalse);
    expect(noticePrivacyProblem(text), isNull);
    expect(text, contains("Coach Chris"));
    expect(text, contains("One body, One life"));
    expect(text, contains("@onefitness.workout"));
    expect(text, contains("onefitnessworkout.com"));
  }

  test(
    "a freeze note names the client, the \$40 membership, and both dates",
    () {
      expect(freeze.subject, "Membership freeze: Alex Morgan");
      expect(
        freeze.body,
        contains("\$40 a month gym membership for Alex Morgan"),
      );
      expect(freeze.body, contains("December 15, 2026"));
      expect(freeze.body, contains("January 12, 2027"));
      expect(freeze.kind, "freeze");
      expectSafe("${freeze.subject}\n${freeze.body}");
    },
  );

  test(
    "an early unfreeze asks the gym to resume before the original end date",
    () {
      expect(early.subject, "Membership unfrozen early: Alex Morgan");
      expect(
        early.body,
        contains("Alex Morgan's membership freeze was ended early"),
      );
      expect(
        early.body,
        contains(
          "from December 20, 2026, instead of the original end date of January 12, 2027",
        ),
      );
      expect(early.body.contains("\$"), isFalse);
      expect(early.kind, "resume");
      expectSafe("${early.subject}\n${early.body}");
    },
  );

  test("the scheduled end date does not open a second note", () {
    expect(
      unfreezeIsEarly(resumeOn: "2026-12-20", endOn: "2027-01-12"),
      isTrue,
    );
    expect(
      unfreezeIsEarly(resumeOn: "2027-01-12", endOn: "2027-01-12"),
      isFalse,
    );
    expect(
      unfreezeIsEarly(resumeOn: "2027-01-13", endOn: "2027-01-12"),
      isFalse,
    );
    expect(unfreezeIsEarly(resumeOn: "", endOn: "2027-01-12"), isFalse);
    expect(calendarDay("2026-12-15T08:00:00Z"), "2026-12-15");
  });

  test("the profile history names the type and the day", () {
    final sent = DateTime.utc(2026, 12, 14, 20);
    expect(
      enrichFitHistoryLabel(GymMembershipNotice(kind: "freeze", sentAt: sent)),
      "Freeze · Dec 14",
    );
    expect(
      enrichFitHistoryLabel(GymMembershipNotice(
        kind: "resume",
        sentAt: sent,
        resumeOn: "2026-12-14",
        endOn: "2027-01-12",
      )),
      "Unfrozen early · Dec 14",
    );
    expect(
      enrichFitHistoryLabel(GymMembershipNotice(kind: "cancel", sentAt: sent)),
      "Canceled · Dec 14",
    );
  });

  test("a cancel note names the client, the \$40 membership, and the end date", () {
    final draft = gymCancelDraft(
      clientId: "client-1",
      clientName: "Alex Morgan",
      endsOn: "2026-12-20",
      pendingId: "pending-1",
    );
    expect(draft.subject, "Membership canceled: Alex Morgan");
    expect(draft.body, contains("cancel the \$40 a month gym membership for Alex Morgan as of December 20, 2026"));
    expect(draft.body, contains("Coach Chris"));
    expect(draft.body.toLowerCase().contains("automatic"), isFalse);
    expect(mentionsAi(draft.body), isFalse);
    expect(draft.pendingId, "pending-1");
  });

  test("a package running out or expiring does not queue a cancel note", () {
    expect(
      membershipCancelAction(
        oldPlanKind: "package",
        newPlanKind: "package",
        oldCancelsAt: "",
        newCancelsAt: "",
        hasPending: false,
      ),
      "none",
    );
    expect(
      membershipCancelAction(
        oldPlanKind: "package",
        newPlanKind: "",
        oldCancelsAt: "",
        newCancelsAt: "",
        hasPending: false,
      ),
      "none",
    );
    expect(
      membershipCancelAction(
        oldPlanKind: "membership",
        newPlanKind: "membership",
        oldCancelsAt: "",
        newCancelsAt: "2027-01-12",
        hasPending: false,
      ),
      "queue",
    );
    expect(
      membershipCancelAction(
        oldPlanKind: "membership",
        newPlanKind: "membership",
        oldCancelsAt: "2027-01-12",
        newCancelsAt: "",
        hasPending: true,
      ),
      "clear",
    );
    expect(
      membershipCancelAction(
        oldPlanKind: "membership",
        newPlanKind: "",
        oldCancelsAt: "",
        newCancelsAt: "",
        hasPending: true,
      ),
      "keep",
    );
    expect(
      membershipCancelAction(
        oldPlanKind: "",
        newPlanKind: "",
        oldCancelsAt: "",
        newCancelsAt: "",
        hasPending: false,
        deleted: true,
      ),
      "queue",
    );
  });

  test("a pasted address is refused and the sign-off is not", () {
    expect(noticePrivacyProblem(gymEmailSignoff), isNull);
    expect(
      noticePrivacyProblem("Write alex@example.com"),
      gymNoticePrivateError,
    );
    expect(looksLikeEmail("desk@gym.example"), isTrue);
    expect(looksLikeEmail(""), isFalse);
  });

  test("the migration revokes the extra privileges and does not backfill", () {
    final sql = File(
      "supabase/migrations/20261214203000_gym_membership_notices.sql",
    ).readAsStringSync();
    expect(
      sql,
      contains("revoke maintain on table public.gym_membership_mail"),
    );
    expect(
      sql,
      contains("revoke maintain on table public.gym_membership_notices"),
    );
    expect(
      sql.toLowerCase(),
      contains(
        "revoke select, insert, update, delete, truncate, references, trigger",
      ),
    );
    expect(
      sql.toLowerCase().contains("grant select on table public.profiles"),
      isFalse,
    );
    expect(
      sql.toLowerCase().contains("grant select on public.profiles"),
      isFalse,
    );
    expect(sql.contains("primary_trainer_id"), isFalse);
    expect(
      sql.toLowerCase().contains("insert into public.gym_membership_notices"),
      isFalse,
    );
  });

  testWidgets(
    "skip sends nothing, and send is closed until the gym email is saved",
    (tester) async {
      var sent = 0;
      var closed = 0;
      await tester.binding.setSurfaceSize(const Size(400, 1400));
      addTearDown(() async => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _frame(
          GymMembershipNoticeScreen(
            draft: freeze,
            onSend: (_, _) async => sent++,
            onClose: () => closed++,
          ),
        ),
      );
      expect(
        find.textContaining("Add the gym email in Customize Platform"),
        findsOneWidget,
      );
      await tester.tap(find.text("Skip"));
      await tester.pump();
      expect(closed, 1);
      expect(sent, 0);

      await tester.pumpWidget(
        _frame(
          GymMembershipNoticeScreen(
            draft: freeze.withRecipients(
              "desk@gym.example",
              "owner@gym.example",
            ),
            onSend: (subject, body) async {
              sent++;
              expect(subject, "Membership freeze: Alex Morgan");
              expect(body, contains("Alex Morgan"));
            },
            onClose: () => closed++,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text("Send"));
      await tester.pump();
      expect(sent, 1);
      expect(closed, 2);
    },
  );

  testWidgets("review, settings, and the profile line", (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1180));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
    });

    await tester.pumpWidget(
      _shot(
        GymMembershipNoticeScreen(
          draft: freeze.withRecipients("desk@gym.example", "owner@gym.example"),
          onSend: (_, _) async {},
          onClose: () {},
        ),
      ),
    );
    await tester.pump();
    await _saveShot(tester, "enrichfit-review");

    await tester.pumpWidget(
      _shot(
        GymMembershipMailSettings(
          load: () async => const GymMembershipMail(
            gymEmail: "desk@gym.example",
            ccEmail: "owner@gym.example",
          ),
          save: (_, _) async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text("Gym email (EnrichFit)"), findsOneWidget);
    expect(find.text("CC email"), findsOneWidget);
    await _saveShot(tester, "enrichfit-settings");

    await tester.binding.setSurfaceSize(const Size(400, 220));
    await tester.pumpWidget(
      _shot(
        Align(
          alignment: Alignment.topCenter,
          child: AppCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "MEMBERSHIP",
                  style: TextStyle(
                    fontSize: 10,
                    color: AppColors.mute,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  "Monthly training",
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                const Padding(
                  padding: EdgeInsets.only(top: 3),
                  child: Text(
                    "Frozen 2026-12-15 – 2027-01-12",
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: EnrichFitNotifiedText(
                    notice: GymMembershipNotice(
                      kind: "freeze",
                      sentAt: dec14Pacific,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: EnrichFitNotifiedText(
                    notice: GymMembershipNotice(
                      kind: "cancel",
                      sentAt: DateTime.utc(2026, 12, 20, 20),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text("Freeze · Dec 14"), findsOneWidget);
    expect(find.text("Canceled · Dec 20"), findsOneWidget);
    await _saveShot(tester, "enrichfit-history");

    await tester.binding.setSurfaceSize(const Size(400, 900));
    await tester.pumpWidget(
      _shot(
        EnrichFitWaitingCard(
          preview: const [
            GymPendingNotice(
              id: "p1",
              clientId: "client-1",
              clientName: "Alex Morgan",
              endsOn: "2026-12-20",
            ),
          ],
          onOpen: (_) {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text("EnrichFit email waiting"), findsOneWidget);
    expect(find.text("Alex Morgan · Canceled"), findsOneWidget);
    await _saveShot(tester, "enrichfit-waiting");

    await tester.pumpWidget(
      _shot(
        EnrichFitQuickSend(
          clientId: "client-1",
          clientName: "Alex Morgan",
          today: "2026-12-14",
          onCancel: () {},
          onDraft: (_) {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text("Pause"), findsOneWidget);
    expect(find.text("Resume"), findsOneWidget);
    expect(find.text("Cancel membership"), findsOneWidget);
    await _saveShot(tester, "enrichfit-picker");

    final cancel = gymCancelDraft(
      clientId: "client-1",
      clientName: "Alex Morgan",
      endsOn: "2026-12-20",
    ).withRecipients("desk@gym.example", "owner@gym.example");
    await tester.binding.setSurfaceSize(const Size(400, 1100));
    await tester.pumpWidget(
      _shot(
        GymMembershipNoticeScreen(
          draft: cancel,
          onSend: (_, _) async {},
          onClose: () {},
          onSkip: () {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text("Review cancel email"), findsOneWidget);
    expect(find.textContaining("Membership canceled: Alex Morgan"), findsWidgets);
    await _saveShot(tester, "enrichfit-cancel-review");
  });
}

final DateTime dec14Pacific = DateTime.utc(2026, 12, 14, 20);

Future<void> _loadReadableFont() async {
  const regular = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf";
  const bold = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf";
  if (!File(regular).existsSync() || !File(bold).existsSync()) return;
  final loader = FontLoader("DejaVuSans")
    ..addFont(
      Future.value(ByteData.sublistView(File(regular).readAsBytesSync())),
    )
    ..addFont(Future.value(ByteData.sublistView(File(bold).readAsBytesSync())));
  await loader.load();
}

ThemeData _readableTheme() {
  final base = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: "DejaVuSans"),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: "DejaVuSans"),
  );
}

Widget _frame(Widget child) {
  return MaterialApp(
    theme: _readableTheme(),
    home: Scaffold(body: child),
  );
}

Widget _shot(Widget child) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: _readableTheme(),
    home: Scaffold(
      body: RepaintBoundary(key: const Key("shot"), child: child),
    ),
  );
}

Future<void> _saveShot(WidgetTester tester, String name) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key("shot")),
  );
  expect(boundary.debugNeedsPaint, isFalse);
  await tester.runAsync(() async {
    final image = boundary.toImageSync(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File("/opt/cursor/artifacts/$name.png");
    try {
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } catch (_) {}
  });
}
