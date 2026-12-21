import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jump_player/domain/library/library_models.dart';
import 'package:jump_player/domain/playback/player_engine.dart';
import 'package:jump_player/state/playback_providers.dart';
import 'package:jump_player/state/playback_queue.dart';
import 'package:jump_player/state/playback_settings.dart';
import 'package:jump_player/state/skip_providers.dart';
import 'package:jump_player/state/skip_segment_providers.dart';
import 'package:jump_player/state/skip_watcher.dart';
import 'package:jump_player/domain/playback/skip_segment.dart';

Series _series() => Series(name: 's', rootPath: '/s', groups: [
      SeriesGroup(title: 'A', dirPath: '/s/A', episodes: [
        Episode(path: '/s/A/01.mp4', fileName: '01.mp4', episodeNumber: 1),
        Episode(path: '/s/A/02.mp4', fileName: '02.mp4', episodeNumber: 2),
      ]),
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('片头到点自动 seek 一次', () async {
    SharedPreferences.setMockInitialValues({});
    final fake = FakePlayerEngine();
    final c = ProviderContainer(overrides: [
      playerEngineProvider.overrideWithValue(fake),
    ]);
    addTearDown(c.dispose);
    c.read(skipWatcherProvider); // 启动 watcher
    await c.read(playbackQueueProvider.notifier).loadSeries(_series()); // plays index 0
    await c.read(skipConfigProvider.notifier).setIntro('/s/A', 90);
    fake.emitDuration(const Duration(minutes: 24));
    await Future<void>.delayed(Duration.zero);
    fake.emitPosition(const Duration(seconds: 3)); // 在片头内
    await Future<void>.delayed(Duration.zero);
    expect(fake.seekedTo, const Duration(seconds: 90));
  });

  test('片头 seek 被丢弃时重试，直到位置真到片头才停', () async {
    SharedPreferences.setMockInitialValues({});
    final fake = FakePlayerEngine()..dropSeeks = true; // seek 不移动位置（模拟被丢弃）
    final c = ProviderContainer(overrides: [
      playerEngineProvider.overrideWithValue(fake),
    ]);
    addTearDown(c.dispose);
    c.read(skipWatcherProvider);
    await c.read(playbackQueueProvider.notifier).loadSeries(_series());
    await c.read(skipConfigProvider.notifier).setIntro('/s/A', 90);
    fake.emitDuration(const Duration(minutes: 24));
    await Future<void>.delayed(Duration.zero);

    // 位置停在片头内且 seek 被丢弃 → watcher 应反复重试。
    for (var i = 0; i < 3; i++) {
      fake.emitPosition(const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);
    }
    expect(fake.seekCount, greaterThan(1));

    // 模拟 seek 终于生效：位置到达片头后不再重试（一次性完成）。
    final before = fake.seekCount;
    fake.emitPosition(const Duration(seconds: 90));
    await Future<void>.delayed(Duration.zero);
    fake.emitPosition(const Duration(seconds: 91));
    await Future<void>.delayed(Duration.zero);
    expect(fake.seekCount, before);
  });

  test('片尾到点：自动连播开 → next；关 → 不 next', () async {
    SharedPreferences.setMockInitialValues({});
    final fake = FakePlayerEngine();
    final c = ProviderContainer(overrides: [
      playerEngineProvider.overrideWithValue(fake),
    ]);
    addTearDown(c.dispose);
    c.read(skipWatcherProvider);
    await c.read(playbackQueueProvider.notifier).loadSeries(_series());
    await c.read(skipConfigProvider.notifier).setOutro('/s/A', 60);
    await c.read(autoAdvanceProvider.notifier).set(false);
    fake.emitDuration(const Duration(minutes: 24)); // 1440s
    await Future<void>.delayed(Duration.zero);
    fake.emitPosition(const Duration(seconds: 1400)); // >= 1440-60
    await Future<void>.delayed(Duration.zero);
    expect(c.read(playbackQueueProvider).currentIndex, 0); // 未跳

    await c.read(autoAdvanceProvider.notifier).set(true);
    fake.emitPosition(const Duration(seconds: 1401));
    await Future<void>.delayed(Duration.zero);
    expect(c.read(playbackQueueProvider).currentIndex, 1); // 跳到下一集
  });

  group('跳过片段', () {
    Future<(FakePlayerEngine, ProviderContainer)> setup(
        List<SkipSegment> segs) async {
      SharedPreferences.setMockInitialValues({});
      final fake = FakePlayerEngine();
      final c = ProviderContainer(overrides: [
        playerEngineProvider.overrideWithValue(fake),
      ]);
      addTearDown(c.dispose);
      c.read(skipWatcherProvider);
      await c.read(playbackQueueProvider.notifier).loadSeries(_series());
      for (final s in segs) {
        await c.read(skipSegmentsProvider.notifier).add('/s/A/01.mp4', s);
      }
      fake.emitDuration(const Duration(minutes: 24));
      await Future<void>.delayed(Duration.zero);
      return (fake, c);
    }

    Future<void> at(FakePlayerEngine fake, int ms) async {
      fake.emitPosition(Duration(milliseconds: ms));
      await Future<void>.delayed(Duration.zero);
    }

    test('播放进入片段起点 → 精确跳到片段终点（毫秒）', () async {
      final (fake, _) = await setup(const [
        SkipSegment(65250, 155480),
        SkipSegment(700000, 790000),
      ]);
      await at(fake, 65000);
      expect(fake.seekCount, 0);
      await at(fake, 65300);
      expect(fake.seekedTo, const Duration(milliseconds: 155480));
      await at(fake, 700040);
      expect(fake.seekedTo, const Duration(milliseconds: 790000));
    });

    test('从第 0 秒开始的片段在刚打开时就跳过', () async {
      final (fake, _) = await setup(const [SkipSegment(0, 30000)]);
      await at(fake, 0);
      expect(fake.seekedTo, const Duration(milliseconds: 30000));
    });

    test('起点在开头 1 秒内的片段，从 0 秒就跳（不漏出一点片头）', () async {
      final (fake, _) = await setup(const [SkipSegment(139, 80439)]);
      await at(fake, 0);
      expect(fake.seekedTo, const Duration(milliseconds: 80439));
    });

    test('手动拖到片段中间时不跳出去', () async {
      final (fake, _) = await setup(const [SkipSegment(60000, 150000)]);
      await at(fake, 100000);
      expect(fake.seekCount, 0);
    });

    test('片段一直到片尾：开自动连播时直接下一集', () async {
      final (fake, c) = await setup(const [SkipSegment(1350000, 1440000)]);
      await at(fake, 1350100);
      expect(c.read(playbackQueueProvider).currentIndex, 1);
    });

    test('换集后新时长还没到时，不拿上一集的时长判断"到片尾"', () async {
      SharedPreferences.setMockInitialValues({});
      final fake = FakePlayerEngine();
      final c = ProviderContainer(overrides: [
        playerEngineProvider.overrideWithValue(fake),
      ]);
      addTearDown(c.dispose);
      c.read(skipWatcherProvider);
      await c
          .read(skipSegmentsProvider.notifier)
          .add('/s/A/02.mp4', const SkipSegment(139, 54939));
      await c.read(playbackQueueProvider.notifier).loadSeries(_series());
      // Episode 01 is a 40 s clip.
      fake.emitDuration(const Duration(seconds: 40));
      await at(fake, 1000);

      // Switch to 02: its OP must be seeked over, not treated as reaching
      // the (stale, 40 s) end and skipped to the next episode.
      await c.read(playbackQueueProvider.notifier).playAt(1);
      await at(fake, 41);
      expect(c.read(playbackQueueProvider).currentIndex, 1);
      expect(fake.seekedTo, const Duration(milliseconds: 54939));
    });

    test('其他集的片段不影响当前集', () async {
      SharedPreferences.setMockInitialValues({});
      final fake = FakePlayerEngine();
      final c = ProviderContainer(overrides: [
        playerEngineProvider.overrideWithValue(fake),
      ]);
      addTearDown(c.dispose);
      c.read(skipWatcherProvider);
      await c.read(playbackQueueProvider.notifier).loadSeries(_series());
      await c
          .read(skipSegmentsProvider.notifier)
          .add('/s/A/02.mp4', const SkipSegment(60000, 150000));
      await at(fake, 60100);
      expect(fake.seekCount, 0);
    });
  });
}
