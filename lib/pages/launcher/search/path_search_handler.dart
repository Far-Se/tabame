import 'dart:io';

import 'package:flutter/material.dart';

import '../../launcher_search_models.dart';
import 'launcher_search_context.dart';

/// Shows a pasted Explorer path (already normalized by `LauncherPathInput`)
/// as a launcher result: the file itself plus its containing folder, or the
/// folder, which Enter then browses into.
class PathSearchHandler {
  static Future<void> handle(LauncherSearchContext context, String path) async {
    context.setSearching(true);

    FileSystemEntityType type = FileSystemEntityType.notFound;
    try {
      // Async so a slow or offline network share doesn't freeze the UI.
      type = await FileSystemEntity.type(path).timeout(const Duration(seconds: 3));
    } catch (_) {}
    if (!context.isActiveSearch(context.requestId, context.query)) return;

    final List<LauncherSearchResultItem> results = <LauncherSearchResultItem>[];
    switch (type) {
      case FileSystemEntityType.directory:
        results.add(LauncherSearchResultItem.file(Directory(path)));
      case FileSystemEntityType.notFound:
        results.add(LauncherSearchResultItem.info(LauncherInfoResult(
          id: 'path-not-found:$path',
          title: 'Path not found',
          subtitle: path,
          icon: Icons.search_off_rounded,
        )));
        final String? ancestor = await _nearestExistingAncestor(path);
        if (!context.isActiveSearch(context.requestId, context.query)) return;
        if (ancestor != null) results.add(LauncherSearchResultItem.file(Directory(ancestor)));
      default:
        results.add(LauncherSearchResultItem.file(File(path)));
        final String parent = File(path).parent.path;
        if (parent != path) results.add(LauncherSearchResultItem.file(Directory(parent)));
    }

    context.setResults(results, isSearching: false);
  }

  static Future<String?> _nearestExistingAncestor(String path) async {
    Directory current = File(path).parent;
    while (current.path != path) {
      try {
        if (await current.exists().timeout(const Duration(seconds: 2))) return current.path;
      } catch (_) {
        return null;
      }
      final Directory parent = current.parent;
      if (parent.path == current.path) return null;
      current = parent;
    }
    return null;
  }
}
