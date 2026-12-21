import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/domain/library/library_models.dart';
import 'package:jump_player/domain/library/library_scanner.dart';
import 'package:jump_player/infra/config/preferences_library_store.dart';
import 'package:jump_player/infra/fs/file_system_ops.dart';
import 'package:jump_player/infra/fs/folder_bookmarks.dart';
import 'package:jump_player/state/app_log.dart';
import 'package:jump_player/state/auto_segment_detector.dart';
import 'package:jump_player/state/history_cleaner.dart';
import 'package:jump_player/state/name_clean_providers.dart';
import 'package:jump_player/state/playback_queue.dart';
import 'package:jump_player/state/skip_segment_providers.dart';

class LibraryActions {
  LibraryActions(this._scanner, this._ref);

  final LibraryScanner _scanner;
  final Ref _ref;
  String? _currentRoot;

  PlaybackQueueController get _queue =>
      _ref.read(playbackQueueProvider.notifier);

  FileSystemOps get _ops => _ref.read(fileSystemOpsProvider);

  PreferencesLibraryStore get _store => _ref.read(libraryStoreProvider);

  void _log(String m) {
    try {
      _ref.read(appLogProvider.notifier).add(m);
    } catch (_) {
      // Logging must never break the caller (e.g. after app teardown).
    }
  }

  Future<void> openFolder(String path) async {
    final config = _ref.read(nameCleanConfigProvider);
    final series = await _scanner.scan(path, config);
    _currentRoot = path;
    final bookmark = await _ref.read(folderBookmarksProvider).create(path);
    await _store.saveLastFolder(path, bookmark: bookmark);
    _log('[文件夹] 打开 $path：${series.groups.length} 部剧，'
        '${series.episodes.length} 集；访问书签${bookmark == null ? '保存失败' : '已保存'}');
    await _queue.loadSeries(series);
    _detectSegments(series);
  }

  /// Background work after a folder is (re)loaded, never blocking playback:
  /// drop records of videos deleted since, then find OP/ED of every show.
  void _detectSegments(Series series) {
    _cleanHistory();
    _ref.read(autoSegmentDetectorProvider.notifier).analyzeSeries(series,
        firstDir: _ref.read(playbackQueueProvider).currentGroupDirPath);
  }

  void _cleanHistory() {
    final root = _currentRoot;
    if (root == null) return;
    _ref.read(historyCleanerProvider).cleanUnder(root).then((n) {
      _log('[清理] $root 下已删除视频的记录：清掉 $n 条');
    }).catchError((Object e) {
      _log('[清理] 出错：$e');
    });
  }

  /// Re-open the folder from the previous session, positioned on the episode
  /// that was last selected, without starting playback. Does nothing if no
  /// folder was remembered, it no longer exists, or a folder was already
  /// opened in this session.
  Future<void> restoreLastFolder() async {
    final bookmark = await _store.loadLastBookmark();
    final path = bookmark != null
        ? await _ref.read(folderBookmarksProvider).resolve(bookmark)
        : await _store.loadLastFolder();
    _log('[文件夹] 启动恢复：${bookmark != null ? '用书签' : '没有书签，用路径'} → ${path ?? '无'}');
    if (path == null || !Directory(path).existsSync()) return;
    final lastEpisode = await _store.loadLastEpisode();
    await _ref.read(nameCleanConfigProvider.notifier).ready;
    if (_currentRoot != null) return;
    final config = _ref.read(nameCleanConfigProvider);
    final series = await _scanner.scan(path, config);
    if (_currentRoot != null) return;
    _currentRoot = path;
    final idx = lastEpisode == null
        ? 0
        : series.episodes.indexWhere((e) => e.path == lastEpisode);
    _log('[文件夹] 已恢复 $path：${series.episodes.length} 集，停在第 ${idx < 0 ? 1 : idx + 1} 集（未播放）');
    await _queue.loadSeries(series,
        startAt: idx < 0 ? 0 : idx, autoPlay: false);
    _detectSegments(series);
  }

  Future<void> reapplyCurrent() async {
    final root = _currentRoot;
    if (root == null) return;
    final config = _ref.read(nameCleanConfigProvider);
    final series = await _scanner.scan(root, config);
    _queue.remapSeries(series);
  }

