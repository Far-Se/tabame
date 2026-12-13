import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../models/win32/win_utils.dart';
import '../../../widgets/widgets/windows_scroll.dart';
import '../launcher_design.dart';
import 'market_chart.dart';
import 'market_data_source.dart';
import 'market_models.dart';
import 'market_watchlist_store.dart';

part 'launcher_market_views.dart';

/// Splits a workspace query into search text and an optional trailing period,
/// so `btc 1y` searches for "btc" and charts a year.
({String text, MarketPeriod? period}) parseMarketQuery(String query) {
  final List<String> tokens = query.trim().split(RegExp(r'\s+')).where((String t) => t.isNotEmpty).toList();
  if (tokens.isNotEmpty) {
    final MarketPeriod? period = MarketPeriod.tryParse(tokens.last);
    if (period != null) return (text: tokens.sublist(0, tokens.length - 1).join(' '), period: period);
  }
  return (text: tokens.join(' '), period: null);
}

/// A launcher workspace for watching crypto (`crypto `) or stocks (`stock `):
/// a watchlist and discovery lists beside a detailed, period-selectable chart.
class LauncherMarketWorkspace extends StatefulWidget {
  const LauncherMarketWorkspace({
    super.key,
    required this.kind,
    required this.query,
    required this.onSearchRequested,
    required this.onClearSearch,
    required this.onExit,
    this.source,
    this.isVisible,
  });

  final MarketKind kind;

  /// Defaults to the live provider for [kind]; tests inject a fake.
  final MarketDataSource? source;

  /// Background refreshes pause while this reports the launcher is hidden.
  final bool Function()? isVisible;
  final String query;
  final VoidCallback onSearchRequested;
  final VoidCallback onClearSearch;
  final VoidCallback onExit;

  @override
  State<LauncherMarketWorkspace> createState() => LauncherMarketWorkspaceState();
}

class LauncherMarketWorkspaceState extends State<LauncherMarketWorkspace> {
  static const double _rowExtent = 52;

  final MarketWatchlistStore _store = MarketWatchlistStore.instance;
  final ScrollController _listScroll = ScrollController();
  late final MarketDataSource _source = widget.source ?? MarketDataSource.of(widget.kind);
  MarketList _list = MarketList.watchlist;
  final Map<String, MarketQuote> _quotes = <String, MarketQuote>{};
  List<MarketAsset> _discoverAssets = <MarketAsset>[];
  List<MarketAsset> _searchResults = <MarketAsset>[];
  bool _ready = false;
  bool _listLoading = true;
  String? _listError;
  int _selected = 0;
  String? _selectedId;
  bool _detailOpen = false;
  bool _narrow = false;

  MarketAsset? _seriesAsset;
  MarketPeriod? _seriesPeriod;
  MarketSeries? _series;
  bool _seriesLoading = false;
  String? _seriesError;
  // Kept outside setState so crosshair moves rebuild only the price readout.
  final ValueNotifier<MarketPoint?> _hoverPoint = ValueNotifier<MarketPoint?>(null);

  Timer? _searchDebounce;
  Timer? _seriesDebounce;
  Timer? _refreshTimer;
  int _listVersion = 0;
  int _seriesVersion = 0;
  DateTime? _updatedAt;
  String? _message;

  Color get _ink => Theme.of(context).colorScheme.onSurface;
  Color get _accent => LauncherTheme.accentOf(context);
  Color get _line => _ink.withValues(alpha: 0.10);
  Color get _muted => _ink.withValues(alpha: 0.60);

  MarketKind get _kind => widget.kind;
  MarketWatchState get _watch => _store.stateOf(_kind);
  MarketPeriod get _period => _watch.period;
  String get _searchText => parseMarketQuery(widget.query).text;
  bool get _searching => _searchText.isNotEmpty;

  List<MarketAsset> get _rows {
    if (_searching) return _searchResults;
    if (_list == MarketList.watchlist) return _watch.watchlist;
    return _discoverAssets;
  }

  MarketAsset? get _selectedAsset {
    final List<MarketAsset> rows = _rows;
    if (rows.isEmpty) return null;
    return rows[_selected.clamp(0, rows.length - 1)];
  }

  @override
  void initState() {
    super.initState();
    _store.listenable(_kind).addListener(_watchChanged);
    unawaited(_initialize());
    _refreshTimer = Timer.periodic(const Duration(seconds: 60), (Timer timer) {
      if (widget.isVisible?.call() ?? true) _refresh(silent: true);
    });
  }

