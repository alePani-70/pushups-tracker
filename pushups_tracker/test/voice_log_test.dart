import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/services/voice_log.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await VoiceLog.clear();
  });

  test('keeps the last cues, newest first, with their detail', () async {
    await VoiceLog.add('cue', 'couch_to_5k|1|0|0|9 · clip clips/x.mp3');
    await VoiceLog.add('FAIL', 'couch_to_5k|1|0|0|9 · did not start · playing=false · idle');

    final entries = VoiceLog.entries();
    expect(entries.length, 2);
    expect(entries.first.event, 'FAIL');
    expect(entries.first.detail, contains('did not start'));
    expect(VoiceLog.dump(), contains('cue · couch_to_5k|1|0|0|9'));
    expect(VoiceLog.dump().split('\n').first, matches(RegExp(r'^\d\d:\d\d:\d\d  ')));
  });

  test('is a ring buffer and clears', () async {
    for (var i = 0; i < VoiceLog.maxEntries + 10; i++) {
      await VoiceLog.add('cue', 'step $i');
    }
    expect(VoiceLog.entries().length, VoiceLog.maxEntries);
    expect(VoiceLog.entries().first.detail, 'step ${VoiceLog.maxEntries + 9}');

    await VoiceLog.clear();
    expect(VoiceLog.entries(), isEmpty);
  });
}