  Future<void> revealEpisode(Episode ep) => _ops.reveal(ep.path);

  Future<void> renameEpisode(Episode ep, String newBaseName) async {
    final newPath = await _ops.rename(ep.path, newBaseName);
    await _ref.read(skipSegmentsProvider.notifier).movePath(ep.path, newPath);
    final root = _currentRoot;
    if (root == null) return;
    final config = _ref.read(nameCleanConfigProvider);
    final series = await _scanner.scan(root, config);
    _queue.remapSeriesByPath(series, oldPath: ep.path, newPath: newPath);
  }

  Future<void> deleteEpisode(Episode ep) async {
    await _ops.moveToTrash(ep.path);
    final dir = _parentPath(ep.path);
    if (!_dirHasVideo(dir)) {
      await _ops.moveToTrash(dir);
    }
    await _rescan();
  }

  Future<void> revealFolder(SeriesGroup group) => _ops.reveal(group.dirPath);

  Future<void> renameFolder(SeriesGroup group, String newName) async {
    if (isRootGroup(group)) {
      throw StateError('Cannot rename the opened root folder');
    }
    final oldDir = group.dirPath;
    final newDir = await _ops.renameDirectory(oldDir, newName);
    await _ref.read(skipSegmentsProvider.notifier).moveDirectory(oldDir, newDir);
    final root = _currentRoot;
    if (root == null) return;
    final config = _ref.read(nameCleanConfigProvider);
    final series = await _scanner.scan(root, config);
    final currentPath = _ref.read(playbackQueueProvider).currentEpisode?.path;
    if (currentPath != null && currentPath.startsWith('$oldDir/')) {
      final newPath = '$newDir${currentPath.substring(oldDir.length)}';
      _queue.remapSeriesByPath(series, oldPath: currentPath, newPath: newPath);
    } else {
      _queue.remapSeries(series);
    }
  }

  Future<void> deleteFolder(SeriesGroup group) async {
    if (isRootGroup(group)) {
      throw StateError('Cannot delete the opened root folder');
    }
    await _ops.moveToTrash(group.dirPath);
    await _rescan();
  }

  bool isRootGroup(SeriesGroup g) => g.dirPath == _currentRoot;

  Future<void> _rescan() async {
    final root = _currentRoot;
    if (root == null) return;
    final config = _ref.read(nameCleanConfigProvider);
    final series = await _scanner.scan(root, config);
    _queue.remapSeries(series);
    _cleanHistory();
  }

  bool _dirHasVideo(String dir) {
    final d = Directory(dir);
    if (!d.existsSync()) return false;
    for (final e in d.listSync(followLinks: false)) {
      if (e is File) {
        final n = e.path.toLowerCase();
        if (LibraryScanner.videoExtensions.any((ext) => n.endsWith(ext))) {
          return true;
        }
      }
    }
    return false;
  }

  static String _parentPath(String path) {
    final norm = path.endsWith('/') || path.endsWith('\\')
        ? path.substring(0, path.length - 1)
        : path;
    final i = norm.lastIndexOf('/') > norm.lastIndexOf('\\')
        ? norm.lastIndexOf('/')
        : norm.lastIndexOf('\\');
    return i >= 0 ? norm.substring(0, i) : norm;
  }
}

final libraryActionsProvider = Provider<LibraryActions>((ref) {
  return LibraryActions(LibraryScanner(), ref);
});

final folderBookmarksProvider =
    Provider<FolderBookmarks>((ref) => FolderBookmarks());

final libraryStoreProvider =
    Provider<PreferencesLibraryStore>((ref) => PreferencesLibraryStore());

/// Persists the currently selected episode whenever it changes, so
/// [LibraryActions.restoreLastFolder] can resume on it next launch.
final lastEpisodePersisterProvider = Provider<void>((ref) {
  ref.listen<String?>(
    playbackQueueProvider.select((s) => s.currentEpisode?.path),
    (_, path) {
      if (path != null) ref.read(libraryStoreProvider).saveLastEpisode(path);
    },
  );
});

final fileSystemOpsProvider =
    Provider<FileSystemOps>((ref) => DefaultFileSystemOps());
