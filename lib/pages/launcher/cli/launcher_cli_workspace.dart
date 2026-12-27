import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../models/classes/saved_maps.dart';
import '../../../models/cli_book_store.dart';
import '../../../models/globals.dart';
import '../../../models/util/cli_command.dart';
import '../../../models/win32/win_utils.dart';
import '../../../platform/file_picker_service.dart';
import '../../../services/cli_sessions/cli_session_service.dart';
import '../../../widgets/cli/cli_console_view.dart';
import '../../../widgets/cli/cli_status_dot.dart';
import '../../../widgets/widgets/windows_scroll.dart';
import '../wizardly/wizardly_kit.dart';

part 'launcher_cli_panes.dart';

/// The `cli ` launcher workspace: the CLI Book's commands with the folders
/// they ran in, and the commands running inside Tabame with their output.
/// The text after `cli ` filters the list; when nothing saved matches, it is
/// offered as a command to run as typed.
class LauncherCliWorkspace extends StatefulWidget {
  const LauncherCliWorkspace({
    super.key,
    required this.query,
    required this.onQueryChanged,
    required this.onSearchRequested,
    required this.onExit,
    this.hasSearchSelection,
    this.isVisible,
    this.store,
    this.sessions,
  });

  /// The text after `cli `.
  final String query;

  /// Replaces the text after `cli ` in the search field.
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onSearchRequested;
  final VoidCallback onExit;

  /// Whether text is selected in the search field, so Ctrl+C copies it
  /// instead of stopping the selected command.
  final bool Function()? hasSearchSelection;

  /// Running timers pause while this reports the launcher is hidden.
  final bool Function()? isVisible;

  /// Defaults to the shared instances; tests pass their own.
  final CliBookStore? store;
  final CliSessionService? sessions;

  @override
  State<LauncherCliWorkspace> createState() => LauncherCliWorkspaceState();
}

enum _EntryKind { session, command, adHoc }

/// One selectable row: a session, a saved command, or the typed command.
class _CliEntry {
  const _CliEntry.session(CliSession this.session)
      : kind = _EntryKind.session,
        item = null,
        category = null,
        command = null;
  const _CliEntry.command(CliBookItem this.item, CliBookCategory this.category)
      : kind = _EntryKind.command,
        session = null,
        command = null;
  const _CliEntry.adHoc(String this.command)
      : kind = _EntryKind.adHoc,
        session = null,
        item = null,
        category = null;

  final _EntryKind kind;
  final CliSession? session;
  final CliBookItem? item;
  final CliBookCategory? category;
  final String? command;

  String get id => switch (kind) {
        _EntryKind.session => 's:${session!.id}',
        _EntryKind.command => 'c:${identityHashCode(item)}',
        _EntryKind.adHoc => 'adhoc',
      };

  /// The command as saved or typed, placeholders included.
  String get template => item?.value ?? command ?? session?.command ?? '';
}

/// A list row: a section heading or an entry.
class _ListRow {
  const _ListRow.header(String this.title, this.count) : entry = null;
  const _ListRow.entry(_CliEntry this.entry)
      : title = null,
        count = null;

  final String? title;
  final int? count;
  final _CliEntry? entry;

  bool get isHeader => entry == null;
  double get height => isHeader ? LauncherCliWorkspaceState._headerExtent : LauncherCliWorkspaceState._rowExtent;
}

/// The command being added or changed.
class _CliEditor {
  _CliEditor({this.item, required String title, required String command, required this.categoryName})
      : title = TextEditingController(text: title),
        command = TextEditingController(text: command);

  /// Null for a new command.
  final CliBookItem? item;
  final TextEditingController title;
  final TextEditingController command;
  final TextEditingController newCategory = TextEditingController();
  final FocusNode titleFocus = FocusNode();
  final FocusNode commandFocus = FocusNode();
  String categoryName;
  bool addingCategory = false;

  void dispose() {
    title.dispose();
    command.dispose();
    newCategory.dispose();
    titleFocus.dispose();
    commandFocus.dispose();
  }
}

class LauncherCliWorkspaceState extends State<LauncherCliWorkspace> {
  static const double _rowExtent = 44;
  static const double _headerExtent = 28;
  static const double _narrowWidth = 600;

