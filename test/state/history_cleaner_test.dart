import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/playback/skip_segment.dart';
import 'package:jump_player/state/auto_segment_detector.dart';
import 'package:jump_player/state/history_cleaner.dart';
import 'package:jump_player/state/skip_providers.dart';
import 'package:jump_player/state/skip_segment_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late ProviderContainer c;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('history_');
    Directory('${root.path}/在看的番').createSync();
    File('${root.path}/在看的番/01.mp4').writeAsStringSync('x');
    c = ProviderContainer();
  });
  tearDown(() {
    c.dispose();
    root.deleteSync(recursive: true);
  });

  Future<void> seed() async {
    final r = root.path;
    await c.read(skipSegmentsProvider.notifier).addAll({
      '$r/在看的番/01.mp4': const SkipSegment(0, 90000),
      '$r/在看的番/02.mp4': const SkipSegment(0, 90000), // deleted
      '$r/看完的番/01.mp4': const SkipSegment(0, 90000), // folder deleted
      '/elsewhere/外部/01.mp4': const SkipSegment(0, 90000), // can't check
    });
    await c.read(analyzedEpisodesProvider.notifier).addAll([
      '$r/在看的番/01.mp4',
      '$r/在看的番/02.mp4',
      '$r/看完的番/01.mp4',
      '/elsewhere/外部/01.mp4',
    ]);
    final skip = c.read(skipConfigProvider.notifier);
    await skip.setIntro('$r/在看的番', 90);
    await skip.setIntro('$r/看完的番', 90);
    await skip.setIntro('/elsewhere/外部', 90);
  }

  test('删掉的视频/文件夹的记录被清理，还在的和打开的文件夹之外的保留', () async {
    await seed();
    final r = root.path;

    final removed =
        await c.read(historyCleanerProvider).cleanUnder(root.path);

    expect(removed, 2 + 2 + 1);
    expect(c.read(skipSegmentsProvider).keys.toSet(),
        {'$r/在看的番/01.mp4', '/elsewhere/外部/01.mp4'});
    expect(c.read(analyzedEpisodesProvider),
        {'$r/在看的番/01.mp4', '/elsewhere/外部/01.mp4'});
    expect(c.read(skipConfigProvider).keys.toSet(),
        {'$r/在看的番', '/elsewhere/外部'});
  });

  test('打开的文件夹本身访问不到时什么都不删（比如移动硬盘没接上）', () async {
    await seed();
    final removed = await c
        .read(historyCleanerProvider)
        .cleanUnder('${root.path}/不存在的盘');
    expect(removed, 0);
    expect(c.read(skipSegmentsProvider).length, 4);
  });

  test('名字只是前缀相同的文件夹不算在里面', () async {
    final r = root.path;
    await c
        .read(skipConfigProvider.notifier)
        .setIntro('${r}2/别的番', 90);
    await c.read(historyCleanerProvider).cleanUnder(r);
    expect(c.read(skipConfigProvider).containsKey('${r}2/别的番'), isTrue);
  });

  test('加载完已保存的记录之前不会清空它们', () async {
    final r = root.path;
    SharedPreferences.setMockInitialValues({
      'episode_skip_segments_v1':
          '{"$r/在看的番/01.mp4":[[0,90000]],"$r/在看的番/02.mp4":[[0,90000]]}',
    });
    final fresh = ProviderContainer();
    addTearDown(fresh.dispose);

    await fresh.read(historyCleanerProvider).cleanUnder(r);

    expect(fresh.read(skipSegmentsProvider).keys.toSet(),
        {'$r/在看的番/01.mp4'});
  });
}
