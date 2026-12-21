import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/library/library_models.dart';
import 'package:jump_player/domain/playback/audio_fingerprint.dart';
import 'package:jump_player/domain/playback/audio_pcm_source.dart';
import 'package:jump_player/domain/playback/skip_segment.dart';
import 'package:jump_player/infra/config/preferences_detect_store.dart';
import 'package:jump_player/state/app_log.dart';
import 'package:jump_player/state/segment_sync.dart';
import 'package:jump_player/state/skip_segment_providers.dart';

final detectStoreProvider =
    Provider<PreferencesDetectStore>((ref) => PreferencesDetectStore());

class AutoDetectState {
  const AutoDetectState({
    this.running = false,
    this.show,
    this.dirPath,
    this.done = 0,
    this.total = 0,
    this.found = 0,
  });

  final bool running;

  /// Title and folder of the show being analyzed.
  final String? show;
  final String? dirPath;

  /// Episodes analyzed / to analyze in that show.
  final int done;
  final int total;

  /// Segments detected so far in this run.
  final int found;
}

/// Detects each show's OP and ED with no marking at all: the same song plays
/// in every episode, so the longest stretch of audio two neighbouring
/// episodes share near their start is the OP, and near their end the ED.
/// Results go into the per-episode skip segments, which playback skips
/// automatically; segments the user already has are never overwritten.
class AutoSegmentDetector extends StateNotifier<AutoDetectState> {
  AutoSegmentDetector(this._ref) : super(const AutoDetectState());

  final Ref _ref;

  /// Where to look: the OP within the first [headWindow] (capped at half the
  /// episode), the ED within the last [tailWindow].
  static const headWindow = Duration(minutes: 8);
  static const tailWindow = Duration(minutes: 6);

  /// Shared audio shorter than this isn't treated as an OP/ED.
  static const minLength = Duration(seconds: 20);

  int _generation = 0;

  void _log(String m) {
    try {
      _ref.read(appLogProvider.notifier).add('[识别] $m');
    } catch (_) {
      // Logging must never break detection (e.g. after app teardown).
    }
  }

  static String _t(int ms) {
    final s = ms / 1000;
    final m = s ~/ 60;
    return '$m:${(s - m * 60).toStringAsFixed(2).padLeft(5, '0')}';
  }

  static String _seg(SkipSegment s) =>
      '${_t(s.startMs)}–${_t(s.endMs)}（${(s.lengthMs / 1000).toStringAsFixed(1)}s）';

  /// Analyzes every show (group) of [series] that has episodes not analyzed
  /// yet, starting with the group at [firstDir]. A newer call supersedes a
  /// running one.
  Future<void> analyzeSeries(Series series, {String? firstDir}) async {
    final gen = ++_generation;
    final groups = [...series.groups]
      ..sort((a, b) => (a.dirPath == firstDir ? 0 : 1)
          .compareTo(b.dirPath == firstDir ? 0 : 1));
    var found = 0;
    final sw = Stopwatch()..start();
    _log('开始：${groups.length} 部剧');
    try {
      final analyzedCtl = _ref.read(analyzedEpisodesProvider.notifier);
      await analyzedCtl.ready;
      await _ref.read(skipSegmentsProvider.notifier).ready;
      final analyzed = {..._ref.read(analyzedEpisodesProvider)};
      for (final g in groups) {
        if (gen != _generation || !mounted) return;
        found += await _analyzeGroup(g, analyzed, gen, found);
      }
      _log('全部完成：找到 $found 段，用时 ${sw.elapsedMilliseconds}ms');
    } catch (e) {
      // Detection is best effort; never let it disturb playback.
      _log('出错中止：$e');
    } finally {
      if (gen == _generation && mounted) {
        state = AutoDetectState(found: found);
      }
    }
  }

