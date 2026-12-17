import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../models/win32/win_utils.dart';
import '../../../../models/wizardly/hosts_file.dart';
import '../wizardly_kit.dart';

/// `wiz hosts`: the Windows hosts file as a filterable list with an editor strip.
class WizardlyHostsTool extends StatefulWidget {
  const WizardlyHostsTool({super.key, required this.query});

  /// Filters entries by address, host or comment.
  final String query;

  @override
  State<WizardlyHostsTool> createState() => _WizardlyHostsToolState();
}

class _WizardlyHostsToolState extends WizardlyToolState<WizardlyHostsTool> {
  static const double _rowHeight = 34;

  final TextEditingController _address = TextEditingController();
  final TextEditingController _hosts = TextEditingController();
  final TextEditingController _comment = TextEditingController();
  final FocusNode _hostsFocus = FocusNode(debugLabel: 'Hosts entry names');
  final ScrollController _scroll = ScrollController();

  HostsAccess _access = HostsAccess.readWrite;
  List<String> _lines = <String>[];
  bool _loading = true;
  bool _saving = false;

  /// Index into [_lines] of the entry being edited.
  int? _selectedLine;

  bool get _canSave => _access == HostsAccess.readWrite && !_saving;

  List<int> get _visible {
    final String filter = widget.query.trim().toLowerCase();
    final List<int> visible = <int>[];
    for (int i = 0; i < _lines.length; i++) {
      final HostsEntry? entry = HostsEntry.parse(_lines[i]);
      if (entry == null) continue;
      if (filter.isNotEmpty && !'${entry.address} ${entry.hosts} ${entry.comment}'.toLowerCase().contains(filter)) {
        continue;
      }
      visible.add(i);
    }
    return visible;
  }

