part of '../../launcher.dart';

mixin _LauncherThemeMixin on _LauncherStateMembersMixin {
  ThemeData _buildDesignTheme({required ThemeData baseTheme, required LauncherPalette palette}) {
    final TextTheme textTheme = switch (_design) {
      LauncherDesign.liquidGlass => baseTheme.textTheme.apply(
          fontFamily: 'Segoe UI',
          fontFamilyFallback: const <String>['SF Pro Text', 'Helvetica Neue', 'sans-serif'],
        ),
      LauncherDesign.ivoryGrove => GoogleFonts.mulishTextTheme(baseTheme.textTheme),
      LauncherDesign.ukiyoe => GoogleFonts.zenKakuGothicNewTextTheme(baseTheme.textTheme),
      LauncherDesign.radiant => GoogleFonts.mulishTextTheme(baseTheme.textTheme),
      LauncherDesign.nouveau => GoogleFonts.commissionerTextTheme(baseTheme.textTheme),
      LauncherDesign.satin => GoogleFonts.barlowTextTheme(baseTheme.textTheme),
      LauncherDesign.thermal => GoogleFonts.hankenGroteskTextTheme(baseTheme.textTheme),
      LauncherDesign.groundGlass => GoogleFonts.outfitTextTheme(baseTheme.textTheme),
      LauncherDesign.lodestone => GoogleFonts.instrumentSansTextTheme(baseTheme.textTheme),
      LauncherDesign.sprite => GoogleFonts.pixelifySansTextTheme(baseTheme.textTheme),
      LauncherDesign.frontier => GoogleFonts.spectralTextTheme(baseTheme.textTheme),
      LauncherDesign.rewind => GoogleFonts.chakraPetchTextTheme(baseTheme.textTheme),
      LauncherDesign.agenda => GoogleFonts.interTextTheme(baseTheme.textTheme),
      LauncherDesign.folio => GoogleFonts.geistTextTheme(baseTheme.textTheme),
      LauncherDesign.umbra => GoogleFonts.manropeTextTheme(baseTheme.textTheme),
      LauncherDesign.afterglow => GoogleFonts.onestTextTheme(baseTheme.textTheme),
      LauncherDesign.explorer => baseTheme.textTheme.apply(
          fontFamily: 'Segoe UI Variable Text',
          fontFamilyFallback: const <String>['Segoe UI'],
        ),
      LauncherDesign.capillary => GoogleFonts.commissionerTextTheme(baseTheme.textTheme),
      LauncherDesign.opticalGlass => GoogleFonts.mulishTextTheme(baseTheme.textTheme),
      LauncherDesign.liquidMetal => GoogleFonts.barlowTextTheme(baseTheme.textTheme),
      LauncherDesign.crt => baseTheme.textTheme.apply(fontFamily: 'Consolas'),
      LauncherDesign.toon => baseTheme.textTheme.apply(
          fontFamily: 'Barlow Condensed',
          fontFamilyFallback: const <String>['Segoe UI'],
        ),
      LauncherDesign.retro => RetroTokens.resultTextTheme(baseTheme.textTheme),
      LauncherDesign.phosphor => baseTheme.textTheme.apply(fontFamily: 'Consolas'),
      LauncherDesign.strata => baseTheme.textTheme.apply(fontFamily: 'Segoe UI'),
      LauncherDesign.aurora => baseTheme.textTheme.apply(fontFamily: 'Segoe UI'),
      LauncherDesign.tui => baseTheme.textTheme.apply(
          fontFamily: 'Consolas',
          fontFamilyFallback: const <String>['Lucida Console', 'monospace'],
        ),
      LauncherDesign.omarchy => GoogleFonts.inconsolataTextTheme(baseTheme.textTheme),
      LauncherDesign.newCast => baseTheme.textTheme.apply(
          fontFamily: 'Segoe UI Variable Text',
          fontFamilyFallback: const <String>['Segoe UI', 'Arial'],
        ),
      LauncherDesign.windowsXp => baseTheme.textTheme.apply(
          fontFamily: 'Tahoma',
          fontFamilyFallback: const <String>['Verdana', 'Segoe UI'],
        ),
      LauncherDesign.windows98 => baseTheme.textTheme.apply(
          fontFamily: 'MS Sans Serif',
          fontFamilyFallback: const <String>['Tahoma', 'Segoe UI'],
        ),
      LauncherDesign.notion => baseTheme.textTheme.apply(
          fontFamily: 'Segoe UI Variable Text',
          fontFamilyFallback: const <String>['Segoe UI'],
        ),
      LauncherDesign.terminal => GoogleFonts.jetBrainsMonoTextTheme(baseTheme.textTheme),
      LauncherDesign.terminal2 => GoogleFonts.fragmentMonoTextTheme(baseTheme.textTheme),
      LauncherDesign.zen => GoogleFonts.quicksandTextTheme(baseTheme.textTheme),
      LauncherDesign.blueprint => GoogleFonts.chakraPetchTextTheme(baseTheme.textTheme),
      LauncherDesign.transit => GoogleFonts.overpassTextTheme(baseTheme.textTheme),
      LauncherDesign.fluent => baseTheme.textTheme.apply(
          fontFamily: 'Segoe UI Variable Text',
          fontFamilyFallback: const <String>['Segoe UI'],
        ),
      LauncherDesign.manifesto => baseTheme.textTheme.apply(
          fontFamily: 'Segoe UI Variable Text',
          fontFamilyFallback: const <String>['Segoe UI'],
        ),
      LauncherDesign.orbit => GoogleFonts.spaceGroteskTextTheme(baseTheme.textTheme),
      LauncherDesign.relay => GoogleFonts.encodeSansTextTheme(baseTheme.textTheme),
      LauncherDesign.switchboard => GoogleFonts.publicSansTextTheme(baseTheme.textTheme),
      LauncherDesign.glass => GoogleFonts.interTextTheme(baseTheme.textTheme),
      _ => baseTheme.textTheme,
    };
    return palette.applyTo(baseTheme, textTheme: textTheme);
  }
}
