import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/models/cli_book_store.dart';
import 'package:tabame/models/classes/saved_maps.dart';
import 'package:tabame/models/util/cli_command.dart';
import 'package:tabame/services/cli_sessions/cli_ansi.dart';
import 'package:tabame/services/cli_sessions/cli_output_buffer.dart';
import 'package:tabame/services/cli_sessions/cli_session_service.dart';

void main() {
  group('cli command helpers', () {
    test('finds placeholders but leaves PowerShell variables alone', () {
      expect(cliCommandVariables(r'cd ${project}; bun run ${script} ${env:USERPROFILE} ${project}'),
          <String>['project', 'script']);
      expect(resolveCliCommand(r'cd ${project}; echo ${env:HOME} ${missing}', <String, String>{'project': r'C:\Code'}),
          r'cd C:\Code; echo ${env:HOME} ');
    });

    test('normalizes and compares folders', () {
      expect(normalizeCliFolder(r' "C:/Code/app/" '), r'C:\Code\app');
      expect(normalizeCliFolder('D:'), r'D:\');
      expect(normalizeCliFolder(r'D:\'), r'D:\');
      expect(sameCliFolder(r'c:\code\APP\', r'C:\Code\app'), isTrue);
      expect(rememberCliFolder(<String>[r'C:\a', r'C:\b', r'C:\c'], r'c:\B\', limit: 3), <String>[r'c:\B', r'C:\a', r'C:\c']);
      expect(rememberCliFolder(<String>[r'C:\a', r'C:\b'], r'C:\c', limit: 2), <String>[r'C:\c', r'C:\a']);
      expect(cliFolderLabel(r'C:\Code\my-app'), 'my-app');
      expect(cliFolderLabel(r'E:\'), r'E:\');
      expect(cliFolderDetail(r'C:\Code\my-app'), r'C:\Code\my-app');
      expect(cliFolderDetail(r'E:\'), '');
      expect(cliFolderDetail(cliHomeFolder()), normalizeCliFolder(cliHomeFolder()));
    });
  });

  group('CLI Book data', () {
    test('keeps recent folders and reads the older single folder', () {
      final CliBookItem item = CliBookItem(key: 'dev', value: 'bun run dev');
      item.rememberFolder(r'C:\one');
      item.rememberFolder(r'C:\two\');
      item.rememberFolder(r'c:\ONE');
      expect(item.recentFolders, <String>[r'c:\ONE', r'C:\two']);
      expect(item.forgetFolder(r'C:\Two'), isTrue);

      final CliBookItem restored = CliBookItem.fromJson(jsonDecode(jsonEncode(item)) as Map<String, dynamic>);
      expect(restored.recentFolders, <String>[r'c:\ONE']);

      final CliBookItem legacy = CliBookItem.fromJson(<String, dynamic>{
        'key': 'build',
        'value': 'flutter build windows',
        'workingDirectory': r'E:\Projects\tabame\',
      });
      expect(legacy.recentFolders, <String>[r'E:\Projects\tabame']);
      expect(legacy.toJson().containsKey('workingDirectory'), isFalse);
    });

    test('parses categories, the older flat list and bad data', () {
      final List<CliBookCategory> flat = parseCliBook(jsonEncode(<Object>[
        <String, String>{'key': 'a', 'value': 'echo a'},
      ]));
      expect(flat.single.name, 'General');
      expect(flat.single.items.single.value, 'echo a');

      final List<CliBookCategory> categories = parseCliBook(jsonEncode(<Object>[
        <String, Object>{
          'name': 'Web',
          'items': <Object>[
            <String, Object>{
              'key': 'dev',
              'value': 'bun run dev',
              'recentFolders': <String>[r'C:\a', r'C:\b'],
            },
          ],
        },
      ]));
      expect(categories.single.items.single.recentFolders, <String>[r'C:\a', r'C:\b']);
      expect(parseCliBook('not json'), isEmpty);
      expect(parseCliBook(''), isEmpty);
    });

    test('store records folders per command and across commands', () async {
      final MemoryCliBookStorage storage = MemoryCliBookStorage(<String, String>{
        CliBookStore.bookKey: jsonEncode(<Object>[
          <String, Object>{
            'name': 'Web',
            'items': <Object>[
              <String, String>{'key': 'dev', 'value': 'bun run dev'},
            ],
          },
        ]),
      });
      CliBookStore.debugUseStorage(storage);
      final CliBookStore store = CliBookStore.instance;
      final CliBookItem item = store.find('dev', 'bun run dev')!;
      int notified = 0;
      store.addListener(() => notified++);

      await store.recordFolder(r'C:\site-a', item: item);
      await store.recordFolder(r'C:\site-b\', item: item);
      await store.recordFolder(r'C:\scratch');
      expect(item.recentFolders, <String>[r'C:\site-b', r'C:\site-a']);
      expect(store.recentFolders, <String>[r'C:\scratch', r'C:\site-b', r'C:\site-a']);
      expect(notified, 3);

      await store.forgetItemFolder(item, r'c:\SITE-B');
      await store.forgetRecentFolder(r'C:\scratch');
      expect(item.recentFolders, <String>[r'C:\site-a']);
      expect(store.recentFolders, <String>[r'C:\site-b', r'C:\site-a']);

      // Saved and read back.
      expect(parseCliBook(storage.values[CliBookStore.bookKey]!).single.items.single.recentFolders,
          <String>[r'C:\site-a']);

      // Data changed elsewhere (a settings import) is read again.
      storage.values[CliBookStore.bookKey] = jsonEncode(<Object>[
        <String, Object>{'name': 'Other', 'items': <Object>[]},
      ]);
      expect(store.categories.single.name, 'Other');
    });
  });

  group('CliAnsiParser', () {
    test('turns SGR codes into styles and drops other sequences', () {
      final CliAnsiParser parser = CliAnsiParser();
      final List<CliSpan> spans =
          parser.parse('\x1B]0;title\x07plain \x1B[1;32mok\x1B[0m \x1B[38;5;208mor\x1B[38;2;1;2;3mrgb\x1B[2K\x1B[1A');
      expect(spans.map((CliSpan span) => span.text).join(), 'plain ok orrgb');
      expect(spans[1].style.bold, isTrue);
      expect(spans[1].style.foreground, const CliColor.indexed(2));
      expect(spans[3].style.foreground, const CliColor.indexed(208));
      expect(spans[4].style.foreground, const CliColor.rgb(1, 2, 3));
    });

    test('carries style across lines and expands tabs', () {
      final CliAnsiParser parser = CliAnsiParser();
      parser.parse('\x1B[31mred starts');
      final List<CliSpan> next = parser.parse('still red\x1B[39m\tdone');
      expect(next.first.style.foreground, const CliColor.indexed(1));
      expect(next.last.text, '       done');
      expect(next.last.style.foreground, isNull);
    });
  });

  group('CliOutputBuffer', () {
    test('splits lines across chunks and redraws on a lone carriage return', () {
      final CliOutputBuffer buffer = CliOutputBuffer();
      buffer.write('first\r');
      buffer.write('\nprogress 10%\rprogress 20%\r');
      expect(buffer.lines.map((CliLine line) => line.text), <String>['first']);
      expect(buffer.pendingLines.single.text, 'progress 20%');
      buffer.write('\x1B[32mdone\r\r\nab\x08c\n');
      expect(buffer.lines.map((CliLine line) => line.text), <String>['first', 'done', 'ac']);
      expect(buffer.lines[1].spans.single.style.foreground, const CliColor.indexed(2));
    });

    test('keeps streams apart and trims old lines', () {
      final CliOutputBuffer buffer = CliOutputBuffer(maxLines: 50);
      buffer.write('out ');
      buffer.write('err line\n', kind: CliLineKind.error);
      buffer.write('line\n');
      expect(buffer.lines.map((CliLine line) => '${line.kind.name}:${line.text}'),
          <String>['error:err line', 'output:out line']);
      for (int i = 0; i < 120; i++) {
        buffer.write('n$i\n');
      }
      expect(buffer.lines.length, 50);
      expect(buffer.lines.last.text, 'n119');
      expect(buffer.droppedLines, 72);
      buffer.addLine('note', CliLineKind.system);
      expect(buffer.plainText.trim().split('\n').last, 'note');
    });
  });

  group('CliSessionService', () {
    final CliSessionService service = CliSessionService.instance;

    Future<void> waitFor(CliSession session, bool Function() done) async {
      final Stopwatch watch = Stopwatch()..start();
      while (!done()) {
        if (watch.elapsed > const Duration(seconds: 30)) fail('Timed out: ${session.output.plainText}');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    tearDown(() {
      for (final CliSession session in service.sessions) {
        service.close(session);
      }
    });

    test('runs a command in a folder and reports its output and exit code', () async {
      final Directory folder = Directory.systemTemp.createTempSync('tabame cli ');
      addTearDown(() => folder.deleteSync(recursive: true));
      final CliSession session =
          service.run(r'Write-Output "héllo ✓ $(Split-Path -Leaf (Get-Location).Path)"; cmd /c "exit 3"',
              folder: folder.path);
      await waitFor(session, () => session.status == CliSessionStatus.exited);
      expect(session.exitCode, 3);
      expect(session.output.plainText, contains('héllo ✓ ${folder.path.split(r'\').last}'));
      expect(service.activeCount.value, 0);

      // The same command in the same folder reuses the session.
      expect(service.run(session.command, folder: '${folder.path}\\'), same(session));
      await waitFor(session, () => session.status == CliSessionStatus.exited && session.runs == 2);
    }, skip: !Platform.isWindows);

    test('reports PowerShell errors as a failure', () async {
      final CliSession session = service.run('nonexistent-command-for-tabame-tests');
      await waitFor(session, () => !session.isActive);
      expect(session.exitCode, 1);
      expect(session.output.lines.any((CliLine line) => line.kind == CliLineKind.error), isTrue);
    }, skip: !Platform.isWindows);

    test('stops a long-running command and everything it started', () async {
      final CliSession session = service.run('ping -n 60 127.0.0.1');
      await waitFor(session, () => session.output.plainText.contains('127.0.0.1'));
      expect(session.status, CliSessionStatus.running);
      service.stop(session);
      await waitFor(session, () => session.status == CliSessionStatus.exited);
      expect(session.stopRequested, isTrue);
      expect(session.statusLabel, 'Stopped');
      expect(session.elapsed, lessThan(const Duration(seconds: 20)));
    }, skip: !Platform.isWindows);

    test('sends input to the running command', () async {
      final CliSession session = service.run(r'$line = [Console]::In.ReadLine(); Write-Output "got: $line"');
      await waitFor(session, () => session.status == CliSessionStatus.running);
      expect(service.sendInput(session, 'ünï ✓'), isTrue);
      await waitFor(session, () => session.status == CliSessionStatus.exited);
      expect(session.output.plainText, contains('got: ünï ✓'));
    }, skip: !Platform.isWindows);

    test('fails clearly when the folder is gone', () async {
      final CliSession session = service.run('Write-Output hi', folder: r'C:\definitely\not\a\folder\tabame');
      await waitFor(session, () => session.status == CliSessionStatus.failed);
      expect(session.failure, contains('Folder not found'));
    });
  });
}
