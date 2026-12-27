import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/cli_sessions/cli_ansi.dart';
import '../../services/cli_sessions/cli_output_buffer.dart';
import '../../services/cli_sessions/cli_session_service.dart';

/// The live output of a CLI session, newest line at the bottom. It follows new
/// output until the user scrolls up; then it holds still and offers a jump
/// back to the latest line.
class CliConsoleView extends StatefulWidget {
  const CliConsoleView({
    super.key,
    required this.session,
    this.accent,
    this.fontSize = 11.5,
    this.padding = const EdgeInsets.fromLTRB(12, 6, 12, 6),
    this.onEscape,
  });

  final CliSession session;
  final Color? accent;
  final double fontSize;
  final EdgeInsets padding;

  /// Esc while the output has focus (after selecting text).
  final VoidCallback? onEscape;

  @override
  State<CliConsoleView> createState() => _CliConsoleViewState();
}

class _CliConsoleViewState extends State<CliConsoleView> {
  final ScrollController _scroll = ScrollController();

  /// While set, the view shows output only up to this line.
  int? _frozenSeq;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_changed);
    _scroll.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant CliConsoleView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == widget.session) return;
    oldWidget.session.removeListener(_changed);
    widget.session.addListener(_changed);
    _frozenSeq = null;
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _onScroll() {
    final double offset = _scroll.offset;
    if (_frozenSeq == null && offset > 32) {
      final List<CliLine> lines = widget.session.output.lines;
      if (lines.isNotEmpty) setState(() => _frozenSeq = lines.last.seq);
    } else if (_frozenSeq != null && offset <= 2) {
      setState(() => _frozenSeq = null);
    }
  }

  void _jumpToLatest() {
    setState(() => _frozenSeq = null);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final _ConsolePalette palette = _ConsolePalette(
      ink: theme.colorScheme.onSurface,
      surface: theme.colorScheme.surface,
      accent: widget.accent ?? theme.colorScheme.primary,
      dark: theme.brightness == Brightness.dark,
    );
    final CliOutputBuffer output = widget.session.output;
    final List<CliLine> committed = output.lines;
    final List<CliLine> pending = _frozenSeq == null ? output.pendingLines : const <CliLine>[];

    int visibleCommitted = committed.length;
    final int? frozen = _frozenSeq;
    if (frozen != null && committed.isNotEmpty) {
      visibleCommitted = (frozen - committed.first.seq + 1).clamp(0, committed.length);
    }
    final int count = visibleCommitted + pending.length;
    final int newLines = committed.length - visibleCommitted + output.pendingLines.length;

    final TextStyle base = TextStyle(
      fontFamily: 'Consolas',
      fontFamilyFallback: const <String>['Cascadia Mono', 'monospace'],
      fontSize: widget.fontSize,
      height: 1.38,
      color: palette.text,
    );

    final Widget list = count == 0
        ? Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: widget.padding,
              child: Text(
                widget.session.isActive ? 'Waiting for output…' : 'No output.',
                style: base.copyWith(color: palette.muted),
              ),
            ),
          )
        // Reversed so the newest line stays in view as output arrives;
        // shrink-wrapped at the top so short output reads like a terminal
        // instead of sitting at the bottom of an empty pane.
        : Align(
            alignment: Alignment.topLeft,
            child: ListView.builder(
              controller: _scroll,
              reverse: true,
              shrinkWrap: true,
              padding: widget.padding,
              itemCount: count,
              itemBuilder: (BuildContext context, int index) {
                final int position = count - 1 - index;
                final CliLine line =
                    position < visibleCommitted ? committed[position] : pending[position - visibleCommitted];
                return _buildLine(line, base, palette);
              },
            ),
          );

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape && widget.onEscape != null) {
          widget.onEscape!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Stack(children: <Widget>[
        Positioned.fill(child: SelectionArea(child: list)),
        if (frozen != null)
          Positioned(
            right: 12,
            bottom: 8,
            child: _JumpToLatest(
              label: newLines > 0 ? '$newLines new line${newLines == 1 ? '' : 's'}' : 'Latest',
              palette: palette,
              onTap: _jumpToLatest,
            ),
          ),
      ]),
    );
  }

  Widget _buildLine(CliLine line, TextStyle base, _ConsolePalette palette) {
    switch (line.kind) {
      case CliLineKind.system:
        final String text = line.text;
        final bool failed = text.startsWith('✕') ||
            (text.startsWith('■ Exited') && !text.startsWith('■ Exited with code 0 '));
        return Text(
          text.isEmpty ? ' ' : text,
          style: base.copyWith(
            color: failed ? palette.danger : (text.startsWith('▶') ? palette.accent : palette.muted),
            fontWeight: FontWeight.w600,
          ),
        );
      case CliLineKind.input:
        return Text.rich(
          TextSpan(children: <InlineSpan>[
            TextSpan(text: '› ', style: TextStyle(color: palette.accent, fontWeight: FontWeight.w700)),
            TextSpan(text: line.text, style: TextStyle(color: palette.accent)),
          ]),
          style: base,
        );
      case CliLineKind.output:
      case CliLineKind.error:
        if (line.spans.isEmpty) return Text(' ', style: base);
        if (line.spans.length == 1 && line.spans.first.style.isPlain) return Text(line.spans.first.text, style: base);
        return Text.rich(
          TextSpan(children: <InlineSpan>[
            for (final CliSpan span in line.spans) TextSpan(text: span.text, style: palette.styleFor(span.style)),
          ]),
          style: base,
        );
    }
  }
}

