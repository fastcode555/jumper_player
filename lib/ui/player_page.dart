import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/state/skip_watcher.dart';
import 'package:jump_player/ui/video_stage.dart';

class PlayerPage extends ConsumerWidget {
  const PlayerPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(skipWatcherProvider);

    return const Scaffold(
      backgroundColor: Colors.black,
      body: VideoStage(),
    );
  }
}
