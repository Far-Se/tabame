import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../models/classes/boxes.dart';
import '../../../models/classes/saved_maps.dart';
import '../../../models/cli_book_store.dart';
import '../../../models/globals.dart';
import '../../../models/settings.dart';
import '../../../models/util/cli_command.dart';
import '../../../models/win32/win_utils.dart';
import '../../../platform/file_picker_service.dart';
import '../../../services/cli_sessions/cli_session_service.dart';
import '../../cli/cli_console_view.dart';
import '../../cli/cli_status_dot.dart';
import '../../widgets/modal_button.dart';
import '../../widgets/mouse_scroll_widget.dart';
import '../../widgets/panel_header.dart';

class CliBookButton extends StatelessWidget {
  const CliBookButton({super.key});
  @override
  Widget build(BuildContext context) {
    return ModalButton(actionName: "Cli Book", icon: const _CliBookIcon(), child: () => const CliBookWidget());
  }
}

/// The terminal icon, with a dot while commands run inside Tabame.
class _CliBookIcon extends StatelessWidget {
  const _CliBookIcon();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: CliSessionService.instance.activeCount,
      child: const Icon(Icons.terminal_rounded),
      builder: (BuildContext context, int running, Widget? icon) {
        if (running == 0) return icon!;
        return Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: <Widget>[
          icon!,
          Positioned(
            right: -1,
            top: -1,
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: CliStatusDot.running,
                border: Border.all(color: Theme.of(context).colorScheme.surface, width: 1),
              ),
            ),
          ),
        ]);
      },
    );
  }
}

class CliBookWidget extends StatefulWidget {
  const CliBookWidget({super.key});
  @override
  CliBookWidgetState createState() => CliBookWidgetState();
}

class CliBookWidgetState extends State<CliBookWidget> {
  final CliBookStore _store = CliBookStore.instance;
  final CliSessionService _service = CliSessionService.instance;

  List<CliBookCategory> get cliBook => _store.categories;

  TextEditingController titleController = TextEditingController();
  TextEditingController messageController = TextEditingController();
  TextEditingController categoryNameController = TextEditingController();
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _inputFocus = FocusNode();

  int categorySelected = -1;
  int memoSelected = -1;
  int runCategorySelected = -1;
  int runSelected = -1;
  int renamingCategoryIndex = -1;
  bool isReordering = false;
  final Map<String, TextEditingController> _variableControllers = <String, TextEditingController>{};

  /// The folder picked in the run view, when it is not the one used last.
  String? _runFolder;

