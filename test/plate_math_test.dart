import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/plate_math.dart";

void main() {
  test("135 is one 45 on each side", () {
    final plan = platesPerSide(135);
    expect(plan.tooLight, isFalse);
    expect(plan.perSide, [45]);
    expect(plan.remainder, 0);
    expect(plan.label, "Per side: 45");
  });

  test("185 is a 45 and a 25 on each side", () {
    expect(platesPerSide(185).perSide, [45, 25]);
  });

  test("the empty bar and a too-light weight stay simple", () {
    expect(platesPerSide(45).label, "Just the 45 lb bar.");
    expect(platesPerSide(25).tooLight, isTrue);
    expect(platesPerSide(25).perSide, isEmpty);
  });

  test("2.5 plates are used, and a leftover is named", () {
    expect(platesPerSide(50).perSide, [2.5]);
    final odd = platesPerSide(47);
    expect(odd.perSide, isEmpty);
    expect(odd.remainder, greaterThan(0));
  });

  test("plates are only 45, 25, 10, 5, and 2.5 — never 35", () {
    expect(plateSizesLb, [45.0, 25.0, 10.0, 5.0, 2.5]);
    expect(plateSizesLb, isNot(contains(35)));
    expect(platesPerSide(115).perSide, [25, 10]);
    expect(platesPerSide(115).perSide, isNot(contains(35)));
    expect(platesPerSide(205).perSide, [45, 25, 10]);
    expect(platesPerSide(205).label.contains("35"), isFalse);
  });

  test("kilogram mode names the converted bar and plates", () {
    expect(platesPerSide(45).labelFor(kg: true), "Just the 20.4 kg bar (45 lb).");
    expect(platesPerSide(135).labelFor(kg: true), "Per side: 45 lb / 20.4 kg");
    expect(plateLabel(25, kg: true), "25 lb / 11.3 kg");
    expect(plateLabel(10, kg: true), "10 lb / 4.5 kg");
    expect(plateLabel(5, kg: true), "5 lb / 2.3 kg");
    expect(plateLabel(2.5, kg: true), "2.5 lb / 1.1 kg");
    expect(plateKgFor(35), isNull);
  });
}
