part of 'launcher_theme_panel.dart';

extension _LauncherThemeControls on LauncherThemePanelState {
  static const List<String> _colorLabels = <String>['Background', 'Text', 'Accent'];

  List<Color> get _colors => <Color>[_palette.background, _palette.text, _palette.accent];

  Widget _buildColors() => _section('Palette', <Widget>[
        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          for (int index = 0; index < _colorLabels.length; index++)
            OutlinedButton(
              style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10)),
              onPressed: () => unawaited(_pickColor(index)),
              child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                      color: _colors[index], border: Border.all(color: _line), borderRadius: BorderRadius.circular(6)),
                ),
                const SizedBox(width: 8),
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(_colorLabels[index], style: _text(weight: FontWeight.w600)),
                  Text('#${_colors[index].toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
                      style: _text(size: 10, color: _muted)),
                ]),
              ]),
            ),
        ]),
        const SizedBox(height: 12),
        Text('Presets', style: _text(size: 11, color: _muted)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
          for (final List<int> preset in (_darkPalette ? darkThemeOptions : lightThemeOptions).take(24))
            Tooltip(
              message: 'Apply palette ${(_darkPalette ? darkThemeOptions : lightThemeOptions).indexOf(preset) + 1}',
              child: Semantics(
                label: 'Apply palette ${(_darkPalette ? darkThemeOptions : lightThemeOptions).indexOf(preset) + 1}',
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => _edit(() {
                    _palette.background = Color(preset[0]);
                    _palette.text = Color(preset[1]);
                    _palette.accent = Color(preset[2]);
                  }),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(border: Border.all(color: _line), borderRadius: BorderRadius.circular(6)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                      for (final int color in preset) Container(width: 16, height: 20, color: Color(color)),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      ]);

  Future<void> _pickColor(int index) async {
    Color pending = _colors[index];
    final bool? apply = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('${_colorLabels[index]} color'),
        content: SingleChildScrollView(
          child: CustomColorPicker(
            startColor: pending,
            themeOptions: _darkPalette ? darkThemeOptions : lightThemeOptions,
            colorIndex: index,
            onColorChanged: (Color color) => pending = color,
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Apply')),
        ],
      ),
    );
    if (apply != true || !mounted) return;
    _edit(() {
      switch (index) {
        case 0:
          _palette.background = pending;
        case 1:
          _palette.text = pending;
        case 2:
          _palette.accent = pending;
      }
    });
  }

  Widget _buildTypography() => _section('Typography', <Widget>[
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text('Use custom fonts', style: _text(weight: FontWeight.w600)),
          subtitle:
              Text('Replace this design’s built-in type with the fonts below.', style: _text(size: 11, color: _muted)),
          value: user.launcherUseCustomFont,
          onChanged: (bool value) => _edit(() => user.launcherUseCustomFont = value, appearance: false),
        ),
        const SizedBox(height: 6),
        for (final bool entry in <bool>[false, true])
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton(
              onPressed: () => _pickFont(entry),
              style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft, padding: const EdgeInsets.all(10)),
              child: Row(children: <Widget>[
                const Icon(Icons.text_fields_rounded, size: 18),
                const SizedBox(width: 10),
                Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(entry ? 'Result font' : 'Interface font', style: _text(size: 11, color: _muted)),
                  Text(entry ? _palette.entryFontFamily : _palette.uiFontFamily,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: _text(weight: FontWeight.w600)),
                  Text(
                      '${entry ? _palette.entryFontWeight : _palette.uiFontWeight}${(entry ? _palette.entryFontItalic : _palette.uiFontItalic) ? ' · Italic' : ''}',
                      style: _text(size: 10, color: _muted)),
                ])),
                const Icon(Icons.chevron_right_rounded, size: 16),
              ]),
            ),
          ),
        _slider('Base font size', _palette.baseFontSize, 8, 16, (double value) => _palette.baseFontSize = value,
            suffix: 'px'),
      ]);

  void _pickFont(bool entry) {
    showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        content: SizedBox(
          width: 400,
          height: 500,
          child: FontPicker(
            initialFontFamily: entry ? _palette.entryFontFamily : _palette.uiFontFamily,
            showInDialog: true,
            onFontChanged: (PickerFont font) {
              if (!mounted) return;
              _edit(() {
                if (entry) {
                  _palette.entryFontFamily = font.fontFamily;
                  _palette.entryFontWeight = font.fontWeight.value;
                  _palette.entryFontItalic = font.fontStyle == FontStyle.italic;
                } else {
                  _palette.uiFontFamily = font.fontFamily;
                  _palette.uiFontWeight = font.fontWeight.value;
                  _palette.uiFontItalic = font.fontStyle == FontStyle.italic;
                }
                if (_darkPalette) {
                  user.launcherDarkFontCustomized = true;
                } else {
                  user.launcherLightFontCustomized = true;
                }
                user.launcherUseCustomFont = true;
              }, appearance: false);
            },
          ),
        ),
      ),
    );
  }
}
