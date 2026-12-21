import 'package:shared_preferences/shared_preferences.dart';

/// Episodes already run through automatic OP/ED detection, so reopening a
/// folder doesn't re-analyze them (or re-add segments the user deleted).
class PreferencesDetectStore {
  // v2: detection learned to join pieces split by small cuts between
  // releases, so episodes analyzed by v1 get analyzed again.
  static const String _key = 'auto_detect_analyzed_v2';

  Future<Set<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_key) ?? const []).toSet();
  }

  Future<void> save(Set<String> paths) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, paths.toList());
  }
}
