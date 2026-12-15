/// Water targets are liters. A plain number is already liters. A number with
/// a unit is converted. Text that is not an amount is returned unchanged so
/// a strange note never crashes the screen or gets thrown away.
String? normalizeWaterLiters(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return "";

  final match = RegExp(
    r"^(\d+\.?\d*|\.\d+)\s*([a-zA-Z. ]*)$",
  ).firstMatch(trimmed);
  if (match == null) return trimmed;

  final amount = double.tryParse(match.group(1)!);
  if (amount == null || amount.isNaN || amount.isInfinite || amount < 0) {
    return trimmed;
  }

  final unit = match
      .group(2)!
      .toLowerCase()
      .replaceAll(".", "")
      .replaceAll(RegExp(r"\s+"), " ")
      .trim();
  final liters = _toLiters(amount, unit);
  if (liters == null) return trimmed;
  return _formatLiters(liters);
}

/// Client-facing water target. A liters number reads "3 L" or "2.5 L".
/// Blank is an em dash. Text that is not an amount is shown as written.
String formatWaterTarget(String? raw) {
  final trimmed = (raw ?? "").trim();
  if (trimmed.isEmpty) return "—";
  final normalized = normalizeWaterLiters(trimmed);
  if (normalized == null || normalized.isEmpty) return "—";
  if (RegExp(r"^\d+(\.\d)?$").hasMatch(normalized)) return "$normalized L";
  return trimmed;
}

double? _toLiters(double amount, String unit) {
  switch (unit) {
    case "":
    case "l":
    case "liter":
    case "liters":
    case "litre":
    case "litres":
      return amount;
    case "oz":
    case "ounce":
    case "ounces":
    case "fl oz":
    case "floz":
    case "fl ounce":
    case "fl ounces":
    case "fluid oz":
    case "fluid ounce":
    case "fluid ounces":
      return amount / 33.814;
    case "ml":
    case "milliliter":
    case "milliliters":
    case "millilitre":
    case "millilitres":
      return amount / 1000;
    case "gal":
    case "gallon":
    case "gallons":
      return amount * 3.785;
    case "cup":
    case "cups":
      return amount * 0.2366;
    default:
      return null;
  }
}

/// One decimal place, half up. Whole numbers drop the ".0".
String _formatLiters(double liters) {
  if (liters.isNaN || liters.isInfinite || liters < 0) return "";
  final scaled = liters * 10;
  final base = scaled.floor();
  final frac = scaled - base;
  final tenths = frac > 0.5 - 1e-9 ? base + 1 : base;
  final whole = tenths ~/ 10;
  final tenth = tenths % 10;
  if (tenth == 0) return "$whole";
  return "$whole.$tenth";
}
