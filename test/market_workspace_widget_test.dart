import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/pages/launcher/markets/launcher_market_workspace.dart';
import 'package:tabame/pages/launcher/markets/market_data_source.dart';
import 'package:tabame/pages/launcher/markets/market_models.dart';
import 'package:tabame/pages/launcher/markets/market_watchlist_store.dart';

/// Deterministic stand-in for CoinGecko, so layout and keyboard flows run offline.
class _FakeCryptoSource extends CoinGeckoMarketSource {
  const _FakeCryptoSource();

  static const List<MarketAsset> _catalog = <MarketAsset>[
    MarketAsset(id: 'bitcoin', symbol: 'BTC', name: 'Bitcoin'),
    MarketAsset(id: 'ethereum', symbol: 'ETH', name: 'Ethereum'),
    MarketAsset(id: 'solana', symbol: 'SOL', name: 'Solana'),
    MarketAsset(id: 'solv-protocol', symbol: 'SOLV', name: 'Solv Protocol with a very long project name'),
  ];

  static List<double> _walk(int seed, int count, double start) {
    final math.Random random = math.Random(seed);
    double value = start;
    return List<double>.generate(count, (int i) => value *= 1 + (random.nextDouble() - 0.48) * 0.03);
  }

  MarketQuote _quote(MarketAsset asset) {
    final int seed = asset.id.hashCode;
    final double price = asset.id == 'bitcoin' ? 47684 : (asset.id == 'solv-protocol' ? 0.0004213 : 57.45);
    return MarketQuote(
      asset: asset,
      price: price,
      currency: 'USD',
      changePercent: seed.isEven ? 2.31 : -1.12,
      sparkline: _walk(seed, 56, price),
      rank: 1,
      marketCap: 959952447559,
      volume: 16898024929,
      dayHigh: price * 1.02,
      dayLow: price * 0.98,
      allTimeHigh: price * 2.6,
      allTimeHighChangePercent: -62.18,
      circulatingSupply: 20124390,
      maxSupply: 21000000,
    );
  }

  @override
  Future<List<MarketAsset>> search(String query) async => _catalog
      .where((MarketAsset asset) =>
          asset.symbol.toLowerCase().startsWith(query.toLowerCase()) ||
          asset.name.toLowerCase().contains(query.toLowerCase()))
      .toList();

  @override
  Future<List<MarketQuote>> quotes(List<MarketAsset> assets) async => assets.map(_quote).toList();

  @override
  Future<List<MarketQuote>> discover(MarketList list) async => _catalog.map(_quote).toList();

  @override
  Future<MarketSeries> series(MarketAsset asset, MarketPeriod period, {double? referencePrice}) async {
    final List<double> prices = _walk(period.index, 120, referencePrice ?? 100);
    final DateTime start = DateTime(2026, 11, 13);
    return MarketSeries(
      points: <MarketPoint>[
        for (int i = 0; i < prices.length; i++)
          MarketPoint(start.add(Duration(hours: i * 6)), prices[i], 1000.0 + i * 13 % 700),
      ],
      currency: 'USD',
      source: 'Fake',
    );
  }
}

void main() {
  Future<GlobalKey<LauncherMarketWorkspaceState>> pumpWorkspace(
    WidgetTester tester, {
    required Size size,
    String query = '',
    VoidCallback? onClearSearch,
    VoidCallback? onExit,
  }) async {
    // Reset inside the test body so the store's futures belong to the fake-async zone.
    MarketWatchlistStore.instance.useInMemoryForTesting();
    final GlobalKey<LauncherMarketWorkspaceState> key = GlobalKey<LauncherMarketWorkspaceState>();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: LauncherMarketWorkspace(
          key: key,
          kind: MarketKind.crypto,
          query: query,
          source: const _FakeCryptoSource(),
          onSearchRequested: () {},
          onClearSearch: onClearSearch ?? () {},
          onExit: onExit ?? () {},
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    return key;
  }

  Future<void> disposeWorkspace(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 500));
  }

  KeyDownEvent keyDown(LogicalKeyboardKey key) =>
      KeyDownEvent(physicalKey: PhysicalKeyboardKey.keyA, logicalKey: key, timeStamp: Duration.zero);

  for (final Size size in <Size>[const Size(715, 560), const Size(1100, 760), const Size(480, 420), const Size(715, 300)]) {
    testWidgets('lays out without overflow at ${size.width.toInt()}x${size.height.toInt()}', (WidgetTester tester) async {
      await pumpWorkspace(tester, size: size);
      expect(find.text('BTC'), findsWidgets);
      expect(tester.takeException(), isNull);
      await disposeWorkspace(tester);
    });
  }

  testWidgets('moves the selection and changes the chart period from the keyboard', (WidgetTester tester) async {
    final GlobalKey<LauncherMarketWorkspaceState> key = await pumpWorkspace(tester, size: const Size(715, 560));
    expect(find.textContaining('Past month', findRichText: true), findsOneWidget);

    key.currentState!.handleSearchKey(keyDown(LogicalKeyboardKey.arrowDown));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Ethereum'), findsWidgets);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    key.currentState!.handleSearchKey(keyDown(LogicalKeyboardKey.arrowRight));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 300));
    expect(MarketWatchlistStore.instance.stateOf(MarketKind.crypto).period, MarketPeriod.quarter);
    expect(find.textContaining('Past 3 months', findRichText: true), findsOneWidget);
    await disposeWorkspace(tester);
  });

  testWidgets('adds a search result to the watchlist with Enter', (WidgetTester tester) async {
    bool cleared = false;
    final GlobalKey<LauncherMarketWorkspaceState> key = await pumpWorkspace(tester,
        size: const Size(715, 560), query: 'solv', onClearSearch: () => cleared = true);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Results for “solv”'), findsOneWidget);

    key.currentState!.handleSearchKey(keyDown(LogicalKeyboardKey.enter));
    await tester.pump(const Duration(milliseconds: 50));
    expect(MarketWatchlistStore.instance.stateOf(MarketKind.crypto).contains('solv-protocol'), isTrue);
    expect(cleared, isTrue);
    expect(tester.takeException(), isNull);
    await disposeWorkspace(tester);
  });

  testWidgets('toggles watching with Ctrl+D', (WidgetTester tester) async {
    final GlobalKey<LauncherMarketWorkspaceState> key = await pumpWorkspace(tester, size: const Size(715, 560));
    expect(MarketWatchlistStore.instance.stateOf(MarketKind.crypto).contains('bitcoin'), isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    key.currentState!.handleSearchKey(keyDown(LogicalKeyboardKey.keyD));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 300));
    expect(MarketWatchlistStore.instance.stateOf(MarketKind.crypto).contains('bitcoin'), isFalse);
    await disposeWorkspace(tester);
  });
}