  /// The session whose output is shown.
  CliSession? _console;
  String? _notice;
  Timer? _noticeTimer;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _store.addListener(_changed);
    _service.addListener(_changed);
    _syncTicker();
  }

  @override
  void dispose() {
    _store.removeListener(_changed);
    _service.removeListener(_changed);
    _ticker?.cancel();
    _noticeTimer?.cancel();
    _disposeVariableControllers();
    titleController.dispose();
    messageController.dispose();
    categoryNameController.dispose();
    _inputController.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final CliSession? console = _console;
    if (console != null && !_service.sessions.contains(console)) _console = null;
    setState(() {});
    _syncTicker();
  }

  /// Refreshes elapsed times once a second while something runs.
  void _syncTicker() {
    if (_service.activeCount.value == 0) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void _save() => unawaited(_store.save());

  void _showNotice(String message) {
    _noticeTimer?.cancel();
    setState(() => _notice = message);
    _noticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  void _disposeVariableControllers() {
    for (final TextEditingController controller in _variableControllers.values) {
      controller.dispose();
    }
    _variableControllers.clear();
  }

  // ── Modes ─────────────────────────────────────────────────────────────────

  void _openEditor(int catIdx, int itemIdx) {
    runSelected = -1;
    runCategorySelected = -1;
    _console = null;
    _disposeVariableControllers();
    categorySelected = catIdx;
    memoSelected = itemIdx;
    titleController.text = cliBook[categorySelected].items[memoSelected].key;
    messageController.text = cliBook[categorySelected].items[memoSelected].value;
    setState(() {});
  }

  void _closeEditor() {
    titleController.clear();
    messageController.clear();
    if (categorySelected != -1 && memoSelected != -1) {
      if (cliBook[categorySelected].items[memoSelected].key.isEmpty) {
        cliBook[categorySelected].items.removeAt(memoSelected);
        _save();
      }
    }
    categorySelected = -1;
    memoSelected = -1;
  }

  void _openRunView(int catIdx, int itemIdx) {
    memoSelected = -1;
    categorySelected = -1;
    _console = null;
    titleController.clear();
    messageController.clear();
    _disposeVariableControllers();
    runCategorySelected = catIdx;
    runSelected = itemIdx;
    _runFolder = null;

    final String command = cliBook[runCategorySelected].items[runSelected].value;
    for (final String variable in cliCommandVariables(command)) {
      _variableControllers[variable] = TextEditingController();
    }

    setState(() {});
  }

  void _closeRunView() {
    runSelected = -1;
    runCategorySelected = -1;
    _runFolder = null;
    _disposeVariableControllers();
    setState(() {});
  }

  void _openConsole(CliSession session) {
    if (categorySelected != -1) _closeEditor();
    runSelected = -1;
    runCategorySelected = -1;
    _disposeVariableControllers();
    setState(() => _console = session);
  }

  void _closeConsole() => setState(() => _console = null);

  /// Shows the `cli ` launcher workspace, on [session] or [item] when given.
  void _openInLauncher({CliSession? session, CliBookItem? item}) {
    _service.reveal(session: session, item: item);
    Navigator.of(context).maybePop();
    user.launcherSearchText = '';
    Globals.quickMenuPage = QuickMenuPage.launcher;
    Globals.replaceLauncherSearchInput('cli ');
    QuickMenuFunctions.refreshQuickMenu();
  }

  // ── Running ───────────────────────────────────────────────────────────────

  String _resolveVariables(String command) => resolveCliCommand(command, <String, String>{
        for (final MapEntry<String, TextEditingController> entry in _variableControllers.entries)
          entry.key: entry.value.text,
      });

  /// Folders offered in the run view: a folder just browsed to, the command's
  /// own folders, then a few where other commands ran.
  List<String> _runFolders(CliBookItem item) {
    final List<String> own = item.recentFolders;
    final List<String> folders = <String>[
      ...own,
      ..._store.recentFolders.where((String folder) => !own.any((String mine) => sameCliFolder(mine, folder))).take(3),
    ];
    final String? picked = _runFolder;
    if (picked != null && !folders.any((String folder) => sameCliFolder(folder, picked))) folders.insert(0, picked);
    if (folders.isEmpty) folders.add(normalizeCliFolder(cliHomeFolder()));
    return folders;
  }

  String _currentRunFolder(CliBookItem item) => _runFolder ?? _runFolders(item).first;

  /// ▶ on a row: runs inside Tabame in the folder used last, or opens the run
  /// view when the command needs values first.
  void _quickRun(int catIdx, int itemIdx) {
    final CliBookItem item = cliBook[catIdx].items[itemIdx];
    if (item.value.trim().isEmpty || cliCommandVariables(item.value).isNotEmpty) {
      _openRunView(catIdx, itemIdx);
      return;
    }
    _runInTabame(item, item.value, item.lastFolder.isEmpty ? cliHomeFolder() : item.lastFolder);
  }

  void _runInTabame(CliBookItem item, String command, String folder) {
    final String runFolder = normalizeCliFolder(folder);
    if (command.trim().isEmpty) return;
    if (!Directory(runFolder).existsSync()) {
      _showNotice('Folder not found: $runFolder');
      return;
    }
    unawaited(_store.recordFolder(runFolder, item: item));
    _openConsole(_service.run(command, folder: runFolder, title: item.key, item: item));
  }

  void _runInTerminal(CliBookItem item, String command, String folder) {
    final String runFolder = normalizeCliFolder(folder);
    if (command.trim().isEmpty) return;
    if (!Directory(runFolder).existsSync()) {
      _showNotice('Folder not found: $runFolder');
      return;
    }
    unawaited(_store.recordFolder(runFolder, item: item));
    WinUtils.runPowerShellDetachedVisible(command, workingDirectory: runFolder, keepOpen: true);
  }

  Future<void> _browseRunFolder(CliBookItem item) async {
    if (!FilePickerService.instance.isAvailable) {
      _showNotice(FilePickerService.instance.unavailableReason);
      return;
    }
    final String current = _currentRunFolder(item);
    final Directory? dir = await (DirectoryPicker()
          ..title = 'Run in folder'
          ..initialDirectory = Directory(current).existsSync() ? current : null)
        .getDirectoryAsync();
    if (dir == null || dir.path.isEmpty || !mounted) return;
    setState(() => _runFolder = normalizeCliFolder(dir.path));
  }

  Future<void> _forgetRunFolder(CliBookItem item, String folder) async {
    if (item.recentFolders.any((String mine) => sameCliFolder(mine, folder))) {
      await _store.forgetItemFolder(item, folder);
    } else {
      await _store.forgetRecentFolder(folder);
    }
    if (_runFolder != null && sameCliFolder(_runFolder!, folder)) _runFolder = null;
    if (mounted) setState(() {});
  }

  Future<void> _pickVariableFile(String variableName) async {
    final OpenFilePicker file = OpenFilePicker()
      ..filterSpecification = <String, String>{'All Files': '*.*'}
      ..defaultFilterIndex = 0
      ..title = 'Select any file';
    final File? result = await file.getFileAsync();
    if (result == null) return;

    _variableControllers[variableName]?.text = result.path;
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _pickVariableFolder(String variableName) async {
    final DirectoryPicker dirPicker = DirectoryPicker()..title = 'Select any folder';
    final Directory? dir = await dirPicker.getDirectoryAsync();
    if (dir == null || dir.path.isEmpty) return;

    _variableControllers[variableName]?.text = dir.path;
    if (!mounted) return;
    setState(() {});
  }

  void _sendInput(CliSession session) {
    if (!_service.sendInput(session, _inputController.text)) return;
    _inputController.clear();
    _inputFocus.requestFocus();
  }

  // ── Categories ────────────────────────────────────────────────────────────

  void _addCategory() {
    setState(() {
      cliBook.add(CliBookCategory(name: "New Category", items: <CliBookItem>[]));
      renamingCategoryIndex = cliBook.length - 1;
      categoryNameController.text = "New Category";
      isReordering = true; // Show management controls so they can see the input clearly
      _save();
    });
  }

  void _renameCategory(int index) {
    setState(() {
      renamingCategoryIndex = index;
      categoryNameController.text = cliBook[index].name;
    });
  }

  void _saveCategoryName(int index) {
    setState(() {
      cliBook[index].name =
          categoryNameController.text.trim().isEmpty ? "Category" : categoryNameController.text.trim();
      renamingCategoryIndex = -1;
      _save();
    });
  }

  void _deleteCategory(int index) {
    if (cliBook[index].items.isNotEmpty) {
      showDialog(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text("Delete Category?", style: TextStyle(fontSize: 16)),
          content: Text("This will delete the category and all ${cliBook[index].items.length} items inside it."),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(context), child: const Text("Cancel")),
            TextButton(
              onPressed: () {
                setState(() {
                  cliBook.removeAt(index);
                  _save();
                });
                Navigator.pop(context);
              },
              child: const Text("Delete", style: TextStyle(color: Colors.red)),
            ),
          ],
        ),
      );
    } else {
      setState(() {
        cliBook.removeAt(index);
        _save();
      });
    }
  }

  // ── Shared pieces ─────────────────────────────────────────────────────────

  Widget _sectionLabel(String label, {IconData? icon, String? count}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 10, 2, 6),
      child: Row(children: <Widget>[
        if (icon != null) ...<Widget>[Icon(icon, size: 13, color: Design.accent), const SizedBox(width: 6)],
        Text(
          label.toUpperCase(),
          style: TextStyle(
            fontSize: Design.baseFontSize + 0.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: Design.text.withAlpha(200),
          ),
        ),
        if (count != null) ...<Widget>[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(color: Design.accent.withAlpha(28), borderRadius: BorderRadius.circular(99)),
            child: Text(count, style: TextStyle(fontSize: Design.baseFontSize, color: Design.accent)),
          ),
        ],
        const SizedBox(width: 8),
        Expanded(child: Divider(height: 1, color: Design.text.withAlpha(20))),
      ]),
    );
  }

  Widget _smallButton(String label, IconData icon, VoidCallback? onTap,
      {bool primary = false, bool danger = false, String? tooltip}) {
    final Color tone = danger ? CliStatusDot.failed : (primary ? Design.accent : Design.text);
    final Widget button = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: primary || danger ? tone.withAlpha(28) : Design.text.withAlpha(8),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: primary || danger ? tone.withAlpha(80) : Design.text.withAlpha(22)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          Icon(icon, size: 14, color: onTap == null ? tone.withAlpha(90) : tone),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: Design.baseFontSize + 1,
              fontWeight: FontWeight.w600,
              color: onTap == null ? tone.withAlpha(90) : tone,
            ),
          ),
        ]),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }

  Widget _iconAction(IconData icon, String tooltip, VoidCallback? onPressed, {Color? color}) {
    return IconButton(
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon, size: 15),
      color: color ?? Design.text.withAlpha(170),
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      padding: EdgeInsets.zero,
    );
  }

  Widget _backHeader(String title, VoidCallback onBack, {Widget? leading, List<Widget> trailing = const <Widget>[]}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Design.accent.withAlpha(40), width: 1))),
      child: Row(
        children: <Widget>[
          InkWell(
            onTap: onBack,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(color: Design.accent.withAlpha(30), borderRadius: BorderRadius.circular(8)),
              child: Icon(Icons.arrow_back_rounded, size: 14, color: Design.accent),
            ),
          ),
          const SizedBox(width: 12),
          if (leading != null) ...<Widget>[leading, const SizedBox(width: 8)],
          Expanded(
            child: Text(
              title,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Design.text),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ...trailing,
        ],
      ),
    );
  }

  Widget _buildInputDecorationField({
    required TextEditingController controller,
    required String hintText,
    int maxLines = 1,
    int minLines = 1,
    bool mono = false,
    FocusNode? focusNode,
    ValueChanged<String>? onSubmitted,
  }) {
    final Color accent = Design.accent;
    return TextField(
      controller: controller,
      focusNode: focusNode,
      maxLines: maxLines,
      minLines: minLines,
      onSubmitted: onSubmitted,
      style: TextStyle(fontSize: 13, color: Design.text, fontFamily: mono ? 'Consolas' : null),
      decoration: InputDecoration(
        isDense: true,
        hintText: hintText,
        hintStyle: TextStyle(fontSize: 13, color: Design.text.withAlpha(100)),
        filled: true,
        fillColor: accent.withAlpha(10),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: accent.withAlpha(100), width: 1),
        ),
      ),
    );
  }

  // ── Run view ──────────────────────────────────────────────────────────────

  Widget _buildRunView() {
    if (runSelected == -1 || runCategorySelected == -1) return const SizedBox();
    final CliBookItem item = cliBook[runCategorySelected].items[runSelected];
    final List<String> variables = cliCommandVariables(item.value);
    final String resolvedCommand = _resolveVariables(item.value);
    final List<String> folders = _runFolders(item);
    final String current = _currentRunFolder(item);
    final List<CliSession> sessions = _service.sessionsFor(item);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (variables.isNotEmpty) ...<Widget>[
            _sectionLabel('Values', icon: Icons.tune_rounded),
            for (final String variable in variables)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _variableControllers[variable],
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _runInTabame(item, _resolveVariables(item.value), current),
                      style: TextStyle(fontSize: 13, color: Design.text),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: variable,
                        hintStyle: TextStyle(fontSize: 13, color: Design.text.withAlpha(100)),
                        filled: true,
                        fillColor: Design.accent.withAlpha(10),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border:
                            OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                        enabledBorder:
                            OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: Design.accent.withAlpha(100), width: 1),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  _iconAction(Icons.file_open_rounded, 'Pick a file', () => _pickVariableFile(variable)),
                  _iconAction(Icons.folder_open_rounded, 'Pick a folder', () => _pickVariableFolder(variable)),
                ]),
              ),
          ],
          _sectionLabel('Command', icon: Icons.code_rounded),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Design.text.withAlpha(8),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Design.text.withAlpha(16)),
            ),
            child: SelectableText(
              resolvedCommand,
              style: TextStyle(
                fontSize: Design.baseFontSize + 2,
                height: 1.45,
                fontFamily: 'Consolas',
                color: Design.text.withAlpha(210),
              ),
            ),
          ),
          _sectionLabel('Run in', icon: Icons.folder_outlined),
          for (final String folder in folders)
            _FolderRow(
              folder: folder,
              selected: sameCliFolder(folder, current),
              onTap: () => setState(() => _runFolder = folder),
              onForget: item.recentFolders.any((String mine) => sameCliFolder(mine, folder)) ||
                      _store.recentFolders.any((String recent) => sameCliFolder(recent, folder))
                  ? () => unawaited(_forgetRunFolder(item, folder))
                  : null,
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: _smallButton('Browse…', Icons.folder_open_rounded, () => unawaited(_browseRunFolder(item))),
            ),
          ),
          if (sessions.isNotEmpty) ...<Widget>[
            _sectionLabel('Sessions', icon: Icons.play_circle_outline_rounded, count: '${sessions.length}'),
            for (final CliSession session in sessions)
              _SessionRow(session: session, onTap: () => _openConsole(session), showTitle: false),
          ],
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              _iconAction(Icons.edit_rounded, 'Edit', () => _openEditor(runCategorySelected, runSelected)),
              _iconAction(Icons.copy_rounded, 'Copy command',
                  () => Clipboard.setData(ClipboardData(text: resolvedCommand))),
              const Spacer(),
              _smallButton('Terminal', Icons.open_in_new_rounded,
                  () => _runInTerminal(item, resolvedCommand, current),
                  tooltip: 'Run in a PowerShell window'),
              const SizedBox(width: 6),
              _smallButton('Run', Icons.play_arrow_rounded, () => _runInTabame(item, resolvedCommand, current),
                  primary: true, tooltip: 'Run inside Tabame and show its output'),
            ],
          ),
        ],
      ),
    );
  }

  // ── Console ───────────────────────────────────────────────────────────────

  Widget _buildConsoleView(CliSession session) {
    final bool active = session.isActive;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text(
              '> ${session.command.replaceAll(RegExp(r'\s*\r?\n\s*'), '  ⏎ ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: Design.baseFontSize + 1.5, fontFamily: 'Consolas', color: Design.text),
            ),
            const SizedBox(height: 2),
            Text(
              '${cliFolderDisplay(session.folder)}  ·  ${formatCliDuration(session.elapsed)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: Design.baseFontSize + 0.5, color: Design.text.withAlpha(140)),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: Row(children: <Widget>[
            if (active)
              _smallButton(session.status == CliSessionStatus.stopping ? 'Force stop' : 'Stop', Icons.stop_rounded,
                  () => _service.stop(session),
                  danger: true, tooltip: 'Sends Ctrl+C; press again to end it at once')
            else
              _smallButton('Run again', Icons.replay_rounded, () => _service.restart(session), primary: true),
            const SizedBox(width: 2),
            if (active) _iconAction(Icons.restart_alt_rounded, 'Restart', () => _service.restart(session)),
            _iconAction(Icons.cleaning_services_outlined, 'Clear output', () => _service.clearOutput(session)),
            _iconAction(Icons.copy_rounded, 'Copy output',
                () => Clipboard.setData(ClipboardData(text: session.output.plainText))),
            _iconAction(Icons.folder_open_outlined, 'Open folder', () {
              if (Directory(session.folder).existsSync()) WinUtils.open(session.folder, parseParamaters: false);
            }),
            const Spacer(),
            _iconAction(Icons.open_in_full_rounded, 'Open in the launcher', () => _openInLauncher(session: session)),
            _iconAction(Icons.close_rounded, active ? 'Stop and close' : 'Close', () {
              _service.close(session);
              _closeConsole();
            }),
          ]),
        ),
        Container(
          height: 280,
          decoration: BoxDecoration(
            color: Design.text.withAlpha(6),
            border: Border.symmetric(horizontal: BorderSide(color: Design.text.withAlpha(18))),
          ),
          child: CliConsoleView(
            key: ValueKey<int>(session.id),
            session: session,
            accent: Design.accent,
            fontSize: Design.baseFontSize + 1,
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
          ),
        ),
        if (active)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: Row(children: <Widget>[
              Expanded(
                child: _buildInputDecorationField(
                  controller: _inputController,
                  focusNode: _inputFocus,
                  hintText: 'Input for the command, then Enter',
                  mono: true,
                  onSubmitted: (_) => _sendInput(session),
                ),
              ),
              const SizedBox(width: 6),
              _iconAction(Icons.keyboard_return_rounded, 'Send', () => _sendInput(session), color: Design.accent),
            ]),
          )
        else
          const SizedBox(height: 8),
      ],
    );
  }

  // ── List ──────────────────────────────────────────────────────────────────

  Widget _buildSessions() {
    final List<CliSession> sessions = _service.sessions;
    if (sessions.isEmpty) return const SizedBox.shrink();
    final int running = sessions.where((CliSession session) => session.isActive).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        _sectionLabel('In Tabame', icon: Icons.play_circle_outline_rounded, count: '$running/${sessions.length}'),
        for (final CliSession session in sessions)
          _SessionRow(
            session: session,
            onTap: () => _openConsole(session),
            onStop: session.isActive ? () => _service.stop(session) : null,
            onClose: session.isActive ? null : () => _service.close(session),
          ),
      ]),
    );
  }

  Widget _buildCategory(int catIdx) {
    final Color accent = Design.accent;
    final Color onSurface = Design.text;
    final CliBookCategory category = cliBook[catIdx];
    return Column(
      key: ValueKey<String>("cat_${category.name}_$catIdx"),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              setState(() {
                category.isCollapsed = !category.isCollapsed;
                _save();
              });
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
              decoration: BoxDecoration(
                color: accent.withAlpha(15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: accent.withAlpha(25)),
              ),
              child: Row(
                children: <Widget>[
                  if (isReordering)
                    ReorderableDragStartListener(
                      index: catIdx,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Icon(Icons.drag_indicator_rounded, size: 16, color: onSurface.withAlpha(100)),
                      ),
                    ),
                  AnimatedRotation(
                    turns: category.isCollapsed ? -0.25 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: accent),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: renamingCategoryIndex == catIdx
                        ? TextField(
                            controller: categoryNameController,
                            autofocus: true,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                            decoration: const InputDecoration(
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(vertical: 4),
                              border: InputBorder.none,
                            ),
                            onSubmitted: (_) => _saveCategoryName(catIdx),
                            onTapOutside: (_) => _saveCategoryName(catIdx),
                          )
                        : Text(
                            category.name,
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: onSurface),
                          ),
                  ),
                  if (isReordering) ...<Widget>[
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _renameCategory(catIdx),
                      icon: const Icon(Icons.edit_rounded, size: 14),
                      tooltip: "Rename",
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _deleteCategory(catIdx),
                      icon: const Icon(Icons.delete_outline_rounded, size: 14),
                      tooltip: "Delete",
                    ),
                  ],
                  const SizedBox(width: 4),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      category.items.add(CliBookItem(key: "", value: ""));
                      _openEditor(catIdx, category.items.length - 1);
                    },
                    icon: const Icon(Icons.add_rounded, size: 16),
                    tooltip: "Add Item to this category",
                  ),
                ],
              ),
            ),
          ),
        ),
        if (!category.isCollapsed)
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: category.items.length,
              onReorderItem: (int oldIdx, int newIdx) {
                setState(() {
                  if (newIdx > oldIdx) newIdx -= 1;
                  final CliBookItem item = category.items.removeAt(oldIdx);
                  category.items.insert(newIdx, item);
                  _save();
                });
              },
              itemBuilder: (BuildContext context, int itemIdx) {
                final CliBookItem item = category.items[itemIdx];
                return Padding(
                  key: ValueKey<String>("item_${catIdx}_${itemIdx}_${item.key}"),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  child: _CliBookItem(
                    name: item.key,
                    running: _service.sessionsFor(item).where((CliSession session) => session.isActive).length,
                    showDragHandle: isReordering,
                    dragIndex: itemIdx,
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: item.value));
                    },
                    onQuickRun: () => _quickRun(catIdx, itemIdx),
                    onRun: () => _openRunView(catIdx, itemIdx),
                    onEdit: () => _openEditor(catIdx, itemIdx),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildEditorBody() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _buildInputDecorationField(controller: titleController, hintText: "Title"),
          const SizedBox(height: 12),
          _buildInputDecorationField(
            controller: messageController,
            hintText: "Command",
            maxLines: 5,
            minLines: 3,
            mono: true,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Design.accent.withAlpha(10),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Design.accent.withAlpha(30)),
            ),
            child: Text(
              r"Runs in PowerShell. Use ${varName} for values to fill in at run time. Example: git checkout ${branch}",
              style: TextStyle(fontSize: Design.baseFontSize + 2, color: Design.text.withAlpha(160)),
            ),
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () {
              cliBook[categorySelected].items[memoSelected].key = titleController.text;
              cliBook[categorySelected].items[memoSelected].value = messageController.text;
              _save();
              memoSelected = -1;
              categorySelected = -1;
              setState(() {});
            },
            style: Theme.of(context).elevatedButtonTheme.style?.copyWith(
                  backgroundColor: WidgetStateProperty.all(Design.accent),
                  foregroundColor: WidgetStateProperty.all(Colors.white),
                ),
            child: Text("Save Changes",
                style: TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.surface)),
          ),
        ],
      ),
    );
  }

  Widget _buildListBody() {
    if (cliBook.isEmpty && _service.sessions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.terminal_rounded, size: 48, color: Design.text.withAlpha(51)),
              const SizedBox(height: 16),
              Text(
                "No CLI Items",
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Design.text.withAlpha(200)),
              ),
              const SizedBox(height: 8),
              Text(
                "Save commands you run often, then run them in any folder – inside Tabame or in a terminal window.",
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: Design.baseFontSize + 2, color: Design.text.withAlpha(128)),
              ),
            ],
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: <Widget>[
      _buildSessions(),
      ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: cliBook.length,
        buildDefaultDragHandles: false,
        onReorderItem: (int oldIdx, int newIdx) {
          setState(() {
            if (newIdx > oldIdx) newIdx -= 1;
            final CliBookCategory item = cliBook.removeAt(oldIdx);
            cliBook.insert(newIdx, item);
            _save();
          });
        },
        itemBuilder: (BuildContext context, int index) => _buildCategory(index),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final Color accent = Design.accent;
    final Color onSurface = Design.text;
    final CliSession? console = _console;
    final Widget header;
    if (console != null) {
      header = _backHeader(
        console.title,
        _closeConsole,
        leading: CliStatusDot(session: console, size: 9),
        trailing: <Widget>[
          Text(
            console.statusLabel,
            style: TextStyle(
              fontSize: Design.baseFontSize + 1,
              fontWeight: FontWeight.w600,
              color: CliStatusDot.colorOf(console, onSurface.withAlpha(140)),
            ),
          ),
        ],
      );
    } else if (runSelected != -1) {
      header = _backHeader("Run ${cliBook[runCategorySelected].items[runSelected].key}", _closeRunView);
    } else if (memoSelected != -1) {
      header = _backHeader(
        cliBook[categorySelected].items[memoSelected].key.isEmpty ? "New Item" : "Edit Item",
        () => setState(_closeEditor),
        trailing: <Widget>[
          IconButton(
            onPressed: () {
              cliBook[categorySelected].items.removeAt(memoSelected);
              memoSelected = -1;
              categorySelected = -1;
              _save();
              setState(() {});
            },
            icon: Icon(Icons.delete_outline_rounded, size: 18, color: onSurface.withAlpha(150)),
            splashRadius: 20,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
          ),
        ],
      );
    } else {
      header = PanelHeader(
        title: "CLI Book",
        icon: Icons.terminal_rounded,
        extraActions: <Widget>[
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => _openInLauncher(),
            icon: const Icon(Icons.open_in_full_rounded, size: 17),
            color: onSurface.withAlpha(150),
            tooltip: "Open in the launcher (cli )",
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => isReordering = !isReordering),
            icon: Icon(isReordering ? Icons.check_rounded : Icons.reorder_rounded, size: 18),
            color: isReordering ? accent : onSurface.withAlpha(150),
            tooltip: "Rearrange",
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: _addCategory,
            icon: const Icon(Icons.create_new_folder_outlined, size: 18),
            color: onSurface.withAlpha(150),
            tooltip: "New Category",
          ),
        ],
        buttonPressed: () {
          if (cliBook.isEmpty) {
            cliBook.add(CliBookCategory(name: "General", items: <CliBookItem>[]));
          }
          cliBook[0].items.add(CliBookItem(key: "", value: ""));
          cliBook[0].isCollapsed = false;
          _openEditor(0, cliBook[0].items.length - 1);
        },
        buttonIcon: Icons.add,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        header,
        if (_notice != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: CliStatusDot.failed.withAlpha(24),
            child: Text(_notice!, style: TextStyle(fontSize: Design.baseFontSize + 1, color: onSurface)),
          ),
        Flexible(
          child: Material(
            type: MaterialType.transparency,
            child: console != null
                ? _buildConsoleView(console)
                : MouseScrollWidget(
                    scrollDirection: Axis.vertical,
                    child: runSelected != -1
                        ? _buildRunView()
                        : memoSelected != -1
                            ? _buildEditorBody()
                            : _buildListBody(),
                  ),
          ),
        ),
      ],
    );
  }
}

