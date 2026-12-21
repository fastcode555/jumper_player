import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/playback/skip_segment.dart';
import 'package:jump_player/state/auto_segment_detector.dart';
import 'package:jump_player/state/playback_providers.dart';
import 'package:jump_player/state/playback_queue.dart';
import 'package:jump_player/state/segment_sync.dart';
import 'package:jump_player/state/skip_segment_providers.dart';
import 'package:jump_player/state/ui_providers.dart';
import 'package:jump_player/ui/precise_time.dart';

/// Side panel to mark, fine-tune and sync the current episode's skip
/// segments (OP, insert songs, ED, ...).
class SkipSegmentsPanel extends ConsumerWidget {
  const SkipSegmentsPanel({super.key});

  static const _text = TextStyle(color: Colors.white70, fontSize: 13);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(playbackQueueProvider);
    final episode = queue.currentEpisode;
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final segments = episode == null
        ? const <SkipSegment>[]
        : ref.watch(skipSegmentsProvider
            .select((m) => m[episode.path] ?? const <SkipSegment>[]));
    final pending = ref.watch(pendingSegmentStartProvider);
    final pendingStart =
        pending != null && pending.path == episode?.path ? pending.startMs : null;
    final sync = ref.watch(segmentSyncProvider);
    final auto = ref.watch(autoSegmentDetectorProvider);
    final groupEpisodes = queue.currentGroupEpisodes;
    final notifier = ref.read(skipSegmentsProvider.notifier);
    final engine = ref.read(playerEngineProvider);
    final posMs = position.inMilliseconds;

    return Container(
      width: 360,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(8),
      ),
      margin: const EdgeInsets.only(left: 12, top: 48, bottom: 140),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Expanded(
              child: Text('跳过片段',
                  style: TextStyle(color: Colors.white, fontSize: 16)),
            ),
            IconButton(
              tooltip: '关闭',
              color: Colors.white70,
              icon: const Icon(Icons.close),
              onPressed: () =>
                  ref.read(segmentsPanelVisibleProvider.notifier).state = false,
            ),
          ]),
          if (auto.running) ...[
            Text(
                '正在自动识别「${auto.show ?? ''}」的片头片尾 '
                '${auto.done}/${auto.total}…',
                style: _text),
            const SizedBox(height: 4),
            LinearProgressIndicator(
                value: auto.total == 0 ? null : auto.done / auto.total),
            const SizedBox(height: 8),
          ],
          if (episode == null)
            const Text('先打开一集视频', style: _text)
          else ...[
            Text('${episode.displayName} · 当前 ${formatPreciseMs(posMs)}',
                style: _text, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 8),
            Row(children: [
              OutlinedButton(
                key: const Key('mark-segment-start'),
                onPressed: () => ref
                    .read(pendingSegmentStartProvider.notifier)
                    .state = (path: episode.path, startMs: posMs),
                child: const Text('标记起点'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const Key('mark-segment-end'),
                onPressed: pendingStart != null && posMs > pendingStart
                    ? () async {
                        ref.read(pendingSegmentStartProvider.notifier).state =
                            null;
                        await notifier.add(
                            episode.path, SkipSegment(pendingStart, posMs));
                      }
                    : null,
                child: const Text('标记终点'),
              ),
            ]),
            if (pendingStart != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                    '起点 ${formatPreciseMs(pendingStart)}，播到结尾处点"标记终点"',
                    style: const TextStyle(
                        color: Colors.amberAccent, fontSize: 12)),
              ),
            const Divider(color: Colors.white24, height: 24),
            if (segments.isEmpty)
              const Text(
                  '还没有片段。打开文件夹后会自动识别同一部剧各集共有的片头片尾；'
                  '没识别到的，可以播到开头点"标记起点"、到结尾点"标记终点"，'
                  '时间可以直接改，精确到 0.1 秒。',
                  style: _text)
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final s in segments)
                      _SegmentRow(
                        key: ValueKey(s),
                        segment: s,
                        onChanged: (updated) =>
                            notifier.replace(episode.path, s, updated),
                        onPreview: () async {
                          final at = s.startMs - 2000;
                          await engine.seek(
                              Duration(milliseconds: at < 0 ? 0 : at));
                          await engine.play();
                        },
                        onDelete: () => notifier.remove(episode.path, s),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('sync-segments'),
              icon: const Icon(Icons.auto_fix_high, size: 18),
              label: Text('按声音同步到本剧其他集（${groupEpisodes.length - 1}）'),
              onPressed: segments.isEmpty ||
                      sync.running ||
                      groupEpisodes.length < 2
                  ? null
                  : () => ref.read(segmentSyncProvider.notifier).sync(
                        source: episode,
                        targets: groupEpisodes,
                      ),
            ),
            if (sync.total > 0) ...[
              const SizedBox(height: 8),
              if (sync.running)
                LinearProgressIndicator(
                    value: sync.total == 0 ? null : sync.done / sync.total),
              const SizedBox(height: 4),
              Text(
                sync.running
                    ? '正在比对 ${sync.done}/${sync.total} 集，已找到 ${sync.found} 段…'
                    : sync.error != null
                        ? '同步失败：${sync.error}'
                        : '完成：${sync.total} 集里找到 ${sync.found} 段'
                            '${sync.missed.isEmpty ? '' : '，${sync.missed.length} 段没找到：'}',
                style: _text,
              ),
              for (final m in sync.missed.take(8))
                Text('· $m',
                    style:
                        const TextStyle(color: Colors.white54, fontSize: 12)),
            ],
          ],
        ],
      ),
    );
  }
}

class _SegmentRow extends StatefulWidget {
  const _SegmentRow({
    super.key,
    required this.segment,
    required this.onChanged,
    required this.onPreview,
    required this.onDelete,
  });

  final SkipSegment segment;
  final ValueChanged<SkipSegment> onChanged;
  final VoidCallback onPreview;
  final VoidCallback onDelete;

  @override
  State<_SegmentRow> createState() => _SegmentRowState();
}

class _SegmentRowState extends State<_SegmentRow> {
  late final _start =
      TextEditingController(text: formatPreciseMs(widget.segment.startMs));
  late final _end =
      TextEditingController(text: formatPreciseMs(widget.segment.endMs));

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  void _submit() {
    final s = parsePreciseMs(_start.text);
    final e = parsePreciseMs(_end.text);
    if (s == null || e == null || e <= s) {
      // Invalid: put the saved values back.
      _start.text = formatPreciseMs(widget.segment.startMs);
      _end.text = formatPreciseMs(widget.segment.endMs);
      return;
    }
    final updated = SkipSegment(s, e);
    if (updated != widget.segment) widget.onChanged(updated);
  }

  Widget _field(TextEditingController c, String key) => SizedBox(
        width: 84,
        child: TextField(
          key: Key(key),
          controller: c,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          textAlign: TextAlign.center,
          decoration: const InputDecoration(isDense: true),
          onSubmitted: (_) => _submit(),
          onTapOutside: (_) => _submit(),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final id = widget.segment.startMs;
    return Row(children: [
      _field(_start, 'segment-start-$id'),
      const Text(' – ', style: TextStyle(color: Colors.white70)),
      _field(_end, 'segment-end-$id'),
      IconButton(
        tooltip: '试看（从起点前 2 秒播放）',
        color: Colors.white70,
        icon: const Icon(Icons.play_circle_outline),
        onPressed: widget.onPreview,
      ),
      IconButton(
        tooltip: '删除',
        color: Colors.white70,
        icon: const Icon(Icons.delete_outline),
        onPressed: widget.onDelete,
      ),
    ]);
  }
}
