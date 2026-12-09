import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/models/classes/saved_maps.dart';
import 'package:tabame/models/design_settings.dart';
import 'package:tabame/pages/launcher/widgets/folio_surface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const Color accent = Color(0xFF5BAAC8);

  test('appends Folio so saved design indexes stay put', () {
    expect(QuickMenuDesigns.folio.index, QuickMenuDesigns.agenda.index + 1);
    expect(LauncherDesign.folio.index, LauncherDesign.agenda.index + 1);
    expect(QuickMenuDesigns.folio.displayName, 'Folio');
    expect(LauncherDesign.folio.displayName, 'Folio');
  });

  test('registers readable Folio palettes for both surfaces', () {
    final QMDesignThemeSet quickMenu =
        DesignSettings.createDefaultQuickMenuDesignThemes()[QuickMenuDesigns.folio.displayName]!;
    final LauncherDesignThemeSet launcher =
        DesignSettings.createDefaultLauncherDesignThemes()[LauncherDesign.folio.displayName]!;

    for (final ThemeColors light in <ThemeColors>[quickMenu.lightTheme, launcher.lightTheme]) {
      expect(light.text.computeLuminance(), lessThan(light.background.computeLuminance()));
    }
    for (final ThemeColors dark in <ThemeColors>[quickMenu.darkTheme, launcher.darkTheme]) {
      expect(dark.text.computeLuminance(), greaterThan(dark.background.computeLuminance()));
    }
  });

  test('the selected pill stands apart from the folder fill on light and dark grounds', () {
    final List<List<Color>> grounds = <List<Color>>[
      <Color>[const Color(0xFF243A42), const Color(0xFFE8EEF0)],
      <Color>[const Color(0xFFE5ECEE), const Color(0xFF17262C)],
    ];
    for (final List<Color> pair in grounds) {
      final FolioInks inks = FolioInks.resolve(ground: pair[0], text: pair[1], accent: accent);
      final Color folder = Color.alphaBlend(inks.fill, pair[0]);
      final Color pill = Color.alphaBlend(inks.pill, folder);
      expect(pill.computeLuminance(), greaterThan(folder.computeLuminance() + 0.01));
      expect(inks.dark, pair[0] == const Color(0xFF243A42));
    }
  });

  test('section labels in capitals read in sentence case', () {
    expect(folioSentenceCase('RECENT FILES'), 'Recent files');
    expect(folioSentenceCase('Chats'), 'Chats');
    expect(folioSentenceCase('42'), '42');
  });

  testWidgets('glass paints its dot field, and high contrast drops it', (WidgetTester tester) async {
    final FolioInks inks = FolioInks.resolve(
      ground: const Color(0xFF243A42),
      text: const Color(0xFFE8EEF0),
      accent: accent,
    );
    Widget panel({required bool highContrast}) => MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: const Size(800, 600), highContrast: highContrast),
            child: Center(
              child: SizedBox(
                width: 320,
                height: 240,
                child: FolioGlass(inks: inks, child: const SizedBox.expand()),
              ),
            ),
          ),
        );

    await tester.pumpWidget(panel(highContrast: false));
    expect(tester.takeException(), isNull);
    expect(find.byType(FolioHalftone), findsOneWidget);

    await tester.pumpWidget(panel(highContrast: true));
    expect(tester.takeException(), isNull);
    expect(find.byType(FolioHalftone), findsNothing);
  });
}
