import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../models/classes/boxes.dart';
import '../../../../models/win32/win_utils.dart';
import '../../../../models/wizardly/text_search.dart';
import '../../../../platform/file_picker_service.dart';
import '../wizardly_kit.dart';

/// `wiz find <text>`: searches every file of a folder for the typed text.
class WizardlyFindTextTool extends StatefulWidget {
  const WizardlyFindTextTool({super.key, required this.query});

  /// The text or pattern to find.
  final String query;

  @override
  State<WizardlyFindTextTool> createState() => _WizardlyFindTextToolState();
}

class _FileMatches {
  _FileMatches(this.path, this.occurrences);

  final String path;
  final List<TextOccurrence> occurrences;
}

class _WizardlyFindTextToolState extends WizardlyToolState<WizardlyFindTextTool> {
  static const String _folderKey = 'wizardlySearchTextFolder';
  static const double _fileRowHeight = 40;

  final TextEditingController _included = TextEditingController();
  final TextEditingController _excluded = TextEditingController();
  final ScrollController _fileScroll = ScrollController();
  final ScrollController _matchScroll = ScrollController();

  String _folder = '';
  bool _regex = false;
  bool _dotAll = false;
  bool _caseSensitive = false;
  bool _wholeWord = false;
  bool _recursive = true;
  bool _openInCode = false;

  final List<_FileMatches> _results = <_FileMatches>[];
  int _version = 0;
  bool _running = false;
  int _scanned = 0;
  int _matchCount = 0;
  String? _error;

  /// The search the current results came from, so Enter knows to re-run.
  String? _lastSignature;
  int _selectedFile = 0;
  int _selectedMatch = 0;

  String get _pattern => widget.query.trim();

  String get _signature =>
      '$_folder|$_pattern|$_regex|$_dotAll|$_caseSensitive|$_wholeWord|$_recursive|${_included.text}|${_excluded.text}';

  bool get _resultsCurrent => _lastSignature == _signature;

  @override
  void initState() {
    super.initState();
    _folder = Boxes.pref.getString(_folderKey) ?? '';
    _included.text = Boxes.pref.getString('searchIncluded') ?? '';
    _excluded.text = Boxes.pref.getString('searchExcluded') ?? r'^\.[a-z];node_modules;build';
    _openInCode = Boxes.pref.getBool('searchUseVSCode') ?? false;
  }

  @override
  void dispose() {
    ++_version;
    _included.dispose();
    _excluded.dispose();
    _fileScroll.dispose();
    _matchScroll.dispose();
    super.dispose();
  }

  Future<void> _pickFolder() async {
    if (!FilePickerService.instance.isAvailable) {
      WizardlyScope.of(context).showMessage(FilePickerService.instance.unavailableReason);
      return;
    }
    final Directory? directory = await (DirectoryPicker()
          ..title = 'Search text in folder'
          ..initialDirectory = _folder.isEmpty ? null : _folder)
        .getDirectoryAsync();
    if (directory == null || !mounted) return;
    _setFolder(directory.path);
  }

  void _setFolder(String path) {
    setState(() => _folder = path);
    unawaited(Boxes.updateSettings(_folderKey, path));
  }

