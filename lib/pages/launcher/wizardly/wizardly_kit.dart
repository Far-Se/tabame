import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../widgets/widgets/windows_scroll.dart';
import '../launcher_design.dart';

// Shared pieces for the Wizardly launcher workspaces: one visual language
// (dense rows, hairline borders, accent only on what is active) for every tool.

/// Callbacks a Wizardly tool uses to talk to the launcher around it.
class WizardlyScope extends InheritedWidget {
  const WizardlyScope({
    super.key,
    required this.focusSearch,
    required this.showMessage,
    required this.setToolQuery,
    required super.child,
  });

  /// Returns keyboard focus to the launcher's search field.
  final VoidCallback focusSearch;

  /// Shows a dismissible note above the workspace.
  final void Function(String message) showMessage;

  /// Replaces the text the user typed after the tool keyword.
  final void Function(String rest) setToolQuery;

  static WizardlyScope of(BuildContext context) {
    final WizardlyScope? scope = context.dependOnInheritedWidgetOfExactType<WizardlyScope>();
    assert(scope != null, 'No WizardlyScope above this tool');
    return scope!;
  }

  @override
  bool updateShouldNotify(WizardlyScope oldWidget) => false;
}

/// The contract between the workspace host and each tool. Keys arrive here only
/// while the launcher's search field has focus; text fields inside a tool
/// handle their own keys.
abstract class WizardlyToolState<T extends StatefulWidget> extends State<T> {
  KeyEventResult handleKey(KeyEvent event) => KeyEventResult.ignored;

  /// Enter in the search field.
  void submit() {}

  /// Steps back inside the tool (closes a detail, leaves a subfolder, …).
  /// Returns false when there is nothing to step back from.
  bool navigateBack() => false;
}

bool isWizardlyKeyDown(KeyEvent event) => event is KeyDownEvent || event is KeyRepeatEvent;

/// Whether [text] looks like an absolute Windows path (`C:\…` or `\\server\…`).
bool looksLikeWindowsPath(String text) => RegExp(r'^(?:[A-Za-z]:[\\/]|\\\\)').hasMatch(text.trim());

/// Moves [index] by [delta] within [count] items, clamped to the ends.
int stepWizardlyIndex(int index, int delta, int count) => count == 0 ? 0 : (index + delta).clamp(0, count - 1);

class WizStyle {
  WizStyle.of(BuildContext context)
      : ink = Theme.of(context).colorScheme.onSurface,
        accent = LauncherTheme.accentOf(context),
        _base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();

  final Color ink;
  final Color accent;
  final TextStyle _base;

  Color get line => ink.withValues(alpha: 0.10);
  Color get muted => ink.withValues(alpha: 0.60);
  Color get faint => ink.withValues(alpha: 0.40);
  Color get panel => ink.withValues(alpha: 0.025);
  static const Color danger = Color(0xFFE5484D);
  static const Color warning = Color(0xFFE59A1A);
  static const Color success = Color(0xFF2EA66A);

  TextStyle text(double size,
          {Color? color, FontWeight weight = FontWeight.w500, bool tabular = false, bool mono = false}) =>
      mono
          ? TextStyle(
              fontFamily: 'Consolas',
              fontFamilyFallback: const <String>['Cascadia Mono', 'monospace'],
              fontSize: size,
              color: color ?? ink,
              fontWeight: weight == FontWeight.w500 ? FontWeight.w400 : weight,
              height: 1.35,
            )
          : launcherTextStyle(_base.copyWith(
              fontSize: size,
              color: color ?? ink,
              fontWeight: weight,
              height: 1.25,
              fontFeatures: tabular ? const <ui.FontFeature>[ui.FontFeature.tabularFigures()] : null,
            ));

  /// Small uppercase column and section labels.
  TextStyle get label => text(9.5, color: muted, weight: FontWeight.w600).copyWith(letterSpacing: 0.8);
}

/// An icon button that never takes focus, so typing stays in the search field.
class WizIconButton extends StatelessWidget {
  const WizIconButton(this.icon, this.tooltip, this.onPressed, {super.key, this.color, this.size = 17});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    return ExcludeFocus(
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: size),
        color: color ?? s.muted,
        disabledColor: s.ink.withValues(alpha: 0.2),
        padding: const EdgeInsets.all(6),
        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

class WizButton extends StatelessWidget {
  const WizButton(this.text, this.icon, this.onPressed,
      {super.key, this.quiet = false, this.danger = false, this.tooltip, this.busy = false});

