import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../models/classes/boxes.dart';
import '../../../../models/win32/win_utils.dart';
import '../../../../models/wizardly/image_processing.dart';
import '../../../../platform/file_picker_service.dart';
import '../wizardly_kit.dart';

enum _ImageMode { center, split }

enum _Aspect {
  tight('Tight', null),
  square('1:1', 1),
  rectangle('4:3', 4 / 3),
  portrait('4:5', 4 / 5),
  wide('16:9', 16 / 9),
  custom('Custom', null);

  const _Aspect(this.label, this.ratio);

  final String label;
  final double? ratio;
}

String _fileName(String path) => path.split(RegExp(r'[\\/]')).last;

String _extensionOf(String path) {
  final String name = _fileName(path);
  final int dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot).toLowerCase();
}

String _withoutExtension(String path) {
  final String name = _fileName(path);
  final int dot = name.lastIndexOf('.');
  return dot <= 0 ? name : name.substring(0, dot);
}

/// `wiz image`: two image utilities. Center trims transparent margins from a
/// folder of PNGs and re-centers them; Split cuts one image into a grid.
class WizardlyImageTool extends StatefulWidget {
  const WizardlyImageTool({super.key, required this.query});

  /// Filters the PNG list in Center mode; a typed path plus Enter opens it.
  final String query;

  @override
  State<WizardlyImageTool> createState() => _WizardlyImageToolState();
}

class _WizardlyImageToolState extends WizardlyToolState<WizardlyImageTool> {
  static const double _rowHeight = 30;

  _ImageMode _mode = _ImageMode.center;

  // Center
  String _folder = '';
  List<String> _pngs = <String>[];
  bool _loadingFolder = false;
  String? _selectedPng;
  _Aspect _aspect = _Aspect.tight;
  final TextEditingController _customW = TextEditingController(text: '3');
  final TextEditingController _customH = TextEditingController(text: '2');
  CenterImageAnalysis? _analysis;
  bool _analyzing = false;
  int _previewRequest = 0;
  bool _processing = false;
  int _processed = 0;
  Timer? _customDebounce;
  final ScrollController _scroll = ScrollController();

  // Split
  String _splitPath = '';
  Uint8List? _splitBytes;
  int _splitWidth = 0;
  int _splitHeight = 0;
  bool _loadingSplit = false;
  bool _splitting = false;
  String? _splitError;
  int _rows = 2;
  int _columns = 2;
  List<int> _rowCuts = <int>[];
  List<int> _columnCuts = <int>[];
  (bool, int)? _dragged; // (is row, index)

  List<String> get _visiblePngs {
    final String filter = widget.query.trim().toLowerCase();
    if (filter.isEmpty || looksLikeWindowsPath(filter)) return _pngs;
    return _pngs.where((String path) => _fileName(path).toLowerCase().contains(filter)).toList();
  }

  double? get _ratio {
    if (_aspect != _Aspect.custom) return _aspect.ratio;
    final double? w = double.tryParse(_customW.text.trim());
    final double? h = double.tryParse(_customH.text.trim());
    if (w == null || h == null || w <= 0 || h <= 0) return null;
    return w / h;
  }

  bool get _ratioValid => _aspect != _Aspect.custom || _ratio != null;

  @override
  void initState() {
    super.initState();
    _mode = Boxes.pref.getString('wizardlyImageMode') == 'split' ? _ImageMode.split : _ImageMode.center;
    final String folder = Boxes.pref.getString('wizardlyCenterFolder') ?? '';
    if (folder.isNotEmpty && Directory(folder).existsSync()) unawaited(_openFolder(folder));
  }

