import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../models/classes/boxes.dart';
import '../../../../models/win32/win_utils.dart';
import '../../../../models/wizardly/folder_sizes.dart';
import '../../../../models/wizardly/recycle_bin.dart';
import '../../../../platform/file_picker_service.dart';
import '../../../../widgets/widgets/windows_scroll.dart';
import '../wizardly_kit.dart';

/// `wiz size`: scans a folder once, then drills into it largest-first.
/// The query filters the current level; a typed path plus Enter scans it.
class WizardlyFolderSizeTool extends StatefulWidget {
  const WizardlyFolderSizeTool({super.key, required this.query});

  final String query;

  @override
  State<WizardlyFolderSizeTool> createState() => _WizardlyFolderSizeToolState();
}

class _SizeEntry {
  const _SizeEntry(this.path, this.size, {required this.isFolder});

  final String path;
  final int size;
  final bool isFolder;

  String get name => path.substring(path.lastIndexOf('\\') + 1);
}

class _WizardlyFolderSizeToolState extends WizardlyToolState<WizardlyFolderSizeTool> {
  static const String _folderKey = 'wizardlyFolderSizeFolder';
  static const double _rowHeight = 34;

  final ScrollController _scroll = ScrollController();
  String _root = '';
  FolderSizeTree? _tree;
  String _current = '';
  Map<String, int> _files = <String, int>{};
  bool _scanning = false;
  int _progress = 0;
  bool _measuring = false;
  int _scanVersion = 0;
  int _filesVersion = 0;
  int _selected = 0;
  bool _shareOfTotal = false;
  String? _armedDelete;
  Timer? _disarm;

  String get _filter => looksLikeWindowsPath(widget.query) ? '' : widget.query.trim().toLowerCase();

  List<_SizeEntry> get _entries {
    final FolderSizeTree? tree = _tree;
    if (tree == null) return const <_SizeEntry>[];
    final List<_SizeEntry> entries = <_SizeEntry>[
      for (final String folder in tree.childrenOf(_current)) _SizeEntry(folder, tree.sizeOf(folder), isFolder: true),
      for (final MapEntry<String, int> file in _files.entries) _SizeEntry(file.key, file.value, isFolder: false),
    ]..sort((_SizeEntry a, _SizeEntry b) => b.size.compareTo(a.size));
    if (_filter.isEmpty) return entries;
    return entries.where((_SizeEntry entry) => entry.name.toLowerCase().contains(_filter)).toList(growable: false);
  }

  @override
  void initState() {
    super.initState();
    _root = Boxes.pref.getString(_folderKey) ?? '';
  }

