import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// One line of the coach-voice diagnostics.
class VoiceLogEntry {
  VoiceLogEntry(this.time, this.event, this.detail);

  final DateTime time;
  final String event;
  final String detail;

  String get line {
    String two(int n) => n.toString().padLeft(2, '0');
    final t = '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
    return detail.isEmpty ? '$t  $event' : '$t  $event · $detail';
  }

  Map<String, Object> toJson() => {
        't': time.toIso8601String(),
        'e': event,
        'd': detail,
      };

  static VoiceLogEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final t = DateTime.tryParse(raw['t']?.toString() ?? '');
    if (t == null) return null;
    return VoiceLogEntry(t, raw['e']?.toString() ?? '', raw['d']?.toString() ?? '');
  }
}

/// Ring buffer of the last coach-voice cues, persisted so it survives the
/// workout and can be read from Settings → Coach voice log.
///
/// It is a diagnostic aid: every announcement leaves a line saying whether the
/// clip was found, whether it actually started, how it ended, and — when a
/// segment change produced no announcement at all — why the screen didn't ask
/// for one.
class VoiceLog {
  static const String _key = 'voice.log.v1';
  static const int maxEntries = 150;

  static final List<VoiceLogEntry> _entries = [];
  static bool _loaded = false;
  static Future<void>? _loading;

  static Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _loading ??= _load();
    await _loading;
  }

  static Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_key) ?? const [];
      for (final line in raw) {
        final entry = VoiceLogEntry.fromJson(jsonDecode(line));
        if (entry != null) _entries.add(entry);
      }
    } catch (_) {
      // A broken log must never affect the workout.
    }
    _loaded = true;
  }

  static Future<void> add(String event, [String detail = '']) async {
    try {
      await _ensureLoaded();
      _entries.add(VoiceLogEntry(DateTime.now(), event, detail));
      if (_entries.length > maxEntries) {
        _entries.removeRange(0, _entries.length - maxEntries);
      }
      await _save();
    } catch (_) {}
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
        _key, _entries.map((e) => jsonEncode(e.toJson())).toList());
  }

  /// Newest first.
  static List<VoiceLogEntry> entries() => _entries.reversed.toList();

  static Future<void> clear() async {
    _entries.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }

  /// Plain-text dump, for sharing.
  static String dump() => entries().map((e) => e.line).join('\n');
}
