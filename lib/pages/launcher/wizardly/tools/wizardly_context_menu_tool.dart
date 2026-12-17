import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../models/win32/win_utils.dart';
import '../../../../models/wizardly/context_menu_item.dart';
import '../../../../models/wizardly/context_menu_scanner.dart';
import '../../../../widgets/widgets/extracted_icon.dart';
import '../wizardly_kit.dart';

/// `wiz menu`: app-added Explorer context menu items, toggled in place.
/// The query filters items; a query starting with `.` picks that extension.
class WizardlyContextMenuTool extends StatefulWidget {
  const WizardlyContextMenuTool({super.key, required this.query});

  final String query;

  @override
  State<WizardlyContextMenuTool> createState() => _WizardlyContextMenuToolState();
}

class _WizardlyContextMenuToolState extends WizardlyToolState<WizardlyContextMenuTool> {
  static const double _rowHeight = 44;

  final ScrollController _scroll = ScrollController();
  final bool _isAdmin = WinUtils.isAdministrator();
  ContextTarget _target = ContextTarget.allFiles;
  String _extension = '.txt';
  List<ContextMenuItem> _items = <ContextMenuItem>[];
  bool _loading = true;
  int _selected = 0;
  int _scanVersion = 0;

  /// A query such as `.pdf` names an extension instead of filtering.
  String? get _queryExtension {
    final String text = widget.query.trim();
    return RegExp(r'^\.[\w-]+$').hasMatch(text) ? text.toLowerCase() : null;
  }

  String get _filter => _queryExtension == null ? widget.query.trim().toLowerCase() : '';