  final String text;
  final IconData icon;
  final VoidCallback? onPressed;

  /// Neutral instead of accent-tinted, for secondary actions.
  final bool quiet;
  final bool danger;
  final String? tooltip;

  /// Shows a spinner in place of the icon.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    final Color tone = danger ? WizStyle.danger : (quiet ? s.ink : s.accent);
    final Widget button = TextButton.icon(
      onPressed: onPressed,
      icon: busy
          ? SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.6, color: tone))
          : Icon(icon, size: 15),
      label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
      style: TextButton.styleFrom(
        foregroundColor: tone,
        disabledForegroundColor: s.faint,
        backgroundColor: quiet ? s.ink.withValues(alpha: 0.04) : tone.withValues(alpha: 0.12),
        textStyle: s.text(11, weight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        minimumSize: const Size(0, 28),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(5),
          side: BorderSide(color: quiet ? s.line : tone.withValues(alpha: 0.28)),
        ),
      ),
    );
    return ExcludeFocus(child: tooltip == null ? button : Tooltip(message: tooltip, child: button));
  }
}

/// A bordered on/off chip for options.
class WizChip extends StatelessWidget {
  const WizChip(this.label, {super.key, required this.selected, required this.onTap, this.icon, this.tooltip});

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    final Color tone = selected ? s.accent : s.muted;
    final Widget chip = InkWell(
      canRequestFocus: false,
      borderRadius: BorderRadius.circular(4),
      onTap: onTap,
      child: Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? s.accent.withValues(alpha: 0.13) : null,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: selected ? s.accent.withValues(alpha: 0.45) : s.line),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          if (icon != null) ...<Widget>[Icon(icon, size: 13, color: tone), const SizedBox(width: 5)],
          Text(label, style: s.text(10.5, color: tone, weight: FontWeight.w600)),
        ]),
      ),
    );
    return tooltip == null
        ? chip
        : Tooltip(message: tooltip, waitDuration: const Duration(milliseconds: 500), child: chip);
  }
}

/// A dense single-line text field. Esc returns focus to the search field.
class WizField extends StatelessWidget {
  const WizField({
    super.key,
    required this.controller,
    this.hint,
    this.label,
    this.onChanged,
    this.onSubmitted,
    this.mono = false,
    this.enabled = true,
    this.error = false,
    this.focusNode,
    this.keyboardType,
    this.textAlign = TextAlign.start,
  });

  final TextEditingController controller;
  final String? hint;
  final String? label;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool mono;
  final bool enabled;
  final bool error;
  final FocusNode? focusNode;
  final TextInputType? keyboardType;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    final Color border = error ? WizStyle.danger.withValues(alpha: 0.7) : s.line;
    final Widget field = TextField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      keyboardType: keyboardType,
      textAlign: textAlign,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      style: s.text(11.5, mono: mono),
      cursorWidth: 1.5,
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: s.text(11.5, color: s.faint, mono: mono),
        filled: true,
        fillColor: s.ink.withValues(alpha: 0.03),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: border)),
        enabledBorder:
            OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: border)),
        disabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: s.ink.withValues(alpha: 0.05))),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(4),
            borderSide: BorderSide(color: error ? WizStyle.danger : s.accent.withValues(alpha: 0.7))),
      ),
    );
    final Widget escapable = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
          WizardlyScope.of(context).focusSearch();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: field,
    );
    if (label == null) return escapable;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: <Widget>[
      Padding(padding: const EdgeInsets.only(left: 1, bottom: 4), child: Text(label!.toUpperCase(), style: s.label)),
      escapable,
    ]);
  }
}

/// The folder or file a tool works on, with a button to pick another.
class WizPathBar extends StatelessWidget {
  const WizPathBar({
    super.key,
    required this.path,
    required this.placeholder,
    required this.onPick,
    this.icon = Icons.folder_outlined,
    this.pickLabel = 'Browse',
    this.trailing = const <Widget>[],
  });

