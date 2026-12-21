import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/state/app_log.dart';
import 'package:jump_player/ui/console_panel.dart';

void main() {
  testWidgets('显示日志，最新的在最下面；可清空', (tester) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(appLogProvider.notifier)
      ..add('[识别] 第一条')
      ..add('[识别] 第二条');
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: const MaterialApp(home: Scaffold(body: ConsolePanel())),
    ));

    expect(find.text('控制台（2 条）'), findsOneWidget);
    final first = tester.getTopLeft(find.textContaining('第一条')).dy;
    final second = tester.getTopLeft(find.textContaining('第二条')).dy;
    expect(second, greaterThan(first));

    await tester.tap(find.byTooltip('清空'));
    await tester.pump();
    expect(find.text('暂无日志'), findsOneWidget);
  });

  test('超过上限时丢弃最旧的', () {
    final log = AppLog();
    for (var i = 0; i < AppLog.maxLines + 5; i++) {
      log.add('line $i');
    }
    expect(log.state.length, AppLog.maxLines);
    expect(log.state.first, endsWith('line 5'));
  });
}
