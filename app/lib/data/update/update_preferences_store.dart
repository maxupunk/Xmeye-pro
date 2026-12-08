import 'package:shared_preferences/shared_preferences.dart';

/// Estado persistido do atualizador: versão que o usuário optou por pular e
/// horário da última verificação automática.
class UpdatePreferencesStore {
  static const String _skippedVersionKey = 'xmeye_update_skipped_version_v1';
  static const String _lastCheckKey = 'xmeye_update_last_check_ms_v1';

  Future<String?> skippedVersion() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      return prefs.getString(_skippedVersionKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> setSkippedVersion(String? version) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      if (version == null) {
        await prefs.remove(_skippedVersionKey);
      } else {
        await prefs.setString(_skippedVersionKey, version);
      }
    } catch (_) {}
  }

  Future<DateTime?> lastCheck() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final int? ms = prefs.getInt(_lastCheckKey);
      return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    } catch (_) {
      return null;
    }
  }

  Future<void> markChecked(DateTime when) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_lastCheckKey, when.millisecondsSinceEpoch);
    } catch (_) {}
  }
}
