import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/models/classes/saved_maps.dart';
import 'package:tabame/models/design_settings.dart';
import 'package:tabame/pages/launcher/widgets/frontier_surface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('appends Frontier so saved design indexes stay put', () {
    expect(QuickMenuDesigns.frontier.index, QuickMenuDesigns.sprite.index + 1);
    expect(LauncherDesign.frontier.index, LauncherDesign.sprite.index + 1);
    expect(QuickMenuDesigns.frontier.displayName, 'Frontier');
    expect(LauncherDesign.frontier.displayName, 'Frontier');
  });

  test('registers readable Frontier palettes for both surfaces', () {
    final QMDesignThemeSet quickMenu =
        DesignSettings.createDefaultQuickMenuDesignThemes()[QuickMenuDesigns.frontier.displayName]!;
    final LauncherDesignThemeSet launcher =
        DesignSettings.createDefaultLauncherDesignThemes()[LauncherDesign.frontier.displayName]!;

    for (final ThemeColors light in <ThemeColors>[quickMenu.lightTheme, launcher.lightTheme]) {
      expect(light.text.computeLuminance(), lessThan(light.background.computeLuminance()));
    }
    for (final ThemeColors dark in <ThemeColors>[quickMenu.darkTheme, launcher.darkTheme]) {
      expect(dark.text.computeLuminance(), greaterThan(dark.background.computeLuminance()));
    }
  });

  testWidgets('sheet with a trail fills its box and tracks the waypoint', (WidgetTester tester) async {
    final FrontierInks inks = FrontierInks.resolve(
      ground: const Color(0xFFE6CFA0),
      text: const Color(0xFF3A2816),
      accent: const Color(0xFFA3301F),
    );
    Widget sheet(int selected) => MaterialApp(
          home: Center(
            child: SizedBox(
              width: 360,
              height: 420,
              child: FrontierMap(
                inks: inks,
                routes: true,
                child: Stack(children: <Widget>[
                  Column(children: <Widget>[
                    const FrontierOrigin(child: SizedBox.square(dimension: 32)),
                    for (int i = 0; i < 4; i++)
                      FrontierWaypoint(
                        selected: i == selected,
                        seed: i,
                        child: FrontierPin(inks: inks, selected: i == selected),
                      ),
                  ]),
                  Positioned.fill(child: FrontierNeatline(inks: inks)),
                ]),
              ),
            ),
          ),
        );

    await tester.pumpWidget(sheet(0));
    await tester.pump();
    await tester.pumpWidget(sheet(2));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(FrontierMap)), const Size(360, 420));
  });
}
