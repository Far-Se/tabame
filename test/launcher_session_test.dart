import 'package:flutter/gestures.dart' show PointerDeviceKind, kMiddleMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/pages/launcher/session/launcher_session.dart';
import 'package:tabame/pages/launcher/session/launcher_tab_strip.dart';

class _MemoryStorage implements LauncherSessionStorage {
  bool? saveSession;
  String? tabs;

  @override
  bool? readSaveSession() => saveSession;

  @override
  Future<void> writeSaveSession(bool value) async => saveSession = value;

  @override
  String? readTabs() => tabs;

  @override
  Future<void> writeTabs(String? json) async => tabs = json;
}

void main() {
  late _MemoryStorage storage;
  late LauncherSession session;

  LauncherSession newSession() => LauncherSession(storage: storage, persistDelay: Duration.zero);

  setUp(() {
    storage = _MemoryStorage();
    session = newSession();
  });

  tearDown(() => session.dispose());

  List<String> queries() => session.tabs.map((LauncherTab tab) => tab.query).toList();

  group('tabs', () {
    test('a host starts with one built tab holding the initial query', () {
      session.attachHost(initialQuery: 'notes');
      expect(queries(), <String>['notes']);
      expect(session.activeTab!.built, isTrue);
      expect(session.showsTabStrip, isFalse);
    });

    test('new tabs open after the last tab and become active', () {
      session.attachHost();
      session.activate(0);
      final LauncherTab second = session.openTab(query: 'b')!;
      session.activate(0);
      session.openTab(query: 'c');
      expect(queries(), <String>['', 'b', 'c']);
      expect(session.activeIndex, 2);
      expect(second.built, isTrue);
      expect(session.showsTabStrip, isTrue);
    });

    test('opening stops at the Ctrl+1…9 limit', () {
      session.attachHost();
      while (session.canOpenTab) {
        expect(session.openTab(), isNotNull);
      }
      expect(session.tabs, hasLength(LauncherSession.maxTabs));
      expect(session.openTab(), isNull);
    });

    test('closing the active tab shows its right neighbour, or the new last tab', () {
      session.attachHost(initialQuery: 'a');
      session.openTab(query: 'b');
      session.openTab(query: 'c');
      session.activate(1);

      final LauncherTab b = session.activeTab!;
      session.closeTab(b);
      expect(b.isClosing, isTrue);
      expect(queries(), <String>['a', 'c']);
      expect(session.activeTab!.query, 'c');

      session.closeTab(session.activeTab!);
      expect(session.activeTab!.query, 'a');
    });

    test('closing a tab before the active one keeps the same tab active', () {
      session.attachHost(initialQuery: 'a');
      session.openTab(query: 'b');
      session.openTab(query: 'c');
      session.closeTab(session.tabs.first);
      expect(session.activeTab!.query, 'c');
      expect(session.activeIndex, 1);
    });

    test('closing the only tab replaces it with a fresh one', () {
      session.attachHost(initialQuery: 'cli npm');
      final LauncherTab only = session.activeTab!;
      session.closeTab(only);
      expect(session.tabs, hasLength(1));
      expect(identical(session.activeTab, only), isFalse);
      expect(session.activeTab!.query, '');
      expect(session.activeTab!.built, isTrue);
    });

    test('tabs built while the launcher is shown are marked to set the window width', () {
      session.toggleSaveSession();
      session.attachHost(initialQuery: '!wide');
      final LauncherTab first = session.activeTab!;
      // The QuickMenu sizes the window for the tab that opens with it.
      expect(first.builtWhileShown, isFalse);

      final LauncherTab second = session.openTab(query: 'b')!;
      expect(second.builtWhileShown, isTrue);

      // Coming back to a tab that was already built changes nothing.
      session.activateTab(first);
      expect(first.builtWhileShown, isFalse);

      // The tab replacing the last one closed starts in a window sized for it.
      session.closeTab(second);
      session.closeTab(first);
      expect(session.activeTab!.builtWhileShown, isTrue);

      // A new host builds its first tab with the window.
      session.detachHost();
      session.attachHost();
      expect(session.activeTab!.builtWhileShown, isFalse);
    });

    test('Ctrl+Tab cycling wraps both ways', () {
      session.attachHost(initialQuery: 'a');
      session.openTab(query: 'b');
      session.openTab(query: 'c');
      session.cycle(1);
      expect(session.activeIndex, 0);
      session.cycle(-1);
      expect(session.activeIndex, 2);
    });

    test('query updates notify only when the title changes', () {
      session.attachHost();
      final LauncherTab tab = session.activeTab!;
      int notifications = 0;
      session.addListener(() => notifications++);

      session.updateQuery(tab, 'chrome');
      session.updateQuery(tab, 'chrome ');
      session.updateQuery(tab, 'chrome');
      expect(tab.query, 'chrome');
      expect(notifications, 1);
    });

    test('titles name the query on one line', () {
      expect(LauncherSession.titleFor(''), LauncherSession.emptyTitle);
      expect(LauncherSession.titleFor('   '), LauncherSession.emptyTitle);
      expect(LauncherSession.titleFor('  cli   npm\trun  '), 'cli npm run');
    });
  });

  group('saved session', () {
    test('unsaved tabs are dropped when the launcher closes', () {
      session.attachHost(initialQuery: 'a');
      session.openTab(query: 'b');
      expect(session.keepsLauncherAlive, isFalse);
      session.detachHost();
      expect(session.tabs, isEmpty);

      session.attachHost();
      expect(queries(), <String>['']);
    });

    test('saving keeps the launcher alive and writes the tabs', () async {
      session.attachHost(initialQuery: 'a');
      session.openTab(query: '!gpt hello');
      expect(session.toggleSaveSession(), isTrue);
      expect(storage.saveSession, isTrue);
      expect(session.keepsLauncherAlive, isTrue);
      expect(session.showsTabStrip, isTrue);

      session.updateQuery(session.activeTab!, '!gpt hello there');
      await Future<void>.delayed(Duration.zero);
      final ({List<String> queries, int active}) saved = LauncherSession.decodeTabs(storage.tabs)!;
      expect(saved.queries, <String>['a', '!gpt hello there']);
      expect(saved.active, 1);
    });

    test('a saved session survives a restart and rebuilds tabs lazily', () {
      storage.saveSession = true;
      storage.tabs = LauncherSession.encodeTabs(<String>['a', 'cli npm', 'b'], 1);

      session.attachHost();
      expect(queries(), <String>['a', 'cli npm', 'b']);
      expect(session.activeIndex, 1);
      expect(session.tabs.map((LauncherTab tab) => tab.built), <bool>[false, true, false]);
      expect(session.tabs[1].builtWhileShown, isFalse);

      session.activate(2);
      expect(session.tabs[2].built, isTrue);
      expect(session.tabs[2].builtWhileShown, isTrue);
    });

    test('tabs stay in memory if the host goes away while saving', () {
      session.toggleSaveSession();
      session.attachHost(initialQuery: 'a');
      session.openTab(query: 'b');
      session.detachHost();
      expect(queries(), <String>['a', 'b']);

      // The next host rebuilds them from their queries, active tab first.
      session.attachHost();
      expect(session.tabs.map((LauncherTab tab) => tab.built), <bool>[false, true]);
    });

    test('turning saving off forgets the stored tabs', () {
      session.attachHost(initialQuery: 'a');
      session.toggleSaveSession();
      expect(storage.tabs, isNotNull);
      expect(session.toggleSaveSession(), isFalse);
      expect(storage.saveSession, isFalse);
      expect(storage.tabs, isNull);
      expect(session.keepsLauncherAlive, isFalse);
    });

    test('a standalone window never saves or restores', () {
      storage.saveSession = true;
      storage.tabs = LauncherSession.encodeTabs(<String>['a', 'b'], 0);
      session.attachHost(initialQuery: 'standalone', canSave: false);
      expect(queries(), <String>['standalone']);
      expect(session.keepsLauncherAlive, isFalse);
      expect(session.showsTabStrip, isFalse);
    });

    test('broken stored tabs are ignored', () {
      expect(LauncherSession.decodeTabs(null), isNull);
      expect(LauncherSession.decodeTabs('not json'), isNull);
      expect(LauncherSession.decodeTabs('{"tabs": []}'), isNull);
      final ({List<String> queries, int active}) mixed =
          LauncherSession.decodeTabs('{"tabs": ["a", 3, "b"], "active": "x"}')!;
      expect(mixed.queries, <String>['a', 'b']);
      expect(mixed.active, 0);
    });
  });

  group('hand-off', () {
    test('only the first input after the launcher reopens is a hand-off', () {
      session.attachHost();
      expect(session.takeHandoff(), isTrue);
      expect(session.takeHandoff(), isFalse);

      session.markHandoffPending();
      session.clearHandoff();
      expect(session.takeHandoff(), isFalse);
    });

    test('changing tabs ends a pending hand-off', () {
      session.attachHost(initialQuery: 'a');
      session.openTab(query: 'b');
      session.markHandoffPending();
      session.activate(0);
      expect(session.takeHandoff(), isFalse);
    });

    test('a hand-off tab carries its quick action once', () {
      session.attachHost(initialQuery: 'a');
      final LauncherTab tab = session.openTab(query: '/timer', pendingQuickAction: 'timer')!;
      expect(tab.takePendingQuickAction(), 'timer');
      expect(tab.takePendingQuickAction(), '');
    });
  });

  group('tab strip', () {
    Future<void> pumpStrip(
      WidgetTester tester, {
      ValueChanged<LauncherTab>? onSelect,
      ValueChanged<LauncherTab>? onClose,
      VoidCallback? onNewTab,
      VoidCallback? onToggleSession,
    }) {
      return tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 720,
            child: LauncherTabStrip(
              session: session,
              accent: Colors.teal,
              onSurface: Colors.white,
              onSelect: onSelect ?? (_) {},
              onClose: onClose ?? (_) {},
              onNewTab: onNewTab ?? () {},
              onToggleSession: onToggleSession ?? () {},
            ),
          ),
        ),
      ));
    }

    testWidgets('shows numbered tabs named after their queries', (WidgetTester tester) async {
      session.attachHost(initialQuery: 'cli npm run dev');
      session.openTab();
      await pumpStrip(tester);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('cli npm run dev'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text(LauncherSession.emptyTitle), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
    });

    testWidgets('clicking selects, middle-click and × close, + opens', (WidgetTester tester) async {
      session.attachHost(initialQuery: 'a');
      session.openTab(query: 'b');
      final List<String> selected = <String>[];
      final List<String> closed = <String>[];
      int opened = 0;
      await pumpStrip(
        tester,
        onSelect: (LauncherTab tab) => selected.add(tab.query),
        onClose: (LauncherTab tab) => closed.add(tab.query),
        onNewTab: () => opened++,
      );

      await tester.tap(find.text('a'));
      expect(selected, <String>['a']);

      await tester.tap(find.text('b'), buttons: kMiddleMouseButton, kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(closed, <String>['b']);

      // The active tab ("b") always shows its close button.
      await tester.tap(find.byIcon(Icons.close_rounded).last);
      expect(closed, <String>['b', 'b']);

      await tester.tap(find.byIcon(Icons.add_rounded));
      expect(opened, 1);
    });

    testWidgets('the session chip reflects the saved state', (WidgetTester tester) async {
      session.attachHost(initialQuery: 'a');
      session.toggleSaveSession();
      int toggles = 0;
      await pumpStrip(tester, onToggleSession: () => toggles++);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.byIcon(Icons.bookmark_added_rounded), findsOneWidget);
      await tester.tap(find.text('Saved'));
      expect(toggles, 1);
    });

    testWidgets('many tabs shrink instead of overflowing', (WidgetTester tester) async {
      session.attachHost(initialQuery: 'a long query that names the first tab');
      while (session.canOpenTab) {
        session.openTab(query: 'another fairly long tab title');
      }
      await pumpStrip(tester);
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.add_rounded), findsOneWidget);
    });
  });
}
