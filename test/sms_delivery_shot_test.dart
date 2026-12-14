import "dart:io";

import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/sms_delivery.dart";
import "package:onefitness/data/models/comm_message.dart";
import "package:onefitness/features/trainer/chat/coach_message_bubble.dart";

const _interDir = "/usr/share/fonts/truetype/macos";

Future<void> _loadUiFont() async {
  final loader = FontLoader("Inter");
  for (final name in ["Inter-Regular.ttf", "Inter-Italic.ttf", "Inter-Medium.ttf"]) {
    final bytes = File("$_interDir/$name").readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(Uint8List.fromList(bytes))));
  }
  await loader.load();
}

CommMessage _msg({
  required String id,
  required String who,
  required String text,
  required DateTime at,
  String channel = "inapp,sms",
}) {
  return CommMessage(
    id: id,
    who: who,
    text: text,
    at: "",
    channel: channel,
    createdAt: at,
  );
}

Widget _thread({
  required String clientName,
  required List<CommMessage> messages,
  required Map<String, ChatSmsRow> rows,
}) {
  final latest = latestOneToOneOutgoingId(messages);
  return ColoredBox(
    color: AppColors.bg,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.card,
            border: Border(bottom: BorderSide(color: AppColors.line)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                clientName,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.txt, fontFamily: "Inter"),
              ),
              const SizedBox(height: 2),
              Text("via In app · SMS", style: TextStyle(fontSize: 11, color: AppColors.mute, fontFamily: "Inter")),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final message in messages)
                CoachMessageBubble(
                  message: message,
                  isPending: false,
                  smsNotice: coachSmsFootnote(
                    message: message,
                    latestOutgoingId: latest,
                    outcome: rows[message.id]?.outcome,
                    smsStatus: rows[message.id]?.smsStatus,
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

Future<void> _shot(
  WidgetTester tester, {
  required String name,
  required Size size,
  required Widget child,
  required List<String> visible,
  List<String> hidden = const [],
}) async {
  if (!File("$_interDir/Inter-Regular.ttf").existsSync()) return;
  await _loadUiFont();
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  AppColors.apply(AppPalette.dark);
  final base = AppTheme.current;
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: "Inter"),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: "Inter"),
    ),
    home: Scaffold(
      backgroundColor: AppColors.bg,
      body: RepaintBoundary(
        key: Key(name),
        child: DefaultTextStyle.merge(
          style: const TextStyle(fontFamily: "Inter", decoration: TextDecoration.none),
          child: child,
        ),
      ),
    ),
  ));
  await tester.pump();
  for (final text in visible) {
    expect(find.text(text), findsOneWidget);
  }
  for (final text in hidden) {
    expect(find.text(text), findsNothing);
  }
  final note = tester.widget<Text>(find.text(visible.last));
  expect(note.style?.fontSize, 10.5);
  expect(note.style?.color, AppColors.mute);
  expect(find.text("Read"), findsNothing);

  await expectLater(find.byKey(Key(name)), matchesGoldenFile("goldens/$name.png"));
  final golden = File("test/goldens/$name.png");
  final copy = File("/opt/cursor/artifacts/$name.png");
  if (golden.existsSync()) {
    copy.parent.createSync(recursive: true);
    golden.copySync(copy.path);
  }
}

void main() {
  testWidgets("coach chat shows Sent under the latest outgoing text", (tester) async {
    final thread = [
      _msg(id: "c1", who: "client", text: "Can we do Thursday instead?", at: DateTime(2026, 12, 14, 15, 2), channel: "sms"),
      _msg(id: "m1", who: "trainer", text: "Yes. See you at 6.", at: DateTime(2026, 12, 14, 15, 4)),
    ];
    await _shot(
      tester,
      name: "coach-chat-sms-sent",
      size: const Size(390, 280),
      visible: ["Alex Rivera", "Can we do Thursday instead?", "Yes. See you at 6.", "Sent"],
      hidden: ["Delivered by text", "Not delivered", "Read"],
      child: _thread(
        clientName: "Alex Rivera",
        messages: thread,
        rows: const {"m1": ChatSmsRow(outcome: "sent 1", smsStatus: "sent")},
      ),
    );
  });

  testWidgets("coach chat shows Delivered by text and keeps the Not texted note", (tester) async {
    final thread = [
      _msg(id: "m0", who: "trainer", text: "Checking in before Thursday.", at: DateTime(2026, 12, 14, 14, 10)),
      _msg(id: "c1", who: "client", text: "Did my text go through?", at: DateTime(2026, 12, 14, 15, 1), channel: "sms"),
      _msg(id: "m1", who: "trainer", text: "It's in the app, and I texted you too.", at: DateTime(2026, 12, 14, 15, 6)),
    ];
    await _shot(
      tester,
      name: "coach-chat-sms-delivered",
      size: const Size(390, 390),
      visible: [
        "Alex Rivera",
        "Checking in before Thursday.",
        "Not texted: they replied STOP",
        "It's in the app, and I texted you too.",
        "Delivered by text",
      ],
      hidden: ["Sent", "Not delivered", "Read"],
      child: _thread(
        clientName: "Alex Rivera",
        messages: thread,
        rows: const {
          "m0": ChatSmsRow(outcome: "skipped: replied STOP"),
          "m1": ChatSmsRow(outcome: "sent 1", smsStatus: "delivered"),
        },
      ),
    );
  });

  testWidgets("coach chat shows Not delivered under the latest outgoing text", (tester) async {
    final thread = [
      _msg(id: "c1", who: "client", text: "Hello?", at: DateTime(2026, 12, 14, 15, 1), channel: "sms"),
      _msg(id: "m1", who: "trainer", text: "On my way.", at: DateTime(2026, 12, 14, 15, 8)),
    ];
    await _shot(
      tester,
      name: "coach-chat-sms-not-delivered",
      size: const Size(390, 280),
      visible: ["Alex Rivera", "Hello?", "On my way.", "Not delivered"],
      hidden: ["Sent", "Delivered by text", "Read"],
      child: _thread(
        clientName: "Alex Rivera",
        messages: thread,
        rows: const {"m1": ChatSmsRow(outcome: "sent 1", smsStatus: "undelivered")},
      ),
    );
  });
}
