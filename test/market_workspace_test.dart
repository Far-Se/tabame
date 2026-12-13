import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/pages/launcher/markets/launcher_market_workspace.dart';
import 'package:tabame/pages/launcher/markets/market_models.dart';

void main() {
  group('Market query', () {
    test('splits a trailing period from the search text', () {
      expect(parseMarketQuery('btc 1y'), (text: 'btc', period: MarketPeriod.year));
      expect(parseMarketQuery('  apple  inc   ytd '), (text: 'apple inc', period: MarketPeriod.ytd));
      expect(parseMarketQuery('max'), (text: '', period: MarketPeriod.max));
      expect(parseMarketQuery('5d'), (text: '', period: MarketPeriod.week));
      expect(parseMarketQuery('solana'), (text: 'solana', period: null));
      expect(parseMarketQuery(''), (text: '', period: null));
    });

    test('only treats known tokens as periods', () {
      expect(MarketPeriod.tryParse('2y'), isNull);
      expect(MarketPeriod.tryParse('1D'), MarketPeriod.day);
      expect(MarketPeriod.fromName('fiveYears'), MarketPeriod.fiveYears);
      expect(MarketPeriod.fromName('unknown'), MarketPeriod.month);
    });
  });

  group('Market formatting', () {
    test('formats prices by magnitude', () {
      expect(formatMarketPrice(47684, currency: 'USD'), r'$47,684.00');
      expect(formatMarketPrice(1234567.891), '1,234,567.89');
      expect(formatMarketPrice(0.5), '0.5000');
      expect(formatMarketPrice(0.00001234, currency: 'EUR'), '€0.00001234');
      expect(formatMarketPrice(-12.5, currency: 'USD'), r'-$12.50');
      expect(formatMarketPrice(412, currency: 'GBp'), 'GBp 412.00');
      expect(formatMarketPrice(10, currency: 'SEK'), 'SEK 10.00');
    });

    test('formats axis ticks with the precision of their step', () {
      expect(formatMarketAxis(45000, 5000), '45,000');
      expect(formatMarketAxis(47.5, 2.5), '47.5');
      expect(formatMarketAxis(0.25, 0.05), '0.25');
      expect(formatMarketAxis(0.00042, 0.00002), '0.00042');
      expect(formatMarketAxis(-10, 5), '-10');
    });

    test('formats compact values, percents, and changes', () {
      expect(formatMarketCompact(959952447559, currency: 'USD'), r'$960.0B');
      expect(formatMarketCompact(21000000), '21.00M');
      expect(formatMarketCompact(1.2e12), '1.20T');
      expect(formatMarketCompact(512), '512');
      expect(formatMarketCompact(null), '—');
      expect(formatMarketPercent(2.456), '+2.46%');
      expect(formatMarketPercent(-0.4), '-0.40%');
      expect(formatMarketPercent(null), '—');
      expect(formatMarketChange(-3.2, currency: 'USD'), r'-$3.20');
      expect(formatMarketChange(1500, currency: 'USD'), r'+$1,500.00');
    });

    test('measures series change from the previous close when known', () {
      final MarketSeries series = MarketSeries(
        points: <MarketPoint>[MarketPoint(DateTime(2026), 100), MarketPoint(DateTime(2026, 1, 2), 110)],
        currency: 'USD',
        source: 'test',
        previousClose: 105,
      );
      expect(series.baseline, 105);
      expect(series.change, 5);
      expect(series.high, 110);
      expect(series.low, 100);
      expect(series.changePercent, closeTo(4.7619, 0.001));
    });
  });
}
