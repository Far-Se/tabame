import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabame/models/classes/saved_maps.dart';
import 'package:tabame/models/design_settings.dart';
import 'package:tabame/pages/launcher/widgets/agenda_surface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('appends Agenda so saved design indexes stay put', () {
    expect(QuickMenuDesigns.agenda.index, QuickMenuDesigns.rewind.index + 1);
    expect(LauncherDesign.agenda.index, LauncherDesign.rewind.index + 1);
    expect(QuickMenuDesigns.agenda.displayName, 'Agenda');
    expect(LauncherDesign.agenda.displayName, 'Agenda');
  });

  test('registers readable Agenda palettes for both surfaces', () {
    final QMDesignThemeSet quickMenu =
        DesignSettings.createDefaultQuickMenuDesignThemes()[QuickMenuDesigns.agenda.displayName]!;
    final LauncherDesignThemeSet launcher =
        DesignSettings.createDefaultLauncherDesignThemes()[LauncherDesign.agenda.displayName]!;

    for (final ThemeColors light in <ThemeColors>[quickMenu.lightTheme, launcher.lightTheme]) {
      expect(light.text.computeLuminance(), lessThan(light.background.computeLuminance()));
    }
    for (final ThemeColors dark in <ThemeColors>[quickMenu.darkTheme, launcher.darkTheme]) {
      expect(dark.text.computeLuminance(), greaterThan(dark.background.computeLuminance()));
    }
  });

  test('the warm seconds sit opposite a teal accent', () {
    final AgendaInks inks = AgendaInks.resolve(
      ground: const Color(0xFF182B35),
      text: const Color(0xFFE8F0F1),
      accent: const Color(0xFF3FB8B0),
    );
    final double hue = HSLColor.fromColor(inks.warm).hue;
    expect(hue, inInclusiveRange(10, 45));
  });

  test('section labels in capitals read in sentence case', () {
    expect(agendaSentenceCase('RECENT FILES'), 'Recent files');
    expect(agendaSentenceCase('Up next'), 'Up next');
    expect(agendaSentenceCase('42'), '42');
  });

  testWidgets('week strip shows seven days with today circled', (WidgetTester tester) async {
    final AgendaInks inks = AgendaInks.resolve(
      ground: const Color(0xFF182B35),
      text: const Color(0xFFE8F0F1),
      accent: const Color(0xFF3FB8B0),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 340,
            child: AgendaGlass(
              inks: inks,
              child: AgendaWeek(inks: inks, now: DateTime(2026, 11, 26, 17, 1, 5)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    for (final String day in <String>['23', '24', '25', '26', '27', '28', '29']) {
      expect(find.text(day), findsOneWidget);
    }
  });
}
