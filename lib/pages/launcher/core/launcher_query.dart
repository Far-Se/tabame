enum LauncherSearchMode {
  mixed,
  actionsOnly,
  pluginsOnly,
  filesOnly,
  windowsOnly,
  browserTabsOnly,
  browserMediaOnly,
  bookmarksOnly,
  bookmarkOnly,
  cliBook,
  appsOnly,
  authenticatorOnly,
  desktopOnly,
  notionOnly,
  obsidianOnly,
  recentOnly,
  steamOnly,
  terminalOnly,
  workspacesOnly,
  timerCommand,
  functionCommand,
  hotkeysOnly,
  mediaCommand,
  spotifyCommand,
  musicPlayer,
  themeSettings,
  cryptoMarket,
  stockMarket,
  wizardly,
}

class LauncherQuery {
  const LauncherQuery({
    required this.raw,
    required this.normalized,
    required this.mode,
  });

  final String raw;
  final String normalized;
  final LauncherSearchMode mode;

  String get lower => normalized.toLowerCase();
  bool get isEmpty => raw.isEmpty || (normalized.isEmpty && mode == LauncherSearchMode.mixed);

  static LauncherQuery parse(String query) {
    final LauncherSearchMode mode = _modeFor(query);
    return LauncherQuery(
      raw: query,
      normalized: _normalizedFor(query),
      mode: mode,
    );
  }

  static final RegExp _mediaCommandPrefixPattern = RegExp(r'^m[1-5]? ');
  static final RegExp _dollarAmountPrefixPattern = RegExp(r'^\$\s*\d');
  static final RegExp _hotkeyPrefixPattern = RegExp(r'^\*hk(?:\s|$)', caseSensitive: false);
  static final RegExp _themePrefixPattern = RegExp(r'^\$theme(?:\s|$)', caseSensitive: false);
  static final RegExp _cryptoPrefixPattern = RegExp(r'^crypto\s', caseSensitive: false);
  static final RegExp _stockPrefixPattern = RegExp(r'^stocks?\s', caseSensitive: false);
  static final RegExp _wizardlyPrefixPattern = RegExp(r'^wiz(?:ardly)?\s', caseSensitive: false);
  static final RegExp _cliPrefixPattern = RegExp(r'^cli\s', caseSensitive: false);

  /// Modes that hand the results area to a built-in workspace instead of a result list.
  static bool isWorkspace(LauncherSearchMode mode) =>
      mode == LauncherSearchMode.musicPlayer ||
      mode == LauncherSearchMode.themeSettings ||
      mode == LauncherSearchMode.cryptoMarket ||
      mode == LauncherSearchMode.stockMarket ||
      mode == LauncherSearchMode.wizardly ||
      mode == LauncherSearchMode.cliBook;

  static LauncherSearchMode _modeFor(String query) {
    if (query.startsWith('/')) return LauncherSearchMode.actionsOnly;
    if (query.startsWith('!')) return LauncherSearchMode.pluginsOnly;
    if (_themePrefixPattern.hasMatch(query)) return LauncherSearchMode.themeSettings;
    if (query.startsWith('mp ')) return LauncherSearchMode.musicPlayer;
    if (_cryptoPrefixPattern.hasMatch(query)) return LauncherSearchMode.cryptoMarket;
    if (_stockPrefixPattern.hasMatch(query)) return LauncherSearchMode.stockMarket;
    if (_wizardlyPrefixPattern.hasMatch(query)) return LauncherSearchMode.wizardly;
    if (_cliPrefixPattern.hasMatch(query)) return LauncherSearchMode.cliBook;
    if (query == 'sp' || query.startsWith('sp ')) return LauncherSearchMode.spotifyCommand;
    if (query == 'bm' || query.startsWith('bm ')) return LauncherSearchMode.browserMediaOnly;
    if (_mediaCommandPrefixPattern.hasMatch(query)) return LauncherSearchMode.mediaCommand;
    if (_hotkeyPrefixPattern.hasMatch(query)) return LauncherSearchMode.hotkeysOnly;
    if (query.startsWith(r'$') && !_dollarAmountPrefixPattern.hasMatch(query)) {
      return LauncherSearchMode.functionCommand;
    }
    if (query.startsWith('.')) return LauncherSearchMode.windowsOnly;
    if (query.startsWith(',')) return LauncherSearchMode.browserTabsOnly;
    if (query.startsWith('d ')) return LauncherSearchMode.desktopOnly;
    if (query.startsWith('timer ')) return LauncherSearchMode.timerCommand;
    if (query.startsWith('n ')) return LauncherSearchMode.notionOnly;
    if (query.startsWith('o ')) return LauncherSearchMode.obsidianOnly;
    if (query.startsWith('r ')) return LauncherSearchMode.recentOnly;
    if (query.startsWith('s ')) return LauncherSearchMode.steamOnly;
    if (query.startsWith('t ')) return LauncherSearchMode.terminalOnly;
    if (query.startsWith('ws ')) return LauncherSearchMode.workspacesOnly;
    if (query.startsWith('app ')) return LauncherSearchMode.appsOnly;
    if (query.startsWith('auth ')) return LauncherSearchMode.authenticatorOnly;
    if (query.startsWith('b ')) return LauncherSearchMode.bookmarkOnly;
    if (query.startsWith('>') || query.startsWith('?') || query.startsWith(' ')) {
      return LauncherSearchMode.filesOnly;
    }
    if (query.startsWith("'")) return LauncherSearchMode.bookmarksOnly;
    return LauncherSearchMode.mixed;
  }

