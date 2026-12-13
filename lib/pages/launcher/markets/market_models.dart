import 'dart:math' as math;

enum MarketKind { crypto, stock }

/// Chart ranges shared by both markets. Each source maps them to its own API.
enum MarketPeriod {
  day('1D'),
  week('1W'),
  month('1M'),
  quarter('3M'),
  half('6M'),
  ytd('YTD'),
  year('1Y'),
  fiveYears('5Y'),
  max('MAX');

  const MarketPeriod(this.label);
  final String label;

  bool get isIntraday => this == MarketPeriod.day || this == MarketPeriod.week;

  static const Map<String, MarketPeriod> _aliases = <String, MarketPeriod>{
    '1d': MarketPeriod.day,
    '24h': MarketPeriod.day,
    'day': MarketPeriod.day,
    '1w': MarketPeriod.week,
    '5d': MarketPeriod.week,
    '7d': MarketPeriod.week,
    'week': MarketPeriod.week,
    '1m': MarketPeriod.month,
    '30d': MarketPeriod.month,
    'month': MarketPeriod.month,
    '3m': MarketPeriod.quarter,
    '6m': MarketPeriod.half,
    'ytd': MarketPeriod.ytd,
    '1y': MarketPeriod.year,
    '12m': MarketPeriod.year,
    'year': MarketPeriod.year,
    '5y': MarketPeriod.fiveYears,
    'max': MarketPeriod.max,
    'all': MarketPeriod.max,
  };

  /// Parses a period token typed in the launcher, e.g. `1y`, `ytd`, `max`.
  static MarketPeriod? tryParse(String token) => _aliases[token.trim().toLowerCase()];

  static MarketPeriod fromName(String? name, {MarketPeriod fallback = MarketPeriod.month}) {
    for (final MarketPeriod period in MarketPeriod.values) {
      if (period.name == name) return period;
    }
    return fallback;
  }
}

/// A watchable instrument: a coin (CoinGecko id) or a ticker symbol (Yahoo).
class MarketAsset {
  const MarketAsset({
    required this.id,
    required this.symbol,
    required this.name,
    this.imageUrl,
    this.exchange,
    this.type,
  });

  /// CoinGecko id for coins, the Yahoo symbol for stocks.
  final String id;
  final String symbol;
  final String name;
  final String? imageUrl;
  final String? exchange;

  /// Instrument type shown as a badge, e.g. `Equity`, `ETF`, `Index`.
  final String? type;

  MarketAsset merge(MarketAsset other) => MarketAsset(
        id: id,
        symbol: other.symbol.isNotEmpty ? other.symbol : symbol,
        name: other.name.isNotEmpty ? other.name : name,
        imageUrl: other.imageUrl ?? imageUrl,
        exchange: other.exchange ?? exchange,
        type: other.type ?? type,
      );

  Map<String, dynamic> toMap() => <String, dynamic>{
        'id': id,
        'symbol': symbol,
        'name': name,
        if (imageUrl != null) 'imageUrl': imageUrl,
        if (exchange != null) 'exchange': exchange,
        if (type != null) 'type': type,
      };

  factory MarketAsset.fromMap(Map<String, dynamic> map) => MarketAsset(
        id: map['id'] as String,
        symbol: map['symbol'] as String? ?? map['id'] as String,
        name: map['name'] as String? ?? map['id'] as String,
        imageUrl: map['imageUrl'] as String?,
        exchange: map['exchange'] as String?,
        type: map['type'] as String?,
      );

  @override
  bool operator ==(Object other) => other is MarketAsset && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// A snapshot of an asset's latest price plus the stats each source provides.
class MarketQuote {
  const MarketQuote({
    required this.asset,
    required this.price,
    required this.currency,
    this.changePercent,
    this.change,
    this.sparkline = const <double>[],
    this.rank,
    this.marketCap,
    this.volume,
    this.dayHigh,
    this.dayLow,
    this.previousClose,
    this.yearHigh,
    this.yearLow,
    this.allTimeHigh,
    this.allTimeHighChangePercent,
    this.allTimeLow,
    this.circulatingSupply,
    this.maxSupply,
    this.marketState,
    this.updatedAt,
  });

  final MarketAsset asset;
  final double price;
  final String currency;

  /// 24h change for coins, day change for stocks.
  final double? changePercent;
  final double? change;
  final List<double> sparkline;
  final int? rank;
  final double? marketCap;
  final double? volume;
  final double? dayHigh;
  final double? dayLow;
  final double? previousClose;
  final double? yearHigh;
  final double? yearLow;
  final double? allTimeHigh;
  final double? allTimeHighChangePercent;
  final double? allTimeLow;
  final double? circulatingSupply;
  final double? maxSupply;
  final String? marketState;
  final DateTime? updatedAt;
}

class MarketPoint {
  const MarketPoint(this.time, this.price, [this.volume]);

  final DateTime time;
  final double price;
  final double? volume;
}

class MarketSeries {
  MarketSeries({
    required List<MarketPoint> points,
    required this.currency,
    required this.source,
    this.previousClose,
  }) : points = List<MarketPoint>.unmodifiable(points);

