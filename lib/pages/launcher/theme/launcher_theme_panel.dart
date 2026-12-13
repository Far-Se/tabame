import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import '../../../models/classes/boxes.dart';
import '../../../models/classes/saved_maps.dart';
import '../../../models/design_settings.dart';
import '../../../models/globals.dart';
import '../../../models/settings.dart';
import '../../../models/util/theme_colors.dart';
import '../../../platform/app_paths.dart';
import '../../../platform/file_picker_service.dart';
import '../../../widgets/widgets/color_picker.dart';
import '../../../widgets/widgets/font_picker/models/picker_font.dart';
import '../../../widgets/widgets/font_picker/ui/font_picker.dart';
import '../../../widgets/widgets/panel_opacity_gradient_editor.dart';
import '../launcher_corners.dart';
import '../launcher_design.dart';

part 'launcher_theme_controls.dart';
part 'launcher_theme_backdrops.dart';

/// An embedded launcher workspace; the shared search field filters the sidebar.
class LauncherThemePanel extends StatefulWidget {
  const LauncherThemePanel({
    super.key,
    required this.query,
    required this.fileSearchPreviewBuilder,
    required this.onSearchRequested,
    required this.onExit,
  });

  final String query;
  final WidgetBuilder fileSearchPreviewBuilder;
  final VoidCallback onSearchRequested;
  final VoidCallback onExit;

  @override
  State<LauncherThemePanel> createState() => LauncherThemePanelState();
}

class LauncherThemePanelState extends State<LauncherThemePanel> {
  static const double _designExtent = 38;
  final FocusNode _designFocus = FocusNode(debugLabel: 'Launcher theme designs');
  final ScrollController _designScroll = ScrollController();
  final ScrollController _settingsScroll = ScrollController();
  final List<LauncherDesign> _designs = List<LauncherDesign>.of(LauncherDesign.values)
    ..sort((LauncherDesign a, LauncherDesign b) => a.displayName.compareTo(b.displayName));
  late bool _darkPalette;
  bool _switching = false;
  bool _importing = false;
  String? _message;

  ThemeColors get _palette => _darkPalette ? user.launcherDarkTheme : user.launcherLightTheme;
  Color get _ink => Theme.of(context).colorScheme.onSurface;
  Color get _muted => _ink.withValues(alpha: 0.62);
  Color get _line => _ink.withValues(alpha: 0.12);
  Color get _accent => LauncherTheme.accentOf(context);
  bool get _busy => _switching || _importing;
  List<LauncherDesign> get _visibleDesigns {
    final String query = widget.query.trim().toLowerCase();
    return _designs
        .where((LauncherDesign design) =>
            design.displayName.toLowerCase().contains(query) || design.name.toLowerCase().contains(query))
        .toList(growable: false);
  }

  @override
  void initState() {
    super.initState();
    _darkPalette = user.themeTypeMode == ThemeType.dark;
    _revealDesign();
  }

