import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'market_models.dart';

/// Lists a market workspace can show besides search results.
enum MarketList {
  watchlist('Watchlist'),
  top('Top coins'),
  trending('Trending'),
  indices('Indices'),
  mostActive('Most active'),
  gainers('Gainers'),
  losers('Losers');

  const MarketList(this.label);
  final String label;
}

abstract class MarketDataSource {
  const MarketDataSource();

  static MarketDataSource of(MarketKind kind) =>
      kind == MarketKind.crypto ? const CoinGeckoMarketSource() : const YahooMarketSource();

  MarketKind get kind;
  String get name;
  List<MarketList> get lists;
  List<MarketAsset> get defaultWatchlist;

  /// Caption for the sparkline column; coins use 7 days, stocks the last session.
  String get sparklineLabel;
  String get changeLabel;

  Future<List<MarketAsset>> search(String query);
  Future<List<MarketQuote>> quotes(List<MarketAsset> assets);
  Future<List<MarketQuote>> discover(MarketList list);
  Future<MarketSeries> series(MarketAsset asset, MarketPeriod period, {double? referencePrice});
  String webUrl(MarketAsset asset);
  String get webName;
}

// ── HTTP with a small in-memory cache ─────────────────────────────────────

class _MarketHttp {
  static final http.Client _client = http.Client();
  static final Map<String, ({DateTime at, Object? data})> _cache = <String, ({DateTime at, Object? data})>{};
  static final Map<String, Future<Object?>> _inFlight = <String, Future<Object?>>{};
  static const Map<String, String> _headers = <String, String>{
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/124.0 Safari/537.36',
    'Accept': 'application/json',
  };

  static Future<Object?> getJson(Uri uri, {required Duration maxAge, required String provider}) {
    final String key = uri.toString();
    final ({DateTime at, Object? data})? cached = _cache[key];
    if (cached != null && DateTime.now().difference(cached.at) < maxAge) return Future<Object?>.value(cached.data);
    return _inFlight[key] ??= _fetch(uri, provider).then((Object? data) {
      _cache[key] = (at: DateTime.now(), data: data);
      if (_cache.length > 400) _cache.remove(_cache.keys.first);
      return data;
    }).whenComplete(() {
      // A block body matters: returning the removed future would make this future wait on itself.
      _inFlight.remove(key);
    });
  }

  static Future<Object?> _fetch(Uri uri, String provider) async {
    final http.Response response;
    try {
      response = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 12));
    } on TimeoutException {
      throw MarketDataException('$provider did not respond. Check your connection and try again.');
    } catch (error) {
      debugPrint('Market request failed: $uri: $error');
      throw MarketDataException('Could not reach $provider. Check your connection and try again.');
    }
    if (response.statusCode == 429) {
      throw MarketDataException('$provider rate limit reached. Try again in a minute.', rateLimited: true);
    }
    if (response.statusCode == 404) throw MarketDataException('$provider has no data for this symbol.');
    if (response.statusCode >= 400) {
      throw MarketDataException('$provider returned an error (${response.statusCode}). Try again later.');
    }
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw MarketDataException('$provider sent data Tabame could not read.');
    }
  }
}

double? _toDouble(Object? value) => value is num ? value.toDouble() : null;
int? _toInt(Object? value) => value is num ? value.toInt() : null;
String? _toText(Object? value) => value is String && value.trim().isNotEmpty ? value.trim() : null;
Map<String, dynamic> _map(Object? value) => value is Map<String, dynamic> ? value : <String, dynamic>{};
List<dynamic> _list(Object? value) => value is List<dynamic> ? value : const <dynamic>[];

/// Keeps row sparklines light: long series are reduced to evenly spaced samples.
List<double> _downsample(List<double> values, int target) {
  if (values.length <= target) return values;
  final double step = (values.length - 1) / (target - 1);
  return List<double>.generate(target, (int i) => values[(i * step).round()]);
}

