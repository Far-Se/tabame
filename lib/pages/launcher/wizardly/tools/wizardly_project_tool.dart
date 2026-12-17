import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../models/classes/boxes.dart';
import '../../../../models/win32/win_utils.dart';
import '../../../../models/wizardly/project_analysis.dart';
import '../../../../models/wizardly/repo_download.dart';
import '../../../../platform/file_picker_service.dart';
import '../wizardly_kit.dart';

/// `wiz loc`: counts lines of code in a project and breaks them down by
/// extension. The query filters the file table; a typed path plus Enter
/// analyzes that folder, and a GitHub or GitLab link plus Enter downloads the
/// repository first.
class WizardlyProjectTool extends StatefulWidget {
  const WizardlyProjectTool({super.key, required this.query});

  final String query;

  @override
  State<WizardlyProjectTool> createState() => _WizardlyProjectToolState();
}

enum _ProjectSort {
  lines('Lines'),
  code('Code'),
  comments('Comments'),
  empty('Blank'),
  characters('Chars');

  const _ProjectSort(this.label);
  final String label;

  int valueOf(ProjectFile file) => switch (this) {
        _ProjectSort.lines => file.total.lines,
        _ProjectSort.code => file.total.code,
        _ProjectSort.comments => file.total.comments,
        _ProjectSort.empty => file.total.empty,
        _ProjectSort.characters => file.total.characters,
      };
}

class _WizardlyProjectToolState extends WizardlyToolState<WizardlyProjectTool> {
  static const double _rowHeight = 28;
  static const List<Color> _languageColors = <Color>[
    Color(0xff34B7FD),
    Color(0xffFFA700),
    Color(0xff43B3AE),
    Color(0xffCB4802),
    Color(0xffA020F0),
    Color(0xffC3732A),
    Color(0xffA4DDED),
    Color(0xff922724),
  ];

  final TextEditingController _included = TextEditingController();
  final TextEditingController _excluded = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final TextEditingController _repoLink = TextEditingController();
  String _folder = '';
  bool _showRepos = false;
  List<DownloadedRepo> _repos = <DownloadedRepo>[];

  /// Status of the running download, or null when idle.
  String? _downloadStatus;
  bool _useGitIgnore = true;
  bool _useCloc = false;
  bool _analyzing = false;
  int _version = 0;
  ProjectAnalysisResult? _result;
  _ProjectSort _sort = _ProjectSort.lines;
  bool _ascending = false;
  int _selected = 0;

  RepoSource? get _queryRepo => parseRepoLink(widget.query);

  String get _filter =>
      looksLikeWindowsPath(widget.query) || _queryRepo != null ? '' : widget.query.trim().toLowerCase();

  bool get _downloading => _downloadStatus != null;

  /// The downloaded repository being analyzed, if the folder is one.
  DownloadedRepo? get _currentRepo {
    for (final DownloadedRepo repo in _repos) {
      if (repo.path.toLowerCase() == _folder.toLowerCase()) return repo;
    }
    return null;
  }

  List<ProjectFile> get _files {
    final ProjectAnalysisResult? result = _result;
    if (result == null) return const <ProjectFile>[];
    final List<ProjectFile> files = _filter.isEmpty
        ? List<ProjectFile>.of(result.files)
        : result.files.where((ProjectFile file) => file.path.toLowerCase().contains(_filter)).toList();
    files.sort((ProjectFile a, ProjectFile b) {
      final int compare = _sort.valueOf(a).compareTo(_sort.valueOf(b));
      return _ascending ? compare : -compare;
    });
    return files;
  }

  @override
  void initState() {
    super.initState();
    _folder = Boxes.pref.getString('projectOverviewFolder') ?? '';
    _included.text = Boxes.pref.getString('projectOverviewIncluded') ?? '';
    _excluded.text = Boxes.pref.getString('projectOverviewExcluded') ?? r'^\.[a-z];node_modules;(json|ml)$;\w{5,}$';
    _loadRepos();
  }

  void _loadRepos() {
    try {
      _repos = listDownloadedRepos();
    } catch (_) {
      _repos = <DownloadedRepo>[];
    }
  }

