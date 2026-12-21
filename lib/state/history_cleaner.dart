import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/state/auto_segment_detector.dart';
import 'package:jump_player/state/skip_providers.dart';
import 'package:jump_player/state/skip_segment_providers.dart';

/// Removes saved per-episode / per-folder records (skip segments, detection
/// history, intro/outro settings) of videos that no longer exist, since
/// watched episodes get cleaned off disk regularly.
class HistoryCleaner {
  HistoryCleaner(this._ref);

  final Ref _ref;

  /// Cleans records under [root] only: a folder the user opened and the app
  /// can currently read. Elsewhere "missing" can't be told apart from "on a
  /// drive that isn't plugged in" or "not accessible from the sandbox", so
  /// those records are left until their folder is opened. Returns how many
  /// records were removed.
  Future<int> cleanUnder(String root) async {
    if (!Directory(root).existsSync()) return 0;
    final base = root.endsWith('/') || root.endsWith('\\')
        ? root.substring(0, root.length - 1)
        : root;
    bool gone(String path) {
      final inside = path.startsWith('$base/') || path.startsWith('$base\\');
      return inside &&
          FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound;
    }

    var removed = 0;
    removed +=
        await _ref.read(skipSegmentsProvider.notifier).removeEpisodesWhere(gone);
    removed +=
        await _ref.read(analyzedEpisodesProvider.notifier).removeWhere(gone);
    removed += await _ref.read(skipConfigProvider.notifier).removeWhere(gone);
    return removed;
  }
}

final historyCleanerProvider =
    Provider<HistoryCleaner>((ref) => HistoryCleaner(ref));
