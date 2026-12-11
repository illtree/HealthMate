import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/database/providers.dart';
import 'package:healthmate/shared/theme/app_theme.dart';

class _FakePrefsStore implements AppPrefsStore {
  final Map<String, String> _data;

  _FakePrefsStore([Map<String, String>? initial]) : _data = {...?initial};

  @override
  Future<void> delete(String key) async => _data.remove(key);

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }
}

void main() {
  group('AppTheme & ThemeModeNotifier', () {
    test('light and dark themes expose matching brightness', () {
      final light = AppTheme.light();
      final dark = AppTheme.dark();
      expect(light.brightness, Brightness.light);
      expect(dark.brightness, Brightness.dark);
      expect(light.colorScheme.brightness, Brightness.light);
      expect(dark.colorScheme.brightness, Brightness.dark);
    });

    test('AppThemePreference maps to Flutter ThemeMode', () {
      expect(AppThemePreference.system.themeMode, ThemeMode.system);
      expect(AppThemePreference.light.themeMode, ThemeMode.light);
      expect(AppThemePreference.dark.themeMode, ThemeMode.dark);
    });

    test('ThemeModeNotifier defaults to system and persists changes', () async {
      final store = _FakePrefsStore();
      final notifier = ThemeModeNotifier(store);
      await Future<void>.delayed(Duration.zero);
      expect(notifier.state, AppThemePreference.system);

      await notifier.setTheme(AppThemePreference.dark);
      expect(notifier.state, AppThemePreference.dark);
      expect(await store.read('healthmate_theme_mode'), 'dark');

      final reloaded = ThemeModeNotifier(store);
      await Future<void>.delayed(Duration.zero);
      expect(reloaded.state, AppThemePreference.dark);
    });
  });
}