  final String path;
  final String placeholder;
  final VoidCallback? onPick;
  final IconData icon;
  final String pickLabel;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    return Row(children: <Widget>[
      Expanded(
        child: InkWell(
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(5),
          onTap: onPick,
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              color: s.panel,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: s.line),
            ),
            child: Row(children: <Widget>[
              Icon(icon, size: 15, color: path.isEmpty ? s.faint : s.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Tooltip(
                  message: path.isEmpty ? '' : path,
                  waitDuration: const Duration(milliseconds: 700),
                  child: Text(
                    path.isEmpty ? placeholder : path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: s.text(11.5, color: path.isEmpty ? s.faint : s.ink, weight: FontWeight.w600),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
      const SizedBox(width: 6),
      WizButton(pickLabel, Icons.folder_open_outlined, onPick, quiet: true),
      ...trailing,
    ]);
  }
}

class WizEmpty extends StatelessWidget {
  const WizEmpty(this.icon, this.title, this.help, {super.key, this.action});

  final IconData icon;
  final String title;
  final String help;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    return Center(
      child: WindowsScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          Icon(icon, size: 28, color: s.accent.withValues(alpha: 0.6)),
          const SizedBox(height: 10),
          Text(title, textAlign: TextAlign.center, style: s.text(13.5, weight: FontWeight.w600)),
          const SizedBox(height: 5),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Text(help, textAlign: TextAlign.center, style: s.text(11.5, color: s.muted)),
          ),
          if (action != null) ...<Widget>[const SizedBox(height: 14), action!],
        ]),
      ),
    );
  }
}

class WizSpinner extends StatelessWidget {
  const WizSpinner({super.key, this.size = 18});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CircularProgressIndicator(strokeWidth: size < 14 ? 1.5 : 2, color: LauncherTheme.accentOf(context)),
      );
}

/// A thin proportional bar, used for sizes and shares.
class WizBar extends StatelessWidget {
  const WizBar(this.fraction, {super.key, this.width = 56, this.color});

  final double fraction;
  final double width;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    final double value = fraction.isFinite ? fraction.clamp(0.0, 1.0) : 0;
    return Container(
      width: width,
      height: 5,
      decoration: BoxDecoration(color: s.ink.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(1)),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: value,
        child: Container(
          decoration:
              BoxDecoration(color: color ?? s.accent.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(1)),
        ),
      ),
    );
  }
}

/// A labelled figure in a hairline cell.
class WizStat extends StatelessWidget {
  const WizStat(this.label, this.value, {super.key, this.width, this.color});

  final String label;
  final String value;
  final double? width;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: s.panel,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: s.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: <Widget>[
        Text(label.toUpperCase(),
            maxLines: 1, overflow: TextOverflow.ellipsis, style: s.label.copyWith(fontSize: 9, letterSpacing: 0.7)),
        const SizedBox(height: 2),
        Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: s.text(12, weight: FontWeight.w700, tabular: true, color: color)),
      ]),
    );
  }
}

/// A row of [WizStat]s that shares the available width.
class WizStatRow extends StatelessWidget {
  const WizStatRow(this.stats, {super.key, this.maxColumns = 5});

  final List<(String, String)> stats;
  final int maxColumns;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
        if (stats.isEmpty) return const SizedBox.shrink();
        const double gap = 6;
        final int columns = (constraints.maxWidth / 110).floor().clamp(1, maxColumns).clamp(1, stats.length);
        final double width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(spacing: gap, runSpacing: gap, children: <Widget>[
          for (final (String label, String value) in stats) WizStat(label, value, width: width),
        ]);
      });
}

/// A selectable list row with the workspace's selection treatment.
class WizRow extends StatelessWidget {
  const WizRow({
    super.key,
    required this.child,
    this.selected = false,
    this.onTap,
    this.onDoubleTap,
    this.height,
    this.padding = const EdgeInsets.symmetric(horizontal: 8),
    this.dimmed = false,
  });

  final Widget child;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final double? height;
  final EdgeInsets padding;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: InkWell(
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(5),
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        child: Container(
          height: height,
          padding: padding,
          decoration: BoxDecoration(
            color: selected ? s.accent.withValues(alpha: 0.08) : null,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: selected ? s.accent.withValues(alpha: 0.45) : Colors.transparent),
          ),
          child: Opacity(opacity: dimmed ? 0.5 : 1, child: child),
        ),
      ),
    );
  }
}

