import "dart:io";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/foundation.dart";
import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:onefitness/core/notifications/notification_router.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/mock/mock_data.dart";
import "package:onefitness/data/models/comm_message.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/booking/day_detail_screen.dart";
import "package:onefitness/features/client/chat/chat_screen.dart";

/// Portrait frames for the notification demo. Skipped unless
/// NOTIFICATION_DEMO=1, so a normal test run does not write images.
void main() {
  testWidgets("notification demo frames", (tester) async {
    if (Platform.environment["NOTIFICATION_DEMO"] != "1") return;
    final out = Directory(Platform.environment["NOTIFICATION_DEMO_DIR"] ?? "/tmp/notif-demo");
    out.createSync(recursive: true);

    debugPaintBaselinesEnabled = false;
    debugPaintSizeEnabled = false;
    SharedPreferences.setMockInitialValues({"chat_intro_ok_v1": true});
    await tester.runAsync(_loadDemoFonts);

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

    Widget app(Widget home) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: AppColors.bg,
          fontFamily: "Inter",
        ),
        home: home,
      );
    }

    await tester.pumpWidget(app(const _LockFrame(
      title: "Marcus",
      body: "You're crushing it Alex — let's push a little heavier next week.",
      tapped: false,
    )));
    await shoot("lock-chat");

    await tester.pumpWidget(app(const _LockFrame(
      title: "Marcus",
      body: "You're crushing it Alex — let's push a little heavier next week.",
      tapped: true,
    )));
    await shoot("lock-chat-tap");

    await tester.pumpWidget(ProviderScope(child: app(const _ChatFrame())));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining("Jan 1"), findsNothing);
    expect(find.textContaining("12:00 AM"), findsNothing);
    expect(find.text("Today"), findsWidgets);
    await shoot("chat");

    await tester.pumpWidget(app(const _LockFrame(
      title: "Session reminder",
      body: "You have a session Sunday at 9:00 AM.",
      tapped: false,
    )));
    await shoot("lock-session");

    await tester.pumpWidget(app(const _LockFrame(
      title: "Session reminder",
      body: "You have a session Sunday at 9:00 AM.",
      tapped: true,
    )));
    await shoot("lock-session-tap");

    await tester.pumpWidget(ProviderScope(child: app(_BookingFrame(date: reminder.date!))));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining("Coach Marcus"), findsWidgets);
    expect(find.textContaining("your coach"), findsNothing);
    await shoot("booking");
  });
}

Trainer _marcus() {
  final marcus = MockData.trainers.firstWhere((t) => t.id == "demo-marcus");
  return Trainer(
    id: marcus.id,
    name: marcus.name,
    coachName: "Coach Marcus",
    phone: marcus.phone,
    locationName: marcus.locationName,
  );
}

