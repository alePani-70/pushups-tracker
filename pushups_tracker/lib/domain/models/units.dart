/// Display unit system (app setting `settings.units`). Plan content and the
/// database always stay metric (meters, kg); conversion happens only where a
/// value is shown to or typed by the user.
enum UnitSystem {
  metric,
  imperial;

  /// Stored preference value → enum (unknown / missing → [metric]).
  static UnitSystem parse(String? value) => value == 'imperial' ? imperial : metric;

  bool get isImperial => this == imperial;

  /// Unit label of body weight in this system.
  String get weightUnit => isImperial ? 'lb' : 'kg';
}

const double metersPerMile = 1609.344;
const double poundsPerKg = 2.20462262;

/// Shared user-facing distance formatter: metric shows km with 2 decimals
/// below 10 km and whole km from 10 km on ("0.40 km", "5.00 km", "12 km");
/// imperial shows miles with 2 decimals ("0.25 mi", "3.11 mi").
String formatDistance(int meters, UnitSystem units) {
  if (units.isImperial) return '${(meters / metersPerMile).toStringAsFixed(2)} mi';
  final km = meters / 1000;
  return km < 10 ? '${km.toStringAsFixed(2)} km' : '${km.round()} km';
}

/// Body weight in the user's unit (kg → kg or lb), rounded to 1 decimal.
double weightForDisplay(double kg, UnitSystem units) =>
    _round1(units.isImperial ? kg * poundsPerKg : kg);

/// User-typed weight (in [units]) → kg for storage. Pounds are converted and
/// kept at 2 decimals so a 1-decimal lb value round-trips exactly.
double weightToKg(double value, UnitSystem units) =>
    units.isImperial ? (value / poundsPerKg * 100).roundToDouble() / 100 : value;

/// "72.5 kg" / "160 lb" (trailing ".0" dropped).
String formatWeight(double kg, UnitSystem units) => '${trimWeight(weightForDisplay(kg, units))} ${units.weightUnit}';

/// 1-decimal number without a trailing ".0".
String trimWeight(double v) {
  final r = _round1(v);
  return r == r.roundToDouble() ? r.toInt().toString() : r.toStringAsFixed(1);
}

double _round1(double v) => (v * 10).roundToDouble() / 10;
