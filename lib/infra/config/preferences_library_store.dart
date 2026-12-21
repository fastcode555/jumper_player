import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the last opened library folder and the episode last selected in
/// it, so the player can restore them on the next launch.
class PreferencesLibraryStore {
  static const String _folderKey = 'last_library_folder_v1';
  static const String _episodeKey = 'last_library_episode_v1';
  static const String _bookmarkKey = 'last_library_bookmark_v1';

  Future<String?> loadLastFolder() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_folderKey);
  }

  Future<String?> loadLastEpisode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_episodeKey);
  }

  /// Access token for the last folder (see FolderBookmarks).
  Future<String?> loadLastBookmark() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_bookmarkKey);
  }

  Future<void> saveLastFolder(String path, {String? bookmark}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_folderKey, path);
    if (bookmark == null) {
      await prefs.remove(_bookmarkKey);
    } else {
      await prefs.setString(_bookmarkKey, bookmark);
    }
    // A new folder invalidates the previously remembered episode.
    await prefs.remove(_episodeKey);
  }

  Future<void> saveLastEpisode(String path) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_episodeKey, path);
  }
}
