import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/playback/skip_segment.dart';
import 'package:jump_player/state/skip_segment_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer c;
  SkipSegmentsController ctl() => c.read(skipSegmentsProvider.notifier);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    c = ProviderContainer();
  });
  tearDown(() => c.dispose());

  test('add 按起点排序，重叠的旧片段被替换', () async {
    await ctl().add('/a.mp4', const SkipSegment(90000, 180000));
    await ctl().add('/a.mp4', const SkipSegment(1000, 2000));
    await ctl().add('/a.mp4', const SkipSegment(170000, 200000));
    expect(ctl().segmentsFor('/a.mp4'),
        const [SkipSegment(1000, 2000), SkipSegment(170000, 200000)]);
  });

  test('忽略空的或倒置的区间', () async {
    await ctl().add('/a.mp4', const SkipSegment(5000, 5000));
    await ctl().add('/a.mp4', const SkipSegment(6000, 3000));
    expect(ctl().segmentsFor('/a.mp4'), isEmpty);
  });

  test('新识别结果替换重叠的旧自动片段，但不碰手动片段', () async {
    await ctl().addAll({'/a.mp4': const SkipSegment(139, 80439, auto: true)});
    await ctl().add('/a.mp4', const SkipSegment(1300000, 1380000));
    await ctl().addDetected({
      '/a.mp4': const [
        SkipSegment(139, 116789, auto: true),
        SkipSegment(1290000, 1385000, auto: true),
      ],
    });
    final segs = ctl().segmentsFor('/a.mp4');
    expect(segs, const [SkipSegment(139, 116789), SkipSegment(1300000, 1380000)]);
    expect(segs.map((s) => s.auto), [true, false]);
  });

  test('自动标记能保存并读回', () async {
    await ctl().addDetected({
      '/a.mp4': const [SkipSegment(1000, 2000, auto: true)],
    });
    await ctl().add('/a.mp4', const SkipSegment(5000, 6000));
    final c2 = ProviderContainer();
    addTearDown(c2.dispose);
    await c2.read(skipSegmentsProvider.notifier).ready;
    expect(
        c2.read(skipSegmentsProvider.notifier).segmentsFor('/a.mp4').map((s) => s.auto),
        [true, false]);
  });

  test('迁移：旧版自动识别过的剧集，其片段标成自动；其他的保持手动', () async {
    SharedPreferences.setMockInitialValues({
      'episode_skip_segments_v1':
          '{"/s/01.mp4":[[139,80439]],"/s/02.mp4":[[1000,2000]]}',
      'auto_detect_analyzed_v1': ['/s/01.mp4'],
    });
    final c2 = ProviderContainer();
    addTearDown(c2.dispose);
    await c2.read(skipSegmentsProvider.notifier).ready;
    final n = c2.read(skipSegmentsProvider.notifier);
    expect(n.segmentsFor('/s/01.mp4').single.auto, isTrue);
    expect(n.segmentsFor('/s/02.mp4').single.auto, isFalse);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('auto_detect_analyzed_v1'), isNull);
    // Persisted: a fresh load still sees the auto flag.
    final c3 = ProviderContainer();
    addTearDown(c3.dispose);
    await c3.read(skipSegmentsProvider.notifier).ready;
    expect(c3.read(skipSegmentsProvider.notifier).segmentsFor('/s/01.mp4').single.auto,
        isTrue);
  });

  test('replace / remove', () async {
    await ctl().add('/a.mp4', const SkipSegment(1000, 2000));
    await ctl().replace('/a.mp4', const SkipSegment(1000, 2000),
        const SkipSegment(1100, 2100));
    expect(ctl().segmentsFor('/a.mp4'), const [SkipSegment(1100, 2100)]);
    await ctl().remove('/a.mp4', const SkipSegment(1100, 2100));
    expect(c.read(skipSegmentsProvider).containsKey('/a.mp4'), isFalse);
  });

  test('持久化：新容器读回', () async {
    await ctl().addAll({
      '/s/01.mp4': const SkipSegment(1000, 2000),
      '/s/02.mp4': const SkipSegment(3000, 4000),
    });
    final c2 = ProviderContainer();
    addTearDown(c2.dispose);
    c2.read(skipSegmentsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(c2.read(skipSegmentsProvider.notifier).segmentsFor('/s/02.mp4'),
        const [SkipSegment(3000, 4000)]);
  });

  test('重命名文件 / 文件夹后片段跟着走', () async {
    await ctl().addAll({
      '/s/A/01.mp4': const SkipSegment(1000, 2000),
      '/s/B/01.mp4': const SkipSegment(3000, 4000),
    });
    await ctl().movePath('/s/A/01.mp4', '/s/A/第1集.mp4');
    await ctl().moveDirectory('/s/B', '/s/B2');
    expect(c.read(skipSegmentsProvider).keys.toSet(),
        {'/s/A/第1集.mp4', '/s/B2/01.mp4'});
  });
}
