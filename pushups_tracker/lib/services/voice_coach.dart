import 'dart:async';
import 'dart:convert';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:just_audio/just_audio.dart';

import 'voice_log.dart';

/// Key of a step's clip in `assets/voice/manifest.json`:
/// `planId|week|day|column|stepIndex`, with the 0-based [day] and column 0 on
/// column-less plans. The Konatus Watch payload uses the same keys.
String voiceClipKey({
  required String planId,
  required int week,
  required int day,
  required int? column,
  required int stepIndex,
}) =>
    '$planId|$week|$day|${column ?? 0}|$stepIndex';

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
  /// Two-note chime played when a cue's clip is missing or won't play.
  static const String _failsafeAsset = 'assets/voice/failsafe.mp3';
  /// Extra time past the clip's length before a cue counts as stuck.
  static const Duration _stuckGrace = Duration(seconds: 3);
  static const Duration _unknownLength = Duration(seconds: 4);

  // We request/release audio focus ourselves instead of letting just_audio do
  // it inside play(): just_audio skips playback entirely when
  // audioSession.setActive(true) returns false. Android 15+ denies audio focus
  // to apps that are not in the foreground (screen off, or another app like a
  // music player is on top), which used to turn every cue after the first one
  // into silence. Now a denied focus is logged and the cue plays anyway.
  final AudioPlayer _player = AudioPlayer(handleAudioSessionActivation: false);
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
      unawaited(VoiceLog.add('pack', '${_clips.length} clips · $_label'));
    } catch (error) {
      unawaited(VoiceLog.add('pack missing', '$error'));
      // A missing pack must never break a workout: cues fall back to the chime.
      _ready = false;
      _clips = const {};
      // ignore: avoid_print
      print('Voice pack unavailable: $error');
    }
  }

  /// Announcements are short spoken cues. Ask for a *transient* focus, not the
  /// permanent one `just_audio`'s default music session requests: Android makes
  /// the music/podcast pause for the cue and tells it to resume when the focus
  /// is handed back in [_finishCue]. We never keep the focus between cues, so
  /// the main audio always comes back.
  Future<void> _configureSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration(
        avAudioSessionCategory: AVAudioSessionCategory.playback,
        avAudioSessionMode: AVAudioSessionMode.spokenAudio,
        androidAudioAttributes: AndroidAudioAttributes(
          contentType: AndroidAudioContentType.speech,
          usage: AndroidAudioUsage.assistanceNavigationGuidance,
        ),
        androidAudioFocusGainType: AndroidAudioFocusGainType.gainTransient,
        androidWillPauseWhenDucked: false,
      ));
      unawaited(VoiceLog.add('session', 'configured'));
    } catch (error) {
      unawaited(VoiceLog.add('session failed', '$error'));
      // No audio session (tests, unsupported platform): cues still play.
      // ignore: avoid_print
      print('Audio session unavailable: $error');
    }
  }

  bool _hasFocus = false;

  /// Asks for the transient focus (pauses music/podcasts while a cue speaks).
  /// Returns false when Android denies it (for example the app is not in the
  /// foreground on Android 15+); callers still play the cue in that case.
  Future<bool> _activateFocus() async {
    try {
      final session = await AudioSession.instance;
      final granted = await session.setActive(true);
      _hasFocus = granted;
      return granted;
    } catch (_) {
      _hasFocus = false;
      return false;
    }
  }

  /// Abandons the audio focus so whatever was playing (music, a podcast)
  /// resumes.
  Future<bool> _releaseFocus() async {
    if (!_hasFocus) return false;
    _hasFocus = false;
    try {
      final session = await AudioSession.instance;
      return await session.setActive(false);
    } catch (_) {
      return false;
    }
  }

  String _key(String planId, int week, int day, int? column, int stepIndex) =>
      voiceClipKey(planId: planId, week: week, day: day, column: column, stepIndex: stepIndex);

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
  Future<void> preview() => _playKey('fixed|preview', failsafe: false);

  Future<void> _playKey(String key, {bool failsafe = true}) {
    final asset = _ready ? _clips[key] : null;
    unawaited(VoiceLog.add('cue', '$key · clip ${asset ?? 'none (chime)'}'));
    if (asset == null && !failsafe) return Future<void>.value();
    return _enqueue(() => _runCue(key, asset, failsafe: failsafe));
  }

  /// Plays one cue. When the clip is missing ([asset] is null) or playback
  /// fails, the failsafe chime takes its place, so a segment change is never
  /// silent.
  Future<void> _runCue(String key, String? asset, {required bool failsafe}) async {
    final mine = _cue + 1;
    _cue = mine;
    var settled = false;

    Future<void> finish() async {
      if (settled) return;
      settled = true;
      if (_cue == mine) await _finishCue();
    }

    // The cue couldn't be spoken: log it, play the chime in its place, and get
    // the music back either way.
    Future<void> failed(String why) async {
      if (settled || _cue != mine) return;
      settled = true;
      // ignore: avoid_print
      print('Voice announcement failed ($key): $why');
      unawaited(VoiceLog.add(
          'FAIL', '$key · $why · playing=${_player.playing} · ${_player.processingState.name}'));
      if (failsafe) {
        try {
          await _player.stop();
          await _activateFocus(); // best effort; the chime plays even if denied
          await _player.setAsset(_failsafeAsset);
          await _player.play();
          unawaited(VoiceLog.add('chime', key));
        } catch (error) {
          // ignore: avoid_print
          print('Failsafe chime failed ($key): $error');
        }
      }
      if (_cue == mine) await _finishCue();
    }

    try {
      await _player.stop();
      if (asset == null) {
        await failed('no clip');
        return;
      }
      await _player.setAsset(_assetRoot + asset);
      if (_cue != mine) return;
      unawaited(VoiceLog.add('loaded', '$key · ${_player.duration?.inMilliseconds ?? 0} ms'));
      final focused = await _activateFocus();
      if (_cue != mine) {
        await _releaseFocus();
        return;
      }
      unawaited(VoiceLog.add(
          'focus', '$key · ${focused ? 'granted' : 'denied (playing anyway)'}'));
      unawaited(_player.play().then((_) => finish(), onError: (Object error) => failed('$error')));
      // `play()` reports "playing" as soon as it is asked; if the player never
      // actually gets going, fail over to the chime. Check that it really started.
      Timer(const Duration(milliseconds: 1500), () {
        if (settled || _cue != mine) return;
        if (_player.playing) {
          unawaited(VoiceLog.add('started', key));
        } else {
          unawaited(failed('did not start'));
        }
      });
      // A clip that never finishes would leave the music paused: after its
      // length plus a grace period, treat it as failed too.
      final length = _player.duration ?? _unknownLength;
      Timer(length + _stuckGrace, () {
        if (settled || _cue != mine) return;
        unawaited(failed('stalled'));
      });
    } catch (error) {
      await failed('$error');
    }
  }

  /// The cue is over (played, failed or cut off): stop the player (back to
  /// idle) and hand the audio focus back.
  Future<void> _finishCue() async {
    try {
      await _player.stop();
    } catch (_) {}
    final released = await _releaseFocus();
    unawaited(VoiceLog.add('done', released ? 'focus released' : 'focus release failed'));
  }

  Future<void> _enqueue(Future<void> Function() task) {
    final next = _queue.then((_) => task());
    _queue = next.catchError((_) {});
    return next;
  }

  @override
  Future<void> stop() async {
    _cue++;
    unawaited(VoiceLog.add('stopped'));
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
