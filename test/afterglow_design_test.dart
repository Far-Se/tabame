import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/models/classes/saved_maps.dart';
import 'package:tabame/models/design_settings.dart';
import 'package:tabame/pages/launcher/widgets/afterglow_surface.dart';

double _contrast(Color a, Color b) {
  final double x = a.computeLuminance() + 0.05;
  final double y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

void main() {
  final QMDesignThemeSet quickMenu =
      DesignSettings.createDefaultQuickMenuDesignThemes()[QuickMenuDesigns.afterglow.displayName]!;
  final LauncherDesignThemeSet launcher =
      DesignSettings.createDefaultLauncherDesignThemes()[LauncherDesign.afterglow.displayName]!;
  final List<ThemeColors> palettes = <ThemeColors>[
    quickMenu.lightTheme,
    quickMenu.darkTheme,
    launcher.lightTheme,
    launcher.darkTheme,
  ];

  AfterglowInks inksOf(ThemeColors colors) =>
      AfterglowInks.resolve(ground: colors.background, text: colors.text, accent: colors.accent);

  test('appends Afterglow so saved design indexes stay put', () {
    expect(QuickMenuDesigns.afterglow.index, QuickMenuDesigns.explorer.index + 1);
    expect(LauncherDesign.afterglow.index, LauncherDesign.explorer.index + 1);
    expect(QuickMenuDesigns.afterglow.displayName, 'Afterglow');
    expect(LauncherDesign.afterglow.displayName, 'Afterglow');
  });

  test('text stays readable where the light is strongest', () {
    for (final ThemeColors colors in palettes) {
      final AfterglowInks inks = inksOf(colors);
      final Color lit = Color.alphaBlend(
        inks.accent.withValues(alpha: AfterglowLight.strength(dark: inks.dark)),
        inks.ground,
      );
      for (final Color ground in <Color>[inks.panel, inks.pillTone, lit]) {
        expect(_contrast(inks.text, ground), greaterThan(7));
        expect(_contrast(inks.dim, ground), greaterThan(4.5));
      }
      expect(_contrast(inks.faint, inks.panel), greaterThan(3));
      expect(_contrast(inks.accent, inks.panel), greaterThan(4.5));
      expect(_contrast(inks.cool, inks.panel), greaterThan(4.5));
    }
  });

  testWidgets('a panel without contents paints nothing', (WidgetTester tester) async {
    Widget panel(double height) => Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 200,
              child: AfterglowPanel(
                inks: inksOf(launcher.darkTheme),
                glows: true,
                shape: const RoundedRectangleBorder(),
                child: SizedBox(height: height),
              ),
            ),
          ),
        );
    final Finder paint = find.descendant(of: find.byType(AfterglowPanel), matching: find.byType(CustomPaint)).first;

    await tester.pumpWidget(panel(0));
    expect(paint, paintsNothing);
    await tester.pumpWidget(panel(32));
    expect(paint, isNot(paintsNothing));
  });
}
