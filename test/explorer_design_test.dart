import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/models/classes/saved_maps.dart';
import 'package:tabame/models/design_settings.dart';
import 'package:tabame/pages/launcher/launcher_design.dart';
import 'package:tabame/pages/launcher/launcher_design_builder.dart';
import 'package:tabame/pages/launcher/result/result_row.dart';
import 'package:tabame/pages/launcher/widgets/explorer_surface.dart';

double _contrast(Color a, Color b) {
  final double x = a.computeLuminance() + 0.05;
  final double y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final QMDesignThemeSet quickMenu =
      DesignSettings.createDefaultQuickMenuDesignThemes()[QuickMenuDesigns.explorer.displayName]!;
  final LauncherDesignThemeSet launcher =
      DesignSettings.createDefaultLauncherDesignThemes()[LauncherDesign.explorer.displayName]!;

  test('appends Explorer so saved design indexes stay put', () {
    expect(QuickMenuDesigns.explorer.index, QuickMenuDesigns.umbra.index + 1);
    expect(LauncherDesign.explorer.index, LauncherDesign.umbra.index + 1);
    expect(QuickMenuDesigns.explorer.displayName, 'Explorer');
    expect(LauncherDesign.explorer.displayName, 'Explorer');
  });

  test('text stays readable on the panel in every default palette', () {
    for (final ThemeColors colors in <ThemeColors>[
      quickMenu.lightTheme,
      quickMenu.darkTheme,
      launcher.lightTheme,
      launcher.darkTheme,
    ]) {
      final ExplorerInks inks =
          ExplorerInks.resolve(ground: colors.background, text: colors.text, accent: colors.accent);
      final Color selected = Color.alphaBlend(inks.selected, inks.panel);
      expect(_contrast(inks.text, selected), greaterThan(7));
      expect(_contrast(inks.dim, selected), greaterThan(4.5));
      expect(_contrast(inks.faint, inks.panel), greaterThan(3));
      expect(_contrast(inks.accent, selected), greaterThan(3));
    }
  });

  test('the panel is raised above the frame on light and dark grounds', () {
    for (final ThemeColors colors in <ThemeColors>[launcher.lightTheme, launcher.darkTheme]) {
      final ExplorerInks inks =
          ExplorerInks.resolve(ground: colors.background, text: colors.text, accent: colors.accent);
      expect(inks.panel.computeLuminance(), greaterThan(inks.ground.computeLuminance()));
    }
  });

  testWidgets('rows show the location in a column, and under the name when narrow', (WidgetTester tester) async {
    const LauncherThemeData theme = LauncherThemeData(design: LauncherDesign.explorer);
    Widget frame(double width) => MaterialApp(
          home: Center(
            child: SizedBox(
              width: width,
              height: 420,
              child: LauncherTheme(
                data: theme,
                palette: LauncherPalette.resolve(LauncherDesign.explorer, brightness: Brightness.dark),
                child: ExplorerLauncherFrame(
                  searchChild: LauncherDesign.explorer.buildSearchBar(
                    dragHandle: const Icon(Icons.search_rounded),
                    textField: const SizedBox(height: 32),
                    trailingBadge: null,
                    isSearching: false,
                  ),
                  resultCount: 2,
                  child: ListView(shrinkWrap: true, children: <Widget>[
                    for (int i = 0; i < 2; i++)
                      LauncherResultRow(
                        isSelected: i == 0,
                        isRepeating: false,
                        accent: launcher.darkTheme.accent,
                        onSurface: launcher.darkTheme.text,
                        onTap: () {},
                        onHover: () {},
                        icon: const Icon(Icons.folder_outlined, size: 18),
                        title: 'Name $i',
                        subtitle: 'Location $i',
                        badge: const ExplorerTypeLabel('Folder'),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        );

    await tester.pumpWidget(frame(715));
    expect(tester.takeException(), isNull);
    expect(find.text('2 items'), findsOneWidget);
    expect(find.byType(ExplorerMark), findsOneWidget);
    expect(tester.getTopLeft(find.text('Location 0')).dx, greaterThan(tester.getTopRight(find.text('Name 0')).dx));
    expect(tester.getTopLeft(find.text('Location 0')).dx, tester.getTopLeft(find.text('Location 1')).dx);

    await tester.pumpWidget(frame(360));
    expect(tester.takeException(), isNull);
    expect(tester.getTopLeft(find.text('Location 0')).dx, tester.getTopLeft(find.text('Name 0')).dx);
    expect(tester.getTopLeft(find.text('Location 0')).dy, greaterThan(tester.getTopLeft(find.text('Name 0')).dy));
  });
}
