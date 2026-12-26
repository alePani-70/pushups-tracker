import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/models/units.dart';

/// App-wide appearance choice (Settings → Appearance). Defaults to following
/// the phone, but either variant can be pinned.
enum ThemeSetting { system, light, dark }

/// User preferences that do not belong in the relational history
/// (spec §3.7). Backed by shared_preferences; notifies listeners on change.
class AppSettings extends ChangeNotifier {
  static const _kHaptics = 'settings.haptics';
  static const _kSound = 'settings.sound';
  static const _kKeepAwake = 'settings.keepAwake';
  static const _kTimerAlerts = 'settings.timerAlerts';
  static const _kUnits = 'settings.units';
  static const _kVoice = 'settings.voiceAnnouncements';
  static const _kTheme = 'settings.themeMode';

  /// Pre-multi-plan key of [timerAlerts] ("rest-over alert"). Read once as a
  /// fallback and migrated to [_kTimerAlerts] so the user's choice survives.
  static const legacyRestEndAlertKey = 'settings.restEndAlert';

  bool _haptics = true;
  bool _sound = true;
  bool _keepAwake = true;
  bool _timerAlerts = true;
  bool _voiceAnnouncements = true;
  UnitSystem _units = UnitSystem.metric;
  ThemeSetting _theme = ThemeSetting.system;

  /// Vibrate on each rep and when a rest ends.
  bool get haptics => _haptics;

  /// Ticking in the last 3 seconds of a rest.
  bool get sound => _sound;

  /// Keep the screen on during a workout session.
  bool get keepAwake => _keepAwake;

  /// Post a local notification when a rest or a timed run segment ends
  /// (works with the screen off). Formerly "rest-end alert".
  bool get timerAlerts => _timerAlerts;

  /// Units for distances and body weight (`metric` | `imperial`, default
  /// metric). Display only: plans and the database stay metric.
  UnitSystem get units => _units;

  /// Speak the coach voice at the start of every set/segment and at each rest.
  bool get voiceAnnouncements => _voiceAnnouncements;

  /// Light/dark/system preference (default: follow the phone).
  ThemeSetting get theme => _theme;

  static ThemeSetting _parseTheme(String? raw) => ThemeSetting.values
      .firstWhere((t) => t.name == raw, orElse: () => ThemeSetting.system);

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _haptics = prefs.getBool(_kHaptics) ?? true;
    _sound = prefs.getBool(_kSound) ?? true;
    _keepAwake = prefs.getBool(_kKeepAwake) ?? true;
    final stored = prefs.getBool(_kTimerAlerts);
    final legacy = prefs.getBool(legacyRestEndAlertKey);
    _timerAlerts = stored ?? legacy ?? true;
    _units = UnitSystem.parse(prefs.getString(_kUnits));
    _voiceAnnouncements = prefs.getBool(_kVoice) ?? true;
    _theme = _parseTheme(prefs.getString(_kTheme));
    if (stored == null && legacy != null) {
      await prefs.setBool(_kTimerAlerts, legacy);
      await prefs.remove(legacyRestEndAlertKey);
    }
    notifyListeners();
  }

  Future<void> setHaptics(bool value) =>
      _set(_kHaptics, value, () => _haptics = value);
  Future<void> setSound(bool value) =>
      _set(_kSound, value, () => _sound = value);
  Future<void> setKeepAwake(bool value) =>
      _set(_kKeepAwake, value, () => _keepAwake = value);
  Future<void> setTimerAlerts(bool value) =>
      _set(_kTimerAlerts, value, () => _timerAlerts = value);
  Future<void> setVoiceAnnouncements(bool value) =>
      _set(_kVoice, value, () => _voiceAnnouncements = value);

  Future<void> setUnits(UnitSystem value) async {
    _units = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kUnits, value.name);
  }

  Future<void> setTheme(ThemeSetting value) async {
    _theme = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kTheme, value.name);
  }

  Future<void> _set(String key, bool value, VoidCallback apply) async {
    apply();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  Future<void> reset() async {
    final prefs = await SharedPreferences.getInstance();
    for (final k in [
      _kHaptics,
      _kSound,
      _kKeepAwake,
      _kTimerAlerts,
      _kUnits,
      _kVoice,
      _kTheme,
      legacyRestEndAlertKey
    ]) {
      await prefs.remove(k);
    }
    _haptics = _sound = _keepAwake = _timerAlerts = true;
    _voiceAnnouncements = true;
    _theme = ThemeSetting.system;
    _units = UnitSystem.metric;
    notifyListeners();
  }

  // ------------------------------------------------------- JSON backup

  /// Snapshot of every preference for the JSON backup (`settings` section).
  Map<String, Object?> toBackupJson() => {
        'haptics': _haptics,
        'sound': _sound,
        'keepAwake': _keepAwake,
        'timerAlerts': _timerAlerts,
        'voiceAnnouncements': _voiceAnnouncements,
        'units': _units.name,
        'theme': _theme.name,
      };

  /// Restores the preferences found in a backup's `settings` section. Keys
  /// that are missing or have an unknown value keep their current value, so
  /// older backups (no `settings` section) leave the phone untouched.
  Future<void> applyBackupJson(Map<String, Object?> json) async {
    bool keepBool(String key, bool current) => json[key] is bool ? json[key] as bool : current;

    _haptics = keepBool('haptics', _haptics);
    _sound = keepBool('sound', _sound);
    _keepAwake = keepBool('keepAwake', _keepAwake);
    _timerAlerts = keepBool('timerAlerts', _timerAlerts);
    _voiceAnnouncements = keepBool('voiceAnnouncements', _voiceAnnouncements);
    if (json['units'] is String) _units = UnitSystem.parse(json['units'] as String);
    if (json['theme'] is String) _theme = _parseTheme(json['theme'] as String);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kHaptics, _haptics);
    await prefs.setBool(_kSound, _sound);
    await prefs.setBool(_kKeepAwake, _keepAwake);
    await prefs.setBool(_kTimerAlerts, _timerAlerts);
    await prefs.setBool(_kVoice, _voiceAnnouncements);
    await prefs.setString(_kUnits, _units.name);
    await prefs.setString(_kTheme, _theme.name);
    if (prefs.containsKey(legacyRestEndAlertKey)) await prefs.remove(legacyRestEndAlertKey);
    notifyListeners();
  }
}
