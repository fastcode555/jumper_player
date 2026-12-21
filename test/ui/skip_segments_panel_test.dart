import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/library/library_models.dart';
import 'package:jump_player/domain/playback/player_engine.dart';
import 'package:jump_player/domain/playback/skip_segment.dart';
import 'package:jump_player/state/auto_segment_detector.dart';
import 'package:jump_player/state/playback_providers.dart';
import 'package:jump_player/state/playback_queue.dart';
import 'package:jump_player/state/skip_segment_providers.dart';
import 'package:jump_player/ui/skip_segments_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

Series _series() => Series(name: 's', rootPath: '/s', groups: [
      SeriesGroup(title: 'A', dirPath: '/s/A', episodes: [
        Episode(path: '/s/A/01.mp4', fileName: '01.mp4', episodeNumber: 1),
        Episode(path: '/s/A/02.mp4', fileName: '02.mp4', episodeNumber: 2),
      ]),
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakePlayerEngine engine;
  late ProviderContainer c;

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    engine = FakePlayerEngine();
    c = ProviderContainer(overrides: [
      playerEngineProvider.overrideWithValue(engine),
    ]);
    addTearDown(c.dispose);
    await c.read(playbackQueueProvider.notifier).loadSeries(_series());
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: const MaterialApp(
          home: Scaffold(body: Center(child: SkipSegmentsPanel()))),
    ));
  }

  Future<void> at(WidgetTester tester, int ms) async {
    engine.emitPosition(Duration(milliseconds: ms));
    await tester.pump();
  }

  List<SkipSegment> segs() =>
      c.read(skipSegmentsProvider.notifier).segmentsFor('/s/A/01.mp4');

  testWidgets('按当前位置标记起点、终点，生成毫秒级片段', (tester) async {
    await pump(tester);
    expect(find.textContaining('还没有片段'), findsOneWidget);

    await at(tester, 65250);
    await tester.tap(find.byKey(const Key('mark-segment-start')));
    await tester.pump();
    expect(find.textContaining('起点 1:05.3'), findsOneWidget);

    await at(tester, 155480);
    await tester.tap(find.byKey(const Key('mark-segment-end')));
    await tester.pumpAndSettle();

    expect(segs(), const [SkipSegment(65250, 155480)]);
    expect(find.byKey(const Key('segment-start-65250')), findsOneWidget);
  });

  testWidgets('终点不能早于起点', (tester) async {
    await pump(tester);
    await at(tester, 60000);
    await tester.tap(find.byKey(const Key('mark-segment-start')));
    await at(tester, 50000);
    final btn = tester.widget<OutlinedButton>(
        find.byKey(const Key('mark-segment-end')));
    expect(btn.onPressed, isNull);
  });

  testWidgets('直接改时间微调；非法输入恢复原值', (tester) async {
    await pump(tester);
    await c
        .read(skipSegmentsProvider.notifier)
        .add('/s/A/01.mp4', const SkipSegment(65000, 155000));
    await tester.pump();

    await tester.enterText(
        find.byKey(const Key('segment-start-65000')), '1:05.45');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(segs(), const [SkipSegment(65450, 155000)]);

    await tester.enterText(
        find.byKey(const Key('segment-end-65450')), 'abc');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(segs(), const [SkipSegment(65450, 155000)]);
    expect(find.text('2:35.0'), findsOneWidget);
  });

  testWidgets('试看从起点前 2 秒播放；删除移除片段', (tester) async {
    await pump(tester);
    await c
        .read(skipSegmentsProvider.notifier)
        .add('/s/A/01.mp4', const SkipSegment(65000, 155000));
    await tester.pump();

    await tester.tap(find.byTooltip('试看（从起点前 2 秒播放）'));
    await tester.pump();
    expect(engine.seekedTo, const Duration(milliseconds: 63000));

    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    expect(segs(), isEmpty);
  });

  testWidgets('同步按钮：有片段且本剧多于一集时可用', (tester) async {
    await pump(tester);
    FilledButton btn() =>
        tester.widget<FilledButton>(find.byKey(const Key('sync-segments')));
    expect(btn().onPressed, isNull);
    expect(find.textContaining('同步到本剧其他集（1）'), findsOneWidget);

    await c
        .read(skipSegmentsProvider.notifier)
        .add('/s/A/01.mp4', const SkipSegment(65000, 155000));
    await tester.pump();
    expect(btn().onPressed, isNotNull);
  });

  testWidgets('自动识别进行中时显示进度', (tester) async {
    await pump(tester);
    expect(find.textContaining('正在自动识别'), findsNothing);
    c.read(autoSegmentDetectorProvider.notifier).state =
        const AutoDetectState(running: true, show: '某番', done: 3, total: 12);
    await tester.pump();
    expect(find.textContaining('正在自动识别「某番」的片头片尾 3/12'), findsOneWidget);
  });
}