  @override
  void didUpdateWidget(covariant WizardlyProjectTool oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query) _selected = 0;
  }

  @override
  void dispose() {
    ++_version;
    _included.dispose();
    _excluded.dispose();
    _repoLink.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _pickFolder() async {
    if (!FilePickerService.instance.isAvailable) {
      WizardlyScope.of(context).showMessage(FilePickerService.instance.unavailableReason);
      return;
    }
    final Directory? directory = await (DirectoryPicker()
          ..title = 'Project folder'
          ..initialDirectory = _folder.isEmpty ? null : _folder)
        .getDirectoryAsync();
    if (directory == null || !mounted) return;
    setState(() => _folder = directory.path);
    unawaited(Boxes.updateSettings('projectOverviewFolder', _folder));
    unawaited(_analyze());
  }

  Future<void> _analyze() async {
    final WizardlyScope scope = WizardlyScope.of(context);
    if (_folder.isEmpty || !Directory(_folder).existsSync()) {
      scope.showMessage('Pick a project folder first.');
      return;
    }
    unawaited(Boxes.updateSettings('projectOverviewIncluded', _included.text));
    unawaited(Boxes.updateSettings('projectOverviewExcluded', _excluded.text));
    final int version = ++_version;
    setState(() => _analyzing = true);
    try {
      final ProjectAnalysisResult result = await compute(
        analyzeProject,
        ProjectAnalysisArgs(
          folder: _folder,
          included: _included.text,
          excluded: _excluded.text,
          useGitIgnore: _useGitIgnore,
          useCloc: _useCloc,
        ),
      );
      if (!mounted || version != _version) return;
      setState(() {
        _result = result;
        _selected = 0;
      });
    } catch (error) {
      if (!mounted || version != _version) return;
      scope.showMessage(_useCloc
          ? 'Analysis failed: $error. cloc must be installed (github.com/AlDanial/cloc).'
          : 'Analysis failed: $error');
    } finally {
      if (mounted && version == _version) setState(() => _analyzing = false);
    }
  }

  void _toggleRepos() {
    setState(() {
      _showRepos = !_showRepos;
      if (_showRepos) _loadRepos();
    });
  }

  void _downloadTyped(String text) {
    final RepoSource? source = parseRepoLink(text);
    if (source == null) {
      WizardlyScope.of(context).showMessage('Paste a GitHub or GitLab repository link, e.g. github.com/owner/repo.');
      return;
    }
    unawaited(_download(source));
  }

  Future<void> _download(RepoSource source) async {
    if (_downloading) return;
    final WizardlyScope scope = WizardlyScope.of(context);
    ++_version;
    setState(() {
      _downloadStatus = 'Connecting…';
      _analyzing = false;
    });
    try {
      final String folder = await downloadRepo(source, onProgress: (String status) {
        if (mounted) setState(() => _downloadStatus = status);
      });
      if (!mounted) return;
      _repoLink.clear();
      setState(() {
        _folder = folder;
        _result = null;
        _loadRepos();
      });
      unawaited(Boxes.updateSettings('projectOverviewFolder', _folder));
      unawaited(_analyze());
    } catch (error) {
      if (mounted) scope.showMessage('$error');
    } finally {
      if (mounted) setState(() => _downloadStatus = null);
    }
  }

  void _openRepo(DownloadedRepo repo) {
    if (_downloading) return;
    setState(() {
      _folder = repo.path;
      _result = null;
    });
    unawaited(Boxes.updateSettings('projectOverviewFolder', _folder));
    unawaited(_analyze());
  }

  Future<void> _deleteRepo(DownloadedRepo repo) async {
    try {
      await Directory(repo.path).delete(recursive: true);
    } catch (error) {
      if (mounted) WizardlyScope.of(context).showMessage('Could not delete ${repo.label}: $error');
    }
    if (!mounted) return;
    setState(() {
      if (_folder.toLowerCase() == repo.path.toLowerCase()) {
        ++_version;
        _folder = '';
        _result = null;
        _analyzing = false;
      }
      _loadRepos();
    });
  }

  void _setSort(_ProjectSort sort) {
    setState(() {
      if (_sort == sort) {
        _ascending = !_ascending;
      } else {
        _sort = sort;
        _ascending = false;
      }
      _selected = 0;
    });
  }

  void _openFile(ProjectFile file) => WinUtils.open('$_folder\\${file.path}');

  void _select(int index, int count) {
    if (count == 0) return;
    setState(() => _selected = index.clamp(0, count - 1));
    if (!_scroll.hasClients) return;
    final double top = _selected * _rowHeight;
    final ScrollPosition position = _scroll.position;
    if (top < position.pixels) {
      _scroll.jumpTo(top.clamp(0.0, position.maxScrollExtent));
    } else if (top + _rowHeight > position.pixels + position.viewportDimension) {
      _scroll.jumpTo((top + _rowHeight - position.viewportDimension).clamp(0.0, position.maxScrollExtent));
    }
  }

  // ── Workspace hooks ───────────────────────────────────────────────────────

  @override
  void submit() {
    final String typed = widget.query.trim();
    final RepoSource? repo = _queryRepo;
    if (repo != null) {
      WizardlyScope.of(context).setToolQuery('');
      unawaited(_download(repo));
      return;
    }
    if (looksLikeWindowsPath(typed)) {
      setState(() => _folder = typed);
      unawaited(Boxes.updateSettings('projectOverviewFolder', _folder));
      WizardlyScope.of(context).setToolQuery('');
      unawaited(_analyze());
      return;
    }
    final List<ProjectFile> files = _files;
    if (_result == null || files.isEmpty) {
      _folder.isEmpty ? unawaited(_pickFolder()) : unawaited(_analyze());
      return;
    }
    _openFile(files[_selected.clamp(0, files.length - 1)]);
  }

  @override
  bool navigateBack() {
    if (!_analyzing) return false;
    ++_version;
    setState(() => _analyzing = false);
    return true;
  }

  @override
  KeyEventResult handleKey(KeyEvent event) {
    final LogicalKeyboardKey key = event.logicalKey;
    final bool control = HardwareKeyboard.instance.isControlPressed;
    final bool down = event is KeyDownEvent;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (down) control ? unawaited(_analyze()) : submit();
      return KeyEventResult.handled;
    }
    final int count = _files.length;
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      _select(_selected + (key == LogicalKeyboardKey.arrowUp ? -1 : 1), count);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp || key == LogicalKeyboardKey.pageDown) {
      _select(_selected + (key == LogicalKeyboardKey.pageUp ? -12 : 12), count);
      return KeyEventResult.handled;
    }
    if (control && (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight)) {
      if (down) {
        const List<_ProjectSort> sorts = _ProjectSort.values;
        final int next = (_sort.index + (key == LogicalKeyboardKey.arrowLeft ? -1 : 1)) % sorts.length;
        setState(() {
          _sort = sorts[next];
          _ascending = false;
        });
      }
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyB) {
      if (down) unawaited(_pickFolder());
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyG) {
      if (down) _toggleRepos();
      return KeyEventResult.handled;
    }
    if ((control && key == LogicalKeyboardKey.keyR) || key == LogicalKeyboardKey.f5) {
      if (down) unawaited(_analyze());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final ProjectAnalysisResult? result = _result;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
        child: WizPathBar(
          path: _folder,
          placeholder: 'Pick a project folder · or type a path or repo link and press Enter',
          onPick: _downloading ? null : () => unawaited(_pickFolder()),
          icon: _currentRepo == null ? Icons.folder_outlined : Icons.cloud_done_outlined,
          trailing: <Widget>[
            const SizedBox(width: 6),
            WizButton(
              _downloadStatus ?? 'Git',
              Icons.cloud_download_outlined,
              _toggleRepos,
              quiet: !_showRepos,
              busy: _downloading,
              tooltip: 'Download a GitHub or GitLab repository (Ctrl+G)',
            ),
            const SizedBox(width: 6),
            WizButton('Analyze', Icons.analytics_outlined,
                _folder.isEmpty || _analyzing || _downloading ? null : () => unawaited(_analyze()),
                busy: _analyzing, tooltip: 'Ctrl+Enter'),
          ],
        ),
      ),
      if (_queryRepo != null)
        WizNotice('Press Enter to download ${_queryRepo!} and count its lines.', icon: Icons.cloud_download_outlined),
      if (_showRepos) _buildRepos(),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Row(children: <Widget>[
          Expanded(child: WizField(controller: _included, hint: 'Only, e.g. dart;js (regex per name end)', mono: true)),
          const SizedBox(width: 6),
          Expanded(child: WizField(controller: _excluded, hint: 'Skip, e.g. node_modules;build', mono: true)),
          const SizedBox(width: 6),
          WizChip('.gitignore',
              selected: _useGitIgnore,
              onTap: () => setState(() => _useGitIgnore = !_useGitIgnore),
              tooltip: 'Skip files the project’s .gitignore excludes'),
          const SizedBox(width: 4),
          WizChip('cloc',
              selected: _useCloc,
              onTap: () => setState(() => _useCloc = !_useCloc),
              tooltip: 'Count with the cloc command-line tool, if installed'),
        ]),
      ),
      if (result != null) ...<Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: WizStatRow(<(String, String)>[
            ('Files', result.files.length.decimal),
            ('Lines', result.totalLines.decimal),
            ('Code', result.totalCode.decimal),
            ('Comments', '${result.totalComments.decimal} · ${result.commentDensity.toStringAsFixed(1)}%'),
            ('Blank', result.totalEmpty.decimal),
          ]),
        ),
        _buildLanguages(result),
      ],
      Expanded(child: _buildTable(result)),
      WizHints(<(String, String)>[
        if (result == null) ('Enter', 'Analyze') else ('Enter', 'Open file'),
        ('↑↓', 'Select'),
        ('Ctrl+←→', 'Sort'),
        ('Ctrl+Enter', 'Re-analyze'),
        ('Ctrl+G', 'Git repos'),
        ('Esc', _analyzing ? 'Stop' : 'Back'),
      ]),
    ]);
  }

  Widget _buildRepos() {
    final WizStyle s = WizStyle.of(context);
    final DownloadedRepo? current = _currentRepo;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: s.panel,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: s.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Row(children: <Widget>[
          Expanded(
            child: WizField(
              controller: _repoLink,
              hint: 'github.com/owner/repo · gitlab.com/group/repo · …/tree/branch',
              mono: true,
              enabled: !_downloading,
              onSubmitted: _downloadTyped,
            ),
          ),
          const SizedBox(width: 6),
          WizButton(
            _downloadStatus ?? 'Download',
            Icons.download_rounded,
            _downloading ? null : () => _downloadTyped(_repoLink.text),
            busy: _downloading,
          ),
        ]),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Padding(padding: const EdgeInsets.only(top: 6, right: 8), child: Text('DOWNLOADED', style: s.label)),
          Expanded(
            child: _repos.isEmpty
                ? Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text('Nothing yet. Public repositories only; no git needed.',
                        style: s.text(11, color: s.faint)),
                  )
                : Wrap(spacing: 5, runSpacing: 5, children: <Widget>[
                    for (final DownloadedRepo repo in _repos)
                      WizChip(repo.label,
                          icon: Icons.inventory_2_outlined,
                          selected: repo == current,
                          tooltip: repo.path,
                          onTap: _downloading ? null : () => _openRepo(repo)),
                  ]),
          ),
          if (current != null)
            WizConfirmButton(
              icon: Icons.delete_outline_rounded,
              tooltip: 'Delete the ${current.label} download',
              confirmLabel: 'Delete',
              onConfirmed: _downloading ? null : () => unawaited(_deleteRepo(current)),
            ),
        ]),
      ]),
    );
  }

  Widget _buildLanguages(ProjectAnalysisResult result) {
    final WizStyle s = WizStyle.of(context);
    final int total = result.totalLines == 0 ? 1 : result.totalLines;
    final List<List<String>> top = result.programmingLanguages.take(_languageColors.length).toList();
    final int shown = top.fold<int>(0, (int sum, List<String> lang) => sum + int.parse(lang[1]));
    final int other = result.totalLines - shown;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: SizedBox(
            height: 7,
            child: Row(children: <Widget>[
              for (int i = 0; i < top.length; i++)
                Expanded(
                    flex: (int.parse(top[i][1]) * 1000 ~/ total).clamp(1, 1000),
                    child: Container(color: _languageColors[i])),
              if (other > 0) Expanded(flex: (other * 1000 ~/ total).clamp(1, 1000), child: Container(color: s.line)),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(spacing: 12, runSpacing: 4, children: <Widget>[
          for (int i = 0; i < top.length; i++)
            InkWell(
              canRequestFocus: false,
              onTap: () => WizardlyScope.of(context).setToolQuery('.${top[i][0]}'),
              child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: _languageColors[i], borderRadius: BorderRadius.circular(2))),
                const SizedBox(width: 5),
                Text(top[i][0], style: s.text(10.5, weight: FontWeight.w700)),
                const SizedBox(width: 4),
                Text('${(int.parse(top[i][1]) / total * 100).toStringAsFixed(1)}%',
                    style: s.text(10, color: s.muted, tabular: true)),
              ]),
            ),
        ]),
      ]),
    );
  }

  Widget _buildTable(ProjectAnalysisResult? result) {
    final WizStyle s = WizStyle.of(context);
    if (result == null) {
      return WizEmpty(
        Icons.analytics_outlined,
        _analyzing ? 'Analyzing…' : 'Count lines of code',
        _analyzing
            ? 'Reading every file in $_folder.'
            : _folder.isEmpty
                ? 'Pick a project folder, or type its path or a GitHub/GitLab link after “wiz loc” and press Enter.'
                : 'Press Enter to analyze $_folder.',
        action: _analyzing ? const WizSpinner() : null,
      );
    }
    final List<ProjectFile> files = _files;
    const List<_ProjectSort> columns = <_ProjectSort>[
      _ProjectSort.lines,
      _ProjectSort.code,
      _ProjectSort.comments,
      _ProjectSort.empty,
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Container(
        height: 26,
        padding: const EdgeInsets.only(left: 20, right: 14),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: s.line), bottom: BorderSide(color: s.line))),
        child: Row(children: <Widget>[
          Expanded(
            child: Text(
                _filter.isEmpty
                    ? 'FILE · ${files.length}'
                    : 'FILES MATCHING “${widget.query.trim()}” · ${files.length}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: s.label),
          ),
          for (final _ProjectSort column in columns)
            SizedBox(
              width: 70,
              child: InkWell(
                canRequestFocus: false,
                onTap: () => _setSort(column),
                child: Text(
                  '${column.label.toUpperCase()}${_sort == column ? (_ascending ? ' ↑' : ' ↓') : ''}',
                  textAlign: TextAlign.right,
                  style: s.label.copyWith(color: _sort == column ? s.accent : null),
                ),
              ),
            ),
        ]),
      ),
      Expanded(
        child: files.isEmpty
            ? WizEmpty(Icons.search_off_rounded, 'No files',
                _filter.isEmpty ? 'No file matched the filters.' : 'Nothing matches “${widget.query.trim()}”.')
            : ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.symmetric(vertical: 2),
                itemExtent: _rowHeight,
                itemCount: files.length,
                itemBuilder: (BuildContext context, int index) {
                  final ProjectFile file = files[index];
                  final int separator = file.path.lastIndexOf('\\');
                  return WizRow(
                    selected: index == _selected.clamp(0, files.length - 1),
                    onTap: () => _select(index, files.length),
                    onDoubleTap: () => _openFile(file),
                    child: Row(children: <Widget>[
                      Expanded(
                        child: Text.rich(
                          TextSpan(children: <InlineSpan>[
                            if (separator > 0)
                              TextSpan(text: file.path.substring(0, separator + 1), style: s.text(11, color: s.faint)),
                            TextSpan(text: file.name, style: s.text(11.5, weight: FontWeight.w600)),
                          ]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      for (final _ProjectSort column in columns)
                        SizedBox(
                          width: 70,
                          child: Text(column.valueOf(file).decimal,
                              textAlign: TextAlign.right,
                              style: s.text(11,
                                  tabular: true,
                                  color: column == _sort ? s.ink : s.muted,
                                  weight: column == _sort ? FontWeight.w700 : FontWeight.w500)),
                        ),
                    ]),
                  );
                },
              ),
      ),
    ]);
  }
}
