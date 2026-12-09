import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/domain/models/units.dart';
import 'package:pushups_tracker/services/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Units are a display concern: storage stays metric (meters, kg) and only the
/// text the user reads changes with the `settings.units` preference.
void main() {
  group('distance formatting', () {
    test('metric: 2 decimals below 10 km, whole km above', () {
      expect(formatDistance(400, UnitSystem.metric), '0.40 km');
      expect(formatDistance(5000, UnitSystem.metric), '5.00 km');
      expect(formatDistance(9500, UnitSystem.metric), '9.50 km');
      expect(formatDistance(12000, UnitSystem.metric), '12 km');
    });

    test('imperial: miles with 2 decimals', () {
      expect(formatDistance(1609, UnitSystem.imperial), '1.00 mi');
      expect(formatDistance(5000, UnitSystem.imperial), '3.11 mi');
      expect(formatDistance(400, UnitSystem.imperial), '0.25 mi');
    });
  });

  group('body weight', () {
    test('kg is shown as-is and pounds are converted at the edge', () {
      expect(formatWeight(72.4, UnitSystem.metric), '72.4 kg');
      expect(formatWeight(80, UnitSystem.metric), '80 kg');
      expect(formatWeight(72.4, UnitSystem.imperial), '159.6 lb');
    });

    test('a typed weight round-trips through kg', () {
      final kg = weightToKg(160, UnitSystem.imperial);
      expect(weightForDisplay(kg, UnitSystem.imperial), 160);
      expect(weightToKg(72.5, UnitSystem.metric), 72.5);
    });
  });

  group('app setting', () {
    test('defaults to metric and persists imperial', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = AppSettings();
      await settings.load();
      expect(settings.units, UnitSystem.metric);

      await settings.setUnits(UnitSystem.imperial);
      final reloaded = AppSettings();
      await reloaded.load();
      expect(reloaded.units, UnitSystem.imperial);

      // A reset brings the default back.
      await reloaded.reset();
      final reset = AppSettings();
      await reset.load();
      expect(reset.units, UnitSystem.metric);
    });
  });
}
