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

  /// 鼠标当前停在哪些控件上（控制栏、各个浮层面板）。停在这些控件上时
  /// 不自动隐藏，和常见播放器一致。
  final Set<String> _hoveredChrome = {};

  bool get _isPlaying => ref.read(isPlayingProvider).value ?? false;

  void _cancelIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = null;
  }

  /// 播放中、且鼠标没停在控件上时，闲置 [_idleTimeout] 后隐藏控制层和鼠标指针。
  void _restartIdleTimer() {
    _cancelIdleTimer();
    if (!_isPlaying || _hoveredChrome.isNotEmpty) return;
    _idleTimer = Timer(_idleTimeout, () {
      if (!mounted || !_isPlaying || _hoveredChrome.isNotEmpty) return;
      setState(() => _controlsVisible = false);
    });
  }

  void _showControls() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _restartIdleTimer();
  }

  void _setChromeHovered(String id, bool hovered) {
    final changed =
        hovered ? _hoveredChrome.add(id) : _hoveredChrome.remove(id);
    if (changed) _showControls();
  }

  /// 给控制栏/面板包一层，记录鼠标是否停在上面。
  Widget _chrome(String id, Widget child) => MouseRegion(
        onEnter: (_) => _setChromeHovered(id, true),
        onExit: (_) => _setChromeHovered(id, false),
        child: child,
      );

  /// 面板被关掉时 MouseRegion 不一定会回调 onExit，这里手动清掉。
  void _listenPanel(StateProvider<bool> provider, String id) {
    ref.listen<bool>(provider, (_, visible) {
      if (!visible) _setChromeHovered(id, false);
    });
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
    final queue = ref.watch(playbackQueueProvider);

    ref.listen<AsyncValue<bool>>(isPlayingProvider, (_, __) => _showControls());
    _listenPanel(consolePanelVisibleProvider, 'console');
    _listenPanel(segmentsPanelVisibleProvider, 'segments');
    _listenPanel(sidebarVisibleProvider, 'sidebar');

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
          // 控制层隐藏时连鼠标指针一起藏起来，动一下鼠标就恢复。
          cursor:
              _controlsVisible ? MouseCursor.defer : SystemMouseCursors.none,
          onHover: (_) => _showControls(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (controller != null)
                Video(controller: controller, controls: NoVideoControls),
              if (ref.watch(consolePanelVisibleProvider))
                Align(
                  alignment: Alignment.bottomLeft,
                  child: _chrome('console', const ConsolePanel()),
                ),
              if (ref.watch(segmentsPanelVisibleProvider))
                Align(
                  alignment: Alignment.centerLeft,
                  child: _chrome('segments', const SkipSegmentsPanel()),
                ),
              if (ref.watch(sidebarVisibleProvider))
                Align(
                  alignment: Alignment.centerRight,
                  child: _chrome('sidebar', const EpisodeSidebar()),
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
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: _chrome('bar', const ControlBar()),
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
