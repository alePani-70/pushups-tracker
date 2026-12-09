import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/services/update_service.dart';

void main() {
  group('version comparison', () {
    test('orders dotted versions numerically', () {
      expect(isNewerVersion('1.0.0', 'v1.1.0'), isTrue);
      expect(isNewerVersion('1.9.9', 'v1.10.0'), isTrue);
      expect(isNewerVersion('1.10.0', 'v1.9.9'), isFalse);
      expect(isNewerVersion('1.1.0', '1.1.0'), isFalse);
      expect(isNewerVersion('1.1.0', 'v1.1.0+3'), isFalse);
      expect(isNewerVersion('1.0.0+1', 'v1.0.1'), isTrue);
    });

    test('rejects malformed versions instead of guessing', () {
      expect(AppVersion.tryParse('nightly'), isNull);
      expect(AppVersion.tryParse('1.x.0'), isNull);
      expect(isNewerVersion('1.0.0', 'not-a-version'), isFalse);
      expect(isNewerVersion('nope', 'v9.0.0'), isFalse);
      expect(AppVersion.tryParse('v2').toString(), '2.0.0');
    });
  });

  group('GitHub release check', () {
    Map<String, dynamic> release({
      String tag = 'v1.1.0',
      List<Map<String, dynamic>>? assets,
      String body = '## New\n- Coach voice',
    }) =>
        {
          'tag_name': tag,
          'name': 'Konatus $tag',
          'body': body,
          'html_url': 'https://github.com/alePani-70/pushups-tracker/releases/tag/$tag',
          'published_at': '2026-12-09T12:00:00Z',
          'draft': false,
          'prerelease': false,
          'assets': assets ??
              [
                {
                  'name': 'konatus-$tag-universal.apk',
                  'size': 62900000,
                  'browser_download_url':
                      'https://github.com/alePani-70/pushups-tracker/releases/download/$tag/universal.apk',
                },
                {
                  'name': 'konatus-$tag-arm64-v8a.apk',
                  'size': 24000000,
                  'browser_download_url':
                      'https://github.com/alePani-70/pushups-tracker/releases/download/$tag/arm64.apk',
                },
              ],
        };

    UpdateService serviceFor(Object payload, {String current = '1.0.0'}) => UpdateService(
          fetchJson: (uri) async => jsonEncode(payload),
          versionProvider: () async => current,
        );

    test('picks the arm64 APK and exposes the release notes', () async {
      final info = (await serviceFor(release()).check())!;
      expect(info.version, '1.1.0');
      expect(info.tag, 'v1.1.0');
      expect(info.apkName, contains('arm64-v8a'));
      expect(info.apkBytes, 24000000);
      expect(info.notes, contains('Coach voice'));
      expect(info.sizeLabel, '22.9 MB');
    });

    test('returns null when the app is already up to date', () async {
      expect(await serviceFor(release(tag: 'v1.0.0')).check(), isNull);
      expect(await serviceFor(release(tag: 'v0.9.9')).check(), isNull);
    });

    test('skips drafts/prereleases and releases without an APK', () async {
      expect(await serviceFor({...release(), 'draft': true}).check(), isNull);
      expect(await serviceFor({...release(), 'prerelease': true}).check(), isNull);
      expect(
        () => serviceFor(release(assets: const [])).check(),
        throwsA(isA<UpdateException>()),
      );
    });

    test('falls back to any APK when no arm64/universal asset exists', () async {
      final info = (await serviceFor(release(assets: [
        {
          'name': 'konatus-v1.1.0-x86_64.apk',
          'size': 20000000,
          'browser_download_url': 'https://example.com/x86.apk',
        },
      ])).check())!;
      expect(info.apkName, 'konatus-v1.1.0-x86_64.apk');
    });
  });
}
