import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../launcher_search_models.dart';
import '../core/launcher_path_input.dart';
import 'launcher_search_context.dart';

/// Shows a pasted Explorer path (already normalized by `LauncherPathInput`)
/// as launcher results:
/// - a folder: the folder itself, then everything directly inside it;
/// - a folder with ` ~filter`: every entry below it whose name contains the
///   filter, shown with paths relative to the folder;
/// - a file: the file plus its containing folder.
class PathSearchHandler {
  /// Most entries listed for a plain folder.
  static const int maxFolderEntries = 500;

  /// Most matches collected by a ` ~filter` search.
  static const int maxFilterMatches = 300;

  /// How long a ` ~filter` search walks the tree before stopping.
  static const Duration filterTimeBudget = Duration(seconds: 8);

  static Future<void> handle(LauncherSearchContext context, LauncherPathQuery pathQuery) async {
    context.setSearching(true);
    final String path = pathQuery.path;

    FileSystemEntityType type = FileSystemEntityType.notFound;
    try {
      // Async so a slow or offline network share doesn't freeze the UI.
      type = await FileSystemEntity.type(path).timeout(const Duration(seconds: 3));
    } catch (_) {}
    if (!_isActive(context)) return;

    switch (type) {
      case FileSystemEntityType.directory:
        final String? filter = pathQuery.filter;
        if (filter != null) {
          await _searchTree(context, path, filter);
        } else {
          await _listFolder(context, path);
        }
      case FileSystemEntityType.notFound:
        final List<LauncherSearchResultItem> results = <LauncherSearchResultItem>[
          LauncherSearchResultItem.info(LauncherInfoResult(
            id: 'path-not-found:$path',
            title: 'Path not found',
            subtitle: path,
            icon: Icons.search_off_rounded,
          )),
        ];
        final String? ancestor = await _nearestExistingAncestor(path);
        if (!_isActive(context)) return;
        if (ancestor != null) results.add(LauncherSearchResultItem.file(Directory(ancestor)));
        context.setResults(results, isSearching: false);
      default:
        final List<LauncherSearchResultItem> results = <LauncherSearchResultItem>[
          LauncherSearchResultItem.file(File(path)),
        ];
        final String parent = File(path).parent.path;
        if (parent != path) results.add(LauncherSearchResultItem.file(Directory(parent)));
        context.setResults(results, isSearching: false);
    }
  }

  static bool _isActive(LauncherSearchContext context) => context.isActiveSearch(context.requestId, context.query);

  static Future<void> _listFolder(LauncherSearchContext context, String path) async {
    Map<String, Object?> listing = const <String, Object?>{'error': true};
    try {
      listing = await compute(_listFolderInBackground, <String, Object?>{
        'path': path,
        'max': maxFolderEntries,
      });
    } catch (_) {}
    if (!_isActive(context)) return;

    final List<Map<String, Object?>> entries = _entries(listing);
    final List<LauncherSearchResultItem> results = <LauncherSearchResultItem>[
      LauncherSearchResultItem.file(Directory(path)),
      _filterHint(path),
      if (listing['error'] == true)
        _info('path-unreadable:$path', "Can't read this folder", path, Icons.block_rounded)
      else if (entries.isEmpty)
        _info('path-empty:$path', 'This folder is empty', path, Icons.folder_off_outlined),
      for (final Map<String, Object?> entry in entries) _fileItem(entry),
      if (listing['truncated'] == true)
        _info('path-truncated:$path', 'Showing the first $maxFolderEntries entries',
            'Add ~name after the path to find a specific file or folder', Icons.more_horiz_rounded),
    ];
    context.setResults(results, isSearching: false);
  }

  static Future<void> _searchTree(LauncherSearchContext context, String root, String filter) async {
    // Each keystroke after `~` restarts the walk; wait for typing to settle.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!_isActive(context)) return;

    Map<String, Object?> search = const <String, Object?>{};
    try {
      search = await compute(_searchTreeInBackground, <String, Object?>{
        'root': root,
        'filter': filter.toLowerCase(),
        'max': maxFilterMatches,
        'budgetMs': filterTimeBudget.inMilliseconds,
      });
    } catch (_) {}
    if (!_isActive(context)) return;

    final List<Map<String, Object?>> matches = _entries(search);
    final bool truncated = search['truncated'] == true;
    final bool timedOut = search['timedOut'] == true;
    final List<LauncherSearchResultItem> results = <LauncherSearchResultItem>[
      if (matches.isEmpty)
        _info(
            'path-filter-empty:$root:$filter',
            'No files or folders named "$filter"',
            timedOut ? 'Stopped searching after ${filterTimeBudget.inSeconds}s in $root' : 'Searched all of $root',
            Icons.search_off_rounded),
      for (final Map<String, Object?> entry in matches)
        LauncherSearchResultItem.fileUnder(
          entry['isDirectory'] == true ? Directory(entry['path']! as String) : File(entry['path']! as String),
          root,
        ),
      if (matches.isNotEmpty && (truncated || timedOut))
        _info(
          'path-filter-partial:$root:$filter',
          truncated
              ? 'Showing the first $maxFilterMatches matches'
              : 'Showing matches found in the first ${filterTimeBudget.inSeconds}s',
          'Type more of the name, or a deeper folder, to narrow the search',
          Icons.more_horiz_rounded,
        ),
    ];
    context.setResults(results, isSearching: false);
  }

