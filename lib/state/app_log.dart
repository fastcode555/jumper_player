import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// In-app log shown in the console panel (and echoed to the debug console),
/// so what restore / detection / skipping did can be checked while using
/// the app.
class AppLog extends StateNotifier<List<String>> {
  AppLog() : super(const []);

  static const maxLines = 2000;

  void add(String message) {
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final line = '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.'
        '${t.millisecond.toString().padLeft(3, '0')} $message';
    debugPrint('[log] $line');
    if (!mounted) return;
    final next = [...state, line];
    state = next.length > maxLines
        ? next.sublist(next.length - maxLines)
        : next;
  }

  void clear() => state = const [];
}

final appLogProvider =
    StateNotifierProvider<AppLog, List<String>>((ref) => AppLog());
