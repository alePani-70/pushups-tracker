import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/services/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('defaults to system and persists the pinned choice', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = AppSettings();
    await settings.load();
    expect(settings.theme, ThemeSetting.system);

    await settings.setTheme(ThemeSetting.dark);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('settings.themeMode'), 'dark');

    final reloaded = AppSettings();
    await reloaded.load();
    expect(reloaded.theme, ThemeSetting.dark);
  });

  test('unknown stored values fall back to system; reset clears the key', () async {
    SharedPreferences.setMockInitialValues({'settings.themeMode': 'neon'});
    final settings = AppSettings();
    await settings.load();
    expect(settings.theme, ThemeSetting.system);

    await settings.setTheme(ThemeSetting.light);
    await settings.reset();
    expect(settings.theme, ThemeSetting.system);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('settings.themeMode'), isNull);
  });

  test('setTheme notifies listeners (MaterialApp rebuilds)', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = AppSettings();
    await settings.load();
    var changes = 0;
    settings.addListener(() => changes++);

    await settings.setTheme(ThemeSetting.light);
    expect(changes, 1);
    await settings.setTheme(ThemeSetting.light);
    expect(changes, 2, reason: 'the pinned value itself still notifies, no-op guard is optional');
  });
}
