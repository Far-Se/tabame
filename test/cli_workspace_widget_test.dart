import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/models/cli_book_store.dart';
import 'package:tabame/models/classes/saved_maps.dart';
import 'package:tabame/pages/launcher/cli/launcher_cli_workspace.dart';
import 'package:tabame/pages/launcher/core/launcher_query.dart';
import 'package:tabame/services/cli_sessions/cli_session_service.dart';

void main() {
  late Directory siteA;
  late Directory siteB;

  setUpAll(() {
    siteA = Directory.systemTemp.createTempSync('tabame-site-a');
    siteB = Directory.systemTemp.createTempSync('tabame-site-b');
  });

  tearDownAll(() {
    siteA.deleteSync(recursive: true);
    siteB.deleteSync(recursive: true);
  });

  void useBook() {
    CliBookStore.debugUseStorage(MemoryCliBookStorage(<String, String>{
      CliBookStore.bookKey: jsonEncode(<Object>[
        <String, Object>{
          'name': 'Web',
          'items': <Object>[
            <String, Object>{
              'key': 'Dev server',
              'value': 'bun run dev',
              'recentFolders': <String>[siteA.path, siteB.path],
            },
            <String, Object>{'key': 'Checkout', 'value': r'git checkout ${branch}'},
          ],
        },
        <String, Object>{
          'name': 'Database',
          'items': <Object>[
            <String, String>{'key': 'MySQL', 'value': 'mysqld --console'},
          ],
        },
      ]),
    }));
  }

  Future<GlobalKey<LauncherCliWorkspaceState>> pumpWorkspace(
    WidgetTester tester, {
    Size size = const Size(760, 520),
    String query = '',
    ValueChanged<String>? onQueryChanged,
  }) async {
    final GlobalKey<LauncherCliWorkspaceState> key = GlobalKey<LauncherCliWorkspaceState>();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: LauncherCliWorkspace(
          key: key,
          query: query,
          store: CliBookStore.instance,
          onQueryChanged: onQueryChanged ?? (_) {},
          onSearchRequested: () {},
          onExit: () {},
        ),
      ),
    ));
    await tester.pump();
    return key;
  }

  KeyDownEvent keyDown(LogicalKeyboardKey key) =>
      KeyDownEvent(physicalKey: PhysicalKeyboardKey.keyA, logicalKey: key, timeStamp: Duration.zero);

  Future<void> withControl(WidgetTester tester, void Function() press) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    press();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  test('the cli prefix opens the workspace', () {
    expect(LauncherQuery.parse('cli bun').mode, LauncherSearchMode.cliBook);
    expect(LauncherQuery.parse('CLI   bun run dev').normalized, 'bun run dev');
    expect(LauncherQuery.parse('cli ').normalized, '');
    expect(LauncherQuery.isWorkspace(LauncherSearchMode.cliBook), isTrue);
    expect(LauncherQuery.parse('client').mode, LauncherSearchMode.mixed);
  });

  for (final Size size in <Size>[const Size(760, 520), const Size(1100, 700), const Size(480, 420)]) {
    testWidgets('lays out without overflow at ${size.width.toInt()}x${size.height.toInt()}', (WidgetTester tester) async {
      useBook();
      await pumpWorkspace(tester, size: size);
      expect(find.text('Dev server'), findsWidgets);
      expect(find.text('MYSQL'), findsNothing);
      expect(find.text('DATABASE'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('picks a folder with Ctrl+number and forgets one', (WidgetTester tester) async {
    useBook();
    final GlobalKey<LauncherCliWorkspaceState> key = await pumpWorkspace(tester);
    expect(key.currentState!.debugSelectedKind, 'command');
    expect(key.currentState!.debugSelectedFolder, siteA.path);

    await withControl(tester, () => key.currentState!.handleSearchKey(keyDown(LogicalKeyboardKey.digit2)));
    expect(key.currentState!.debugSelectedFolder, siteB.path);

    await tester.tap(find.byTooltip('Forget this folder').first);
    await tester.pump();
    final CliBookItem item = CliBookStore.instance.find('Dev server', 'bun run dev')!;
    expect(item.recentFolders, <String>[siteB.path]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('asks for placeholder values before running', (WidgetTester tester) async {
    useBook();
    final GlobalKey<LauncherCliWorkspaceState> key = await pumpWorkspace(tester);
    key.currentState!.handleSearchKey(keyDown(LogicalKeyboardKey.arrowDown));
    await tester.pump();
    expect(find.text('Checkout'), findsWidgets);
    key.currentState!.handleSearchKey(keyDown(LogicalKeyboardKey.enter));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Fill in “branch” first'), findsOneWidget);
    expect(CliSessionService.instance.sessions, isEmpty);
  });

  testWidgets('offers a typed command and saves it from the editor', (WidgetTester tester) async {
    useBook();
    final GlobalKey<LauncherCliWorkspaceState> key = await pumpWorkspace(tester, query: 'docker compose up');
    expect(key.currentState!.debugSelectedKind, 'adHoc');
    expect(find.text('docker compose up'), findsWidgets);

    await withControl(tester, () => key.currentState!.handleSearchKey(keyDown(LogicalKeyboardKey.keyN)));
    await tester.pump();
    expect(find.text('New command'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Compose');
    await withControl(tester, () => key.currentState!.handleSearchKey(keyDown(LogicalKeyboardKey.keyS)));
    final CliBookItem? saved = CliBookStore.instance.find('Compose', 'docker compose up');
    expect(saved, isNotNull);
    expect(CliBookStore.instance.categoryOf(saved!)!.name, 'Web');
    expect(tester.takeException(), isNull);
  });

  testWidgets('runs a typed command inside Tabame and shows its output', (WidgetTester tester) async {
    useBook();
    final GlobalKey<LauncherCliWorkspaceState> key =
        await pumpWorkspace(tester, query: 'Write-Output tabame-console-check');
    // The process and its streams need the real event loop.
    final CliSession? session = await tester.runAsync(() async {
      key.currentState!.handleSearchKey(keyDown(LogicalKeyboardKey.enter));
      final CliSession started = CliSessionService.instance.sessions.last;
      final Stopwatch watch = Stopwatch()..start();
      while (started.isActive && watch.elapsed < const Duration(seconds: 20)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      return started;
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(key.currentState!.debugSelectedKind, 'session');
    expect(session!.exitCode, 0);
    expect(find.text('tabame-console-check'), findsOneWidget);
    expect(find.text('Exited 0'), findsWidgets);
    CliSessionService.instance.close(session);
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !Platform.isWindows);
}
