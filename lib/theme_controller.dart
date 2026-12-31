import 'package:flutter/material.dart';

import 'store.dart';

/// Persists the appearance choice as authenticated ciphertext using the
/// existing SQLCipher-derived private-settings key. No database schema change.
class AppThemeController {
  AppThemeController._();

  static final ValueNotifier<ThemeMode> mode =
      ValueNotifier<ThemeMode>(ThemeMode.system);

  static const _settingName = 'appearance_theme_mode';

  static Future<void> load(Store store) async {
    try {
      final saved = await store.readEncryptedPrivateSetting(_settingName);
      mode.value = switch (saved) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } catch (_) {
      // A theme preference must never prevent access to the financial app.
      mode.value = ThemeMode.system;
    }
  }

  static Future<void> setMode(Store store, ThemeMode value) async {
    final encoded = switch (value) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    await store.writeEncryptedPrivateSetting(_settingName, encoded);
    mode.value = value;
  }
}