  @override
  void didUpdateWidget(covariant LauncherMarketWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Each market kind gets its own keyed state, so only the query changes here.
    if (widget.query == oldWidget.query) return;
    final ({String text, MarketPeriod? period}) previous = parseMarketQuery(oldWidget.query);
    final ({String text, MarketPeriod? period}) next = parseMarketQuery(widget.query);
    if (next.period != null && next.period != _period) unawaited(_setPeriod(next.period!));
    if (next.text != previous.text) {
      _searchDebounce?.cancel();
      ++_listVersion;
      setState(() {
        if (next.text.isNotEmpty) {
          _selected = 0;
          _selectedId = null;
        } else {
          // Returning from a search keeps the asset that was picked, if it is listed.
          final int index = _rows.indexWhere((MarketAsset asset) => asset.id == _selectedId);
          _selected = index < 0 ? 0 : index;
        }
        _listError = null;
        _listLoading = next.text.isNotEmpty || _rows.isEmpty;
      });
      if (next.text.isEmpty) {
        unawaited(_loadList());
      } else {
        _searchDebounce = Timer(const Duration(milliseconds: 400), () => unawaited(_loadList()));
      }
    }
  }

  @override
  void dispose() {
    ++_listVersion;
    ++_seriesVersion;
    _searchDebounce?.cancel();
    _seriesDebounce?.cancel();
    _refreshTimer?.cancel();
    _store.listenable(_kind).removeListener(_watchChanged);
    _listScroll.dispose();
    _hoverPoint.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    await _store.load();
    if (!mounted) return;
    final MarketPeriod? queryPeriod = parseMarketQuery(widget.query).period;
    if (queryPeriod != null) await _setPeriod(queryPeriod, reload: false);
    if (!mounted) return;
    setState(() => _ready = true);
    await _loadList();
  }

  void _watchChanged() {
    if (!mounted) return;
    if (_list == MarketList.watchlist && !_searching) {
      // Keep the same asset selected when the watchlist is reordered or trimmed.
      final int index = _selectedId == null ? -1 : _rows.indexWhere((MarketAsset a) => a.id == _selectedId);
      if (index >= 0) _selected = index;
      _selected = _rows.isEmpty ? 0 : _selected.clamp(0, _rows.length - 1);
      final bool missingQuotes = _watch.watchlist.any((MarketAsset asset) => !_quotes.containsKey(asset.id));
      if (missingQuotes) unawaited(_loadList(silent: true));
      _scheduleSeries();
    }
    setState(() {});
  }

  void _showMessage(String message) {
    if (mounted) setState(() => _message = message);
  }

  // ── Loading ─────────────────────────────────────────────────────────────

  Future<void> _loadList({bool silent = false}) async {
    if (!_ready) return;
    final int version = ++_listVersion;
    final String text = _searchText;
    final MarketList list = _list;
    if (!silent) {
      setState(() {
        _listLoading = true;
        _listError = null;
      });
    }
    try {
      List<MarketQuote> quotes;
      if (text.isNotEmpty) {
        final List<MarketAsset> results = await _source.search(text);
        if (!mounted || version != _listVersion) return;
        setState(() {
          _searchResults = results;
          _listLoading = false;
        });
        _restoreSelection();
        _scheduleSeries();
        // Prices for results arrive after the matches, so typing stays responsive.
        try {
          quotes = await _source.quotes(results.take(15).toList(growable: false));
        } on MarketDataException catch (error) {
          debugPrint('Market search prices: $error');
          quotes = const <MarketQuote>[];
        }
      } else if (list == MarketList.watchlist) {
        quotes = await _source.quotes(_watch.watchlist);
      } else {
        quotes = await _source.discover(list);
        if (!mounted || version != _listVersion) return;
        _discoverAssets = quotes.map((MarketQuote quote) => quote.asset).toList(growable: false);
      }
      if (!mounted || version != _listVersion) return;
      setState(() {
        for (final MarketQuote quote in quotes) {
          _quotes[quote.asset.id] = quote;
        }
        _listLoading = false;
        _listError = null;
        _updatedAt = DateTime.now();
      });
      if (list == MarketList.watchlist && text.isEmpty) {
        unawaited(_store.refreshDetails(_kind, quotes.map((MarketQuote quote) => quote.asset).toList()));
      }
      _restoreSelection();
      _scheduleSeries();
    } on MarketDataException catch (error) {
      if (!mounted || version != _listVersion) return;
      setState(() {
        _listLoading = false;
        // Keep showing earlier prices when a background refresh fails.
        if (silent && _rows.isNotEmpty) {
          _message = error.message;
        } else {
          _listError = error.message;
        }
      });
      _scheduleSeries();
    } catch (error, stack) {
      debugPrint('Market list: $error\n$stack');
      if (!mounted || version != _listVersion) return;
      setState(() {
        _listLoading = false;
        _listError = 'Could not load market data.';
      });
    }
  }