// ── CoinGecko (crypto) ─────────────────────────────────────────────────────

class CoinGeckoMarketSource extends MarketDataSource {
  const CoinGeckoMarketSource();

  static const String _api = 'https://api.coingecko.com/api/v3';
  static const String _currency = 'usd';

  @override
  MarketKind get kind => MarketKind.crypto;
  @override
  String get name => 'CoinGecko';
  @override
  String get webName => 'CoinGecko';
  @override
  String get sparklineLabel => '7D';
  @override
  String get changeLabel => '24H';
  @override
  List<MarketList> get lists => const <MarketList>[MarketList.watchlist, MarketList.top, MarketList.trending];

  @override
  List<MarketAsset> get defaultWatchlist => const <MarketAsset>[
        MarketAsset(id: 'bitcoin', symbol: 'BTC', name: 'Bitcoin'),
        MarketAsset(id: 'ethereum', symbol: 'ETH', name: 'Ethereum'),
        MarketAsset(id: 'solana', symbol: 'SOL', name: 'Solana'),
      ];

  Future<Object?> _get(String path, Map<String, String> query, Duration maxAge) =>
      _MarketHttp.getJson(Uri.parse('$_api$path').replace(queryParameters: query), maxAge: maxAge, provider: name);

  @override
  String webUrl(MarketAsset asset) => 'https://www.coingecko.com/en/coins/${Uri.encodeComponent(asset.id)}';

  @override
  Future<List<MarketAsset>> search(String query) async {
    final Object? data = await _get('/search', <String, String>{'query': query}, const Duration(minutes: 10));
    return _list(_map(data)['coins'])
        .map(_map)
        .where((Map<String, dynamic> coin) => _toText(coin['id']) != null)
        .take(15)
        .map((Map<String, dynamic> coin) => MarketAsset(
              id: coin['id'] as String,
              symbol: (_toText(coin['symbol']) ?? coin['id'] as String).toUpperCase(),
              name: _toText(coin['name']) ?? coin['id'] as String,
              imageUrl: _toText(coin['large']) ?? _toText(coin['thumb']),
              type: coin['market_cap_rank'] is num ? 'Rank #${coin['market_cap_rank']}' : null,
            ))
        .toList(growable: false);
  }

  MarketQuote _quote(Map<String, dynamic> coin, {MarketAsset? known}) {
    final String id = coin['id'] as String;
    final MarketAsset asset = MarketAsset(
      id: id,
      symbol: (_toText(coin['symbol']) ?? known?.symbol ?? id).toUpperCase(),
      name: _toText(coin['name']) ?? known?.name ?? id,
      imageUrl: _toText(coin['image']) ?? known?.imageUrl,
    );
    final List<double> sparkline = _list(_map(coin['sparkline_in_7d'])['price'])
        .map(_toDouble)
        .whereType<double>()
        .toList(growable: false);
    return MarketQuote(
      asset: asset,
      price: _toDouble(coin['current_price']) ?? 0,
      currency: 'USD',
      changePercent: _toDouble(coin['price_change_percentage_24h_in_currency']) ??
          _toDouble(coin['price_change_percentage_24h']),
      change: _toDouble(coin['price_change_24h']),
      sparkline: _downsample(sparkline, 56),
      rank: _toInt(coin['market_cap_rank']),
      marketCap: _toDouble(coin['market_cap']),
      volume: _toDouble(coin['total_volume']),
      dayHigh: _toDouble(coin['high_24h']),
      dayLow: _toDouble(coin['low_24h']),
      allTimeHigh: _toDouble(coin['ath']),
      allTimeHighChangePercent: _toDouble(coin['ath_change_percentage']),
      allTimeLow: _toDouble(coin['atl']),
      circulatingSupply: _toDouble(coin['circulating_supply']),
      maxSupply: _toDouble(coin['max_supply']),
      updatedAt: DateTime.tryParse(coin['last_updated'] as String? ?? ''),
    );
  }

