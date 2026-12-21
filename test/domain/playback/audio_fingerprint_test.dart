import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jump_player/domain/playback/audio_fingerprint.dart';

/// A fake "song": a seeded sequence of 150 ms notes plus a bit of noise.
Int16List _music(int seed, Duration length, {double gain = 1.0}) {
  final rnd = Random(seed);
  final n = length.inMilliseconds * kFingerprintSampleRate ~/ 1000;
  final out = Int16List(n);
  final noteLen = kFingerprintSampleRate * 150 ~/ 1000;
  var f1 = 440.0, f2 = 660.0;
  for (var i = 0; i < n; i++) {
    if (i % noteLen == 0) {
      f1 = 200 + rnd.nextDouble() * 1600;
      f2 = 200 + rnd.nextDouble() * 1600;
    }
    final t = i / kFingerprintSampleRate;
    final v = sin(2 * pi * f1 * t) * 0.5 +
        sin(2 * pi * f2 * t) * 0.3 +
        (rnd.nextDouble() - 0.5) * 0.1;
    out[i] = (v * 9000 * gain).round().clamp(-32768, 32767);
  }
  return out;
}

Int16List _splice(Int16List base, Int16List insert, Duration at) {
  final out = Int16List.fromList(base);
  final start = at.inMilliseconds * kFingerprintSampleRate ~/ 1000;
  out.setRange(start, start + insert.length, insert);
  return out;
}

