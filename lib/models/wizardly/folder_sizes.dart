import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../util/task_runner.dart';

// Folder size scanning behind Wizardly's Folder Size Scan, shared by the
// Interface page and the Launcher workspace.

Future<void> listDirectoriesSizes(
    String dirPath, Function(int, int) ping, Function(Map<String, int> items) onDone) async {
  int fileNum = 0;

  dirPath = dirPath.replaceAll('/', '\\');
  if (dirPath.endsWith('\\')) dirPath = dirPath.substring(0, dirPath.length - 1);
  Directory dir = Directory(dirPath);
  final Map<String, int> totalFiles = <String, int>{};

  if (!dir.existsSync()) {
    onDone(<String, int>{"Empty": 0});
    return;
  }

  String getParentPath(String path) {
    final int idx = path.lastIndexOf('\\');
    if (idx <= 0) return "";
    return path.substring(0, idx);
  }

  Future<bool> getFileInfo(FileSystemEntity entity) async {
    try {
      if (entity is File) {
        fileNum++;
        if (fileNum % 1000 == 0) ping(fileNum, 1);
        final int fileSize = await entity.length();
        final String parent = getParentPath(entity.path);
        if (parent.isNotEmpty) {
          totalFiles[parent] = (totalFiles[parent] ?? 0) + fileSize;
        }
      } else if (entity is Directory) {
        totalFiles[entity.path] ??= 0;
      }
    } catch (_) {
      // Skip inaccessible files
    }
    return true;
  }

  final TaskRunner<FileSystemEntity, bool> runner =
      TaskRunner<FileSystemEntity, bool>(getFileInfo, maxConcurrentTasks: 32);

  Stream<FileSystemEntity> stream = dir
      .list(recursive: true, followLinks: false)
      .handleError((dynamic e) => <dynamic, dynamic>{}, test: (dynamic e) => e is FileSystemException);

  totalFiles[dirPath] = 0;
  int totalEncountered = 0;
  int totalProcessed = 0;
  bool listingDone = false;

  void checkCompletion() {
    if (listingDone && totalProcessed >= totalEncountered) {
      // Perform single-pass bubble up
      final List<String> sortedFolders = totalFiles.keys.toList()
        ..sort((String a, String b) => b.length.compareTo(a.length));
      for (final String folder in sortedFolders) {
        if (folder == dirPath) continue;
        final String parent = getParentPath(folder);
        if (parent.isNotEmpty && totalFiles.containsKey(parent)) {
          totalFiles[parent] = (totalFiles[parent] ?? 0) + totalFiles[folder]!;
        } else if (parent.isNotEmpty && parent.length >= dirPath.length) {
          // Ensure parent exists in map even if it was skipped during listing
          totalFiles[parent] = (totalFiles[parent] ?? 0) + totalFiles[folder]!;
        }
      }
      onDone(totalFiles);
    }
  }

  runner.stream.listen((_) {
    totalProcessed++;
    checkCompletion();
  });

  await for (FileSystemEntity entity in stream) {
    totalEncountered++;
    if (totalEncountered % 1000 == 0) {
      ping(totalEncountered, 0);
      runner.startExecution(); // Ensure workers are busy
    }
    runner.add(entity);
  }

  listingDone = true;
  runner.startExecution();
  checkCompletion();
}

Future<Map<String, int>> listFilesSizes(String dirPath) async {
  Directory dir = Directory(dirPath);
  final Map<String, int> totalFiles = <String, int>{};

  if (dir.existsSync()) {
    Stream<FileSystemEntity> stream = dir
        .list(recursive: false, followLinks: false)
        .handleError((dynamic e) => <dynamic, dynamic>{}, test: (dynamic e) => e is FileSystemException);
    await for (FileSystemEntity entity in stream) {
      if (entity is File) {
        try {
          totalFiles[entity.path] = entity.lengthSync();
        } on FileSystemException {
          // Locked or vanished files are left out.
        }
      }
    }
  }
  return totalFiles;
}

// https://dailydevsblog.com/troubleshoot/resolved-dart-exception-in-directory-list-121748/
String getFileSize(int bytes, int decimals) {
  if (bytes <= 0) return "0 B";
  const List<String> suffixes = <String>["B", "KB", "MB", "GB", "TB", "PB", "EB", "ZB", "YB"];
  int i = (log(bytes) / log(1024)).floor();
  return '${(bytes / pow(1024, i)).toStringAsFixed(decimals)} ${suffixes[i]}';
}

