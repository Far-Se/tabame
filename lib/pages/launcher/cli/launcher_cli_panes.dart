part of 'launcher_cli_workspace.dart';

// The right-hand side of the `cli ` workspace: a command with its values and
// folders, a running session's console, and the command editor.

extension _CliPanes on LauncherCliWorkspaceState {
  Widget _buildDetail(_CliEntry? entry) {
    final _CliEditor? editor = _editor;
    if (editor != null) return _buildEditor(editor);
    if (entry == null) {
      return const WizEmpty(
        Icons.terminal_rounded,
        'Nothing selected',
        'Pick a saved command, or type a command after “cli ” to run it as typed.',
      );
    }
    final CliSession? session = entry.session;
    if (session != null) return _buildConsole(session);
    return _buildCommand(entry);
  }

  Widget _detailHeader(String title, {String? subtitle, Widget? leading, List<Widget> trailing = const <Widget>[]}) {
    final WizStyle s = WizStyle.of(context);
    return Container(
      height: 40,
      padding: EdgeInsets.only(left: _narrow ? 4 : 14, right: 6),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: s.line))),
      child: Row(children: <Widget>[
        if (_narrow) WizIconButton(Icons.arrow_back_rounded, 'Back · Esc', navigateBack),
        if (leading != null) ...<Widget>[leading, const SizedBox(width: 8)],
        // One paragraph, so the title keeps priority, both parts share a
        // baseline and the trailing actions stay flush right.
        Expanded(
          child: Text.rich(
            TextSpan(children: <InlineSpan>[
              TextSpan(text: title, style: s.text(13, weight: FontWeight.w700)),
              if (subtitle != null && subtitle.isNotEmpty) ...<InlineSpan>[
                const WidgetSpan(child: SizedBox(width: 8)),
                TextSpan(text: subtitle, style: s.text(11, color: s.muted)),
              ],
            ]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ...trailing,
      ]),
    );
  }

  Widget _section(String title, {String? hint}) {
    final WizStyle s = WizStyle.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Row(children: <Widget>[
        Text(title.toUpperCase(), style: s.label),
        const SizedBox(width: 12),
        Expanded(
          child: hint == null
              ? const SizedBox.shrink()
              : Text(hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: s.text(10, color: s.faint)),
        ),
      ]),
    );
  }

  // ── Command ───────────────────────────────────────────────────────────────

  Widget _buildCommand(_CliEntry entry) {
    final WizStyle s = WizStyle.of(context);
    final CliBookItem? item = entry.item;
    final String template = entry.template;
    final List<String> names = item == null ? const <String>[] : cliCommandVariables(template);
    final List<CliSession> sessions = item == null ? const <CliSession>[] : _service.sessionsFor(item);
    final String resolved = names.isEmpty
        ? template
        : resolveCliCommand(template, <String, String>{
            for (final String name in names) name: _variableController(entry, name).text.trim(),
          });

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      _detailHeader(
        item == null ? 'Run as typed' : (item.key.trim().isEmpty ? 'Command' : item.key),
        subtitle: entry.category?.name,
        trailing: <Widget>[
          WizIconButton(Icons.content_copy_rounded, 'Copy command · Ctrl+Shift+C', () => _copy(resolved, 'the command')),
          if (item != null) WizIconButton(Icons.edit_outlined, 'Edit · Ctrl+E', () => _editCommand(entry)),
        ],
      ),
      Expanded(
        child: WindowsScrollView(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            _commandBlock(template, names),
            if (names.isNotEmpty) ...<Widget>[
              _section('Values'),
              for (final String name in names) _variableRow(entry, name),
              if (resolved != template)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('Runs: $resolved',
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: s.text(10.5, color: s.muted, mono: true)),
                ),
            ],
            _section('Run in', hint: 'Ctrl+1…9 to pick · Ctrl+B to browse'),
            ..._folderRows(entry),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: WizButton('Browse…', Icons.folder_open_outlined, () => unawaited(_browseFolder(entry)),
                    quiet: true),
              ),
            ),
            if (sessions.isNotEmpty) ...<Widget>[
              _section('Sessions'),
              for (final CliSession session in sessions) _sessionLink(session),
            ],
          ]),
        ),
      ),
      _actionBar(<Widget>[
        WizButton('Run in Tabame', Icons.play_arrow_rounded, () => _run(entry), tooltip: 'Enter'),
        WizButton('Terminal window', Icons.open_in_new_rounded, () => _run(entry, terminal: true),
            quiet: true, tooltip: 'Shift+Enter'),
        if (item == null) WizButton('Save', Icons.bookmark_add_outlined, () => _newCommand(command: template), quiet: true),
      ]),
    ]);
  }

  Widget _commandBlock(String template, List<String> names) {
    final WizStyle s = WizStyle.of(context);
    final TextStyle base = s.text(12, mono: true);
    final List<InlineSpan> spans = <InlineSpan>[];
    int at = 0;
    for (final RegExpMatch match in cliVariablePattern.allMatches(template)) {
      if (match.start > at) spans.add(TextSpan(text: template.substring(at, match.start)));
      spans.add(TextSpan(
        text: match.group(0),
        style: TextStyle(color: s.accent, fontWeight: FontWeight.w700),
      ));
      at = match.end;
    }
    if (at < template.length) spans.add(TextSpan(text: template.substring(at)));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: s.ink.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: s.line),
      ),
      child: SelectableText.rich(TextSpan(style: base, children: spans)),
    );
  }

  Widget _variableRow(_CliEntry entry, String name) {
    final WizStyle s = WizStyle.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: <Widget>[
        SizedBox(
          width: 96,
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(11.5, color: s.accent, mono: true)),
        ),
        Expanded(
          child: WizField(
            controller: _variableController(entry, name),
            focusNode: _variableFocusNode(entry, name),
            hint: name,
            mono: true,
            onChanged: (_) => _update(() {}),
            onSubmitted: (_) => _run(entry),
          ),
        ),
        WizIconButton(Icons.insert_drive_file_outlined, 'Pick a file',
            () => unawaited(_pickVariablePath(entry, name, folder: false)), size: 15),
        WizIconButton(Icons.folder_outlined, 'Pick a folder',
            () => unawaited(_pickVariablePath(entry, name, folder: true)), size: 15),
      ]),
    );
  }

  List<Widget> _folderRows(_CliEntry entry) {
    final WizStyle s = WizStyle.of(context);
    final ({List<String> own, List<String> others}) options = _folderOptions(entry);
    final List<String> folders = _allFolders(entry);
    final String current = _folderFor(entry);
    final List<Widget> rows = <Widget>[];
    bool othersLabelShown = false;
    for (int i = 0; i < folders.length; i++) {
      final String folder = folders[i];
      final bool own = options.own.any((String mine) => sameCliFolder(mine, folder));
      final bool other = !own && options.others.any((String recent) => sameCliFolder(recent, folder));
      if (other && !othersLabelShown && options.own.isNotEmpty) {
        othersLabelShown = true;
        rows.add(Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 3, left: 2),
          child: Text('Where other commands ran', style: s.text(10, color: s.faint)),
        ));
      }
      rows.add(_folderRow(
        entry,
        folder,
        index: i,
        selected: sameCliFolder(folder, current),
        removable: own || other,
        note: own || other ? null : (_chosenFolder[entry.id] != null ? 'picked' : 'home'),
      ));
    }
    return rows;
  }

  Widget _folderRow(_CliEntry entry, String folder,
      {required int index, required bool selected, required bool removable, String? note}) {
    final WizStyle s = WizStyle.of(context);
    final bool exists = Directory(folder).existsSync();
    return InkWell(
      canRequestFocus: false,
      borderRadius: BorderRadius.circular(5),
      onTap: () => _chooseFolder(entry, folder),
      child: Container(
        height: 32,
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.only(left: 8, right: 2),
        decoration: BoxDecoration(
          color: selected ? s.accent.withValues(alpha: 0.08) : null,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: selected ? s.accent.withValues(alpha: 0.45) : s.line),
        ),
        child: Row(children: <Widget>[
          Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
              size: 14, color: selected ? s.accent : s.faint),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(cliFolderLabel(folder),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: s.text(11.5, weight: FontWeight.w600, color: exists ? s.ink : WizStyle.danger)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Tooltip(
              message: exists ? folder : '$folder (not found)',
              waitDuration: const Duration(milliseconds: 600),
              child: Text(cliFolderDetail(folder),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(10.5, color: s.muted)),
            ),
          ),
          if (note != null) Text(note, style: s.text(10, color: s.faint)),
          if (index < 9)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Text('Ctrl+${index + 1}', style: s.text(9.5, color: s.faint, tabular: true)),
            ),
          if (removable)
            WizIconButton(Icons.close_rounded, 'Forget this folder', () => unawaited(_forgetFolder(entry, folder)),
                size: 14)
          else
            const SizedBox(width: 8),
        ]),
      ),
    );
  }

  Widget _sessionLink(CliSession session) {
    final WizStyle s = WizStyle.of(context);
    return InkWell(
      canRequestFocus: false,
      borderRadius: BorderRadius.circular(5),
      onTap: () => _update(() {
        _selectedId = 's:${session.id}';
        _detailOpen = true;
      }),
      child: Container(
        height: 30,
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(5), border: Border.all(color: s.line)),
        child: Row(children: <Widget>[
          CliStatusDot(session: session),
          const SizedBox(width: 8),
          Text(session.statusLabel, style: s.text(11, weight: FontWeight.w600)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(cliFolderDisplay(session.folder),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(10.5, color: s.muted)),
          ),
          Text(formatCliDuration(session.elapsed), style: s.text(10.5, color: s.faint, tabular: true)),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right_rounded, size: 15, color: s.faint),
        ]),
      ),
    );
  }

  Widget _actionBar(List<Widget> children) {
    final WizStyle s = WizStyle.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: s.line))),
      child: Wrap(spacing: 6, runSpacing: 6, children: children),
    );
  }

  // ── Console ───────────────────────────────────────────────────────────────

  Widget _buildConsole(CliSession session) {
    final WizStyle s = WizStyle.of(context);
    final bool active = session.isActive;
    final Color tone = CliStatusDot.colorOf(session, s.muted);
    final String pid = session.pid == null ? '' : '  ·  pid ${session.pid}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      _detailHeader(
        session.title,
        leading: CliStatusDot(session: session, size: 9),
        trailing: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: tone.withValues(alpha: 0.5)),
            ),
            child: Text(session.statusLabel, style: s.text(10, color: tone, weight: FontWeight.w600)),
          ),
          const SizedBox(width: 8),
          Text(formatCliDuration(session.elapsed), style: s.text(11, color: s.muted, tabular: true)),
          const SizedBox(width: 6),
        ],
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: s.line))),
        child: Row(children: <Widget>[
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: <Widget>[
              Tooltip(
                message: session.command,
                waitDuration: const Duration(milliseconds: 600),
                child: Text('> ${session.command.replaceAll(RegExp(r'\s*\r?\n\s*'), '  ⏎ ')}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(11, mono: true)),
              ),
              const SizedBox(height: 2),
              Text('${cliFolderDisplay(session.folder)}$pid',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(10.5, color: s.muted)),
            ]),
          ),
          if (active)
            WizButton(session.status == CliSessionStatus.stopping ? 'Force stop' : 'Stop', Icons.stop_rounded,
                () => _service.stop(session),
                danger: true, tooltip: 'Ctrl+C · press again to end it at once')
          else
            WizButton('Run again', Icons.replay_rounded, () => _service.restart(session), tooltip: 'Enter'),
          const SizedBox(width: 2),
          if (active) WizIconButton(Icons.restart_alt_rounded, 'Restart · Ctrl+R', () => _service.restart(session)),
          WizIconButton(Icons.cleaning_services_outlined, 'Clear output · Ctrl+L', () => _service.clearOutput(session)),
          WizIconButton(Icons.content_copy_rounded, 'Copy output · Ctrl+Shift+C',
              () => _copy(session.output.plainText, 'the output')),
          WizIconButton(Icons.folder_open_outlined, 'Open folder', () => _openFolder(session.folder)),
          if (active)
            WizConfirmButton(
              icon: Icons.close_rounded,
              tooltip: 'Stop and close',
              confirmLabel: 'Stop & close',
              onConfirmed: () => _closeSession(session),
            )
          else
            WizIconButton(Icons.close_rounded, 'Close · Ctrl+W', () => _closeSession(session)),
        ]),
      ),
      Expanded(
        child: CliConsoleView(
          key: ValueKey<int>(session.id),
          session: session,
          accent: s.accent,
          onEscape: widget.onSearchRequested,
        ),
      ),
      if (active)
        Container(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: s.line))),
          child: Row(children: <Widget>[
            Icon(Icons.chevron_right_rounded, size: 16, color: s.accent),
            const SizedBox(width: 4),
            Expanded(
              child: WizField(
                controller: _input,
                focusNode: _inputFocus,
                hint: 'Input for the command, then Enter',
                mono: true,
                onSubmitted: (_) => _sendInput(session),
              ),
            ),
            const SizedBox(width: 6),
            WizButton('Send', Icons.keyboard_return_rounded, () => _sendInput(session), quiet: true),
          ]),
        ),
    ]);
  }

  // ── Editor ────────────────────────────────────────────────────────────────

  Widget _buildEditor(_CliEditor editor) {
    final WizStyle s = WizStyle.of(context);
    final List<CliBookCategory> categories = _store.categories;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is! KeyDownEvent || !HardwareKeyboard.instance.isControlPressed) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.keyS || event.logicalKey == LogicalKeyboardKey.enter) {
          _saveEditor();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        _detailHeader(
          editor.item == null ? 'New command' : 'Edit command',
          trailing: <Widget>[
            if (editor.item != null)
              WizConfirmButton(
                icon: Icons.delete_outline_rounded,
                tooltip: 'Delete command',
                confirmLabel: 'Delete',
                onConfirmed: _deleteEditedCommand,
              ),
          ],
        ),
        Expanded(
          child: WindowsScrollView(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              WizField(
                label: 'Title',
                controller: editor.title,
                focusNode: editor.titleFocus,
                hint: 'Dev server',
                onSubmitted: (_) => editor.commandFocus.requestFocus(),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(left: 1, bottom: 4),
                child: Text('COMMAND', style: s.label),
              ),
              _CliTextArea(controller: editor.command, focusNode: editor.commandFocus, hint: 'bun run dev'),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                // A word joiner keeps `${…}` from wrapping between `$` and `{`.
                child: Text(
                  'Runs in PowerShell. Use \$\u2060{name} for a value to fill in before each run, '
                  'for example git checkout \$\u2060{branch}.',
                  style: s.text(10.5, color: s.muted),
                ),
              ),
              _section('Category'),
              Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
                for (final CliBookCategory category in categories)
                  WizChip(
                    category.name.trim().isEmpty ? 'Commands' : category.name,
                    selected: !editor.addingCategory && category.name == editor.categoryName,
                    onTap: () => _update(() {
                      editor.categoryName = category.name;
                      editor.addingCategory = false;
                    }),
                  ),
                WizChip(
                  'New category',
                  icon: Icons.add_rounded,
                  selected: editor.addingCategory || categories.isEmpty,
                  onTap: () => _update(() => editor.addingCategory = true),
                ),
              ]),
              if (editor.addingCategory || categories.isEmpty) ...<Widget>[
                const SizedBox(height: 8),
                WizField(controller: editor.newCategory, hint: 'Category name', onSubmitted: (_) => _saveEditor()),
              ],
            ]),
          ),
        ),
        _actionBar(<Widget>[
          WizButton('Save', Icons.check_rounded, _saveEditor, tooltip: 'Ctrl+S'),
          WizButton('Cancel', Icons.close_rounded, _closeEditor, quiet: true, tooltip: 'Esc'),
        ]),
      ]),
    );
  }
}

/// A multi-line monospace field in the workspace's style. Esc returns focus
/// to the search field.
class _CliTextArea extends StatelessWidget {
  const _CliTextArea({required this.controller, required this.focusNode, this.hint});

  final TextEditingController controller;
  final FocusNode focusNode;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    final OutlineInputBorder border =
        OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: s.line));
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
          WizardlyScope.of(context).focusSearch();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        minLines: 3,
        maxLines: 8,
        keyboardType: TextInputType.multiline,
        style: s.text(12, mono: true),
        cursorWidth: 1.5,
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: s.text(12, color: s.faint, mono: true),
          filled: true,
          fillColor: s.ink.withValues(alpha: 0.03),
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          border: border,
          enabledBorder: border,
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(4),
            borderSide: BorderSide(color: s.accent.withValues(alpha: 0.7)),
          ),
        ),
      ),
    );
  }
}
