import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../platform/app_paths.dart';
import 'market_data_source.dart';
import 'market_models.dart';

@immutable
class MarketWatchState {
  const MarketWatchState({required this.watchlist, required this.period});

  final List<MarketAsset> watchlist;
  final MarketPeriod period;

  bool contains(String id) => watchlist.any((MarketAsset asset) => asset.id == id);

  MarketWatchState copyWith({List<MarketAsset>? watchlist, MarketPeriod? period}) => MarketWatchState(
        watchlist: List<MarketAsset>.unmodifiable(watchlist ?? this.watchlist),
        period: period ?? this.period,
      );

  Map<String, dynamic> toMap() => <String, dynamic>{
        'watchlist': watchlist.map((MarketAsset asset) => asset.toMap()).toList(growable: false),
        'period': period.name,
      };

  factory MarketWatchState.fromMap(Map<String, dynamic> map) => MarketWatchState(
        watchlist: List<MarketAsset>.unmodifiable((map['watchlist'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(MarketAsset.fromMap)),
        period: MarketPeriod.fromName(map['period'] as String?),
      );
}

/// Persists the crypto and stock watchlists next to the settings, so they
/// survive cache clears. Writes are serialized and replace the file atomically.
class MarketWatchlistStore {
  MarketWatchlistStore._();
  static final MarketWatchlistStore instance = MarketWatchlistStore._();

  final Map<MarketKind, ValueNotifier<MarketWatchState>> _states = <MarketKind, ValueNotifier<MarketWatchState>>{
    for (final MarketKind kind in MarketKind.values)
      kind: ValueNotifier<MarketWatchState>(MarketWatchState(
        watchlist: MarketDataSource.of(kind).defaultWatchlist,
        period: MarketPeriod.month,
      )),
  };
  Future<void> _pending = Future<void>.value();
  bool _loaded = false;
  bool _persist = true;

  /// Resets to the defaults and keeps changes in memory only.
  @visibleForTesting
  void useInMemoryForTesting() {
    _loaded = true;
    _persist = false;
    _pending = Future<void>.value();
    for (final MarketKind kind in MarketKind.values) {
      _states[kind]!.value =
          MarketWatchState(watchlist: MarketDataSource.of(kind).defaultWatchlist, period: MarketPeriod.month);
    }
  }

  ValueListenable<MarketWatchState> listenable(MarketKind kind) => _states[kind]!;
  MarketWatchState stateOf(MarketKind kind) => _states[kind]!.value;

  String get _filePath => AppPaths.settingsPath(kDebugMode ? 'market_watchlists_debug.json' : 'market_watchlists.json');

  Future<T> _serialize<T>(Future<T> Function() action) {
    final Future<T> result = _pending.then((_) => action());
    _pending = result.then<void>((T value) {}, onError: (Object error, StackTrace stack) {});
    return result;
  }

  Future<void> load() => _serialize(_load);

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    final File file = File(_filePath);
    if (!await file.exists()) return;
    try {
      final Map<String, dynamic> data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      for (final MarketKind kind in MarketKind.values) {
        final Object? raw = data[kind.name];
        if (raw is Map<String, dynamic>) _states[kind]!.value = MarketWatchState.fromMap(raw);
      }
    } catch (error, stack) {
      // A damaged file should not lose the defaults; it is replaced on the next change.
      debugPrint('Market watchlists could not be read: $error\n$stack');
    }
  }

  Future<void> _update(MarketKind kind, MarketWatchState Function(MarketWatchState state) change) =>
      _serialize(() async {
        await _load();
        final MarketWatchState next = change(_states[kind]!.value);
        _states[kind]!.value = next;
        if (!_persist) return;
        final File file = File(_filePath);
        await file.parent.create(recursive: true);
        final File temporary = File('${file.path}.tmp');
        await temporary.writeAsString(
            jsonEncode(<String, dynamic>{
              'version': 1,
              for (final MarketKind each in MarketKind.values) each.name: _states[each]!.value.toMap(),
            }),
            flush: true);
        await temporary.rename(file.path);
      });

  Future<void> add(MarketKind kind, MarketAsset asset) => _update(
      kind,
      (MarketWatchState state) =>
          state.contains(asset.id) ? state : state.copyWith(watchlist: <MarketAsset>[...state.watchlist, asset]));

  Future<void> remove(MarketKind kind, String id) => _update(
      kind,
      (MarketWatchState state) => state.copyWith(
          watchlist: state.watchlist.where((MarketAsset asset) => asset.id != id).toList(growable: false)));

  Future<void> move(MarketKind kind, int from, int to) => _update(kind, (MarketWatchState state) {
        if (from < 0 || from >= state.watchlist.length) return state;
        final List<MarketAsset> list = List<MarketAsset>.of(state.watchlist);
        final MarketAsset asset = list.removeAt(from);
        list.insert(to.clamp(0, list.length), asset);
        return state.copyWith(watchlist: list);
      });

  /// Keeps stored names and logos current with what the provider reports.
  Future<void> refreshDetails(MarketKind kind, List<MarketAsset> assets) {
    final Map<String, MarketAsset> byId = <String, MarketAsset>{for (final MarketAsset asset in assets) asset.id: asset};
    final MarketWatchState state = stateOf(kind);
    final bool changed = state.watchlist.any((MarketAsset asset) {
      final MarketAsset? fresh = byId[asset.id];
      return fresh != null && (fresh.name != asset.name || fresh.imageUrl != asset.imageUrl);
    });
    if (!changed) return Future<void>.value();
    return _update(
        kind,
        (MarketWatchState state) => state.copyWith(
            watchlist: state.watchlist
                .map((MarketAsset asset) => byId[asset.id] == null ? asset : asset.merge(byId[asset.id]!))
                .toList(growable: false)));
  }

  Future<void> setPeriod(MarketKind kind, MarketPeriod period) {
    if (stateOf(kind).period == period) return Future<void>.value();
    return _update(kind, (MarketWatchState state) => state.copyWith(period: period));
  }
}
