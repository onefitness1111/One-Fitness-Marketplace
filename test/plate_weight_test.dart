import "dart:typed_data";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image/image.dart" as img;
import "package:onefitness/core/nutrition/open_food_facts.dart";
import "package:onefitness/core/nutrition/plate_weight.dart";
import "package:onefitness/core/utils/ai_visibility.dart";
import "package:onefitness/features/client/plans/barcode_scan_screen.dart";
import "package:onefitness/features/client/plans/plate_photo_sheet.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("the hot bar tip and the photo hint use the wording the owner asked for", () {
    expect(
      hotBarPhotoTip,
      "Hot bar or deli label? Snap a photo of your plate instead. Make sure all foods are visible, best if separated.",
    );
    expect(platePhotoVisibilityHint, "Make sure all foods are visible, best if separated.");
    expect(hotBarPhotoTip.contains(platePhotoVisibilityHint), isTrue);
    for (final line in [
      hotBarPhotoTip,
      platePhotoVisibilityHint,
      plateWeightOptionalHint,
      plateWeightInvalidMessage,
      plateWeightLabel,
      plateNoteLabel,
      plateNoteHint,
    ]) {
      expect(mentionsAi(line), isFalse);
      expect(line.toLowerCase().contains("generat"), isFalse);
      expect(line.toLowerCase().contains("automatic"), isFalse);
    }
    expect(plateNoteLabel, "(Optional) Anything we can't see? / Anything we should know?");
    expect(plateWeightLabel, "(Optional) Total weight");
    expect(plateWeightOptionalHint, "Use the total on the container sticker.");
    expect(plateNoteHint, "e.g. 6 oz chicken, 2 tbsp ranch, rice under the chicken");
    expect(plateNoteMaxChars, 300);
  });

  test("ounces, pounds, and grams convert, and a blank or bad weight does not", () {
    expect(gramsFromWeight(8, "oz"), 226.8);
    expect(gramsFromWeight(1, "lb"), 453.6);
    expect(gramsFromWeight(100, "g"), 100);
    expect(gramsFromWeight(8, "OZ"), 226.8);
    expect(gramsFromWeight(1, "pounds"), 453.6);
    expect(parsePlateWeight("", "oz"), isNull);
    expect(parsePlateWeight("   ", "oz"), isNull);
    expect(parsePlateWeight("0", "oz"), isNull);
    expect(parsePlateWeight("-2", "g"), isNull);
    expect(parsePlateWeight("nope", "g"), isNull);
    expect(gramsFromWeight(10000, "oz"), isNull);

    final eight = platePhotoSubmissionFrom("8", "oz");
    expect(eight.grams, 226.8);
    expect(eight.amountLabel, "8 oz");
    expect(platePhotoSubmissionFrom("", "oz").grams, isNull);
    expect(platePhotoSubmissionFrom("1", "lb").grams, 453.6);
    expect(platePhotoSubmissionFrom("150", "g").grams, 150);
  });

  test("a blank weight leaves the estimate and the request unchanged", () {
    const response = {
      "name": "Chicken",
      "calories": 165,
      "protein": 31,
      "carbs": 0,
      "fats": 3.6,
      "foods": [
        {"name": "Chicken", "grams": 100, "calories": 165, "protein": 31, "carbs": 0, "fats": 3.6},
      ],
    };
    final settled = settlePlateEstimate(response);
    expect(settled.calories, 165);
    expect(settled.protein, 31);
    expect(settled.carbs, 0);
    expect(settled.fats, 3.6);
    expect(settled.foods, isEmpty);
    expect(settled.matchedToWeight, isFalse);
    expect(settled.scaledOnDevice, isFalse);

    final payload = plateEstimatePayload("photo");
    expect(payload.keys, ["image"]);
    expect(payload["image"], "photo");
    expect(plateEstimatePayload("photo", totalGrams: null).containsKey("totalGrams"), isFalse);
    expect(plateEstimatePayload("photo", note: null).containsKey("note"), isFalse);
    expect(plateEstimatePayload("photo", note: "   ").containsKey("note"), isFalse);
  });

  test("a note is sent only when it has text, and a weight can travel with it", () {
    final noted = plateEstimatePayload("photo", note: "  6 oz chicken, 2 tbsp ranch  ");
    expect(noted.keys.toList(), ["image", "note"]);
    expect(noted["note"], "6 oz chicken, 2 tbsp ranch");

    final both = plateEstimatePayload("photo", totalGrams: 226.8, note: "rice under the chicken");
    expect(both["image"], "photo");
    expect(both["totalGrams"], 226.8);
    expect(both["note"], "rice under the chicken");

    expect(plateNoteText("a" * 400).length, 300);
    expect(plateEstimatePayload("photo", note: "a" * 400)["note"], "a" * 300);
    final submission = platePhotoSubmissionFrom("8", "oz", note: "  2 tbsp ranch  ");
    expect(submission.grams, 226.8);
    expect(submission.note, "2 tbsp ranch");
    expect(platePhotoSubmissionFrom("", "oz").note, isNull);
    expect(platePhotoSubmissionFrom("", "oz", note: " \n ").note, isNull);
  });

  test("a weight the function already applied is passed through", () {
    final settled = settlePlateEstimate({
      "name": "Chicken, rice",
      "calories": 480,
      "protein": 40,
      "carbs": 45,
      "fats": 12,
      "weightApplied": true,
      "weightGrams": 226.8,
      "foods": [
        {"name": "Chicken", "grams": 140, "calories": 300, "protein": 35, "carbs": 0, "fats": 8},
        {"name": "Rice", "grams": 86.8, "calories": 180, "protein": 5, "carbs": 45, "fats": 4},
      ],
    }, targetGrams: 226.8);
    expect(settled.scaledOnDevice, isFalse);
    expect(settled.matchedToWeight, isTrue);
    expect(settled.calories, 480);
    expect(settled.protein, 40);
    expect(settled.foods, hasLength(2));
    expect(settled.foods.first.name, "Chicken");
    expect(settled.foods.first.grams, 140);
    expect(settled.foods.last.grams, 86.8);
    expect(plateEstimatePayload("photo", totalGrams: 226.8)["totalGrams"], 226.8);
  });

  test("when the function ignores the weight, the phone scales to it", () {
    final chicken = settlePlateEstimate({
      "name": "Chicken",
      "calories": 165,
      "protein": 31,
      "carbs": 0,
      "fats": 3.6,
    }, targetGrams: 200);
    expect(chicken.scaledOnDevice, isTrue);
    expect(chicken.matchedToWeight, isTrue);
    expect(chicken.calories, 330);
    expect(chicken.protein, closeTo(62, 0.05));
    expect(chicken.fats, closeTo(7.2, 0.05));
    expect(chicken.foods, isEmpty);

    final split = settlePlateEstimate({
      "name": "Plate",
      "calories": 145,
      "protein": 20,
      "carbs": 14,
      "fats": 2,
      "foods": [
        {"name": "Chicken", "grams": 50, "calories": 80, "protein": 16, "carbs": 0, "fats": 1.6},
        {"name": "Rice", "grams": 50, "calories": 65, "protein": 4, "carbs": 14, "fats": 0.4},
      ],
    }, targetGrams: 200);
    expect(split.scaledOnDevice, isTrue);
    expect(split.foods, hasLength(2));
    expect(split.foods.first.grams, 100);
    expect(split.foods.last.grams, 100);
    expect(split.foods.map((food) => food.grams).reduce((a, b) => a + b), closeTo(200, 0.05));
    expect(split.calories, 160 + 130);
    expect(split.foods.first.calories, 160);
    expect(split.foods.last.calories, 130);
  });

  test("a food's portion reads back in the unit the client picked", () {
    expect(formatFoodPortion(226.8, "oz"), "8 oz");
    expect(formatFoodPortion(453.6, "lb"), "1 lb");
    expect(formatFoodPortion(150, "g"), "150 g");
  });

  testWidgets("the weight box is optional, and an entered weight is sent in grams", (tester) async {
    final jpeg = _jpeg();
    for (final width in [320.0, 375.0]) {
      await tester.binding.setSurfaceSize(Size(width, 700));
      PlatePhotoSubmission? got;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                got = await showModalBottomSheet<PlatePhotoSubmission>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => PlatePhotoSheet(bytes: jpeg),
                );
              },
              child: const Text("Open"),
            ),
          ),
        ),
      ));
      await tester.tap(find.text("Open"));
      await tester.pumpAndSettle();

      expect(find.text(platePhotoVisibilityHint), findsOneWidget);
      expect(find.text(plateNoteLabel.toUpperCase()), findsOneWidget);
      expect(find.text(plateWeightLabel.toUpperCase()), findsOneWidget);
      expect(find.text(plateNoteHint), findsOneWidget);
      final noteLabel = tester.getRect(find.descendant(
        of: find.byKey(const Key("plate-note-label")),
        matching: find.byType(Text),
      ));
      expect(noteLabel.left, greaterThanOrEqualTo(0));
      expect(noteLabel.right, lessThanOrEqualTo(width));
      if (width <= 320) expect(noteLabel.height, greaterThan(18), reason: "the long heading wraps");
      expect(
        tester.widget<TextField>(find.descendant(of: find.byKey(const Key("plate-note")), matching: find.byType(TextField))).decoration?.hintText,
        plateNoteHint,
      );
      expect(find.byKey(const Key("plate-note")), findsOneWidget);
      expect(find.text(plateWeightOptionalHint), findsOneWidget);
      expect(find.text("oz"), findsWidgets);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key("plate-estimate")));
      await tester.pumpAndSettle();
      expect(got, isNotNull);
      expect(got!.grams, isNull);
      expect(got!.hasWeight, isFalse);
      expect(got!.note, isNull);

      await tester.tap(find.text("Open"));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key("plate-note")), "6 oz chicken, 2 tbsp ranch, rice under the chicken");
      await tester.enterText(find.byKey(const Key("plate-weight-amount")), "8");
      await tester.pump();
      await tester.tap(find.byKey(const Key("plate-estimate")));
      await tester.pumpAndSettle();
      expect(got!.grams, 226.8);
      expect(got!.amountLabel, "8 oz");
      expect(got!.unit, "oz");
      expect(got!.note, "6 oz chicken, 2 tbsp ranch, rice under the chicken");

      await tester.tap(find.text("Open"));
      await tester.pumpAndSettle();
      tester.widget<DropdownButton<String>>(find.byKey(const Key("plate-weight-unit"))).onChanged!("lb");
      await tester.pump();
      await tester.enterText(find.byKey(const Key("plate-weight-amount")), "1");
      await tester.tap(find.byKey(const Key("plate-estimate")));
      await tester.pumpAndSettle();
      expect(got!.grams, 453.6);
      expect(got!.unit, "lb");

      await tester.tap(find.text("Open"));
      await tester.pumpAndSettle();
      tester.widget<DropdownButton<String>>(find.byKey(const Key("plate-weight-unit"))).onChanged!("g");
      await tester.pump();
      await tester.enterText(find.byKey(const Key("plate-weight-amount")), "150");
      await tester.tap(find.byKey(const Key("plate-estimate")));
      await tester.pumpAndSettle();
      expect(got!.grams, 150);
      expect(got!.unit, "g");
      expect(tester.takeException(), isNull);
    }
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets("a barcode that is not found tells the client to photograph the plate", (tester) async {
    for (final width in [320.0, 375.0]) {
      await tester.binding.setSurfaceSize(Size(width, 700));
      await tester.pumpWidget(MaterialApp(
        home: BarcodeScanScreen(
          key: ValueKey("miss-$width"),
          mealLabel: "Lunch",
          lookup: (_) async => const BarcodeMissing(),
          initial: const BarcodeMissing(),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text("No food came up for that barcode."), findsOneWidget);
      expect(find.byKey(const Key("barcode-hot-bar-tip")), findsOneWidget);
      expect(find.text(hotBarPhotoTip), findsOneWidget);
      expect(find.text("Take a photo instead"), findsOneWidget);
      expect(find.text("Enter manually"), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await tester.binding.setSurfaceSize(const Size(375, 700));
    await tester.pumpWidget(MaterialApp(
      home: BarcodeScanScreen(
        key: const ValueKey("offline"),
        mealLabel: "Lunch",
        lookup: (_) async => const BarcodeOffline(),
        initial: const BarcodeOffline(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text("The lookup didn't go through."), findsOneWidget);
    expect(find.text(hotBarPhotoTip), findsNothing);
    expect(find.text("Take a photo instead"), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(null);
  });
}

Uint8List _jpeg() {
  final photo = img.Image(width: 24, height: 16);
  for (final pixel in photo) {
    pixel.setRgb(40, 36, 32);
  }
  return Uint8List.fromList(img.encodeJpg(photo, quality: 60));
}
