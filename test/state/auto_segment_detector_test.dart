import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/library/library_models.dart';
import 'package:jump_player/domain/playback/audio_fingerprint.dart';
import 'package:jump_player/domain/playback/audio_pcm_source.dart';
import 'package:jump_player/domain/playback/skip_segment.dart';
import 'package:jump_player/state/auto_segment_detector.dart';
import 'package:jump_player/state/segment_sync.dart';
import 'package:jump_player/state/skip_segment_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _sr = kFingerprintSampleRate;

Int16List _music(int seed, int ms) {
  final rnd = Random(seed);
  final n = ms * _sr ~/ 1000;
  final out = Int16List(n);
  var f1 = 440.0, f2 = 660.0;
  for (var i = 0; i < n; i++) {
    if (i % (_sr * 150 ~/ 1000) == 0) {
      f1 = 200 + rnd.nextDouble() * 1600;
      f2 = 200 + rnd.nextDouble() * 1600;
    }
    final t = i / _sr;
    out[i] = ((sin(2 * pi * f1 * t) * 0.5 +
                sin(2 * pi * f2 * t) * 0.3 +
                (rnd.nextDouble() - 0.5) * 0.1) *
            9000)
        .round();
  }
  return out;
}

final _op = _music(100, 30000);
final _ed = _music(101, 25000);

/// A 4-minute episode with the OP at [opMs] and the ED at [edMs].
Int16List _episode(int seed, {required int opMs, required int edMs}) {
  final out = _music(seed, 240000);
  out.setRange(opMs * _sr ~/ 1000, opMs * _sr ~/ 1000 + _op.length, _op);
  out.setRange(edMs * _sr ~/ 1000, edMs * _sr ~/ 1000 + _ed.length, _ed);
  return out;
}

class _FakePcm implements AudioPcmSource {
  _FakePcm(this.files);
  final Map<String, Int16List> files;
  int decodes = 0;

  @override
  Future<Duration> probeDuration(String path) async =>
      Duration(milliseconds: files[path]!.length * 1000 ~/ _sr);

  @override
  Future<Int16List> decode(String path, Duration start, Duration length) async {
    decodes++;
    final a = files[path]!;
    final s = min(a.length, start.inMilliseconds * _sr ~/ 1000);
    final e = min(a.length, s + length.inMilliseconds * _sr ~/ 1000);
    return Int16List.sublistView(a, s, e);
  }
}

Series _series(List<String> names) => Series(name: 's', rootPath: '/s', groups: [
      SeriesGroup(title: '某番', dirPath: '/s', episodes: [
        for (final n in names) Episode(path: '/s/$n', fileName: n),
      ]),
    ]);

/// Boundaries may only be pulled inward (never eat into the episode), by at
/// most 150 ms.
void _inside(SkipSegment s, int startMs, int endMs) {
  expect(s.startMs - startMs, inInclusiveRange(0, 150), reason: '$s');
  expect(s.endMs - endMs, inInclusiveRange(-150, 0), reason: '$s');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakePcm pcm;
  late ProviderContainer c;
  final files = {
    '/s/01.mp4': _episode(1, opMs: 10000, edMs: 200000),
    '/s/02.mp4': _episode(2, opMs: 47325, edMs: 191050),
    '/s/03.mp4': _episode(3, opMs: 0, edMs: 210000),
  };

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    pcm = _FakePcm(files);
    c = ProviderContainer(overrides: [
      audioPcmSourceProvider.overrideWithValue(pcm),
    ]);
  });
  tearDown(() => c.dispose());

  SkipSegmentsController segs() => c.read(skipSegmentsProvider.notifier);
  AutoSegmentDetector detector() =>
      c.read(autoSegmentDetectorProvider.notifier);

  test('不用标记：每集的 OP 和 ED 都被自动找出来', () async {
    await detector()
        .analyzeSeries(_series(['01.mp4', '02.mp4', '03.mp4']));

    final e1 = segs().segmentsFor('/s/01.mp4');
    final e2 = segs().segmentsFor('/s/02.mp4');
    final e3 = segs().segmentsFor('/s/03.mp4');
    expect([e1.length, e2.length, e3.length], [2, 2, 2]);
    _inside(e1[0], 10000, 40000);
    _inside(e1[1], 200000, 225000);
    _inside(e2[0], 47325, 77325);
    _inside(e2[1], 191050, 216050);
    _inside(e3[0], 0, 30000);
    _inside(e3[1], 210000, 235000);

    final st = c.read(autoSegmentDetectorProvider);
    expect(st.running, isFalse);
    expect(st.found, 6);
  });

  test('手动标过的片段不被覆盖，没冲突的照样补上', () async {
    await segs().add('/s/02.mp4', const SkipSegment(47000, 80000));
    await detector()
        .analyzeSeries(_series(['01.mp4', '02.mp4', '03.mp4']));
    final e2 = segs().segmentsFor('/s/02.mp4');
    expect(e2.first, const SkipSegment(47000, 80000));
    expect(e2.length, 2);
    _inside(e2[1], 191050, 216050);
  });

  test('识别出的片段带自动标记', () async {
    await detector().analyzeSeries(_series(['01.mp4', '02.mp4']));
    expect(segs().segmentsFor('/s/01.mp4').every((s) => s.auto), isTrue);
  });

  test('同一集的两个版本（重复文件）互相比对的结果不采用', () async {
    // 02.mp4 and 02b.mp4 are the same episode from two releases.
    pcm.files['/s/02b.mp4'] = Int16List.fromList(files['/s/02.mp4']!);
    addTearDown(() => pcm.files.remove('/s/02b.mp4'));

    await detector().analyzeSeries(
        _series(['01.mp4', '02.mp4', '02b.mp4', '03.mp4']));

    for (final p in ['/s/02.mp4', '/s/02b.mp4']) {
      final got = segs().segmentsFor(p);
      expect(got.length, 2, reason: '$p $got');
      _inside(got[0], 47325, 77325);
      _inside(got[1], 191050, 216050);
    }
  });

  test('只有一集的剧不处理', () async {
    await detector().analyzeSeries(_series(['01.mp4']));
    expect(pcm.decodes, 0);
    expect(c.read(skipSegmentsProvider), isEmpty);
  });

  test('分析过的集不重复分析，删掉的自动片段也不会被加回来', () async {
    await detector().analyzeSeries(_series(['01.mp4', '02.mp4']));
    final op = segs().segmentsFor('/s/01.mp4').first;
    await segs().remove('/s/01.mp4', op);
    final before = pcm.decodes;

    await detector().analyzeSeries(_series(['01.mp4', '02.mp4']));

    expect(pcm.decodes, before);
    expect(segs().segmentsFor('/s/01.mp4').contains(op), isFalse);
  });

  test('新增一集时只分析它（和相邻集比对），只给新集写结果', () async {
    await detector().analyzeSeries(_series(['01.mp4', '02.mp4']));
    final op1 = segs().segmentsFor('/s/01.mp4').first;
    await segs().remove('/s/01.mp4', op1);

    await detector()
        .analyzeSeries(_series(['01.mp4', '02.mp4', '03.mp4']));

    expect(segs().segmentsFor('/s/01.mp4').contains(op1), isFalse);
    expect(segs().segmentsFor('/s/03.mp4').length, 2);
  });
}