  Future<int> _analyzeGroup(
      SeriesGroup g, Set<String> analyzed, int gen, int foundSoFar) async {
    final eps = g.episodes;
    if (eps.length < 2) {
      _log('「${g.title}」只有 ${eps.length} 集，跳过（需要至少两集比对）');
      return 0;
    }
    final fresh = <int>{
      for (var i = 0; i < eps.length; i++)
        if (!analyzed.contains(eps[i].path)) i,
    };
    if (fresh.isEmpty) {
      _log('「${g.title}」${eps.length} 集都分析过了，跳过');
      return 0;
    }
    // Fresh episodes plus their neighbours to compare against.
    final needed = <int>{
      for (final i in fresh) ...[i - 1, i, i + 1],
    }..removeWhere((i) => i < 0 || i >= eps.length);
    final order = needed.toList()..sort();
    _log('「${g.title}」共 ${eps.length} 集，新的 ${fresh.length} 集，'
        '需要读取 ${order.length} 集');

    state = AutoDetectState(
        running: true,
        show: g.title,
        dirPath: g.dirPath,
        total: order.length,
        found: foundSoFar);
    final pcm = _ref.read(audioPcmSourceProvider);
    final prints = <int, _EpisodePrint>{};
    for (var n = 0; n < order.length; n++) {
      if (gen != _generation || !mounted) return 0;
      final i = order[n];
      final t0 = Stopwatch()..start();
      try {
        final p = await _printEpisode(pcm, eps[i].path);
        prints[i] = p;
        _log('  读取 ${eps[i].fileName}：时长 ${_t(p.durationMs)}，'
            '开头 0:00–${_t(p.headEndMs)}，结尾 ${_t(p.tailStartMs)}–${_t(p.durationMs)}，'
            '用时 ${t0.elapsedMilliseconds}ms');
      } catch (e) {
        // Unreadable episode: just compare the others.
        _log('  读取 ${eps[i].fileName} 失败：$e');
      }
      state = AutoDetectState(
          running: true,
          show: g.title,
          dirPath: g.dirPath,
          done: n + 1,
          total: order.length,
          found: foundSoFar);
    }

    // Candidates from each neighbouring pair; per episode keep the longest.
    final heads = <int, SkipSegment>{};
    final tails = <int, SkipSegment>{};
    void keep(Map<int, SkipSegment> m, int i, SkipSegment s) {
      final cur = m[i];
      if (cur == null || s.lengthMs > cur.lengthMs) m[i] = s;
    }

    for (var i = 0; i + 1 < eps.length; i++) {
      final a = prints[i], b = prints[i + 1];
      if (a == null || b == null) continue;
      if (!fresh.contains(i) && !fresh.contains(i + 1)) continue;
      final pair = '${eps[i].fileName} ↔ ${eps[i + 1].fileName}';
      final head = _unlessDuplicate(
          await Isolate.run(
              () => findCommonRun(a.head, b.head, minLength: minLength)),
          a.headEndMs - a.headStartMs,
          b.headEndMs - b.headStartMs,
          '片头 $pair');
      if (head != null) {
        final sa = _segment(a.headStartMs, head.aStart, head.length);
        final sb = _segment(b.headStartMs, head.bStart, head.bLength);
        keep(heads, i, sa);
        keep(heads, i + 1, sb);
        _log('  片头 $pair：${_seg(sa)} ↔ ${_seg(sb)}，'
            '差异 ${(head.bitErrorRate * 100).toStringAsFixed(0)}%');
      } else {
        _log('  片头 $pair：没有 ≥${minLength.inSeconds}s 的共同声音');
      }
      final tail = _unlessDuplicate(
          await Isolate.run(
              () => findCommonRun(a.tail, b.tail, minLength: minLength)),
          a.durationMs - a.tailStartMs,
          b.durationMs - b.tailStartMs,
          '片尾 $pair');
      if (tail != null) {
        final sa = _segment(a.tailStartMs, tail.aStart, tail.length);
        final sb = _segment(b.tailStartMs, tail.bStart, tail.bLength);
        keep(tails, i, sa);
        keep(tails, i + 1, sb);
        _log('  片尾 $pair：${_seg(sa)} ↔ ${_seg(sb)}，'
            '差异 ${(tail.bitErrorRate * 100).toStringAsFixed(0)}%');
      } else {
        _log('  片尾 $pair：没有 ≥${minLength.inSeconds}s 的共同声音');
      }
    }
    if (gen != _generation || !mounted) return 0;

    // Only fresh episodes get results: an already analyzed one may have had
    // a detected segment deleted on purpose.
    final detected = <String, List<SkipSegment>>{};
    var count = 0;
    for (final i in fresh.toList()..sort()) {
      final segs = [if (heads[i] != null) heads[i]!, if (tails[i] != null) tails[i]!];
      count += segs.length;
      if (segs.isNotEmpty) detected[eps[i].path] = segs;
      _log('  结果 ${eps[i].fileName}：'
          '${segs.isEmpty ? '没找到' : segs.map(_seg).join('，')}');
    }
    await _ref.read(skipSegmentsProvider.notifier).addDetected(detected);
    final done = [for (final i in fresh) if (prints[i] != null) eps[i].path];
    analyzed.addAll(done);
    await _ref.read(analyzedEpisodesProvider.notifier).addAll(done);
    return count;
  }

