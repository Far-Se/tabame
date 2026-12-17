import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../widgets/widgets/windows_scroll.dart';
import 'tools/wizardly_context_menu_tool.dart';
import 'tools/wizardly_find_text_tool.dart';
import 'tools/wizardly_folder_size_tool.dart';
import 'tools/wizardly_hosts_tool.dart';
import 'tools/wizardly_image_tool.dart';
import 'tools/wizardly_project_tool.dart';
import 'tools/wizardly_rename_tool.dart';
import 'tools/wizardly_wallpaper_tool.dart';
import 'wizardly_kit.dart';
import 'wizardly_tools.dart';

/// The `wiz ` launcher workspace: a hub listing the Wizardly tools, and each
/// tool with its own launcher-native UI. The first word after `wiz ` picks the
/// tool; whatever follows is that tool's query.
class LauncherWizardlyWorkspace extends StatefulWidget {
  const LauncherWizardlyWorkspace({
    super.key,
    required this.query,
    required this.onQueryChanged,
    required this.onSearchRequested,
    required this.onExit,
  });

  /// The text after `wiz `.
  final String query;

  /// Replaces the text after `wiz ` in the search field.
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onSearchRequested;
  final VoidCallback onExit;

  @override
  State<LauncherWizardlyWorkspace> createState() => LauncherWizardlyWorkspaceState();
}

class LauncherWizardlyWorkspaceState extends State<LauncherWizardlyWorkspace> {
  final Map<WizardlyTool, GlobalKey<WizardlyToolState<StatefulWidget>>> _toolKeys =
      <WizardlyTool, GlobalKey<WizardlyToolState<StatefulWidget>>>{
    for (final WizardlyTool tool in WizardlyTool.values)
      tool: GlobalKey<WizardlyToolState<StatefulWidget>>(debugLabel: tool.name),
  };

  /// Tools opened in this session stay alive, so switching keeps scans and edits.
  final List<WizardlyTool> _opened = <WizardlyTool>[];
  int _hubSelected = 0;
  String? _message;

  ({WizardlyTool? tool, String rest}) get _parsed => parseWizardlyQuery(widget.query);
  WizardlyTool? get _tool => _parsed.tool;
  WizardlyToolState<StatefulWidget>? get _toolState => _tool == null ? null : _toolKeys[_tool]!.currentState;

  List<WizardlyTool> get _hubTools =>
      WizardlyTool.values.where((WizardlyTool tool) => tool.matches(_parsed.rest)).toList(growable: false);

  @override
  void initState() {
    super.initState();
    _remember(_tool);
  }