  static String _normalizedFor(String query) {
    final Match? themeMatch = _themePrefixPattern.matchAsPrefix(query);
    if (themeMatch != null) return query.substring(themeMatch.end).trimLeft();
    final Match? hotkeyMatch = _hotkeyPrefixPattern.matchAsPrefix(query);
    if (hotkeyMatch != null) return query.substring(hotkeyMatch.end).trimLeft();
    if (query.startsWith('!')) return query.substring(1).trimLeft();
    if (query.startsWith('mp ')) return query.substring(3).trimLeft();
    final Match? cryptoMatch = _cryptoPrefixPattern.matchAsPrefix(query);
    if (cryptoMatch != null) return query.substring(cryptoMatch.end).trimLeft();
    final Match? stockMatch = _stockPrefixPattern.matchAsPrefix(query);
    if (stockMatch != null) return query.substring(stockMatch.end).trimLeft();
    final Match? wizardlyMatch = _wizardlyPrefixPattern.matchAsPrefix(query);
    if (wizardlyMatch != null) return query.substring(wizardlyMatch.end).trimLeft();
    final Match? cliMatch = _cliPrefixPattern.matchAsPrefix(query);
    if (cliMatch != null) return query.substring(cliMatch.end).trimLeft();
    if (query == 'sp') return '';
    if (query.startsWith('sp ')) return query.substring(3).trimLeft();
    if (query == 'bm') return '';
    if (query.startsWith('bm ')) return query.substring(3).trimLeft();
    final RegExpMatch? mediaMatch = _mediaCommandPrefixPattern.firstMatch(query);
    if (mediaMatch != null) return query.substring(mediaMatch.end).trimLeft();
    if (query.startsWith('timer ')) return query.substring(6).trimLeft();
    if (query.startsWith('d ')) return query.substring(2).trimLeft();
    if (query.startsWith('app ')) return query.substring(4).trimLeft();
    if (query.startsWith('auth ')) return query.substring(5).trimLeft();
    if (query.startsWith('n ')) return query.substring(2).trimLeft();
    if (query.startsWith('o ')) return query.substring(2).trimLeft();
    if (query.startsWith('r ')) return query.substring(2).trimLeft();
    if (query.startsWith('s ')) return query.substring(2).trimLeft();
    if (query.startsWith('t ')) return query.substring(2).trimLeft();
    if (query.startsWith('ws ')) return query.substring(3).trimLeft();
    if (query.startsWith('b ')) return query.substring(2).trimLeft();
    if (query.startsWith('/') ||
        query.startsWith('.') ||
        query.startsWith(',') ||
        (query.startsWith(r'$') && !_dollarAmountPrefixPattern.hasMatch(query)) ||
        query.startsWith('>') ||
        query.startsWith('?') ||
        query.startsWith(' ') ||
        query.startsWith("'")) {
      return query.substring(1).trimLeft();
    }
    return query;
  }
}