/// A folder choice in the run view: label, path, forget.
class _FolderRow extends StatelessWidget {
  const _FolderRow({
    required this.folder,
    required this.selected,
    required this.onTap,
    this.onForget,
  });

  final String folder;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onForget;

  @override
  Widget build(BuildContext context) {
    final bool exists = Directory(folder).existsSync();
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          height: 30,
          padding: const EdgeInsets.only(left: 8, right: 2),
          decoration: BoxDecoration(
            color: selected ? Design.accent.withAlpha(16) : Design.text.withAlpha(7),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: selected ? Design.accent.withAlpha(80) : Design.text.withAlpha(16)),
          ),
          child: Row(children: <Widget>[
            Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                size: 13, color: selected ? Design.accent : Design.text.withAlpha(110)),
            const SizedBox(width: 7),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Text(
                cliFolderLabel(folder),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: Design.baseFontSize + 1.5,
                  fontWeight: FontWeight.w600,
                  color: exists ? Design.text : CliStatusDot.failed,
                ),
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Tooltip(
                message: exists ? folder : '$folder (not found)',
                waitDuration: const Duration(milliseconds: 600),
                child: Text(
                  cliFolderDetail(folder),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: Design.baseFontSize + 0.5, color: Design.text.withAlpha(130)),
                ),
              ),
            ),
            if (onForget != null)
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: onForget,
                tooltip: 'Forget this folder',
                icon: const Icon(Icons.close_rounded, size: 13),
                color: Design.text.withAlpha(130),
                constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                padding: EdgeInsets.zero,
              )
            else
              const SizedBox(width: 8),
          ]),
        ),
      ),
    );
  }
}