  Future<void> _search() async {
    final WizardlyScope scope = WizardlyScope.of(context);
    if (_pattern.isEmpty) {
      scope.showMessage('Type the text to find after “wiz find”.');
      return;
    }
    if (_folder.isEmpty || !Directory(_folder).existsSync()) {
      scope.showMessage('Pick a folder to search in first.');
      return;
    }
    final RegExp regex;
    try {
      regex = TextSearchOptions(
        pattern: _pattern,
        useRegex: _regex,
        dotAll: _dotAll,
        caseSensitive: _caseSensitive,
        wholeWord: _wholeWord,
      ).buildRegex();
    } on FormatException catch (error) {
      setState(() => _error = 'Invalid regex: ${error.message}');
      return;
    }
    final int version = ++_version;
    final List<String> included = splitTextSearchFilter(_included.text);
    final List<String> excluded = splitTextSearchFilter(_excluded.text);
    setState(() {
      _results.clear();
      _running = true;
      _scanned = 0;
      _matchCount = 0;
      _error = null;
      _selectedFile = 0;
      _selectedMatch = 0;
      _lastSignature = _signature;
    });
    DateTime lastPaint = DateTime.now();
    try {
      final Stream<FileSystemEntity> files = Directory(_folder)
          .list(recursive: _recursive, followLinks: false)
          .handleError((Object _) {}, test: (dynamic error) => error is FileSystemException);
      await for (final FileSystemEntity entity in files) {
        if (version != _version || !mounted) return;
        if (entity is! File || !textSearchAccepts(entity.path, included, excluded)) continue;
        final List<TextOccurrence> found = await searchFileForText(entity.path, regex);
        if (version != _version || !mounted) return;
        _scanned++;
        if (found.isNotEmpty) {
          _results.add(_FileMatches(entity.path, found));
          _matchCount += found.length;
        }
        if (DateTime.now().difference(lastPaint).inMilliseconds > 120) {
          lastPaint = DateTime.now();
          setState(() {});
        }
      }
    } finally {
      if (mounted && version == _version) setState(() => _running = false);
    }
  }

  void _cancel() {
    ++_version;
    setState(() => _running = false);
  }

  void _open(_FileMatches file, [TextOccurrence? occurrence]) {
    if (_openInCode) {
      WinUtils.open('code',
          arguments:
              occurrence == null ? '"${file.path}"' : '--goto "${file.path}:${occurrence.line}:${occurrence.col}"');
    } else {
      WinUtils.open(file.path);
    }
  }

  void _selectFile(int index) {
    if (_results.isEmpty) return;
    setState(() {
      _selectedFile = index.clamp(0, _results.length - 1);
      _selectedMatch = 0;
    });
    if (_matchScroll.hasClients) _matchScroll.jumpTo(0);
    if (!_fileScroll.hasClients) return;
    final double top = _selectedFile * _fileRowHeight;
    final ScrollPosition position = _fileScroll.position;
    if (top < position.pixels) {
      _fileScroll.jumpTo(top.clamp(0.0, position.maxScrollExtent));
    } else if (top + _fileRowHeight > position.pixels + position.viewportDimension) {
      _fileScroll.jumpTo((top + _fileRowHeight - position.viewportDimension).clamp(0.0, position.maxScrollExtent));
    }
  }

  void _selectMatch(int index) {
    if (_results.isEmpty) return;
    final int count = _results[_selectedFile.clamp(0, _results.length - 1)].occurrences.length;
    setState(() => _selectedMatch = index.clamp(0, count - 1));
    // Occurrence cards vary in height; keep the estimate generous.
    if (_matchScroll.hasClients) {
      final double target = (_selectedMatch * 74.0 - 40).clamp(0.0, _matchScroll.position.maxScrollExtent);
      _matchScroll.jumpTo(target);
    }
  }

  // ── Workspace hooks ───────────────────────────────────────────────────────

  @override
  void submit() {
    if (_resultsCurrent && _results.isNotEmpty && !_running) {
      final _FileMatches file = _results[_selectedFile.clamp(0, _results.length - 1)];
      _open(file, file.occurrences[_selectedMatch.clamp(0, file.occurrences.length - 1)]);
      return;
    }
    if (looksLikeWindowsPath(_pattern) && Directory(_pattern).existsSync()) {
      _setFolder(_pattern);
      WizardlyScope.of(context).setToolQuery('');
      return;
    }
    unawaited(_search());
  }

  @override
  bool navigateBack() {
    if (_running) {
      _cancel();
      return true;
    }
    return false;
  }