  Future<List<Map<String, dynamic>>> _markets(Map<String, String> query, Duration maxAge) async {
    final Object? data = await _get(
        '/coins/markets',
        <String, String>{
          'vs_currency': _currency,
          'sparkline': 'true',
          'price_change_percentage': '24h',
          ...query,
        },
        maxAge);
    return _list(data).map(_map).where((Map<String, dynamic> coin) => coin['id'] is String).toList();
  }

  @override
  Future<List<MarketQuote>> quotes(List<MarketAsset> assets) async {
    if (assets.isEmpty) return const <MarketQuote>[];
    final Map<String, MarketAsset> known = <String, MarketAsset>{
      for (final MarketAsset asset in assets) asset.id: asset,
    };
    // Sorted ids give identical cache keys however the watchlist is ordered.
    final List<String> ids = known.keys.toList()..sort();
    final Map<String, MarketQuote> byId = <String, MarketQuote>{};
    for (int start = 0; start < ids.length; start += 200) {
      final List<String> chunk = ids.sublist(start, math.min(ids.length, start + 200));
      final List<Map<String, dynamic>> coins = await _markets(
          <String, String>{'ids': chunk.join(','), 'per_page': '250'}, const Duration(seconds: 45));
      for (final Map<String, dynamic> coin in coins) {
        final String id = coin['id'] as String;
        byId[id] = _quote(coin, known: known[id]);
      }
    }
    return assets.map((MarketAsset asset) => byId[asset.id]).whereType<MarketQuote>().toList(growable: false);
  }

  @override
  Future<List<MarketQuote>> discover(MarketList list) async {
    switch (list) {
      case MarketList.trending:
        final Object? data = await _get('/search/trending', const <String, String>{}, const Duration(minutes: 5));
        final List<MarketAsset> assets = _list(_map(data)['coins'])
            .map((dynamic entry) => _map(_map(entry)['item']))
            .where((Map<String, dynamic> item) => item['id'] is String)
            .map((Map<String, dynamic> item) => MarketAsset(
                  id: item['id'] as String,
                  symbol: (_toText(item['symbol']) ?? item['id'] as String).toUpperCase(),
                  name: _toText(item['name']) ?? item['id'] as String,
                  imageUrl: _toText(item['large']) ?? _toText(item['small']),
                ))
            .toList(growable: false);
        return quotes(assets);
      case MarketList.top:
      default:
        final List<Map<String, dynamic>> coins = await _markets(
            const <String, String>{'order': 'market_cap_desc', 'per_page': '50', 'page': '1'},
            const Duration(minutes: 2));
        return coins.map((Map<String, dynamic> coin) => _quote(coin)).toList(growable: false);
    }
  }

  static int _daysFor(MarketPeriod period) => switch (period) {
        MarketPeriod.day => 1,
        MarketPeriod.week => 7,
        MarketPeriod.month => 30,
        MarketPeriod.quarter => 90,
        MarketPeriod.half => 180,
        MarketPeriod.ytd => math.max(1, DateTime.now().difference(DateTime(DateTime.now().year)).inDays + 1),
        _ => 365,
      };