  void _restoreSelection() {
    final List<MarketAsset> rows = _rows;
    if (rows.isEmpty) {
      _selected = 0;
      return;
    }
    final int index = _selectedId == null ? -1 : rows.indexWhere((MarketAsset a) => a.id == _selectedId);
    setState(() {
      _selected = index >= 0 ? index : _selected.clamp(0, rows.length - 1);
      _selectedId = rows[_selected].id;
    });
  }

  void _scheduleSeries({bool force = false}) {
    final MarketAsset? asset = _selectedAsset;
    if (asset == null) {
      _seriesDebounce?.cancel();
      if (_series != null || _seriesError != null) {
        setState(() {
          _seriesAsset = null;
          _series = null;
          _seriesError = null;
        });
      }
      return;
    }
    if (!force && _seriesAsset?.id == asset.id && _seriesPeriod == _period && (_series != null || _seriesLoading)) {
      return;
    }
    _seriesDebounce?.cancel();
    final bool assetChanged = _seriesAsset?.id != asset.id;
    setState(() {
      _seriesAsset = asset;
      _seriesPeriod = _period;
      _seriesLoading = true;
      _seriesError = null;
      _hoverPoint.value = null;
      if (assetChanged) _series = null;
    });
    _seriesDebounce = Timer(Duration(milliseconds: force ? 0 : 220), () => unawaited(_loadSeries(asset, _period)));
  }

  Future<void> _loadSeries(MarketAsset asset, MarketPeriod period, {bool silent = false}) async {
    final int version = ++_seriesVersion;
    try {
      final MarketSeries series =
          await _source.series(asset, period, referencePrice: _quotes[asset.id]?.price);
      if (!mounted || version != _seriesVersion) return;
      setState(() {
        _series = series;
        _seriesLoading = false;
        _seriesError = null;
      });
    } on MarketDataException catch (error) {
      if (!mounted || version != _seriesVersion) return;
      setState(() {
        _seriesLoading = false;
        if (silent && _series != null) return;
        _series = null;
        _seriesError = error.message;
      });
    } catch (error, stack) {
      debugPrint('Market chart: $error\n$stack');
      if (!mounted || version != _seriesVersion) return;
      setState(() {
        _seriesLoading = false;
        _series = null;
        _seriesError = 'Could not load this chart.';
      });
    }
  }

  void _refresh({bool silent = false}) {
    if (!mounted || !_ready) return;
    unawaited(_loadList(silent: silent));
    final MarketAsset? asset = _seriesAsset;
    // Longer ranges barely move between refreshes; only short ones are re-fetched in the background.
    if (asset != null && (!silent || _period.isIntraday)) {
      unawaited(_loadSeries(asset, _period, silent: silent));
    }
  }

  // ── Actions ─────────────────────────────────────────────────────────────

  Future<void> _setPeriod(MarketPeriod period, {bool reload = true}) async {
    if (period == _period && _series != null) return;
    await _store.setPeriod(_kind, period);
    if (!mounted) return;
    if (reload) _scheduleSeries(force: true);
  }

  void _shiftPeriod(int delta) {
    final int index = (_period.index + delta).clamp(0, MarketPeriod.values.length - 1);
    unawaited(_setPeriod(MarketPeriod.values[index]));
  }

  void _selectList(MarketList list) {
    if (_searching) widget.onClearSearch();
    if (list == _list && !_searching) return;
    ++_listVersion;
    setState(() {
      _list = list;
      _selected = 0;
      _selectedId = null;
      _detailOpen = false;
      _listError = null;
      if (list != MarketList.watchlist) _discoverAssets = <MarketAsset>[];
    });
    if (_listScroll.hasClients) _listScroll.jumpTo(0);
    if (!_searching) unawaited(_loadList());
  }

  void _select(int index, {bool openDetail = false}) {
    final List<MarketAsset> rows = _rows;
    if (rows.isEmpty) return;
    final int clamped = index.clamp(0, rows.length - 1);
    setState(() {
      _selected = clamped;
      _selectedId = rows[clamped].id;
      if (openDetail && _narrow) _detailOpen = true;
    });
    _ensureVisible(clamped);
    _scheduleSeries();
  }

  void _ensureVisible(int index) {
    if (!_listScroll.hasClients) return;
    final double top = index * _rowExtent;
    final ScrollPosition position = _listScroll.position;
    if (top < position.pixels) {
      _listScroll.jumpTo(top.clamp(0.0, position.maxScrollExtent));
    } else if (top + _rowExtent > position.pixels + position.viewportDimension) {
      _listScroll.jumpTo((top + _rowExtent - position.viewportDimension).clamp(0.0, position.maxScrollExtent));
    }
  }

