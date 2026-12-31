import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/models/classes/app_items.dart';
import 'package:tabame/models/classes/saved_maps.dart';
import 'package:tabame/pages/launcher/core/launcher_path_input.dart';
import 'package:tabame/pages/launcher/core/launcher_query.dart';
import 'package:tabame/pages/launcher/core/launcher_result.dart';
import 'package:tabame/pages/launcher/result/result_item_bookmark.dart';
import 'package:tabame/widgets/itzy/quickmenu/button_notion.dart';
import 'package:tabame/widgets/itzy/quickmenu/button_quickactions.dart';

void main() {
  group('LauncherQuery', () {
    test('parses launcher prefixes and normalized query text', () {
      final Map<String, (LauncherSearchMode, String)> cases = <String, (LauncherSearchMode, String)>{
        '/reload': (LauncherSearchMode.actionsOnly, 'reload'),
        '.chrome': (LauncherSearchMode.windowsOnly, 'chrome'),
        ',gmail': (LauncherSearchMode.browserTabsOnly, 'gmail'),
        '> main.dart': (LauncherSearchMode.filesOnly, 'main.dart'),
        '? notes': (LauncherSearchMode.filesOnly, 'notes'),
        ' notes': (LauncherSearchMode.filesOnly, 'notes'),
        'd desktop': (LauncherSearchMode.desktopOnly, 'desktop'),
        "' docs": (LauncherSearchMode.bookmarksOnly, 'docs'),
        'b docs': (LauncherSearchMode.bookmarkOnly, 'docs'),
        'cli build': (LauncherSearchMode.cliBook, 'build'),
        'CLI bun run dev': (LauncherSearchMode.cliBook, 'bun run dev'),
        'cli ': (LauncherSearchMode.cliBook, ''),
        'client': (LauncherSearchMode.mixed, 'client'),
        'app figma': (LauncherSearchMode.appsOnly, 'figma'),
        'n roadmap': (LauncherSearchMode.notionOnly, 'roadmap'),
        'r report': (LauncherSearchMode.recentOnly, 'report'),
        r'$timer 1 stretch': (LauncherSearchMode.functionCommand, 'timer 1 stretch'),
        'timer 1 stretch': (LauncherSearchMode.timerCommand, '1 stretch'),
        'crypto btc 1y': (LauncherSearchMode.cryptoMarket, 'btc 1y'),
        'crypto ': (LauncherSearchMode.cryptoMarket, ''),
        'stock AAPL': (LauncherSearchMode.stockMarket, 'AAPL'),
        'stocks nvda': (LauncherSearchMode.stockMarket, 'nvda'),
        'wiz hosts ': (LauncherSearchMode.wizardly, 'hosts '),
        'wiz ': (LauncherSearchMode.wizardly, ''),
        'Wizardly find foo': (LauncherSearchMode.wizardly, 'find foo'),
        'wizard': (LauncherSearchMode.mixed, 'wizard'),
        'cryptomator': (LauncherSearchMode.mixed, 'cryptomator'),
        'stockfish': (LauncherSearchMode.mixed, 'stockfish'),
        'plain': (LauncherSearchMode.mixed, 'plain'),
      };

      for (final MapEntry<String, (LauncherSearchMode, String)> entry in cases.entries) {
        final LauncherQuery query = LauncherQuery.parse(entry.key);
        expect(query.mode, entry.value.$1, reason: entry.key);
        expect(query.normalized, entry.value.$2, reason: entry.key);
      }
    });

    test('treats empty mixed query as empty launcher input', () {
      expect(LauncherQuery.parse('').isEmpty, isTrue);
      expect(LauncherQuery.parse('   ').isEmpty, isFalse);
      expect(LauncherQuery.parse('/').isEmpty, isFalse);
    });
  });

  group('LauncherSearchResultItem ids', () {
    test('builds stable ids for file-family results', () {
      expect(LauncherSearchResultItem.file(File(r'C:\Temp\note.txt')).id, r'file:C:\Temp\note.txt');

      const LauncherAppResult app = LauncherAppResult(
        name: 'Calculator',
        launchTarget: r'shell:AppsFolder\calculator',
        appUserModelId: 'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App',
        parsingName: '',
        subtitle: 'Calculator',
        stableIdentity: 'calculator||',
      );
      expect(
        const LauncherSearchResultItem.app(app).id,
        'app:Microsoft.WindowsCalculator_8wekyb3d8bbwe!App',
      );
    });

    test('builds stable ids for action and utility results', () {
      final QuickActionMenuEntry action = QuickActionMenuEntry(
        id: 'custom-action',
        title: 'Custom',
        searchTerms: const <String>['custom'],
        builder: (_) => const SizedBox.shrink(),
      );
      expect(LauncherSearchResultItem.quickAction(action).id, 'quick:custom-action');

      const LauncherShortcut shortcut = LauncherShortcut(
        label: '/',
        caption: 'Quick Action',
        prefix: '/',
        icon: IconData(0xe145, fontFamily: 'MaterialIcons'),
      );
      expect(const LauncherSearchResultItem.shortcut(shortcut).id, 'shortcut:/');

      const LauncherInfoResult info = LauncherInfoResult(
        id: 'help',
        title: 'Help',
        subtitle: 'Useful hint',
        icon: IconData(0xe88e, fontFamily: 'MaterialIcons'),
      );
      expect(const LauncherSearchResultItem.info(info).id, 'info:help');
    });

    test('builds stable ids for bookmark-family results', () {
      final BookmarkSearchResult bookmark = BookmarkSearchResult.bookmark(
        BookmarkInfo(emoji: '', title: 'Docs', stringToExecute: 'https://example.com'),
      );
      expect(LauncherSearchResultItem.bookmark(bookmark).id, 'bookmark:bm:Docs');

      final BookmarkSearchResult cli = BookmarkSearchResult.cli(
        CliBookItem(key: 'build', value: 'flutter build windows'),
      );
      expect(LauncherSearchResultItem.bookmark(cli).id, 'bookmark:cli:build');

      final BookmarkSearchResult app = BookmarkSearchResult.app(
        AppItem(name: 'Figma', path: r'C:\Apps\Figma.exe'),
      );
      expect(LauncherSearchResultItem.bookmark(app).id, r'bookmark:app:C:\Apps\Figma.exe');

      final NotionResult notion = NotionResult(
        id: 'notion-page',
        title: 'Roadmap',
        url: 'https://notion.so/page',
        objectType: 'page',
      );
      expect(LauncherSearchResultItem.notion(notion).id, 'notion:notion-page');
    });
  });

  group('LauncherPathInput', () {
    const Map<String, String> env = <String, String>{'USERPROFILE': r'C:\Users\me'};
    String? parse(String query) => LauncherPathInput.tryParse(query, environment: env);

    test('normalizes pasted Explorer paths', () {
      final Map<String, String> cases = <String, String>{
        r'C:\Users\me\file.txt': r'C:\Users\me\file.txt',
        r'"C:\Users\me\file.txt"': r'C:\Users\me\file.txt',
        r'  C:\Users\me\  ': r'C:\Users\me',
        r'C:\\Users\\me\\file.txt': r'C:\Users\me\file.txt',
        'C:/Users/me/file.txt': r'C:\Users\me\file.txt',
        r'c:\\Users//me': r'C:\Users\me',
        'C:': r'C:\',
        r'C:\': r'C:\',
        r'\\server\share\dir\': r'\\server\share\dir',
        r'\\\\server\\share\\dir': r'\\server\share\dir',
        'file:///C:/Users/me/My%20Doc.txt': r'C:\Users\me\My Doc.txt',
        r'%userprofile%\Desktop': r'C:\Users\me\Desktop',
      };
      cases.forEach((String input, String expected) {
        expect(parse(input), expected, reason: input);
      });
    });

    test('ignores ordinary search text', () {
      for (final String input in <String>[
        'chrome',
        'C',
        'c: drive',
        'notes/todo',
        r'\\server',
        r'C:\a|b',
        r'C:\a' '\n' r'D:\b',
        'https://example.com/a',
        r'%NOPE%\x',
      ]) {
        expect(parse(input), isNull, reason: input);
      }
    });

    test('splits a trailing ~filter off the path', () {
      final Map<String, List<String?>> cases = <String, List<String?>>{
        r'E:\Projects\ ~ISSUES': <String?>[r'E:\Projects', 'ISSUES'],
        r'"E:\My Docs" ~my notes': <String?>[r'E:\My Docs', 'my notes'],
        r'E:\Projects ~': <String?>[r'E:\Projects', null],
        r'E:\Projects': <String?>[r'E:\Projects', null],
        r'C:\PROGRA~1': <String?>[r'C:\PROGRA~1', null],
        r'C:\docs\~$draft.docx': <String?>[r'C:\docs\~$draft.docx', null],
        r'%userprofile% ~todo': <String?>[r'C:\Users\me', 'todo'],
      };
      cases.forEach((String input, List<String?> expected) {
        final LauncherPathQuery? parsed = LauncherPathInput.tryParseQuery(input, environment: env);
        expect(parsed?.path, expected[0], reason: input);
        expect(parsed?.filter, expected[1], reason: input);
      });
      expect(LauncherPathInput.tryParseQuery('chrome ~x', environment: env), isNull);
    });
  });
}
