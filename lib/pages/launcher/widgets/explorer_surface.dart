import 'package:flutter/material.dart';

/// Segoe UI, the file manager's own voice. [tabular] keeps counts from
/// shifting.
TextStyle explorerTextStyle({
  double size = 13,
  required Color color,
  FontWeight weight = FontWeight.w400,
  double spacing = 0,
  bool tabular = false,
}) =>
    TextStyle(
      fontFamily: 'Segoe UI Variable Text',
      fontFamilyFallback: const <String>['Segoe UI'],
      fontSize: size,
      color: color,
      fontWeight: weight,
      letterSpacing: spacing,
      height: 1.3,
      fontFeatures: tabular ? const <FontFeature>[FontFeature.tabularFigures()] : null,
    );

/// Corner radii inside the frame, all scaled from the theme's panel radius so
/// one setting drives the whole design. At the default 12 the panel gets 9 and
/// the rows 6, and the address bar closes into a capsule.
abstract final class ExplorerRadii {
  static double panel(double frame) => (frame * 0.75).clamp(0.0, 14.0);
  static double row(double frame) => (frame * 0.5).clamp(0.0, 9.0);
  static double addressBar(double frame) => frame * 2;
}

/// The Explorer palette: a file manager drawn with two close grounds and one
/// hairline. The frame is the darkest tone, the panel and address bar sit a
/// breath above it, and the accent is kept for the current-item mark. All of
/// it derives from the ground, text and accent, so edited palettes keep their
/// contrast.
@immutable
class ExplorerInks {
  const ExplorerInks._({
    required this.dark,
    required this.ground,
    required this.text,
    required this.accent,
    required this.lift,
    required this.panel,
    required this.hairline,
    required this.edge,
    required this.selected,
    required this.hover,
    required this.dim,
    required this.faint,
  });

  factory ExplorerInks.resolve({required Color ground, required Color text, required Color accent}) {
    final Color opaque = ground.withValues(alpha: 1);
    final bool dark = ThemeData.estimateBrightnessForColor(opaque) == Brightness.dark;
    final Color lift = Colors.white.withValues(alpha: dark ? 0.022 : 0.72);
    final Color panel = Color.alphaBlend(lift, opaque);
    return ExplorerInks._(
      dark: dark,
      ground: ground,
      text: text,
      accent: accent,
      lift: lift,
      panel: panel,
      hairline: text.withValues(alpha: dark ? 0.06 : 0.09),
      edge: text.withValues(alpha: dark ? 0.14 : 0.17),
      selected: text.withValues(alpha: dark ? 0.07 : 0.065),
      hover: text.withValues(alpha: 0.035),
      dim: Color.alphaBlend(text.withValues(alpha: dark ? 0.66 : 0.72), panel),
      faint: Color.alphaBlend(text.withValues(alpha: dark ? 0.52 : 0.62), panel),
    );
  }

  final bool dark;

  /// The window frame around the panel.
  final Color ground;
  final Color text;
  final Color accent;

  /// Laid over the ground to raise the panel and the address bar. Translucent,
  /// so a backdrop or glass behind the frame still reads through them.
  final Color lift;

  /// The raised tone as one opaque color, for dialogs and popups.
  final Color panel;

  /// Panel outlines and the rules between its strips.
  final Color hairline;

  /// The window outline, a step stronger so it holds against any desktop.
  final Color edge;
  final Color selected;
  final Color hover;

  /// Secondary columns, such as locations.
  final Color dim;

  /// Counts, types, hints and the search placeholder.
  final Color faint;

  @override
  bool operator ==(Object other) =>
      other is ExplorerInks && other.ground == ground && other.text == text && other.accent == accent;

  @override
  int get hashCode => Object.hash(ground, text, accent);
}

/// A raised surface with a hairline outline: the content panel and the address
/// bar. The caller supplies [shape], which carries the user's corner style.
class ExplorerPanel extends StatelessWidget {
  const ExplorerPanel({
    super.key,
    required this.inks,
    required this.shape,
    required this.child,
  });

  final ExplorerInks inks;

  /// Builds the outline with the given edge.
  final ShapeBorder Function(BorderSide side) shape;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bool highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    return Material(
      color: highContrast ? Colors.transparent : inks.lift,
      shape: shape(BorderSide(color: highContrast ? inks.text : inks.hairline)),
      clipBehavior: Clip.antiAlias,
      animationDuration: Duration.zero,
      child: child,
    );
  }
}

/// A one pixel rule between the panel's strips.
class ExplorerRule extends StatelessWidget {
  const ExplorerRule({super.key, required this.inks});

  final ExplorerInks inks;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: double.infinity, height: 1, child: ColoredBox(color: inks.hairline));
}

/// The short accent bar on the leading edge of the current item.
class ExplorerMark extends StatelessWidget {
  const ExplorerMark({super.key, required this.color, this.height = 14});

  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: ExcludeSemantics(
          child: SizedBox(
            width: 3,
            height: height,
            child: DecoratedBox(
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(1.5)),
            ),
          ),
        ),
      );
}