  @override
  Future<MarketSeries> series(MarketAsset asset, MarketPeriod period, {double? referencePrice}) async {
    // CoinGecko's public API only serves a year of history; longer ranges come from Yahoo.
    if (period == MarketPeriod.fiveYears || period == MarketPeriod.max) {
      final MarketSeries? history = await _yahooFallback(asset, period, referencePrice);
      if (history != null) return history;
      throw MarketDataException('Longer history is not available for ${asset.symbol}. Try 1Y.');
    }
    try {
      final Object? data = await _get('/coins/${Uri.encodeComponent(asset.id)}/market_chart',
          <String, String>{'vs_currency': _currency, 'days': '${_daysFor(period)}'}, _seriesMaxAge(period));
      final Map<String, dynamic> chart = _map(data);
      final List<dynamic> prices = _list(chart['prices']);
      final List<dynamic> volumes = _list(chart['total_volumes']);
      final List<MarketPoint> points = <MarketPoint>[];
      for (int i = 0; i < prices.length; i++) {
        final List<dynamic> row = _list(prices[i]);
        final double? time = row.isNotEmpty ? _toDouble(row[0]) : null;
        final double? price = row.length > 1 ? _toDouble(row[1]) : null;
        if (time == null || price == null) continue;
        final List<dynamic> volumeRow = i < volumes.length ? _list(volumes[i]) : const <dynamic>[];
        points.add(MarketPoint(DateTime.fromMillisecondsSinceEpoch(time.toInt()), price,
            volumeRow.length > 1 ? _toDouble(volumeRow[1]) : null));
      }
      if (points.isEmpty) throw MarketDataException('CoinGecko has no chart for ${asset.symbol}.');
      return MarketSeries(points: points, currency: 'USD', source: name);
    } on MarketDataException {
      // Keep charts working through CoinGecko's tight public rate limit.
      final MarketSeries? fallback = await _yahooFallback(asset, period, referencePrice);
      if (fallback != null) return fallback;
      rethrow;
    }
  }

  Future<MarketSeries?> _yahooFallback(MarketAsset asset, MarketPeriod period, double? referencePrice) async {
    try {
      final MarketSeries series = await const YahooMarketSource()
          .series(MarketAsset(id: '${asset.symbol.toUpperCase()}-USD', symbol: asset.symbol, name: asset.name), period,
              expectCrypto: true);
      if (series.isEmpty) return null;
      // Yahoo tickers are not unique across coins; reject a series priced like another coin.
      if (referencePrice != null && referencePrice > 0) {
        final double ratio = series.last / referencePrice;
        if (ratio < 0.8 || ratio > 1.25) return null;
      }
      return series;
    } on MarketDataException {
      return null;
    }
  }
}

Duration _seriesMaxAge(MarketPeriod period) => switch (period) {
      MarketPeriod.day => const Duration(seconds: 60),
      MarketPeriod.week => const Duration(minutes: 5),
      _ => const Duration(minutes: 30),
    };

// ── Yahoo Finance (stocks, ETFs, indices) ──────────────────────────────────

class YahooMarketSource extends MarketDataSource {
  const YahooMarketSource();

  static const String _api = 'https://query1.finance.yahoo.com';

  @override
  MarketKind get kind => MarketKind.stock;
  @override
  String get name => 'Yahoo Finance';
  @override
  String get webName => 'Yahoo Finance';
  @override
  String get sparklineLabel => '1D';
  @override
  String get changeLabel => 'DAY';
  @override
  List<MarketList> get lists => const <MarketList>[
        MarketList.watchlist,
        MarketList.indices,
        MarketList.mostActive,
        MarketList.gainers,
        MarketList.losers,
      ];

  @override
  List<MarketAsset> get defaultWatchlist => const <MarketAsset>[
        MarketAsset(id: '^GSPC', symbol: '^GSPC', name: 'S&P 500', type: 'Index'),
        MarketAsset(id: 'AAPL', symbol: 'AAPL', name: 'Apple Inc.', type: 'Equity'),
        MarketAsset(id: 'MSFT', symbol: 'MSFT', name: 'Microsoft Corporation', type: 'Equity'),
        MarketAsset(id: 'NVDA', symbol: 'NVDA', name: 'NVIDIA Corporation', type: 'Equity'),
      ];