  @override
  void didUpdateWidget(covariant WizardlyImageTool oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query == oldWidget.query || _mode != _ImageMode.center) return;
    final List<String> visible = _visiblePngs;
    if (_selectedPng != null && visible.contains(_selectedPng)) return;
    unawaited(_selectPng(visible.isEmpty ? null : visible.first));
  }

  @override
  void dispose() {
    _customDebounce?.cancel();
    _customW.dispose();
    _customH.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _setMode(_ImageMode mode) {
    if (_mode == mode) return;
    setState(() => _mode = mode);
    unawaited(Boxes.updateSettings('wizardlyImageMode', mode.name));
  }

  bool _pickerAvailable() {
    if (FilePickerService.instance.isAvailable) return true;
    WizardlyScope.of(context).showMessage(FilePickerService.instance.unavailableReason);
    return false;
  }

  // ── Center ────────────────────────────────────────────────────────────────

  Future<void> _pickFolder() async {
    if (!_pickerAvailable()) return;
    final Directory? directory = await (DirectoryPicker()
          ..title = 'Folder of PNG images'
          ..initialDirectory = _folder.isEmpty ? null : _folder)
        .getDirectoryAsync();
    if (directory == null || !mounted) return;
    await _openFolder(directory.path);
  }

  Future<void> _openFolder(String folder) async {
    setState(() {
      _folder = folder;
      _loadingFolder = true;
      _pngs = <String>[];
      _selectedPng = null;
      _analysis = null;
    });
    unawaited(Boxes.updateSettings('wizardlyCenterFolder', folder));
    final List<String> pngs = <String>[];
    try {
      await for (final FileSystemEntity entity in Directory(folder).list(followLinks: false)) {
        if (entity is File && entity.path.toLowerCase().endsWith('.png')) pngs.add(entity.path);
      }
    } catch (error) {
      if (mounted) WizardlyScope.of(context).showMessage('Could not read $folder: $error');
    }
    pngs.sort((String a, String b) => _fileName(a).toLowerCase().compareTo(_fileName(b).toLowerCase()));
    if (!mounted || _folder != folder) return;
    setState(() {
      _pngs = pngs;
      _loadingFolder = false;
    });
    final List<String> visible = _visiblePngs;
    await _selectPng(visible.isEmpty ? null : visible.first);
  }

  Future<void> _selectPng(String? path) async {
    setState(() {
      _selectedPng = path;
      _analysis = null;
    });
    if (path == null) return;
    _ensureVisible(path);
    await _analyzeSelected();
  }

  void _ensureVisible(String path) {
    final int index = _visiblePngs.indexOf(path);
    if (index < 0 || !_scroll.hasClients) return;
    final double top = index * _rowHeight;
    final ScrollPosition position = _scroll.position;
    if (top < position.pixels) {
      _scroll.jumpTo(top.clamp(0.0, position.maxScrollExtent));
    } else if (top + _rowHeight > position.pixels + position.viewportDimension) {
      _scroll.jumpTo((top + _rowHeight - position.viewportDimension).clamp(0.0, position.maxScrollExtent));
    }
  }

  Future<void> _analyzeSelected() async {
    final String? path = _selectedPng;
    if (path == null || !_ratioValid) return;
    final int request = ++_previewRequest;
    final Uint8List? previous = _analysis?.sourceBytes;
    setState(() => _analyzing = true);
    try {
      final Uint8List bytes = previous ?? await File(path).readAsBytes();
      final CenterImageAnalysis analysis =
          await compute(analyzeCenterImage, CenterImageJob(bytes: bytes, aspectRatio: _ratio));
      if (!mounted || request != _previewRequest) return;
      setState(() {
        _analysis = analysis;
        _analyzing = false;
      });
    } catch (error) {
      if (!mounted || request != _previewRequest) return;
      setState(() => _analyzing = false);
      WizardlyScope.of(context).showMessage('Could not read ${_fileName(path)}: $error');
    }
  }

  void _setAspect(_Aspect aspect) {
    if (_aspect == aspect) return;
    setState(() => _aspect = aspect);
    unawaited(_analyzeSelected());
  }

  void _onCustomRatioChanged(String _) {
    setState(() {});
    _customDebounce?.cancel();
    _customDebounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted && _ratio != null) unawaited(_analyzeSelected());
    });
  }

  Future<void> _processAll() async {
    if (_processing || _pngs.isEmpty || !_ratioValid) return;
    final double? ratio = _ratio;
    final Directory output = Directory('$_folder\\Centered');
    final List<String> files = List<String>.of(_pngs);
    setState(() {
      _processing = true;
      _processed = 0;
    });
    int failed = 0;
    try {
      await output.create(recursive: true);
      for (final String path in files) {
        try {
          final Uint8List bytes = await File(path).readAsBytes();
          final CenterImageAnalysis analysis =
              await compute(analyzeCenterImage, CenterImageJob(bytes: bytes, aspectRatio: ratio));
          if (analysis.error != null) {
            failed++;
          } else {
            await File('${output.path}\\${_fileName(path)}').writeAsBytes(analysis.outputBytes, flush: true);
          }
        } catch (_) {
          failed++;
        }
        if (mounted) setState(() => _processed++);
      }
    } catch (error) {
      if (mounted) WizardlyScope.of(context).showMessage('Could not create ${output.path}: $error');
      if (mounted) setState(() => _processing = false);
      return;
    }
    if (!mounted) return;
    setState(() => _processing = false);
    final int saved = files.length - failed;
    WizardlyScope.of(context).showMessage(failed == 0
        ? 'Centered $saved PNG${saved == 1 ? '' : 's'} into ${output.path}'
        : 'Saved $saved PNG${saved == 1 ? '' : 's'} into ${output.path}; $failed could not be processed.');
  }

  // ── Split ─────────────────────────────────────────────────────────────────

  int get _maxRows => _splitHeight <= 0 ? 64 : math.min(64, _splitHeight);
  int get _maxColumns => _splitWidth <= 0 ? 64 : math.min(64, _splitWidth);

  Future<void> _pickSplitImage() async {
    if (!_pickerAvailable()) return;
    final File? file = await (OpenFilePicker()
          ..title = 'Image to split'
          ..filterSpecification = <String, String>{
            'Images (*.png; *.jpg; *.jpeg; *.bmp; *.gif)': '*.png;*.jpg;*.jpeg;*.bmp;*.gif',
          })
        .getFileAsync();
    if (file == null || !mounted) return;
    await _openSplitImage(file.path);
  }

  Future<void> _openSplitImage(String path) async {
    if (!splitImageExtensions.contains(_extensionOf(path))) {
      WizardlyScope.of(context).showMessage('Split works with PNG, JPG, BMP and GIF images.');
      return;
    }
    setState(() {
      _splitPath = path;
      _splitBytes = null;
      _loadingSplit = true;
      _splitError = null;
    });
    try {
      final Uint8List bytes = await File(path).readAsBytes();
      final SplitImageInfo info = await compute(inspectSplitImage, bytes);
      if (!mounted || _splitPath != path) return;
      setState(() {
        _loadingSplit = false;
        _splitError = info.error;
        _splitBytes = info.error == null ? bytes : null;
        _splitWidth = info.width;
        _splitHeight = info.height;
        _rows = _rows.clamp(1, _maxRows);
        _columns = _columns.clamp(1, _maxColumns);
        _resetCuts();
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingSplit = false;
        _splitError = '$error';
      });
    }
  }

  void _resetCuts() {
    _rowCuts = evenSplitDividers(_splitHeight, _rows);
    _columnCuts = evenSplitDividers(_splitWidth, _columns);
  }

  void _setGrid({int? rows, int? columns}) {
    setState(() {
      _rows = (rows ?? _rows).clamp(1, _maxRows);
      _columns = (columns ?? _columns).clamp(1, _maxColumns);
      _resetCuts();
    });
  }

  Future<void> _split() async {
    final Uint8List? bytes = _splitBytes;
    if (bytes == null || _splitting) return;
    final String extension = _extensionOf(_splitPath);
    final int rows = _rows;
    final int columns = _columns;
    setState(() => _splitting = true);
    try {
      final SplitImageResult result = await compute(
        splitImageIntoTiles,
        SplitImageJob(
          bytes: bytes,
          rowCuts: <int>[0, ..._rowCuts, _splitHeight],
          columnCuts: <int>[0, ..._columnCuts, _splitWidth],
          extension: extension,
        ),
      );
      if (result.error != null) throw Exception(result.error);
      final Directory output = Directory('${File(_splitPath).parent.path}\\Split');
      await output.create(recursive: true);
      final String base = _withoutExtension(_splitPath);
      int tile = 0;
      for (int row = 1; row <= rows; row++) {
        for (int column = 1; column <= columns; column++) {
          await File('${output.path}\\${base}_${row}_$column$extension')
              .writeAsBytes(result.tiles[tile++], flush: true);
        }
      }
      if (mounted) WizardlyScope.of(context).showMessage('Saved ${result.tiles.length} tiles into ${output.path}');
    } catch (error) {
      if (mounted) WizardlyScope.of(context).showMessage('Split failed: ${'$error'.replaceFirst('Exception: ', '')}');
    } finally {
      if (mounted) setState(() => _splitting = false);
    }
  }

  void _dragStart(Offset position, Size size) {
    if (_splitWidth <= 0 || _splitHeight <= 0) return;
    const double reach = 10;
    double best = reach;
    (bool, int)? hit;
    for (int i = 0; i < _columnCuts.length; i++) {
      final double distance = (position.dx - size.width * _columnCuts[i] / _splitWidth).abs();
      if (distance <= best) {
        best = distance;
        hit = (false, i);
      }
    }
    for (int i = 0; i < _rowCuts.length; i++) {
      final double distance = (position.dy - size.height * _rowCuts[i] / _splitHeight).abs();
      if (distance <= best) {
        best = distance;
        hit = (true, i);
      }
    }
    setState(() => _dragged = hit);
  }

  void _dragUpdate(Offset position, Size size) {
    final (bool, int)? dragged = _dragged;
    if (dragged == null) return;
    final (bool isRow, int index) = dragged;
    final List<int> cuts = isRow ? _rowCuts : _columnCuts;
    final int extent = isRow ? _splitHeight : _splitWidth;
    final double along = isRow ? position.dy / size.height : position.dx / size.width;
    final int previous = index == 0 ? 0 : cuts[index - 1];
    final int next = index == cuts.length - 1 ? extent : cuts[index + 1];
    if (next - previous < 2) return;
    final int value = (along * extent).round().clamp(previous + 1, next - 1);
    if (value != cuts[index]) setState(() => cuts[index] = value);
  }

  // ── Keys ──────────────────────────────────────────────────────────────────

  @override
  KeyEventResult handleKey(KeyEvent event) {
    if (!isWizardlyKeyDown(event)) return KeyEventResult.ignored;
    final bool ctrl = HardwareKeyboard.instance.isControlPressed;
    final LogicalKeyboardKey key = event.logicalKey;
    if (ctrl && (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight)) {
      _setMode(_mode == _ImageMode.center ? _ImageMode.split : _ImageMode.center);
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.keyB) {
      unawaited(_mode == _ImageMode.center ? _pickFolder() : _pickSplitImage());
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.enter) {
      unawaited(_mode == _ImageMode.center ? _processAll() : _split());
      return KeyEventResult.handled;
    }
    if (_mode == _ImageMode.center) {
      if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
        final List<String> visible = _visiblePngs;
        if (visible.isEmpty) return KeyEventResult.handled;
        final int index = _selectedPng == null ? -1 : visible.indexOf(_selectedPng!);
        unawaited(_selectPng(
            visible[stepWizardlyIndex(index, key == LogicalKeyboardKey.arrowDown ? 1 : -1, visible.length)]));
        return KeyEventResult.handled;
      }
      if (ctrl && key == LogicalKeyboardKey.keyO && _selectedPng != null) {
        WinUtils.open('explorer.exe', arguments: '/select,"$_selectedPng"');
        return KeyEventResult.handled;
      }
    } else if (_splitBytes != null && widget.query.isEmpty) {
      final bool shift = HardwareKeyboard.instance.isShiftPressed;
      // ↑↓ change rows and ←→ change columns; Shift steps by five.
      final int step = shift ? 5 : 1;
      if (key == LogicalKeyboardKey.arrowUp) return _gridKey(rows: _rows + step);
      if (key == LogicalKeyboardKey.arrowDown) return _gridKey(rows: _rows - step);
      if (key == LogicalKeyboardKey.arrowRight) return _gridKey(columns: _columns + step);
      if (key == LogicalKeyboardKey.arrowLeft) return _gridKey(columns: _columns - step);
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _gridKey({int? rows, int? columns}) {
    _setGrid(rows: rows, columns: columns);
    return KeyEventResult.handled;
  }

  @override
  void submit() {
    final String query = widget.query.trim().replaceAll('"', '');
    if (looksLikeWindowsPath(query)) {
      if (Directory(query).existsSync()) {
        _setMode(_ImageMode.center);
        unawaited(_openFolder(query));
        WizardlyScope.of(context).setToolQuery('');
        return;
      }
      if (File(query).existsSync()) {
        _setMode(_ImageMode.split);
        unawaited(_openSplitImage(query));
        WizardlyScope.of(context).setToolQuery('');
        return;
      }
      WizardlyScope.of(context).showMessage('Nothing found at $query');
      return;
    }
    if (_mode == _ImageMode.center && _folder.isEmpty) unawaited(_pickFolder());
    if (_mode == _ImageMode.split && _splitBytes == null) unawaited(_pickSplitImage());
  }

  // ── UI ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    final bool center = _mode == _ImageMode.center;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Row(children: <Widget>[
            WizChip('Center PNGs',
                icon: Icons.filter_center_focus_rounded, selected: center, onTap: () => _setMode(_ImageMode.center)),
            const SizedBox(width: 5),
            WizChip('Split image',
                icon: Icons.grid_view_rounded, selected: !center, onTap: () => _setMode(_ImageMode.split)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                center
                    ? 'Trims transparent margins and re-centers every PNG into \\Centered.'
                    : 'Cuts one image into a grid of tiles saved into \\Split.',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: s.text(10.5, color: s.muted),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          if (center)
            WizPathBar(
              path: _folder,
              placeholder: 'Pick a folder of PNG images',
              onPick: () => unawaited(_pickFolder()),
              trailing: <Widget>[
                const SizedBox(width: 6),
                WizButton(
                  _processing ? '$_processed / ${_pngs.length}' : 'Center all',
                  Icons.auto_fix_high_rounded,
                  _processing || _pngs.isEmpty || !_ratioValid ? null : () => unawaited(_processAll()),
                  busy: _processing,
                  tooltip: 'Ctrl+Enter',
                ),
              ],
            )
          else
            WizPathBar(
              path: _splitPath,
              placeholder: 'Pick an image to split',
              icon: Icons.image_outlined,
              pickLabel: 'Open',
              onPick: () => unawaited(_pickSplitImage()),
              trailing: <Widget>[
                const SizedBox(width: 6),
                WizButton(
                  'Split ${_rows * _columns}',
                  Icons.grid_view_rounded,
                  _splitBytes == null || _splitting ? null : () => unawaited(_split()),
                  busy: _splitting,
                  tooltip: 'Ctrl+Enter',
                ),
              ],
            ),
          const SizedBox(height: 8),
          if (center) _buildAspectRow(s) else _buildGridRow(s),
        ]),
      ),
      Divider(height: 1, color: s.line),
      Expanded(child: center ? _buildCenter(s) : _buildSplit(s)),
      WizHints(center
          ? const <(String, String)>[
              ('↑↓', 'image'),
              ('Ctrl+Enter', 'center all'),
              ('Ctrl+B', 'folder'),
              ('Ctrl+O', 'reveal'),
              ('Ctrl+←→', 'mode'),
            ]
          : const <(String, String)>[
              ('↑↓', 'rows'),
              ('←→', 'columns'),
              ('Shift', '×5'),
              ('Ctrl+Enter', 'split'),
              ('Ctrl+B', 'open'),
              ('Ctrl+←→', 'mode'),
            ]),
    ]);
  }

  Widget _buildAspectRow(WizStyle s) {
    return Row(children: <Widget>[
      Text('CANVAS', style: s.label),
      const SizedBox(width: 8),
      Expanded(
        child: Wrap(spacing: 5, runSpacing: 5, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
          for (final _Aspect aspect in _Aspect.values)
            WizChip(aspect.label, selected: _aspect == aspect, onTap: () => _setAspect(aspect)),
          if (_aspect == _Aspect.custom) ...<Widget>[
            SizedBox(
              width: 44,
              child: WizField(
                  controller: _customW,
                  mono: true,
                  textAlign: TextAlign.center,
                  error: _ratio == null,
                  onChanged: _onCustomRatioChanged),
            ),
            Text(':', style: s.text(12, color: s.muted)),
            SizedBox(
              width: 44,
              child: WizField(
                  controller: _customH,
                  mono: true,
                  textAlign: TextAlign.center,
                  error: _ratio == null,
                  onChanged: _onCustomRatioChanged),
            ),
          ],
        ]),
      ),
    ]);
  }

  Widget _buildGridRow(WizStyle s) {
    return Row(children: <Widget>[
      WizStepper(label: 'Rows', value: _rows, max: _maxRows, onChanged: (int value) => _setGrid(rows: value)),
      const SizedBox(width: 6),
      WizStepper(
          label: 'Columns', value: _columns, max: _maxColumns, onChanged: (int value) => _setGrid(columns: value)),
      const SizedBox(width: 6),
      WizIconButton(Icons.restart_alt_rounded, 'Even spacing', _splitBytes == null ? null : () => _setGrid()),
      const Spacer(),
      if (_splitBytes != null)
        Text('$_splitWidth × $_splitHeight px', style: s.text(10.5, color: s.muted, tabular: true)),
    ]);
  }

  Widget _buildCenter(WizStyle s) {
    if (_folder.isEmpty) {
      return WizEmpty(
        Icons.filter_center_focus_rounded,
        'Center transparent PNGs',
        'Pick a folder, or type its path and press Enter. Results go into a Centered subfolder; originals are untouched.',
        action: WizButton('Pick folder', Icons.folder_open_outlined, () => unawaited(_pickFolder())),
      );
    }
    if (_loadingFolder) return const Center(child: WizSpinner());
    final List<String> visible = _visiblePngs;
    if (_pngs.isEmpty) {
      return const WizEmpty(Icons.image_not_supported_outlined, 'No PNG images here', 'This folder has no .png files.');
    }
    return LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
      final bool wide = constraints.maxWidth >= 600;
      final Widget list = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        WizPaneHeader('Images', count: '${visible.length}'),
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(vertical: 4),
            itemExtent: _rowHeight,
            itemCount: visible.length,
            itemBuilder: (BuildContext context, int index) {
              final String path = visible[index];
              return WizRow(
                selected: path == _selectedPng,
                onTap: () => unawaited(_selectPng(path)),
                child: Row(children: <Widget>[
                  Icon(Icons.image_outlined, size: 14, color: s.faint),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_fileName(path),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(11.5, weight: FontWeight.w600)),
                  ),
                ]),
              );
            },
          ),
        ),
      ]);
      final Widget preview = _buildCenterPreview(s);
      if (wide) {
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          SizedBox(width: math.min(260, constraints.maxWidth * 0.36), child: list),
          VerticalDivider(width: 1, color: s.line),
          Expanded(child: preview),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        SizedBox(height: constraints.maxHeight * 0.35, child: list),
        Divider(height: 1, color: s.line),
        Expanded(child: preview),
      ]);
    });
  }

  Widget _buildCenterPreview(WizStyle s) {
    final CenterImageAnalysis? analysis = _analysis;
    final String detail;
    if (!_ratioValid) {
      detail = 'Enter a custom ratio like 3:2';
    } else if (analysis == null) {
      detail = _selectedPng == null ? 'Select an image' : 'Measuring…';
    } else if (analysis.error != null) {
      detail = analysis.error!;
    } else {
      detail = '${analysis.sourceWidth}×${analysis.sourceHeight} → ${analysis.outputWidth}×${analysis.outputHeight} px'
          '${analysis.hasTransparentMargin ? '' : ' · no transparent margin'}';
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      WizPaneHeader('Before · After', count: detail, busy: _analyzing),
      Expanded(
        child: analysis == null || analysis.error != null
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.all(12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                  Expanded(
                    child: _Checkerboard(
                      label: 'SOURCE',
                      child: CustomPaint(
                        foregroundPainter: _CropBoundsPainter(
                          left: analysis.cropLeft / math.max(1, analysis.sourceWidth),
                          top: analysis.cropTop / math.max(1, analysis.sourceHeight),
                          width: analysis.cropWidth / math.max(1, analysis.sourceWidth),
                          height: analysis.cropHeight / math.max(1, analysis.sourceHeight),
                          color: s.accent,
                        ),
                        child: Image.memory(analysis.sourceBytes, gaplessPlayback: true),
                      ),
                      aspect: analysis.sourceWidth / math.max(1, analysis.sourceHeight),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _Checkerboard(
                      label: 'OUTPUT',
                      aspect: analysis.outputWidth / math.max(1, analysis.outputHeight),
                      child: Image.memory(analysis.outputBytes, gaplessPlayback: true),
                    ),
                  ),
                ]),
              ),
      ),
    ]);
  }

  Widget _buildSplit(WizStyle s) {
    if (_loadingSplit) return const Center(child: WizSpinner());
    final Uint8List? bytes = _splitBytes;
    if (bytes == null) {
      return WizEmpty(
        Icons.grid_view_rounded,
        _splitError ?? 'Split an image into tiles',
        _splitError == null
            ? 'Open an image, or type its path and press Enter. Drag the grid lines to adjust each cut.'
            : 'Try another image.',
        action: WizButton('Open image', Icons.image_outlined, () => unawaited(_pickSplitImage())),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Center(
        child: AspectRatio(
          aspectRatio: _splitWidth / math.max(1, _splitHeight),
          child: LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
            final Size size = constraints.biggest;
            return MouseRegion(
              cursor: _dragged == null ? SystemMouseCursors.precise : SystemMouseCursors.grabbing,
              child: GestureDetector(
                onPanStart: (DragStartDetails details) => _dragStart(details.localPosition, size),
                onPanUpdate: (DragUpdateDetails details) => _dragUpdate(details.localPosition, size),
                onPanEnd: (_) => setState(() => _dragged = null),
                onPanCancel: () => setState(() => _dragged = null),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    image: const DecorationImage(
                      image: AssetImage('resources/images/checkerboard.png'),
                      repeat: ImageRepeat.repeat,
                    ),
                    border: Border.all(color: s.line),
                  ),
                  child: CustomPaint(
                    foregroundPainter: _GridPainter(
                      rows: _rowCuts.map((int cut) => cut / _splitHeight).toList(),
                      columns: _columnCuts.map((int cut) => cut / _splitWidth).toList(),
                      dragged: _dragged,
                      color: s.accent,
                    ),
                    child: Image.memory(bytes, fit: BoxFit.fill, gaplessPlayback: true),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}

class _Checkerboard extends StatelessWidget {
  const _Checkerboard({required this.label, required this.aspect, required this.child});

  final String label;
  final double aspect;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      Text(label, style: s.label),
      const SizedBox(height: 5),
      Expanded(
        child: Center(
          child: AspectRatio(
            aspectRatio: aspect.isFinite && aspect > 0 ? aspect : 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                image: const DecorationImage(
                  image: AssetImage('resources/images/checkerboard.png'),
                  repeat: ImageRepeat.repeat,
                ),
                border: Border.all(color: s.line),
              ),
              child: SizedBox.expand(child: FittedBox(child: child)),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// Outlines the visible-pixel bounds over the source preview.
class _CropBoundsPainter extends CustomPainter {
  const _CropBoundsPainter(
      {required this.left, required this.top, required this.width, required this.height, required this.color});

  final double left;
  final double top;
  final double width;
  final double height;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Rect.fromLTWH(left * size.width, top * size.height, width * size.width, height * size.height);
    canvas.drawRect(
      rect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1, size.shortestSide / 200)
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_CropBoundsPainter old) =>
      old.left != left || old.top != top || old.width != width || old.height != height || old.color != color;
}

class _GridPainter extends CustomPainter {
  const _GridPainter({required this.rows, required this.columns, required this.dragged, required this.color});

  /// Cut positions as fractions of the image height / width.
  final List<double> rows;
  final List<double> columns;
  final (bool, int)? dragged;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint shadow = Paint()
      ..color = Colors.black.withValues(alpha: 0.45)
      ..strokeWidth = 3;
    for (int i = 0; i < columns.length; i++) {
      final double x = columns[i] * size.width;
      final bool active = dragged == (false, i);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), shadow);
      canvas.drawLine(
          Offset(x, 0),
          Offset(x, size.height),
          Paint()
            ..color = active ? Colors.white : color
            ..strokeWidth = active ? 2 : 1.4);
    }
    for (int i = 0; i < rows.length; i++) {
      final double y = rows[i] * size.height;
      final bool active = dragged == (true, i);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), shadow);
      canvas.drawLine(
          Offset(0, y),
          Offset(size.width, y),
          Paint()
            ..color = active ? Colors.white : color
            ..strokeWidth = active ? 2 : 1.4);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) =>
      !listEquals(old.rows, rows) || !listEquals(old.columns, columns) || old.dragged != dragged || old.color != color;
}