  List<ContextMenuItem> get _visible => _filter.isEmpty
      ? _items
      : _items
          .where((ContextMenuItem item) =>
              item.name.toLowerCase().contains(_filter) || item.registryPath.toLowerCase().contains(_filter))
          .toList(growable: false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_scan()));
  }

  @override
  void didUpdateWidget(covariant WizardlyContextMenuTool oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query) _selected = 0;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final int version = ++_scanVersion;
    setState(() => _loading = true);
    final List<ContextMenuItem> items = await ContextMenuScanner.scan(_target, extension: _extension);
    if (!mounted || version != _scanVersion) return;
    items.sort((ContextMenuItem a, ContextMenuItem b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    setState(() {
      _items = items;
      _loading = false;
      _selected = 0;
    });
  }

  void _setTarget(ContextTarget target, {String? extension}) {
    if (target == _target && (extension == null || extension == _extension)) return;
    setState(() {
      _target = target;
      if (extension != null) _extension = ContextMenuScanner.normalizeExtension(extension);
    });
    unawaited(_scan());
  }

  Future<void> _toggle(ContextMenuItem item) async {
    try {
      await item.toggle();
    } catch (error) {
      if (!mounted) return;
      WizardlyScope.of(context).showMessage(_isAdmin
          ? 'Could not change “${item.name}”: $error'
          : 'Could not change “${item.name}”. Restart Tabame as administrator to edit system-wide items.');
    }
    if (mounted) setState(() {});
  }

  void _select(int index) {
    final int count = _visible.length;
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
    final String? extension = _queryExtension;
    if (extension != null) {
      _setTarget(ContextTarget.extension, extension: extension);
      WizardlyScope.of(context).setToolQuery('');
      return;
    }
    final List<ContextMenuItem> visible = _visible;
    if (visible.isNotEmpty) unawaited(_toggle(visible[_selected.clamp(0, visible.length - 1)]));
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
      _select(_selected + (key == LogicalKeyboardKey.arrowUp ? -1 : 1));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp || key == LogicalKeyboardKey.pageDown) {
      _select(_selected + (key == LogicalKeyboardKey.pageUp ? -8 : 8));
      return KeyEventResult.handled;
    }
    if (control && (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight)) {
      if (down) {
        const List<ContextTarget> targets = ContextTarget.values;
        final int next = (_target.index + (key == LogicalKeyboardKey.arrowLeft ? -1 : 1)) % targets.length;
        _setTarget(targets[next]);
      }
      return KeyEventResult.handled;
    }
    if ((control && key == LogicalKeyboardKey.keyR) || key == LogicalKeyboardKey.f5) {
      if (down) unawaited(_scan());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final List<ContextMenuItem> visible = _visible;
    final int enabled = _items.where((ContextMenuItem item) => item.isEnabled).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      if (!_isAdmin)
        WizNotice(
          'Not running as administrator: some items may refuse to change.',
          icon: Icons.shield_outlined,
          color: WizStyle.warning,
          action: WizButton(
              'Restart as admin', Icons.shield_outlined, () => WinUtils.runAsAdmin(Platform.resolvedExecutable),
              quiet: true),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Row(children: <Widget>[
          Expanded(
            child: Wrap(spacing: 5, runSpacing: 5, children: <Widget>[
              _targetChip(ContextTarget.allFiles, 'All files', Icons.insert_drive_file_outlined),
              _targetChip(ContextTarget.folder, 'Folders', Icons.folder_outlined),
              _targetChip(ContextTarget.directory, 'Folder background', Icons.wallpaper_outlined),
              _targetChip(ContextTarget.extension,
                  _target == ContextTarget.extension ? 'Extension $_extension' : 'Extension', Icons.extension_outlined),
            ]),
          ),
          WizIconButton(Icons.refresh_rounded, 'Rescan · Ctrl+R', _loading ? null : () => unawaited(_scan())),
        ]),
      ),
      WizPaneHeader(
        _filter.isEmpty ? 'Menu items' : 'Items matching “${widget.query.trim()}”',
        count: _loading ? null : '$enabled of ${_items.length} on',
        busy: _loading,
      ),
      if (_queryExtension != null)
        WizNotice('Press Enter to list the context menu for $_queryExtension files.',
            icon: Icons.keyboard_return_rounded),
      Expanded(child: _buildList(visible)),
      const WizHints(<(String, String)>[
        ('↑↓', 'Select'),
        ('Enter', 'Turn on/off'),
        ('Ctrl+←→', 'Menu'),
        ('.ext', 'By extension'),
        ('Esc', 'Back'),
      ]),
    ]);
  }

  Widget _targetChip(ContextTarget target, String label, IconData icon) => WizChip(
        label,
        icon: icon,
        selected: _target == target,
        onTap: () {
          if (target == ContextTarget.extension && _target != ContextTarget.extension) {
            WizardlyScope.of(context).setToolQuery(_extension);
          }
          _setTarget(target);
        },
        tooltip: target == ContextTarget.extension ? 'Type an extension such as .pdf and press Enter' : null,
      );

  Widget _buildList(List<ContextMenuItem> visible) {
    final WizStyle s = WizStyle.of(context);
    if (_loading && _items.isEmpty) return const Center(child: WizSpinner());
    if (visible.isEmpty) {
      return WizEmpty(
        Icons.playlist_remove_rounded,
        _items.isEmpty ? 'No app-added items' : 'No matching items',
        _items.isEmpty
            ? 'Nothing beyond the Windows defaults is registered for this menu.'
            : 'Nothing matches “${widget.query.trim()}”.',
      );
    }
    final int selected = _selected.clamp(0, visible.length - 1);
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.symmetric(vertical: 3),
      itemExtent: _rowHeight,
      itemCount: visible.length,
      itemBuilder: (BuildContext context, int index) {
        final ContextMenuItem item = visible[index];
        return WizRow(
          selected: index == selected,
          dimmed: !item.isEnabled,
          onTap: () => _select(index),
          onDoubleTap: () => unawaited(_toggle(item)),
          child: Row(children: <Widget>[
            SizedBox(
              width: 22,
              height: 22,
              child: buildExtractedIcon(item.iconBytes,
                  width: 20, height: 20, fallback: Icon(Icons.apps_rounded, size: 17, color: s.faint)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(item.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(12, weight: FontWeight.w600)),
                    Text(
                      '${item.type == ContextMenuItemType.static ? 'Command' : 'Shell extension'} · ${item.registryPath}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: s.text(10, color: s.faint),
                    ),
                  ]),
            ),
            const SizedBox(width: 8),
            WizChip(item.isEnabled ? 'On' : 'Off',
                selected: item.isEnabled,
                icon: item.isEnabled ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                onTap: () => unawaited(_toggle(item))),
          ]),
        );
      },
    );
  }
}
