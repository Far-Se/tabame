import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../models/classes/boxes.dart';
import '../../../../models/wizardly/rename_rules.dart';
import '../../../../platform/file_picker_service.dart';
import '../../../../widgets/widgets/windows_scroll.dart';
import '../wizardly_kit.dart';

/// `wiz rename`: regex rules on the left, a live old → new preview on the right.
/// The query filters the preview; a typed path plus Enter loads that folder.
class WizardlyRenameTool extends StatefulWidget {
  const WizardlyRenameTool({super.key, required this.query});

  final String query;

  @override
  State<WizardlyRenameTool> createState() => _WizardlyRenameToolState();
}

/// A rule with the text controllers that edit it.
class _RuleEditor {
  _RuleEditor(this.rule)
      : search = TextEditingController(text: rule.search),
        replace = TextEditingController(text: rule.replace);

  final RenameRule rule;
  final TextEditingController search;
  final TextEditingController replace;
  final List<(TextEditingController, TextEditingController)> pairs = <(TextEditingController, TextEditingController)>[];

  void syncPairs() {
    for (final (TextEditingController a, TextEditingController b) in pairs) {
      a.dispose();
      b.dispose();
    }
    pairs
      ..clear()
      ..addAll(rule.replaceList
          .map((List<String> pair) => (TextEditingController(text: pair[0]), TextEditingController(text: pair[1]))));
  }

  void dispose() {
    search.dispose();
    replace.dispose();
    for (final (TextEditingController a, TextEditingController b) in pairs) {
      a.dispose();
      b.dispose();
    }
  }
}

class _WizardlyRenameToolState extends WizardlyToolState<WizardlyRenameTool> {
  static const String _folderKey = 'wizardlyRenameFolder';
  static const String _rulesKey = 'wizardlyRenameRules';
  static const double _rowHeight = 30;

  final ScrollController _scroll = ScrollController();
  final List<_RuleEditor> _rules = <_RuleEditor>[];
  String _folder = '';
  bool _recursive = false;
  List<String> _files = <String>[];
  bool _loaded = false;
  bool _loading = false;
  final Set<String> _excluded = <String>{};
  int _selected = 0;
  Timer? _armTimer;
  Timer? _saveTimer;

  bool get _armed => _armTimer?.isActive ?? false;

  String get _filter => looksLikeWindowsPath(widget.query) ? '' : widget.query.trim().toLowerCase();

