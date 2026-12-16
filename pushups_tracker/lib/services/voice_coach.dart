import 'dart:async';
import 'dart:convert';

import 'package:audio_session/audio_session.dart';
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

  /// Bumped whenever a cue starts or is cut off, so a clip that ended only
  /// releases the audio focus if nothing else has taken over since.
  int _cue = 0;

  @override
  String get label => _label;

  @override
  String get locale => _locale;

  @override
  bool get ready => _ready;

  Future<void> init() async {
    if (_ready) return;
    await _configureSession();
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

  /// Announcements are short spoken cues: request the focus the way a
  /// navigation app does (transient, other apps may duck) instead of
  /// `just_audio`'s default music session, which asks for permanent focus.
  /// The focus is released in [_finishCue] when the clip ends, which is what
  /// makes music/podcasts come back.
  Future<void> _configureSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration(
        avAudioSessionCategory: AVAudioSessionCategory.playback,
        avAudioSessionCategoryOptions: AVAudioSessionCategoryOptions.duckOthers,
        avAudioSessionMode: AVAudioSessionMode.spokenAudio,
        androidAudioAttributes: AndroidAudioAttributes(
          contentType: AndroidAudioContentType.speech,
          usage: AndroidAudioUsage.assistanceNavigationGuidance,
        ),
        androidAudioFocusGainType: AndroidAudioFocusGainType.gainTransientMayDuck,
        androidWillPauseWhenDucked: false,
      ));
    } catch (error) {
      // No audio session (tests, unsupported platform): cues still play.
      // ignore: avoid_print
      print('Audio session unavailable: $error');
    }
  }

  /// Abandons the audio focus so whatever was playing (music, a podcast)
  /// comes back to full volume or resumes.
  Future<void> _releaseFocus() async {
    try {
      final session = await AudioSession.instance;
      await session.setActive(false);
    } catch (_) {}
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
        _cue++;
        final mine = _cue;
        await _player.stop();
        await _player.setAsset(_assetRoot + asset);
        unawaited(_player.play().then((_) {
          if (_cue == mine) return _finishCue();
        }));
      } catch (error) {
        // Audio failures are never worth interrupting a workout for.
        // ignore: avoid_print
        print('Voice announcement failed ($key): $error');
      }
    });
  }

  /// The clip finished on its own: stop the player (back to idle) and hand the
  /// audio focus back.
  Future<void> _finishCue() async {
    try {
      await _player.stop();
    } catch (_) {}
    await _releaseFocus();
  }

  Future<void> _enqueue(Future<void> Function() task) {
    final next = _queue.then((_) => task());
    _queue = next.catchError((_) {});
    return next;
  }

  @override
  Future<void> stop() async {
    _cue++;
    try {
      await _player.stop();
    } catch (_) {}
    await _releaseFocus();
  }

  @override
  Future<void> dispose() async {
    await _player.dispose();
  }
}
