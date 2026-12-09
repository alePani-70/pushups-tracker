import 'package:flutter/widgets.dart';

import '../../domain/models/units.dart';
import '../../services/app_settings.dart';

/// Exposes the app's single [AppSettings] instance (created in `main`) to the
/// widget tree, so display-only preferences such as [AppSettings.units] reach
/// deep widgets (plan cards, run views, charts) without threading a parameter
/// through every screen. Dependents rebuild when the settings change.
class AppSettingsScope extends InheritedNotifier<AppSettings> {
  const AppSettingsScope({super.key, required AppSettings settings, required super.child})
      : super(notifier: settings);

  /// The unit system to render with; metric when no scope is above [context]
  /// (e.g. widgets pumped on their own in tests).
  static UnitSystem unitsOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppSettingsScope>()?.notifier?.units ?? UnitSystem.metric;
}
