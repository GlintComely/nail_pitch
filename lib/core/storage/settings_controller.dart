import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/app_settings.dart';
import '../theme/acoustic_theme.dart';

/// Persists [AppSettings] in SharedPreferences and applies system-level toggles
/// such as screen wakelock.
class SettingsController extends ChangeNotifier {
  SettingsController();

  static const _storageKey = 'nail_pitch_settings_v1';

  SharedPreferences? _prefs;
  AppSettings _settings = const AppSettings();

  AppSettings get settings => _settings;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final raw = _prefs?.getString(_storageKey);
    _settings = AppSettings.fromJsonString(raw);
    await _applyWakelock(_settings.keepScreenOn);
    notifyListeners();
  }

  Future<void> update(AppSettings next) async {
    final wakelockChanged = next.keepScreenOn != _settings.keepScreenOn;
    _settings = next;
    notifyListeners();
    if (wakelockChanged) {
      await _applyWakelock(_settings.keepScreenOn);
    }
    await _prefs?.setString(_storageKey, _settings.toJsonString());
  }

  Future<void> setTheme(AppThemePreset preset) {
    return update(_settings.copyWith(themePreset: preset));
  }

  Future<void> resetDefaults() {
    return update(const AppSettings());
  }

  Future<void> _applyWakelock(bool enabled) async {
    try {
      await WakelockPlus.toggle(enable: enabled);
    } catch (_) {
      // Safe fallback in unit tests or unsupported environments.
    }
  }
}