  @override
  void initState() {
    super.initState();
    _folder = Boxes.pref.getString(_folderKey) ?? '';
    _restoreRules();
    if (_folder.isNotEmpty && Directory(_folder).existsSync()) unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant WizardlyRenameTool oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query) _selected = 0;
  }

  @override
  void dispose() {
    _armTimer?.cancel();
    _saveTimer?.cancel();
    _scroll.dispose();
    for (final _RuleEditor editor in _rules) {
      editor.dispose();
    }
    super.dispose();
  }

  // ── Rules ─────────────────────────────────────────────────────────────────

  void _restoreRules() {
    try {
      final List<dynamic> saved = jsonDecode(Boxes.pref.getString(_rulesKey) ?? '[]') as List<dynamic>;
      for (final dynamic item in saved) {
        final Map<String, dynamic> map = item as Map<String, dynamic>;
        final RenameRule rule = RenameRule(
          search: map['search'] as String? ?? '',
          replace: map['replace'] as String? ?? '',
          listReplace: map['list'] as bool? ?? false,
          replaceList: <List<String>>[
            for (final dynamic pair in (map['pairs'] as List<dynamic>? ?? <dynamic>[]))
              <String>[for (final dynamic value in pair as List<dynamic>) value as String],
          ],
        );
        _rules.add(_RuleEditor(rule)..syncPairs());
      }
    } catch (_) {
      // A damaged saved value starts with no rules.
    }
    if (_rules.isEmpty) _rules.add(_RuleEditor(RenameRule(search: r'(\d+)', replace: r'[$1]')));
  }

  void _persistRules() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () {
      final List<Map<String, dynamic>> data = <Map<String, dynamic>>[
        for (final _RuleEditor editor in _rules)
          <String, dynamic>{
            'search': editor.rule.search,
            'replace': editor.rule.replace,
            'list': editor.rule.listReplace,
            'pairs': editor.rule.replaceList,
          },
      ];
      unawaited(Boxes.updateSettings(_rulesKey, jsonEncode(data)));
    });
  }

  void _changed() {
    _armTimer?.cancel();
    setState(() {});
    _persistRules();
  }

  void _addRule() {
    _rules.add(_RuleEditor(RenameRule(search: '', replace: '')));
    _changed();
  }

  void _removeRule(_RuleEditor editor) {
    _rules.remove(editor);
    editor.dispose();
    _changed();
  }

  void _syncPairs(_RuleEditor editor) {
    editor.rule.replaceList = <List<String>>[
      for (final (TextEditingController a, TextEditingController b) in editor.pairs) <String>[a.text, b.text],
    ];
    _changed();
  }

  // ── Files ─────────────────────────────────────────────────────────────────

  Future<void> _pickFolder() async {
    if (!FilePickerService.instance.isAvailable) {
      WizardlyScope.of(context).showMessage(FilePickerService.instance.unavailableReason);
      return;
    }
    final Directory? directory = await (DirectoryPicker()
          ..title = 'Folder with files to rename'
          ..initialDirectory = _folder.isEmpty ? null : _folder)
        .getDirectoryAsync();
    if (directory == null || !mounted) return;
    _folder = directory.path;
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!Directory(_folder).existsSync()) {
      WizardlyScope.of(context).showMessage('That folder does not exist: $_folder');
      return;
    }
    unawaited(Boxes.updateSettings(_folderKey, _folder));
    setState(() => _loading = true);
    final List<String> files = <String>[];
    await for (final FileSystemEntity entity in Directory(_folder)
        .list(recursive: _recursive, followLinks: false)
        .handleError((Object _) {}, test: (dynamic error) => error is FileSystemException)) {
      files.add(entity.path);
    }
    files.sort((String a, String b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (!mounted) return;
    setState(() {
      _files = files;
      _excluded.clear();
      _loaded = true;
      _loading = false;
      _selected = 0;
    });
  }

  RenamePlan get _plan =>
      planRenames(_files, <RenameRule>[for (final _RuleEditor editor in _rules) editor.rule], excluded: _excluded);

  List<RenamePreview> _visible(RenamePlan plan) => _filter.isEmpty
      ? plan.previews
      : plan.previews
          .where((RenamePreview preview) =>
              preview.oldName.toLowerCase().contains(_filter) || preview.newName.toLowerCase().contains(_filter))
          .toList(growable: false);

  void _toggleExcluded(String path) {
    setState(() => _excluded.contains(path) ? _excluded.remove(path) : _excluded.add(path));
  }

  void _renameAll() {
    final RenamePlan plan = _plan;
    final List<RenamePreview> chosen =
        plan.previews.where((RenamePreview preview) => preview.changes && preview.isSelected).toList();
    if (chosen.isEmpty) return;
    _armTimer?.cancel();
    int renamed = 0;
    final List<String> failed = <String>[];
    // Deepest paths first, so renaming a folder never moves a file still to be renamed.
    chosen.sort((RenamePreview a, RenamePreview b) => b.fullPath.length.compareTo(a.fullPath.length));
    for (final RenamePreview preview in chosen) {
      try {
        final String target = renameFileInPlace(preview.fullPath, preview.newName);
        final int index = _files.indexOf(preview.fullPath);
        if (index >= 0) _files[index] = target;
        renamed++;
      } on FileSystemException catch (error) {
        failed.add('${preview.oldName} (${error.osError?.message ?? error.message})');
      }
    }
    setState(() {});
    WizardlyScope.of(context).showMessage(failed.isEmpty
        ? 'Renamed $renamed file${renamed == 1 ? '' : 's'}.'
        : 'Renamed $renamed; ${failed.length} failed: ${failed.take(3).join(', ')}${failed.length > 3 ? '…' : ''}');
    if (_recursive && renamed > 0) unawaited(_load());
  }

  /// Enter renames after a second press, so a stray Enter changes nothing.
  void _armOrRename() {
    if (_plan.selectedCount == 0) return;
    if (_armed) {
      _renameAll();
      return;
    }
    setState(() => _armTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() {});
        }));
  }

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
    if (looksLikeWindowsPath(typed)) {
      _folder = typed;
      WizardlyScope.of(context).setToolQuery('');
      unawaited(_load());
      return;
    }
    if (!_loaded) {
      _folder.isEmpty ? unawaited(_pickFolder()) : unawaited(_load());
      return;
    }
    _armOrRename();
  }

  @override
  bool navigateBack() {
    if (!_armed) return false;
    _armTimer?.cancel();
    setState(() {});
    return true;
  }

  @override
  KeyEventResult handleKey(KeyEvent event) {
    final LogicalKeyboardKey key = event.logicalKey;
    final bool control = HardwareKeyboard.instance.isControlPressed;
    final bool down = event is KeyDownEvent;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (down) submit();
      return KeyEventResult.handled;
    }
    final List<RenamePreview> visible = _visible(_plan);
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      _select(_selected + (key == LogicalKeyboardKey.arrowUp ? -1 : 1), visible.length);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp || key == LogicalKeyboardKey.pageDown) {
      _select(_selected + (key == LogicalKeyboardKey.pageUp ? -10 : 10), visible.length);
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyD) {
      if (down && visible.isNotEmpty) _toggleExcluded(visible[_selected.clamp(0, visible.length - 1)].fullPath);
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyN) {
      if (down) _addRule();
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyB) {
      if (down) unawaited(_pickFolder());
      return KeyEventResult.handled;
    }
    if ((control && key == LogicalKeyboardKey.keyR) || key == LogicalKeyboardKey.f5) {
      if (down && _folder.isNotEmpty) unawaited(_load());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    final RenamePlan plan = _plan;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: WizPathBar(
          path: _folder,
          placeholder: 'Pick a folder · or type a path and press Enter',
          onPick: () => unawaited(_pickFolder()),
          trailing: <Widget>[
            const SizedBox(width: 6),
            WizChip('Subfolders', icon: Icons.account_tree_outlined, selected: _recursive, onTap: () {
              setState(() => _recursive = !_recursive);
              if (_loaded) unawaited(_load());
            }),
            WizIconButton(Icons.refresh_rounded, 'Reload files · Ctrl+R',
                _folder.isEmpty || _loading ? null : () => unawaited(_load())),
          ],
        ),
      ),
      Expanded(
        child: LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
          final bool wide = constraints.maxWidth >= 600;
          final Widget rules = _buildRules(plan);
          final Widget preview = _buildPreview(plan);
          if (!wide) {
            return Column(children: <Widget>[
              SizedBox(height: (constraints.maxHeight * 0.42).clamp(120.0, 260.0), child: rules),
              Container(height: 1, color: s.line),
              Expanded(child: preview),
            ]);
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            SizedBox(width: (constraints.maxWidth * 0.42).clamp(260.0, 340.0), child: rules),
            Container(width: 1, color: s.line),
            Expanded(child: preview),
          ]);
        }),
      ),
      WizHints(<(String, String)>[
        ('Enter', _armed ? 'Confirm rename' : 'Rename checked'),
        ('↑↓', 'Select'),
        ('Ctrl+D', 'Check/uncheck'),
        ('Ctrl+N', 'New rule'),
        ('Esc', _armed ? 'Cancel' : 'Back'),
      ]),
    ]);
  }

  Widget _buildRules(RenamePlan plan) {
    final WizStyle s = WizStyle.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      WizPaneHeader('Rules', count: '${_rules.length}', trailing: <Widget>[
        WizIconButton(Icons.add_rounded, 'Add rule · Ctrl+N', _addRule),
      ]),
      Expanded(
        child: WindowsScrollView(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            for (int i = 0; i < _rules.length; i++) _buildRule(i, plan.invalidRules.contains(i)),
            const SizedBox(height: 2),
            Text(
              r'Groups like (\d+) are reused in the replacement as $1. List mode maps each captured value to a new one.',
              style: s.text(10, color: s.faint),
            ),
          ]),
        ),
      ),
    ]);
  }

  Widget _buildRule(int index, bool invalid) {
    final WizStyle s = WizStyle.of(context);
    final _RuleEditor editor = _rules[index];
    final RenameRule rule = editor.rule;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(8, 4, 4, 8),
      decoration: BoxDecoration(
        color: s.panel,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: invalid ? WizStyle.danger.withValues(alpha: 0.5) : s.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Row(children: <Widget>[
          Text('${index + 1}', style: s.text(11, color: s.accent, weight: FontWeight.w700, tabular: true)),
          const SizedBox(width: 8),
          WizChip('Replace', selected: !rule.listReplace, onTap: () {
            rule.listReplace = false;
            _changed();
          }),
          const SizedBox(width: 4),
          WizChip('Map values', selected: rule.listReplace, onTap: () {
            rule.listReplace = true;
            _changed();
          }),
          const Spacer(),
          if (invalid)
            const Tooltip(
                message: 'Invalid regex', child: Icon(Icons.warning_amber_rounded, size: 15, color: WizStyle.danger)),
          WizIconButton(Icons.close_rounded, 'Remove rule', () => _removeRule(editor), size: 15),
        ]),
        const SizedBox(height: 4),
        WizField(
          controller: editor.search,
          hint: r'Find (regex), e.g. (\d+)',
          mono: true,
          error: invalid,
          onChanged: (String value) {
            rule.search = value;
            _changed();
          },
        ),
        const SizedBox(height: 5),
        if (!rule.listReplace)
          WizField(
            controller: editor.replace,
            hint: r'Replace with, e.g. [$1]',
            mono: true,
            onChanged: (String value) {
              rule.replace = value;
              _changed();
            },
          )
        else ...<Widget>[
          for (final (TextEditingController from, TextEditingController to) in editor.pairs)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(children: <Widget>[
                Expanded(
                    child:
                        WizField(controller: from, hint: 'Equals', mono: true, onChanged: (_) => _syncPairs(editor))),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(Icons.arrow_forward_rounded, size: 13, color: s.faint),
                ),
                Expanded(
                    child: WizField(controller: to, hint: 'Becomes', mono: true, onChanged: (_) => _syncPairs(editor))),
                WizIconButton(Icons.remove_rounded, 'Remove pair', () {
                  rule.replaceList = List<List<String>>.of(rule.replaceList)
                    ..removeAt(editor.pairs
                        .indexWhere(((TextEditingController, TextEditingController) pair) => identical(pair.$1, from)));
                  editor.syncPairs();
                  _changed();
                }, size: 14),
              ]),
            ),
          Row(children: <Widget>[
            WizButton('Add pair', Icons.add_rounded, () {
              rule.replaceList = <List<String>>[
                ...rule.replaceList,
                <String>['', '']
              ];
              editor.syncPairs();
              _changed();
            }, quiet: true),
            const SizedBox(width: 6),
            WizButton('Months', Icons.calendar_month_outlined, () {
              rule.replaceList = RenameRule.monthNames();
              editor.syncPairs();
              _changed();
            }, quiet: true, tooltip: 'Map 01–12 to month names'),
          ]),
        ],
      ]),
    );
  }

  Widget _buildPreview(RenamePlan plan) {
    final WizStyle s = WizStyle.of(context);
    final List<RenamePreview> visible = _visible(plan);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      WizPaneHeader(
        _filter.isEmpty ? 'Preview' : 'Preview matching “${widget.query.trim()}”',
        busy: _loading,
        count: _loaded ? '${plan.changedCount} of ${_files.length} change · ${plan.selectedCount} checked' : null,
        trailing: <Widget>[
          if (_armed)
            WizButton('Rename ${plan.selectedCount}?', Icons.check_rounded, _renameAll, danger: true)
          else
            WizButton('Rename', Icons.drive_file_rename_outline_rounded, plan.selectedCount == 0 ? null : _armOrRename,
                tooltip: 'Enter, then Enter again'),
        ],
      ),
      Expanded(
        child: !_loaded
            ? WizEmpty(
                Icons.drive_file_rename_outline_rounded,
                'Rename files in bulk',
                _folder.isEmpty
                    ? 'Pick a folder, or type its path after “wiz rename” and press Enter.'
                    : 'Press Enter to load $_folder.',
                action: _loading ? const WizSpinner() : null,
              )
            : visible.isEmpty
                ? WizEmpty(Icons.inbox_outlined, _files.isEmpty ? 'Empty folder' : 'No matches',
                    _files.isEmpty ? 'This folder has no files.' : 'Nothing matches “${widget.query.trim()}”.')
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    itemExtent: _rowHeight,
                    itemCount: visible.length,
                    itemBuilder: (BuildContext context, int index) {
                      final RenamePreview preview = visible[index];
                      final bool changes = preview.changes;
                      return WizRow(
                        selected: index == _selected.clamp(0, visible.length - 1),
                        dimmed: !changes || !preview.isSelected,
                        onTap: () => _select(index, visible.length),
                        onDoubleTap: () => _toggleExcluded(preview.fullPath),
                        child: Row(children: <Widget>[
                          InkWell(
                            canRequestFocus: false,
                            onTap: changes ? () => _toggleExcluded(preview.fullPath) : null,
                            child: Icon(
                              changes && preview.isSelected
                                  ? Icons.check_box_rounded
                                  : Icons.check_box_outline_blank_rounded,
                              size: 15,
                              color: changes && preview.isSelected ? s.accent : s.faint,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(_relative(preview),
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(11.5, color: s.muted)),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Icon(Icons.arrow_forward_rounded, size: 12, color: changes ? s.accent : s.faint),
                          ),
                          Expanded(
                            child: Text(preview.newName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: s.text(11.5,
                                    color: changes ? s.accent : s.faint,
                                    weight: changes ? FontWeight.w600 : FontWeight.w500)),
                          ),
                        ]),
                      );
                    },
                  ),
      ),
    ]);
  }

  /// The old name, prefixed by its subfolder when subfolders are included.
  String _relative(RenamePreview preview) {
    if (!_recursive) return preview.oldName;
    final String path = preview.fullPath;
    return path.toLowerCase().startsWith(_folder.toLowerCase()) ? path.substring(_folder.length + 1) : preview.oldName;
  }
}