  static const List<MarketAsset> _indices = <MarketAsset>[
    MarketAsset(id: '^GSPC', symbol: '^GSPC', name: 'S&P 500', type: 'Index'),
    MarketAsset(id: '^IXIC', symbol: '^IXIC', name: 'NASDAQ Composite', type: 'Index'),
    MarketAsset(id: '^DJI', symbol: '^DJI', name: 'Dow Jones Industrial Average', type: 'Index'),
    MarketAsset(id: '^RUT', symbol: '^RUT', name: 'Russell 2000', type: 'Index'),
    MarketAsset(id: '^VIX', symbol: '^VIX', name: 'CBOE Volatility Index', type: 'Index'),
    MarketAsset(id: '^FTSE', symbol: '^FTSE', name: 'FTSE 100', type: 'Index'),
    MarketAsset(id: '^GDAXI', symbol: '^GDAXI', name: 'DAX', type: 'Index'),
    MarketAsset(id: '^FCHI', symbol: '^FCHI', name: 'CAC 40', type: 'Index'),
    MarketAsset(id: '^N225', symbol: '^N225', name: 'Nikkei 225', type: 'Index'),
    MarketAsset(id: '^HSI', symbol: '^HSI', name: 'Hang Seng Index', type: 'Index'),
    MarketAsset(id: 'GC=F', symbol: 'GC=F', name: 'Gold', type: 'Futures'),
    MarketAsset(id: 'CL=F', symbol: 'CL=F', name: 'Crude Oil', type: 'Futures'),
    MarketAsset(id: 'EURUSD=X', symbol: 'EURUSD=X', name: 'EUR/USD', type: 'Currency'),
  ];

  static const Map<String, String> _typeNames = <String, String>{
    'EQUITY': 'Equity',
    'ETF': 'ETF',
    'INDEX': 'Index',
    'MUTUALFUND': 'Fund',
    'CURRENCY': 'Currency',
    'FUTURE': 'Futures',
    'CRYPTOCURRENCY': 'Crypto',
  };

  Future<Object?> _get(String path, Map<String, String> query, Duration maxAge) =>
      _MarketHttp.getJson(Uri.parse('$_api$path').replace(queryParameters: query), maxAge: maxAge, provider: name);

  @override
  String webUrl(MarketAsset asset) => 'https://finance.yahoo.com/quote/${Uri.encodeComponent(asset.symbol)}';

  @override
  Future<List<MarketAsset>> search(String query) async {
    final Object? data = await _get(
        '/v1/finance/search',
        <String, String>{'q': query, 'quotesCount': '15', 'newsCount': '0', 'listsCount': '0'},
        const Duration(minutes: 10));
    return _list(_map(data)['quotes'])
        .map(_map)
        .where((Map<String, dynamic> quote) => _toText(quote['symbol']) != null && quote['isYahooFinance'] != false)
        .map((Map<String, dynamic> quote) => MarketAsset(
              id: quote['symbol'] as String,
              symbol: quote['symbol'] as String,
              name: _toText(quote['longname']) ?? _toText(quote['shortname']) ?? quote['symbol'] as String,
              exchange: _toText(quote['exchDisp']),
              type: _toText(quote['typeDisp']),
            ))
        .toList(growable: false);
  }