  late final CliBookStore _store = widget.store ?? CliBookStore.instance;
  late final CliSessionService _service = widget.sessions ?? CliSessionService.instance;

  final ScrollController _listScroll = ScrollController();
  final TextEditingController _input = TextEditingController();
  final FocusNode _inputFocus = FocusNode();

  /// Values typed for placeholders, per command and name; kept while the
  /// launcher stays open so switching commands does not lose them.
  final Map<String, TextEditingController> _variables = <String, TextEditingController>{};
  final Map<String, FocusNode> _variableFocus = <String, FocusNode>{};

  /// The folder picked for an entry, when it is not the one it ran in last.
  final Map<String, String> _chosenFolder = <String, String>{};

  String? _selectedId;
  bool _detailOpen = false;
  bool _narrow = false;
  _CliEditor? _editor;
  String? _message;
  Timer? _messageTimer;
  bool _noticeDismissed = false;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _store.addListener(_changed);
    _service.addListener(_changed);
    _service.revealVersion.addListener(_takeReveal);
    _takeReveal();
    _syncTicker();
  }

  @override
  void dispose() {
    _store.removeListener(_changed);
    _service.removeListener(_changed);
    _service.revealVersion.removeListener(_takeReveal);
    _ticker?.cancel();
    _messageTimer?.cancel();
    _editor?.dispose();
    for (final TextEditingController controller in _variables.values) {
      controller.dispose();
    }
    for (final FocusNode node in _variableFocus.values) {
      node.dispose();
    }
    _listScroll.dispose();
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    _syncTicker();
  }

  /// setState for the pane builders in the part file.
  void _update(VoidCallback change) {
    if (mounted) setState(change);
  }

  /// Ticks once a second while something runs, for the elapsed times.
  void _syncTicker() {
    final bool running = _service.activeCount.value > 0;
    if (!running) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (widget.isVisible?.call() ?? true) setState(() {});
    });
  }

  void _takeReveal() {
    final CliRevealRequest? request = _service.takeReveal();
    if (request == null) return;
    String? id;
    final int? sessionId = request.sessionId;
    if (sessionId != null && _service.byId(sessionId) != null) id = 's:$sessionId';
    final String? key = request.bookKey;
    if (id == null && key != null) {
      final CliBookItem? item = _store.find(key, request.bookValue ?? '');
      if (item != null) id = 'c:${identityHashCode(item)}';
    }
    if (id == null) return;
    final String selected = id;
    void apply() {
      if (!mounted) return;
      setState(() {
        _selectedId = selected;
        _detailOpen = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
    }

    if (mounted) {
      apply();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => apply());
    }
  }

  // ── Entries ───────────────────────────────────────────────────────────────

  List<String> get _tokens =>
      widget.query.toLowerCase().split(RegExp(r'\s+')).where((String token) => token.isNotEmpty).toList();

  static bool _matches(List<String> tokens, String haystack) {
    final String lower = haystack.toLowerCase();
    return tokens.every(lower.contains);
  }

  List<_ListRow> _computeRows() {
    final List<String> tokens = _tokens;
    final String typed = widget.query.trim();
    final List<_ListRow> rows = <_ListRow>[];

    final List<CliSession> sessions = _service.sessions
        .where((CliSession session) =>
            _matches(tokens, '${session.title} ${session.command} ${session.folder} ${session.statusLabel}'))
        .toList();

    final List<(CliBookCategory, List<CliBookItem>)> groups = <(CliBookCategory, List<CliBookItem>)>[];
    bool typedIsSaved = false;
    for (final CliBookCategory category in _store.categories) {
      final List<CliBookItem> items = category.items
          .where((CliBookItem item) =>
              item.value.trim().isNotEmpty && _matches(tokens, '${item.key} ${item.value} ${category.name}'))
          .toList();
      if (category.items.any((CliBookItem item) => item.value.trim() == typed)) typedIsSaved = true;
      if (items.isNotEmpty) groups.add((category, items));
    }

    final bool offerTyped = typed.isNotEmpty && !typedIsSaved;
    final bool typedFirst = offerTyped && sessions.isEmpty && groups.isEmpty;
    if (typedFirst) {
      rows.add(const _ListRow.header('Run', null));
      rows.add(_ListRow.entry(_CliEntry.adHoc(typed)));
    }
    if (sessions.isNotEmpty) {
      rows.add(_ListRow.header('Running in Tabame', sessions.length));
      rows.addAll(sessions.map((CliSession session) => _ListRow.entry(_CliEntry.session(session))));
    }
    for (final (CliBookCategory category, List<CliBookItem> items) in groups) {
      rows.add(_ListRow.header(category.name.trim().isEmpty ? 'Commands' : category.name, items.length));
      rows.addAll(items.map((CliBookItem item) => _ListRow.entry(_CliEntry.command(item, category))));
    }
    if (offerTyped && !typedFirst) {
      rows.add(const _ListRow.header('Run as typed', null));
      rows.add(_ListRow.entry(_CliEntry.adHoc(typed)));
    }
    return rows;
  }

  List<_CliEntry> _entriesOf(List<_ListRow> rows) =>
      <_CliEntry>[for (final _ListRow row in rows) if (row.entry != null) row.entry!];

  _CliEntry? _selectedIn(List<_CliEntry> entries) {
    if (entries.isEmpty) return null;
    for (final _CliEntry entry in entries) {
      if (entry.id == _selectedId) return entry;
    }
    return entries.first;
  }

  _CliEntry? get _selected => _selectedIn(_entriesOf(_computeRows()));

  /// The folder the selected command would run in.
  @visibleForTesting
  String? get debugSelectedFolder {
    final _CliEntry? entry = _selected;
    return entry == null || entry.session != null ? null : _folderFor(entry);
  }

  /// What the selected row is: `session`, `command` or `adHoc`.
  @visibleForTesting
  String? get debugSelectedKind => _selected?.kind.name;

  void _select(_CliEntry entry, {bool openDetail = false}) {
    setState(() {
      _selectedId = entry.id;
      if (openDetail) _detailOpen = true;
    });
  }

  void _move(int delta) {
    final List<_ListRow> rows = _computeRows();
    final List<_CliEntry> entries = _entriesOf(rows);
    if (entries.isEmpty) return;
    final _CliEntry? current = _selectedIn(entries);
    final int index = current == null ? 0 : entries.indexWhere((_CliEntry entry) => entry.id == current.id);
    final _CliEntry next = entries[stepWizardlyIndex(index, delta, entries.length)];
    setState(() => _selectedId = next.id);
    _scrollToSelected();
  }

  void _scrollToSelected() {
    if (!_listScroll.hasClients) return;
    final List<_ListRow> rows = _computeRows();
    final _CliEntry? selected = _selectedIn(_entriesOf(rows));
    if (selected == null) return;
    double offset = 0;
    double height = _rowExtent;
    for (final _ListRow row in rows) {
      if (row.entry?.id == selected.id) {
        height = row.height;
        break;
      }
      offset += row.height;
    }
    final ScrollPosition position = _listScroll.position;
    // Keep the section heading above the first row of a section in view.
    final double top = (offset - _headerExtent).clamp(0, position.maxScrollExtent);
    if (top < position.pixels) {
      _listScroll.jumpTo(top);
    } else if (offset + height > position.pixels + position.viewportDimension) {
      _listScroll.jumpTo((offset + height - position.viewportDimension + 6).clamp(0, position.maxScrollExtent));
    }
  }

  // ── Placeholders and folders ──────────────────────────────────────────────

  String _variableKey(_CliEntry entry, String name) => '${entry.id}|$name';

  TextEditingController _variableController(_CliEntry entry, String name) =>
      _variables.putIfAbsent(_variableKey(entry, name), TextEditingController.new);

  FocusNode _variableFocusNode(_CliEntry entry, String name) =>
      _variableFocus.putIfAbsent(_variableKey(entry, name), FocusNode.new);

  /// The folders to offer for [entry]: where it ran before, then where other
  /// commands ran.
  ({List<String> own, List<String> others}) _folderOptions(_CliEntry entry) {
    final List<String> own = entry.item?.recentFolders ?? const <String>[];
    final List<String> others = _store.recentFolders
        .where((String folder) => !own.any((String mine) => sameCliFolder(mine, folder)))
        .take(entry.item == null ? 8 : 4)
        .toList();
    return (own: own, others: others);
  }

  /// Every folder offered for [entry], in the order Ctrl+1…9 picks them: a
  /// folder just browsed to, its own folders, other recent folders. Never
  /// empty: the home folder stands in when nothing ran anywhere yet.
  List<String> _allFolders(_CliEntry entry) {
    final ({List<String> own, List<String> others}) options = _folderOptions(entry);
    final List<String> folders = <String>[...options.own, ...options.others];
    final String? chosen = _chosenFolder[entry.id];
    if (chosen != null && !folders.any((String folder) => sameCliFolder(folder, chosen))) folders.insert(0, chosen);
    if (folders.isEmpty) folders.add(normalizeCliFolder(cliHomeFolder()));
    return folders;
  }

  /// The folder [entry] runs in next: the one picked, else where it ran last,
  /// else the home folder.
  String _folderFor(_CliEntry entry) => _chosenFolder[entry.id] ?? _allFolders(entry).first;

  void _chooseFolder(_CliEntry entry, String folder) => setState(() => _chosenFolder[entry.id] = folder);

  void _chooseFolderAt(_CliEntry entry, int index) {
    final List<String> folders = _allFolders(entry);
    if (index < folders.length) _chooseFolder(entry, folders[index]);
  }

  Future<void> _browseFolder(_CliEntry entry) async {
    if (!FilePickerService.instance.isAvailable) {
      _showMessage(FilePickerService.instance.unavailableReason);
      return;
    }
    final String current = _folderFor(entry);
    final Directory? directory = await (DirectoryPicker()
          ..title = 'Run in folder'
          ..initialDirectory = Directory(current).existsSync() ? current : null)
        .getDirectoryAsync();
    if (directory == null || !mounted) return;
    _chooseFolder(entry, normalizeCliFolder(directory.path));
    widget.onSearchRequested();
  }

  Future<void> _forgetFolder(_CliEntry entry, String folder) async {
    final CliBookItem? item = entry.item;
    if (item != null && item.recentFolders.any((String mine) => sameCliFolder(mine, folder))) {
      await _store.forgetItemFolder(item, folder);
    } else {
      await _store.forgetRecentFolder(folder);
    }
    final String? chosen = _chosenFolder[entry.id];
    if (chosen != null && sameCliFolder(chosen, folder)) _chosenFolder.remove(entry.id);
    if (mounted) setState(() {});
  }

  Future<void> _pickVariablePath(_CliEntry entry, String name, {required bool folder}) async {
    if (!FilePickerService.instance.isAvailable) {
      _showMessage(FilePickerService.instance.unavailableReason);
      return;
    }
    final String? path = folder
        ? (await (DirectoryPicker()..title = 'Pick a folder for $name').getDirectoryAsync())?.path
        : (await (OpenFilePicker()
                  ..title = 'Pick a file for $name'
                  ..filterSpecification = <String, String>{'All Files': '*.*'})
                .getFileAsync())
            ?.path;
    if (path == null || !mounted) return;
    setState(() => _variableController(entry, name).text = path);
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  void _showMessage(String message, {bool brief = false}) {
    if (!mounted) return;
    _messageTimer?.cancel();
    setState(() => _message = message);
    if (brief) {
      _messageTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _message = null);
      });
    }
  }

  /// The command [entry] runs, placeholders filled in, or null after moving
  /// focus to a placeholder that still needs a value.
  String? _resolve(_CliEntry entry) {
    final String template = entry.template;
    final List<String> names = entry.kind == _EntryKind.command ? cliCommandVariables(template) : const <String>[];
    for (final String name in names) {
      if (_variableController(entry, name).text.trim().isNotEmpty) continue;
      setState(() {
        _selectedId = entry.id;
        _detailOpen = true;
      });
      _showMessage('Fill in “$name” first.', brief: true);
      WidgetsBinding.instance.addPostFrameCallback((_) => _variableFocusNode(entry, name).requestFocus());
      return null;
    }
    final String command = names.isEmpty
        ? template
        : resolveCliCommand(template, <String, String>{
            for (final String name in names) name: _variableController(entry, name).text.trim(),
          });
    return command.trim().isEmpty ? null : command;
  }

  /// Runs [entry] inside Tabame, or in a terminal window.
  void _run(_CliEntry entry, {bool terminal = false}) {
    final String? command = _resolve(entry);
    if (command == null) return;
    final String folder = _folderFor(entry);
    if (!Directory(folder).existsSync()) {
      _showMessage('Folder not found: $folder');
      return;
    }
    unawaited(_store.recordFolder(folder, item: entry.item));
    _chosenFolder.remove(entry.id);
    if (terminal) {
      unawaited(WinUtils.runPowerShellDetachedVisible(command, workingDirectory: folder, keepOpen: true));
      return;
    }
    final CliSession session = _service.run(command, folder: folder, title: entry.item?.key, item: entry.item);
    setState(() {
      _selectedId = 's:${session.id}';
      _detailOpen = true;
      _message = null;
    });
    if (widget.query.trim().isNotEmpty) widget.onQueryChanged('');
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
  }

  void _copy(String text, String what) {
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    _showMessage('Copied $what.', brief: true);
  }

  void _openFolder(String folder) {
    if (Directory(folder).existsSync()) WinUtils.open(folder, parseParamaters: false);
  }

  void _closeSession(CliSession session) {
    final List<_CliEntry> entries = _entriesOf(_computeRows());
    final int index = entries.indexWhere((_CliEntry entry) => entry.session == session);
    _service.close(session);
    if (_selectedId == 's:${session.id}' && !session.isActive) {
      final List<_CliEntry> rest = entries.where((_CliEntry entry) => entry.session != session).toList();
      setState(() {
        _selectedId = rest.isEmpty ? null : rest[index.clamp(0, rest.length - 1)].id;
        if (_narrow) _detailOpen = false;
      });
    }
  }

  void _sendInput(CliSession session) {
    final String text = _input.text;
    if (!_service.sendInput(session, text)) {
      _showMessage('The command is no longer running.', brief: true);
      return;
    }
    _input.clear();
    _inputFocus.requestFocus();
  }

  // ── Editor ────────────────────────────────────────────────────────────────

  void _newCommand({String command = ''}) {
    final List<CliBookCategory> categories = _store.categories;
    final _CliEntry? selected = _selected;
    _editor?.dispose();
    setState(() {
      _editor = _CliEditor(
        title: '',
        command: command,
        categoryName: selected?.category?.name ?? (categories.isEmpty ? 'General' : categories.first.name),
      );
      _detailOpen = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _editor?.titleFocus.requestFocus());
  }

  void _editCommand(_CliEntry entry) {
    final CliBookItem? item = entry.item;
    if (item == null) return;
    _editor?.dispose();
    setState(() {
      _editor = _CliEditor(
        item: item,
        title: item.key,
        command: item.value,
        categoryName: entry.category?.name ?? 'General',
      );
      _detailOpen = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _editor?.commandFocus.requestFocus());
  }

  void _closeEditor() {
    _editor?.dispose();
    setState(() => _editor = null);
    widget.onSearchRequested();
  }

  void _saveEditor() {
    final _CliEditor? editor = _editor;
    if (editor == null) return;
    final String command = editor.command.text.trim();
    if (command.isEmpty) {
      _showMessage('Type the command to save.', brief: true);
      editor.commandFocus.requestFocus();
      return;
    }
    final String title = editor.title.text.trim().isEmpty ? _defaultTitle(command) : editor.title.text.trim();
    String categoryName = (editor.addingCategory ? editor.newCategory.text : editor.categoryName).trim();
    if (categoryName.isEmpty) categoryName = 'General';

    final List<CliBookCategory> categories = _store.categories;
    CliBookCategory? category;
    for (final CliBookCategory existing in categories) {
      if (existing.name.toLowerCase() == categoryName.toLowerCase()) category = existing;
    }
    if (category == null) {
      category = CliBookCategory(name: categoryName, items: <CliBookItem>[]);
      categories.add(category);
    }

    CliBookItem? item = editor.item;
    if (item != null) {
      item.key = title;
      item.value = command;
      final CliBookCategory? current = _store.categoryOf(item);
      if (current != category) {
        current?.items.remove(item);
        category.items.add(item);
      }
    } else {
      item = CliBookItem(key: title, value: command);
      category.items.add(item);
    }
    unawaited(_store.save());
    editor.dispose();
    setState(() {
      _editor = null;
      _selectedId = 'c:${identityHashCode(item)}';
    });
    if (widget.query.trim().isNotEmpty) widget.onQueryChanged('');
    widget.onSearchRequested();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
  }

  void _deleteEditedCommand() {
    final CliBookItem? item = _editor?.item;
    if (item == null) return;
    _store.categoryOf(item)?.items.remove(item);
    unawaited(_store.save());
    _editor?.dispose();
    setState(() {
      _editor = null;
      _selectedId = null;
      if (_narrow) _detailOpen = false;
    });
    widget.onSearchRequested();
  }

  static String _defaultTitle(String command) {
    final String first = command.split(RegExp(r'\r?\n')).first.trim();
    return first.length > 40 ? '${first.substring(0, 39)}…' : first;
  }

  // ── Launcher hooks ────────────────────────────────────────────────────────

  /// Enter in the search field.
  void submit() {
    if (_editor != null) {
      _saveEditor();
      return;
    }
    final _CliEntry? entry = _selected;
    if (entry == null) {
      if (widget.query.trim().isEmpty) _newCommand();
      return;
    }
    _primary(entry);
  }

  void _primary(_CliEntry entry) {
    final CliSession? session = entry.session;
    if (session == null) {
      _run(entry);
      return;
    }
    if (session.isActive) {
      setState(() => _detailOpen = true);
      WidgetsBinding.instance.addPostFrameCallback((_) => _inputFocus.requestFocus());
    } else {
      _service.restart(session);
      setState(() => _detailOpen = true);
    }
  }

  void navigateBack() {
    if (_message != null) {
      _messageTimer?.cancel();
      setState(() => _message = null);
      return;
    }
    if (_editor != null) {
      _closeEditor();
      return;
    }
    if (_narrow && _detailOpen) {
      setState(() => _detailOpen = false);
      return;
    }
    if (widget.query.trim().isNotEmpty) {
      widget.onQueryChanged('');
      return;
    }
    widget.onExit();
  }

  KeyEventResult handleSearchKey(KeyEvent event) {
    if (!isWizardlyKeyDown(event)) return KeyEventResult.ignored;
    final LogicalKeyboardKey key = event.logicalKey;
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final bool control = keyboard.isControlPressed && !keyboard.isAltPressed;
    final bool shift = keyboard.isShiftPressed;
    final bool down = event is KeyDownEvent;

    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack || key == LogicalKeyboardKey.goBack) {
      if (down) navigateBack();
      return KeyEventResult.handled;
    }
    if (_editor != null) {
      if (control && (key == LogicalKeyboardKey.keyS || key == LogicalKeyboardKey.enter)) {
        if (down) _saveEditor();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      _move(key == LogicalKeyboardKey.arrowUp ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp || key == LogicalKeyboardKey.pageDown) {
      _move(key == LogicalKeyboardKey.pageUp ? -8 : 8);
      return KeyEventResult.handled;
    }

    final _CliEntry? entry = _selected;
    final CliSession? session = entry?.session;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (!down) return KeyEventResult.handled;
      if (shift && entry != null && session == null) {
        _run(entry, terminal: true);
      } else {
        submit();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab && !control) {
      if (down && entry != null) _focusFirstField(entry);
      return KeyEventResult.handled;
    }
    if (!control) return KeyEventResult.ignored;

    const List<LogicalKeyboardKey> digits = <LogicalKeyboardKey>[
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
      LogicalKeyboardKey.digit9,
    ];
    final int digit = digits.indexOf(key);
    if (digit >= 0 && entry != null && session == null) {
      if (down) _chooseFolderAt(entry, digit);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyC) {
      if (shift) {
        if (down && entry != null) {
          session != null ? _copy(session.output.plainText, 'the output') : _copy(entry.template, 'the command');
        }
        return KeyEventResult.handled;
      }
      // Ctrl+C with text selected in the search field copies it.
      if (widget.hasSearchSelection?.call() ?? false) return KeyEventResult.ignored;
      if (session != null && session.isActive) {
        if (down) _service.stop(session);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.keyR && session != null) {
      if (down) _service.restart(session);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyL && session != null) {
      if (down) _service.clearOutput(session);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyW && session != null) {
      if (down) _closeSession(session);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyB && entry != null && session == null) {
      if (down) unawaited(_browseFolder(entry));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyN) {
      if (down) _newCommand(command: entry?.kind == _EntryKind.adHoc ? entry!.template : '');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyE && entry?.item != null) {
      if (down) _editCommand(entry!);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _focusFirstField(_CliEntry entry) {
    setState(() => _detailOpen = true);
    final CliSession? session = entry.session;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (session != null) {
        if (session.isActive) _inputFocus.requestFocus();
        return;
      }
      final List<String> names =
          entry.kind == _EntryKind.command ? cliCommandVariables(entry.template) : const <String>[];
      if (names.isNotEmpty) _variableFocusNode(entry, names.first).requestFocus();
    });
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final List<_ListRow> rows = _computeRows();
    final List<_CliEntry> entries = _entriesOf(rows);
    final _CliEntry? selected = _selectedIn(entries);
    return WizardlyScope(
      focusSearch: widget.onSearchRequested,
      showMessage: _showMessage,
      setToolQuery: widget.onQueryChanged,
      child: LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
        _narrow = constraints.maxWidth < _narrowWidth;
        final bool showDetailOnly = _narrow && (_detailOpen || _editor != null) && (selected != null || _editor != null);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          _buildTopBar(),
          if (Globals.isStandaloneLauncher && !_noticeDismissed)
            WizNotice(
              'Commands started here stop when this launcher window closes. Open the launcher from the QuickMenu to keep them running.',
              action: WizIconButton(Icons.close_rounded, 'Dismiss', () => setState(() => _noticeDismissed = true),
                  size: 15),
            ),
          if (_message != null)
            WizNotice(
              _message!,
              action: WizIconButton(Icons.close_rounded, 'Dismiss', () => setState(() => _message = null), size: 15),
            ),
          Expanded(
            child: _narrow
                ? (showDetailOnly ? _buildDetail(selected) : _buildList(rows, selected))
                : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                    SizedBox(
                      width: (constraints.maxWidth * 0.42).clamp(250.0, 340.0),
                      child: _buildList(rows, selected),
                    ),
                    VerticalDivider(width: 1, thickness: 1, color: WizStyle.of(context).line),
                    Expanded(child: _buildDetail(selected)),
                  ]),
          ),
          WizHints(_hintsFor(selected)),
        ]);
      }),
    );
  }

  List<(String, String)> _hintsFor(_CliEntry? entry) {
    if (_editor != null) return const <(String, String)>[('Ctrl+S', 'Save'), ('Esc', 'Cancel')];
    final CliSession? session = entry?.session;
    if (session != null) {
      return session.isActive
          ? const <(String, String)>[
              ('Enter', 'Type input'),
              ('Ctrl+C', 'Stop'),
              ('Ctrl+R', 'Restart'),
              ('Ctrl+L', 'Clear'),
              ('Ctrl+Shift+C', 'Copy output'),
              ('Esc', 'Back'),
            ]
          : const <(String, String)>[
              ('Enter', 'Run again'),
              ('Ctrl+W', 'Close'),
              ('Ctrl+L', 'Clear'),
              ('Ctrl+Shift+C', 'Copy output'),
              ('Esc', 'Back'),
            ];
    }
    if (entry == null) return const <(String, String)>[('Ctrl+N', 'New command'), ('Esc', 'Exit')];
    return <(String, String)>[
      ('Enter', 'Run in Tabame'),
      ('Shift+Enter', 'Terminal window'),
      ('Ctrl+1…9', 'Folder'),
      ('Ctrl+B', 'Browse'),
      if (entry.item != null) ('Ctrl+E', 'Edit') else ('Ctrl+N', 'Save'),
      ('↑↓', 'Select'),
      ('Esc', 'Back'),
    ];
  }

  Widget _buildTopBar() {
    final WizStyle s = WizStyle.of(context);
    final int running = _service.activeCount.value;
    final int commands = _store.items.length;
    return Container(
      height: 40,
      padding: const EdgeInsets.only(left: 12, right: 6),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: s.line))),
      child: Row(children: <Widget>[
        Icon(Icons.terminal_rounded, size: 17, color: s.accent),
        const SizedBox(width: 7),
        Text('CLI Book', style: s.text(13.5, weight: FontWeight.w700)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            <String>[
              '$commands command${commands == 1 ? '' : 's'}',
              if (running > 0) '$running running',
            ].join('  ·  '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: s.text(11, color: s.muted, tabular: true),
          ),
        ),
        WizButton('New', Icons.add_rounded, () => _newCommand(), quiet: true, tooltip: 'New command · Ctrl+N'),
        const SizedBox(width: 4),
        WizIconButton(Icons.close_rounded, 'Back to launcher', widget.onExit),
      ]),
    );
  }

  Widget _buildList(List<_ListRow> rows, _CliEntry? selected) {
    if (rows.isEmpty) {
      return widget.query.trim().isEmpty
          ? WizEmpty(
              Icons.terminal_rounded,
              'No saved commands yet',
              'Save commands you run often, such as “bun run dev”, then run them in any folder without opening a terminal.',
              action: WizButton('New command', Icons.add_rounded, () => _newCommand()),
            )
          : const WizEmpty(Icons.search_off_rounded, 'Nothing matches', 'Try another word.');
    }
    return ListView.builder(
      controller: _listScroll,
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: rows.length,
      itemBuilder: (BuildContext context, int index) {
        final _ListRow row = rows[index];
        if (row.isHeader) return _buildHeaderRow(row);
        final _CliEntry entry = row.entry!;
        return SizedBox(
          height: _rowExtent,
          child: WizRow(
            selected: entry.id == selected?.id,
            onTap: () {
              _select(entry, openDetail: true);
              widget.onSearchRequested();
            },
            onDoubleTap: () => _primary(entry),
            child: switch (entry.kind) {
              _EntryKind.session => _buildSessionRow(entry.session!),
              _EntryKind.command => _buildCommandRow(entry),
              _EntryKind.adHoc => _buildAdHocRow(entry),
            },
          ),
        );
      },
    );
  }

  Widget _buildHeaderRow(_ListRow row) {
    final WizStyle s = WizStyle.of(context);
    return SizedBox(
      height: _headerExtent,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(15, 10, 14, 0),
        child: Row(children: <Widget>[
          Expanded(
            child: Text(row.title!.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: s.label),
          ),
          if (row.count != null) Text('${row.count}', style: s.text(10, color: s.faint, tabular: true)),
        ]),
      ),
    );
  }

  Widget _buildSessionRow(CliSession session) {
    final WizStyle s = WizStyle.of(context);
    return Row(children: <Widget>[
      SizedBox(width: 18, child: Center(child: CliStatusDot(session: session))),
      const SizedBox(width: 6),
      Expanded(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text(session.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(12, weight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(
            '${cliFolderLabel(session.folder)}  ·  ${session.statusLabel}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: s.text(10.5, color: s.muted),
          ),
        ]),
      ),
      const SizedBox(width: 6),
      Text(formatCliDuration(session.elapsed), style: s.text(10.5, color: s.faint, tabular: true)),
    ]);
  }

  Widget _buildCommandRow(_CliEntry entry) {
    final WizStyle s = WizStyle.of(context);
    final CliBookItem item = entry.item!;
    final int running = _service.sessionsFor(item).where((CliSession session) => session.isActive).length;
    return Row(children: <Widget>[
      SizedBox(width: 18, child: Icon(Icons.chevron_right_rounded, size: 15, color: s.faint)),
      const SizedBox(width: 6),
      Expanded(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text(item.key.trim().isEmpty ? item.value : item.key,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(12, weight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(item.value.replaceAll(RegExp(r'\s*\r?\n\s*'), '  ⏎ '),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(10.5, color: s.muted, mono: true)),
        ]),
      ),
      if (running > 0) ...<Widget>[
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: WizStyle.success.withValues(alpha: 0.45)),
          ),
          child: Text('$running running',
              style: s.text(9.5, color: WizStyle.success, weight: FontWeight.w600, tabular: true)),
        ),
      ],
    ]);
  }

  Widget _buildAdHocRow(_CliEntry entry) {
    final WizStyle s = WizStyle.of(context);
    return Row(children: <Widget>[
      SizedBox(width: 18, child: Icon(Icons.keyboard_return_rounded, size: 14, color: s.accent)),
      const SizedBox(width: 6),
      Expanded(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text(entry.template, maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(12, weight: FontWeight.w600, mono: true)),
          const SizedBox(height: 2),
          Text('Run in ${cliFolderDisplay(_folderFor(entry))}',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(10.5, color: s.muted)),
        ]),
      ),
    ]);
  }
}