void main() {
  test('在更长的音频里找到同一段"歌"，误差不超过一帧（25ms）', () {
    final song = _music(1, const Duration(seconds: 20));
    final episode = _splice(_music(2, const Duration(seconds: 90)), song,
        const Duration(milliseconds: 37475));

    final match = findClip(fingerprint(song), fingerprint(episode));

    expect(match, isNotNull);
    expect(
      (match!.offset.inMilliseconds - 37475).abs(),
      lessThanOrEqualTo(25),
      reason: 'found ${match.offset}',
    );
  });

  test('音量不同、叠了别的声音也能找到', () {
    final song = _music(1, const Duration(seconds: 20));
    final quieter = _music(1, const Duration(seconds: 20), gain: 0.6);
    final overlay = _music(9, const Duration(seconds: 20), gain: 0.15);
    final mixed = Int16List(quieter.length);
    for (var i = 0; i < mixed.length; i++) {
      mixed[i] = (quieter[i] + overlay[i]).clamp(-32768, 32767);
    }
    final episode = _splice(_music(3, const Duration(seconds: 60)), mixed,
        const Duration(seconds: 12));

    final match = findClip(fingerprint(song), fingerprint(episode));

    expect(match, isNotNull);
    expect((match!.offset.inMilliseconds - 12000).abs(),
        lessThanOrEqualTo(25));
  });

  test('目标里没有这段"歌"时返回 null', () {
    final song = _music(1, const Duration(seconds: 20));
    final episode = _music(4, const Duration(seconds: 60));

    expect(findClip(fingerprint(song), fingerprint(episode)), isNull);
  });

  test('目标比片段还短时返回 null', () {
    final song = _music(1, const Duration(seconds: 20));
    final episode = _music(1, const Duration(seconds: 5));

    expect(findClip(fingerprint(song), fingerprint(episode)), isNull);
  });

  group('findCommonRun：不事先知道歌是什么，直接找两集里共同的一段', () {
    // 边界只允许往片段里收（宁可听到一点 OP，也不吃掉正片），最多收 150ms。
    void inside(Duration start, Duration length, int startMs, int endMs) {
      final ds = start.inMilliseconds - startMs;
      final de = start.inMilliseconds + length.inMilliseconds - endMs;
      expect(ds, inInclusiveRange(0, 150), reason: 'start off by $ds ms');
      expect(de, inInclusiveRange(-150, 0), reason: 'end off by $de ms');
    }

    Int16List episode(int seed, int lengthMs, Map<int, Int16List> songs) {
      var out = _music(seed, Duration(milliseconds: lengthMs));
      songs.forEach((at, song) =>
          out = _splice(out, song, Duration(milliseconds: at)));
      return out;
    }

    test('两集 OP 位置不同，也能找到各自的起止点', () {
      final op = _music(100, const Duration(seconds: 30));
      final a = episode(1, 120000, {12000: op});
      final b = episode(2, 130000, {41275: op});

      final run = findCommonRun(fingerprint(a), fingerprint(b));

      expect(run, isNotNull);
      inside(run!.aStart, run.length, 12000, 42000);
      inside(run.bStart, run.length, 41275, 71275);
    });

    test('音量不同、叠了别的声音也能找到', () {
      final op = _music(100, const Duration(seconds: 30));
      final quiet = _music(100, const Duration(seconds: 30), gain: 0.5);
      final overlay = _music(7, const Duration(seconds: 30), gain: 0.12);
      final mixed = Int16List(quiet.length);
      for (var i = 0; i < mixed.length; i++) {
        mixed[i] = (quiet[i] + overlay[i]).clamp(-32768, 32767);
      }
      final run = findCommonRun(fingerprint(episode(1, 90000, {5000: op})),
          fingerprint(episode(2, 90000, {33000: mixed})));
      expect(run, isNotNull);
      inside(run!.bStart, run.length, 33000, 63000);
    });

    test('有多段共同内容时返回最长的那段', () {
      final jingle = _music(200, const Duration(seconds: 25));
      final op = _music(100, const Duration(seconds: 40));
      final run = findCommonRun(
          fingerprint(episode(1, 150000, {5000: jingle, 60000: op})),
          fingerprint(episode(2, 150000, {20000: jingle, 90000: op})));
      expect(run, isNotNull);
      inside(run!.aStart, run.length, 60000, 100000);
    });

    test('片头曲中间一个版本少了 0.65 秒（不同片源），前后两截接成一整段', () {
      final op = _music(100, const Duration(seconds: 90));
      // b's copy of the song has 650 ms cut out at 50 s.
      final cutAt = 50000 * kFingerprintSampleRate ~/ 1000;
      final cutLen = 650 * kFingerprintSampleRate ~/ 1000;
      final opCut = Int16List(op.length - cutLen)
        ..setRange(0, cutAt, op)
        ..setRange(cutAt, op.length - cutLen, op, cutAt + cutLen);
      final run = findCommonRun(
          fingerprint(episode(1, 200000, {0: op})),
          fingerprint(episode(2, 200000, {0: opCut})));

      expect(run, isNotNull);
      inside(run!.aStart, run.length, 0, 90000);
      inside(run.bStart, run.bLength, 0, 89350);
    });

    test('两集里到处有静音（指纹全是 0）也不会被当成共同内容', () {
      final op = _music(100, const Duration(seconds: 40));
      Int16List withSilence(Int16List x, List<int> atMs) {
        final out = Int16List.fromList(x);
        for (final at in atMs) {
          final s = at * kFingerprintSampleRate ~/ 1000;
          out.fillRange(s, s + 3 * kFingerprintSampleRate, 0);
        }
        return out;
      }

      final a = withSilence(
          episode(1, 240000, {60000: op}), [5000, 20000, 150000, 200000]);
      final b = withSilence(
          episode(2, 240000, {95000: op}), [10000, 40000, 170000, 220000]);
      final run = findCommonRun(fingerprint(a), fingerprint(b));

      expect(run, isNotNull);
      inside(run!.aStart, run.length, 60000, 100000);
      inside(run.bStart, run.bLength, 95000, 135000);
    });

    test('只有静音是共同的时候返回 null', () {
      Int16List silent(int seed, List<int> atMs) {
        final out = _music(seed, const Duration(seconds: 120));
        for (final at in atMs) {
          final s = at * kFingerprintSampleRate ~/ 1000;
          out.fillRange(s, s + 25 * kFingerprintSampleRate, 0);
        }
        return out;
      }

      expect(
          findCommonRun(fingerprint(silent(1, [10000, 60000])),
              fingerprint(silent(2, [30000, 80000]))),
          isNull);
    });

    test('共同开场 + 7 秒共同静音 + OP：中间的静音接起来，当成一整段', () {
      final logo = _music(300, const Duration(seconds: 25));
      final op = _music(100, const Duration(seconds: 80));
      Int16List ep(int seed, int at) {
        final out = episode(seed, 240000, {at: logo, at + 32000: op});
        final s = (at + 25000) * kFingerprintSampleRate ~/ 1000;
        out.fillRange(s, s + 7 * kFingerprintSampleRate, 0);
        return out;
      }

      final run = findCommonRun(fingerprint(ep(1, 10000)), fingerprint(ep(2, 40000)));
      expect(run, isNotNull);
      inside(run!.aStart, run.length, 10000, 122000);
      inside(run.bStart, run.bLength, 40000, 152000);
    });

    test('片尾曲后面紧跟两集共同的静音时，把静音也包进去', () {
      final ed = _music(101, const Duration(seconds: 40));
      Int16List ep(int seed, int edAt) {
        final out = episode(seed, 180000, {edAt: ed});
        final s = (edAt + 40000) * kFingerprintSampleRate ~/ 1000;
        out.fillRange(s, out.length, 0);
        return out;
      }

      final run = findCommonRun(fingerprint(ep(1, 100000)), fingerprint(ep(2, 120000)));
      expect(run, isNotNull);
      expect(run!.aStart.inMilliseconds - 100000, inInclusiveRange(0, 150));
      // Extends through the silence both share: b's file ends 20 s after its
      // ED, so a's segment reaches 20 s past its own ED.
      expect(run.aStart.inMilliseconds + run.length.inMilliseconds,
          inInclusiveRange(159000, 160000));
    });

    test('OP 中间有 5 秒每集不同的内容（如本集标题卡），且后半段错开 0.65 秒，也接成一整段', () {
      final op = _music(100, const Duration(seconds: 120));
      final cardA = _music(401, const Duration(seconds: 5));
      final cardB = _music(402, const Duration(seconds: 5));
      Int16List withCard(Int16List card, int shiftMs) {
        final at = 80000 * kFingerprintSampleRate ~/ 1000;
        final skip = shiftMs * kFingerprintSampleRate ~/ 1000;
        final out = Int16List(op.length - skip)
          ..setRange(0, op.length - skip, op, 0)
          ..setRange(at + skip, op.length - skip, op, at + 2 * skip);
        out.setRange(at, at + card.length, card);
        return out;
      }

      final run = findCommonRun(
          fingerprint(episode(1, 300000, {10000: withCard(cardA, 0)})),
          fingerprint(episode(2, 300000, {10000: withCard(cardB, 650)})));
      expect(run, isNotNull);
      inside(run!.aStart, run.length, 10000, 130000);
      inside(run.bStart, run.bLength, 10000, 129350);
    });

    test('共同部分短于最小长度（默认 20 秒）时返回 null', () {
      final short = _music(100, const Duration(seconds: 10));
      expect(
          findCommonRun(fingerprint(episode(1, 60000, {5000: short})),
              fingerprint(episode(2, 60000, {20000: short}))),
          isNull);
    });

    test('完全不相干的两段返回 null；两段都是静音也返回 null', () {
      expect(
          findCommonRun(fingerprint(_music(1, const Duration(seconds: 60))),
              fingerprint(_music(2, const Duration(seconds: 60)))),
          isNull);
      expect(findCommonRun(fingerprint(Int16List(480000)),
              fingerprint(Int16List(480000))),
          isNull);
    });
  });
}