  MarketQuote? _sparkQuote(Map<String, dynamic> result, MarketAsset? known) {
    final Map<String, dynamic> response = _map(_list(result['response']).firstOrNull);
    final Map<String, dynamic> meta = _map(response['meta']);
    final double? price = _toDouble(meta['regularMarketPrice']);
    if (price == null) return null;
    final String symbol = _toText(meta['symbol']) ?? _toText(result['symbol']) ?? known?.id ?? '';
    if (symbol.isEmpty) return null;
    final List<double> closes = _list(_map(_list(_map(response['indicators'])['quote']).firstOrNull)['close'])
        .map(_toDouble)
        .whereType<double>()
        .toList(growable: false);
    final double? previousClose = _toDouble(meta['chartPreviousClose']) ?? _toDouble(meta['previousClose']);
    final double? changePercent = _toDouble(meta['regularMarketChangePercent']) ??
        (previousClose != null && previousClose != 0 ? (price - previousClose) / previousClose * 100 : null);
    final MarketAsset asset = MarketAsset(
      id: known?.id ?? symbol,
      symbol: symbol,
      name: _toText(meta['longName']) ?? _toText(meta['shortName']) ?? known?.name ?? symbol,
      exchange: _toText(meta['fullExchangeName']) ?? known?.exchange,
      type: _typeNames[meta['instrumentType']] ?? known?.type,
    );
    final int? time = _toInt(meta['regularMarketTime']);
    return MarketQuote(
      asset: asset,
      price: price,
      currency: _toText(meta['currency']) ?? 'USD',
      changePercent: changePercent,
      change: previousClose == null ? null : price - previousClose,
      sparkline: _downsample(closes, 56),
      volume: _toDouble(meta['regularMarketVolume']),
      dayHigh: _toDouble(meta['regularMarketDayHigh']),
      dayLow: _toDouble(meta['regularMarketDayLow']),
      previousClose: previousClose,
      yearHigh: _toDouble(meta['fiftyTwoWeekHigh']),
      yearLow: _toDouble(meta['fiftyTwoWeekLow']),
      updatedAt: time == null ? null : DateTime.fromMillisecondsSinceEpoch(time * 1000),
    );
  }

  @override
  Future<List<MarketQuote>> quotes(List<MarketAsset> assets) async {
    if (assets.isEmpty) return const <MarketQuote>[];
    final Map<String, MarketAsset> known = <String, MarketAsset>{
      for (final MarketAsset asset in assets) asset.id: asset,
    };
    final List<String> symbols = known.keys.toList()..sort();
    final Map<String, MarketQuote> bySymbol = <String, MarketQuote>{};
    final List<Future<void>> requests = <Future<void>>[];
    // The spark endpoint answers up to 20 symbols per request.
    for (int start = 0; start < symbols.length; start += 20) {
      final List<String> chunk = symbols.sublist(start, math.min(symbols.length, start + 20));
      requests.add(_get(
              '/v7/finance/spark',
              <String, String>{'symbols': chunk.join(','), 'range': '1d', 'interval': '15m'},
              const Duration(seconds: 45))
          .then((Object? data) {
        for (final Map<String, dynamic> result in _list(_map(_map(data)['spark'])['result']).map(_map)) {
          final String symbol = _toText(result['symbol']) ?? '';
          final MarketQuote? quote = _sparkQuote(result, known[symbol]);
          if (quote != null) bySymbol[quote.asset.id] = quote;
        }
      }));
    }
    await Future.wait(requests);
    return assets.map((MarketAsset asset) => bySymbol[asset.id]).whereType<MarketQuote>().toList(growable: false);
  }

  @override
  Future<List<MarketQuote>> discover(MarketList list) async {
    if (list == MarketList.indices) return quotes(_indices);
    final String screener = switch (list) {
      MarketList.gainers => 'day_gainers',
      MarketList.losers => 'day_losers',
      _ => 'most_actives',
    };
    final Object? data = await _get('/v1/finance/screener/predefined/saved',
        <String, String>{'scrIds': screener, 'count': '25'}, const Duration(minutes: 2));
    final List<Map<String, dynamic>> rows =
        _list(_map(_list(_map(_map(data)['finance'])['result']).firstOrNull)['quotes']).map(_map).toList();
    final Map<String, double> marketCaps = <String, double>{};
    final List<MarketAsset> assets = <MarketAsset>[];
    for (final Map<String, dynamic> row in rows) {
      final String? symbol = _toText(row['symbol']);
      if (symbol == null) continue;
      final double? marketCap = _toDouble(row['marketCap']);
      if (marketCap != null) marketCaps[symbol] = marketCap;
      assets.add(MarketAsset(
        id: symbol,
        symbol: symbol,
        name: _toText(row['longName']) ?? _toText(row['shortName']) ?? symbol,
        exchange: _toText(row['fullExchangeName']),
        type: _toText(row['typeDisp']),
      ));
    }
    final List<MarketQuote> quoted = await quotes(assets);
    return quoted
        .map((MarketQuote quote) => marketCaps[quote.asset.id] == null
            ? quote
            : MarketQuote(
                asset: quote.asset,
                price: quote.price,
                currency: quote.currency,
                changePercent: quote.changePercent,
                change: quote.change,
                sparkline: quote.sparkline,
                marketCap: marketCaps[quote.asset.id],
                volume: quote.volume,
                dayHigh: quote.dayHigh,
                dayLow: quote.dayLow,
                previousClose: quote.previousClose,
                yearHigh: quote.yearHigh,
                yearLow: quote.yearLow,
                updatedAt: quote.updatedAt,
              ))
        .toList(growable: false);
  }

