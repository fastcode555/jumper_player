import 'dart:io';

import 'package:flutter/services.dart';

/// Keeps access to user-picked folders across launches. On macOS the app is
/// sandboxed, so a remembered path alone is unreadable after a restart; a
/// security-scoped bookmark restores the access. Elsewhere the path itself
/// is the "bookmark".
class FolderBookmarks {
  static const _channel = MethodChannel('jump_player/bookmarks');

  /// Returns an opaque token for [path], or null if it can't be created.
  Future<String?> create(String path) async {
    if (!Platform.isMacOS) return path;
    try {
      return await _channel.invokeMethod<String>('create', path);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Resolves [token] back to a readable path (granting sandbox access on
  /// macOS), or null if the folder is gone or access can't be regained.
  Future<String?> resolve(String token) async {
    if (!Platform.isMacOS) return token;
    try {
      return await _channel.invokeMethod<String>('resolve', token);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

/// Test double: bookmarks are the paths themselves.
class FakeFolderBookmarks implements FolderBookmarks {
  @override
  Future<String?> create(String path) async => path;

  @override
  Future<String?> resolve(String token) async => token;
}
