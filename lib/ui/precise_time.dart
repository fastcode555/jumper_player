/// "m:ss.s" (or "h:mm:ss.s") with 0.1 s precision, e.g. 90250 -> "1:30.3".
String formatPreciseMs(int ms) {
  final tenths = (ms / 100).round();
  final totalSeconds = tenths ~/ 10;
  final h = totalSeconds ~/ 3600;
  final m = (totalSeconds ~/ 60) % 60;
  final s = totalSeconds % 60;
  final ss = '${s.toString().padLeft(2, '0')}.${tenths % 10}';
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

/// Parses "ss.s", "m:ss.s" or "h:mm:ss.s" (fraction optional, up to ms) into
/// milliseconds; null if malformed.
int? parsePreciseMs(String input) {
  final parts = input.trim().split(':');
  if (parts.isEmpty || parts.length > 3) return null;
  final secs = double.tryParse(parts.last);
  if (secs == null || secs < 0) return null;
  var ms = (secs * 1000).round();
  var mult = 60000;
  for (var i = parts.length - 2; i >= 0; i--) {
    final v = int.tryParse(parts[i]);
    if (v == null || v < 0) return null;
    ms += v * mult;
    mult *= 60;
  }
  return ms;
}
