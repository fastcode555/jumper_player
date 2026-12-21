import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/playback/skip_segment.dart';
import 'package:jump_player/infra/config/preferences_segment_store.dart';

final segmentStoreProvider =
    Provider<PreferencesSegmentStore>((ref) => PreferencesSegmentStore());

/// Skip segments of every episode, keyed by episode file path. Each list is
/// kept sorted by start and free of overlaps.
class SkipSegmentsController
    extends StateNotifier<Map<String, List<SkipSegment>>> {
  SkipSegmentsController(this._store) : super(const {}) {
    ready = _load();
  }

  final PreferencesSegmentStore _store;
  bool _dirty = false;

  /// Completes once the saved segments have been loaded.
  late final Future<void> ready;

  Future<void> _load() async {
    final loaded = await _store.load();
    // Don't clobber a write that landed while loading.
    if (mounted && !_dirty) state = loaded;
  }

  List<SkipSegment> segmentsFor(String episodePath) =>
      state[episodePath] ?? const [];

  /// Adds [segment], replacing any existing segment it overlaps. Ignores
  /// empty or inverted ranges.
  Future<void> add(String episodePath, SkipSegment segment) {
    return addAll({episodePath: segment});
  }

  /// [add] for several episodes in one write.
  Future<void> addAll(Map<String, SkipSegment> byEpisode) async {
    final copy = Map<String, List<SkipSegment>>.from(state);
    for (final e in byEpisode.entries) {
      final seg = e.value;
      if (seg.endMs <= seg.startMs || seg.startMs < 0) continue;
      final list = [
        for (final s in copy[e.key] ?? const <SkipSegment>[])
          if (!s.overlaps(seg)) s,
        seg,
      ]..sort((a, b) => a.startMs.compareTo(b.startMs));
      copy[e.key] = list;
    }
    await _write(copy);
  }

  /// Adds automatically detected segments. They replace earlier detected
  /// segments they overlap, but never a segment the user marked or adjusted
  /// by hand.
  Future<void> addDetected(Map<String, List<SkipSegment>> byEpisode) async {
    await ready;
    final copy = Map<String, List<SkipSegment>>.from(state);
    var changed = false;
    for (final e in byEpisode.entries) {
      final list = [...copy[e.key] ?? const <SkipSegment>[]];
      for (final seg in e.value) {
        if (seg.endMs <= seg.startMs || seg.startMs < 0) continue;
        if (list.any((s) => !s.auto && s.overlaps(seg))) continue;
        list.removeWhere((s) => s.overlaps(seg));
        list.add(seg);
        changed = true;
      }
      list.sort((a, b) => a.startMs.compareTo(b.startMs));
      if (list.isNotEmpty) copy[e.key] = list;
    }
    if (changed) await _write(copy);
  }

  Future<void> replace(
      String episodePath, SkipSegment old, SkipSegment updated) async {
    final copy = Map<String, List<SkipSegment>>.from(state);
    copy[episodePath] = [
      for (final s in copy[episodePath] ?? const <SkipSegment>[])
        if (s != old) s,
    ];
    if (copy[episodePath]!.isEmpty) copy.remove(episodePath);
    state = copy;
    await add(episodePath, updated);
  }

  Future<void> remove(String episodePath, SkipSegment segment) async {
    final copy = Map<String, List<SkipSegment>>.from(state);
    final list = [
      for (final s in copy[episodePath] ?? const <SkipSegment>[])
        if (s != segment) s,
    ];
    if (list.isEmpty) {
      copy.remove(episodePath);
    } else {
      copy[episodePath] = list;
    }
    await _write(copy);
  }

  /// Keep segments attached to an episode after it is renamed on disk.
  Future<void> movePath(String oldPath, String newPath) async {
    if (oldPath == newPath || !state.containsKey(oldPath)) return;
    final copy = Map<String, List<SkipSegment>>.from(state);
    copy[newPath] = copy.remove(oldPath)!;
    await _write(copy);
  }

  /// [movePath] for every episode under a renamed directory.
  Future<void> moveDirectory(String oldDir, String newDir) async {
    if (oldDir == newDir) return;
    final copy = <String, List<SkipSegment>>{};
    var changed = false;
    for (final e in state.entries) {
      if (e.key.startsWith('$oldDir/') || e.key.startsWith('$oldDir\\')) {
        copy['$newDir${e.key.substring(oldDir.length)}'] = e.value;
        changed = true;
      } else {
        copy[e.key] = e.value;
      }
    }
    if (changed) await _write(copy);
  }

  /// Drops the segments of every episode whose path matches [test].
  /// Returns how many episodes were dropped.
  Future<int> removeEpisodesWhere(bool Function(String path) test) async {
    await ready;
    final copy = Map<String, List<SkipSegment>>.from(state)
      ..removeWhere((k, _) => test(k));
    final removed = state.length - copy.length;
    if (removed > 0) await _write(copy);
    return removed;
  }

  Future<void> _write(Map<String, List<SkipSegment>> next) async {
    _dirty = true;
    state = next;
    await _store.save(next);
  }
}

final skipSegmentsProvider = StateNotifierProvider<SkipSegmentsController,
        Map<String, List<SkipSegment>>>(
    (ref) => SkipSegmentsController(ref.watch(segmentStoreProvider)));

/// Start of a segment being marked in the current episode, waiting for its
/// end mark: (episode path, start ms).
final pendingSegmentStartProvider =
    StateProvider<({String path, int startMs})?>((ref) => null);