  @override
  void didUpdateWidget(covariant LauncherWizardlyWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query == oldWidget.query) return;
    _remember(_tool);
    if (_tool == null) _hubSelected = _hubSelected.clamp(0, (_hubTools.length - 1).clamp(0, 1 << 20));
  }

  void _remember(WizardlyTool? tool) {
    if (tool != null && !_opened.contains(tool)) _opened.add(tool);
  }

  void _open(WizardlyTool tool) {
    _message = null;
    widget.onQueryChanged('${tool.keyword} ');
  }

  void _openHub() {
    _message = null;
    widget.onQueryChanged('');
  }

  void _setToolQuery(String rest) {
    final WizardlyTool? tool = _tool;
    if (tool == null) return;
    widget.onQueryChanged('${tool.keyword} $rest');
  }

  void _showMessage(String message) {
    if (mounted) setState(() => _message = message);
  }

  // ── Launcher hooks ────────────────────────────────────────────────────────

  void submit() {
    final WizardlyToolState<StatefulWidget>? state = _toolState;
    if (state != null) {
      state.submit();
      return;
    }
    final List<WizardlyTool> tools = _hubTools;
    if (tools.isNotEmpty) _open(tools[_hubSelected.clamp(0, tools.length - 1)]);
  }

  void navigateBack() {
    if (_message != null) {
      setState(() => _message = null);
      return;
    }
    final WizardlyTool? tool = _tool;
    if (tool != null) {
      if (_toolState?.navigateBack() ?? false) return;
      if (_parsed.rest.trim().isNotEmpty) {
        _setToolQuery('');
      } else {
        _openHub();
      }
      return;
    }
    if (widget.query.trim().isNotEmpty) {
      _openHub();
    } else {
      widget.onExit();
    }
  }

  KeyEventResult handleSearchKey(KeyEvent event) {
    if (!isWizardlyKeyDown(event)) return KeyEventResult.ignored;
    final LogicalKeyboardKey key = event.logicalKey;
    final bool control = HardwareKeyboard.instance.isControlPressed;
    final bool down = event is KeyDownEvent;

    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack || key == LogicalKeyboardKey.goBack) {
      if (down) navigateBack();
      return KeyEventResult.handled;
    }
    if (control) {
      const List<LogicalKeyboardKey> digits = <LogicalKeyboardKey>[
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
        LogicalKeyboardKey.digit5,
        LogicalKeyboardKey.digit6,
        LogicalKeyboardKey.digit7,
        LogicalKeyboardKey.digit8,
      ];
      final int index = digits.indexOf(key);
      if (index >= 0 && index < WizardlyTool.values.length) {
        if (down) _open(WizardlyTool.values[index]);
        return KeyEventResult.handled;
      }
    }

    final WizardlyToolState<StatefulWidget>? state = _toolState;
    if (state != null) return state.handleKey(event);

    final List<WizardlyTool> tools = _hubTools;
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      setState(() =>
          _hubSelected = stepWizardlyIndex(_hubSelected, key == LogicalKeyboardKey.arrowUp ? -1 : 1, tools.length));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (down) submit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final WizardlyTool? tool = _tool;
    final String rest = _parsed.rest;
    return WizardlyScope(
      focusSearch: widget.onSearchRequested,
      showMessage: _showMessage,
      setToolQuery: _setToolQuery,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        _buildTopBar(tool),
        if (_message != null)
          WizNotice(
            _message!,
            action: WizIconButton(Icons.close_rounded, 'Dismiss', () => setState(() => _message = null), size: 15),
          ),
        Expanded(
          child: Stack(children: <Widget>[
            for (final WizardlyTool opened in _opened)
              Positioned.fill(
                child: Offstage(
                  offstage: opened != tool,
                  child: TickerMode(
                    enabled: opened == tool,
                    child: _buildTool(opened, opened == tool ? rest : ''),
                  ),
                ),
              ),
            if (tool == null) Positioned.fill(child: _buildHub(rest)),
          ]),
        ),
      ]),
    );
  }

  Widget _buildTool(WizardlyTool tool, String query) {
    final GlobalKey<WizardlyToolState<StatefulWidget>> key = _toolKeys[tool]!;
    return switch (tool) {
      WizardlyTool.findText => WizardlyFindTextTool(key: key, query: query),
      WizardlyTool.folderSize => WizardlyFolderSizeTool(key: key, query: query),
      WizardlyTool.renameFiles => WizardlyRenameTool(key: key, query: query),
      WizardlyTool.projectOverview => WizardlyProjectTool(key: key, query: query),
      WizardlyTool.hostsEditor => WizardlyHostsTool(key: key, query: query),
      WizardlyTool.contextMenu => WizardlyContextMenuTool(key: key, query: query),
      WizardlyTool.wallpaper => WizardlyWallpaperTool(key: key, query: query),
      WizardlyTool.imageTools => WizardlyImageTool(key: key, query: query),
    };
  }

  Widget _buildTopBar(WizardlyTool? active) {
    final WizStyle s = WizStyle.of(context);
    return Container(
      height: 40,
      padding: const EdgeInsets.only(left: 12, right: 6),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: s.line))),
      child: Row(children: <Widget>[
        InkWell(
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(4),
          onTap: _openHub,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
              Icon(Icons.auto_fix_high_rounded, size: 17, color: s.accent),
              const SizedBox(width: 7),
              Text('Wizardly', style: s.text(13.5, weight: FontWeight.w700)),
            ]),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: WindowsScrollView(
            scrollDirection: Axis.horizontal,
            showScrollbar: false,
            clipBehavior: Clip.hardEdge,
            child: Row(children: <Widget>[
              for (int i = 0; i < WizardlyTool.values.length; i++) _buildTab(WizardlyTool.values[i], i, active),
            ]),
          ),
        ),
        WizIconButton(Icons.close_rounded, 'Back to launcher', widget.onExit),
      ]),
    );
  }

  Widget _buildTab(WizardlyTool tool, int index, WizardlyTool? active) {
    final WizStyle s = WizStyle.of(context);
    final bool selected = tool == active;
    return Tooltip(
      message: '${tool.label} · wiz ${tool.keyword} · Ctrl+${index + 1}',
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(
        canRequestFocus: false,
        onTap: () => _open(tool),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: selected ? s.accent : Colors.transparent, width: 2))),
          child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
            Icon(tool.icon, size: 15, color: selected ? s.accent : s.muted),
            if (selected) ...<Widget>[
              const SizedBox(width: 6),
              Text(tool.label, style: s.text(11.5, color: s.accent, weight: FontWeight.w600)),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _buildHub(String filter) {
    final WizStyle s = WizStyle.of(context);
    final List<WizardlyTool> tools = _hubTools;
    final int selected = tools.isEmpty ? -1 : _hubSelected.clamp(0, tools.length - 1);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      WizPaneHeader(filter.trim().isEmpty ? 'Tools' : 'Tools matching “${filter.trim()}”', count: '${tools.length}'),
      Expanded(
        child: tools.isEmpty
            ? const WizEmpty(
                Icons.search_off_rounded, 'No matching tool', 'Try a tool name such as “rename”, “hosts” or “size”.')
            : LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
                final int columns = constraints.maxWidth >= 620 ? 2 : 1;
                const double rowHeight = 58;
                return WindowsScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Wrap(children: <Widget>[
                    for (int i = 0; i < tools.length; i++)
                      SizedBox(
                        width: constraints.maxWidth / columns,
                        height: rowHeight,
                        child: WizRow(
                          selected: i == selected,
                          onTap: () => _open(tools[i]),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Row(children: <Widget>[
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: s.accent.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: s.accent.withValues(alpha: 0.22)),
                              ),
                              child: Icon(tools[i].icon, size: 17, color: s.accent),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Row(children: <Widget>[
                                      Flexible(
                                        child: Text(tools[i].label,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: s.text(12.5, weight: FontWeight.w700)),
                                      ),
                                      const SizedBox(width: 6),
                                      Text('wiz ${tools[i].keyword}',
                                          style: s.text(10, color: s.accent, weight: FontWeight.w600, mono: true)),
                                    ]),
                                    const SizedBox(height: 2),
                                    Text(tools[i].description,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: s.text(10.5, color: s.muted)),
                                  ]),
                            ),
                          ]),
                        ),
                      ),
                  ]),
                );
              }),
      ),
      const WizHints(<(String, String)>[
        ('↑↓', 'Select'),
        ('Enter', 'Open tool'),
        ('Ctrl+1…8', 'Jump to tool'),
        ('Esc', 'Exit'),
      ]),
    ]);
  }
}
