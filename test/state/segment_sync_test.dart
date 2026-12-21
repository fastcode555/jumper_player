import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/library/library_models.dart';
import 'package:jump_player/domain/playback/audio_fingerprint.dart';
import 'package:jump_player/domain/playback/audio_pcm_source.dart';
import 'package:jump_player/domain/playback/skip_segment.dart';
import 'package:jump_player/state/segment_sync.dart';
import 'package:jump_player/state/skip_segment_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _sr = kFingerprintSampleRate;

Int16List _music(int seed, int ms) {
  final rnd = Random(seed);
  final n = ms * _sr ~/ 1000;
  final out = Int16List(n);
  var f = 440.0;
  for (var i = 0; i < n; i++) {
    if (i % (_sr * 150 ~/ 1000) == 0) f = 200 + rnd.nextDouble() * 1600;
    out[i] = (sin(2 * pi * f * i / _sr) * 9000 +
            (rnd.nextDouble() - 0.5) * 900)
        .round();
  }
  return out;
}

/// Builds an "episode": filler audio with [songs] placed at given ms.
Int16List _episode(int seed, int lengthMs, Map<int, Int16List> songs) {
  final out = _music(seed, lengthMs);
  songs.forEach((atMs, song) => out.setRange(
      atMs * _sr ~/ 1000, atMs * _sr ~/ 1000 + song.length, song));
  return out;
}

class _FakePcm implements AudioPcmSource {
  _FakePcm(this.files);
  final Map<String, Int16List> files;

  @override
  Future<Duration> probeDuration(String path) async =>
      Duration(milliseconds: files[path]!.length * 1000 ~/ _sr);

  @override
  Future<Int16List> decode(String path, Duration start, Duration length) async {
    final a = files[path]!;
    final s = min(a.length, start.inMilliseconds * _sr ~/ 1000);
    final e = min(a.length, s + length.inMilliseconds * _sr ~/ 1000);
    return Int16List.sublistView(a, s, e);
  }
}

Episode _ep(String name) =>
    Episode(path: '/s/$name', fileName: name, episodeNumber: 1);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('把第1集标好的 OP/插曲/ED 同步到其他集，位置误差不超过 25ms', () async {
    SharedPreferences.setMockInitialValues({});
    final op = _music(100, 20000);
    final insert = _music(101, 10000);
    final ed = _music(102, 15000);
    final files = {
      // 3 min episode: OP at 10s, insert song at 80s, ED 25s before end.
      '/s/01.mp4': _episode(1, 180000, {10000: op, 80000: insert, 155000: ed}),
      // Longer cold open and longer episode: everything shifts.
      '/s/02.mp4':
          _episode(2, 190500, {17325: op, 95050: insert, 165500: ed}),
      // No insert song in this one.
      '/s/03.mp4': _episode(3, 175000, {9975: op, 150000: ed}),
    };
    final c = ProviderContainer(overrides: [
      audioPcmSourceProvider.overrideWithValue(_FakePcm(files)),
    ]);
    addTearDown(c.dispose);
    final segs = c.read(skipSegmentsProvider.notifier);
    await segs.addAll({'/s/01.mp4': const SkipSegment(10000, 30000)});
    await segs.add('/s/01.mp4', const SkipSegment(80000, 90000));
    await segs.add('/s/01.mp4', const SkipSegment(155000, 170000));

    await c.read(segmentSyncProvider.notifier).sync(
          source: _ep('01.mp4'),
          targets: [_ep('01.mp4'), _ep('02.mp4'), _ep('03.mp4')],
        );

    final st = c.read(segmentSyncProvider);
    expect(st.running, isFalse);
    expect(st.done, 2);
    expect(st.found, 5);
    expect(st.missed, ['03.mp4: 第2段']);

    void near(List<SkipSegment> got, List<int> starts, List<int> lengths) {
      expect(got.length, starts.length, reason: '$got');
      for (var i = 0; i < got.length; i++) {
        expect((got[i].startMs - starts[i]).abs(), lessThanOrEqualTo(25),
            reason: '$got');
        expect(got[i].lengthMs, lengths[i]);
      }
    }

    near(segs.segmentsFor('/s/02.mp4'), [17325, 95050, 165500],
        [20000, 10000, 15000]);
    near(segs.segmentsFor('/s/03.mp4'), [9975, 150000], [20000, 15000]);
  });

  test('源集没有片段时什么都不做', () async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer(overrides: [
      audioPcmSourceProvider.overrideWithValue(_FakePcm({})),
    ]);
    addTearDown(c.dispose);
    await c
        .read(segmentSyncProvider.notifier)
        .sync(source: _ep('01.mp4'), targets: [_ep('02.mp4')]);
    expect(c.read(segmentSyncProvider).total, 0);
  });
}