void _seedClient(WidgetRef ref, {required bool openChat}) {
  ref.read(trainersProvider.notifier).setAll([_marcus()]);
  ref.read(clientInfoProvider.notifier).update((info) => info.copyWith(smsOptIn: true));
  final today = DateTime.now();
  DateTime at(int hour, int minute) => DateTime(today.year, today.month, today.day, hour, minute);
  ref.read(clientRecordProvider.notifier).update((record) => record.copyWith(
        comms: [
          CommMessage(
            id: "demo-coach-msg",
            who: "trainer",
            text: "You're crushing it Alex — let's push a little heavier next week.",
            at: "9:37 AM",
            trainerId: "demo-marcus",
            createdAt: at(9, 37),
          ),
          CommMessage(
            id: "demo-client-msg",
            who: "client",
            text: "Loving the new program! Felt strong today.",
            at: "9:19 AM",
            trainerId: "demo-marcus",
            createdAt: at(9, 19),
            readByCoach: true,
          ),
        ],
      ));
  if (openChat) ref.read(clientChatOpenRequestProvider.notifier).open("demo-marcus");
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
      _seedClient(ref, openChat: true);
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

class _BookingFrame extends ConsumerStatefulWidget {
  const _BookingFrame({required this.date});
  final String date;

  @override
  ConsumerState<_BookingFrame> createState() => _BookingFrameState();
}

class _BookingFrameState extends ConsumerState<_BookingFrame> {
  var _ready = false;

  @override
  void initState() {
    super.initState();
    Future<void>(() {
      _seedClient(ref, openChat: false);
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
            ? Scaffold(
                backgroundColor: const Color(0xFF000000),
                body: DayDetailScreen(
                  date: widget.date,
                  onBack: () {},
                  onReschedule: (_) {},
                  onGoPlans: () {},
                ),
              )
            : const SizedBox.expand(),
      ),
    );
  }
}

Future<void> _loadDemoFonts() async {
  Future<ByteData> file(String path) async {
    final bytes = File(path).readAsBytesSync();
    return ByteData.sublistView(Uint8List.fromList(bytes));
  }

  final home = Platform.environment["HOME"] ?? "/home/ubuntu";
  final flutterRoot = Platform.environment["FLUTTER_ROOT"] ?? "$home/flutter";

  final material = FontLoader("MaterialIcons")
    ..addFont(file("$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf"));
  await material.load();

  final cupertino = FontLoader("packages/cupertino_icons/CupertinoIcons")
    ..addFont(file("$home/.pub-cache/hosted/pub.dev/cupertino_icons-1.0.9/assets/CupertinoIcons.ttf"));
  await cupertino.load();

  final lucide = FontLoader("packages/lucide_flutter/LucideIcons")
    ..addFont(file("$home/.pub-cache/hosted/pub.dev/lucide_flutter-1.25.0/assets/lucide.ttf"));
  await lucide.load();

  final inter = FontLoader("Inter");
  for (final name in ["Inter-Regular.ttf", "Inter-Medium.ttf", "Inter-SemiBold.ttf", "Inter-Bold.ttf"]) {
    inter.addFont(file("/usr/share/fonts/truetype/macos/$name"));
  }
  await inter.load();
}

const _text = TextStyle(
  fontFamily: "Inter",
  color: Colors.white,
  decoration: TextDecoration.none,
  decorationColor: Colors.transparent,
);

class _LockFrame extends StatelessWidget {
  const _LockFrame({required this.title, required this.body, required this.tapped});

  final String title;
  final String body;
  final bool tapped;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      key: const Key("demo-frame"),
      child: SizedBox(
        width: 360,
        height: 640,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const CustomPaint(painter: _WallpaperPainter()),
            Material(
              type: MaterialType.transparency,
              child: DefaultTextStyle(
                style: _text,
                child: _LockContent(title: title, body: body, tapped: tapped),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LockContent extends StatelessWidget {
  const _LockContent({required this.title, required this.body, required this.tapped});

  final String title;
  final String body;
  final bool tapped;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 58, 22, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("Friday, December 4", style: _text.copyWith(fontSize: 18, fontWeight: FontWeight.w500, color: const Color(0xF2FFFFFF))),
              const SizedBox(height: 2),
              Text("9:41", style: _text.copyWith(fontSize: 84, fontWeight: FontWeight.w500, height: 0.95, letterSpacing: -1.5)),
              const SizedBox(height: 22),
              _NotificationCard(title: title, body: body),
              const Spacer(),
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _RoundButton(kind: _RoundKind.flashlight),
                  _RoundButton(kind: _RoundKind.camera),
                ],
              ),
              const SizedBox(height: 18),
              const Center(child: _HomeIndicator()),
            ],
          ),
        ),
        if (tapped)
          const Positioned(
            left: 132,
            top: 188,
            child: _Finger(),
          ),
      ],
    );
  }
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
        decoration: BoxDecoration(
          color: const Color(0x66F2F2F7),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0x33FFFFFF)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _AppIcon(),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text("ONE FITNESS", style: _text.copyWith(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.4, color: const Color(0xE6FFFFFF))),
                      const Spacer(),
                      Text("now", style: _text.copyWith(fontSize: 12, fontWeight: FontWeight.w500, color: const Color(0xCCFFFFFF))),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(title, style: _text.copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 1),
                  Text(body, maxLines: 2, overflow: TextOverflow.ellipsis, style: _text.copyWith(fontSize: 14, height: 1.25, color: const Color(0xF2FFFFFF))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppIcon extends StatelessWidget {
  const _AppIcon();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 38,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFF0A0A0A),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0xFFD9D9D9), width: 1.4),
      ),
      child: Text("1", style: _text.copyWith(fontSize: 18, fontWeight: FontWeight.w700, color: const Color(0xFFD9D9D9), height: 1)),
    );
  }
}

enum _RoundKind { flashlight, camera }

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.kind});
  final _RoundKind kind;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0x552C2C2E),
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      child: CustomPaint(painter: kind == _RoundKind.flashlight ? _FlashPainter() : _CameraPainter()),
    );
  }
}

class _HomeIndicator extends StatelessWidget {
  const _HomeIndicator();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 132,
      height: 5,
      decoration: BoxDecoration(color: const Color(0xF2FFFFFF), borderRadius: BorderRadius.circular(3)),
    );
  }
}

class _Finger extends StatelessWidget {
  const _Finger();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 58,
      height: 58,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0x44FFFFFF),
        border: Border.all(color: const Color(0xEEFFFFFF), width: 2),
      ),
    );
  }
}

class _WallpaperPainter extends CustomPainter {
  const _WallpaperPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final base = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF2C261C), Color(0xFF14161C), Color(0xFF07080A)],
      ).createShader(rect);
    canvas.drawRect(rect, base);

    void glow(Offset center, double radius, Color color) {
      final paint = Paint()
        ..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    glow(Offset(size.width * 0.2, size.height * 0.18), 180, const Color(0x55C4B49A));
    glow(Offset(size.width * 0.85, size.height * 0.42), 160, const Color(0x332A3344));
    glow(Offset(size.width * 0.4, size.height * 0.92), 200, const Color(0x228E8E93));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _FlashPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final cx = size.width / 2;
    final cy = size.height / 2 + 1;
    canvas.drawLine(Offset(cx, cy - 14), Offset(cx, cy - 10), paint);
    canvas.drawLine(Offset(cx - 6, cy - 12), Offset(cx - 4, cy - 8), paint);
    canvas.drawLine(Offset(cx + 6, cy - 12), Offset(cx + 4, cy - 8), paint);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx, cy - 4), width: 12, height: 5), const Radius.circular(1.5)),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx, cy + 5), width: 7, height: 11), const Radius.circular(1.5)),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _CameraPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final body = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(size.width / 2, size.height / 2 + 1), width: 18, height: 13), const Radius.circular(3));
    canvas.drawRRect(body, paint);
    canvas.drawCircle(Offset(size.width / 2, size.height / 2 + 1), 3.2, paint);
    canvas.drawLine(Offset(size.width / 2 - 3, size.height / 2 - 7), Offset(size.width / 2 + 1, size.height / 2 - 7), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
