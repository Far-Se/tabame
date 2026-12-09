import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/models/classes/saved_maps.dart';
import 'package:tabame/models/design_settings.dart';
import 'package:tabame/pages/launcher/widgets/sprite_surface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('appends Sprite so saved design indexes stay put', () {
    expect(QuickMenuDesigns.sprite.index, QuickMenuDesigns.voidDesign.index + 1);
    expect(LauncherDesign.sprite.index, LauncherDesign.lodestone.index + 1);
    expect(QuickMenuDesigns.sprite.displayName, 'Sprite');
    expect(LauncherDesign.sprite.displayName, 'Sprite');
  });

  test('registers readable Sprite palettes for both surfaces', () {
    final QMDesignThemeSet quickMenu =
        DesignSettings.createDefaultQuickMenuDesignThemes()[QuickMenuDesigns.sprite.displayName]!;
    final LauncherDesignThemeSet launcher =
        DesignSettings.createDefaultLauncherDesignThemes()[LauncherDesign.sprite.displayName]!;

    for (final ThemeColors light in <ThemeColors>[quickMenu.lightTheme, launcher.lightTheme]) {
      expect(light.text.computeLuminance(), lessThan(light.background.computeLuminance()));
    }
    for (final ThemeColors dark in <ThemeColors>[quickMenu.darkTheme, launcher.darkTheme]) {
      expect(dark.text.computeLuminance(), greaterThan(dark.background.computeLuminance()));
    }
  });

  test('outline ink is the darkest tone on light and dark grounds', () {
    for (final SpriteInks inks in <SpriteInks>[
      SpriteInks.resolve(
          ground: const Color(0xFFA6ABF5), text: const Color(0xFF1B1533), accent: const Color(0xFF4B32C3)),
      SpriteInks.resolve(
          ground: const Color(0xFF2A2263), text: const Color(0xFFFFF2CF), accent: const Color(0xFFFFC53D)),
    ]) {
      final double ink = inks.ink.computeLuminance();
      expect(ink, lessThan(inks.ground.computeLuminance()));
      expect(ink, lessThan(inks.shade.computeLuminance()));
      expect(ink, lessThan(inks.selection.computeLuminance()));
    }
  });

  test('glyph rows are rectangular', () {
    final List<List<String>> glyphs = <List<String>>[
      SpriteGlyphs.cursor,
      SpriteGlyphs.enter,
      SpriteGlyphs.upDown,
      ...SpriteGlyphs.coin,
    ];
    for (final List<String> rows in glyphs) {
      expect(rows.every((String row) => row.length == rows.first.length), isTrue);
    }
    expect(SpriteGlyphs.coin.every((List<String> frame) => frame.length == SpriteGlyphs.coin.first.length), isTrue);
  });

  testWidgets('surface and frame fill their box', (WidgetTester tester) async {
    final SpriteInks inks = SpriteInks.resolve(
      ground: const Color(0xFF2A2263),
      text: const Color(0xFFFFF2CF),
      accent: const Color(0xFFFFC53D),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 360,
            height: 420,
            child: ClipPath(
              clipper: const SpriteNotchClipper(),
              child: SpriteSurface(
                inks: inks,
                child: SpriteFrame(inks: inks, outline: spriteOutline, notch: spriteOutline, bevel: 3),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(SpriteSurface)), const Size(360, 420));
  });
}
