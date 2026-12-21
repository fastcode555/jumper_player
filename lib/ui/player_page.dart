import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/state/app_log.dart';
import 'package:jump_player/state/library_actions.dart';
import 'package:jump_player/state/skip_watcher.dart';
import 'package:jump_player/ui/video_stage.dart';

class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({super.key});

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> {
  @override
  void initState() {
    super.initState();
    // Reload the folder from the last session (paused, not auto-playing).
    Future.microtask(() async {
      try {
        await ref.read(libraryActionsProvider).restoreLastFolder();
      } catch (e) {
        ref.read(appLogProvider.notifier).add('[文件夹] 启动恢复失败：$e');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(skipWatcherProvider);
    ref.watch(lastEpisodePersisterProvider);

    return const Scaffold(
      backgroundColor: Colors.black,
      body: VideoStage(),
    );
  }
}