  @override
  KeyEventResult handleKey(KeyEvent event) {
    final LogicalKeyboardKey key = event.logicalKey;
    final bool control = HardwareKeyboard.instance.isControlPressed;
    final bool down = event is KeyDownEvent;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (down) {
        if (control) {
          unawaited(_search());
        } else {
          submit();
        }
      }
      return KeyEventResult.handled;
    }
    final bool up = key == LogicalKeyboardKey.arrowUp;
    if (up || key == LogicalKeyboardKey.arrowDown) {
      if (control) {
        _selectMatch(_selectedMatch + (up ? -1 : 1));
      } else {
        _selectFile(_selectedFile + (up ? -1 : 1));
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp || key == LogicalKeyboardKey.pageDown) {
      _selectFile(_selectedFile + (key == LogicalKeyboardKey.pageUp ? -8 : 8));
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyO) {
      if (down && _results.isNotEmpty) _open(_results[_selectedFile.clamp(0, _results.length - 1)]);
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyB) {
      if (down) unawaited(_pickFolder());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
        child: WizPathBar(
          path: _folder,
          placeholder: 'Pick a folder to search in · or type a path and press Enter',
          onPick: () => unawaited(_pickFolder()),
          trailing: <Widget>[
            const SizedBox(width: 6),
            _running
                ? WizButton('Stop', Icons.stop_rounded, _cancel, danger: true)
                : WizButton('Search', Icons.search_rounded,
                    _pattern.isEmpty || _folder.isEmpty ? null : () => unawaited(_search()),
                    tooltip: 'Ctrl+Enter'),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
        child: Wrap(spacing: 5, runSpacing: 5, children: <Widget>[
          WizChip('Regex', icon: Icons.code_rounded, selected: _regex, onTap: () => setState(() => _regex = !_regex)),
          if (_regex)
            WizChip('Dot matches newline', selected: _dotAll, onTap: () => setState(() => _dotAll = !_dotAll)),
          WizChip('Match case',
              icon: Icons.text_fields_rounded,
              selected: _caseSensitive,
              onTap: () => setState(() => _caseSensitive = !_caseSensitive)),
          WizChip('Whole word',
              icon: Icons.space_bar_rounded,
              selected: _wholeWord,
              onTap: () => setState(() => _wholeWord = !_wholeWord)),
          WizChip('Subfolders',
              icon: Icons.account_tree_outlined,
              selected: _recursive,
              onTap: () => setState(() => _recursive = !_recursive)),
          WizChip('Open in VS Code', icon: Icons.integration_instructions_outlined, selected: _openInCode, onTap: () {
            setState(() => _openInCode = !_openInCode);
            unawaited(Boxes.updateSettings('searchUseVSCode', _openInCode));
          }),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Row(children: <Widget>[
          Expanded(
            child: WizField(
              controller: _included,
              hint: 'Only extensions, e.g. .dart; .js',
              onChanged: (String value) {
                setState(() {});
                unawaited(Boxes.updateSettings('searchIncluded', value));
              },
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: WizField(
              controller: _excluded,
              hint: 'Skip paths containing, e.g. node_modules',
              onChanged: (String value) {
                setState(() {});
                unawaited(Boxes.updateSettings('searchExcluded', value));
              },
            ),
          ),
        ]),
      ),
      if (_error != null) WizNotice(_error!, icon: Icons.error_outline_rounded, color: WizStyle.danger),
      WizPaneHeader(
        _statusTitle,
        busy: _running,
        count: _lastSignature == null ? null : '$_matchCount in ${_results.length} files · $_scanned scanned',
      ),
      Expanded(child: _buildResults(s)),
      WizHints(<(String, String)>[
        if (_resultsCurrent && _results.isNotEmpty && !_running) ('Enter', 'Open match') else ('Enter', 'Search'),
        ('↑↓', 'File'),
        ('Ctrl+↑↓', 'Match'),
        ('Ctrl+B', 'Folder'),
        ('Esc', _running ? 'Stop' : 'Back'),
      ]),
    ]);
  }

  String get _statusTitle {
    if (_lastSignature == null) return _pattern.isEmpty ? 'Type text after “wiz find”' : 'Press Enter to search';
    if (_running) return 'Searching…';
    if (!_resultsCurrent) return 'Results are out of date · Enter to search again';
    return 'Results';
  }

  Widget _buildResults(WizStyle s) {
    if (_lastSignature == null) {
      return const WizEmpty(Icons.find_in_page_outlined, 'Find text in files',
          'Pick a folder, type what to find after “wiz find”, and press Enter.');
    }
    if (_results.isEmpty) {
      if (_running) return const Center(child: WizSpinner());
      return const WizEmpty(Icons.search_off_rounded, 'No matches', 'Try other options or a different folder.');
    }
    return LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
      final bool wide = constraints.maxWidth >= 560;
      final Widget files = _buildFiles(s);
      final Widget matches = _buildMatches(s);
      if (!wide) {
        return Column(children: <Widget>[
          Expanded(flex: 2, child: files),
          Container(height: 1, color: s.line),
          Expanded(flex: 3, child: matches),
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        SizedBox(width: (constraints.maxWidth * 0.38).clamp(220.0, 320.0), child: files),
        Container(width: 1, color: s.line),
        Expanded(child: matches),
      ]);
    });
  }

  Widget _buildFiles(WizStyle s) {
    final int selected = _selectedFile.clamp(0, _results.length - 1);
    return ListView.builder(
      controller: _fileScroll,
      padding: const EdgeInsets.symmetric(vertical: 3),
      itemExtent: _fileRowHeight,
      itemCount: _results.length,
      itemBuilder: (BuildContext context, int index) {
        final _FileMatches file = _results[index];
        final String name = file.path.split(Platform.pathSeparator).last;
        String folder = file.path.substring(0, file.path.length - name.length);
        if (folder.toLowerCase().startsWith(_folder.toLowerCase())) folder = folder.substring(_folder.length);
        return WizRow(
          selected: index == selected,
          onTap: () => _selectFile(index),
          onDoubleTap: () => _open(file),
          child: Row(children: <Widget>[
            Expanded(
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(name,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(12, weight: FontWeight.w600)),
                    if (folder.replaceAll(Platform.pathSeparator, '').isNotEmpty)
                      Text(folder, maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(10, color: s.faint)),
                  ]),
            ),
            const SizedBox(width: 6),
            Text('${file.occurrences.length}',
                style: s.text(11, color: s.accent, weight: FontWeight.w700, tabular: true)),
          ]),
        );
      },
    );
  }