  @override
  void didUpdateWidget(covariant LauncherThemePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query) _revealDesign();
  }

  @override
  void dispose() {
    _designFocus.dispose();
    _designScroll.dispose();
    _settingsScroll.dispose();
    super.dispose();
  }

  void _revealDesign() {
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!mounted || !_designScroll.hasClients) return;
      final int index = _visibleDesigns.indexOf(user.launcherDesign);
      final ScrollPosition position = _designScroll.position;
      final double offset = index < 0 ? 0 : index * _designExtent - (position.viewportDimension - _designExtent) / 2;
      _designScroll.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
    });
  }

  void focusDesigns() {
    _designFocus.requestFocus();
    _revealDesign();
  }

  KeyEventResult handleSearchKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) widget.onExit();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
        event.logicalKey == LogicalKeyboardKey.tab ||
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) focusDesigns();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleDesignKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final List<LauncherDesign> designs = _visibleDesigns;
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.home ||
        key == LogicalKeyboardKey.end) {
      if (designs.isEmpty || _busy) return KeyEventResult.handled;
      final int current = designs.indexOf(user.launcherDesign);
      if (key == LogicalKeyboardKey.arrowUp && current == 0) {
        widget.onSearchRequested();
      } else {
        final int next = switch (key) {
          LogicalKeyboardKey.home => 0,
          LogicalKeyboardKey.end => designs.length - 1,
          LogicalKeyboardKey.arrowUp => (current - 1).clamp(0, designs.length - 1),
          _ => (current + 1).clamp(0, designs.length - 1),
        };
        unawaited(_switchDesign(designs[next]));
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) _designFocus.nextFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _switchDesign(LauncherDesign design) async {
    if (_busy || design == user.launcherDesign) return;
    setState(() {
      _switching = true;
      _message = null;
    });
    try {
      await Boxes.switchLauncherDesign(design);
      if (mounted) _revealDesign();
    } catch (error, stack) {
      debugPrint('Launcher theme design: $error\n$stack');
      if (mounted) setState(() => _message = 'Could not save this design. Try again.');
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  void _edit(VoidCallback update, {bool appearance = true, bool save = true}) {
    if (_busy) return;
    setState(() {
      update();
      if (appearance) {
        if (_darkPalette) {
          user.launcherDarkThemeCustomized = true;
        } else {
          user.launcherLightThemeCustomized = true;
        }
      }
      _message = null;
    });
    Globals.themeChangeNotifier.value = !Globals.themeChangeNotifier.value;
    if (save) unawaited(_save());
  }

  Future<void> _save() async {
    try {
      await Boxes.saveLauncherDesignSettings(notify: true);
      await QuickMenuFunctions.refreshQuickMenu();
    } catch (error, stack) {
      debugPrint('Launcher theme settings: $error\n$stack');
      if (mounted) setState(() => _message = 'Could not save these settings. Try again.');
    }
  }

  void _showMessage(String message) {
    if (mounted) setState(() => _message = message);
  }

  void _setImporting(bool value) {
    if (mounted) setState(() => _importing = value);
  }

  Future<void> _resetDesign() async {
    final LauncherDesign design = user.launcherDesign;
    final bool? reset = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('Reset ${design.displayName}?'),
        content: const Text('Restore both palettes, fonts, corners, backdrops and titlebar to the design defaults.'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Reset design')),
        ],
      ),
    );
    if (reset != true || !mounted) return;
    _edit(() {
      user.launcherDesignThemes[design.displayName] =
          DesignSettings.createDefaultLauncherDesignThemes()[design.displayName]!.copyWith();
    }, appearance: false);
  }

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (FocusNode node, KeyEvent event) {
            if (event is KeyDownEvent &&
                (event.logicalKey == LogicalKeyboardKey.escape ||
                    (event.logicalKey == LogicalKeyboardKey.keyF && HardwareKeyboard.instance.isControlPressed))) {
              widget.onSearchRequested();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                child: Row(children: <Widget>[
                  Icon(Icons.tune_rounded, size: 18, color: _accent),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Launcher theme', style: _text(size: 14, weight: FontWeight.w700))),
                  TextButton(onPressed: widget.onExit, child: const Text('Done')),
                ]),
              ),
              Expanded(
                child: LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
                  final bool compact = constraints.maxWidth < 500;
                  final Widget sidebar = _buildSidebar(compact);
                  final Widget settings = ExcludeFocus(
                    excluding: _importing,
                    child: IgnorePointer(ignoring: _importing, child: _buildSettings()),
                  );
                  return compact
                      ? Column(children: <Widget>[SizedBox(height: 126, child: sidebar), Expanded(child: settings)])
                      : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                          SizedBox(width: (constraints.maxWidth * 0.28).clamp(150, 200), child: sidebar),
                          Expanded(child: settings),
                        ]);
                }),
              ),
            ],
          ),
        ),
      );

  Widget _buildSidebar(bool compact) {
    final List<LauncherDesign> designs = _visibleDesigns;
    return Container(
      decoration: BoxDecoration(
        color: _ink.withValues(alpha: 0.025),
        border: compact ? Border(bottom: BorderSide(color: _line)) : Border(right: BorderSide(color: _line)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Text('${designs.length} DESIGNS', style: _text(size: 10, color: _muted, weight: FontWeight.w700)),
        ),
        Expanded(
          child: Focus(
            focusNode: _designFocus,
            onKeyEvent: _handleDesignKey,
            onFocusChange: (bool _) {
              if (mounted) setState(() {});
            },
            child: DecoratedBox(
              decoration:
                  BoxDecoration(border: Border.all(color: _designFocus.hasFocus ? _accent : Colors.transparent)),
              child: designs.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text('No matching designs.\nEdit the search above.', style: _text(color: _muted)))
                  : Scrollbar(
                      controller: _designScroll,
                      child: ListView.builder(
                        controller: _designScroll,
                        itemExtent: _designExtent,
                        itemCount: designs.length,
                        itemBuilder: (BuildContext context, int index) {
                          final LauncherDesign design = designs[index];
                          final bool selected = design == user.launcherDesign;
                          return Semantics(
                            selected: selected,
                            button: true,
                            child: Material(
                              color: selected ? _accent.withValues(alpha: 0.12) : Colors.transparent,
                              child: InkWell(
                                canRequestFocus: false,
                                onTap: _busy ? null : () => unawaited(_switchDesign(design)),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  child: Row(children: <Widget>[
                                    Expanded(
                                        child: Text(design.displayName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: _text(weight: selected ? FontWeight.w700 : FontWeight.w400))),
                                    const SizedBox(width: 4),
                                    SizedBox(
                                        width: 14,
                                        child: selected ? Icon(Icons.check_rounded, size: 14, color: _accent) : null),
                                  ]),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ),
        ),
        if (!compact)
          Padding(
              padding: const EdgeInsets.all(12),
              child: Text(r'Type $theme + a name to filter designs.', style: _text(size: 11, color: _muted))),
      ]),
    );
  }

  Widget _buildSettings() => Scrollbar(
        controller: _settingsScroll,
        child: ListView(
          controller: _settingsScroll,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
          children: <Widget>[
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Text(user.launcherDesign.displayName, style: _text(size: 20, weight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('Changes apply live and save for this design.', style: _text(size: 11, color: _muted)),
              ])),
              IconButton(
                  tooltip: 'Reset this design',
                  onPressed: _busy ? null : _resetDesign,
                  icon: const Icon(Icons.restart_alt_rounded, size: 19)),
            ]),
            const SizedBox(height: 14),
            Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
              for (final bool dark in <bool>[false, true])
                ChoiceChip(
                  label: Text(dark ? 'Dark palette' : 'Light palette'),
                  avatar: Icon(dark ? Icons.dark_mode_outlined : Icons.light_mode_outlined, size: 14),
                  selected: _darkPalette == dark,
                  showCheckmark: false,
                  onSelected: _busy ? null : (bool _) => setState(() => _darkPalette = dark),
                ),
            ]),
            const SizedBox(height: 6),
            Text(
                _darkPalette == (user.themeTypeMode == ThemeType.dark)
                    ? 'Editing the palette currently shown in Launcher.'
                    : 'This palette appears when Launcher uses ${_darkPalette ? 'dark' : 'light'} mode.',
                style: _text(size: 11, color: _muted)),
            if (_message != null)
              Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_message!, style: _text(color: Theme.of(context).colorScheme.error))),
            const SizedBox(height: 16),
            _buildColors(),
            _section('Corners & frame', <Widget>[
              _slider('Corner radius', _palette.borderRadius, 0, 40, (double value) => _palette.borderRadius = value,
                  suffix: 'px'),
              Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
                for (final ThemeCornerShape shape in ThemeCornerShape.values)
                  ChoiceChip(
                    label: Text(switch (shape) {
                      ThemeCornerShape.round => 'Round',
                      ThemeCornerShape.squircle => 'Squircle',
                      ThemeCornerShape.bevel => 'Bevel'
                    }),
                    selected: _palette.cornerShape == shape,
                    onSelected: (bool _) => _edit(() => _palette.cornerShape = shape),
                    showCheckmark: false,
                  ),
              ]),
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text('Show titlebar', style: _text(weight: FontWeight.w600)),
                subtitle: Text('Saved separately for this design.', style: _text(size: 11, color: _muted)),
                value: user.launcherShowTitlebar,
                onChanged: (bool value) => _edit(() => user.launcherShowTitlebar = value, appearance: false),
              ),
            ]),
            _buildTypography(),
            _section('Transparency', <Widget>[
              Text('Set the opacity and direction across the launcher surface.', style: _text(size: 11, color: _muted)),
              const SizedBox(height: 10),
              PanelOpacityGradientEditor(
                key: ValueKey<String>('${user.launcherDesign.name}:$_darkPalette'),
                points: _palette.panelOpacityPoints,
                begin: _palette.panelOpacityBegin,
                end: _palette.panelOpacityEnd,
                onChanged: (List<double> points) => _edit(() => _palette.panelOpacityPoints = points),
                onBeginChanged: (String value) => _edit(() => _palette.panelOpacityBegin = value),
                onEndChanged: (String value) => _edit(() => _palette.panelOpacityEnd = value),
              ),
            ]),
            _buildBackdrops(),
            _section('File search preview', <Widget>[
              Text(
                '${user.launcherDesign.displayName} · ${user.themeTypeMode == ThemeType.dark ? 'Dark' : 'Light'} mode · Sample files',
                style: _text(size: 11, color: _muted),
              ),
              const SizedBox(height: 14),
              LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
                final double width = MediaQuery.sizeOf(context).width.clamp(600.0, 1200.0);
                return SizedBox(
                  width: constraints.maxWidth,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: width,
                      child: MediaQuery(
                        data: MediaQuery.of(context).copyWith(size: Size(width, 700)),
                        child: widget.fileSearchPreviewBuilder(context),
                      ),
                    ),
                  ),
                );
              }),
            ]),
          ],
        ),
      );

  TextStyle _text({double size = 12, FontWeight weight = FontWeight.w400, Color? color}) =>
      launcherTextStyle(TextStyle(fontSize: size, fontWeight: weight, color: color ?? _ink, height: 1.35));

  Widget _section(String title, List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _ink.withValues(alpha: 0.025),
          border: Border.all(color: _line),
          borderRadius: BorderRadius.circular(10),
        ).withLauncherCorners(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Text(title, style: _text(size: 13, weight: FontWeight.w700)),
          const SizedBox(height: 10),
          ...children,
        ]),
      );

  Widget _slider(String label, double value, double min, double max, ValueChanged<double> update,
          {String suffix = ''}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Row(children: <Widget>[
          Expanded(child: Text(label, style: _text())),
          Text('${value.round()}$suffix', style: _text(color: _muted)),
        ]),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: (max - min).round(),
          label: '${value.round()}$suffix',
          onChanged: (double value) => _edit(() => update(value), save: false),
          onChangeEnd: (double _) => unawaited(_save()),
        ),
      ]);
}
