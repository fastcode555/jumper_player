import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/library/library_models.dart';
import 'package:jump_player/domain/playback/audio_track.dart';
import 'package:jump_player/domain/playback/player_engine.dart';
import 'package:jump_player/domain/window/window_controller.dart';
import 'package:jump_player/state/playback_providers.dart';
import 'package:jump_player/state/playback_queue.dart';
import 'package:jump_player/state/playback_settings.dart';
import 'package:jump_player/state/skip_providers.dart';
import 'package:jump_player/state/ui_providers.dart';
import 'package:jump_player/state/window_providers.dart';
import 'package:jump_player/ui/control_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

Series _series() => Series(name: 's', rootPath: '/s', groups: [
      SeriesGroup(title: 'A', dirPath: '/s/A', episodes: [
        Episode(path: '/s/A/01.mp4', fileName: '01.mp4', episodeNumber: 1),
      ]),
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer buildContainer({FakePlayerEngine? engine}) {
    return ProviderContainer(overrides: [
      playerEngineProvider.overrideWithValue(engine ?? FakePlayerEngine()),
      windowControllerProvider.overrideWithValue(FakeWindowController()),
    ]);
  }

  Future<void> pumpControlBar(WidgetTester tester, ProviderContainer container) {
    return tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ControlBar())),
      ),
    );
  }

  testWidgets('全部操作按钮位于左侧 Wrap 内，全屏按钮独立钉在最右侧', (tester) async {
    final container = buildContainer();
    addTearDown(container.dispose);

    await pumpControlBar(tester, container);

    final wrapFinder = find.byType(Wrap);
    expect(wrapFinder, findsOneWidget);

    for (final tooltip in [
      '打开文件',
      '打开文件夹',
      '剧集列表',
      '上一集',
      '播放',
      '下一集',
      '静音',
      '自动连播：开',
      '命名配置',
      '跳过片段',
      '倍速',
      '控制台',
    ]) {
      expect(
        find.descendant(of: wrapFinder, matching: find.byTooltip(tooltip)),
        findsOneWidget,
        reason: '$tooltip 应在左侧 Wrap 按钮组内',
      );
    }

    // Fullscreen toggle is pinned outside the wrap, on the right.
    expect(
      find.descendant(of: wrapFinder, matching: find.byTooltip('全屏')),
      findsNothing,
    );
    expect(find.byTooltip('全屏'), findsOneWidget);

    await tester.tap(find.byTooltip('全屏'));
    await tester.pump();
    expect(container.read(isFullScreenProvider), isTrue);
    expect(find.byTooltip('退出全屏'), findsOneWidget);
  });

  testWidgets('静音按钮切换静音状态并调用 engine.setVolume', (tester) async {
    final engine = FakePlayerEngine();
    final container = buildContainer(engine: engine);
    addTearDown(container.dispose);

    await pumpControlBar(tester, container);

    expect(find.byTooltip('静音'), findsOneWidget);

    await tester.tap(find.byTooltip('静音'));
    await tester.pump();
    expect(container.read(isMutedProvider), isTrue);
    expect(engine.volume, 0);
    expect(find.byTooltip('取消静音'), findsOneWidget);

    await tester.tap(find.byTooltip('取消静音'));
    await tester.pump();
    expect(container.read(isMutedProvider), isFalse);
    expect(engine.volume, 100);
    expect(find.byTooltip('静音'), findsOneWidget);
  });

  testWidgets('进度条按时长展示当前时间并支持拖动跳转', (tester) async {
    final engine = FakePlayerEngine();
    final container = buildContainer(engine: engine);
    addTearDown(container.dispose);

    await pumpControlBar(tester, container);

    engine.emitDuration(const Duration(minutes: 21, seconds: 56));
    engine.emitPosition(const Duration(minutes: 20, seconds: 14));
    await tester.pump();

    expect(find.text('20:14 / 21:56'), findsOneWidget);

    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.max, const Duration(minutes: 21, seconds: 56).inSeconds.toDouble());
    expect(slider.value, const Duration(minutes: 20, seconds: 14).inSeconds.toDouble());

    slider.onChangeEnd?.call(600);
    await tester.pump();
    expect(engine.seekedTo, const Duration(seconds: 600));
  });

  testWidgets('只有一条音轨时不显示音轨切换按钮', (tester) async {
    final engine = FakePlayerEngine();
    final container = buildContainer(engine: engine);
    addTearDown(container.dispose);

    await pumpControlBar(tester, container);
    engine.emitAudioTracks(const [AudioTrackInfo(id: '1', title: '中文')]);
    await tester.pump();

    expect(find.byTooltip('音轨'), findsNothing);
  });

  testWidgets('没有音轨信息时不显示音轨切换按钮', (tester) async {
    final container = buildContainer();
    addTearDown(container.dispose);

    await pumpControlBar(tester, container);
    await tester.pump();

    expect(find.byTooltip('音轨'), findsNothing);
  });

  testWidgets('倍速按钮在 Wrap 内，选择后调用 engine.setRate', (tester) async {
    final engine = FakePlayerEngine();
    final container = buildContainer(engine: engine);
    addTearDown(container.dispose);

    await pumpControlBar(tester, container);

    final wrapFinder = find.byType(Wrap);
    expect(
      find.descendant(of: wrapFinder, matching: find.byTooltip('倍速')),
      findsOneWidget,
    );
    expect(find.text('1x'), findsOneWidget);

    await tester.tap(find.byTooltip('倍速'));
    await tester.pumpAndSettle();
    for (final label in ['0.5x', '0.75x', '1.25x', '1.5x', '2x', '3x']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('1.5x'));
    await tester.pumpAndSettle();

    expect(engine.rate, 1.5);
    expect(container.read(playbackRateProvider), 1.5);
    expect(find.text('1.5x'), findsOneWidget);
  });

  testWidgets('有多条音轨时显示切换按钮，选择后调用 engine.setAudioTrack', (tester) async {
    final engine = FakePlayerEngine();
    final container = buildContainer(engine: engine);
    addTearDown(container.dispose);

    await pumpControlBar(tester, container);
    engine.emitAudioTracks(const [
      AudioTrackInfo(id: '1', title: '中文'),
      AudioTrackInfo(id: '2', title: 'English'),
    ]);
    engine.emitCurrentAudioTrack(const AudioTrackInfo(id: '1', title: '中文'));
    await tester.pump();

    final wrapFinder = find.byType(Wrap);
    expect(
      find.descendant(of: wrapFinder, matching: find.byTooltip('音轨')),
      findsOneWidget,
      reason: '音轨切换按钮应在左侧 Wrap 按钮组内，紧邻静音按钮',
    );

    await tester.tap(find.byTooltip('音轨'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();

    expect(engine.audioTrackSet, const AudioTrackInfo(id: '2', title: 'English'));
  });

  testWidgets('控制栏含剧集列表与命名配置按钮', (tester) async {
    final container = buildContainer();
    addTearDown(container.dispose);

    await pumpControlBar(tester, container);

    expect(find.byTooltip('剧集列表'), findsOneWidget);
    expect(find.byTooltip('命名配置'), findsOneWidget);
  });

  testWidgets('无播放集时不显示片头片尾标记字段', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = buildContainer();
    addTearDown(container.dispose);

    await pumpControlBar(tester, container);
    await tester.pump();

    expect(find.text('片头'), findsNothing);
    expect(find.text('片尾'), findsNothing);
  });

  testWidgets('片头片尾标记字段位于同一个 Wrap 内，随配置实时刷新', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = buildContainer();
    addTearDown(container.dispose);
    await container.read(playbackQueueProvider.notifier).loadSeries(_series());

    await pumpControlBar(tester, container);
    await tester.pump();

    final wrapFinder = find.byType(Wrap);
    expect(find.descendant(of: wrapFinder, matching: find.text('片头')),
        findsOneWidget);
    expect(find.descendant(of: wrapFinder, matching: find.text('片尾')),
        findsOneWidget);

    final introField = tester
        .widget<TextField>(find.byKey(const Key('intro-seconds-field')));
    expect(introField.controller!.text, '0');

    await container.read(skipConfigProvider.notifier).setIntro('/s/A', 77);
    await tester.pump();
    final refreshed = tester
        .widget<TextField>(find.byKey(const Key('intro-seconds-field')));
    expect(refreshed.controller!.text, '77');
  });

  testWidgets('标记片头写入当前位置', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final engine = FakePlayerEngine();
    final container = buildContainer(engine: engine);
    addTearDown(container.dispose);
    await container.read(playbackQueueProvider.notifier).loadSeries(_series());

    await pumpControlBar(tester, container);
    engine.emitDuration(const Duration(minutes: 24));
    engine.emitPosition(const Duration(seconds: 88));
    await tester.pump();

    await tester.tap(find.byKey(const Key('mark-intro')));
    await tester.pump();
    expect(
      container.read(skipConfigProvider.notifier).configFor('/s/A').introSeconds,
      88,
    );
  });

  testWidgets('标记片尾写入 时长-位置', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final engine = FakePlayerEngine();
    final container = buildContainer(engine: engine);
    addTearDown(container.dispose);
    await container.read(playbackQueueProvider.notifier).loadSeries(_series());

    await pumpControlBar(tester, container);
    engine.emitDuration(const Duration(seconds: 1440));
    engine.emitPosition(const Duration(seconds: 1380));
    await tester.pump();

    await tester.tap(find.byKey(const Key('mark-outro')));
    await tester.pump();
    expect(
      container.read(skipConfigProvider.notifier).configFor('/s/A').outroSeconds,
      60,
    );
  });

  testWidgets('控制栏有自动连播开关且可切换', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = buildContainer();
    addTearDown(container.dispose);

    await pumpControlBar(tester, container);
    await tester.pump();

    expect(find.byTooltip('自动连播：开'), findsOneWidget);
    await tester.tap(find.byTooltip('自动连播：开'));
    await tester.pump();
    expect(container.read(autoAdvanceProvider), isFalse);
    expect(find.byTooltip('自动连播：关'), findsOneWidget);
  });
}