/// Normalizes [path] to the form [listDirectoriesSizes] keys its results by.
String normalizeFolderSizePath(String path) {
  String normalized = path.trim().replaceAll('/', '\\');
  while (normalized.length > 3 && normalized.endsWith('\\')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  return normalized;
}

/// True for a bare drive root such as `C:\`, which the scanner refuses.
bool isDriveRootPath(String path) => RegExp(r'^[A-Za-z]:\\?$').hasMatch(path.trim());

/// Scans [root] and resolves with its folder tree once every file is measured.
Future<FolderSizeTree> scanFolderSizes(String root, {void Function(int count, bool measuring)? onProgress}) {
  final String normalized = normalizeFolderSizePath(root);
  final Completer<FolderSizeTree> completer = Completer<FolderSizeTree>();
  listDirectoriesSizes(normalized, (int count, int type) => onProgress?.call(count, type == 1),
      (Map<String, int> sizes) {
    if (!completer.isCompleted) completer.complete(FolderSizeTree.fromSizes(normalized, sizes));
  }).catchError((Object error, StackTrace stack) {
    if (!completer.isCompleted) completer.completeError(error, stack);
  });
  return completer.future;
}

/// Folder sizes (files of every subfolder included) indexed by path, with each
/// folder's direct subfolders.
class FolderSizeTree {
  FolderSizeTree._(this.root, this._sizes, this._children);

  factory FolderSizeTree.fromSizes(String root, Map<String, int> sizes) {
    final Map<String, int> copy = Map<String, int>.of(sizes)..putIfAbsent(root, () => 0);
    final Map<String, List<String>> children = <String, List<String>>{};
    for (final String path in copy.keys) {
      if (path == root) continue;
      final String parent = folderSizeParent(path);
      if (parent.isEmpty || !copy.containsKey(parent)) continue;
      children.putIfAbsent(parent, () => <String>[]).add(path);
    }
    for (final List<String> list in children.values) {
      list.sort((String a, String b) => (copy[b] ?? 0).compareTo(copy[a] ?? 0));
    }
    return FolderSizeTree._(root, copy, children);
  }

  final String root;
  final Map<String, int> _sizes;
  final Map<String, List<String>> _children;

  int get totalSize => sizeOf(root);
  int get folderCount => _sizes.length;
  bool contains(String path) => _sizes.containsKey(path);
  int sizeOf(String path) => _sizes[path] ?? 0;

  /// Direct subfolders of [path], largest first.
  List<String> childrenOf(String path) => List<String>.unmodifiable(_children[path] ?? const <String>[]);

  /// Size of the files directly inside [path].
  int looseFileSize(String path) {
    int folders = 0;
    for (final String child in _children[path] ?? const <String>[]) {
      folders += sizeOf(child);
    }
    return max(0, sizeOf(path) - folders);
  }

  /// Forgets a deleted folder (or a file of [fileSize] bytes) and shrinks its ancestors.
  void remove(String path, {int? fileSize}) {
    final int removed = fileSize ?? sizeOf(path);
    if (fileSize == null) {
      final List<String> stack = <String>[path];
      while (stack.isNotEmpty) {
        final String current = stack.removeLast();
        stack.addAll(_children.remove(current) ?? const <String>[]);
        _sizes.remove(current);
      }
      _children[folderSizeParent(path)]?.remove(path);
    }
    _children[folderSizeParent(path)]?.sort((String a, String b) => sizeOf(b).compareTo(sizeOf(a)));
    String parent = folderSizeParent(path);
    while (parent.isNotEmpty && _sizes.containsKey(parent)) {
      _sizes[parent] = max(0, sizeOf(parent) - removed);
      if (parent == root) break;
      // The shrunken folder may now rank lower among its siblings.
      parent = folderSizeParent(parent);
      _children[parent]?.sort((String a, String b) => sizeOf(b).compareTo(sizeOf(a)));
    }
  }
}

String folderSizeParent(String path) {
  final int index = path.lastIndexOf('\\');
  return index <= 0 ? '' : path.substring(0, index);
}
