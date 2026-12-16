import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The bundled voice pack must cover every set/segment of every bundled plan,
/// and every manifest entry must point at a real audio file. A missing clip is
/// silent at runtime, so only this test catches a stale pack after a plan edit.
void main() {
  late Map<String, dynamic> manifest;
  late Map<String, String> clips;

  setUpAll(() {
    manifest = jsonDecode(File('assets/voice/manifest.json').readAsStringSync()) as Map<String, dynamic>;
    clips = (manifest['clips'] as Map<String, dynamic>).map((k, v) => MapEntry(k, v as String));
  });

  test('manifest describes a bundled Spanish voice and the sample phrase', () {
    expect(manifest['voice'], isA<String>());
    expect(manifest['label'], isNotEmpty);
    expect(manifest['locale'], startsWith('es'));
    expect(clips.keys, contains('fixed|preview'));
    expect(clips.keys, contains('fixed|complete'));
    expect(clips.length, greaterThan(300));
  });

  test('every plan step has an announcement and every file exists', () {
    final missingKeys = <String>[];
    final missingFiles = <String>[];
    final plans = jsonDecode(File('assets/plans/manifest.json').readAsStringSync()) as Map<String, dynamic>;

    void checkPath(String path) {
      if (!File('assets/voice/$path').existsSync() && !missingFiles.contains(path)) {
        missingFiles.add(path);
      }
    }

    for (final entry in (plans['plans'] as List).cast<Map<String, dynamic>>()) {
      final plan = jsonDecode(File('assets/plans/${entry['file']}').readAsStringSync()) as Map<String, dynamic>;
      final id = plan['id'] as String;
      for (final week in (plan['weeks'] as List).cast<Map<String, dynamic>>()) {
        final weekNumber = week['week'] as int;
        final columnCount = (week['columnLabels'] as List?)?.length ?? 0;
        final columns = columnCount == 0 ? [0] : [for (var c = 1; c <= columnCount; c++) c];
        final days = (week['days'] as List).cast<Map<String, dynamic>>();
        for (var day = 0; day < days.length; day++) {
          final steps = (days[day]['steps'] as List).cast<Map<String, dynamic>>();
          for (final column in columns) {
            for (var step = 0; step < steps.length; step++) {
              final key = '$id|$weekNumber|$day|$column|$step';
              final path = clips[key];
              if (path == null) {
                missingKeys.add(key);
              } else {
                checkPath(path);
              }
            }
          }
        }
      }
    }

    expect(missingKeys, isEmpty, reason: 'plans edited without regenerating the voice pack?');
    expect(missingFiles, isEmpty, reason: 'manifest points at clips that are not bundled');
  });

  test('every rest duration and session line has a clip', () {
    final restSeconds = <int>{};
    final plans = jsonDecode(File('assets/plans/manifest.json').readAsStringSync()) as Map<String, dynamic>;
    for (final entry in (plans['plans'] as List).cast<Map<String, dynamic>>()) {
      final plan = jsonDecode(File('assets/plans/${entry['file']}').readAsStringSync()) as Map<String, dynamic>;
      if (plan['kind'] != 'strength_sets') continue;
      for (final week in (plan['weeks'] as List).cast<Map<String, dynamic>>()) {
        for (final day in (week['days'] as List).cast<Map<String, dynamic>>()) {
          final seconds = day['restSeconds'] as int?;
          if (seconds != null) restSeconds.add(seconds);
        }
      }
    }
    for (final seconds in restSeconds) {
      expect(clips.keys, contains('rest|$seconds'), reason: 'missing rest clip for $seconds s');
      expect(File('assets/voice/${clips['rest|$seconds']}').existsSync(), isTrue);
    }
  });

  test('all referenced clips are non-empty audio files', () {
    final paths = clips.values.toSet();
    var total = 0;
    for (final path in paths) {
      final file = File('assets/voice/$path');
      expect(file.lengthSync(), greaterThan(1000), reason: path);
      total += file.lengthSync();
    }
    expect(total, greaterThan(1 * 1000 * 1000));
  });

  testWidgets('every referenced clip is in the Flutter asset bundle', (tester) async {
    final assets = (await AssetManifest.loadFromAssetBundle(rootBundle))
        .listAssets()
        .toSet();
    final missing = <String>[];
    for (final path in clips.values.toSet()) {
      final asset = 'assets/voice/$path';
      if (!assets.contains(asset)) missing.add(asset);
    }
    expect(
      missing,
      isEmpty,
      reason:
          'pubspec.yaml must list assets/voice/clips/ (or every clip) or the '
          'APK ships a manifest that points at missing audio',
    );
  });

  testWidgets('the failsafe chime ships in the asset bundle', (tester) async {
    final assets = (await AssetManifest.loadFromAssetBundle(rootBundle))
        .listAssets()
        .toSet();
    expect(assets, contains('assets/voice/failsafe.mp3'));
    expect(File('assets/voice/failsafe.mp3').lengthSync(), greaterThan(1000));
  });
}
