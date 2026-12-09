import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/roster_client.dart";
import "package:onefitness/data/models/squad.dart";
import "package:onefitness/data/models/squad_chat_like.dart";
import "package:onefitness/data/models/squad_chat_message.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/squad/floating_hearts.dart";
import "package:onefitness/features/client/squad/squad_chat_like_store.dart";
import "package:onefitness/features/client/squad/squad_chat_tab.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const messageId = "100";
  final message = SquadChatMessage(
    id: messageId,
    from: "m2",
    at: "9:00 AM",
    text: "See you at 6.",
  );
  final squad = Squad(
    id: "morning",
    name: "Morning Crew",
    leadId: "m1",
    memberIds: const ["m1", "m2"],
    chat: [message],
  );
  const members = [
    RosterClient(id: "m1", name: "Alex Morgan"),
    RosterClient(id: "m2", name: "Marcus"),
  ];

  Future<MemorySquadChatLikeStore> pumpChat(
    WidgetTester tester, {
    Squad? thread,
    List<SquadChatLike> likes = const [],
    List<String> previewHearts = const [],
    Size size = const Size(390, 700),
    String? fontFamily,
  }) async {
    AppColors.apply(AppPalette.dark);
    final base = AppTheme.current;
    final theme = fontFamily == null
        ? base
        : base.copyWith(
            textTheme: base.textTheme.apply(
              fontFamily: fontFamily,
              bodyColor: AppColors.txt,
              displayColor: AppColors.txt,
            ),
            primaryTextTheme: base.primaryTextTheme.apply(fontFamily: fontFamily),
          );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = MemorySquadChatLikeStore(likes: likes);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(clientInfoProvider.notifier)
        .update((_) => const ClientInfo(id: "m1", name: "Alex Morgan"));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          themeMode: ThemeMode.dark,
          theme: theme,
          home: Scaffold(
            backgroundColor: AppColors.bg,
            body: RepaintBoundary(
              key: const Key("squad-hearts-frame"),
              child: ColoredBox(
              color: AppColors.bg,
              child: SquadChatTab(
                squad: thread ?? squad,
                members: members,
                likeStore: store,
                previewHearts: previewHearts,
              ),
            ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return store;
  }

  testWidgets("a heart floats up with the name, then leaves", (tester) async {
    AppColors.apply(AppPalette.dark);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 700,
            child: FloatingHeartOverlay(),
          ),
        ),
      ),
    );
    final state = tester.state<FloatingHeartOverlayState>(
      find.byType(FloatingHeartOverlay),
    );
    state.spawn("Marcus");
    await tester.pump();

    expect(find.text("Marcus \u2764"), findsOneWidget);
    expect(find.byIcon(Icons.favorite), findsNWidgets(4));
    final start = tester.getTopLeft(find.text("Marcus \u2764"));

    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text("Marcus \u2764"), findsOneWidget);
    final mid = tester.getTopLeft(find.text("Marcus \u2764"));
    expect(mid.dy, lessThan(start.dy - 30));

    await tester.pump(const Duration(seconds: 3));
    expect(find.text("Marcus \u2764"), findsNothing);
  });

  testWidgets("reduce motion shows the name with two hearts", (tester) async {
    AppColors.apply(AppPalette.dark);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            disableAnimations: true,
            size: Size(400, 700),
          ),
          child: const Scaffold(
            body: SizedBox(
              width: 400,
              height: 700,
              child: FloatingHeartOverlay(),
            ),
          ),
        ),
      ),
    );
    tester
        .state<FloatingHeartOverlayState>(find.byType(FloatingHeartOverlay))
        .spawn("Coach Chris");
    await tester.pump();
    expect(find.text("Coach Chris \u2764"), findsOneWidget);
    expect(find.byIcon(Icons.favorite), findsNWidgets(2));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text("Coach Chris \u2764"), findsNothing);
  });

  testWidgets("liking and unliking changes the count and the names", (
    tester,
  ) async {
    final store = await pumpChat(
      tester,
      likes: [
        SquadChatLike(
          id: "like-marcus",
          squadId: "morning",
          messageId: messageId,
          userId: "marcus",
          label: "Marcus",
          createdAt: DateTime.utc(2026, 12, 9, 15),
        ),
      ],
    );

    expect(find.text("See you at 6."), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey("squad-like-count-100")))
          .data,
      "1",
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey("squad-like-names-100")))
          .data,
      "Marcus",
    );

    await tester.tap(find.byKey(const ValueKey("squad-like-100")));
    await tester.pump();
    await tester.pump();

    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey("squad-like-count-100")))
          .data,
      "2",
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey("squad-like-names-100")))
          .data,
      "Marcus, Alex",
    );
    expect(find.text("Alex \u2764"), findsOneWidget);
    expect(store.likes.where((like) => like.userId == "m1"), isNotEmpty);

    await tester.tap(find.byKey(const ValueKey("squad-like-100")));
    await tester.pump();
    await tester.pump();

    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey("squad-like-count-100")))
          .data,
      "1",
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey("squad-like-names-100")))
          .data,
      "Marcus",
    );
    expect(store.likes.where((like) => like.userId == "m1"), isEmpty);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets("a frame of the chat with hearts mid-float", (tester) async {
    await tester.runAsync(_loadFonts);
    final shadows = debugDisableShadows;
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = shadows);
    final now = DateTime.now().microsecondsSinceEpoch;
    final thread = Squad(
      id: "morning",
      name: "Morning Crew",
      leadId: "m1",
      memberIds: const ["m1", "m2"],
      chat: [
        SquadChatMessage(
          id: "${now + 1000}",
          from: "m2",
          at: "9:02 AM",
          text: "Leg day is on. Who's in?",
        ),
        SquadChatMessage(
          id: "${now + 2000}",
          from: "m1",
          at: "9:05 AM",
          text: "I'll be there after work.",
        ),
        SquadChatMessage(
          id: "${now + 3000}",
          from: "m2",
          at: "9:08 AM",
          type: "shared_progress",
          shareKind: "measurements",
          payload: const {
            "values": [186, 184, 181, 178, 174],
            "trend": "down",
            "latestValue": 174,
          },
        ),
      ],
    );
    await pumpChat(
      tester,
      thread: thread,
      fontFamily: "Inter",
      size: const Size(390, 780),
      previewHearts: const ["Marcus", "Jordan", "Coach Chris", "Alex"],
      likes: [
        for (final person in const [
          ("marcus", "Marcus", 0),
          ("jordan", "Jordan", 1),
          ("coach-chris", "Coach Chris", 2),
          ("alex-friend", "Alex", 3),
        ])
          SquadChatLike(
            id: "like-${person.$1}",
            squadId: "morning",
            messageId: "${now + 3000}",
            userId: person.$1,
            label: person.$2,
            createdAt: DateTime.utc(2026, 12, 9, 15, person.$3),
          ),
      ],
    );
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text("Marcus \u2764"), findsOneWidget);
    expect(find.text("Jordan \u2764"), findsOneWidget);
    expect(find.text("Coach Chris \u2764"), findsOneWidget);
    expect(find.text("Alex \u2764"), findsOneWidget);
    expect(find.text("Shared body progress"), findsOneWidget);
    expect(find.text("Marcus, Jordan, Coach Chris +1"), findsOneWidget);
    expect(find.byIcon(Icons.favorite), findsWidgets);
    expect(find.byIcon(Icons.favorite_border), findsWidgets);

    final dir = Directory("/opt/cursor/artifacts");
    if (!dir.existsSync()) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const Key("squad-hearts-frame")),
    );
    final bytes = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      const x = 100;
      const y = 700;
      final i = (y * image.width + x) * 4;
      final pixel = (
        raw!.getUint8(i),
        raw.getUint8(i + 1),
        raw.getUint8(i + 2),
        raw.getUint8(i + 3),
      );
      expect(image.width, greaterThan(x));
      expect(image.height, greaterThan(y));
      expect(pixel, (0, 0, 0, 255), reason: "chat background at ($x, $y)");
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    });
    File("${dir.path}/squad-chat-hearts.png").writeAsBytesSync(bytes!);
  });
}

