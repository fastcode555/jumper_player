import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/playback/audio_track.dart';
import 'package:jump_player/domain/playback/skip_config.dart';
import 'package:jump_player/state/library_actions.dart';
import 'package:jump_player/state/playback_providers.dart';
import 'package:jump_player/state/playback_queue.dart';
import 'package:jump_player/state/playback_settings.dart';
import 'package:jump_player/state/skip_providers.dart';
import 'package:jump_player/state/ui_providers.dart';
import 'package:jump_player/state/window_providers.dart';
import 'package:jump_player/ui/name_clean_config_dialog.dart';

String _formatDuration(Duration d) {
  final hours = d.inHours;
  final minutes = d.inMinutes.remainder(60);
  final seconds = d.inSeconds.remainder(60);
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$minutes:$ss';
}

/// 1.0 -> "1x", 1.25 -> "1.25x", 0.5 -> "0.5x".
String _formatRate(double r) {
  final s = r.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  return '${s}x';
}

Widget _checkedLabel(String label, bool checked) {
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(checked ? Icons.check : null, size: 16),
      const SizedBox(width: 8),
      Text(label),
    ],
  );
}

class ControlBar extends ConsumerStatefulWidget {
  const ControlBar({super.key});

  @override
  ConsumerState<ControlBar> createState() => _ControlBarState();
}

class _ControlBarState extends ConsumerState<ControlBar> {
  double? _dragSeconds;
  final _intro = TextEditingController();
  final _outro = TextEditingController();
  String? _syncedDirPath;
  SkipConfig? _syncedCfg;

  @override
  void dispose() {
    _intro.dispose();
    _outro.dispose();
    super.dispose();
  }

  /// Reflect the current series' saved skip config in the fields. Re-syncs
  /// whenever the series changes OR its stored config changes, so a series
  /// that already has an intro/outro shows its seconds instead of a stale 0.
  /// Skipped when nothing changed, so it never clobbers in-progress typing.
  void _syncSkipFields(String dirPath, SkipConfig cfg) {
    if (_syncedDirPath == dirPath && _syncedCfg == cfg) return;
    _syncedDirPath = dirPath;
    _syncedCfg = cfg;
    _intro.text = cfg.introSeconds.toString();
    _outro.text = cfg.outroSeconds.toString();
  }

