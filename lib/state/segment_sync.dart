import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/library/library_models.dart';
import 'package:jump_player/domain/playback/audio_fingerprint.dart';
import 'package:jump_player/domain/playback/audio_pcm_source.dart';
import 'package:jump_player/domain/playback/skip_segment.dart';
import 'package:jump_player/infra/playback/mpv_audio_pcm_source.dart';
import 'package:jump_player/state/skip_segment_providers.dart';

final audioPcmSourceProvider =
    Provider<AudioPcmSource>((ref) => MpvAudioPcmSource());

class SegmentSyncState {
  const SegmentSyncState({
    this.running = false,
    this.done = 0,
    this.total = 0,
    this.found = 0,
    this.missed = const [],
    this.error,
  });

  final bool running;

  /// Episodes processed / to process.
  final int done;
  final int total;

  /// Segments located in other episodes.
  final int found;

  /// One "文件名: 第N段" line per segment that wasn't found.
  final List<String> missed;
  final String? error;

  SegmentSyncState copyWith({
    bool? running,
    int? done,
    int? total,
    int? found,
    List<String>? missed,
    String? error,
  }) =>
      SegmentSyncState(
        running: running ?? this.running,
        done: done ?? this.done,
        total: total ?? this.total,
        found: found ?? this.found,
        missed: missed ?? this.missed,
        error: error ?? this.error,
      );
}

/// Finds the skip segments marked in one episode in the other episodes of the
/// same show by matching their audio, then saves them there. The same OP/ED
/// song is identical across episodes even when its position shifts (cold
/// opens of different lengths), so audio pins it down to ~25 ms.
class SegmentSyncController extends StateNotifier<SegmentSyncState> {
  SegmentSyncController(this._ref) : super(const SegmentSyncState());

  final Ref _ref;

  /// How far around the expected position to look in another episode.
  static const searchMargin = Duration(minutes: 5);

  Future<void> sync({
    required Episode source,
    required List<Episode> targets,
  }) async {
    if (state.running) return;
    final segments = _ref
        .read(skipSegmentsProvider.notifier)
        .segmentsFor(source.path);
    final others = targets.where((e) => e.path != source.path).toList();
    if (segments.isEmpty || others.isEmpty) return;

    state = SegmentSyncState(running: true, total: others.length);
    final pcm = _ref.read(audioPcmSourceProvider);
    try {
      final srcDuration = await pcm.probeDuration(source.path);
      final clips = <Uint16List>[];
      for (final s in segments) {
        final audio =
            await pcm.decode(source.path, s.start, s.end - s.start);
        clips.add(await Isolate.run(() => fingerprint(audio)));
      }

      var found = 0;
      final missed = <String>[];
      for (var i = 0; i < others.length; i++) {
        final ep = others[i];
        try {
          final duration = await pcm.probeDuration(ep.path);
          final results = <SkipSegment>[];
          for (var k = 0; k < segments.length; k++) {
            final hit = await _locate(
                pcm, ep.path, duration, srcDuration, segments[k], clips[k]);
            if (hit == null) {
              missed.add('${ep.fileName}: 第${k + 1}段');
            } else {
              results.add(hit);
            }
          }
          for (final r in results) {
            await _ref.read(skipSegmentsProvider.notifier).add(ep.path, r);
          }
          found += results.length;
        } catch (e) {
          missed.add('${ep.fileName}: 读取失败（$e）');
        }
        if (!mounted) return;
        state = state.copyWith(done: i + 1, found: found, missed: [...missed]);
      }
      state = state.copyWith(running: false);
    } catch (e) {
      if (mounted) state = state.copyWith(running: false, error: '$e');
    }
  }

  Future<SkipSegment?> _locate(
    AudioPcmSource pcm,
    String path,
    Duration duration,
    Duration srcDuration,
    SkipSegment seg,
    Uint16List clip,
  ) async {
    // Songs near the start (OP) keep their distance from the start; songs
    // near the end (ED) keep their distance from the end.
    final fromEnd = seg.startMs > srcDuration.inMilliseconds / 2;
    final expectedMs = fromEnd
        ? duration.inMilliseconds - (srcDuration.inMilliseconds - seg.startMs)
        : seg.startMs;
    final marginMs = searchMargin.inMilliseconds;
    final winStart = max(0, expectedMs - marginMs);
    final winEnd =
        min(duration.inMilliseconds, expectedMs + seg.lengthMs + marginMs);
    if (winEnd - winStart < seg.lengthMs) return null;

    final audio = await pcm.decode(path, Duration(milliseconds: winStart),
        Duration(milliseconds: winEnd - winStart));
    final match =
        await Isolate.run(() => findClip(clip, fingerprint(audio)));
    if (match == null) return null;
    final start = winStart + match.offset.inMilliseconds;
    final end = min(start + seg.lengthMs, duration.inMilliseconds);
    return SkipSegment(start, end);
  }
}

final segmentSyncProvider =
    StateNotifierProvider<SegmentSyncController, SegmentSyncState>(
        (ref) => SegmentSyncController(ref));