  static LauncherSearchResultItem _filterHint(String path) {
    final String separator = path.endsWith(r'\') ? '' : r'\';
    return _info(
      'path-filter-hint:$path',
      'Type ~name to search all subfolders',
      '$path$separator ~report finds every file and folder with "report" in its name',
      Icons.manage_search_rounded,
    );
  }

  static LauncherSearchResultItem _info(String id, String title, String subtitle, IconData icon) =>
      LauncherSearchResultItem.info(LauncherInfoResult(id: id, title: title, subtitle: subtitle, icon: icon));

  static LauncherSearchResultItem _fileItem(Map<String, Object?> entry) {
    final String path = entry['path']! as String;
    return LauncherSearchResultItem.file(entry['isDirectory'] == true ? Directory(path) : File(path));
  }

  static List<Map<String, Object?>> _entries(Map<String, Object?> payload) {
    final Object? entries = payload['entries'];
    if (entries is! List) return const <Map<String, Object?>>[];
    return entries.cast<Map<String, Object?>>();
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

/// Folders a ` ~filter` search lists when they match but never descends
/// into: they are huge and rarely what the user is looking for.
const Set<String> _skippedFolders = <String>{
  '.git',
  'node_modules',
  r'$recycle.bin',
  'system volume information',
};

String _nameOf(String path) {
  final int index = path.lastIndexOf(r'\');
  return index >= 0 ? path.substring(index + 1) : path;
}

/// Folders first, then files, each alphabetical.
int _compareEntries(FileSystemEntity a, FileSystemEntity b) {
  final bool aDir = a is Directory;
  final bool bDir = b is Directory;
  if (aDir != bDir) return aDir ? -1 : 1;
  return _nameOf(a.path).toLowerCase().compareTo(_nameOf(b.path).toLowerCase());
}

bool _isListed(FileSystemEntity entity) => entity is! Link && _nameOf(entity.path).toLowerCase() != 'desktop.ini';

Map<String, Object?> _serialize(FileSystemEntity entity) =>
    <String, Object?>{'path': entity.path, 'isDirectory': entity is Directory};

Map<String, Object?> _listFolderInBackground(Map<String, Object?> args) {
  final String path = args['path']! as String;
  final int max = args['max']! as int;

  List<FileSystemEntity> children;
  try {
    children = Directory(path).listSync(followLinks: false).where(_isListed).toList();
  } catch (_) {
    return <String, Object?>{'error': true};
  }
  children.sort(_compareEntries);
  return <String, Object?>{
    'entries': children.take(max).map(_serialize).toList(),
    'truncated': children.length > max,
  };
}

/// Breadth-first walk, so matches closest to [root] come first. Unreadable
/// folders are skipped, and links/junctions are never followed.
Map<String, Object?> _searchTreeInBackground(Map<String, Object?> args) {
  final String root = args['root']! as String;
  final String filter = args['filter']! as String;
  final int max = args['max']! as int;
  final int budgetMs = args['budgetMs']! as int;

  final Stopwatch stopwatch = Stopwatch()..start();
  final Queue<String> pending = Queue<String>()..add(root);
  final List<Map<String, Object?>> matches = <Map<String, Object?>>[];
  bool timedOut = false;

  while (pending.isNotEmpty) {
    if (stopwatch.elapsedMilliseconds > budgetMs) {
      timedOut = true;
      break;
    }
    List<FileSystemEntity> children;
    try {
      children = Directory(pending.removeFirst()).listSync(followLinks: false).where(_isListed).toList();
    } catch (_) {
      continue;
    }
    children.sort(_compareEntries);
    for (final FileSystemEntity child in children) {
      final String name = _nameOf(child.path).toLowerCase();
      if (name.contains(filter)) {
        matches.add(_serialize(child));
        if (matches.length >= max) {
          return <String, Object?>{'entries': matches, 'truncated': true, 'timedOut': false};
        }
      }
      if (child is Directory && !_skippedFolders.contains(name)) pending.add(child.path);
    }
  }
  return <String, Object?>{'entries': matches, 'truncated': false, 'timedOut': timedOut};
}
