import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/playback/player_engine.dart';
import 'package:jump_player/domain/window/window_controller.dart';
import 'package:jump_player/state/playback_providers.dart';
import 'package:jump_player/state/window_providers.dart';
import 'package:jump_player/ui/control_bar.dart';
import 'package:jump_player/ui/player_page.dart';
import 'package:jump_player/ui/video_stage.dart';

void main() {
  testWidgets('PlayerPage 的内容完全由 VideoStage 承载（悬浮控制栏已含片头片尾标记）', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerEngineProvider.overrideWithValue(FakePlayerEngine()),
          windowControllerProvider.overrideWithValue(FakeWindowController()),
        ],
        child: const MaterialApp(home: PlayerPage()),
      ),
    );

    expect(find.byType(VideoStage), findsOneWidget);
  });

  testWidgets('renders ControlBar', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerEngineProvider.overrideWithValue(FakePlayerEngine()),
          windowControllerProvider.overrideWithValue(FakeWindowController()),
        ],
        child: const MaterialApp(home: PlayerPage()),
      ),
    );
    expect(find.byType(ControlBar), findsOneWidget);
  });

  testWidgets('player_page 不再有浮动剧集列表按钮（按钮在控制栏内）', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerEngineProvider.overrideWithValue(FakePlayerEngine()),
          windowControllerProvider.overrideWithValue(FakeWindowController()),
        ],
        child: const MaterialApp(home: PlayerPage()),
      ),
    );

    // The playlist toggle must live in the control bar — exactly one in the tree.
    expect(find.byTooltip('剧集列表'), findsOneWidget);

    // Verify it is inside ControlBar (not a stray Positioned floating button).
    final controlBarFinder = find.byType(ControlBar);
    expect(
      find.descendant(of: controlBarFinder, matching: find.byTooltip('剧集列表')),
      findsOneWidget,
    );
  });
}
