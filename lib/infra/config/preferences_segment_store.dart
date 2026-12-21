import 'dart:convert';

import 'package:jump_player/domain/playback/skip_segment.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Per-episode skip segments, keyed by the episode's file path.
class PreferencesSegmentStore {
  static const String _key = 'episode_skip_segments_v1';

  /// Detection history written before segments carried an `auto` flag.
  static const String _legacyAnalyzedKey = 'auto_detect_analyzed_v1';

  Future<Map<String, List<SkipSegment>>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    Map<String, List<SkipSegment>> segments;
    try {
      final map = raw == null
          ? const <String, dynamic>{}
          : jsonDecode(raw) as Map<String, dynamic>;
      segments = map.map((k, v) => MapEntry(
            k,
            (v as List)
                .map((e) => SkipSegment.fromJson(e as List<dynamic>))
                .toList(),
          ));
    } catch (_) {
      segments = {};
    }

    // One-time migration: segments saved for episodes that the first
    // version of automatic detection analyzed came from detection, so mark
    // them auto and let improved detection replace them.
    final legacy = prefs.getStringList(_legacyAnalyzedKey);
    if (legacy != null) {
      final detected = legacy.toSet();
      segments = segments.map((path, list) => MapEntry(
            path,
            detected.contains(path)
                ? [
                    for (final s in list)
                      SkipSegment(s.startMs, s.endMs, auto: true),
                  ]
                : list,
          ));
      await save(segments);
      await prefs.remove(_legacyAnalyzedKey);
    }
    return segments;
  }

  Future<void> save(Map<String, List<SkipSegment>> segments) async {
    final prefs = await SharedPreferences.getInstance();
    final map = segments.map(
        (k, v) => MapEntry(k, v.map((s) => s.toJson()).toList()));
    await prefs.setString(_key, jsonEncode(map));
  }
}
