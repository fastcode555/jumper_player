import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/state/app_log.dart';
import 'package:jump_player/state/playback_providers.dart';
import 'package:jump_player/state/playback_queue.dart';
import 'package:jump_player/state/playback_settings.dart';
import 'package:jump_player/state/skip_providers.dart';
import 'package:jump_player/state/skip_segment_providers.dart';
import 'package:jump_player/domain/playback/skip_segment.dart';

class SkipWatcher {
  SkipWatcher(this._ref) {
    // Keep durationProvider's underlying stream subscription alive so its
    // value is up to date by the time a position update is handled (a
    // StreamProvider only starts listening to its stream once it is
    // watched/listened to at least once).
    // Remember which episode each duration belongs to: right after switching
    // episodes the provider still holds the previous file's duration, and
    // judging "near the end" with it would skip the new episode.
    _durationSub =
        _ref.listen<AsyncValue<Duration>>(durationProvider, (_, next) {
      _durationPath = _ref.read(playbackQueueProvider).currentEpisode?.path;
    });
    _sub = _ref.listen<AsyncValue<Duration>>(positionProvider, (_, next) {
      final pos = next.value;
      if (pos != null) _onPosition(pos);
    });
  }

  final Ref _ref;
  late final ProviderSubscription<AsyncValue<Duration>> _sub;
  late final ProviderSubscription<AsyncValue<Duration>> _durationSub;

  // Retry the intro seek up to this many position ticks. A seek issued right
  // after open/play is often dropped by media_kit before it is ready to seek,
  // so one attempt is unreliable; this bounds the retry to the episode's
  // startup window so we never fight a user who scrubs into the opening.
  static const int _maxIntroAttempts = 40;

  // A segment is skipped only when playback reaches it within this window
  // after its start, i.e. by playing into it (or re-trying a dropped seek),
  // not when the user scrubs into its middle on purpose.
  static const int _segmentEntryWindowMs = 1500;

  // A segment ending this close to EOF is treated like an outro.
  static const int _segmentEndSlackMs = 1000;

  // A segment starting this close to the start of the file is skipped from
  // 0, so not even its first fraction of a second is heard.
  static const int _segmentStartSlackMs = 1000;

  String? _episodePath;
  String? _durationPath;
  bool _introDone = false;
  bool _outroDone = false;
  int _introAttempts = 0;
  SkipSegment? _lastSkipped;

  void _onPosition(Duration pos) {
    final queue = _ref.read(playbackQueueProvider);
    final path = queue.currentEpisode?.path;
    if (path != _episodePath) {
      _episodePath = path;
      _introDone = false;
      _outroDone = false;
      _introAttempts = 0;
      _lastSkipped = null;
    }
    if (path != null && _skipSegment(path, pos)) return;

    final dirPath = queue.currentGroupDirPath;
    if (dirPath == null) return;
    final cfg = _ref.read(skipConfigProvider.notifier).configFor(dirPath);
    final d = _durationMs(path) ~/ 1000;
    final p = pos.inSeconds;

    // Intro: keep re-issuing the seek until the position actually reaches the
    // intro end, then mark done. This survives the dropped-seek race above.
    if (!_introDone && cfg.introSeconds > 0 && (d == 0 || cfg.introSeconds < d)) {
      if (p >= cfg.introSeconds) {
        _introDone = true;
      } else if (_introAttempts < _maxIntroAttempts) {
        _introAttempts++;
        _ref
            .read(playerEngineProvider)
            .seek(Duration(seconds: cfg.introSeconds));
        return;
      } else {
        _introDone = true;
      }
    }

    // Outro: advance before the credits. This never double-advances with
    // PlaybackQueueController's own completedStream-based auto-next: outro
    // fires strictly before EOF (outroSeconds > 0), and calling next() ->
    // engine.open() on the next file suppresses the old media's `completed`
    // event, so the two advance paths are temporally disjoint per episode.
    // When auto-advance is OFF we intentionally leave _outroDone unset so the
    // skip can still fire once the user turns auto-advance back on mid-outro.
    if (!_outroDone &&
        cfg.outroSeconds > 0 &&
        d > 0 &&
        p >= d - cfg.outroSeconds) {
      if (_ref.read(autoAdvanceProvider)) {
        _outroDone = true;
        _ref.read(playbackQueueProvider.notifier).next();
      }
    }
  }

  /// The current episode's duration, or 0 while it isn't known yet.
  int _durationMs(String? path) {
    if (path == null || path != _durationPath) return 0;
    return (_ref.read(durationProvider).value ?? Duration.zero).inMilliseconds;
  }

  /// Seeks past (or advances over) a skip segment playback just entered.
  /// Returns true if it acted.
  bool _skipSegment(String path, Duration pos) {
    final segs = _ref.read(skipSegmentsProvider.notifier).segmentsFor(path);
    if (segs.isEmpty) return false;
    final p = pos.inMilliseconds;
    final d = _durationMs(path);
    for (final s in segs) {
      final start = s.startMs <= _segmentStartSlackMs ? 0 : s.startMs;
      if (p < start || p >= s.endMs) continue;
      if (p >= start + _segmentEntryWindowMs) return false;
      final reachesEnd = d > 0 && s.endMs >= d - _segmentEndSlackMs;
      if (reachesEnd && _ref.read(autoAdvanceProvider)) {
        if (!_outroDone) {
          _outroDone = true;
          _ref.read(appLogProvider.notifier).add(
              '[跳过] 片段 ${s.startMs}–${s.endMs}ms 到片尾，直接下一集');
          _ref.read(playbackQueueProvider.notifier).next();
        }
      } else {
        if (_lastSkipped != s) {
          _lastSkipped = s;
          _ref.read(appLogProvider.notifier).add(
              '[跳过] 在 ${p}ms 进入片段 ${s.startMs}–${s.endMs}ms，跳到 ${s.endMs}ms');
        }
        _ref.read(playerEngineProvider).seek(s.end);
      }
      return true;
    }
    return false;
  }

  void dispose() {
    _sub.close();
    _durationSub.close();
  }
}

final skipWatcherProvider = Provider<SkipWatcher>((ref) {
  final w = SkipWatcher(ref);
  ref.onDispose(w.dispose);
  return w;
});
