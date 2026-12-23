/// Plates on one side of a barbell.
///
/// The bar is 45 lb. Plates are 45, 25, 10, 5, and 2.5, largest first.
class PlatePlan {
  const PlatePlan({required this.perSide, this.tooLight = false, this.remainder = 0});

  /// One of each plate to load on each side, largest first.
  final List<double> perSide;

  /// The weight is under the bar, so no plates are added.
  final bool tooLight;

  /// Pounds left on each side that those plates cannot make.
  final double remainder;

  String get label => labelFor(kg: false);

  String labelFor({required bool kg}) {
    if (tooLight) {
      return kg ? "That's lighter than the 20.4 kg bar." : "That's lighter than the 45 lb bar.";
    }
    if (perSide.isEmpty && remainder == 0) {
      return kg ? "Just the 20.4 kg bar (45 lb)." : "Just the 45 lb bar.";
    }
    final plates = perSide.map((plate) => plateLabel(plate, kg: kg)).join(" + ");
    final extra = remainder > 0
        ? (kg
            ? " (${plateKgLabel(remainder)} kg left over on each side)"
            : " (${_lb(remainder)} left over on each side)")
        : "";
    if (plates.isEmpty) return "No standard plate fits.$extra";
    return "Per side: $plates$extra";
  }
}

const barWeightLb = 45.0;
const barWeightKg = 20.4;
const plateSizesLb = [45.0, 25.0, 10.0, 5.0, 2.5];

/// Exact kilogram labels Coach Chris asked for, keyed by the pound plate.
double? plateKgFor(double lb) {
  if (lb == 45) return 20.4;
  if (lb == 25) return 11.3;
  if (lb == 10) return 4.5;
  if (lb == 5) return 2.3;
  if (lb == 2.5) return 1.1;
  return null;
}

String plateLabel(double lb, {required bool kg}) {
  if (!kg) return _lb(lb);
  final converted = plateKgFor(lb);
  if (converted == null) return "${_lb(lb)} lb";
  return "${_lb(lb)} lb / ${_kg(converted)} kg";
}

String plateKgLabel(double lb) {
  final known = plateKgFor(lb);
  if (known != null) return _kg(known);
  return _kg((lb / 2.2046226218 * 10).round() / 10);
}

/// How to load [totalLb] on a barbell, the same plates on each side.
PlatePlan platesPerSide(double totalLb) {
  if (totalLb + 0.01 < barWeightLb) {
    return const PlatePlan(perSide: [], tooLight: true);
  }
  var side = (totalLb - barWeightLb) / 2;
  final used = <double>[];
  for (final plate in plateSizesLb) {
    while (side + 0.001 >= plate) {
      used.add(plate);
      side -= plate;
    }
  }
  if (side < 0.05) side = 0;
  return PlatePlan(perSide: used, remainder: side);
}

String _lb(double n) => n % 1 == 0 ? "${n.toInt()}" : n.toString();

String _kg(double n) => n % 1 == 0 ? "${n.toInt()}" : n.toStringAsFixed(1);