  @override
  void didUpdateWidget(covariant WizardlyFolderSizeTool oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query) _selected = 0;
  }

  @override
  void dispose() {
    ++_scanVersion;
    _disarm?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  // ── Scanning ──────────────────────────────────────────────────────────────

  Future<void> _pickFolder() async {
    if (!FilePickerService.instance.isAvailable) {
      WizardlyScope.of(context).showMessage(FilePickerService.instance.unavailableReason);
      return;
    }
    final Directory? directory = await (DirectoryPicker()
          ..title = 'Folder to measure'
          ..initialDirectory = _root.isEmpty ? null : _root)
        .getDirectoryAsync();
    if (directory == null || !mounted) return;
    unawaited(_scan(directory.path));
  }

  Future<void> _scan(String folder) async {
    final WizardlyScope scope = WizardlyScope.of(context);
    final String root = normalizeFolderSizePath(folder);
    if (isDriveRootPath(root)) {
      scope.showMessage('Whole drives are not scanned. Pick a folder instead.');
      return;
    }
    if (!Directory(root).existsSync()) {
      scope.showMessage('That folder does not exist: $root');
      return;
    }
    final int version = ++_scanVersion;
    unawaited(Boxes.updateSettings(_folderKey, root));
    setState(() {
      _root = root;
      _scanning = true;
      _progress = 0;
      _measuring = false;
      _tree = null;
      _files = <String, int>{};
    });
    try {
      final FolderSizeTree tree = await scanFolderSizes(root, onProgress: (int count, bool measuring) {
        if (!mounted || version != _scanVersion) return;
        setState(() {
          _progress = count;
          _measuring = measuring;
        });
      });
      if (!mounted || version != _scanVersion) return;
      setState(() {
        _tree = tree;
        _scanning = false;
      });
      _enter(root);
    } catch (error) {
      if (!mounted || version != _scanVersion) return;
      setState(() => _scanning = false);
      scope.showMessage('Scan failed: $error');
    }
  }

  void _enter(String folder, {String? select}) {
    final int version = ++_filesVersion;
    setState(() {
      _current = folder;
      _files = <String, int>{};
      _selected = 0;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(listFilesSizes(folder).then((Map<String, int> files) {
      if (!mounted || version != _filesVersion) return;
      setState(() => _files = files);
      if (select != null) {
        final int index = _entries.indexWhere((_SizeEntry entry) => entry.path == select);
        if (index >= 0) _select(index);
      }
    }));
    if (select != null) {
      final int index = _entries.indexWhere((_SizeEntry entry) => entry.path == select);
      if (index >= 0) WidgetsBinding.instance.addPostFrameCallback((_) => _select(index));
    }
    if (widget.query.trim().isNotEmpty) WizardlyScope.of(context).setToolQuery('');
  }

  bool _goUp() {
    if (_tree == null || _current == _root) return false;
    _enter(folderSizeParent(_current), select: _current);
    return true;
  }

  void _select(int index) {
    final int count = _entries.length;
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

  _SizeEntry? get _selectedEntry {
    final List<_SizeEntry> entries = _entries;
    return entries.isEmpty ? null : entries[_selected.clamp(0, entries.length - 1)];
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  void _reveal(_SizeEntry entry) =>
      entry.isFolder ? WinUtils.open(entry.path) : WinUtils.open('explorer.exe', arguments: '/select,"${entry.path}"');

  /// The first call arms the delete; a second call within 3 seconds recycles it.
  void _requestDelete(_SizeEntry entry) {
    if (_armedDelete != entry.path) {
      _disarm?.cancel();
      setState(() => _armedDelete = entry.path);
      _disarm = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _armedDelete = null);
      });
      return;
    }
    _disarm?.cancel();
    _armedDelete = null;
    try {
      moveToRecycleBin(entry.path);
    } catch (error) {
      WizardlyScope.of(context).showMessage('Could not delete ${entry.name}: $error');
      setState(() {});
      return;
    }
    setState(() {
      if (entry.isFolder) {
        _tree!.remove(entry.path);
      } else {
        _tree!.remove(entry.path, fileSize: entry.size);
        _files.remove(entry.path);
      }
      _selected = _selected.clamp(0, (_entries.length - 1).clamp(0, 1 << 30));
    });
    WizardlyScope.of(context).showMessage('Moved ${entry.name} to the Recycle Bin.');
  }

  // ── Workspace hooks ───────────────────────────────────────────────────────

  @override
  void submit() {
    final String typed = widget.query.trim();
    if (looksLikeWindowsPath(typed)) {
      WizardlyScope.of(context).setToolQuery('');
      unawaited(_scan(typed));
      return;
    }
    final _SizeEntry? entry = _selectedEntry;
    if (_tree == null) {
      if (_root.isNotEmpty) {
        unawaited(_scan(_root));
      } else {
        unawaited(_pickFolder());
      }
    } else if (entry != null && entry.isFolder) {
      _enter(entry.path);
    } else if (entry != null) {
      _reveal(entry);
    }
  }

  @override
  bool navigateBack() {
    if (_scanning) {
      ++_scanVersion;
      setState(() => _scanning = false);
      return true;
    }
    if (widget.query.trim().isNotEmpty) return false;
    return _goUp();
  }

  @override
  KeyEventResult handleKey(KeyEvent event) {
    final LogicalKeyboardKey key = event.logicalKey;
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final bool down = event is KeyDownEvent;
    final bool emptyQuery = widget.query.isEmpty;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (down) submit();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && keyboard.isAltPressed) {
      if (down) _goUp();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      _select(_selected + (key == LogicalKeyboardKey.arrowUp ? -1 : 1));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp || key == LogicalKeyboardKey.pageDown) {
      _select(_selected + (key == LogicalKeyboardKey.pageUp ? -10 : 10));
      return KeyEventResult.handled;
    }
    // Left and right drill only while the search field is empty, so the caret still moves.
    if (emptyQuery && key == LogicalKeyboardKey.arrowLeft) {
      if (down) _goUp();
      return KeyEventResult.handled;
    }
    if (emptyQuery && key == LogicalKeyboardKey.arrowRight) {
      final _SizeEntry? entry = _selectedEntry;
      if (down && entry != null && entry.isFolder) _enter(entry.path);
      return KeyEventResult.handled;
    }
    if (keyboard.isControlPressed && key == LogicalKeyboardKey.keyO) {
      final _SizeEntry? entry = _selectedEntry;
      if (down) entry == null ? WinUtils.open(_current) : _reveal(entry);
      return KeyEventResult.handled;
    }
    if (keyboard.isControlPressed && key == LogicalKeyboardKey.delete) {
      final _SizeEntry? entry = _selectedEntry;
      if (down && entry != null) _requestDelete(entry);
      return KeyEventResult.handled;
    }
    if (keyboard.isControlPressed && key == LogicalKeyboardKey.keyB) {
      if (down) unawaited(_pickFolder());
      return KeyEventResult.handled;
    }
    if ((keyboard.isControlPressed && key == LogicalKeyboardKey.keyR) || key == LogicalKeyboardKey.f5) {
      if (down && _root.isNotEmpty) unawaited(_scan(_root));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    final FolderSizeTree? tree = _tree;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
        child: WizPathBar(
          path: _root,
          placeholder: 'Pick a folder to measure · or type a path and press Enter',
          onPick: () => unawaited(_pickFolder()),
          trailing: <Widget>[
            const SizedBox(width: 6),
            WizButton(tree == null ? 'Scan' : 'Rescan', Icons.radar_rounded,
                _root.isEmpty || _scanning ? null : () => unawaited(_scan(_root)),
                busy: _scanning, tooltip: 'Ctrl+R'),
          ],
        ),
      ),
      if (tree != null) _buildBreadcrumbs(tree),
      Container(
        padding: const EdgeInsets.fromLTRB(20, 5, 14, 5),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: s.line))),
        child: Row(children: <Widget>[
          SizedBox(width: 26, child: Text('', style: s.label)),
          SizedBox(width: 76, child: Text('SIZE', style: s.label)),
          SizedBox(
            width: 92,
            child: InkWell(
              canRequestFocus: false,
              onTap: () => setState(() => _shareOfTotal = !_shareOfTotal),
              child: Text(_shareOfTotal ? 'OF TOTAL ⇄' : 'OF FOLDER ⇄', style: s.label),
            ),
          ),
          Expanded(child: Text('NAME', style: s.label)),
        ]),
      ),
      Expanded(child: _buildBody(tree)),
      WizHints(<(String, String)>[
        ('↑↓', 'Select'),
        ('→ Enter', 'Open'),
        ('←', 'Up'),
        ('Ctrl+O', 'Show'),
        ('Ctrl+Del', 'Recycle'),
        ('Esc', _scanning ? 'Stop' : 'Back'),
      ]),
    ]);
  }

  Widget _buildBreadcrumbs(FolderSizeTree tree) {
    final WizStyle s = WizStyle.of(context);
    final List<String> crumbs = <String>[_root];
    if (_current != _root) {
      String path = _root;
      for (final String part in _current.substring(_root.length + 1).split('\\')) {
        path = '$path\\$part';
        crumbs.add(path);
      }
    }
    final int size = tree.sizeOf(_current);
    return Container(
      height: 30,
      padding: const EdgeInsets.only(left: 10, right: 12),
      child: Row(children: <Widget>[
        WizIconButton(Icons.arrow_upward_rounded, 'Up · ←', _current == _root ? null : _goUp, size: 15),
        Expanded(
          child: WindowsScrollView(
            scrollDirection: Axis.horizontal,
            reverse: true,
            showScrollbar: false,
            child: Row(children: <Widget>[
              for (int i = 0; i < crumbs.length; i++) ...<Widget>[
                if (i > 0) Icon(Icons.chevron_right_rounded, size: 14, color: s.faint),
                InkWell(
                  canRequestFocus: false,
                  borderRadius: BorderRadius.circular(3),
                  onTap: crumbs[i] == _current ? null : () => _enter(crumbs[i]),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                    child: Text(
                      i == 0 ? crumbs[i] : crumbs[i].substring(crumbs[i].lastIndexOf('\\') + 1),
                      style: s.text(11,
                          color: crumbs[i] == _current ? s.ink : s.muted,
                          weight: crumbs[i] == _current ? FontWeight.w700 : FontWeight.w500),
                    ),
                  ),
                ),
              ],
            ]),
          ),
        ),
        const SizedBox(width: 10),
        Text(getFileSize(size, 1), style: s.text(12, weight: FontWeight.w700, tabular: true)),
        if (_current != _root) ...<Widget>[
          const SizedBox(width: 6),
          Text('${(size / (tree.totalSize == 0 ? 1 : tree.totalSize) * 100).toStringAsFixed(1)}% of total',
              style: s.text(10.5, color: s.muted, tabular: true)),
        ],
      ]),
    );
  }

  Widget _buildBody(FolderSizeTree? tree) {
    final WizStyle s = WizStyle.of(context);
    if (_scanning) {
      return WizEmpty(
        Icons.radar_rounded,
        _measuring ? 'Measuring files…' : 'Listing files…',
        '${_progress == 0 ? 'Starting' : '$_progress files'} in $_root',
        action: const WizSpinner(),
      );
    }
    if (tree == null) {
      return WizEmpty(
        Icons.donut_small_outlined,
        'Measure a folder',
        _root.isEmpty
            ? 'Pick a folder, or type its path after “wiz size” and press Enter.'
            : 'Press Enter to scan $_root.',
        action: _root.isEmpty
            ? WizButton('Pick folder', Icons.folder_open_outlined, () => unawaited(_pickFolder()))
            : WizButton('Scan', Icons.radar_rounded, () => unawaited(_scan(_root))),
      );
    }
    final List<_SizeEntry> entries = _entries;
    if (entries.isEmpty) {
      return WizEmpty(Icons.inbox_outlined, _filter.isEmpty ? 'Empty folder' : 'No matches',
          _filter.isEmpty ? 'Nothing takes up space here.' : 'Nothing here matches “${widget.query.trim()}”.');
    }
    final int base = _shareOfTotal ? tree.totalSize : tree.sizeOf(_current);
    final int selected = _selected.clamp(0, entries.length - 1);
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.symmetric(vertical: 3),
      itemExtent: _rowHeight,
      itemCount: entries.length,
      itemBuilder: (BuildContext context, int index) {
        final _SizeEntry entry = entries[index];
        final double share = base <= 0 ? 0 : entry.size / base;
        final bool armed = _armedDelete == entry.path;
        final bool isSelected = index == selected;
        return WizRow(
          selected: isSelected,
          onTap: () => _select(index),
          onDoubleTap: () => entry.isFolder ? _enter(entry.path) : _reveal(entry),
          child: Row(children: <Widget>[
            SizedBox(
              width: 26,
              child: Icon(entry.isFolder ? Icons.folder_rounded : Icons.description_outlined,
                  size: 16, color: entry.isFolder ? s.accent.withValues(alpha: 0.85) : s.faint),
            ),
            SizedBox(
              width: 76,
              child: Text(getFileSize(entry.size, 1), style: s.text(11.5, weight: FontWeight.w700, tabular: true)),
            ),
            SizedBox(
              width: 92,
              child: Row(children: <Widget>[
                WizBar(share, width: 46, color: entry.isFolder ? null : s.muted),
                const SizedBox(width: 6),
                Text('${(share * 100).toStringAsFixed(share >= 0.1 ? 0 : 1)}%',
                    style: s.text(10, color: s.muted, tabular: true)),
              ]),
            ),
            Expanded(
              child: Text(entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: s.text(12, weight: entry.isFolder ? FontWeight.w600 : FontWeight.w500)),
            ),
            if (isSelected || armed) ...<Widget>[
              WizIconButton(entry.isFolder ? Icons.folder_open_outlined : Icons.open_in_new_rounded,
                  entry.isFolder ? 'Open in Explorer · Ctrl+O' : 'Show in Explorer · Ctrl+O', () => _reveal(entry),
                  size: 15),
              armed
                  ? WizButton('Recycle', Icons.delete_outline_rounded, () => _requestDelete(entry), danger: true)
                  : WizIconButton(
                      Icons.delete_outline_rounded, 'Move to Recycle Bin · Ctrl+Del', () => _requestDelete(entry),
                      size: 15),
            ],
          ]),
        );
      },
    );
  }
}
