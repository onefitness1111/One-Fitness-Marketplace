import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/features/auth/staff_mfa_settings.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await _loadFont();
  });

  tearDown(() => AppColors.apply(AppPalette.dark));

  testWidgets("Two-Factor Authentication setup screen, dark and light sample preview", (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await _pumpPreview(tester, AppPalette.dark, "Dark Mode");
    expect(find.textContaining("SAMPLE PREVIEW"), findsOneWidget);
    expect(find.textContaining("Enter Setup Key"), findsOneWidget);
    expect(find.text("Turn on Two-Factor Authentication"), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/staff-mfa-setup-dark.png");
    await tester.scrollUntilVisible(
      find.byKey(const Key("staff-mfa-setup-key"), skipOffstage: false),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text("SAMPLESETUPKEYFORPREVIEW"), findsOneWidget);
    expect(find.text("Copy setup key"), findsOneWidget);
    expect(find.text("Open in Passwords / Authenticator"), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/staff-mfa-setup-dark-key.png");

    await _pumpPreview(tester, AppPalette.light, "Light Mode");
    expect(find.textContaining("SAMPLE PREVIEW"), findsOneWidget);
    expect(find.text("Turn on Two-Factor Authentication"), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/staff-mfa-setup-light.png");
    await tester.scrollUntilVisible(
      find.byKey(const Key("staff-mfa-setup-key"), skipOffstage: false),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text("SAMPLESETUPKEYFORPREVIEW"), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/staff-mfa-setup-light-key.png");
  });
}

Future<void> _pumpPreview(WidgetTester tester, AppPalette palette, String modeLabel) async {
  AppColors.apply(palette);
  final base = AppTheme.current;
  await tester.pumpWidget(
    MaterialApp(
      key: ValueKey(modeLabel),
      theme: base.copyWith(
        textTheme: base.textTheme.apply(fontFamily: "Inter"),
        primaryTextTheme: base.primaryTextTheme.apply(fontFamily: "Inter"),
      ),
      builder: (context, child) => RepaintBoundary(key: const Key("shot"), child: child),
      home: Scaffold(
        backgroundColor: AppColors.bg,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
                child: Text(
                  "SAMPLE PREVIEW · $modeLabel · Coach Chris · Two-Factor Authentication setup",
                  style: TextStyle(
                    color: AppColors.mute,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              const Expanded(
                child: StaffMfaSetupScreen(
                  previewSecret: "SAMPLESETUPKEYFORPREVIEW",
                  previewFactorId: "sample-preview-factor",
                  previewUri:
                      "otpauth://totp/ONE%20Fitness:sample.preview?secret=SAMPLESETUPKEYFORPREVIEW&issuer=ONE%20Fitness",
                  onBack: _noop,
                  onEnabled: _noop,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _noop() {}

Future<void> _loadFont() async {
  const files = [
    "/usr/share/fonts/truetype/macos/Inter-Regular.ttf",
    "/usr/share/fonts/truetype/macos/Inter-Medium.ttf",
    "/usr/share/fonts/truetype/macos/Inter-SemiBold.ttf",
    "/usr/share/fonts/truetype/macos/Inter-Bold.ttf",
  ];
  final loader = FontLoader("Inter");
  var any = false;
  for (final path in files) {
    final file = File(path);
    if (!file.existsSync()) continue;
    any = true;
    loader.addFont(Future.value(ByteData.sublistView(Uint8List.fromList(file.readAsBytesSync()))));
  }
  if (any) await loader.load();
}

Future<void> _save(WidgetTester tester, String path) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("shot")));
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 3));
  if (image == null) return;
  final bytes = await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.png));
  if (bytes == null) return;
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes.buffer.asUint8List());
}