/// A pane heading: uppercase label, optional count and trailing actions.
class WizPaneHeader extends StatelessWidget {
  const WizPaneHeader(this.title, {super.key, this.count, this.trailing = const <Widget>[], this.busy = false});

  final String title;
  final String? count;
  final List<Widget> trailing;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    return Container(
      height: 30,
      padding: const EdgeInsets.only(left: 14, right: 6),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: s.line))),
      child: Row(children: <Widget>[
        Expanded(child: Text(title.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: s.label)),
        if (busy) const Padding(padding: EdgeInsets.only(right: 6), child: WizSpinner(size: 11)),
        if (count != null)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Text(count!, style: s.text(10.5, color: s.muted, tabular: true)),
          ),
        ...trailing,
      ]),
    );
  }
}

/// A delete-style button that needs a second press within a few seconds.
class WizConfirmButton extends StatefulWidget {
  const WizConfirmButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onConfirmed,
    this.confirmLabel = 'Confirm',
  });

  final IconData icon;
  final String tooltip;
  final String confirmLabel;
  final VoidCallback? onConfirmed;

  @override
  State<WizConfirmButton> createState() => _WizConfirmButtonState();
}

class _WizConfirmButtonState extends State<WizConfirmButton> {
  Timer? _disarm;

  bool get _armed => _disarm?.isActive ?? false;

  @override
  void dispose() {
    _disarm?.cancel();
    super.dispose();
  }

  void _press() {
    if (_armed) {
      _disarm?.cancel();
      setState(() {});
      widget.onConfirmed?.call();
      return;
    }
    setState(() => _disarm = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() {});
        }));
  }

  @override
  Widget build(BuildContext context) {
    if (!_armed) {
      return WizIconButton(widget.icon, widget.tooltip, widget.onConfirmed == null ? null : _press);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: WizButton(widget.confirmLabel, widget.icon, _press, danger: true),
    );
  }
}

/// Keyboard hints along the bottom of a tool.
class WizHints extends StatelessWidget {
  const WizHints(this.hints, {super.key});

  final List<(String, String)> hints;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    return Container(
      height: 28,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: s.line))),
      child: Wrap(
        clipBehavior: Clip.hardEdge,
        spacing: 14,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          for (final (String key, String action) in hints)
            SizedBox(
              height: 27,
              child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3), border: Border.all(color: s.ink.withValues(alpha: 0.2))),
                  child: Text(key, style: s.text(9.5, color: s.muted, weight: FontWeight.w600)),
                ),
                const SizedBox(width: 5),
                Text(action, style: s.text(10, color: s.muted)),
              ]),
            ),
        ],
      ),
    );
  }
}

/// A notice strip, e.g. for missing administrator rights.
class WizNotice extends StatelessWidget {
  const WizNotice(this.message, {super.key, this.icon = Icons.info_outline_rounded, this.color, this.action});

  final String message;
  final IconData icon;
  final Color? color;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    final Color tone = color ?? s.accent;
    return Container(
      constraints: const BoxConstraints(minHeight: 30),
      padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.07),
        border: Border(bottom: BorderSide(color: tone.withValues(alpha: 0.2))),
      ),
      child: Row(children: <Widget>[
        Icon(icon, size: 15, color: tone),
        const SizedBox(width: 8),
        Expanded(child: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis, style: s.text(11))),
        if (action != null) action!,
      ]),
    );
  }
}

/// A − value + stepper for small integers.
class WizStepper extends StatelessWidget {
  const WizStepper({super.key, required this.value, required this.onChanged, this.min = 1, this.max = 64, this.label});

  final int value;
  final int min;
  final int max;
  final String? label;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    return Container(
      height: 26,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), border: Border.all(color: s.line)),
      child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
        if (label != null)
          Padding(padding: const EdgeInsets.only(left: 8, right: 2), child: Text(label!.toUpperCase(), style: s.label)),
        WizIconButton(Icons.remove_rounded, 'Fewer', value > min ? () => onChanged(value - 1) : null, size: 14),
        SizedBox(
          width: 26,
          child: Text('$value', textAlign: TextAlign.center, style: s.text(12, weight: FontWeight.w700, tabular: true)),
        ),
        WizIconButton(Icons.add_rounded, 'More', value < max ? () => onChanged(value + 1) : null, size: 14),
      ]),
    );
  }
}
