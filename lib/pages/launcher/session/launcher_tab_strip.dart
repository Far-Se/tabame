import 'package:flutter/gestures.dart' show kMiddleMouseButton;
import 'package:flutter/material.dart';

import '../launcher_corners.dart';
import 'launcher_session.dart';

/// The launcher's tab row: one chip per tab, a new-tab button, and the
/// session toggle. Colours come from the active launcher design so the strip
/// sits naturally in every theme.
class LauncherTabStrip extends StatelessWidget {
  const LauncherTabStrip({
    super.key,
    required this.session,
    required this.accent,
    required this.onSurface,
    required this.onSelect,
    required this.onClose,
    required this.onNewTab,
    required this.onToggleSession,
  });

  final LauncherSession session;
  final Color accent;
  final Color onSurface;
  final ValueChanged<LauncherTab> onSelect;
  final ValueChanged<LauncherTab> onClose;
  final VoidCallback onNewTab;
  final VoidCallback onToggleSession;

  static const double height = 24;
  static const double _maxTabWidth = 168;

  @override
  Widget build(BuildContext context) {
    final List<LauncherTab> tabs = session.tabs;
    final LauncherTab? active = session.activeTab;
    final TextStyle base = (Theme.of(context).textTheme.bodySmall ?? const TextStyle()).copyWith(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      height: 1.1,
      letterSpacing: 0.1,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: SizedBox(
        height: height,
        child: Row(
          children: <Widget>[
            Expanded(
              child: Row(
                children: <Widget>[
                  for (int index = 0; index < tabs.length; index++) ...<Widget>[
                    if (index > 0) const SizedBox(width: 3),
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: _maxTabWidth),
                        child: _LauncherTabChip(
                          key: ValueKey<int>(tabs[index].id),
                          number: index + 1,
                          title: tabs[index].title,
                          isActive: identical(tabs[index], active),
                          accent: accent,
                          onSurface: onSurface,
                          textStyle: base,
                          onTap: () => onSelect(tabs[index]),
                          onClose: () => onClose(tabs[index]),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 3),
                  _StripButton(
                    tooltip: session.canOpenTab ? 'New tab (Ctrl+T)' : 'All ${LauncherSession.maxTabs} tabs are open',
                    accent: accent,
                    onSurface: onSurface,
                    onTap: session.canOpenTab ? onNewTab : null,
                    child: Icon(Icons.add_rounded, size: 14, color: onSurface.withAlpha(session.canOpenTab ? 170 : 70)),
                  ),
                ],
              ),
            ),
            if (session.canSave) ...<Widget>[
              const SizedBox(width: 8),
              _StripButton(
                tooltip: session.saveSession
                    ? 'Session saved: the launcher reopens where you left it (Ctrl+S to stop)'
                    : 'Save session (Ctrl+S): keep tabs, plugins and pages when the launcher closes',
                accent: accent,
                onSurface: onSurface,
                selected: session.saveSession,
                onTap: onToggleSession,
                padding: const EdgeInsets.symmetric(horizontal: 7),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      session.saveSession ? Icons.bookmark_added_rounded : Icons.bookmark_border_rounded,
                      size: 12,
                      color: session.saveSession ? accent : onSurface.withAlpha(140),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      session.saveSession ? 'Saved' : 'Save',
                      style: base.copyWith(
                        fontSize: 10.5,
                        color: session.saveSession ? accent : onSurface.withAlpha(150),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LauncherTabChip extends StatefulWidget {
  const _LauncherTabChip({
    super.key,
    required this.number,
    required this.title,
    required this.isActive,
    required this.accent,
    required this.onSurface,
    required this.textStyle,
    required this.onTap,
    required this.onClose,
  });

  final int number;
  final String title;
  final bool isActive;
  final Color accent;
  final Color onSurface;
  final TextStyle textStyle;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  State<_LauncherTabChip> createState() => _LauncherTabChipState();
}

class _LauncherTabChipState extends State<_LauncherTabChip> {
  bool _hovered = false;
  bool _closeHovered = false;

  @override
  Widget build(BuildContext context) {
    final bool active = widget.isActive;
    final Color accent = widget.accent;
    final Color onSurface = widget.onSurface;
    final Color fill = active
        ? accent.withAlpha(_hovered ? 38 : 28)
        : _hovered
            ? onSurface.withAlpha(16)
            : Colors.transparent;
    final Color edge = active
        ? accent.withAlpha(95)
        : _hovered
            ? onSurface.withAlpha(45)
            : onSurface.withAlpha(22);
    final bool showClose = active || _hovered;

    return Tooltip(
      message: '${widget.title}  ·  Ctrl+${widget.number}',
      waitDuration: const Duration(milliseconds: 700),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _closeHovered = false;
        }),
        child: Listener(
          // Middle-click closes, as in a browser.
          onPointerDown: (PointerDownEvent event) {
            if ((event.buttons & kMiddleMouseButton) != 0) widget.onClose();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Container(
              height: LauncherTabStrip.height,
              padding: const EdgeInsets.only(left: 7, right: 3),
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: edge),
              ).withLauncherCorners(),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    '${widget.number}',
                    style: widget.textStyle.copyWith(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      color: active ? accent : onSurface.withAlpha(105),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: widget.textStyle.copyWith(
                        color: onSurface.withAlpha(active
                            ? 235
                            : _hovered
                                ? 200
                                : 150),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  // The close target keeps its space when hidden so hovering a
                  // tab never shifts its neighbours.
                  Opacity(
                    opacity: showClose ? 1 : 0,
                    child: MouseRegion(
                      onEnter: (_) => setState(() => _closeHovered = true),
                      onExit: (_) => setState(() => _closeHovered = false),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: showClose ? widget.onClose : null,
                        child: Container(
                          width: 16,
                          height: 16,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _closeHovered ? onSurface.withAlpha(30) : Colors.transparent,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Icon(
                            Icons.close_rounded,
                            size: 11,
                            color: onSurface.withAlpha(_closeHovered ? 220 : 140),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StripButton extends StatefulWidget {
  const _StripButton({
    required this.tooltip,
    required this.accent,
    required this.onSurface,
    required this.onTap,
    required this.child,
    this.selected = false,
    this.padding = EdgeInsets.zero,
  });

  final String tooltip;
  final Color accent;
  final Color onSurface;
  final VoidCallback? onTap;
  final Widget child;
  final bool selected;
  final EdgeInsets padding;

  @override
  State<_StripButton> createState() => _StripButtonState();
}

class _StripButtonState extends State<_StripButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onTap != null;
    final Color tint = widget.selected ? widget.accent : widget.onSurface;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            height: LauncherTabStrip.height,
            constraints: const BoxConstraints(minWidth: LauncherTabStrip.height),
            padding: widget.padding,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: tint.withAlpha(widget.selected ? (_hovered && enabled ? 40 : 24) : (_hovered && enabled ? 18 : 0)),
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: tint.withAlpha(widget.selected ? 70 : (_hovered && enabled ? 45 : 22))),
            ).withLauncherCorners(),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// A small bookmark button at the right edge of the search field that turns
/// on Save Session, so the feature can be found without knowing Ctrl+S. It
/// is shown only while the session is not saved: once it is, the tab strip's
/// Save button takes over.
class LauncherSaveSessionButton extends StatefulWidget {
  const LauncherSaveSessionButton({
    super.key,
    required this.accent,
    required this.onSurface,
    required this.onTap,
  });

  final Color accent;
  final Color onSurface;
  final VoidCallback onTap;

  static const double size = 22;

  @override
  State<LauncherSaveSessionButton> createState() => _LauncherSaveSessionButtonState();
}

class _LauncherSaveSessionButtonState extends State<LauncherSaveSessionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final Color tint = _hovered ? widget.accent : widget.onSurface;
    return Tooltip(
      message: 'Save session (Ctrl+S): keep tabs, plugins and pages when the launcher closes',
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: LauncherSaveSessionButton.size,
            height: LauncherSaveSessionButton.size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: tint.withAlpha(_hovered ? 24 : 0),
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: tint.withAlpha(_hovered ? 60 : 0)),
            ).withLauncherCorners(),
            child: Icon(
              Icons.bookmark_border_rounded,
              size: 14,
              color: _hovered ? widget.accent : widget.onSurface.withAlpha(120),
            ),
          ),
        ),
      ),
    );
  }
}
