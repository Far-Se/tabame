import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/models/classes/saved_maps.dart';
import 'package:tabame/models/design_settings.dart';
import 'package:tabame/pages/launcher/widgets/rewind_surface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('appends Rewind so saved design indexes stay put', () {
    expect(QuickMenuDesigns.rewind.index, QuickMenuDesigns.frontier.index + 1);
    expect(LauncherDesign.rewind.index, LauncherDesign.frontier.index + 1);
    expect(QuickMenuDesigns.rewind.displayName, 'Rewind');
    expect(LauncherDesign.rewind.displayName, 'Rewind');
  });

  test('registers readable Rewind palettes for both surfaces', () {
    final QMDesignThemeSet quickMenu =
        DesignSettings.createDefaultQuickMenuDesignThemes()[QuickMenuDesigns.rewind.displayName]!;
    final LauncherDesignThemeSet launcher =
        DesignSettings.createDefaultLauncherDesignThemes()[LauncherDesign.rewind.displayName]!;

    for (final ThemeColors light in <ThemeColors>[quickMenu.lightTheme, launcher.lightTheme]) {
      expect(light.text.computeLuminance(), lessThan(light.background.computeLuminance()));
    }
    for (final ThemeColors dark in <ThemeColors>[quickMenu.darkTheme, launcher.darkTheme]) {
      expect(dark.text.computeLuminance(), greaterThan(dark.background.computeLuminance()));
    }
  });

  test('stripes are four turns of the accent', () {
    final RewindInks inks = RewindInks.resolve(
      ground: const Color(0xFF1B1631),
      text: const Color(0xFFF3E8DA),
      accent: const Color(0xFFFF8A6B),
    );
    expect(inks.stripes, hasLength(4));
    expect(inks.stripes.toSet(), hasLength(4));
  });

  testWidgets('screen and glass fill their box', (WidgetTester tester) async {
    final RewindInks inks = RewindInks.resolve(
      ground: const Color(0xFF1B1631),
      text: const Color(0xFFF3E8DA),
      accent: const Color(0xFFFF8A6B),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 360,
            height: 420,
            child: RewindScreen(
              inks: inks,
              radius: 14,
              child: Column(children: <Widget>[
                RewindStripes(colors: inks.stripes, fade: true),
                RewindFadeLine(color: inks.border),
                RewindReel(inks: inks),
                RewindPlayMark(color: inks.accent),
              ]),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(RewindScreen)), const Size(360, 420));
  });
}
