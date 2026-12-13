// ignore_for_file: invalid_use_of_protected_member

part of 'launcher_market_workspace.dart';

extension _LauncherMarketViews on LauncherMarketWorkspaceState {
  TextStyle _style(double size, {Color? color, FontWeight weight = FontWeight.w500, bool tabular = false}) =>
      launcherTextStyle((Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
        fontSize: size,
        color: color ?? _ink,
        fontWeight: weight,
        height: 1.25,
        fontFeatures: tabular ? const <ui.FontFeature>[ui.FontFeature.tabularFigures()] : null,
      ));

  ({Color up, Color down}) get _trend => marketTrendColors(context);
  Color _changeColor(double? value) => value == null ? _muted : (value >= 0 ? _trend.up : _trend.down);

  // ── Top bar ───────────────────────────────────────────────────────────────

  Widget _buildTopBar(double width) {
    final bool crypto = _kind == MarketKind.crypto;
    return Container(
      height: 42,
      padding: const EdgeInsets.only(left: 14, right: 6),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _line))),
      child: Row(children: <Widget>[
        Icon(crypto ? Icons.currency_bitcoin_rounded : Icons.candlestick_chart_outlined, size: 18, color: _accent),
        const SizedBox(width: 8),
        Text(crypto ? 'Crypto' : 'Stocks', style: _style(14, weight: FontWeight.w700)),
        const SizedBox(width: 12),
        Expanded(
          child: WindowsScrollView(
            scrollDirection: Axis.horizontal,
            showScrollbar: false,
            clipBehavior: Clip.hardEdge,
            child: Row(children: <Widget>[
              for (int i = 0; i < _source.lists.length; i++) _buildTab(_source.lists[i], i),
            ]),
          ),
        ),
        if (_updatedAt != null && width >= 560)
          Padding(
            padding: const EdgeInsets.only(left: 8, right: 2),
            child: Text(
                'Updated ${_updatedAt!.hour.toString().padLeft(2, '0')}:${_updatedAt!.minute.toString().padLeft(2, '0')}',
                style: _style(10.5, color: _muted, tabular: true)),
          ),
        _iconButton(Icons.refresh_rounded, 'Refresh · Ctrl+R', _listLoading ? null : () => _refresh()),
        _iconButton(Icons.close_rounded, 'Back to launcher · Esc', widget.onExit),
      ]),
    );
  }

  Widget _buildTab(MarketList list, int index) {
    final bool selected = !_searching && _list == list;
    final int? count = list == MarketList.watchlist ? _watch.watchlist.length : null;
    return Tooltip(
      message: 'Ctrl+${index + 1}',
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(
        canRequestFocus: false,
        onTap: () => _selectList(list),
        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: selected ? _accent : Colors.transparent, width: 2))),
          alignment: Alignment.center,
          child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
            Text(list.label,
                style: _style(12, color: selected ? _accent : _muted, weight: FontWeight.w600)),
            if (count != null && count > 0) ...<Widget>[
              const SizedBox(width: 5),
              Text('$count', style: _style(10, color: _muted, tabular: true)),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _buildMessage() => Container(
        color: _accent.withValues(alpha: 0.06),
        padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
        child: Row(children: <Widget>[
          Icon(Icons.info_outline_rounded, size: 15, color: _accent),
          const SizedBox(width: 8),
          Expanded(child: Text(_message!, maxLines: 2, overflow: TextOverflow.ellipsis, style: _style(11))),
          _iconButton(Icons.close_rounded, 'Dismiss', () => setState(() => _message = null)),
        ]),
      );

  // ── List pane ─────────────────────────────────────────────────────────────

  Widget _buildListPane() {
    final List<MarketAsset> rows = _rows;
    final String title = _searching ? 'Results for “$_searchText”' : _list.label;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 6),
        child: Row(children: <Widget>[
          Expanded(
              child: Text(title,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(12.5, weight: FontWeight.w700))),
          if (_listLoading && rows.isNotEmpty)
            SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.5, color: _accent))
          else if (rows.isNotEmpty)
            Text('${rows.length}', style: _style(10.5, color: _muted, tabular: true)),
        ]),
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 5),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _line))),
        child: Row(children: <Widget>[
          Expanded(child: Text('NAME', style: _columnStyle)),
          SizedBox(width: 60, child: Text(_source.sparklineLabel, textAlign: TextAlign.center, style: _columnStyle)),
          SizedBox(
              width: 88, child: Text('PRICE · ${_source.changeLabel}', textAlign: TextAlign.right, style: _columnStyle)),
        ]),
      ),
      Expanded(child: _buildListBody(rows)),
    ]);
  }

  TextStyle get _columnStyle => _style(9.5, color: _muted, weight: FontWeight.w600).copyWith(letterSpacing: 0.8);

  Widget _buildListBody(List<MarketAsset> rows) {
    if (!_ready || (_listLoading && rows.isEmpty)) {
      return Center(
          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: _accent)));
    }
    if (_listError != null && rows.isEmpty) {
      return _emptyState(Icons.cloud_off_rounded, 'Market data unavailable', _listError!,
          action: _textButton('Try again', Icons.refresh_rounded, () => _refresh()));
    }
    if (rows.isEmpty) {
      if (_searching) {
        return _emptyState(Icons.search_off_rounded, 'No matches',
            _kind == MarketKind.crypto ? 'Try a coin name or ticker, like “solana” or “SOL”.' : 'Try a company name or ticker, like “Apple” or “AAPL”.');
      }
      if (_list == MarketList.watchlist) {
        return _emptyState(
          Icons.star_border_rounded,
          'Your watchlist is empty',
          _kind == MarketKind.crypto
              ? 'Type a coin after “crypto” to search, then press Enter to add it.'
              : 'Type a ticker after “stock” to search, then press Enter to add it.',
          action: _textButton(
              _source.lists[1].label, Icons.explore_outlined, () => _selectList(_source.lists[1]),
              quiet: true),
        );
      }
      return _emptyState(Icons.inbox_outlined, 'Nothing to show', 'This list is empty right now.');
    }
    final bool reorderable = !_searching && _list == MarketList.watchlist;
    if (reorderable) {
      return ReorderableListView.builder(
        scrollController: _listScroll,
        buildDefaultDragHandles: false,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: rows.length,
        onReorderItem: _reorder,
        proxyDecorator: (Widget child, int index, Animation<double> animation) =>
            Material(type: MaterialType.transparency, child: child),
        itemBuilder: (BuildContext context, int index) =>
            KeyedSubtree(key: ValueKey<String>(rows[index].id), child: _buildRow(rows[index], index, reorderable)),
      );
    }
    return ListView.builder(
      controller: _listScroll,
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemExtent: LauncherMarketWorkspaceState._rowExtent,
      itemCount: rows.length,
      itemBuilder: (BuildContext context, int index) => _buildRow(rows[index], index, reorderable),
    );
  }

  Widget _buildRow(MarketAsset asset, int index, bool reorderable) {
    final MarketQuote? quote = _quotes[asset.id];
    final MarketAsset shown = quote?.asset.merge(asset) ?? asset;
    final bool selected = index == _selected;
    final bool watched = _watch.contains(asset.id);
    final String subtitle = <String?>[
      shown.name,
      if (_kind == MarketKind.stock) shown.exchange,
    ].whereType<String>().where((String part) => part.isNotEmpty).join(' · ');
    return SizedBox(
      height: LauncherMarketWorkspaceState._rowExtent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: InkWell(
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(6),
          onTap: () => _select(index, openDetail: true),
          onDoubleTap: () {
            _select(index);
            submit();
          },
          child: Container(
            padding: EdgeInsets.only(left: reorderable ? 2 : 8, right: 8),
            decoration: BoxDecoration(
              color: selected ? _accent.withValues(alpha: 0.08) : null,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: selected ? _accent.withValues(alpha: 0.45) : Colors.transparent),
            ),
            child: Row(children: <Widget>[
              if (reorderable)
                ReorderableDragStartListener(
                  index: index,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
                      child: Icon(Icons.drag_indicator_rounded, size: 14, color: _ink.withValues(alpha: 0.28)),
                    ),
                  ),
                ),
              _logo(shown, 24),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(children: <Widget>[
                        Flexible(
                            child: Text(shown.symbol,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: _style(12.5, weight: FontWeight.w700))),
                        if (watched && !reorderable) ...<Widget>[
                          const SizedBox(width: 4),
                          Icon(Icons.star_rounded, size: 12, color: _accent),
                        ],
                      ]),
                      const SizedBox(height: 1),
                      Text(subtitle,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(10.5, color: _muted)),
                    ]),
              ),
              SizedBox(
                width: 60,
                child: Center(child: MarketSparkline(values: quote?.sparkline ?? const <double>[], width: 52, height: 22)),
              ),
              SizedBox(
                width: 84,
                child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(quote == null ? '—' : formatMarketPrice(quote.price, currency: quote.currency),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _style(12, weight: FontWeight.w600, tabular: true, color: quote == null ? _muted : null)),
                      const SizedBox(height: 2),
                      Text(formatMarketPercent(quote?.changePercent),
                          style: _style(10.5,
                              weight: FontWeight.w600, tabular: true, color: _changeColor(quote?.changePercent))),
                    ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _logo(MarketAsset asset, double size) {
    final String letters = asset.symbol.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    final Widget monogram = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(size * 0.25),
        border: Border.all(color: _accent.withValues(alpha: 0.25)),
      ),
      child: Text(letters.isEmpty ? '?' : letters.substring(0, letters.length.clamp(1, 2)).toUpperCase(),
          style: _style(size * 0.36, color: _accent, weight: FontWeight.w700)),
    );
    final String? url = asset.imageUrl;
    if (url == null) return monogram;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size / 2),
      child: Image.network(
        url,
        width: size,
        height: size,
        cacheWidth: (size * 2).round(),
        fit: BoxFit.cover,
        errorBuilder: (BuildContext context, Object error, StackTrace? stack) => monogram,
        frameBuilder: (BuildContext context, Widget child, int? frame, bool synchronous) =>
            frame == null && !synchronous ? monogram : child,
      ),
    );
  }

  // ── Detail pane ───────────────────────────────────────────────────────────

  Widget _buildDetail() {
    final MarketAsset? selected = _selectedAsset;
    if (selected == null) {
      if (_listLoading || !_ready) return const SizedBox.shrink();
      return _emptyState(Icons.show_chart_rounded, 'No asset selected',
          'Pick an asset from the list to see its chart and stats.');
    }
    final MarketQuote? quote = _quotes[selected.id];
    final MarketAsset asset = quote?.asset.merge(selected) ?? selected;
    final MarketSeries? series = _seriesAsset?.id == asset.id ? _series : null;
    return LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
      final bool showStats = constraints.maxHeight >= 360;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 14, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          _buildDetailHeader(asset, quote),
          const SizedBox(height: 10),
          _buildPriceReadout(asset, quote, series),
          const SizedBox(height: 10),
          _buildPeriods(),
          const SizedBox(height: 8),
          Expanded(child: _buildChartArea(asset, series)),
          if (series != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                  '${series.points.length} points · ${series.source}'
                  '${_kind == MarketKind.stock ? ' · quotes may be delayed' : ''}',
                  style: _style(9.5, color: _ink.withValues(alpha: 0.42))),
            ),
          if (showStats) ...<Widget>[
            const SizedBox(height: 8),
            _buildStats(quote, series, constraints.maxWidth, maxRows: constraints.maxHeight >= 470 ? 2 : 1),
          ],
        ]),
      );
    });
  }

  Widget _buildDetailHeader(MarketAsset asset, MarketQuote? quote) {
    final bool watched = _watch.contains(asset.id);
    final List<String> chips = <String>[
      if (quote?.rank != null) '#${quote!.rank}',
      if (_kind == MarketKind.stock && asset.type != null) asset.type!,
      if (_kind == MarketKind.stock && asset.exchange != null) asset.exchange!,
    ];
    return Row(children: <Widget>[
      if (_narrow) _iconButton(Icons.arrow_back_rounded, 'Back to list', () => setState(() => _detailOpen = false)),
      _logo(asset, 34),
      const SizedBox(width: 11),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Row(children: <Widget>[
            Flexible(
                child: Text(asset.symbol,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(18, weight: FontWeight.w700))),
            for (final String chip in chips) ...<Widget>[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(3), border: Border.all(color: _ink.withValues(alpha: 0.18))),
                child: Text(chip, style: _style(9.5, color: _muted, weight: FontWeight.w600)),
              ),
            ],
          ]),
          Text(asset.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(11, color: _muted)),
        ]),
      ),
      _textButton(watched ? 'Watching' : 'Watch', watched ? Icons.star_rounded : Icons.star_border_rounded,
          () => unawaited(_toggleWatch(asset)),
          quiet: watched, tooltip: watched ? 'Remove from watchlist · Ctrl+D' : 'Add to watchlist · Ctrl+D'),
      _iconButton(Icons.open_in_new_rounded, 'Open on ${_source.webName} · Ctrl+O', () => _openWeb(asset)),
    ]);
  }

  String _periodCaption(MarketPeriod period) => switch (period) {
        MarketPeriod.day => _kind == MarketKind.crypto ? 'Past 24 hours' : 'Today',
        MarketPeriod.week => _kind == MarketKind.crypto ? 'Past week' : 'Past 5 days',
        MarketPeriod.month => 'Past month',
        MarketPeriod.quarter => 'Past 3 months',
        MarketPeriod.half => 'Past 6 months',
        MarketPeriod.ytd => 'Year to date',
        MarketPeriod.year => 'Past year',
        MarketPeriod.fiveYears => 'Past 5 years',
        MarketPeriod.max => 'All time',
      };

  Widget _buildPriceReadout(MarketAsset asset, MarketQuote? quote, MarketSeries? series) =>
      ValueListenableBuilder<MarketPoint?>(
        valueListenable: _hoverPoint,
        builder: (BuildContext context, MarketPoint? point, Widget? child) =>
            _buildPriceLine(quote, series == null ? null : point, series),
      );

  Widget _buildPriceLine(MarketQuote? quote, MarketPoint? hover, MarketSeries? series) {
    final String currency = quote?.currency ?? series?.currency ?? 'USD';
    final double? price = hover?.price ?? quote?.price ?? (series?.isEmpty == false ? series!.last : null);
    double? change;
    double? percent;
    String caption;
    if (hover != null && series != null) {
      change = hover.price - series.baseline;
      percent = series.baseline == 0 ? null : change / series.baseline * 100;
      caption = formatMarketTime(hover.time, _period, precise: true);
    } else if (series != null && !series.isEmpty) {
      // Live quotes move between chart refreshes; measure the period change to the live price.
      final double last = quote?.price ?? series.last;
      change = last - series.baseline;
      percent = series.baseline == 0 ? null : change / series.baseline * 100;
      caption = _periodCaption(_period);
    } else {
      change = quote?.change;
      percent = quote?.changePercent;
      caption = _kind == MarketKind.crypto ? 'Past 24 hours' : 'Today';
    }
    final Color color = _changeColor(percent ?? change);
    // Wraps instead of overflowing when a long price meets a narrow detail pane.
    return Wrap(
      spacing: 10,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: <Widget>[
        Text(price == null ? '—' : formatMarketPrice(price, currency: currency),
            maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(26, weight: FontWeight.w700, tabular: true)),
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text.rich(
            TextSpan(children: <InlineSpan>[
              if (change != null || percent != null)
                TextSpan(
                    text: '${<String>[
                      if (change != null) formatMarketChange(change, currency: currency),
                      if (percent != null) '(${formatMarketPercent(percent)})',
                    ].join(' ')}   ',
                    style: _style(12.5, color: color, weight: FontWeight.w700, tabular: true)),
              TextSpan(text: caption, style: _style(11, color: _muted)),
            ]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildPeriods() => SizedBox(
        height: 26,
        child: WindowsScrollView(
          scrollDirection: Axis.horizontal,
          showScrollbar: false,
          clipBehavior: Clip.hardEdge,
          child: Row(children: <Widget>[
            for (final MarketPeriod period in MarketPeriod.values)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Tooltip(
                  message: '${_periodCaption(period)} · Ctrl+←/→',
                  waitDuration: const Duration(milliseconds: 700),
                  child: InkWell(
                    canRequestFocus: false,
                    borderRadius: BorderRadius.circular(4),
                    onTap: () => unawaited(_setPeriod(period)),
                    child: Container(
                      height: 24,
                      constraints: const BoxConstraints(minWidth: 36),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: period == _period ? _accent.withValues(alpha: 0.14) : null,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                            color: period == _period ? _accent.withValues(alpha: 0.45) : _ink.withValues(alpha: 0.10)),
                      ),
                      child: Text(period.label,
                          style: _style(10.5,
                              color: period == _period ? _accent : _muted, weight: FontWeight.w700, tabular: true)),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );

  Widget _buildChartArea(MarketAsset asset, MarketSeries? series) {
    if (series == null) {
      if (_seriesError != null && !_seriesLoading) {
        return _emptyState(Icons.insights_outlined, 'Chart unavailable', _seriesError!,
            action: _textButton('Try again', Icons.refresh_rounded, () => _scheduleSeries(force: true)));
      }
      return Center(
          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: _accent)));
    }
    if (series.points.length < 2) {
      return _emptyState(Icons.insights_outlined, 'Not enough data', 'Try a longer period.');
    }
    return Stack(children: <Widget>[
      Positioned.fill(
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 150),
          opacity: _seriesLoading ? 0.45 : 1,
          child: MarketChart(
            series: series,
            period: _seriesPeriod ?? _period,
            textStyle: _style(10),
            onHover: (MarketPoint? point) => _hoverPoint.value = point,
          ),
        ),
      ),
      if (_seriesLoading)
        Positioned(
          top: 4,
          right: 70,
          child: SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.5, color: _accent)),
        ),
    ]);
  }

  List<(String, String)> _statsFor(MarketQuote? quote, MarketSeries? series) {
    final String currency = quote?.currency ?? series?.currency ?? 'USD';
    String price(double? value) => value == null ? '—' : formatMarketPrice(value, currency: currency);
    // Large prices use compact ranges so both ends fit in a stat cell.
    String range(double? low, double? high) => low == null || high == null
        ? '—'
        : high >= 10000
            ? '${formatMarketCompact(low)} – ${formatMarketCompact(high)}'
            : '${formatMarketPrice(low)} – ${formatMarketPrice(high)}';
    final List<(String, String)> stats = <(String, String)>[
      if (series != null && !series.isEmpty) ...<(String, String)>[
        ('${_period.label} high', price(series.high)),
        ('${_period.label} low', price(series.low)),
      ],
    ];
    if (quote == null) return stats;
    if (_kind == MarketKind.crypto) {
      final String symbol = quote.asset.symbol;
      stats.addAll(<(String, String)>[
        ('Market cap', formatMarketCompact(quote.marketCap, currency: currency)),
        ('Volume 24h', formatMarketCompact(quote.volume, currency: currency)),
        ('24h range', range(quote.dayLow, quote.dayHigh)),
        (
          quote.allTimeHighChangePercent == null
              ? 'All-time high'
              : 'ATH ${formatMarketPercent(quote.allTimeHighChangePercent)}',
          price(quote.allTimeHigh)
        ),
        ('Circulating', quote.circulatingSupply == null ? '—' : '${formatMarketCompact(quote.circulatingSupply)} $symbol'),
        ('Max supply', quote.maxSupply == null ? '∞' : '${formatMarketCompact(quote.maxSupply)} $symbol'),
      ]);
    } else {
      stats.addAll(<(String, String)>[
        ('Prev close', price(quote.previousClose)),
        ('Day range', range(quote.dayLow, quote.dayHigh)),
        ('52W range', range(quote.yearLow, quote.yearHigh)),
        ('Volume', formatMarketCompact(quote.volume)),
        if (quote.marketCap != null) ('Market cap', formatMarketCompact(quote.marketCap, currency: currency)),
      ]);
    }
    return stats;
  }

  Widget _buildStats(MarketQuote? quote, MarketSeries? series, double width, {required int maxRows}) {
    final List<(String, String)> stats = _statsFor(quote, series);
    if (stats.isEmpty) return const SizedBox.shrink();
    final int columns = width >= 460 ? 4 : (width >= 320 ? 3 : 2);
    final List<(String, String)> shown = stats.take(columns * maxRows).toList(growable: false);
    const double gap = 6;
    final double cellWidth = (width - 30 - gap * (columns - 1)) / columns;
    return Wrap(spacing: gap, runSpacing: gap, children: <Widget>[
      for (final (String label, String value) in shown)
        Container(
          width: cellWidth,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: _ink.withValues(alpha: 0.025),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: _line),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text(label.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _style(9, color: _muted, weight: FontWeight.w600).copyWith(letterSpacing: 0.7)),
            const SizedBox(height: 2),
            Text(value,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(11.5, weight: FontWeight.w600, tabular: true)),
          ]),
        ),
    ]);
  }

  // ── Footer and shared pieces ──────────────────────────────────────────────

  Widget _buildHints(double width) {
    final MarketAsset? asset = _selectedAsset;
    final bool watched = asset != null && _watch.contains(asset.id);
    final List<(String, String)> hints = <(String, String)>[
      ('↑↓', 'Select'),
      if (asset != null)
        ('Enter', _narrow && !_detailOpen ? 'Details' : (watched ? 'Open on ${_source.webName}' : 'Add to watchlist')),
      if (asset != null) ('Ctrl+D', watched ? 'Unwatch' : 'Watch'),
      ('Ctrl+←→', 'Period'),
      if (!_searching && _list == MarketList.watchlist && _watch.watchlist.length > 1) ('Ctrl+↑↓', 'Reorder'),
      ('Esc', _searching ? 'Clear search' : 'Exit'),
    ];
    return Container(
      height: 28,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: _line))),
      child: Wrap(
        clipBehavior: Clip.hardEdge,
        spacing: 14,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          for (final (String key, String action) in hints)
            SizedBox(
              height: 27,
              child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3), border: Border.all(color: _ink.withValues(alpha: 0.2))),
                  child: Text(key, style: _style(9.5, color: _muted, weight: FontWeight.w600)),
                ),
                const SizedBox(width: 5),
                Text(action, style: _style(10, color: _muted)),
              ]),
            ),
        ],
      ),
    );
  }

  Widget _emptyState(IconData icon, String title, String help, {Widget? action}) => Center(
        child: WindowsScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            Icon(icon, size: 30, color: _accent.withValues(alpha: 0.6)),
            const SizedBox(height: 12),
            Text(title, textAlign: TextAlign.center, style: _style(14, weight: FontWeight.w600)),
            const SizedBox(height: 5),
            ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: Text(help, textAlign: TextAlign.center, style: _style(11.5, color: _muted))),
            if (action != null) ...<Widget>[const SizedBox(height: 14), action],
          ]),
        ),
      );

  // Buttons never take focus: typing and arrow keys stay with the launcher's search field.
  Widget _iconButton(IconData icon, String tooltip, VoidCallback? onPressed) => ExcludeFocus(
        child: IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(icon, size: 17),
          color: _muted,
          disabledColor: _ink.withValues(alpha: 0.2),
          padding: const EdgeInsets.all(7),
          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
          visualDensity: VisualDensity.compact,
        ),
      );

  Widget _textButton(String text, IconData icon, VoidCallback? onPressed, {bool quiet = false, String? tooltip}) {
    final Widget button = TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 15),
      label: Text(text),
      style: TextButton.styleFrom(
          foregroundColor: quiet ? _ink : _accent,
          disabledForegroundColor: _muted,
          backgroundColor: quiet ? _ink.withValues(alpha: 0.04) : _accent.withValues(alpha: 0.12),
          textStyle: _style(11, weight: FontWeight.w600),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          minimumSize: const Size(0, 30),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5))),
    );
    return ExcludeFocus(child: tooltip == null ? button : Tooltip(message: tooltip, child: button));
  }
}
