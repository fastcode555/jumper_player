import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jump_player/state/playback_providers.dart';
import 'package:jump_player/state/playback_queue.dart';
import 'package:jump_player/state/ui_providers.dart';
import 'package:jump_player/state/window_providers.dart';
import 'package:jump_player/ui/console_panel.dart';
import 'package:jump_player/ui/control_bar.dart';
import 'package:jump_player/ui/skip_segments_panel.dart';
import 'package:jump_player/ui/episode_sidebar.dart';

class VideoStage extends ConsumerStatefulWidget {
  const VideoStage({super.key});

  @override
  ConsumerState<VideoStage> createState() => _VideoStageState();
}

class _VideoStageState extends ConsumerState<VideoStage> {
  static const _idleTimeout = Duration(seconds: 3);

  bool _controlsVisible = true;
  Timer? _idleTimer;

  void _cancelIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = null;
  }

  void _restartIdleTimer() {
    _cancelIdleTimer();
    _idleTimer = Timer(_idleTimeout, () {
      if (mounted) setState(() => _controlsVisible = false);
    });
  }

  void _handleHover(bool isPlaying) {
    setState(() => _controlsVisible = true);
    isPlaying ? _restartIdleTimer() : _cancelIdleTimer();
  }

  void _togglePlay() {
    final engine = ref.read(playerEngineProvider);
    final isPlaying = ref.read(isPlayingProvider).value ?? false;
    isPlaying ? engine.pause() : engine.play();
  }

  void _seekBy(Duration delta) {
    final engine = ref.read(playerEngineProvider);
    final position = ref.read(positionProvider).value ?? Duration.zero;
    final duration = ref.read(durationProvider).value ?? Duration.zero;
    var target = position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (duration > Duration.zero && target > duration) target = duration;
    engine.seek(target);
  }

  void _toggleFullScreen() {
    final next = !ref.read(isFullScreenProvider);
    ref.read(windowControllerProvider).setFullScreen(next);
    ref.read(isFullScreenProvider.notifier).state = next;
  }

  void _exitFullScreen() {
    if (!ref.read(isFullScreenProvider)) return;
    ref.read(windowControllerProvider).setFullScreen(false);
    ref.read(isFullScreenProvider.notifier).state = false;
  }

  Widget _episodeTitle(PlaybackQueueState queue) {
    final groupTitle = queue.currentGroupTitle;
    final episode = queue.currentEpisode;
    if (groupTitle == null || episode == null) return const SizedBox.shrink();
    final label = episode.episodeNumber != null
        ? '$groupTitle · 第${episode.episodeNumber}集'
        : '$groupTitle · ${episode.displayName}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black87, Colors.transparent],
        ),
      ),
      child: Align(
        alignment: Alignment.topLeft,
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(videoControllerProvider);
    final isPlaying = ref.watch(isPlayingProvider).value ?? false;
    final queue = ref.watch(playbackQueueProvider);

    ref.listen<AsyncValue<bool>>(isPlayingProvider, (previous, next) {
      final playing = next.value ?? false;
      if (playing) {
        _restartIdleTimer();
      } else {
        _cancelIdleTimer();
        setState(() => _controlsVisible = true);
      }
    });

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): _togglePlay,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _seekBy(const Duration(seconds: -2)),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _seekBy(const Duration(seconds: 2)),
        const SingleActivator(LogicalKeyboardKey.keyJ): () =>
            _seekBy(const Duration(seconds: -10)),
        const SingleActivator(LogicalKeyboardKey.keyI): () =>
            _seekBy(const Duration(seconds: 10)),
        const SingleActivator(LogicalKeyboardKey.keyF): _toggleFullScreen,
        const SingleActivator(LogicalKeyboardKey.escape): _exitFullScreen,
        const SingleActivator(LogicalKeyboardKey.mediaPlay): () =>
            ref.read(playerEngineProvider).play(),
        const SingleActivator(LogicalKeyboardKey.mediaPause): () =>
            ref.read(playerEngineProvider).pause(),
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause): _togglePlay,
        const SingleActivator(LogicalKeyboardKey.mediaTrackNext): () =>
            ref.read(playbackQueueProvider.notifier).next(),
        const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious): () =>
            ref.read(playbackQueueProvider.notifier).previous(),
      },
      child: Focus(
        autofocus: true,
        child: MouseRegion(
          key: const Key('videoStageHoverRegion'),
          onHover: (_) => _handleHover(isPlaying),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (controller != null)
                Video(controller: controller, controls: NoVideoControls),
              if (ref.watch(consolePanelVisibleProvider))
                const Align(
                  alignment: Alignment.bottomLeft,
                  child: ConsolePanel(),
                ),
              if (ref.watch(segmentsPanelVisibleProvider))
                const Align(
                  alignment: Alignment.centerLeft,
                  child: SkipSegmentsPanel(),
                ),
              if (ref.watch(sidebarVisibleProvider))
                const Align(
                  alignment: Alignment.centerRight,
                  child: EpisodeSidebar(),
                ),
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: !_controlsVisible,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: _controlsVisible ? 1 : 0,
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          child: _episodeTitle(queue),
                        ),
                        const Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: ControlBar(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