Future<void> _loadFonts() async {
  Future<void> face(String family, String path) async {
    final bytes = await File(path).readAsBytes();
    final loader = FontLoader(family)
      ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await loader.load();
  }

  await face(
    "MaterialIcons",
    "/tmp/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf",
  );
  await face(
    "packages/cupertino_icons/CupertinoIcons",
    "/home/ubuntu/.pub-cache/hosted/pub.dev/cupertino_icons-1.0.9/assets/CupertinoIcons.ttf",
  );
  await face(
    "packages/lucide_flutter/LucideIcons",
    "/home/ubuntu/.pub-cache/hosted/pub.dev/lucide_flutter-1.25.0/assets/lucide.ttf",
  );
  final inter = FontLoader("Inter");
  for (final name in [
    "Inter-Regular.ttf",
    "Inter-Medium.ttf",
    "Inter-SemiBold.ttf",
    "Inter-Bold.ttf",
  ]) {
    final bytes = await File("/usr/share/fonts/truetype/macos/$name").readAsBytes();
    inter.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  await inter.load();
}

class MemorySquadChatLikeStore implements SquadChatLikeStore {
  MemorySquadChatLikeStore({List<SquadChatLike> likes = const []})
    : likes = [...likes];

  final List<SquadChatLike> likes;
  DateTime? lastSeenAt;
  var _n = 0;

  @override
  Future<SquadChatLikeSnapshot> load(String squadId) async {
    return SquadChatLikeSnapshot(
      likes: [
        for (final like in likes)
          if (like.squadId == squadId) like,
      ],
      lastSeenAt: lastSeenAt,
    );
  }

  @override
  Future<SquadChatLike> like({
    required String squadId,
    required String messageId,
    required String userId,
    required String label,
  }) async {
    final saved = SquadChatLike(
      id: "saved-${_n++}",
      squadId: squadId,
      messageId: messageId,
      userId: userId,
      label: safeLikeLabel(label),
      createdAt: DateTime.now().toUtc(),
    );
    likes.removeWhere(
      (like) =>
          like.squadId == squadId &&
          like.messageId == messageId &&
          like.userId == userId,
    );
    likes.add(saved);
    return saved;
  }

  @override
  Future<void> unlike({
    required String squadId,
    required String messageId,
    required String userId,
  }) async {
    likes.removeWhere(
      (like) =>
          like.squadId == squadId &&
          like.messageId == messageId &&
          like.userId == userId,
    );
  }

  @override
  Future<void> markSeen({
    required String squadId,
    required String userId,
    required DateTime at,
  }) async {
    lastSeenAt = at.toUtc();
  }

  @override
  void listen(
    String squadId,
    void Function(SquadChatLikeEvent event) onEvent,
  ) {}

  @override
  void dispose() {}
}
