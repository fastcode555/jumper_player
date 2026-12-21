import 'package:flutter_test/flutter_test.dart';
import 'package:jump_player/ui/precise_time.dart';

void main() {
  test('format', () {
    expect(formatPreciseMs(0), '0:00.0');
    expect(formatPreciseMs(90250), '1:30.3');
    expect(formatPreciseMs(3725400), '1:02:05.4');
  });

  test('parse', () {
    expect(parsePreciseMs('1:30.25'), 90250);
    expect(parsePreciseMs('95.5'), 95500);
    expect(parsePreciseMs('1:02:05.4'), 3725400);
    expect(parsePreciseMs('1:xx'), isNull);
    expect(parsePreciseMs(''), isNull);
  });
}