  static (String, String) _rangeFor(MarketPeriod period) => switch (period) {
        MarketPeriod.day => ('1d', '5m'),
        MarketPeriod.week => ('5d', '15m'),
        MarketPeriod.month => ('1mo', '60m'),
        MarketPeriod.quarter => ('3mo', '1d'),
        MarketPeriod.half => ('6mo', '1d'),
        MarketPeriod.ytd => ('ytd', '1d'),
        MarketPeriod.year => ('1y', '1d'),
        MarketPeriod.fiveYears => ('5y', '1wk'),
        MarketPeriod.max => ('max', '1mo'),
      };

  @override
  Future<MarketSeries> series(MarketAsset asset, MarketPeriod period,
      {double? referencePrice, bool expectCrypto = false}) async {
    final (String range, String interval) = _rangeFor(period);
    final Object? data = await _get(
        '/v8/finance/chart/${Uri.encodeComponent(asset.id)}',
        <String, String>{'range': range, 'interval': interval, 'includePrePost': 'false'},
        _seriesMaxAge(period));
    final Map<String, dynamic> chart = _map(_map(data)['chart']);
    final Map<String, dynamic> result = _map(_list(chart['result']).firstOrNull);
    if (result.isEmpty) {
      final String? description = _toText(_map(chart['error'])['description']);
      throw MarketDataException(description ?? 'No chart data for ${asset.symbol}.');
    }
    final Map<String, dynamic> meta = _map(result['meta']);
    if (expectCrypto && meta['instrumentType'] != 'CRYPTOCURRENCY') {
      throw MarketDataException('No crypto chart for ${asset.symbol}.');
    }
    final List<dynamic> timestamps = _list(result['timestamp']);
    final Map<String, dynamic> quote = _map(_list(_map(result['indicators'])['quote']).firstOrNull);
    final List<dynamic> closes = _list(quote['close']);
    final List<dynamic> volumes = _list(quote['volume']);
    final List<MarketPoint> points = <MarketPoint>[];
    for (int i = 0; i < timestamps.length && i < closes.length; i++) {
      final int? time = _toInt(timestamps[i]);
      final double? close = _toDouble(closes[i]);
      if (time == null || close == null) continue;
      points.add(MarketPoint(DateTime.fromMillisecondsSinceEpoch(time * 1000), close,
          i < volumes.length ? _toDouble(volumes[i]) : null));
    }
    // Yahoo reports the live price separately; keep the last point current.
    final double? live = _toDouble(meta['regularMarketPrice']);
    final int? liveTime = _toInt(meta['regularMarketTime']);
    if (live != null && liveTime != null && points.isNotEmpty) {
      final DateTime at = DateTime.fromMillisecondsSinceEpoch(liveTime * 1000);
      if (at.isAfter(points.last.time)) points.add(MarketPoint(at, live));
    }
    if (points.isEmpty) throw MarketDataException('No chart data for ${asset.symbol} in this period.');
    return MarketSeries(
      points: points,
      currency: _toText(meta['currency']) ?? 'USD',
      source: name,
      previousClose: period == MarketPeriod.day && !expectCrypto ? _toDouble(meta['chartPreviousClose']) : null,
    );
  }
}