/// A session line: status, title, folder, elapsed time, stop or close.
class _SessionRow extends StatelessWidget {
  const _SessionRow({required this.session, required this.onTap, this.onStop, this.onClose, this.showTitle = true});

  final CliSession session;
  final VoidCallback onTap;
  final VoidCallback? onStop;
  final VoidCallback? onClose;
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          height: 30,
          padding: const EdgeInsets.only(left: 9, right: 2),
          decoration: BoxDecoration(
            color: Design.text.withAlpha(7),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Design.text.withAlpha(16)),
          ),
          child: Row(children: <Widget>[
            CliStatusDot(session: session),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(
                TextSpan(children: <InlineSpan>[
                  if (showTitle) ...<InlineSpan>[
                    TextSpan(
                      text: session.title,
                      style: TextStyle(
                          fontSize: Design.baseFontSize + 1.5, fontWeight: FontWeight.w600, color: Design.text),
                    ),
                    const WidgetSpan(child: SizedBox(width: 7)),
                  ],
                  TextSpan(
                    text: '${cliFolderLabel(session.folder)}  ·  ${session.statusLabel}',
                    style: TextStyle(fontSize: Design.baseFontSize + 0.5, color: Design.text.withAlpha(130)),
                  ),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              formatCliDuration(session.elapsed),
              style: TextStyle(
                fontSize: Design.baseFontSize + 0.5,
                color: Design.text.withAlpha(110),
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            if (onStop != null)
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: onStop,
                tooltip: 'Stop',
                icon: const Icon(Icons.stop_rounded, size: 15),
                color: CliStatusDot.failed,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
              )
            else if (onClose != null)
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: onClose,
                tooltip: 'Close',
                icon: const Icon(Icons.close_rounded, size: 14),
                color: Design.text.withAlpha(130),
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
              )
            else
              const SizedBox(width: 8),
          ]),
        ),
      ),
    );
  }
}

