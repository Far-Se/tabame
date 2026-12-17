import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tabame/models/wizardly/folder_sizes.dart';
import 'package:tabame/models/wizardly/hosts_file.dart';
import 'package:tabame/models/wizardly/image_processing.dart';
import 'package:tabame/models/wizardly/rename_rules.dart';
import 'package:tabame/models/wizardly/repo_download.dart';
import 'package:tabame/models/wizardly/text_search.dart';
import 'package:tabame/pages/launcher/wizardly/wizardly_tools.dart';

void main() {
  group('parseWizardlyQuery', () {
    test('a keyword followed by a space opens its tool', () {
      expect(parseWizardlyQuery('hosts ').tool, WizardlyTool.hostsEditor);
      expect(parseWizardlyQuery('find todo|fixme').tool, WizardlyTool.findText);
      expect(parseWizardlyQuery('find todo|fixme').rest, 'todo|fixme');
      expect(parseWizardlyQuery('du C:\\Users').tool, WizardlyTool.folderSize);
      expect(parseWizardlyQuery('du C:\\Users').rest, 'C:\\Users');
      expect(parseWizardlyQuery('SPLIT ').tool, WizardlyTool.imageTools);
    });

    test('a bare or unknown word searches the hub', () {
      expect(parseWizardlyQuery('').tool, isNull);
      expect(parseWizardlyQuery('rename').tool, isNull);
      expect(parseWizardlyQuery('rename').rest, 'rename');
      expect(parseWizardlyQuery('re').tool, isNull);
      expect(parseWizardlyQuery('nothing here').tool, isNull);
      expect(parseWizardlyQuery('nothing here').rest, 'nothing here');
    });

    test('every tool has a unique keyword and aliases', () {
      final List<String> words = <String>[
        for (final WizardlyTool tool in WizardlyTool.values) ...<String>[tool.keyword, ...tool.aliases],
      ];
      expect(words.toSet().length, words.length);
    });
  });

  group('HostsEntry', () {
    test('parses enabled, disabled and commented entries', () {
      final HostsEntry enabled = HostsEntry.parse('127.0.0.1  example.com www.example.com  # local')!;
      expect(enabled.enabled, isTrue);
      expect(enabled.address, '127.0.0.1');
      expect(enabled.hosts, 'example.com www.example.com');
      expect(enabled.comment, 'local');

      final HostsEntry disabled = HostsEntry.parse('#   ::1 localhost')!;
      expect(disabled.enabled, isFalse);
      expect(disabled.address, '::1');
      expect(disabled.hosts, 'localhost');
    });

    test('ignores prose comments and blank lines', () {
      expect(HostsEntry.parse(''), isNull);
      expect(HostsEntry.parse('# Copyright (c) 1993-2009 Microsoft Corp.'), isNull);
      expect(HostsEntry.parse('# This is a sample HOSTS file used by Microsoft TCP/IP for Windows.'), isNull);
    });

    test('round-trips through toLine', () {
      final HostsEntry entry = HostsEntry(enabled: false, address: '0.0.0.0', hosts: 'ads.test', comment: 'block');
      expect(entry.toLine(), '# 0.0.0.0\tads.test\t# block');
      final HostsEntry parsed = HostsEntry.parse(entry.toLine())!;
      expect(parsed.enabled, isFalse);
      expect(parsed.address, '0.0.0.0');
      expect(parsed.hosts, 'ads.test');
      expect(parsed.comment, 'block');
    });

    test('validates addresses and host names', () {
      expect(HostsEntry.isValidAddress('10.0.0.1'), isTrue);
      expect(HostsEntry.isValidAddress('fe80::1%12'), isTrue);
      expect(HostsEntry.isValidAddress('example.com'), isFalse);
      expect(HostsEntry.isValidHosts('a.test b.test'), isTrue);
      expect(HostsEntry.isValidHosts('bad/host'), isFalse);
      expect(HostsEntry.isValidHosts('  '), isFalse);
    });
  });

  group('rename rules', () {
    final String sep = Platform.pathSeparator;

    test('replaces with group references, highest group first', () {
      final RenameRule rule = RenameRule(search: r'(\d+)-(\w+)', replace: r'$2_$1');
      expect(applyRenameRules('12-photo.jpg', <RenameRule>[rule]).name, 'photo_12.jpg');

      final RenameRule many = RenameRule(
        search: r'(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)',
        replace: r'$10$1',
      );
      expect(applyRenameRules('abcdefghij', <RenameRule>[many]).name, 'ja');
    });

    test('list mode maps the captured group, not only the first one', () {
      final RenameRule rule = RenameRule(
        search: r'^(\d{4})-(\d{2})',
        listReplace: true,
        replaceList: <List<String>>[
          <String>['03', 'March'],
        ],
      );
      expect(applyRenameRules('2024-03 report.pdf', <RenameRule>[rule]).name, '2024-March report.pdf');
    });

    test('reports invalid patterns without throwing', () {
      final RenameOutcome outcome = applyRenameRules('a.txt', <RenameRule>[RenameRule(search: '(')]);
      expect(outcome.name, 'a.txt');
      expect(outcome.invalidRules, <int>{0});
    });

    test('plans unique names per folder', () {
      final RenamePlan plan = planRenames(
        <String>['C:${sep}x${sep}a1.txt', 'C:${sep}x${sep}a2.txt', 'C:${sep}x${sep}b.txt', 'C:${sep}y${sep}a3.txt'],
        <RenameRule>[RenameRule(search: r'a\d', replace: 'b')],
      );
      final List<String> names = plan.previews.map((RenamePreview preview) => preview.newName).toList();
      expect(names[3], 'b.txt', reason: 'a different folder has no collision');
      expect(names.sublist(0, 3).toSet().length, 3, reason: 'names in one folder must not collide');
      expect(names[2], 'b.txt', reason: 'an unchanged file keeps its name');
      expect(plan.changedCount, 3);
    });

    test('excluded files are not selected', () {
      final String path = 'C:${sep}x${sep}a.txt';
      final RenamePlan plan = planRenames(
        <String>[path],
        <RenameRule>[RenameRule(search: 'a', replace: 'b')],
        excluded: <String>{path},
      );
      expect(plan.previews.single.isSelected, isFalse);
      expect(plan.selectedCount, 0);
    });
  });

  group('text search', () {
    test('finds line, column and context', () {
      const String content = 'one\ntwo needle\nthree\nneedle four';
      final RegExp regex = const TextSearchOptions(pattern: 'needle').buildRegex();
      final List<TextOccurrence> found = findTextOccurrences(content, regex);
      expect(found.length, 2);
      expect(found[0].line, 2);
      expect(found[0].col, 5);
      expect(found[0].lines, <String>['one', 'two needle', 'three']);
      expect(found[1].line, 4);
      expect(found[1].col, 1);
    });

    test('escapes plain patterns and honours whole word and case', () {
      expect(const TextSearchOptions(pattern: 'a.b').buildRegex().hasMatch('axb'), isFalse);
      expect(const TextSearchOptions(pattern: 'a.b', useRegex: true).buildRegex().hasMatch('axb'), isTrue);
      expect(const TextSearchOptions(pattern: 'cat', wholeWord: true).buildRegex().hasMatch('concat'), isFalse);
      expect(const TextSearchOptions(pattern: 'Cat', caseSensitive: true).buildRegex().hasMatch('cat'), isFalse);
      expect(() => const TextSearchOptions(pattern: '(', useRegex: true).buildRegex(), throwsFormatException);
    });

    test('filters by extension and excluded paths', () {
      final String sep = Platform.pathSeparator;
      final List<String> included = splitTextSearchFilter('.dart; .md ;');
      final List<String> excluded = splitTextSearchFilter('${sep}build$sep');
      expect(included, <String>['.dart', '.md']);
      expect(textSearchAccepts('C:${sep}p${sep}lib${sep}a.dart', included, excluded), isTrue);
      expect(textSearchAccepts('C:${sep}p${sep}build${sep}a.dart', included, excluded), isFalse);
      expect(textSearchAccepts('C:${sep}p${sep}a.txt', included, excluded), isFalse);
      expect(textSearchAccepts('C:${sep}p${sep}LICENSE', <String>[], <String>[]), isFalse);
    });
  });

  group('FolderSizeTree', () {
    FolderSizeTree tree() => FolderSizeTree.fromSizes(r'C:\r', <String, int>{
          r'C:\r': 100,
          r'C:\r\a': 60,
          r'C:\r\a\x': 50,
          r'C:\r\b': 30,
        });

    test('lists children largest first and computes loose files', () {
      final FolderSizeTree t = tree();
      expect(t.childrenOf(r'C:\r'), <String>[r'C:\r\a', r'C:\r\b']);
      expect(t.looseFileSize(r'C:\r'), 10);
      expect(t.looseFileSize(r'C:\r\a'), 10);
    });

    test('removing a folder shrinks every ancestor', () {
      final FolderSizeTree t = tree()..remove(r'C:\r\a\x');
      expect(t.contains(r'C:\r\a\x'), isFalse);
      expect(t.sizeOf(r'C:\r\a'), 10);
      expect(t.sizeOf(r'C:\r'), 50);
      expect(t.childrenOf(r'C:\r'), <String>[r'C:\r\b', r'C:\r\a']);
    });

    test('removing a file shrinks its folders by the file size', () {
      final FolderSizeTree t = tree()..remove(r'C:\r\b\f.bin', fileSize: 20);
      expect(t.sizeOf(r'C:\r\b'), 10);
      expect(t.sizeOf(r'C:\r'), 80);
    });

    test('normalizes paths', () {
      expect(normalizeFolderSizePath('C:/Users/'), r'C:\Users');
      expect(normalizeFolderSizePath(r'C:\'), r'C:\');
      expect(isDriveRootPath(r'D:\'), isTrue);
      expect(isDriveRootPath(r'D:\games'), isFalse);
    });
  });

  group('image processing', () {
    Uint8List png(img.Image image) => Uint8List.fromList(img.encodePng(image));

    test('even dividers split a size into equal parts', () {
      expect(evenSplitDividers(100, 4), <int>[25, 50, 75]);
      expect(evenSplitDividers(100, 1), isEmpty);
    });

    test('splits an image into a grid of tiles', () {
      final img.Image source = img.Image(width: 10, height: 6, numChannels: 4);
      final SplitImageResult result = splitImageIntoTiles(SplitImageJob(
        bytes: png(source),
        rowCuts: <int>[0, 2, 6],
        columnCuts: <int>[0, 5, 10],
        extension: '.png',
      ));
      expect(result.error, isNull);
      expect(result.tiles.length, 4);
      final img.Image first = img.decodePng(result.tiles.first)!;
      expect(first.width, 5);
      expect(first.height, 2);
    });

    test('centers the visible pixels on the requested canvas', () {
      final img.Image source = img.Image(width: 20, height: 10, numChannels: 4);
      for (int y = 2; y < 6; y++) {
        for (int x = 1; x < 5; x++) {
          source.setPixelRgba(x, y, 255, 0, 0, 255);
        }
      }
      final CenterImageAnalysis tight = analyzeCenterImage(CenterImageJob(bytes: png(source), aspectRatio: null));
      expect(tight.error, isNull);
      expect(tight.hasTransparentMargin, isTrue);
      expect((tight.outputWidth, tight.outputHeight), (4, 4));

      final CenterImageAnalysis wide = analyzeCenterImage(CenterImageJob(bytes: png(source), aspectRatio: 2));
      expect(wide.outputWidth / wide.outputHeight, closeTo(2, 0.01));
    });
  });

  group('repo links', () {
    test('parses GitHub links in their common shapes', () {
      for (final String link in <String>[
        'https://github.com/flutter/flutter',
        'github.com/flutter/flutter.git',
        'git@github.com:flutter/flutter.git',
        'https://www.github.com/flutter/flutter/blob/main/README.md',
        'https://github.com/flutter/flutter?tab=readme',
      ]) {
        final RepoSource? source = parseRepoLink(link);
        expect(source?.host, 'github.com', reason: link);
        expect(source?.path, 'flutter/flutter', reason: link);
        expect(source?.branch, isNull, reason: link);
      }
      final RepoSource branch = parseRepoLink('https://github.com/flutter/flutter/tree/beta/packages')!;
      expect(branch.branch, 'beta');
      expect(branch.archiveUrls.single.toString(), 'https://github.com/flutter/flutter/archive/refs/heads/beta.zip');
    });

    test('parses GitLab groups and branches', () {
      final RepoSource source = parseRepoLink('https://gitlab.com/group/sub/project/-/tree/dev')!;
      expect(source.host, 'gitlab.com');
      expect(source.path, 'group/sub/project');
      expect(source.branch, 'dev');
      expect(source.archiveUrls.single.toString(), 'https://gitlab.com/group/sub/project/-/archive/dev/project-dev.zip');
    });

    test('tries the default branch first', () {
      final RepoSource source = parseRepoLink('github.com/a/b')!;
      expect(source.archiveUrls.map((Uri url) => url.path).toList(), <String>[
        '/a/b/archive/HEAD.zip',
        '/a/b/archive/refs/heads/main.zip',
        '/a/b/archive/refs/heads/master.zip',
      ]);
      expect(source.folderName, 'github__a__b');
    });

    test('rejects other links and text', () {
      expect(parseRepoLink('https://example.com/a/b'), isNull);
      expect(parseRepoLink('github.com/onlyowner'), isNull);
      expect(parseRepoLink('main.dart'), isNull);
      expect(parseRepoLink(r'C:\code\repo'), isNull);
    });

    test('archive entries stay inside the destination', () {
      final String sep = Platform.pathSeparator;
      expect(repoArchiveEntryPath('repo-main/'), isNull);
      expect(repoArchiveEntryPath('repo-main/lib/a.dart'), 'lib${sep}a.dart');
      expect(repoArchiveEntryPath('repo-main/../evil.txt'), isNull);
      expect(repoArchiveEntryPath('repo-main/C:/evil.txt'), isNull);
    });
  });
}