  Widget _skipField(
    String label,
    TextEditingController ctl,
    Key fieldKey,
    String markKey,
    VoidCallback onMark,
    ValueChanged<String> onSubmit,
  ) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: const TextStyle(color: Colors.white70)),
      const SizedBox(width: 4),
      SizedBox(
        width: 48,
        child: TextField(
          key: fieldKey,
          controller: ctl,
          style: const TextStyle(color: Colors.white),
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textAlign: TextAlign.center,
          decoration: const InputDecoration(isDense: true),
          onSubmitted: onSubmit,
        ),
      ),
      const Text('s', style: TextStyle(color: Colors.white70)),
      TextButton(
        key: Key(markKey),
        onPressed: onMark,
        child: const Text('标记'),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final engine = ref.watch(playerEngineProvider);
    final isPlaying = ref.watch(isPlayingProvider).value ?? false;
    final queue = ref.watch(playbackQueueProvider);
    final isFullScreen = ref.watch(isFullScreenProvider);
    final autoAdvance = ref.watch(autoAdvanceProvider);
    final isMuted = ref.watch(isMutedProvider);
    final audioTracks = ref.watch(audioTracksProvider).value ?? const [];
    final currentAudioTrack = ref.watch(currentAudioTrackProvider).value;
    final rate = ref.watch(playbackRateProvider);
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final duration = ref.watch(durationProvider).value ?? Duration.zero;

    final maxSeconds = duration.inSeconds.toDouble();
    final positionSeconds =
        (_dragSeconds ?? position.inSeconds.toDouble()).clamp(0.0, maxSeconds);

    final dirPath = queue.currentGroupDirPath;
    final skipCfg = ref.watch(skipConfigProvider.select(
      (m) => dirPath == null ? null : (m[dirPath] ?? const SkipConfig()),
    ));
    if (dirPath != null && skipCfg != null) {
      _syncSkipFields(dirPath, skipCfg);
    }
    final skipNotifier = ref.read(skipConfigProvider.notifier);

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Colors.black87, Colors.transparent],
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 6),
                  ),
                  child: Slider(
                    value: positionSeconds,
                    max: maxSeconds > 0 ? maxSeconds : 1,
                    onChanged: maxSeconds > 0
                        ? (value) => setState(() => _dragSeconds = value)
                        : null,
                    onChangeEnd: maxSeconds > 0
                        ? (value) {
                            engine.seek(Duration(seconds: value.round()));
                            setState(() => _dragSeconds = null);
                          }
                        : null,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  '${_formatDuration(Duration(seconds: positionSeconds.round()))} / ${_formatDuration(duration)}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                      tooltip: '打开文件',
                      color: Colors.white,
                      icon: const Icon(Icons.insert_drive_file_outlined),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        final result = await FilePicker.platform
                            .pickFiles(type: FileType.video);
                        if (result == null || result.files.isEmpty) return;
                        final path = result.files.first.path;
                        if (path == null) return;
                        try {
                          await engine.open(path);
                          await engine.play();
                        } catch (e) {
                          messenger.showSnackBar(
                            SnackBar(content: Text('无法播放该文件：$e')),
                          );
                        }
                      },
                    ),
                    IconButton(
                      tooltip: '打开文件夹',
                      color: Colors.white,
                      icon: const Icon(Icons.folder_open),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        final path =
                            await FilePicker.platform.getDirectoryPath();
                        if (path == null) return;
                        try {
                          await ref
                              .read(libraryActionsProvider)
                              .openFolder(path);
                        } catch (e) {
                          messenger.showSnackBar(
                            SnackBar(content: Text('无法扫描该文件夹：$e')),
                          );
                        }
                      },
                    ),
                    IconButton(
                      tooltip: '剧集列表',
                      color: Colors.white,
                      icon: const Icon(Icons.playlist_play),
                      onPressed: () =>
                          ref.read(sidebarVisibleProvider.notifier).state =
                              !ref.read(sidebarVisibleProvider),
                    ),
                    IconButton(
                      tooltip: '上一集',
                      color: Colors.white,
                      icon: const Icon(Icons.skip_previous),
                      onPressed: queue.hasPrevious
                          ? ref.read(playbackQueueProvider.notifier).previous
                          : null,
                    ),
                    IconButton(
                      tooltip: isPlaying ? '暂停' : '播放',
                      color: Colors.white,
                      iconSize: 36,
                      icon: Icon(isPlaying ? Icons.pause : Icons.play_arrow),
                      onPressed: () async {
                        isPlaying ? await engine.pause() : await engine.play();
                      },
                    ),
                    IconButton(
                      tooltip: '下一集',
                      color: Colors.white,
                      icon: const Icon(Icons.skip_next),
                      onPressed: queue.hasNext
                          ? ref.read(playbackQueueProvider.notifier).next
                          : null,
                    ),
                    IconButton(
                      tooltip: isMuted ? '取消静音' : '静音',
                      color: Colors.white,
                      icon: Icon(isMuted ? Icons.volume_off : Icons.volume_up),
                      onPressed: () async {
                        final next = !isMuted;
                        ref.read(isMutedProvider.notifier).state = next;
                        await engine.setVolume(next ? 0 : 100);
                      },
                    ),
                    IconButton(
                      tooltip: '控制台',
                      color: Colors.white,
                      icon: const Icon(Icons.terminal),
                      onPressed: () => ref
                              .read(consolePanelVisibleProvider.notifier)
                              .state =
                          !ref.read(consolePanelVisibleProvider),
                    ),
                    if (audioTracks.length > 1)
                      PopupMenuButton<AudioTrackInfo>(
                        tooltip: '音轨',
                        icon: const Icon(Icons.multitrack_audio,
                            color: Colors.white),
                        onSelected: (track) => engine.setAudioTrack(track),
                        itemBuilder: (context) => [
                          for (final t in audioTracks)
                            PopupMenuItem(
                              value: t,
                              child: _checkedLabel(
                                  t.label, t == currentAudioTrack),
                            ),
                        ],
                      ),
                    PopupMenuButton<double>(
                      tooltip: '倍速',
                      initialValue: rate,
                      onSelected: (value) async {
                        ref.read(playbackRateProvider.notifier).state = value;
                        await engine.setRate(value);
                      },
                      itemBuilder: (context) => [
                        for (final r in playbackRates)
                          PopupMenuItem(
                            value: r,
                            child: _checkedLabel(_formatRate(r), r == rate),
                          ),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 12),
                        child: Text(
                          _formatRate(rate),
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: autoAdvance ? '自动连播：开' : '自动连播：关',
                      color: autoAdvance ? Colors.white : Colors.white38,
                      icon: const Icon(Icons.queue_play_next),
                      onPressed: () =>
                          ref.read(autoAdvanceProvider.notifier).toggle(),
                    ),
                    IconButton(
                      tooltip: '命名配置',
                      color: Colors.white,
                      icon: const Icon(Icons.tune),
                      onPressed: () => showNameCleanConfigDialog(context),
                    ),
                    IconButton(
                      tooltip: '跳过片段',
                      color: Colors.white,
                      icon: const Icon(Icons.content_cut),
                      onPressed: () => ref
                              .read(segmentsPanelVisibleProvider.notifier)
                              .state =
                          !ref.read(segmentsPanelVisibleProvider),
                    ),
                    if (dirPath != null) ...[
                      _skipField(
                        '片头',
                        _intro,
                        const Key('intro-seconds-field'),
                        'mark-intro',
                        () => skipNotifier.setIntro(dirPath, position.inSeconds),
                        (v) => skipNotifier.setIntro(dirPath, int.tryParse(v) ?? 0),
                      ),
                      _skipField(
                        '片尾',
                        _outro,
                        const Key('outro-seconds-field'),
                        'mark-outro',
                        () => skipNotifier.setOutro(dirPath,
                            (duration.inSeconds - position.inSeconds)
                                .clamp(0, 1 << 31)),
                        (v) => skipNotifier.setOutro(dirPath, int.tryParse(v) ?? 0),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: isFullScreen ? '退出全屏' : '全屏',
                color: Colors.white,
                icon: Icon(
                    isFullScreen ? Icons.fullscreen_exit : Icons.fullscreen),
                onPressed: () async {
                  final next = !isFullScreen;
                  await ref.read(windowControllerProvider).setFullScreen(next);
                  ref.read(isFullScreenProvider.notifier).state = next;
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
