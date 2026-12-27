import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'classes/boxes/boxes_base.dart';
import 'classes/saved_maps.dart';
import 'util/cli_command.dart';

/// Where the CLI Book is kept. Settings by default; tests use [MemoryCliBookStorage].
abstract class CliBookStorage {
  String read(String key);
  Future<void> write(String key, String value);
}

class SettingsCliBookStorage implements CliBookStorage {
  const SettingsCliBookStorage();

  @override
  String read(String key) => Boxes.pref.getString(key) ?? '';

  @override
  Future<void> write(String key, String value) => Boxes.updateSettings(key, value);
}

class MemoryCliBookStorage implements CliBookStorage {
  MemoryCliBookStorage([Map<String, String>? values]) : values = values ?? <String, String>{};

  final Map<String, String> values;

  @override
  String read(String key) => values[key] ?? '';

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

/// The saved CLI commands and the folders they run in, shared by the QuickMenu
/// panel, the `cli ` launcher workspace and launcher search. Listeners hear
/// about every change made through it.
class CliBookStore extends ChangeNotifier {
  CliBookStore._(this._storage);

  static CliBookStore? _instance;
  static CliBookStore get instance => _instance ??= CliBookStore._(const SettingsCliBookStorage());

  /// Replaces the shared store, for tests.
  @visibleForTesting
  static void debugUseStorage(CliBookStorage storage) => _instance = CliBookStore._(storage);

  static const String bookKey = 'cliBook';
  static const String foldersKey = 'cliRecentFolders';

  /// Most folders remembered across all commands.
  static const int maxRecentFolders = 16;

  final CliBookStorage _storage;
  String? _raw;
  List<CliBookCategory> _categories = <CliBookCategory>[];

  /// The categories, read again when the saved data changed elsewhere (a
  /// settings import). Edit them in place, then call [save].
  List<CliBookCategory> get categories {
    final String raw = _storage.read(bookKey);
    if (raw != _raw) {
      _raw = raw;
      _categories = parseCliBook(raw);
    }
    return _categories;
  }

  Iterable<CliBookItem> get items => categories.expand((CliBookCategory category) => category.items);

  /// The saved command matching [key] and [value], or the first named [key].
  CliBookItem? find(String key, String value) {
    CliBookItem? byName;
    for (final CliBookItem item in items) {
      if (item.key != key) continue;
      if (item.value == value) return item;
      byName ??= item;
    }
    return byName;
  }

  /// The category holding [item].
  CliBookCategory? categoryOf(CliBookItem item) {
    for (final CliBookCategory category in categories) {
      if (category.items.contains(item)) return category;
    }
    return null;
  }

  Future<void> save() {
    final String raw = jsonEncode(_categories);
    _raw = raw;
    notifyListeners();
    return _storage.write(bookKey, raw);
  }

  /// Folders any command ran in, newest first.
  List<String> get recentFolders {
    try {
      final Object? decoded = jsonDecode(_storage.read(foldersKey).isEmpty ? '[]' : _storage.read(foldersKey));
      if (decoded is List) return decoded.whereType<String>().toList();
    } on FormatException {
      // Unreadable history is dropped rather than blocking the panel.
    }
    return <String>[];
  }

  /// Notes that a command ran in [folder]: it moves to the top of the shared
  /// list and of [item]'s own list.
  Future<void> recordFolder(String folder, {CliBookItem? item}) async {
    final String normalized = normalizeCliFolder(folder);
    if (normalized.isEmpty) return;
    final List<String> folders = rememberCliFolder(recentFolders, normalized, limit: maxRecentFolders);
    await _storage.write(foldersKey, jsonEncode(folders));
    if (item != null) {
      item.rememberFolder(normalized);
      await save();
    } else {
      notifyListeners();
    }
  }

  Future<void> forgetItemFolder(CliBookItem item, String folder) async {
    if (item.forgetFolder(folder)) await save();
  }

  Future<void> forgetRecentFolder(String folder) async {
    final List<String> folders = recentFolders;
    final int before = folders.length;
    folders.removeWhere((String existing) => sameCliFolder(existing, folder));
    if (folders.length == before) return;
    await _storage.write(foldersKey, jsonEncode(folders));
    notifyListeners();
  }
}
