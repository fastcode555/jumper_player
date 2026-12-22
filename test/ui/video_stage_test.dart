import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/library/library_models.dart';
import 'package:jump_player/domain/playback/player_engine.dart';
import 'package:jump_player/domain/window/window_controller.dart';
import 'package:jump_player/state/playback_providers.dart';
import 'package:jump_player/state/playback_queue.dart';
import 'package:jump_player/state/window_providers.dart';
import 'package:jump_player/ui/control_bar.dart';
import 'package:jump_player/ui/video_stage.dart';

Series _series() => Series(name: 's', rootPath: '/s', groups: [
      SeriesGroup(title: 'A', dirPath: '/s/A', episodes: [
        Episode(path: '/s/A/01.mp4', fileName: '01.mp4', episodeNumber: 1),
        Episode(path: '/s/A/02.mp4', fileName: '02.mp4', episodeNumber: 2),
      ]),
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> pumpStage(
    WidgetTester tester,
    FakePlayerEngine engine,
  ) async {
    final container = ProviderContainer(overrides: [
      playerEngineProvider.overrideWithValue(engine),
      windowControllerProvider.overrideWithValue(FakeWindowController()),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: VideoStage())),
      ),
    );
    return container;
  }

  double opacityOf(WidgetTester tester) =>
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;

  void hover(WidgetTester tester) {
    final region = tester.widget<MouseRegion>(
      find.byKey(const Key('videoStageHoverRegion')),
    );
    region.onHover!(const PointerHoverEvent());
  }

  testWidgets('初始状态下控制层默认可见', (tester) async {
    await pumpStage(tester, FakePlayerEngine());
    expect(find.byType(ControlBar), findsOneWidget);
    expect(opacityOf(tester), 1.0);
  });

  testWidgets('播放中闲置超过 3 秒后控制层自动淡出隐藏', (tester) async {
    final engine = FakePlayerEngine();
    await pumpStage(tester, engine);

    await engine.play();
    await tester.pump();
    expect(opacityOf(tester), 1.0);

    await tester.pump(const Duration(seconds: 4));
    expect(opacityOf(tester), 0.0);
  });

  testWidgets('暂停时即使闲置超过 3 秒控制层也常驻显示', (tester) async {
    final engine = FakePlayerEngine();
    await pumpStage(tester, engine);

    await engine.play();
    await tester.pump();
    await engine.pause();
    await tester.pump();

    await tester.pump(const Duration(seconds: 4));
    expect(opacityOf(tester), 1.0);
  });

  testWidgets('播放中鼠标移动会重置闲置计时器', (tester) async {
    final engine = FakePlayerEngine();
    await pumpStage(tester, engine);

    await engine.play();
    await tester.pump();

    await tester.pump(const Duration(seconds: 2));
    hover(tester);
    await tester.pump();
    expect(opacityOf(tester), 1.0);

    // 2s after the reset point (total 4s since play) — still within the new 3s window.
    await tester.pump(const Duration(seconds: 2));
    expect(opacityOf(tester), 1.0);

    // Another 2s (total 4s since the hover reset) — now past the window.
    await tester.pump(const Duration(seconds: 2));
    expect(opacityOf(tester), 0.0);
  });

  testWidgets('播放中按下空格键会暂停播放', (tester) async {
    final engine = FakePlayerEngine();
    final container = await pumpStage(tester, engine);

    await engine.play();
    await tester.pump();
    expect(container.read(isPlayingProvider).value, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(container.read(isPlayingProvider).value, isFalse);
  });

  testWidgets('暂停时按下空格键会开始播放', (tester) async {
    final engine = FakePlayerEngine();
    final container = await pumpStage(tester, engine);
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(container.read(isPlayingProvider).value, isTrue);
  });

  testWidgets('按右方向键快进 2 秒', (tester) async {
    final engine = FakePlayerEngine();
    await pumpStage(tester, engine);
    engine.emitDuration(const Duration(seconds: 100));
    engine.emitPosition(const Duration(seconds: 10));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(engine.seekedTo, const Duration(seconds: 12));
  });

  testWidgets('按左方向键快退 2 秒，且不会退到负数', (tester) async {
    final engine = FakePlayerEngine();
    await pumpStage(tester, engine);
    engine.emitDuration(const Duration(seconds: 100));
    engine.emitPosition(const Duration(seconds: 1));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(engine.seekedTo, Duration.zero);
  });

  testWidgets('按 I 键快进 10 秒', (tester) async {
    final engine = FakePlayerEngine();
    await pumpStage(tester, engine);
    engine.emitDuration(const Duration(seconds: 100));
    engine.emitPosition(const Duration(seconds: 10));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.pump();
    expect(engine.seekedTo, const Duration(seconds: 20));
  });

  testWidgets('按 J 键快退 10 秒，且不会退到负数', (tester) async {
    final engine = FakePlayerEngine();
    await pumpStage(tester, engine);
    engine.emitDuration(const Duration(seconds: 100));
    engine.emitPosition(const Duration(seconds: 5));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.pump();
    expect(engine.seekedTo, Duration.zero);
  });

  testWidgets('按 F 键切换全屏，再按一次恢复', (tester) async {
    final fakeWin = FakeWindowController();
    final container = ProviderContainer(overrides: [
      playerEngineProvider.overrideWithValue(FakePlayerEngine()),
      windowControllerProvider.overrideWithValue(fakeWin),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: VideoStage())),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump();
    expect(container.read(isFullScreenProvider), isTrue);
    expect(fakeWin.fullScreen, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump();
    expect(container.read(isFullScreenProvider), isFalse);
    expect(fakeWin.fullScreen, isFalse);
  });

  testWidgets('全屏时按 Esc 退出全屏', (tester) async {
    final fakeWin = FakeWindowController();
    final container = ProviderContainer(overrides: [
      playerEngineProvider.overrideWithValue(FakePlayerEngine()),
      windowControllerProvider.overrideWithValue(fakeWin),
    ]);
    addTearDown(container.dispose);
    container.read(isFullScreenProvider.notifier).state = true;
    await fakeWin.setFullScreen(true);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: VideoStage())),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(container.read(isFullScreenProvider), isFalse);
    expect(fakeWin.fullScreen, isFalse);
  });

  testWidgets('媒体键下一集/上一集会切换剧集', (tester) async {
    final engine = FakePlayerEngine();
    final container = ProviderContainer(overrides: [
      playerEngineProvider.overrideWithValue(engine),
      windowControllerProvider.overrideWithValue(FakeWindowController()),
    ]);
    addTearDown(container.dispose);
    await container.read(playbackQueueProvider.notifier).loadSeries(_series());

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: VideoStage())),
      ),
    );
    expect(container.read(playbackQueueProvider).currentIndex, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
    await tester.pump();
    expect(container.read(playbackQueueProvider).currentIndex, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackPrevious);
    await tester.pump();
    expect(container.read(playbackQueueProvider).currentIndex, 0);
  });

  testWidgets('媒体键播放/暂停键控制播放状态', (tester) async {
    final engine = FakePlayerEngine();
    final container = await pumpStage(tester, engine);

    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
    await tester.pump();
    expect(container.read(isPlayingProvider).value, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPause);
    await tester.pump();
    expect(container.read(isPlayingProvider).value, isFalse);
  });

  testWidgets('无播放集时左上角不显示剧集标题', (tester) async {
    await pumpStage(tester, FakePlayerEngine());
    expect(find.textContaining('第'), findsNothing);
  });

  testWidgets('播放集加载后左上角显示剧集名称和集数', (tester) async {
    final engine = FakePlayerEngine();
    final container = ProviderContainer(overrides: [
      playerEngineProvider.overrideWithValue(engine),
      windowControllerProvider.overrideWithValue(FakeWindowController()),
    ]);
    addTearDown(container.dispose);
    await container.read(playbackQueueProvider.notifier).loadSeries(_series());

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: VideoStage())),
      ),
    );
    await tester.pump();

    expect(find.text('A · 第1集'), findsOneWidget);
  });

  testWidgets('剧集标题和控制栏共用同一个显隐状态，播放中闲置会一起淡出', (tester) async {
    final engine = FakePlayerEngine();
    final container = ProviderContainer(overrides: [
      playerEngineProvider.overrideWithValue(engine),
      windowControllerProvider.overrideWithValue(FakeWindowController()),
    ]);
    addTearDown(container.dispose);
    await container.read(playbackQueueProvider.notifier).loadSeries(_series());

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: VideoStage())),
      ),
    );
    await engine.play();
    await tester.pump();
    expect(opacityOf(tester), 1.0);
    expect(find.text('A · 第1集'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    expect(opacityOf(tester), 0.0);
    expect(find.text('A · 第1集'), findsOneWidget);
  });

  MouseCursor stageCursor(WidgetTester tester) => tester
      .widget<MouseRegion>(find.byKey(const Key('videoStageHoverRegion')))
      .cursor;

  testWidgets('播放中闲置隐藏控制层时鼠标指针也一起隐藏，移动鼠标恢复', (tester) async {
    final engine = FakePlayerEngine();
    await pumpStage(tester, engine);
    await engine.play();
    await tester.pump();
    expect(stageCursor(tester), MouseCursor.defer);

    await tester.pump(const Duration(seconds: 4));
    expect(opacityOf(tester), 0.0);
    expect(stageCursor(tester), SystemMouseCursors.none);

    hover(tester);
    await tester.pump();
    expect(opacityOf(tester), 1.0);
    expect(stageCursor(tester), MouseCursor.defer);
  });

  testWidgets('鼠标停在控制栏上时不自动隐藏，移开后闲置才隐藏', (tester) async {
    final engine = FakePlayerEngine();
    await pumpStage(tester, engine);
    await engine.play();
    await tester.pump();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(ControlBar)));
    await tester.pump();

    await tester.pump(const Duration(seconds: 5));
    expect(opacityOf(tester), 1.0);

    await mouse.moveTo(const Offset(400, 200));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(opacityOf(tester), 0.0);
  });
}
