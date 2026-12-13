import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../platform/app_paths.dart';
import 'music_server.dart';

class MusicQueueSnapshot {
  MusicQueueSnapshot({
    required this.id,
    required this.sourceId,
    required this.sourceName,
    required this.createdAt,
    required List<MusicItem> items,
    required this.initialIndex,
    this.name,
  }) : items = List<MusicItem>.unmodifiable(items);

  final String id;
  final String sourceId;
  final String sourceName;
  final DateTime createdAt;
  final List<MusicItem> items;
  final int initialIndex;
  final String? name;

  bool get isSaved => name != null;
  String get title => name ?? (items.isEmpty ? 'Queue' : items.first.title);
  String get createdLabel {
    final DateTime local = createdAt.toLocal();
    return '${local.day}/${local.month}/${local.year} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  MusicQueueSnapshot copyWith({String? name, List<MusicItem>? items, int? initialIndex}) => MusicQueueSnapshot(
        id: id,
        sourceId: sourceId,
        sourceName: sourceName,
        createdAt: createdAt,
        items: items ?? this.items,
        initialIndex: initialIndex ?? this.initialIndex,
        name: name ?? this.name,
      );

  Map<String, dynamic> toMap() => <String, dynamic>{
        'id': id,
        'sourceId': sourceId,
        'sourceName': sourceName,
        'createdAt': createdAt.toIso8601String(),
        'items': items.map((MusicItem item) => item.toMap()).toList(growable: false),
        'initialIndex': initialIndex,
        'name': name,
      };

  factory MusicQueueSnapshot.fromMap(Map<String, dynamic> map) {
    final List<dynamic> rawItems = map['items'] as List<dynamic>;
    final List<MusicItem> items = rawItems
        .map((dynamic item) => MusicItem.fromMap(item as Map<String, dynamic>))
        .where((MusicItem item) => item.type == MusicItemType.song && !item.isFolder)
        .toList(growable: false);
    final String? rawName = map['name'] as String?;
    return MusicQueueSnapshot(
      id: map['id'] as String,
      sourceId: map['sourceId'] as String,
      sourceName: map['sourceName'] as String,
      createdAt: DateTime.parse(map['createdAt'] as String),
      items: items,
      initialIndex: (map['initialIndex'] as int? ?? 0).clamp(0, items.isEmpty ? 0 : items.length - 1),
      name: rawName == null || rawName.trim().isEmpty ? null : rawName.trim(),
    );
  }
}

/// Stores named queues with settings so clearing the playback cache cannot remove them.
/// All reads and writes are serialized to keep both music views in sync.
class MusicQueueHistory {
  MusicQueueHistory._();
  static final MusicQueueHistory instance = MusicQueueHistory._();
  static const int recentLimit = 10;

  final ValueNotifier<List<MusicQueueSnapshot>> entries =
      ValueNotifier<List<MusicQueueSnapshot>>(<MusicQueueSnapshot>[]);
  Future<void> _pending = Future<void>.value();
  bool _loaded = false;

  String get _filePath =>
      AppPaths.settingsPath(kDebugMode ? 'music_queue_history_debug.json' : 'music_queue_history.json');

  Future<T> _serialize<T>(Future<T> Function() action) {
    final Future<T> result = _pending.then((_) => action());
    _pending = result.then<void>((T value) {}, onError: (Object error, StackTrace stack) {});
    return result;
  }

  Future<void> load() => _serialize(_load);

  Future<void> _load() async {
    if (_loaded) return;
    final File file = File(_filePath);
    if (await file.exists()) {
      final Map<String, dynamic> data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final List<dynamic> rawEntries = data['queues'] as List<dynamic>;
      entries.value = List<MusicQueueSnapshot>.unmodifiable(
          rawEntries.map((dynamic entry) => MusicQueueSnapshot.fromMap(entry as Map<String, dynamic>)));
    }
    _loaded = true;
  }

  Future<void> _commit(List<MusicQueueSnapshot> queues) async {
    final File file = File(_filePath);
    await file.parent.create(recursive: true);
    final File temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
        jsonEncode(<String, dynamic>{
          'version': 1,
          'queues': queues.map((MusicQueueSnapshot queue) => queue.toMap()).toList(growable: false),
        }),
        flush: true);
    await temporary.rename(file.path);
    entries.value = List<MusicQueueSnapshot>.unmodifiable(queues);
  }

  Future<MusicQueueSnapshot> record({
    required String sourceId,
    required String sourceName,
    required List<MusicItem> items,
    required int initialIndex,
  }) =>
      _serialize(() async {
        await _load();
        if (items.isEmpty) throw ArgumentError('Cannot save an empty queue.');
        final DateTime now = DateTime.now();
        final MusicQueueSnapshot snapshot = MusicQueueSnapshot(
          id: now.microsecondsSinceEpoch.toString(),
          sourceId: sourceId,
          sourceName: sourceName,
          createdAt: now,
          items: items,
          initialIndex: initialIndex.clamp(0, items.length - 1),
        );
        int recentCount = 0;
        final List<MusicQueueSnapshot> retained = <MusicQueueSnapshot>[
          snapshot,
          ...entries.value,
        ].where((MusicQueueSnapshot queue) => queue.isSaved || ++recentCount <= recentLimit).toList(growable: false);
        await _commit(retained);
        return snapshot;
      });

  Future<void> rename(String id, String name) => _serialize(() async {
        await _load();
        final String trimmed = name.trim();
        if (trimmed.isEmpty || trimmed.length > 100) throw ArgumentError('Use a name between 1 and 100 characters.');
        if (!entries.value.any((MusicQueueSnapshot queue) => queue.id == id))
          throw StateError('Queue no longer exists.');
        await _commit(entries.value
            .map((MusicQueueSnapshot queue) => queue.id == id ? queue.copyWith(name: trimmed) : queue)
            .toList(growable: false));
      });

  Future<void> delete(String id) => _serialize(() async {
        await _load();
        await _commit(entries.value.where((MusicQueueSnapshot queue) => queue.id != id).toList(growable: false));
      });

  /// Follow edits to the current recent queue; named snapshots remain saved as captured.
  Future<void> updateRecent(String id, List<MusicItem> items, int initialIndex) => _serialize(() async {
        await _load();
        final int index = entries.value.indexWhere((MusicQueueSnapshot queue) => queue.id == id && !queue.isSaved);
        if (index < 0 || items.isEmpty) return;
        final List<MusicQueueSnapshot> updated = List<MusicQueueSnapshot>.of(entries.value);
        updated[index] = updated[index].copyWith(items: items, initialIndex: initialIndex.clamp(0, items.length - 1));
        await _commit(updated);
      });
}
