import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:just_audio/just_audio.dart';

/// Speaks the workout's segment cues.
///
/// The announcements are not synthesized at runtime: the chosen coach voice is
/// rendered offline (see `tool/generate_voice_pack.py`) and bundled as one clip
/// per workout step, keyed the same way the session addresses its steps. That
/// keeps the voice Ale picked identical on every device and keeps it working
/// with no network at the gym.
abstract class VoiceCoach {
  /// Human name of the bundled voice, e.g. "Valentina".
  String get label;

  /// Locale of the bundled voice, e.g. "es-UY".
  String get locale;

  /// True when a voice pack was loaded.
  bool get ready;

  /// Announces the set/segment at [stepIndex] of a plan day.
  Future<void> announceStep({
    required String planId,
    required int week,
    required int day,
    required int? column,
    required int stepIndex,
  });

  /// Announces the rest between sets ("Descanso: 60 segundos.").
  Future<void> announceRest(int seconds);

  /// Announces the end of the workout.
  Future<void> announceComplete();

  /// Plays the sample phrase used to audition the voice.
  Future<void> preview();

  /// Cuts off any announcement in flight.
  Future<void> stop();

  /// Releases the audio player.
  Future<void> dispose();
}

class BundledVoiceCoach implements VoiceCoach {
  static const String _manifestAsset = 'assets/voice/manifest.json';
  static const String _assetRoot = 'assets/voice/';

  final AudioPlayer _player = AudioPlayer();
  Map<String, String> _clips = const {};
  String _label = 'Coach';
  String _locale = 'es';
  bool _ready = false;

  /// Serializes playback so a queued cue never has its `setAsset` overtaken by
  /// a later one (stop → setAsset → play is not reentrant).
  Future<void> _queue = Future<void>.value();

  @override
  String get label => _label;

  @override
  String get locale => _locale;

  @override
  bool get ready => _ready;

  Future<void> init() async {
    if (_ready) return;
    try {
      final doc = jsonDecode(await rootBundle.loadString(_manifestAsset)) as Map<String, dynamic>;
      _label = doc['label'] as String? ?? 'Coach';
      _locale = doc['locale'] as String? ?? 'es';
      _clips = (doc['clips'] as Map<String, dynamic>? ?? const {})
          .map((key, value) => MapEntry(key, value as String));
      _ready = _clips.isNotEmpty;
    } catch (error) {
      // A missing pack must never break a workout: the app simply stays silent.
      _ready = false;
      _clips = const {};
      // ignore: avoid_print
      print('Voice pack unavailable: $error');
    }
  }

  String _key(String planId, int week, int day, int? column, int stepIndex) =>
      '$planId|$week|$day|${column ?? 0}|$stepIndex';

  @override
  Future<void> announceStep({
    required String planId,
    required int week,
    required int day,
    required int? column,
    required int stepIndex,
  }) =>
      _playKey(_key(planId, week, day, column, stepIndex));

  @override
  Future<void> announceRest(int seconds) => _playKey('rest|$seconds');

  @override
  Future<void> announceComplete() => _playKey('fixed|complete');

  @override
  Future<void> preview() => _playKey('fixed|preview');

  Future<void> _playKey(String key) {
    final asset = _clips[key];
    if (!_ready || asset == null) return Future<void>.value();
    return _enqueue(() async {
      try {
        await _player.stop();
        await _player.setAsset(_assetRoot + asset);
        unawaited(_player.play());
      } catch (error) {
        // Audio failures are never worth interrupting a workout for.
        // ignore: avoid_print
        print('Voice announcement failed ($key): $error');
      }
    });
  }

  Future<void> _enqueue(Future<void> Function() task) {
    final next = _queue.then((_) => task());
    _queue = next.catchError((_) {});
    return next;
  }

  @override
  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    await _player.dispose();
  }
}