  Widget _buildMatches(WizStyle s) {
    final _FileMatches file = _results[_selectedFile.clamp(0, _results.length - 1)];
    final int selected = _selectedMatch.clamp(0, file.occurrences.length - 1);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Container(
        height: 30,
        padding: const EdgeInsets.only(left: 12, right: 4),
        child: Row(children: <Widget>[
          Expanded(
            child: Text(file.path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: s.text(10.5, color: s.muted, weight: FontWeight.w600)),
          ),
          WizIconButton(Icons.open_in_new_rounded, _openInCode ? 'Open in VS Code · Ctrl+O' : 'Open file · Ctrl+O',
              () => _open(file),
              size: 15),
          WizIconButton(Icons.folder_open_outlined, 'Show in folder',
              () => WinUtils.open('explorer.exe', arguments: '/select,"${file.path}"'),
              size: 15),
        ]),
      ),
      Expanded(
        child: ListView.builder(
          controller: _matchScroll,
          padding: const EdgeInsets.fromLTRB(0, 0, 0, 6),
          itemCount: file.occurrences.length,
          itemBuilder: (BuildContext context, int index) {
            final TextOccurrence occurrence = file.occurrences[index];
            return WizRow(
              selected: index == selected,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              onTap: () => _selectMatch(index),
              onDoubleTap: () => _open(file, occurrence),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                SizedBox(
                  width: 54,
                  child: Text('${occurrence.line}:${occurrence.col}',
                      style: s.text(10, color: s.accent, weight: FontWeight.w700, tabular: true)),
                ),
                Expanded(
                  child: Text.rich(
                    TextSpan(children: <InlineSpan>[
                      for (int i = 0; i < occurrence.lines.length; i++)
                        TextSpan(
                          text: '${i == 0 ? '' : '\n'}${occurrence.lines[i].replaceAll('\t', '  ').trimRight()}',
                          // The matched line is the middle one, or the first on line 1.
                          style: s.text(10.5,
                              mono: true,
                              color: i == (occurrence.line == 1 ? 0 : 1) ? s.ink : s.faint,
                              weight: i == (occurrence.line == 1 ? 0 : 1) ? FontWeight.w600 : FontWeight.w400),
                        ),
                    ]),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ]),
            );
          },
        ),
      ),
    ]);
  }
}