  /// Two files whose searched windows are (almost) entirely the same are
  /// the same episode from two releases, not an OP/ED: ignore that pair.
  CommonRun? _unlessDuplicate(
      CommonRun? run, int windowAMs, int windowBMs, String what) {
    if (run == null) return null;
    final window = min(windowAMs, windowBMs);
    if (run.length.inMilliseconds >= window * 0.9) {
      _log('  $what：几乎整段都相同（${(run.length.inMilliseconds / 1000).toStringAsFixed(0)}s），'
          '应该是同一集的重复文件，忽略');
      return null;
    }
    return run;
  }

  static SkipSegment _segment(int windowStartMs, Duration at, Duration len) {
    final start = windowStartMs + at.inMilliseconds;
    return SkipSegment(start, start + len.inMilliseconds, auto: true);
  }

  Future<_EpisodePrint> _printEpisode(AudioPcmSource pcm, String path) async {
    final durMs = (await pcm.probeDuration(path)).inMilliseconds;
    final headEnd = min(headWindow.inMilliseconds, durMs ~/ 2);
    final tailStart = max(headEnd, durMs - tailWindow.inMilliseconds);
    final headAudio = await pcm.decode(
        path, Duration.zero, Duration(milliseconds: headEnd));
    final tailAudio = await pcm.decode(path, Duration(milliseconds: tailStart),
        Duration(milliseconds: durMs - tailStart));
    final head = await Isolate.run(() => fingerprint(headAudio));
    final tail = await Isolate.run(() => fingerprint(tailAudio));
    return _EpisodePrint(head, 0, tail, tailStart, headEnd, durMs);
  }
}

class _EpisodePrint {
  const _EpisodePrint(this.head, this.headStartMs, this.tail, this.tailStartMs,
      this.headEndMs, this.durationMs);

  final Uint16List head;
  final int headStartMs;
  final Uint16List tail;
  final int tailStartMs;
  final int headEndMs;
  final int durationMs;
}

final autoSegmentDetectorProvider =
    StateNotifierProvider<AutoSegmentDetector, AutoDetectState>(
        (ref) => AutoSegmentDetector(ref));

/// Paths of episodes automatic detection has already analyzed (whether or
/// not it found anything), persisted.
class AnalyzedEpisodesController extends StateNotifier<Set<String>> {
  AnalyzedEpisodesController(this._store) : super(const {}) {
    ready = _load();
  }

  final PreferencesDetectStore _store;
  bool _dirty = false;

  /// Completes once the saved set has been loaded.
  late final Future<void> ready;

  Future<void> _load() async {
    final loaded = await _store.load();
    if (mounted && !_dirty) state = loaded;
  }

  Future<void> addAll(Iterable<String> paths) async {
    await ready;
    await _write({...state, ...paths});
  }

  /// Returns how many paths were dropped.
  Future<int> removeWhere(bool Function(String path) test) async {
    await ready;
    final next = {...state}..removeWhere(test);
    final removed = state.length - next.length;
    if (removed > 0) await _write(next);
    return removed;
  }

  Future<void> _write(Set<String> next) async {
    _dirty = true;
    state = next;
    await _store.save(next);
  }
}

final analyzedEpisodesProvider =
    StateNotifierProvider<AnalyzedEpisodesController, Set<String>>(
        (ref) => AnalyzedEpisodesController(ref.watch(detectStoreProvider)));