  final List<MarketPoint> points;
  final String currency;

  /// Short name of the provider that served the data, shown under the chart.
  final String source;

  /// For intraday stock charts, changes are measured from yesterday's close.
  final double? previousClose;

  bool get isEmpty => points.isEmpty;
  bool get hasVolume => points.any((MarketPoint point) => (point.volume ?? 0) > 0);
  double get first => points.isEmpty ? 0 : points.first.price;
  double get last => points.isEmpty ? 0 : points.last.price;
  double get baseline => previousClose ?? first;
  double get high => points.isEmpty ? 0 : points.map((MarketPoint point) => point.price).reduce(math.max);
  double get low => points.isEmpty ? 0 : points.map((MarketPoint point) => point.price).reduce(math.min);
  double get change => last - baseline;
  double get changePercent => baseline == 0 ? 0 : change / baseline * 100;
}

class MarketDataException implements Exception {
  const MarketDataException(this.message, {this.rateLimited = false});

  final String message;
  final bool rateLimited;

  @override
  String toString() => message;
}

// ── Formatting ─────────────────────────────────────────────────────────────

const Map<String, String> _currencySymbols = <String, String>{
  'USD': r'$',
  'EUR': '€',
  'GBP': '£',
  'JPY': '¥',
  'CNY': '¥',
  'INR': '₹',
  'KRW': '₩',
  'CAD': r'C$',
  'AUD': r'A$',
  'HKD': r'HK$',
  'CHF': 'CHF ',
};

String marketCurrencyPrefix(String currency) {
  // London listings quote in pence (`GBp`); keep the code so it is not mistaken for pounds.
  if (currency == 'GBp') return 'GBp ';
  final String code = currency.toUpperCase();
  return _currencySymbols[code] ?? (code.isEmpty ? '' : '$code ');
}

String _group(String digits) {
  final StringBuffer buffer = StringBuffer();
  for (int i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

/// Formats a price with precision that adapts to its magnitude, so sub-cent
/// coins keep their significant digits and large prices get grouping.
String formatMarketPrice(double value, {String currency = ''}) {
  final String prefix = currency.isEmpty ? '' : marketCurrencyPrefix(currency);
  if (value.isNaN || value.isInfinite) return '$prefix—';
  final double absolute = value.abs();
  final String sign = value < 0 ? '-' : '';
  final int decimals;
  if (absolute == 0 || absolute >= 1) {
    decimals = 2;
  } else {
    // Show four significant digits for values under 1.
    decimals = (math.min(10, 3 - (math.log(absolute) / math.ln10).floor())).clamp(2, 10);
  }
  final String fixed = absolute.toStringAsFixed(decimals);
  final List<String> parts = fixed.split('.');
  final String whole = _group(parts.first);
  return '$sign$prefix$whole${parts.length > 1 ? '.${parts[1]}' : ''}';
}

/// Formats a chart axis tick with exactly the decimals its step needs,
/// so 45000 stays `45,000` and a 2.5 step shows `47.5`.
String formatMarketAxis(double value, double step) {
  int decimals = 0;
  double scaled = step.abs();
  while (decimals < 10 && scaled > 0 && (scaled - scaled.roundToDouble()).abs() > 1e-6 * math.max(1, scaled)) {
    decimals++;
    scaled *= 10;
  }
  final String fixed = value.abs().toStringAsFixed(decimals);
  final List<String> parts = fixed.split('.');
  final String sign = value < 0 && fixed.replaceAll(RegExp(r'[0.]'), '').isNotEmpty ? '-' : '';
  return '$sign${_group(parts.first)}${parts.length > 1 ? '.${parts[1]}' : ''}';
}

/// 1234567 → `1.23M`. Used for market caps, volumes, and supplies.
String formatMarketCompact(double? value, {String currency = ''}) {
  if (value == null || value.isNaN) return '—';
  final String prefix = currency.isEmpty ? '' : marketCurrencyPrefix(currency);
  final double absolute = value.abs();
  final String sign = value < 0 ? '-' : '';
  const List<(double, String)> units = <(double, String)>[(1e12, 'T'), (1e9, 'B'), (1e6, 'M'), (1e3, 'K')];
  for (final (double size, String suffix) in units) {
    if (absolute >= size) {
      final double scaled = absolute / size;
      return '$sign$prefix${scaled.toStringAsFixed(scaled >= 100 ? 1 : 2)}$suffix';
    }
  }
  return '$sign$prefix${absolute.toStringAsFixed(absolute >= 100 ? 0 : 2)}';
}

String formatMarketPercent(double? value, {bool signed = true}) {
  if (value == null || value.isNaN) return '—';
  final String sign = signed && value > 0 ? '+' : '';
  return '$sign${value.toStringAsFixed(value.abs() >= 1000 ? 0 : 2)}%';
}

String formatMarketChange(double value, {String currency = ''}) {
  final String formatted = formatMarketPrice(value.abs(), currency: currency);
  return value < 0 ? '-$formatted' : '+$formatted';
}