  HostsEntry? get _selectedEntry => _selectedLine == null ? null : HostsEntry.parse(_lines[_selectedLine!]);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant WizardlyHostsTool oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query) _keepSelectionVisible();
  }

  @override
  void dispose() {
    _address.dispose();
    _hosts.dispose();
    _comment.dispose();
    _hostsFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final HostsAccess access = HostsFile.probe();
    final List<String> lines = access == HostsAccess.none ? <String>[] : await HostsFile.readLines();
    if (!mounted) return;
    setState(() {
      _access = access;
      _lines = lines;
      _loading = false;
    });
    _keepSelectionVisible();
  }

  void _keepSelectionVisible() {
    final List<int> visible = _visible;
    if (_selectedLine != null && visible.contains(_selectedLine)) return;
    _select(visible.isEmpty ? null : visible.first);
  }

  void _select(int? line) {
    final HostsEntry? entry = line == null ? null : HostsEntry.parse(_lines[line]);
    setState(() => _selectedLine = entry == null ? null : line);
    _address.text = entry?.address ?? '';
    _hosts.text = entry?.hosts ?? '';
    _comment.text = entry?.comment ?? '';
    if (line != null) _ensureVisible(line);
  }

  void _ensureVisible(int line) {
    final int index = _visible.indexOf(line);
    if (index < 0 || !_scroll.hasClients) return;
    final double top = index * _rowHeight;
    final ScrollPosition position = _scroll.position;
    if (top < position.pixels) {
      _scroll.jumpTo(top.clamp(0.0, position.maxScrollExtent));
    } else if (top + _rowHeight > position.pixels + position.viewportDimension) {
      _scroll.jumpTo((top + _rowHeight - position.viewportDimension).clamp(0.0, position.maxScrollExtent));
    }
  }

  Future<bool> _save(List<String> lines) async {
    if (!_canSave) return false;
    setState(() => _saving = true);
    try {
      await HostsFile.writeLines(lines);
      if (!mounted) return true;
      setState(() => _lines = lines);
      return true;
    } catch (error) {
      if (mounted) WizardlyScope.of(context).showMessage('Could not save the hosts file: $error');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggle(int line) async {
    final HostsEntry? entry = HostsEntry.parse(_lines[line]);
    if (entry == null) return;
    entry.enabled = !entry.enabled;
    await _save(List<String>.of(_lines)..[line] = entry.toLine());
  }

  bool get _draftValid => HostsEntry.isValidAddress(_address.text) && HostsEntry.isValidHosts(_hosts.text);

  Future<void> _applyDraft() async {
    final int? line = _selectedLine;
    final HostsEntry? entry = _selectedEntry;
    if (line == null || entry == null || !_draftValid) return;
    entry
      ..address = _address.text.trim()
      ..hosts = _hosts.text.trim().split(RegExp(r'\s+')).join(' ')
      ..comment = _comment.text.trim();
    if (await _save(List<String>.of(_lines)..[line] = entry.toLine()) && mounted) {
      WizardlyScope.of(context).focusSearch();
    }
  }

  Future<void> _add() async {
    if (!_canSave) return;
    final List<String> lines = List<String>.of(_lines);
    while (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.removeLast();
    }
    lines.add(HostsEntry(enabled: true, address: '127.0.0.1', hosts: 'example.com').toLine());
    if (!await _save(lines) || !mounted) return;
    // A filter could hide the new entry, so it is cleared first.
    if (widget.query.trim().isNotEmpty) WizardlyScope.of(context).setToolQuery('');
    _select(lines.length - 1);
    _hostsFocus.requestFocus();
    _hosts.selection = TextSelection(baseOffset: 0, extentOffset: _hosts.text.length);
  }

  Future<void> _delete(int line) async {
    final List<int> visible = _visible;
    final int index = visible.indexOf(line);
    if (!await _save(List<String>.of(_lines)..removeAt(line)) || !mounted) return;
    final List<int> next = _visible;
    _select(next.isEmpty ? null : next[(index).clamp(0, next.length - 1)]);
  }

  // ── Workspace hooks ───────────────────────────────────────────────────────

  @override
  void submit() {
    if (_selectedLine == null || !_canSave) return;
    _hostsFocus.requestFocus();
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
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      final List<int> visible = _visible;
      if (visible.isEmpty) return KeyEventResult.handled;
      final int index = visible.indexOf(_selectedLine ?? -1);
      _select(visible[stepWizardlyIndex(index, key == LogicalKeyboardKey.arrowUp ? -1 : 1, visible.length)]);
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyD) {
      if (down && _selectedLine != null) unawaited(_toggle(_selectedLine!));
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyN) {
      if (down) unawaited(_add());
      return KeyEventResult.handled;
    }
    if ((control && key == LogicalKeyboardKey.keyR) || key == LogicalKeyboardKey.f5) {
      if (down) unawaited(_load());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    if (_loading) return const Center(child: WizSpinner());
    if (_access == HostsAccess.none) {
      return WizEmpty(Icons.admin_panel_settings_outlined, 'Cannot read the hosts file',
          'Windows blocked access to ${HostsFile.path}. Restart Tabame as administrator to edit it.',
          action: WizButton(
              'Restart as admin', Icons.shield_outlined, () => WinUtils.runAsAdmin(Platform.resolvedExecutable)));
    }
    final List<int> visible = _visible;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      if (_access == HostsAccess.readOnly)
        WizNotice(
          'Read-only: restart Tabame as administrator to save changes to the hosts file.',
          icon: Icons.lock_outline_rounded,
          color: WizStyle.warning,
          action: WizButton(
              'Restart as admin', Icons.shield_outlined, () => WinUtils.runAsAdmin(Platform.resolvedExecutable),
              quiet: true),
        ),
      WizPaneHeader(
        widget.query.trim().isEmpty ? 'Hosts entries' : 'Entries matching “${widget.query.trim()}”',
        count: '${visible.length}',
        busy: _saving,
        trailing: <Widget>[
          WizIconButton(Icons.add_rounded, 'Add entry · Ctrl+N', _canSave ? () => unawaited(_add()) : null),
          WizIconButton(Icons.refresh_rounded, 'Reload · Ctrl+R', () => unawaited(_load())),
          WizIconButton(
              Icons.folder_open_outlined, 'Open hosts folder', () => WinUtils.open(File(HostsFile.path).parent.path)),
        ],
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(20, 6, 14, 4),
        child: Row(children: <Widget>[
          SizedBox(width: 28, child: Text('ON', style: s.label)),
          SizedBox(width: 130, child: Text('ADDRESS', style: s.label)),
          Expanded(child: Text('HOST', style: s.label)),
          Expanded(child: Text('COMMENT', style: s.label)),
        ]),
      ),
      Expanded(
        child: visible.isEmpty
            ? WizEmpty(
                Icons.dns_outlined,
                widget.query.trim().isEmpty ? 'No entries yet' : 'No matching entries',
                widget.query.trim().isEmpty
                    ? 'Add an entry to point a host name at an address.'
                    : 'Nothing matches “${widget.query.trim()}”.',
                action: _canSave && widget.query.trim().isEmpty
                    ? WizButton('Add entry', Icons.add_rounded, () => unawaited(_add()))
                    : null,
              )
            : ListView.builder(
                controller: _scroll,
                itemExtent: _rowHeight,
                itemCount: visible.length,
                itemBuilder: (BuildContext context, int index) => _buildRow(visible[index]),
              ),
      ),
      if (_selectedEntry != null) _buildEditor(),
      const WizHints(<(String, String)>[
        ('↑↓', 'Select'),
        ('Enter', 'Edit'),
        ('Ctrl+D', 'Enable/disable'),
        ('Ctrl+N', 'New'),
        ('Esc', 'Back'),
      ]),
    ]);
  }

  Widget _buildRow(int line) {
    final WizStyle s = WizStyle.of(context);
    final HostsEntry entry = HostsEntry.parse(_lines[line])!;
    final bool selected = line == _selectedLine;
    return WizRow(
      selected: selected,
      dimmed: !entry.enabled,
      onTap: () => _select(line),
      onDoubleTap: () {
        _select(line);
        submit();
      },
      child: Row(children: <Widget>[
        SizedBox(
          width: 28,
          child: InkWell(
            canRequestFocus: false,
            onTap: _canSave ? () => unawaited(_toggle(line)) : null,
            child: Icon(entry.enabled ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                size: 16, color: entry.enabled ? s.accent : s.faint),
          ),
        ),
        SizedBox(
          width: 130,
          child: Text(entry.address,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(11.5, mono: true, color: s.muted)),
        ),
        Expanded(
          child: Text(entry.hosts,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(12, weight: FontWeight.w600)),
        ),
        Expanded(
          child: Text(entry.comment, maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(11, color: s.muted)),
        ),
      ]),
    );
  }

  Widget _buildEditor() {
    final WizStyle s = WizStyle.of(context);
    final int line = _selectedLine!;
    final HostsEntry entry = _selectedEntry!;
    final bool editable = _canSave;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(color: s.panel, border: Border(top: BorderSide(color: s.line))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: <Widget>[
        SizedBox(
          width: 130,
          child: WizField(
            controller: _address,
            label: 'Address',
            mono: true,
            enabled: editable,
            error: _address.text.isNotEmpty && !HostsEntry.isValidAddress(_address.text),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => unawaited(_applyDraft()),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          flex: 3,
          child: WizField(
            controller: _hosts,
            focusNode: _hostsFocus,
            label: 'Host names',
            enabled: editable,
            error: _hosts.text.isNotEmpty && !HostsEntry.isValidHosts(_hosts.text),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => unawaited(_applyDraft()),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          flex: 2,
          child: WizField(
            controller: _comment,
            label: 'Comment',
            enabled: editable,
            onSubmitted: (_) => unawaited(_applyDraft()),
          ),
        ),
        const SizedBox(width: 6),
        WizIconButton(entry.enabled ? Icons.toggle_on_rounded : Icons.toggle_off_outlined,
            entry.enabled ? 'Disable · Ctrl+D' : 'Enable · Ctrl+D', editable ? () => unawaited(_toggle(line)) : null,
            color: entry.enabled ? s.accent : null, size: 22),
        WizButton('Save', Icons.check_rounded, editable && _draftValid ? () => unawaited(_applyDraft()) : null),
        WizConfirmButton(
          icon: Icons.delete_outline_rounded,
          tooltip: 'Delete entry',
          confirmLabel: 'Delete',
          onConfirmed: editable ? () => unawaited(_delete(line)) : null,
        ),
      ]),
    );
  }
}
