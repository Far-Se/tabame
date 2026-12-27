import '../../models/design_settings.dart';
import '../../widgets/widgets/design_preview.dart';
import 'design_afterglow.dart';
import 'design_agenda.dart';
import 'design_arcade.dart';
import 'package:flutter/cupertino.dart';
import 'package:window_manager/window_manager.dart';

import '../../models/classes/boxes/quick_menu_box.dart';
import '../../models/globals.dart';
import '../../models/settings.dart';
import '../../widgets/widgets/glass_surface.dart';
import 'design_anime.dart';
import 'design_anime2.dart';
import 'design_console2.dart';
import 'design_cyber.dart';
import 'design_aurora.dart';
import 'design_cassette.dart';
import 'design_classic.dart';
import 'design_command_deck.dart';
import 'design_console.dart';
// import 'design_family_guy.dart';
import 'design_explorer.dart';
import 'design_fluent.dart';
import 'design_folio.dart';
import 'design_frontier.dart';
import 'design_foundry.dart';
import 'design_gazette.dart';
import 'design_launcher_ports.dart';
// import 'design_impact.dart';
import 'design_interface.dart';
import 'design_lamp.dart';
import 'design_ledger.dart';
import 'design_manga.dart';
import 'design_matrix.dart';
import 'design_manifesto.dart';
import 'design_modern.dart';
import 'design_notion.dart';
import 'design_orbit.dart';
import 'design_outrun.dart';
import 'design_outrun2.dart';
import 'design_rewind.dart';
import 'design_player.dart';
import 'design_rundown.dart';
import 'design_serene.dart';
import 'design_sprite.dart';
import 'design_steam.dart';
import 'design_switchboard.dart';
import 'design_tech.dart';
import 'design_umbra.dart';
import 'design_terminal.dart';
import 'design_terminal2.dart';
import 'design_tui.dart';
import 'design_vector.dart';
import 'design_void.dart';
import 'design_winamp.dart';
import 'design_windows_98.dart';
import 'design_windows_xp.dart';
import 'quickmenu_corners.dart';

class LoadQuickMenuDesign extends StatefulWidget {
  const LoadQuickMenuDesign({super.key});

  @override
  State<LoadQuickMenuDesign> createState() => _LoadQuickMenuDesignState();
}

class _LoadQuickMenuDesignState extends State<LoadQuickMenuDesign> with QuickMenuTriggers {
  int _refreshCounter = 0;
  bool _previewOnly = false;

  @override
  void onQuickActionExecute(String actionName) {
    if (actionName == "RefreshQuickMenu") {
      refreshQuickMenu();
    }
  }

  @override
  Future<void> refreshQuickMenu() async {
    // PaintingBinding.instance.imageCache.clear();
    // PaintingBinding.instance.imageCache.clearLiveImages();
    _handleWindowSize();
    if (mounted) {
      setState(() {
        _refreshCounter++;
      });
    }
  }

  Future<void> _handleWindowSize() async {
    if (_previewOnly) return;
    final QuickMenuDesigns design = QuickMenuDesigns.values[user.quickMenuDesign];
    if (design == QuickMenuDesigns.matrix) {
      final Size size = await windowManager.getSize();
      if (size.width < 340) {
        await windowManager.setMinimumSize(Size(Globals.quickMenuSize.width, Globals.quickMenuSize.height));
        await windowManager.setSize(Size(Globals.quickMenuSize.width, size.height));
      } else {
        await windowManager.setMinimumSize(Size(Globals.quickMenuSize.width, Globals.quickMenuSize.height));
      }
    } else if (design == QuickMenuDesigns.commandDeck || design == QuickMenuDesigns.switchboard) {
      const double controlPanelWidth = 430;
      final Size size = await windowManager.getSize();
      await windowManager.setMinimumSize(Size(controlPanelWidth, Globals.quickMenuSize.height));
      if (size.width < controlPanelWidth) {
        await windowManager.setSize(Size(controlPanelWidth, size.height));
      }
    } else {
      await windowManager.setMinimumSize(Size(Globals.quickMenuSize.width, Globals.quickMenuSize.height));
    }
  }

  @override
  void initState() {
    super.initState();
    _previewOnly = DesignPreview.isActive(context);
    if (!_previewOnly) {
      QuickMenuFunctions.addListener(this);
      _handleWindowSize();
    }
  }

  @override
  void dispose() {
    QuickMenuFunctions.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget design = switch (QuickMenuDesigns.values[user.quickMenuDesign]) {
      QuickMenuDesigns.crt || QuickMenuDesigns.retro || QuickMenuDesigns.superMario => MainMenuArcadeWidget(
          key: ValueKey<String>('${user.quickMenuDesign}:$_refreshCounter'),
          design: QuickMenuDesigns.values[user.quickMenuDesign]),
      QuickMenuDesigns.classic => MainMenuClassicWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.interface => MainMenuInterfaceWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.modern => MainMenuModernWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.matrix => MainMenuMatrixWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.serene => MainMenuSereneWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.aurora => MainMenuAuroraWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.terminal => MainMenuTerminalWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.terminal2 => MainMenuTerminal2Widget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.tui => GlassSurface(child: MainMenuTuiWidget(key: ValueKey<int>(_refreshCounter))),
      QuickMenuDesigns.cassette => MainMenuCassetteWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.fluent => MainMenuFluentWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.gazette => MainMenuGazetteWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.player => MainMenuPlayerWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.steam => MainMenuSteamWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.manifesto => MainMenuManifestoWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.vector => MainMenuVectorWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.ledger => MainMenuLedgerWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.console => MainMenuConsoleWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.console2 => MainMenuConsole2Widget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.foundry => MainMenuFoundryWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.anime => MainMenuAnimeWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.anime2 => MainMenuAnime2Widget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.cyber => MainMenuCyberWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.tech => MainMenuTechWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.manga => MainMenuMangaWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.outrun => MainMenuOutrunWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.outrun2 => MainMenuOutrun2Widget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.winamp => MainMenuWinampWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.windowsXp => MainMenuWindowsXpWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.windows98 => GlassSurface(child: MainMenuWindows98Widget(key: ValueKey<int>(_refreshCounter))),
      QuickMenuDesigns.notion => MainMenuNotionWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.rundown => MainMenuRundownWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.commandDeck => MainMenuCommandDeckWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.switchboard => MainMenuSwitchboardWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.orbit => MainMenuOrbitWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.lamp => MainMenuLampWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.voidDesign => MainMenuVoidWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.sprite => MainMenuSpriteWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.frontier => MainMenuFrontierWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.rewind => MainMenuRewindWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.agenda => MainMenuAgendaWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.folio => MainMenuFolioWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.umbra => MainMenuUmbraWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.explorer => MainMenuExplorerWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.afterglow => MainMenuAfterglowWidget(key: ValueKey<int>(_refreshCounter)),
      QuickMenuDesigns.ivoryGrove ||
      QuickMenuDesigns.ukiyoe ||
      QuickMenuDesigns.radiant ||
      QuickMenuDesigns.nouveau ||
      QuickMenuDesigns.satin ||
      QuickMenuDesigns.liquidMetal ||
      QuickMenuDesigns.opticalGlass =>
        MainMenuLauncherPortWidget(
          key: ValueKey<int>(_refreshCounter),
          design: QuickMenuDesigns.values[user.quickMenuDesign],
        ),
    };
    return QuickMenuCornerClip(child: design);
  }
}