  Future<void> _toggleWatch(MarketAsset asset) async {
    try {
      if (_watch.contains(asset.id)) {
        await _store.remove(_kind, asset.id);
      } else {
        await _store.add(_kind, _quotes[asset.id]?.asset.merge(asset) ?? asset);
      }
    } catch (error, stack) {
      debugPrint('Market watchlist: $error\n$stack');
      _showMessage('Could not update the watchlist.');
    }
  }

  /// Adds the asset; from a search, also ends it and shows the asset in the watchlist.
  Future<void> _addAndShow(MarketAsset asset) async {
    if (!_watch.contains(asset.id)) await _toggleWatch(asset);
    if (!mounted || !_searching) return;
    _selectedId = asset.id;
    if (_list != MarketList.watchlist) setState(() => _list = MarketList.watchlist);
    // The list reload that follows restores the selection by id.
    widget.onClearSearch();
  }

  void _openWeb(MarketAsset asset) => WinUtils.open(_source.webUrl(asset));

  void _moveSelected(int delta) {
    if (_searching || _list != MarketList.watchlist) return;
    final int from = _selected;
    final int to = from + delta;
    if (to < 0 || to >= _watch.watchlist.length) return;
    _selectedId = _watch.watchlist[from].id;
    unawaited(_store.move(_kind, from, to));
  }

  /// [to] is already adjusted for the removed item.
  void _reorder(int from, int to) {
    final int target = to;
    if (target == from) return;
    _selectedId = _watch.watchlist[from].id;
    unawaited(_store.move(_kind, from, target));
  }

  /// Enter: add an unwatched asset, otherwise open it on the provider's site.
  void submit() {
    final MarketAsset? asset = _selectedAsset;
    if (asset == null || !_ready) return;
    if (_narrow && !_detailOpen) {
      setState(() => _detailOpen = true);
      return;
    }
    if (_watch.contains(asset.id)) {
      _openWeb(asset);
    } else {
      unawaited(_addAndShow(asset));
    }
  }

  void navigateBack() {
    if (_narrow && _detailOpen) {
      setState(() => _detailOpen = false);
    } else if (_searching) {
      widget.onClearSearch();
    } else if (_list != MarketList.watchlist) {
      _selectList(MarketList.watchlist);
    } else {
      widget.onExit();
    }
  }

  KeyEventResult handleSearchKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final LogicalKeyboardKey key = event.logicalKey;
    final bool control = HardwareKeyboard.instance.isControlPressed;
    final bool down = event is KeyDownEvent;

    if (key == LogicalKeyboardKey.browserBack || key == LogicalKeyboardKey.goBack) {
      if (down) navigateBack();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (down) {
        if (_narrow && _detailOpen) {
          setState(() => _detailOpen = false);
        } else if (_searching) {
          widget.onClearSearch();
        } else {
          widget.onExit();
        }
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (down) {
        final MarketAsset? asset = _selectedAsset;
        if (control && asset != null) {
          _openWeb(asset);
        } else {
          submit();
        }
      }
      return KeyEventResult.handled;
    }
    if (control && (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown)) {
      _moveSelected(key == LogicalKeyboardKey.arrowUp ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      _select(_selected + (key == LogicalKeyboardKey.arrowUp ? -1 : 1));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp || key == LogicalKeyboardKey.pageDown) {
      _select(_selected + (key == LogicalKeyboardKey.pageUp ? -8 : 8));
      return KeyEventResult.handled;
    }
    if (control && (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight)) {
      _shiftPeriod(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyD) {
      final MarketAsset? asset = _selectedAsset;
      if (down && asset != null) unawaited(_toggleWatch(asset));
      return KeyEventResult.handled;
    }
    if ((control && key == LogicalKeyboardKey.keyR) || key == LogicalKeyboardKey.f5) {
      if (down) _refresh();
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyO) {
      final MarketAsset? asset = _selectedAsset;
      if (down && asset != null) _openWeb(asset);
      return KeyEventResult.handled;
    }
    if (control) {
      const List<LogicalKeyboardKey> digits = <LogicalKeyboardKey>[
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
        LogicalKeyboardKey.digit5,
      ];
      final int tab = digits.indexOf(key);
      if (tab >= 0 && tab < _source.lists.length) {
        if (down) _selectList(_source.lists[tab]);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
        _narrow = constraints.maxWidth < 600;
        final double listWidth = (constraints.maxWidth * 0.42).clamp(260.0, 340.0);
        return Column(children: <Widget>[
          _buildTopBar(constraints.maxWidth),
          if (_message != null) _buildMessage(),
          Expanded(
            child: _narrow
                ? (_detailOpen ? _buildDetail() : _buildListPane())
                : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                    SizedBox(width: listWidth, child: _buildListPane()),
                    Container(width: 1, color: _line),
                    Expanded(child: _buildDetail()),
                  ]),
          ),
          if (constraints.maxHeight >= 260) _buildHints(constraints.maxWidth),
        ]);
      });
}
