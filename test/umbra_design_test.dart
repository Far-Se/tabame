import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/models/classes/saved_maps.dart';
import 'package:tabame/models/design_settings.dart';
import 'package:tabame/pages/launcher/widgets/umbra_surface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('appends Umbra so saved design indexes stay put', () {
    expect(QuickMenuDesigns.umbra.index, QuickMenuDesigns.folio.index + 1);
    expect(LauncherDesign.umbra.index, LauncherDesign.folio.index + 1);
    expect(QuickMenuDesigns.umbra.displayName, 'Umbra');
    expect(LauncherDesign.umbra.displayName, 'Umbra');
  });

  test('registers readable Umbra palettes for both surfaces', () {
    final QMDesignThemeSet quickMenu =
        DesignSettings.createDefaultQuickMenuDesignThemes()[QuickMenuDesigns.umbra.displayName]!;
    final LauncherDesignThemeSet launcher =
        DesignSettings.createDefaultLauncherDesignThemes()[LauncherDesign.umbra.displayName]!;

    for (final ThemeColors light in <ThemeColors>[quickMenu.lightTheme, launcher.lightTheme]) {
      expect(light.text.computeLuminance(), lessThan(light.background.computeLuminance()));
    }
    for (final ThemeColors dark in <ThemeColors>[quickMenu.darkTheme, launcher.darkTheme]) {
      expect(dark.text.computeLuminance(), greaterThan(dark.background.computeLuminance()));
    }
  });

  test('the current item pill lifts off its card on light and dark grounds', () {
    final List<List<Color>> grounds = <List<Color>>[
      <Color>[const Color(0xFF0B0B0C), const Color(0xFFEDEDEE)],
      <Color>[const Color(0xFFE9E9E6), const Color(0xFF141416)],
    ];
    for (final List<Color> pair in grounds) {
      final UmbraInks inks = UmbraInks.resolve(ground: pair[0], text: pair[1], accent: const Color(0xFFFF4D2E));
      final Color card = Color.alphaBlend(inks.cardTop, pair[0]);
      final Color pill = Color.alphaBlend(inks.pill, card);
      expect(pill.computeLuminance(), greaterThan(card.computeLuminance()));
      expect(inks.dark, pair[0] == const Color(0xFF0B0B0C));
    }
  });

  testWidgets('the starfield paints at any size and under high contrast', (WidgetTester tester) async {
    final UmbraInks inks = UmbraInks.resolve(
      ground: const Color(0xFF0B0B0C),
      text: const Color(0xFFEDEDEE),
      accent: const Color(0xFFFF4D2E),
    );
    for (final bool highContrast in <bool>[false, true]) {
      for (final Size size in <Size>[const Size(320, 480), const Size(40, 12), Size.zero]) {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(size: const Size(800, 600), highContrast: highContrast),
              child: Center(
                child: SizedBox.fromSize(
                  size: size,
                  child: UmbraSpace(inks: inks, child: const SizedBox.expand()),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
      }
    }
  });
}