class _JumpToLatest extends StatelessWidget {
  const _JumpToLatest({required this.label, required this.palette, required this.onTap});

  final String label;
  final _ConsolePalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Color.alphaBlend(palette.accent.withValues(alpha: 0.16), palette.surface),
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(5),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: palette.accent.withValues(alpha: 0.4)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
            Icon(Icons.arrow_downward_rounded, size: 13, color: palette.accent),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: palette.accent)),
          ]),
        ),
      ),
    );
  }
}

/// Terminal colors that stay readable on the current theme.
class _ConsolePalette {
  _ConsolePalette({required this.ink, required this.surface, required this.accent, required this.dark});

  final Color ink;
  final Color surface;
  final Color accent;
  final bool dark;

  Color get text => ink.withValues(alpha: 0.9);
  Color get muted => ink.withValues(alpha: 0.5);
  Color get danger => const Color(0xFFE5484D);

  static const List<int> _darkColors = <int>[
    0xFF6E6E6E, 0xFFF14C4C, 0xFF23D18B, 0xFFE5E510, 0xFF3B8EEA, 0xFFD670D6, 0xFF29B8DB, 0xFFCCCCCC, //
    0xFF8A8A8A, 0xFFF46F6F, 0xFF3EE6A0, 0xFFF5F543, 0xFF62A6F0, 0xFFE08DE0, 0xFF4CCBEA, 0xFFF2F2F2,
  ];
  static const List<int> _lightColors = <int>[
    0xFF1E1E1E, 0xFFC72E2E, 0xFF007A3D, 0xFF8A6D00, 0xFF0451A5, 0xFFA11FA1, 0xFF0A7E9C, 0xFF6B6B6B, //
    0xFF555555, 0xFFE03C3C, 0xFF0F9150, 0xFF9E7F00, 0xFF1A65C2, 0xFFB52BB5, 0xFF0B8FB0, 0xFF8A8A8A,
  ];
  static const List<int> _cubeLevels = <int>[0, 95, 135, 175, 215, 255];

  Color colorOf(CliColor color) {
    if (color.isRgb) return Color(0xFF000000 | color.value);
    final int index = color.value;
    if (index < 16) return Color((dark ? _darkColors : _lightColors)[index]);
    if (index < 232) {
      final int cube = index - 16;
      return Color.fromARGB(
          255, _cubeLevels[cube ~/ 36], _cubeLevels[(cube ~/ 6) % 6], _cubeLevels[cube % 6]);
    }
    final int gray = 8 + (index - 232) * 10;
    return Color.fromARGB(255, gray, gray, gray);
  }

  TextStyle styleFor(CliTextStyle style) {
    Color? foreground = style.foreground == null ? null : colorOf(style.foreground!);
    Color? background = style.background == null ? null : colorOf(style.background!);
    if (style.inverse) {
      final Color swappedBackground = foreground ?? text;
      foreground = background ?? surface;
      background = swappedBackground;
    }
    if (style.faint) foreground = (foreground ?? text).withValues(alpha: 0.6);
    return TextStyle(
      color: foreground,
      backgroundColor: background,
      fontWeight: style.bold ? FontWeight.w700 : null,
      fontStyle: style.italic ? FontStyle.italic : null,
      decoration: style.underline ? TextDecoration.underline : null,
    );
  }
}
