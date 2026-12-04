import "dart:io";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:onefitness/core/notifications/notification_router.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/mock/mock_data.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/booking/day_detail_screen.dart";
import "package:onefitness/features/client/chat/chat_screen.dart";

/// Renders the portrait frames for the notification demo. Skipped unless
/// NOTIFICATION_DEMO=1, so a normal test run does not write images.
void main() {
  testWidgets("notification demo frames", (tester) async {
    if (Platform.environment["NOTIFICATION_DEMO"] != "1") return;
    final out = Directory(Platform.environment["NOTIFICATION_DEMO_DIR"] ?? "/tmp/notif-demo");
    out.createSync(recursive: true);

    SharedPreferences.setMockInitialValues({"chat_intro_ok_v1": true});
    await tester.runAsync(_loadDemoFont);
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      final text = details.exceptionAsString();
      if (text.contains("overflowed") || text.contains("RenderFlex")) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final chatRoute = routeNotification({
      "type": "chat",
      "thread_id": "demo-marcus",
      "title": "Marcus",
      "body": "You're crushing it Alex — let's push a little heavier next week.",
    }, role: "client");
    expect(chatRoute.screen, "chat");
    expect(chatRoute.threadId, "demo-marcus");

    final booking = MockData.bookings().first;
    final reminder = routeNotification({
      "type": "session-reminder",
      "booking_id": booking.id,
      "date": booking.date,
      "slot": "${booking.slot}",
      "title": "Session reminder",
    }, role: "client");
    expect(reminder.screen, "day");

    Future<void> shoot(String name) async {
      await tester.pump();
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("demo-frame")));
      final bytes = await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 3);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        expect(image.width, 1080);
        expect(image.height, 1920);
        return data!.buffer.asUint8List();
      });
      File("${out.path}/$name.png").writeAsBytesSync(bytes!);
    }

    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, scaffoldBackgroundColor: AppColors.bg, fontFamily: "DemoInter"),
      home: const _LockFrame(
        title: "Marcus",
        body: "You're crushing it Alex — let's push a little heavier next week.",
        tapped: false,
      ),
    ));
    await shoot("lock-chat");

    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: const _LockFrame(
        title: "Marcus",
        body: "You're crushing it Alex — let's push a little heavier next week.",
        tapped: true,
      ),
    ));
    await shoot("lock-chat-tap");

    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(brightness: Brightness.dark, scaffoldBackgroundColor: AppColors.bg, fontFamily: "DemoInter"),
        home: const _ChatFrame(),
      ),
    ));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await shoot("chat");

    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: const _LockFrame(
        title: "Session reminder",
        body: "You have a session Sunday at 9:00 AM.",
        tapped: false,
      ),
    ));
    await shoot("lock-session");

    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: const _LockFrame(
        title: "Session reminder",
        body: "You have a session Sunday at 9:00 AM.",
        tapped: true,
      ),
    ));
    await shoot("lock-session-tap");

    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(brightness: Brightness.dark, scaffoldBackgroundColor: AppColors.bg, fontFamily: "DemoInter"),
        home: _BookingFrame(date: reminder.date!),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await shoot("booking");
  });
}

class _ChatFrame extends ConsumerStatefulWidget {
  const _ChatFrame();

  @override
  ConsumerState<_ChatFrame> createState() => _ChatFrameState();
}

class _ChatFrameState extends ConsumerState<_ChatFrame> {
  var _ready = false;

  @override
  void initState() {
    super.initState();
    Future<void>(() {
      final marcus = MockData.trainers.firstWhere((t) => t.id == "demo-marcus");
      ref.read(trainersProvider.notifier).setAll([
        Trainer(
          id: marcus.id,
          name: marcus.name,
          coachName: "Marcus",
          phone: marcus.phone,
          locationName: marcus.locationName,
        ),
      ]);
      ref.read(clientInfoProvider.notifier).update((info) => info.copyWith(smsOptIn: true));
      ref.read(clientChatOpenRequestProvider.notifier).open("demo-marcus");
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF000000),
      child: RepaintBoundary(
        key: const Key("demo-frame"),
        child: _ready
            ? const Scaffold(backgroundColor: Color(0xFF000000), body: ChatScreen())
            : const SizedBox.expand(),
      ),
    );
  }
}

Future<void> _loadDemoFont() async {
  final loader = FontLoader("DemoInter");
  for (final name in ["Inter-Regular.ttf", "Inter-Medium.ttf", "Inter-SemiBold.ttf", "Inter-Bold.ttf"]) {
    final bytes = File("/usr/share/fonts/truetype/macos/$name").readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(Uint8List.fromList(bytes))));
  }
  await loader.load();
}

class _BookingFrame extends StatelessWidget {
  const _BookingFrame({required this.date});
  final String date;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF000000),
      child: RepaintBoundary(
        key: const Key("demo-frame"),
        child: Scaffold(
          backgroundColor: const Color(0xFF000000),
          body: DayDetailScreen(
          date: date,
          onBack: () {},
          onReschedule: (_) {},
          onGoPlans: () {},
          ),
        ),
      ),
    );
  }
}

class _LockFrame extends StatelessWidget {
  const _LockFrame({required this.title, required this.body, required this.tapped});

  final String title;
  final String body;
  final bool tapped;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF000000),
      child: RepaintBoundary(
        key: const Key("demo-frame"),
        child: SizedBox(
          width: 360,
          height: 640,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 54, 24, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      "9:41",
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.mute, fontSize: 15, fontWeight: FontWeight.w600, fontFamily: "DemoInter"),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "9:41",
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 78, fontWeight: FontWeight.w500, height: 1, fontFamily: "DemoInter"),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      "Friday, December 4",
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.mute, fontSize: 18, fontWeight: FontWeight.w500, fontFamily: "DemoInter"),
                    ),
                    const SizedBox(height: 28),
                    Container(
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 4,
                            height: 86,
                            decoration: BoxDecoration(
                              color: AppColors.gold,
                              borderRadius: const BorderRadius.horizontal(left: Radius.circular(18)),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Container(
                            width: 36,
                            height: 36,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: const Color(0xFF000000),
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: AppColors.gold),
                            ),
                            child: Text("1", style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w800, fontSize: 16, fontFamily: "DemoInter")),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text("ONE FITNESS", style: TextStyle(color: AppColors.mute, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.6, fontFamily: "DemoInter")),
                                      ),
                                      Text("now", style: TextStyle(color: AppColors.mute, fontSize: 11, fontFamily: "DemoInter")),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(title, style: TextStyle(color: AppColors.txt, fontSize: 15, fontWeight: FontWeight.w700, fontFamily: "DemoInter")),
                                  const SizedBox(height: 2),
                                  Text(body, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFD0D0D0), fontSize: 13, height: 1.25, fontFamily: "DemoInter")),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (tapped)
                Positioned(
              left: 150,
              top: 236,
                  child: Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.txt.withValues(alpha: 0.22),
                      border: Border.all(color: AppColors.txt.withValues(alpha: 0.85), width: 2),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
