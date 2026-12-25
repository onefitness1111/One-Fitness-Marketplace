import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/dumbbell_rack.dart";

void main() {
  test("the rack steps by 2.5 lb to 20, then by 5 lb through 200", () {
    expect(standardDumbbellRackLb.take(7), [5, 7.5, 10, 12.5, 15, 17.5, 20]);
    expect(standardDumbbellRackLb.contains(22.5), isFalse);
    expect(standardDumbbellRackLb.contains(25), isTrue);
    expect(standardDumbbellRackLb.contains(35), isTrue);
    expect(standardDumbbellRackLb.contains(200), isTrue);
    expect(standardDumbbellRackLb.last, 200);
    expect(standardDumbbellRackLb.where((w) => w > 20).every((w) => w % 5 == 0), isTrue);
  });

  test("standard pairs match exactly", () {
    expect(matchDumbbellRack(7.5).exact, isTrue);
    expect(matchDumbbellRack(7.5).note, "Exact pair");
    expect(matchDumbbellRack(7.5).noteFor(pair: false), "Exact dumbbell");
    expect(matchDumbbellRack(35).exact, isTrue);
    expect(matchDumbbellRack(35).noteFor(pair: false), "Exact dumbbell");
    expect(matchDumbbellRack(200).exact, isTrue);
    expect(matchDumbbellRack(5).exact, isTrue);
  });

  test("a weight between rack sizes names the nearest bells", () {
    final mid = matchDumbbellRack(22.5);
    expect(mid.exact, isFalse);
    expect(mid.nearest, [20, 25]);
    expect(mid.note, "Closest rack: 20 or 25 lb");

    final closerTo20 = matchDumbbellRack(21);
    expect(closerTo20.nearest, [20]);
    expect(closerTo20.note, "Closest rack: 20 lb");

    final closerTo25 = matchDumbbellRack(23);
    expect(closerTo25.nearest, [25]);
    expect(closerTo25.note, "Closest rack: 25 lb");
  });

  test("weights outside 5–200 lb stay off the rack", () {
    expect(matchDumbbellRack(4).belowMin, isTrue);
    expect(matchDumbbellRack(4).note, "Below 5 lb min");
    expect(matchDumbbellRack(205).aboveMax, isTrue);
    expect(matchDumbbellRack(205).note, "Above 200 lb max");
  });
}
