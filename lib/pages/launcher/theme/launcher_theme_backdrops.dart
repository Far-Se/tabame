part of 'launcher_theme_panel.dart';

extension _LauncherThemeBackdrops on LauncherThemePanelState {
  Widget _buildBackdrops() => _section('Backdrop', <Widget>[
        Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
          for (final MapEntry<String, String> source
              in const <String, String>{'': 'None', 'builtIn': 'Built-in', 'custom': 'Custom'}.entries)
            ChoiceChip(
              label: Text(source.value),
              selected: _palette.backdropType == source.key,
              showCheckmark: false,
              onSelected: _importing
                  ? null
                  : (bool _) => _edit(() {
                        _palette.backdropType = source.key;
                        _syncBackdrop(_palette);
                      }),
            ),
        ]),
        if (_palette.backdropType == 'builtIn') ...<Widget>[
          const SizedBox(height: 12),
          LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) => Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (int index = 0; index < Globals.totalGradients; index++)
                        _backdropTile('resources/gradient/gradient$index.jpg', (constraints.maxWidth - 12) / 3,
                            builtIn: true, label: 'Gradient ${index + 1}'),
                    ],
                  )),
        ],
        if (_palette.backdropType == 'custom') ...<Widget>[
          const SizedBox(height: 10),
          Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _importing ? null : () => unawaited(_importBackdrops()),
                icon: _importing
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.add_photo_alternate_outlined, size: 16),
                label: Text(_importing ? 'Importing images…' : 'Add images'),
              )),
          if (_palette.backdropImages.isEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Add an image to use behind this design.', style: _text(size: 11, color: _muted))),
          const SizedBox(height: 10),
          LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) => Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final String path in _palette.backdropImages)
                        _backdropTile(path, (constraints.maxWidth - 6) / 2),
                    ],
                  )),
        ],
        if (_palette.backdropType.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          _slider('Backdrop opacity', _palette.backdropOpacity * 100, 0, 100,
              (double value) => _palette.backdropOpacity = value / 100,
              suffix: '%'),
        ],
      ]);

  void _syncBackdrop(ThemeColors palette) {
    if (palette.backdropType == 'builtIn') {
      if (!palette.backdropPath.startsWith('resources/gradient/')) {
        palette.backdropPath = QuickMenuFunctions.defaultBackdropPath;
      }
    } else if (palette.backdropType == 'custom') {
      if (!palette.backdropImages.contains(palette.backdropPath)) {
        palette.backdropPath = palette.backdropImages.isEmpty ? '' : palette.backdropImages.first;
      }
    } else {
      palette.backdropPath = '';
    }
  }

  Widget _backdropTile(String path, double width, {bool builtIn = false, String? label}) {
    final bool selected = _palette.backdropPath == path;
    final String name = label ?? File(path).uri.pathSegments.last;
    final Widget image = builtIn
        ? Image.asset(path, fit: BoxFit.cover, cacheWidth: 240, errorBuilder: _imageError)
        : Image.file(File(path), fit: BoxFit.cover, cacheWidth: 240, errorBuilder: _imageError);
    return SizedBox(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Semantics(
          button: true,
          selected: selected,
          label: 'Use $name',
          child: Tooltip(
            message: name,
            child: InkWell(
              onTap: _importing ? null : () => _edit(() => _palette.backdropPath = path),
              child: Container(
                height: 64,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                    border: Border.all(color: selected ? _accent : _line, width: 2),
                    borderRadius: BorderRadius.circular(6)),
                child: Stack(fit: StackFit.expand, children: <Widget>[
                  image,
                  if (selected)
                    const Align(
                        alignment: Alignment.topRight,
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: Colors.black54),
                          child: Padding(
                              padding: EdgeInsets.all(2),
                              child: Icon(Icons.check_rounded, color: Colors.white, size: 16)),
                        )),
                ]),
              ),
            ),
          ),
        ),
        if (!builtIn)
          Row(children: <Widget>[
            Expanded(
                child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: _text(size: 10, color: _muted))),
            IconButton(
              tooltip: 'Remove image',
              onPressed: _importing
                  ? null
                  : () => _edit(() {
                        _palette.backdropImages = List<String>.of(_palette.backdropImages)..remove(path);
                        _syncBackdrop(_palette);
                      }),
              icon: const Icon(Icons.close_rounded, size: 14),
              visualDensity: VisualDensity.compact,
            ),
          ]),
      ]),
    );
  }

  Widget _imageError(BuildContext context, Object error, StackTrace? stack) => ColoredBox(
      color: _ink.withValues(alpha: 0.06), child: Icon(Icons.broken_image_outlined, color: _muted, size: 20));

  Future<void> _importBackdrops() async {
    if (_importing) return;
    if (!FilePickerService.instance.isAvailable) {
      _showMessage(FilePickerService.instance.unavailableReason);
      return;
    }
    // Keep the destination stable even if Launcher closes during the picker.
    final LauncherDesign targetDesign = user.launcherDesign;
    final bool dark = _darkPalette;
    final bool wasKeptOpen = QuickMenuFunctions.keepOpen;
    QuickMenuFunctions.keepOpen = true;
    _setImporting(true);
    int failed = 0;
    final List<String> imported = <String>[];
    try {
      final List<File> files = await (OpenFilePicker()
            ..title = 'Add Launcher backdrop images'
            ..filterSpecification = <String, String>{'Images': '*.jpg;*.jpeg;*.png;*.webp'})
          .getFilesAsync();
      if (files.isEmpty) return;
      final String directory = AppPaths.cachePath('backdrops', forWrite: true);
      await Directory(directory).create(recursive: true);
      final int batch = DateTime.now().microsecondsSinceEpoch;
      for (int index = 0; index < files.length; index++) {
        final String path = '$directory${Platform.pathSeparator}launcher_${batch}_$index.jpg';
        try {
          await compute(_cacheLauncherBackdrop, <String, String>{'source': files[index].path, 'target': path});
          imported.add(path);
        } catch (error) {
          failed++;
        }
      }
      if (imported.isNotEmpty) {
        final LauncherDesignThemeSet targetSet = user.launcherDesignThemes[targetDesign.displayName]!;
        final ThemeColors targetPalette = dark ? targetSet.darkTheme : targetSet.lightTheme;
        targetPalette.backdropImages = <String>[...targetPalette.backdropImages, ...imported];
        if (targetPalette.backdropType == 'custom') targetPalette.backdropPath = imported.first;
        if (dark) {
          targetSet.darkThemeCustomized = true;
        } else {
          targetSet.lightThemeCustomized = true;
        }
        await _save();
      }
      if (failed > 0) _showMessage('Could not import $failed image${failed == 1 ? '' : 's'}. Try another file.');
    } catch (error, stack) {
      debugPrint('Launcher theme backdrop import: $error\n$stack');
      _showMessage('Could not import these images. Try again.');
    } finally {
      QuickMenuFunctions.keepOpen = wasKeptOpen;
      _setImporting(false);
    }
  }
}

Future<void> _cacheLauncherBackdrop(Map<String, String> args) async {
  final img.Image? decoded = img.decodeImage(await File(args['source']!).readAsBytes());
  if (decoded == null) throw const FormatException('Unsupported backdrop image');
  final img.Image resized = decoded.width > 1200 ? img.copyResize(decoded, width: 1200) : decoded;
  await File(args['target']!).writeAsBytes(img.encodeJpg(resized, quality: 90));
}