class _CliBookItem extends StatefulWidget {
  const _CliBookItem({
    required this.name,
    required this.onTap,
    required this.onQuickRun,
    required this.onRun,
    this.running = 0,
    this.onEdit,
    this.showDragHandle = false,
    this.dragIndex,
  });
  final String name;
  final int running;
  final VoidCallback onTap;
  final VoidCallback onQuickRun;
  final VoidCallback onRun;
  final VoidCallback? onEdit;
  final bool showDragHandle;
  final int? dragIndex;

  @override
  State<_CliBookItem> createState() => _CliBookItemState();
}

class _CliBookItemState extends State<_CliBookItem> {
  bool _hovered = false;
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    final Color onSurface = Design.text;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _copied = false;
      }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        margin: const EdgeInsets.symmetric(vertical: 2),
        decoration: BoxDecoration(
          color: _hovered ? Design.accent.withAlpha(60) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            widget.onTap();
            _copied = true;
            Timer(const Duration(seconds: 2), () {
              _copied = false;
              if (mounted) setState(() {});
            });
            if (mounted) setState(() {});
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: <Widget>[
                if (widget.showDragHandle && widget.dragIndex != null)
                  ReorderableDragStartListener(
                    index: widget.dragIndex!,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Icon(Icons.drag_indicator_rounded, size: 14, color: onSurface.withAlpha(100)),
                    ),
                  ),

                // Left accent bar
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: _hovered ? 2.5 : 0,
                  height: 14,
                  margin: EdgeInsets.only(right: _hovered ? 7 : 0),
                  decoration: BoxDecoration(
                    color: Design.accent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 2),
                // Name
                Expanded(
                  child: Text(
                    widget.name,
                    style: TextStyle(
                      fontSize: Design.baseFontSize + 2,
                      fontWeight: FontWeight.w500,
                      color: _hovered ? onSurface : onSurface.withAlpha(200),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (widget.running > 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Tooltip(
                      message: '${widget.running} running in Tabame',
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(shape: BoxShape.circle, color: CliStatusDot.running),
                      ),
                    ),
                  ),
                // Copy icon on hover
                AnimatedOpacity(
                  duration: const Duration(milliseconds: 150),
                  opacity: _hovered ? 1.0 : 0.0,
                  child: _copied
                      ? Text("Copied!",
                          style: TextStyle(fontSize: Design.baseFontSize + 2, color: Design.accent.withAlpha(170)))
                      : Icon(Icons.copy, size: 13, color: Design.accent.withAlpha(170)),
                ),
                const SizedBox(width: 8),
                if (widget.onEdit != null)
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 150),
                    opacity: _hovered ? 0.85 : 0.0,
                    child: InkWell(
                      onTap: widget.onEdit,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Icon(Icons.edit_rounded, size: 13, color: onSurface.withAlpha(180)),
                      ),
                    ),
                  ),
                const SizedBox(width: 4),
                AnimatedOpacity(
                  duration: const Duration(milliseconds: 150),
                  opacity: _hovered ? 0.85 : 0.25,
                  child: Tooltip(
                    message: 'Run options: values, folder',
                    child: InkWell(
                      onTap: widget.onRun,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Icon(Icons.tune_rounded, size: 13, color: Design.accent.withAlpha(220)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                AnimatedOpacity(
                  duration: const Duration(milliseconds: 150),
                  opacity: _hovered ? 1 : 0.5,
                  child: Tooltip(
                    message: 'Run inside Tabame in the folder used last',
                    child: InkWell(
                      onTap: widget.onQuickRun,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(Icons.play_arrow_rounded, size: 16, color: Design.accent),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
