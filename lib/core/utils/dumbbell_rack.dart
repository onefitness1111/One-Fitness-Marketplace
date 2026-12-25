/// Standard gym dumbbell rack sizes, in pounds, for one dumbbell.
///
/// Light bells step by 2.5 lb from 5 to 20. Heavier bells step by 5 lb
/// from 25 through 200.
const dumbbellRackMinLb = 5.0;
const dumbbellRackMaxLb = 200.0;

const _rackEpsilon = 0.01;

/// Every standard rack size, lightest first.
final List<double> standardDumbbellRackLb = List<double>.unmodifiable([
  for (var w = 5.0; w <= 20.0 + _rackEpsilon; w += 2.5) _cleanLb(w),
  for (var w = 25.0; w <= 200.0 + _rackEpsilon; w += 5.0) w,
]);

/// How a per-hand dumbbell weight sits on the standard rack.
class DumbbellRackMatch {
  const DumbbellRackMatch({
    required this.perHandLb,
    required this.exact,
    required this.belowMin,
    required this.aboveMax,
    required this.nearest,
  });

  /// Weight of one dumbbell, in pounds.
  final double perHandLb;

  /// True when [perHandLb] is a standard rack size.
  final bool exact;

  /// True when the bell is lighter than the 5 lb rack minimum.
  final bool belowMin;

  /// True when the bell is heavier than the 200 lb rack maximum.
  final bool aboveMax;

  /// Nearest standard size, or the two neighbors when the weight sits
  /// equally between them. Empty when [exact], [belowMin], or [aboveMax].
  final List<double> nearest;

  /// Gold status copy for the sheet. Exact pairs read "Exact pair".
  String get note => noteFor(pair: true);

  /// Exact copy for a pair (`Exact pair`) or one bell (`Exact dumbbell`).
  String noteFor({required bool pair}) {
    if (exact) return pair ? "Exact pair" : "Exact dumbbell";
    if (belowMin) return "Below 5 lb min";
    if (aboveMax) return "Above 200 lb max";
    if (nearest.length >= 2) {
      return "Closest rack: ${formatRackLb(nearest[0])} or ${formatRackLb(nearest[1])} lb";
    }
    if (nearest.isEmpty) return "Closest rack";
    return "Closest rack: ${formatRackLb(nearest.first)} lb";
  }
}

/// Match [perHandLb] against the standard 5–200 lb rack.
DumbbellRackMatch matchDumbbellRack(double perHandLb) {
  if (perHandLb + _rackEpsilon < dumbbellRackMinLb) {
    return DumbbellRackMatch(
      perHandLb: perHandLb,
      exact: false,
      belowMin: true,
      aboveMax: false,
      nearest: const [],
    );
  }
  if (perHandLb - _rackEpsilon > dumbbellRackMaxLb) {
    return DumbbellRackMatch(
      perHandLb: perHandLb,
      exact: false,
      belowMin: false,
      aboveMax: true,
      nearest: const [],
    );
  }

  for (final size in standardDumbbellRackLb) {
    if ((size - perHandLb).abs() <= _rackEpsilon) {
      return DumbbellRackMatch(
        perHandLb: perHandLb,
        exact: true,
        belowMin: false,
        aboveMax: false,
        nearest: const [],
      );
    }
  }

  var bestDelta = double.infinity;
  final nearest = <double>[];
  for (final size in standardDumbbellRackLb) {
    final delta = (size - perHandLb).abs();
    if (delta + _rackEpsilon < bestDelta) {
      bestDelta = delta;
      nearest
        ..clear()
        ..add(size);
    } else if ((delta - bestDelta).abs() <= _rackEpsilon) {
      nearest.add(size);
    }
  }
  nearest.sort();
  return DumbbellRackMatch(
    perHandLb: perHandLb,
    exact: false,
    belowMin: false,
    aboveMax: false,
    nearest: List<double>.unmodifiable(nearest),
  );
}

/// Compact pound label: `35`, `7.5`, `22.5`.
String formatRackLb(double n) {
  final cleaned = _cleanLb(n);
  if ((cleaned - cleaned.roundToDouble()).abs() < _rackEpsilon) {
    return cleaned.round().toString();
  }
  return cleaned.toString();
}

double _cleanLb(double n) => (n * 10).round() / 10;
