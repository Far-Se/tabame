// ignore_for_file: annotate_overrides

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show kBackMouseButton, PointerDownEvent;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:markdown_widget/markdown_widget.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' hide Row;
import '../models/design_settings.dart';
import '../widgets/widgets/design_preview.dart';
import '../models/glass_effect.dart';
import '../platform/windows/tabamewin32_api.dart' show BrowserTab, BrowserTabs;
import '../platform/audio_system_service.dart';
import 'package:window_manager/window_manager.dart';
import '../models/tray_watcher.dart';
import '../models/util/quickmenu_modal.dart';
import 'launcher/plugins/plugin_icons.dart';
import 'launcher_actions_panel.dart';

import '../models/classes/boxes.dart';
import '../models/classes/saved_maps.dart';
import '../models/cli_book_store.dart';
import '../services/cli_sessions/cli_session_service.dart';
import '../models/converter.dart';
import '../models/db/file_index_db.dart';
import '../models/globals.dart';
import '../platform/app_paths.dart';
import '../platform/clipboard_service.dart';
import '../models/google_translator.dart';
import '../models/settings.dart';
import '../models/util/theme_colors.dart';
import '../models/util/spotify_controller.dart';
import '../models/util/system_power.dart';
import '../models/win32/keys.dart';
import '../models/win32/win32.dart';
import '../models/win32/win_utils.dart';
import '../platform/platform_models.dart';
import '../platform/window_watcher_service.dart';
import '../services/file_indexer.dart';
import '../widgets/itzy/quickmenu/button_currency_converter.dart';
import '../widgets/itzy/quickmenu/button_menu_design.dart' show showQuickMenuDesignPanel;
import '../widgets/itzy/quickmenu/button_notion.dart';
import '../widgets/itzy/quickmenu/button_obsidian.dart';
import '../widgets/itzy/quickmenu/button_quickactions.dart';
import '../widgets/itzy/quickmenu/button_steam.dart';
import '../widgets/itzy/quickmenu/button_timers.dart';
import '../widgets/itzy/quickmenu/button_workspaces.dart';
import '../widgets/itzy/quickmenu/button_persistent_reminders.dart';
import '../widgets/itzy/quickmenu/button_plugin_manager.dart';
import 'launcher/result/result_item_app.dart';
import 'launcher/result/result_item_bookmark.dart';
import 'launcher/result/result_item_browser_tab.dart';
import 'launcher/result/result_item_file.dart';
import 'launcher/result/result_item_window.dart';
import 'launcher/result/result_row.dart';
import 'launcher/search/bookmarks_search_handler.dart';
import 'launcher/search/authenticator_search_handler.dart';
import 'launcher/search/browser_tabs_search_handler.dart';
import 'launcher/search/browser_media_search_handler.dart';
import 'launcher/search/desktop_search_handler.dart';
import 'launcher/search/launcher_search_context.dart';
import 'launcher/search/path_search_handler.dart';
import 'launcher/search/recent_search_handler.dart';
import 'launcher/search/search_handler.dart';
import 'launcher/search/search_utils.dart';
import 'launcher/search/windows_search_handler.dart';
import 'launcher_search_models.dart';
import 'launcher/launcher_corners.dart';
import 'launcher/launcher_modal_theme.dart' show LauncherModalTokens;
import 'launcher/launcher_design.dart';
import 'launcher/widgets/capillary_surface.dart';
import 'launcher/widgets/thermal_surface.dart';
import 'launcher/widgets/ground_glass_surface.dart';
import 'launcher/widgets/liquid_metal_surface.dart';
import 'launcher/music/launcher_music_player.dart';
import 'launcher/markets/launcher_market_workspace.dart';
import 'launcher/wizardly/launcher_wizardly_workspace.dart';
import 'launcher/cli/launcher_cli_workspace.dart';
import 'launcher/markets/market_models.dart';
import 'launcher/theme/launcher_theme_panel.dart';

import 'launcher/launcher_design_builder.dart';
import 'launcher/core/launcher_path_input.dart';
import 'launcher/core/launcher_result_executor.dart';
import 'launcher/plugins/plugin_actions_panel.dart';
import 'launcher/plugins/plugin_debug_console.dart';
import 'launcher/plugins/plugin_host.dart';
import 'launcher/plugins/plugin_manifest.dart';
import 'launcher/plugins/plugin_protocol.dart';
import 'launcher/plugins/plugin_registry.dart';
import 'launcher/plugins/plugin_shortcut.dart';
import 'launcher/plugins/plugin_view.dart';
import 'launcher/services/launcher_app_catalog_service.dart';
import 'launcher/services/windows_terminal_service.dart';
import 'launcher/quicklinks/quicklink_search.dart';
import 'launcher/quicklinks/quicklink_ui.dart';
import 'launcher/quicklinks/quicklink_store.dart';
import 'launcher/session/launcher_session.dart';
import 'launcher/session/launcher_tab_strip.dart';

export 'launcher/result/result_item_bookmark.dart' show BookmarkSearchResult, BookmarkResultKind;
part 'launcher/launcher_helpers.dart';
part 'launcher/widgets/aurora_launcher_controls.dart';
part 'launcher/state/launcher_theme_mixin.dart';
part 'launcher/state/launcher_layout_mixin.dart';
part 'launcher/widgets/launcher_window_preview_panel.dart';
part 'launcher/widgets/launcher_file_preview_panel.dart';
part 'launcher/widgets/launcher_status_badges.dart';
part 'launcher/state/launcher_state_members_mixin.dart';
part 'launcher/state/plugin_host_mixin.dart';
part 'launcher/state/keyboard_navigation_mixin.dart';
part 'launcher/state/search_mixin.dart';
part 'launcher/state/result_actions_mixin.dart';
part 'launcher/state/result_row_builders_mixin.dart';
part 'launcher/state/launcher_tabs_mixin.dart';

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Launcher widget
// ---------------------------------------------------------------------------

class Launcher extends StatefulWidget {
  const Launcher({super.key, this.tab, this.isForeground = true}) : _previewFileSearch = false;

  const Launcher.fileSearchPreview({super.key})
      : _previewFileSearch = true,
        tab = null,
        isForeground = true;

  final bool _previewFileSearch;

  /// The session tab this launcher shows. Null for an untabbed launcher
  /// (design previews and warm-up), which keeps the original behaviour.
  final LauncherTab? tab;

  /// False while the tab is behind another tab or parked by the QuickMenu.
  final bool isForeground;

  @override
  LauncherState createState() => LauncherState();
}

class LauncherState extends State<Launcher>
    with
        WindowListener,
        QuickMenuTriggers,
        SingleTickerProviderStateMixin,
        _LauncherStateMembersMixin,
        _LauncherTabsMixin,
        _LauncherThemeMixin,
        _LauncherLayoutMixin,
        _PluginHostMixin,
        _KeyboardNavigationMixin,
        _SearchMixin,
        _ResultActionsMixin,
        _ResultRowBuildersMixin {
  static const double _minResultsHeight = 300;
  static const double _defaultResultsHeight = 454;
  // Preserve the existing saved-height scale; the results panel excludes this inset.
  static const double _resultsHeightInset = 27;
  static const double _designResultExtent = 52;
  static const double _minPreviewAppWidth = 500;
  static const double _minPreviewPanelWidth = 180;
  static const double _minResultsPanelWidth = 180;
  static const double _previewResizeHandleWidth = 8;
  static const String _filePreviewVisiblePreferenceKey = 'launcherFilePreviewVisible';
  static const String _previewWidthPercentPreferenceKey = 'launcherPreviewWidthPercent';

  bool _previewOnly = false;

  final LauncherSearchToken _searchToken = LauncherSearchToken();

  final TextEditingController _controller = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode(debugLabel: 'Launcher search');
  final FocusNode _resultsFocusNode = FocusNode(debugLabel: 'Launcher results');
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _resultsViewportKey = GlobalKey();
  final GlobalKey _resultsHeightKey = GlobalKey();
  final GlobalKey _pluginsSectionHeaderKey = GlobalKey();
  final ValueNotifier<int> _activeIndexNotifier = ValueNotifier<int>(0);
  final ValueNotifier<bool> _isRepeatingKey = ValueNotifier<bool>(false);
  final Map<String, GlobalKey> _quickActionKeys = <String, GlobalKey>{};
  final Map<String, GlobalKey> _resultKeys = <String, GlobalKey>{};
  String? _infoText;
  IconData? _infoIcon;
  Timer? _infoTimer;
  String? _quickActionSplashId;
  bool _mouseSelectionEnabled = true;
  Offset? _lastMousePosition;
  Timer? _quickActionSplashTimer;
  Timer? _keyRepeatTimer;
  Timer? _launcherFocusRetryTimer;
  LogicalKeyboardKey? _lastPressedKey;
  bool _isRepairingFileIndex = false;
  final List<String> _copiedFiles = <String>[];
  LauncherDesign _design = LauncherDesign.serene;
  double _resultsMaxHeight = _defaultResultsHeight;
  bool _isResizeHandleHovered = false;
  bool _isResizingResults = false;
  ({double pointerY, double height})? _heightResizeStart;
  bool _isFilePreviewVisible = true;
  double? _previewWidthPercent;
  bool _isPluginsSectionActive = false;
  bool _resultsSectionHeaderUpdateScheduled = false;
  double? _pluginsSectionStartOffset;
  Object? _pluginsSectionResultsIdentity;

  final Map<String, PlatformWindowPreview> _windowPreviewCache = <String, PlatformWindowPreview>{};
  final Map<String, Future<PlatformWindowPreview?>> _windowPreviewCaptures = <String, Future<PlatformWindowPreview?>>{};
  final ValueNotifier<int> _windowPreviewCacheVersion = ValueNotifier<int>(0);
  final Set<String> _queuedWindowPreviewIds = <String>{};
  int _windowPreviewPrefetchGeneration = -1;
  int _windowPreviewPrefetchRun = 0;
  String? _lastHoveredWindowPreviewId;

  final List<String> _folderBrowsingStack = <String>[];
  final List<String> _folderBrowsingQueryStack = <String>[];

  Future<void> _openQuicklink(LauncherQuicklinkResult result) async {
    await QuicklinkUi.execute(context, result);
    if (mounted) {
      if (user.launcherSearchText.isEmpty) _controller.clear();
      _onSearchChanged(_controller.text);
      if (_canFocusLauncher) _focusSearch();
    }
  }

  void _reloadQuicklinks() {
    if (mounted && _isActiveTab) _onSearchChanged(_controller.text);
  }

  List<LauncherSearchResultItem> _results = <LauncherSearchResultItem>[];
  String? _keyboardSelectedResultId;
  int _keyboardSelectedResultIndex = 0;
  bool _isSearching = false;
  bool _canConsumePendingInput = false;
  LauncherSearchMode _searchMode = LauncherSearchMode.mixed;
  final GlobalKey<LauncherMusicPlayerState> _musicPlayerKey = GlobalKey<LauncherMusicPlayerState>();
  final GlobalKey<LauncherMarketWorkspaceState> _cryptoMarketKey = GlobalKey<LauncherMarketWorkspaceState>();
  final GlobalKey<LauncherMarketWorkspaceState> _stockMarketKey = GlobalKey<LauncherMarketWorkspaceState>();
  final GlobalKey<LauncherThemePanelState> _themePanelKey = GlobalKey<LauncherThemePanelState>();
  final GlobalKey<LauncherWizardlyWorkspaceState> _wizardlyKey = GlobalKey<LauncherWizardlyWorkspaceState>();
  final GlobalKey<LauncherCliWorkspaceState> _cliKey = GlobalKey<LauncherCliWorkspaceState>();

  // ── Plugin runtime ─────────────────────────────────────────────────────────
  // When a plugin keyword is active, the launcher hands its results area over to
  // an external script: `_pluginFrame` holds the latest JSON-described UI and
  // `_activePlugin` the running manifest. `_results` is empty in this mode.
  late final LauncherPluginHost _pluginHost = LauncherPluginHost(onFrame: _onPluginFrame, onCommand: _onPluginCommand);
  PluginManifest? _activePlugin;
  PluginRenderFrame? _pluginFrame;
  final Map<String, Set<String>> _pluginSelectedIdsByScope = <String, Set<String>>{};
  final Map<String, String> _pluginPageSelectionIds = <String, String>{};
  final List<String> _pluginPageHistory = <String>[];
  String? _pluginKeyboardSelectedItemId;
  int _pluginKeyboardSelectedIndex = 0;
  Timer? _pluginQueryDebounce;

  /// Set when Enter is pressed while a query is still waiting out its debounce:
  /// the visible frame predates what the user typed, so the submit is deferred
  /// until the fresh frame answering the flushed query arrives (see
  /// [_submitPluginItem] / [_onPluginFrame]).
  bool _pluginSubmitPending = false;
  bool _pluginWindowWidened = false;
  bool _pluginWindowUserResized = false;
  Timer? _pluginWidthCollapseTimer;
  late final AnimationController _pluginWindowTransitionController;
  double _pluginWindowOpacity = 1;
  int _pluginWindowTransitionVersion = 0;
  String? _pluginToast;
  Timer? _pluginToastTimer;

  /// Toast styling from the `toast` command: `success` (default), `error`,
  /// `info`, or `progress` (which pins the toast until a later update or a
  /// determinate `progress` value; re-sending the same `id` replaces it).
  String _pluginToastStyle = 'success';
  double? _pluginToastProgress;

  /// `inputMode: "submit"`: the last query text sent via `submitQuery`, so a
  /// second Enter on unchanged text activates the selected item instead of
  /// re-submitting.
  String? _pluginLastSubmittedQuery;

  /// Scrolls the detail (markdown document) view from arrow/page keys.
  final ScrollController _pluginDetailScroll = ScrollController();
  String? _pendingLauncherQuickAction;
  int _pendingLauncherQuickActionAttempt = 0;

  late final List<_LauncherFunctionCommand> _functionCommands = <_LauncherFunctionCommand>[
    _LauncherFunctionCommand(
      name: 'timer',
      description: 'Create a quick timer',
      usage: r'$timer 1 stretch',
      icon: Icons.timer_outlined,
      shortcut: 't',
      handler: _buildFunctionTimerResults,
    ),
    _LauncherFunctionCommand(
      name: 'clear',
      description: 'Clear cache folders',
      usage: r'$clear cache',
      icon: Icons.cleaning_services_rounded,
      handler: _buildFunctionClearResults,
    ),
    _LauncherFunctionCommand(
      name: 'translate',
      description: 'Translate text',
      usage: r'$tr hello  •  $tr hello from en  •  $tr hello from en to ro',
      icon: Icons.translate_rounded,
      debounce: const Duration(milliseconds: 350),
      shortcut: 'tr',
      streamingHandler: _streamFunctionTranslateResults,
    ),
    _LauncherFunctionCommand(
      name: 'reindex',
      description: 'Reindex launcher files',
      usage: r'$reindex files',
      icon: Icons.manage_search_rounded,
      handler: _buildFunctionReindexResults,
    ),
    _LauncherFunctionCommand(
      name: 'unit',
      description: 'Convert units',
      usage: r'$unit 10 km to mi',
      icon: Icons.straighten_rounded,
      handler: _buildFunctionUnitResults,
    ),
    _LauncherFunctionCommand(
      name: 'cur',
      description: 'Convert currency',
      usage: r'$cur 1 USD to EUR',
      icon: Icons.currency_exchange_rounded,
      aliases: <String>['currency'],
      handler: _buildFunctionCurrencyResults,
    ),
    _LauncherFunctionCommand(
      name: 'c',
      description: 'Calculate expression',
      usage: r'$c 1+3/5',
      icon: Icons.calculate_rounded,
      aliases: <String>['calc'],
      handler: _buildFunctionCalculatorResults,
    ),
    _LauncherFunctionCommand(
      name: 'design',
      description: r'Change launcher design; customize settings with $theme',
      usage: r'$design serene',
      icon: Icons.palette_outlined,
      handler: _buildFunctionDesignResults,
    ),
    _LauncherFunctionCommand(
      name: 'theme',
      description: 'Customize launcher designs and their settings',
      usage: r'$theme',
      icon: Icons.tune_rounded,
      // The query router opens the embedded panel before command dispatch.
      handler: (String _) => <LauncherSearchResultItem>[],
    ),
    _LauncherFunctionCommand(
      name: 'background',
      description: 'Change the QuickMenu and Launcher glass background',
      usage: r'$background none|blur|acrylic|mica',
      icon: Icons.blur_on_rounded,
      handler: _buildFunctionBackgroundResults,
    ),
    _LauncherFunctionCommand(
      name: 'sys',
      description: 'System power actions',
      usage: r'$sys shutdown',
      icon: Icons.power_settings_new_rounded,
      aliases: <String>['system', 'power'],
      handler: _buildFunctionSystemResults,
    ),
  ];

  late final List<LauncherSearchResultItem> _launcherShortcuts = <LauncherSearchResultItem>[
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: '/',
      caption: 'Quick Action',
      prefix: '/',
      icon: Icons.bolt_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: '.',
      caption: 'Window Search',
      prefix: '.',
      icon: Icons.window_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: ',',
      caption: 'Browser Tabs',
      prefix: ',',
      icon: Icons.tab_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: "> or ? or space",
      caption: 'File Search',
      prefix: ">",
      icon: Icons.search_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: r'C:\path ~name',
      caption: 'Folder contents  ·  "~name" searches all subfolders',
      prefix: r'C:\',
      icon: Icons.folder_open_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: "'",
      caption: 'Bookmarks / CLI / Apps',
      prefix: "'",
      icon: Icons.bookmark_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'b ',
      caption: 'Bookmarks  ·  "b add <url>" to save',
      prefix: 'b ',
      icon: Icons.bookmark_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'cli ',
      caption: 'CLI Book  ·  run commands inside Tabame',
      prefix: 'cli ',
      icon: Icons.terminal_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'app ',
      caption: 'Apps',
      prefix: 'app ',
      icon: Icons.apps_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'auth ',
      caption: 'Authenticator',
      prefix: 'auth ',
      icon: Icons.password_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'd ',
      caption: 'Desktop Files',
      prefix: 'd ',
      icon: Icons.desktop_windows_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'ql ',
      caption: 'Quicklinks',
      prefix: 'ql ',
      icon: Icons.link_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'clb',
      caption: 'Clipboard History',
      prefix: 'clb ',
      icon: Icons.content_paste_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'n ',
      caption: 'Notion',
      prefix: 'n ',
      icon: Icons.description_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'o ',
      caption: 'Obsidian',
      prefix: 'o ',
      icon: Icons.menu_book_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'r ',
      caption: 'Recent Files',
      prefix: 'r ',
      icon: Icons.history_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 's ',
      caption: 'Steam Games',
      prefix: 's ',
      icon: Icons.sports_esports_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 't ',
      caption: 'Terminal Profiles',
      prefix: 't ',
      icon: Icons.terminal_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'm or m[1-5]',
      caption: 'Media Control',
      prefix: 'm ',
      icon: Icons.music_note,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'bm ',
      caption: 'Browser Media',
      prefix: 'bm ',
      icon: Icons.video_library_outlined,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'sp ',
      caption: 'Spotify',
      prefix: 'sp ',
      icon: Icons.music_note_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'mp ',
      caption: 'Music Player',
      prefix: 'mp ',
      icon: Icons.library_music_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'crypto ',
      caption: 'Crypto Watchlist',
      prefix: 'crypto ',
      icon: Icons.currency_bitcoin_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'stock ',
      caption: 'Stock Watchlist',
      prefix: 'stock ',
      icon: Icons.candlestick_chart_outlined,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'wiz ',
      caption: 'Wizardly Tools',
      prefix: 'wiz ',
      icon: Icons.auto_fix_high_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'ws ',
      caption: 'Workspaces',
      prefix: 'ws ',
      icon: Icons.dashboard_customize_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: r'$',
      caption: 'Functions',
      prefix: r'$',
      icon: Icons.functions_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: '*hk',
      caption: 'Hotkey Info',
      prefix: '*hk',
      icon: Icons.keyboard_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: '!',
      caption: 'Plugin Standalone Launcher',
      prefix: '!',
      icon: Icons.extension_rounded,
    )),
    const LauncherSearchResultItem.shortcut(LauncherShortcut(
      label: 'plugins',
      caption: 'Plugin Settings',
      prefix: '',
      icon: Icons.extension_outlined,
      opensPluginManager: true,
    )),
  ];

  // ignore: prefer_final_fields
  bool _launcherAnimatedOnce = false;

  @override
  void initState() {
    super.initState();
    _previewOnly = DesignPreview.isActive(context);
    if (_previewOnly) {
      _design = user.launcherDesign;
      if (widget._previewFileSearch) {
        final String documents = Platform.isWindows ? r'C:\Users\You\Documents' : '/home/you/Documents';
        _controller.text = '> project';
        _searchMode = LauncherSearchMode.filesOnly;
        _results = <LauncherSearchResultItem>[
          LauncherSearchResultItem.file(File(p.join(documents, 'Project proposal.pdf'))),
          LauncherSearchResultItem.file(File(p.join(documents, 'Project notes.md'))),
          LauncherSearchResultItem.file(File(p.join(documents, 'Project budget.xlsx'))),
          LauncherSearchResultItem.file(Directory(p.join(documents, 'Project assets'))),
        ];
      } else {
        _results = _launcherShortcuts.take(5).toList();
      }
      _isFilePreviewVisible = false;
      return;
    }
    QuicklinkStore.changes.addListener(_reloadQuicklinks);
    _pluginWindowTransitionController = AnimationController(vsync: this);
    _scrollController.addListener(_updateResultsSectionHeader);
    QuickMenuFunctions.addListener(this);
    WindowManager.instance.addListener(this);
    _design = user.launcherDesign;
    _isFilePreviewVisible = Boxes.pref.getBool(_filePreviewVisiblePreferenceKey) ?? true;
    _previewWidthPercent = Boxes.pref.getDouble(_previewWidthPercentPreferenceKey)?.clamp(0.0, 100.0).toDouble();
    // The default is not a cap: restore the height saved by the resize handle.
    _resultsMaxHeight =
        math.max(_minResultsHeight, Boxes.pref.getDouble('launcherResultsHeight') ?? _defaultResultsHeight);
    // Rescan the plugins folder so freshly-dropped plugins are available without
    // an app restart. If a keyword becomes matchable after the scan, re-run the
    // current query so it activates.
    unawaited(PluginRegistry.load().then((_) {
      if (!mounted || _activePlugin != null) return;
      final String query = _controller.text;
      if (PluginRegistry.matchKeyword(query) != null ||
          _pluginKeywordSuggestions(query) != null ||
          LauncherQuery.parse(query).mode == LauncherSearchMode.pluginsOnly) {
        _onSearchChanged(query);
      }
    }));
    // if (Globals.isStandaloneLauncher == true) {
    //   Future<void>.delayed(const Duration(milliseconds: 300), () {
    //     _controller.text = user.launcherSearchText;
    //     setState(() {});
    //   });
    // } else {
    _controller.text = widget.tab?.query ?? user.launcherSearchText;
    // }
    // _controller.selection = TextSelection.fromPosition(TextPosition(offset: _controller.text.length));
    _controller.selection = TextSelection.collapsed(offset: _controller.text.length);
    _initLauncherTabs();
    Globals.quickMenuSearchInputVersion.addListener(_consumePendingQuickMenuSearchInput);
    FocusManager.instance.addListener(_onFocusManagerChanged);
    FocusManager.instance.addEarlyKeyEventHandler(_onLauncherSuspendKey);
    FocusManager.instance.addEarlyKeyEventHandler(_onFocusSearchKey);
    _searchFocusNode.onKeyEvent = _onKeyEvent;
    _resultsFocusNode.onKeyEvent = _onKeyEvent;

    _searchFocusNode.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Win32.setWindowInvisible(false);
      _canConsumePendingInput = true;
      _startWindowRefreshLoop();
      _searchFocusNode.requestFocus();

      unawaited(_refreshWindowsBeforeSearch());
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final RenderBox box = context.findRenderObject() as RenderBox;
      Globals.launcherCurrentSize = box.size;
    });
    // Re-request focus after the window activation delay settles (the OS
    // Win32.activateWindow call in onQuickMenuShown fires ~100 ms after show).
    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (_canFocusLauncher) {
        windowManager.focus();
        _focusSearch();
      }
    });
  }

  Future<void> _refreshWindowsBeforeSearch() async {
    await WindowWatcherService.instance.refresh();
    if (!mounted) return;

    _consumePendingQuickMenuSearchInput();
    unawaited(_refreshLauncherCatalogs());
    _onSearchChanged(_controller.text);
  }

  @override
  void didUpdateWidget(Launcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_previewOnly) _onLauncherWidgetUpdated(oldWidget);
  }

  @override
  void onWindowResize() => _onPluginWindowResize();

  @override
  void onWindowResized() => _onPluginWindowResized();

  // A saved session parks the launcher instead of closing it, so its plugins
  // keep running until the user comes back.
  @override
  Future<void> onQuickMenuSwitchedPage(QuickMenuPage newType, QuickMenuPage oldType, bool visible) async {
    if (_keepsSessionAlive) return;
    if (oldType == QuickMenuPage.launcher && newType != QuickMenuPage.launcher) {
      _deactivatePlugin();
    }
  }

  @override
  Future<void> onQuickMenuToggled(bool visible, QuickMenuPage type) async {
    if (_keepsSessionAlive) return;
    if (!visible) _deactivatePlugin();
  }

  @override
  Future<void> onQuickMenuVisible(QuickMenuPage type, bool center) async {
    // The QuickMenu resets the window to the launcher width when it opens; a
    // resumed tab whose plugin wants a wide window widens it again.
    if (type == QuickMenuPage.launcher && widget.tab != null && _isActiveTab) unawaited(_syncPluginWindowWidth());
  }

  KeyEventResult _onLauncherSuspendKey(KeyEvent event) {
    if (!Platform.isWindows ||
        !mounted ||
        !_isActiveTab ||
        Globals.isStandaloneLauncher ||
        Globals.quickMenuPage != QuickMenuPage.launcher ||
        !QuickMenuFunctions.isQuickMenuVisible) return KeyEventResult.ignored;
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    if (event.logicalKey != LogicalKeyboardKey.keyV ||
        !keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isShiftPressed ||
        keyboard.isMetaPressed) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      _keyRepeatTimer?.cancel();
      _lastPressedKey = null;
      _isRepeatingKey.value = false;
      _launcherFocusRetryTimer?.cancel();
      QuickMenuFunctions.suspendLauncher();
    }
    return KeyEventResult.handled;
  }

  /// Ctrl+F puts the caret in the search field from anywhere in the
  /// launcher: a plugin form or detail view, a workspace field, the results.
  /// It runs before any control sees the key, so none can keep it. An open
  /// dialog keeps its own Ctrl+F, such as the quicklink manager's search.
  KeyEventResult _onFocusSearchKey(KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.keyF || event is KeyUpEvent) return KeyEventResult.ignored;
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    if (!keyboard.isControlPressed || keyboard.isShiftPressed || keyboard.isAltPressed || keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (!_canForceSearchFocus) return KeyEventResult.ignored;
    if (event is KeyDownEvent) _focusSearch();
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    if (_previewOnly) {
      _searchToken.dispose();
      _pluginDetailScroll.dispose();
      _controller.dispose();
      _searchFocusNode.dispose();
      _resultsFocusNode.dispose();
      _scrollController.dispose();
      _activeIndexNotifier.dispose();
      _isRepeatingKey.dispose();
      _windowPreviewCacheVersion.dispose();
      super.dispose();
      return;
    }
    // Shared launcher state (page, window, pending input) belongs to the
    // launcher on screen. A tab that closed, or one disposed while parked or
    // behind another tab, leaves it alone.
    final LauncherTab? tab = widget.tab;
    final bool ownsLauncherTeardown = tab == null || (widget.isForeground && !tab.isClosing);
    _disposeLauncherTabs();
    QuicklinkStore.changes.removeListener(_reloadQuicklinks);
    if (ownsLauncherTeardown) {
      QuickMenuFunctions.clearPreservedLauncherState();
      Globals.quickMenuPage = QuickMenuPage.quickMenu;
    }
    WindowManager.instance.removeListener(this);
    QuickMenuFunctions.removeListener(this);
    _searchToken.dispose();
    _pluginQueryDebounce?.cancel();
    _pluginToastTimer?.cancel();
    _pluginDetailScroll.dispose();
    _pluginHost.dispose();
    // The host owns the process shutdown. Clear launcher-owned state here
    // without calling _exitPlugin after the controller has been disposed.
    _activePlugin = null;
    _pluginFrame = null;
    _pluginSelectedIdsByScope.clear();
    _pluginPageSelectionIds.clear();
    _pluginPageHistory.clear();
    _pluginWindowTransitionVersion++;
    _pluginWindowTransitionController.stop();
    if (ownsLauncherTeardown) {
      Globals.isLauncherPluginActive = false;
      _restorePluginWindowWidth(animate: false);
      unawaited(WindowManager.instance.setOpacity(1));
    } else if (widget.isForeground && _pluginWindowOpacity != 1) {
      // A tab closed mid-fade; the tab shown next sets the width.
      unawaited(WindowManager.instance.setOpacity(1));
    }
    _pluginWindowTransitionController.dispose();
    _resultKeys.clear();
    _quickActionKeys.clear();

    if (ownsLauncherTeardown) user.launcherSearchText = '';
    Globals.quickMenuSearchInputVersion.removeListener(_consumePendingQuickMenuSearchInput);
    FocusManager.instance.removeListener(_onFocusManagerChanged);
    FocusManager.instance.removeEarlyKeyEventHandler(_onLauncherSuspendKey);
    FocusManager.instance.removeEarlyKeyEventHandler(_onFocusSearchKey);
    _isRepeatingKey.dispose();

    if (ownsLauncherTeardown && !FileIndexer.instance.isIndexing) {
      // Only close if we are certain no background work is running.
      // FileIndexDb will reopen automatically on next access if needed.
      FileIndexDb.instance.close();
    }
    // If indexing is still in progress, leave the DB open; it will be
    // closed the next time the launcher disposes while idle.
    if (ownsLauncherTeardown) Globals.clearQuickMenuSearchInput();

    _searchDebounce?.cancel();
    _infoTimer?.cancel();
    _pluginWidthCollapseTimer?.cancel();
    _quickActionSplashTimer?.cancel();
    _keyRepeatTimer?.cancel();
    _windowRefreshTimer?.cancel();
    _launcherFocusRetryTimer?.cancel();
    _controller.dispose();
    _searchFocusNode.dispose();
    _resultsFocusNode.dispose();
    _scrollController.removeListener(_updateResultsSectionHeader);
    _scrollController.dispose();
    _activeIndexNotifier.dispose();
    _windowPreviewCacheVersion.dispose();
    super.dispose();
  }

  @override
  void onQuickActionExecute(String actionName) {
    if (actionName == "page:quickMenu") {
      Globals.quickMenuPage = QuickMenuPage.quickMenu;
      if (mounted) setState(() {});
    }
  }

  @override
  Future<void> refreshQuickMenu() async {
    if (!mounted) return;
    setState(() => _design = user.launcherDesign);
  }

  @override
  void requestQuickMenuFocus() {
    if (!_isActiveTab) return;
    _requestLauncherFocus(focusWindow: true);
    if (_activePlugin != null && !_isParked) _pluginHost.sendFocus();
  }

  @override
  void onLauncherResumed(FocusNode? previousFocusNode) {
    if (!_isActiveTab) return;
    unawaited(windowManager.focus());

    final FocusNode? focusNode = previousFocusNode;
    if (focusNode != null && focusNode.context != null && focusNode.canRequestFocus) {
      focusNode.requestFocus();
    } else if (_canFocusLauncher) {
      _focusSearch();
    }
  }

  bool get _pluginOwnsFormFocus {
    final PluginRenderFrame? frame = _pluginFrame;
    if (_activePlugin == null || frame == null) return false;
    return frame.view == PluginViewType.form ||
        (frame.view == PluginViewType.dashboard &&
            frame.dashboardPanels.any((PluginDashboardPanel panel) => panel.frame.view == PluginViewType.form));
  }

  bool get _canFocusLauncher {
    if (!mounted) return false;
    if (!_isActiveTab) return false;
    if (!QuickMenuFunctions.isQuickMenuVisible) return false;
    if (Globals.quickMenuPage != QuickMenuPage.launcher) return false;
    if (Navigator.of(context).canPop()) return false;
    if ((_searchMode == LauncherSearchMode.musicPlayer ||
            _searchMode == LauncherSearchMode.themeSettings ||
            _searchMode == LauncherSearchMode.wizardly ||
            _searchMode == LauncherSearchMode.cliBook) &&
        _resultsFocusNode.hasFocus) return false;
    // A plugin form owns focus while it is shown – the search field must not
    // steal keystrokes back from its inputs.
    if (_pluginOwnsFormFocus) return false;
    // Plugin text surfaces (detail, chat, or the split preview pane) are
    // wrapped in a SelectionArea so users can select/copy text with the mouse.
    // That widget grabs focus on tap-drag; auto-reclaiming focus for the search
    // field would yank it away mid-selection and break Ctrl+C.
    if (_activePlugin != null &&
        (_pluginFrame?.view == PluginViewType.detail ||
            _pluginFrame?.view == PluginViewType.chat ||
            (_pluginFrame?.hasPreview ?? false))) {
      return false;
    }
    return true;
  }

  void requestFocusIfNeeded(bool focusWindow) {
    if (!_canFocusLauncher) return;
    if (focusWindow) unawaited(windowManager.focus());
    if (!_searchFocusNode.hasPrimaryFocus && !_resultsFocusNode.hasPrimaryFocus) {
      _focusSearch();
    }
  }

  Timer? _searchDebounce;
  Timer? _windowRefreshTimer;
  String _lastScrollResetQuery = '';
  DateTime? _lastFolderSyncTime;
  bool _isFolderSyncing = false;

  // ---------------------------------------------------------------------------
  // Search logic
  // ---------------------------------------------------------------------------

  int _searchGeneration = 0;

  bool _hasKeyboardNavigatedCurrentQuery = false;
  String _keyboardNavigationQuery = '';

  /// The query text that produced the currently displayed [_results].
  /// Selection is only carried over between result sets of the same query –
  /// results for a different query always start at the first row.
  String? _resultsQuery;

  /// A bare arithmetic expression made up only of digits, whitespace and the
  /// arithmetic characters `. ( ) + - * / ^ %`.
  static final RegExp _mathShorthandPattern = RegExp(r'^[\d\s.()+\-*/^%]+$');

  /// At least one binary operator, so plain numbers (`100`, `3.14`) stay ordinary
  /// searches and only genuine expressions (`12*3`, `(2+3)/5`) are calculated.
  static final RegExp _mathOperatorPattern = RegExp(r'[+\-*/^%]');

  /// Matches a math expression followed by a currency conversion, e.g.
  /// `30 + (3.79*3) usd to ron`. The expression part is restricted to
  /// arithmetic-safe characters so it doesn't hijack ordinary searches.
  static final RegExp _mathCurrencyShorthandPattern = RegExp(
    r'^([\d\s.()+\-*/^%]+?)\s+([a-z]{3,4})\s+(?:to|in|into)\s+([a-z]{3,4})$',
    caseSensitive: false,
  );

  /// Matches the `m ` / `m1 ` .. `m5 ` media command prefix. With no digit the
  /// command controls global media (media keys); with a digit it targets
  /// `Boxes.appAudioControls[digit - 1]`.
  static final RegExp _mediaCommandPrefixPattern = RegExp(r'^m([1-5])? ');

  static const List<_MediaCommandAction> _mediaCommandActions = <_MediaCommandAction>[
    _MediaCommandAction(
      id: 'stop',
      label: 'Stop',
      icon: Icons.stop_rounded,
      vk: VK.MEDIA_STOP,
      aliases: <String>['s', 'stop'],
    ),
    _MediaCommandAction(
      id: 'playPause',
      label: 'Play / Pause',
      icon: Icons.play_arrow_rounded,
      vk: VK.MEDIA_PLAY_PAUSE,
      aliases: <String>['p', 'play', 'pause'],
    ),
    _MediaCommandAction(
      id: 'next',
      label: 'Next',
      icon: Icons.skip_next_rounded,
      vk: VK.MEDIA_NEXT_TRACK,
      aliases: <String>['n', 'next'],
    ),
    _MediaCommandAction(
      id: 'previous',
      label: 'Previous',
      icon: Icons.skip_previous_rounded,
      vk: VK.MEDIA_PREV_TRACK,
      aliases: <String>['pr', 'prev', 'previous'],
    ),
  ];

  // ── Spotify ("sp ") ────────────────────────────────────────────────────────
  // Drives the Spotify desktop app through SMTC via [SpotifyController]. Shows a
  // now-playing hero row (Enter toggles play/pause) plus transport controls
  // filtered by the text after `sp `.

  static const List<({String id, String label, IconData icon, String command, List<String> aliases})>
      _spotifyControlActions = <({String id, String label, IconData icon, String command, List<String> aliases})>[
    (
      id: 'playPause',
      label: 'Play / Pause',
      icon: Icons.play_arrow_rounded,
      command: SpotifyController.cmdTogglePlayPause,
      aliases: <String>['p', 'play', 'pause', 'toggle'],
    ),
    (
      id: 'next',
      label: 'Next Track',
      icon: Icons.skip_next_rounded,
      command: SpotifyController.cmdNext,
      aliases: <String>['n', 'next', 'skip', 'forward'],
    ),
    (
      id: 'previous',
      label: 'Previous Track',
      icon: Icons.skip_previous_rounded,
      command: SpotifyController.cmdPrevious,
      aliases: <String>['pr', 'prev', 'previous', 'back'],
    ),
  ];

  /// Strips a leading `x = ` variable-assignment prefix (as produced by the
  /// calculator parser for each `|`-separated expression) so only the numeric
  /// result gets copied to the clipboard.
  static final RegExp _mathAssignmentPrefix = RegExp(r'^[a-zA-Z]\w*\s*=\s*');

  /// The key of the market workspace the current query opens, if any.
  @override
  GlobalKey<LauncherMarketWorkspaceState>? get _marketWorkspaceKey => switch (_searchMode) {
        LauncherSearchMode.cryptoMarket => _cryptoMarketKey,
        LauncherSearchMode.stockMarket => _stockMarketKey,
        _ => null,
      };

  Widget _buildWizardlyWorkspace() {
    return LauncherWizardlyWorkspace(
      key: _wizardlyKey,
      query: LauncherQuery.parse(_controller.text).normalized,
      onQueryChanged: (String rest) {
        final String text = 'wiz $rest';
        _controller.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
        _onSearchChanged(_controller.text);
        _focusSearch();
      },
      onSearchRequested: _focusSearch,
      onExit: () {
        _controller.clear();
        _onSearchChanged('');
        _focusSearch();
      },
    );
  }

  Widget _buildCliWorkspace() {
    return LauncherCliWorkspace(
      key: _cliKey,
      query: LauncherQuery.parse(_controller.text).normalized,
      onQueryChanged: (String rest) {
        final String text = 'cli $rest';
        _controller.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
        _onSearchChanged(_controller.text);
        _focusSearch();
      },
      onSearchRequested: _focusSearch,
      hasSearchSelection: () => !_controller.selection.isCollapsed,
      isVisible: () =>
          _isActiveTab && QuickMenuFunctions.isQuickMenuVisible && Globals.quickMenuPage == QuickMenuPage.launcher,
      onExit: () {
        _controller.clear();
        _onSearchChanged('');
        _focusSearch();
      },
    );
  }

  Widget _buildMarketWorkspace() {
    final bool crypto = _searchMode == LauncherSearchMode.cryptoMarket;
    final String prefix = crypto ? 'crypto ' : 'stock ';
    return LauncherMarketWorkspace(
      key: crypto ? _cryptoMarketKey : _stockMarketKey,
      kind: crypto ? MarketKind.crypto : MarketKind.stock,
      query: LauncherQuery.parse(_controller.text).normalized,
      isVisible: () =>
          _isActiveTab && QuickMenuFunctions.isQuickMenuVisible && Globals.quickMenuPage == QuickMenuPage.launcher,
      onSearchRequested: _focusSearch,
      onClearSearch: () {
        _controller.value = TextEditingValue(text: prefix, selection: TextSelection.collapsed(offset: prefix.length));
        _onSearchChanged(_controller.text);
        _focusSearch();
      },
      onExit: () {
        _controller.clear();
        _onSearchChanged('');
        _focusSearch();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData appTheme = Theme.of(context);
    final LauncherPalette palette = LauncherPalette.resolve(_design, brightness: appTheme.brightness);
    final bool isDark = palette.isDark;
    final bool isOmarchy = _design == LauncherDesign.omarchy;
    final bool isTui = _design == LauncherDesign.tui;
    final bool isTerminal2 = _design == LauncherDesign.terminal2;
    final bool isRetro = _design == LauncherDesign.retro;
    // Sprite types its query like a game's name-entry screen.
    final bool usesBlockCursor = isTerminal2 || isOmarchy || isTui || isRetro || _design == LauncherDesign.sprite;
    final bool isSwitchboard = _design == LauncherDesign.switchboard;
    final bool isRelay = _design == LauncherDesign.relay;
    final Color accent = palette.accent;
    final ThemeData designTheme = _buildDesignTheme(baseTheme: appTheme, palette: palette);
    final ThemeData theme =
        Design.useCustomFont ? designTheme.copyWith(textTheme: launcherTextTheme(designTheme.textTheme)) : designTheme;
    final Color onSurface = theme.colorScheme.onSurface;
    final bool hasInput = _controller.text.trim().isNotEmpty;
    final LauncherThemeData launcherTheme = LauncherThemeData(design: _design);

    // Build the shared inner content once – no per-design duplication.
    final Widget searchContent = _design.buildSearchBar(
      dragHandle: MouseRegion(
        cursor: user.useCustomCursor ? Globals.customCursor ?? SystemMouseCursors.move : SystemMouseCursors.basic,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanStart: (_) => windowManager.startDragging(),
          child: Icon(
            launcherTheme.searchIcon,
            size: launcherTheme.searchIconSize,
            color: launcherTheme.searchIconUsesOnSurface ? onSurface.withAlpha(160) : accent,
          ),
        ),
      ),
      textField: _wrapQueryMaterial(TextField(
        controller: _controller,
        focusNode: _searchFocusNode,
        selectAllOnFocus: false,
        cursorColor: _design == LauncherDesign.thermal
            ? ThermalTokens.accent
            : _design == LauncherDesign.groundGlass
                ? GroundGlassTokens.accent
                : isTui
                    ? onSurface
                    : usesBlockCursor
                        ? accent
                        : null,
        cursorWidth: isTui
            ? TuiTokens.fontSize * 0.55
            : usesBlockCursor
                ? 7
                : 2,
        cursorHeight: isTui
            ? TuiTokens.fontSize
            : usesBlockCursor
                ? 18
                : null,
        cursorOpacityAnimates: !isTui,
        cursorRadius: usesBlockCursor ? Radius.zero : const Radius.circular(2),
        style: theme.textTheme.bodyMedium?.copyWith(
          color: onSurface,
          fontSize: launcherTheme.searchFontSize,
          fontWeight: launcherTheme.searchFontWeight,
          height: isTui ? 1.125 : null,
        ),
        decoration: InputDecoration(
          hintText: (_activePlugin != null ? _pluginFrame?.placeholder : null) ??
              launcherTheme.searchHint ??
              (isTerminal2 ? 'type a command or search the system...' : 'Search applications, files, bookmarks...'),
          hintStyle: TextStyle(
            color: switch (_design) {
              LauncherDesign.liquidGlass => LiquidGlassTokens.dim,
              LauncherDesign.ukiyoe => UkiyoeTokens.dim,
              LauncherDesign.radiant => RadiantTokens.dim,
              LauncherDesign.nouveau => NouveauTokens.dim,
              LauncherDesign.satin => SatinTokens.dim,
              LauncherDesign.thermal => ThermalTokens.dim,
              LauncherDesign.groundGlass => GroundGlassTokens.dim,
              LauncherDesign.lodestone => LodestoneTokens.dim,
              LauncherDesign.sprite => SpriteTokens.dim,
              LauncherDesign.frontier => FrontierTokens.dim,
              LauncherDesign.rewind => RewindTokens.dim,
              LauncherDesign.agenda => AgendaTokens.inks.hint,
              LauncherDesign.folio => FolioTokens.inks.faint,
              LauncherDesign.umbra => UmbraTokens.inks.faint,
              LauncherDesign.explorer => ExplorerTokens.inks.faint,
              LauncherDesign.afterglow => AfterglowTokens.inks.faint,
              LauncherDesign.capillary => CapillaryTokens.resolve(isDark).dim,
              LauncherDesign.omarchy => OmarchyTokens.dim,
              LauncherDesign.newCast => RaycastTokens.muted(isDark),
              _ => onSurface.withAlpha(70),
            },
          ),
          border: InputBorder.none,
          isDense: true,
          contentPadding: EdgeInsets.only(
            left: 0,
            top: isTui ? 0 : 6,
            bottom: isTui ? 0 : 6,
            right: !isOmarchy && !isTui && (_infoText != null || _copiedFiles.isNotEmpty) ? 120 : 8,
          ),
        ),
        onChanged: _onSearchFieldChanged,
        onSubmitted: (String query) {
          if (_searchMode == LauncherSearchMode.musicPlayer) {
            _musicPlayerKey.currentState?.submit();
          } else if (_marketWorkspaceKey != null) {
            _marketWorkspaceKey!.currentState?.submit();
          } else if (_searchMode == LauncherSearchMode.wizardly) {
            _wizardlyKey.currentState?.submit();
          } else if (_searchMode == LauncherSearchMode.cliBook) {
            _cliKey.currentState?.submit();
          } else if (_searchMode == LauncherSearchMode.themeSettings) {
            _themePanelKey.currentState?.focusDesigns();
          } else {
            _onSubmitted(query);
          }
        },
      )),
      trailingBadge: _buildTrailingBadge(accent, onSurface),
      isSearching: _isSearching,
    );
    final double availableHeight = _previewOnly ? MediaQuery.sizeOf(context).height : Win32.getSize().height.toDouble();
    final double resultsHeight =
        math.max(0, math.min(_resultsMaxHeight - _resultsHeightInset, availableHeight - _resultsHeightInset));
    final Widget? tabStrip = _buildLauncherTabStrip(accent, onSurface);
    final Widget resultsContent = Focus(
      focusNode: _resultsFocusNode,
      skipTraversal: true,
      child: Material(
        type: MaterialType.transparency,
        child: ConstrainedBox(
          key: _resultsHeightKey,
          constraints: BoxConstraints(minHeight: math.min(260, resultsHeight), maxHeight: resultsHeight),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (tabStrip != null) tabStrip,
              if (_activePlugin == null && !hasInput && _results.isNotEmpty)
                _buildResultsHeaderWithBadges(accent, onSurface),
              if (_activePlugin != null)
                Expanded(child: _buildPluginBody())
              else if (_searchMode == LauncherSearchMode.themeSettings)
                Expanded(
                  child: LauncherThemePanel(
                    key: _themePanelKey,
                    query: LauncherQuery.parse(_controller.text).normalized,
                    fileSearchPreviewBuilder: (BuildContext context) => DesignPreview(
                      child: Launcher.fileSearchPreview(key: ValueKey<LauncherDesign>(user.launcherDesign)),
                    ),
                    onSearchRequested: _focusSearch,
                    onExit: () {
                      _controller.clear();
                      _onSearchChanged('');
                      _focusSearch();
                    },
                  ),
                )
              else if (_marketWorkspaceKey != null)
                Expanded(child: _buildMarketWorkspace())
              else if (_searchMode == LauncherSearchMode.wizardly)
                Expanded(child: _buildWizardlyWorkspace())
              else if (_searchMode == LauncherSearchMode.cliBook)
                Expanded(child: _buildCliWorkspace())
              else if (_searchMode == LauncherSearchMode.musicPlayer)
                Expanded(
                  child: LauncherMusicPlayer(
                    key: _musicPlayerKey,
                    query: LauncherQuery.parse(_controller.text).normalized,
                    onSearchRequested: _focusSearch,
                    onClearSearch: () {
                      _controller.value =
                          const TextEditingValue(text: 'mp ', selection: TextSelection.collapsed(offset: 3));
                      _onSearchChanged(_controller.text);
                    },
                    onExit: () {
                      _controller.clear();
                      _onSearchChanged('');
                      _focusSearch();
                    },
                  ),
                )
              else if (_results.isEmpty && isTui)
                Expanded(
                    child: Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                        _isSearching
                            ? ''
                            : hasInput
                                ? 'No matching items.'
                                : 'Type a name to begin.',
                        style: TuiTokens.mono()),
                  ),
                ))
              else if (_results.isEmpty && isSwitchboard)
                Expanded(
                  child: SwitchboardEmptyState(
                    isSearching: _isSearching,
                    hasQuery: hasInput,
                    accent: accent,
                  ),
                )
              else if (_results.isEmpty && isRelay)
                Expanded(
                  child: RelayEmptyState(
                    isSearching: _isSearching,
                    hasQuery: hasInput,
                    accent: accent,
                  ),
                )
              else
                Expanded(
                  child: Padding(
                    padding: launcherTheme.resultsListPadding,
                    child: ValueListenableBuilder<int>(
                      valueListenable: _activeIndexNotifier,
                      builder: (BuildContext context, int activeIndex, Widget? child) {
                        return ValueListenableBuilder<bool>(
                          valueListenable: _isRepeatingKey,
                          builder: (BuildContext context, bool isRepeatingKey, Widget? child) {
                            final LauncherSearchResultItem? previewResult = _previewResultAt(activeIndex);
                            final FileSystemEntity? previewEntity = previewResult?.entity;
                            final PlatformWindow? previewWindow = previewResult?.window;
                            return LayoutBuilder(
                              builder: (BuildContext context, BoxConstraints constraints) {
                                final bool showPreview = _isFilePreviewVisible &&
                                    previewResult != null &&
                                    MediaQuery.sizeOf(context).width >= _minPreviewAppWidth;
                                final double appWidth = MediaQuery.sizeOf(context).width > 0
                                    ? MediaQuery.sizeOf(context).width
                                    : constraints.maxWidth;
                                final double maxPreviewWidth =
                                    (constraints.maxWidth - _minResultsPanelWidth - _previewResizeHandleWidth)
                                        .clamp(0, constraints.maxWidth)
                                        .toDouble();
                                final double minPreviewWidth =
                                    _minPreviewPanelWidth.clamp(0, maxPreviewWidth).toDouble();
                                final double preferredPreviewWidth = _previewWidthPercent == null
                                    ? constraints.maxWidth *
                                        ((_design == LauncherDesign.strata ||
                                                _design == LauncherDesign.phosphor ||
                                                _design == LauncherDesign.crt ||
                                                isRetro)
                                            ? 0.45
                                            : 0.40)
                                    : appWidth * _previewWidthPercent! / 100;
                                final double previewWidth =
                                    preferredPreviewWidth.clamp(minPreviewWidth, maxPreviewWidth).toDouble();
                                return Stack(
                                  children: <Widget>[
                                    Positioned.fill(
                                      child: Padding(
                                        key: _resultsViewportKey,
                                        padding: EdgeInsets.only(
                                          right: showPreview ? previewWidth + _previewResizeHandleWidth : 0,
                                        ),
                                        child: PhosphorResultsPanel(
                                            enabled: _design == LauncherDesign.phosphor,
                                            child: ListView.builder(
                                              controller: _scrollController,
                                              shrinkWrap: true,
                                              itemCount: _results.length,
                                              itemBuilder: (BuildContext context, int index) {
                                                final LauncherSearchResultItem result = _results[index];
                                                final bool isSelected = index == activeIndex;
                                                late final Widget resultWidget;
                                                if (result.quicklinkResult != null) {
                                                  final LauncherQuicklinkResult quicklink = result.quicklinkResult!;
                                                  resultWidget = LauncherResultRow(
                                                    isSelected: isSelected,
                                                    isRepeating: isRepeatingKey,
                                                    accent: accent,
                                                    onSurface: onSurface,
                                                    onTap: () => _openQuicklink(quicklink),
                                                    onHover: () => _selectResultFromMouse(index),
                                                    icon: Icon(QuicklinkUi.iconFor(quicklink), size: 18, color: accent),
                                                    title: quicklink.title,
                                                    subtitle: quicklink.subtitle,
                                                    badge: quicklink.quicklink?.pinned == true
                                                        ? Icon(Icons.push_pin_outlined,
                                                            size: 13, color: onSurface.withAlpha(160))
                                                        : null,
                                                  );
                                                } else if (result.isShortcut) {
                                                  resultWidget = _buildShortcutResult(context, theme, result.shortcut!,
                                                      index, isSelected, isRepeatingKey);
                                                } else if (result.isFile) {
                                                  resultWidget = _buildFileResult(context, theme, result.entity!,
                                                      result.nodeId, index, isSelected, isRepeatingKey,
                                                      displayRoot: result.displayRoot);
                                                } else if (result.isApp) {
                                                  resultWidget = _buildAppResult(context, theme, result.appResult!,
                                                      result.nodeId, index, isSelected, isRepeatingKey);
                                                } else if (result.isWindow) {
                                                  resultWidget = _buildWindowResult(context, theme, result.window!,
                                                      index, isSelected, isRepeatingKey);
                                                } else if (result.isBrowserTab) {
                                                  resultWidget = _buildBrowserTabResult(context, theme,
                                                      result.browserTab!, index, isSelected, isRepeatingKey);
                                                } else if (result.isBookmark) {
                                                  resultWidget = _buildBookmarkResult(context, theme,
                                                      result.bookmarkResult!, index, isSelected, isRepeatingKey);
                                                } else if (result.isNotion) {
                                                  resultWidget = _buildNotionResult(context, theme,
                                                      result.notionResult!, index, isSelected, isRepeatingKey);
                                                } else if (result.isObsidian) {
                                                  resultWidget = _buildObsidianResult(context, theme,
                                                      result.obsidianResult!, index, isSelected, isRepeatingKey);
                                                } else if (result.isSteam) {
                                                  resultWidget = _buildSteamResult(context, theme, result.steamResult!,
                                                      index, isSelected, isRepeatingKey);
                                                } else if (result.isInfo) {
                                                  resultWidget = _buildInfoResult(context, theme, result.infoResult!,
                                                      index, isSelected, isRepeatingKey);
                                                } else {
                                                  resultWidget = _buildQuickActionResult(context, theme,
                                                      result.quickAction!, index, isSelected, isRepeatingKey);
                                                }
                                                final Widget resultWithDivider =
                                                    result.shortcut?.showDividerBefore == true
                                                        ? Column(
                                                            mainAxisSize: MainAxisSize.min,
                                                            children: <Widget>[
                                                              // if (_design == LauncherDesign.newCast)
                                                              Padding(
                                                                key: _pluginsSectionHeaderKey,
                                                                padding: EdgeInsets.zero,
                                                                child: _design.buildSectionHeader(label: 'Plugins'),
                                                              ),
                                                              Divider(
                                                                height: 17,
                                                                thickness: 1,
                                                                indent: 12,
                                                                endIndent: 12,
                                                                color: theme.colorScheme.outlineVariant.withAlpha(150),
                                                              ),
                                                              resultWidget,
                                                            ],
                                                          )
                                                        : resultWidget;
                                                return KeyedSubtree(
                                                  key: _resultKeys[_resultKeyId(result, index)],
                                                  child: LauncherRaycastResultIndex(
                                                    index: index,
                                                    child: MouseRegion(
                                                      onHover: (PointerHoverEvent event) =>
                                                          _selectResultFromPointerHover(event, index),
                                                      child: Stack(
                                                        alignment: Alignment.centerRight,
                                                        children: <Widget>[
                                                          if (_design == LauncherDesign.aurora &&
                                                              (index == 0 ||
                                                                  _auroraResultGroup(_results[index - 1]) !=
                                                                      _auroraResultGroup(result)))
                                                            Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                                                              _design.buildSectionHeader(
                                                                  label: _auroraResultGroup(result)),
                                                              resultWithDivider,
                                                            ])
                                                          else
                                                            resultWithDivider,
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                );
                                              },
                                            )),
                                      ),
                                    ),
                                    if (showPreview)
                                      Positioned(
                                        top: 0,
                                        right: 0,
                                        bottom: 0,
                                        width: previewWidth,
                                        child: previewEntity != null
                                            ? _LauncherFilePreviewPanel(
                                                key: ValueKey<String>(previewEntity.path),
                                                entity: previewEntity,
                                                onOpen: () => _onSubmitted(_controller.text),
                                                design: _design,
                                                accent: accent,
                                                onSurface: onSurface,
                                              )
                                            : ValueListenableBuilder<int>(
                                                valueListenable: _windowPreviewCacheVersion,
                                                builder: (BuildContext context, int version, Widget? child) {
                                                  final PlatformWindow window = previewWindow!;
                                                  return _LauncherWindowPreviewPanel(
                                                    key: ValueKey<String>(window.identity),
                                                    window: window,
                                                    preview: _windowPreviewCache[window.identity],
                                                    onPreviewNeeded: () => _captureWindowPreview(window),
                                                    design: _design,
                                                    accent: accent,
                                                    onSurface: onSurface,
                                                  );
                                                },
                                              ),
                                      ),
                                    if (showPreview)
                                      Positioned(
                                        top: 0,
                                        right: previewWidth,
                                        bottom: 0,
                                        width: _previewResizeHandleWidth,
                                        child: MouseRegion(
                                          cursor: SystemMouseCursors.resizeLeftRight,
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onHorizontalDragUpdate: (DragUpdateDetails details) {
                                              final double resizedWidth = (previewWidth - details.delta.dx)
                                                  .clamp(minPreviewWidth, maxPreviewWidth)
                                                  .toDouble();
                                              setState(() => _previewWidthPercent = resizedWidth / appWidth * 100);
                                            },
                                            onHorizontalDragEnd: (_) => _persistPreviewWidthPercent(),
                                            onHorizontalDragCancel: _persistPreviewWidthPercent,
                                            child: Center(
                                              child: Container(
                                                width: 1,
                                                color: accent.withAlpha(45),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                );
                              },
                            );
                          },
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    final Widget frame = _buildLauncherFrame(
      searchContent: searchContent,
      resultsContent: resultsContent,
      resizeHandle: _buildHeightResizeHandle(accent, onSurface),
    );

    final ThemeData launcherThemeData = !Design.useCustomFont || launcherTheme.config.usesDesignFont
        ? theme
        : theme.copyWith(
            textTheme: GoogleFonts.getTextTheme(Design.entryFontFamily, theme.textTheme),
          );

    final Widget appearanceFrame = _buildLauncherAppearanceFrame(frame);

    return Focus(
      // Tab and session shortcuts still work while a plugin form or workspace
      // field has focus, once that control has passed on the key.
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onLauncherTreeKeyEvent,
      child: Theme(
        data: launcherThemeData,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (PointerDownEvent event) {
            // A click may move focus on purpose; stop moving it back.
            _endFocusSearchOnShow();
            if ((event.buttons & kBackMouseButton) == 0) return;
            if (_searchMode == LauncherSearchMode.musicPlayer) {
              _musicPlayerKey.currentState?.navigateBack();
            } else if (_searchMode == LauncherSearchMode.wizardly) {
              _wizardlyKey.currentState?.navigateBack();
            } else if (_searchMode == LauncherSearchMode.cliBook) {
              _cliKey.currentState?.navigateBack();
            } else {
              _marketWorkspaceKey?.currentState?.navigateBack();
            }
          },
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onSecondaryTap: _openActionsForActiveResult,
            child: LauncherTheme(data: launcherTheme, palette: palette, child: appearanceFrame),
          ),
        ),
      ),
    );
  }

  Widget _wrapQueryMaterial(Widget textField) {
    if (_design == LauncherDesign.thermal) return ThermalQueryHeat(controller: _controller, child: textField);
    if (_design == LauncherDesign.groundGlass) return GroundGlassQueryRack(controller: _controller, child: textField);
    return textField;
  }

  Widget _buildLauncherAppearanceFrame(Widget frame) {
    final List<double> points = Design.panelOpacityPoints;
    final List<(double, double)> opacityStops = <(double, double)>[];
    for (int index = 0; index + 1 < points.length; index += 2) {
      opacityStops.add((
        points[index].clamp(0.0, 1.0).toDouble(),
        points[index + 1].clamp(0.0, 1.0).toDouble(),
      ));
    }
    if (opacityStops.length < 2) {
      opacityStops
        ..clear()
        ..addAll(<(double, double)>[(0.0, 1.0), (1.0, 1.0)]);
    }
    opacityStops.sort(((double, double) left, (double, double) right) => left.$1.compareTo(right.$1));
    if (opacityStops.every(((double, double) point) => point.$2 >= 0.999)) {
      return frame;
    }

    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (Rect bounds) => LinearGradient(
        begin: panelAlignmentMap[Design.panelOpacityBegin] ?? Alignment.topCenter,
        end: panelAlignmentMap[Design.panelOpacityEnd] ?? Alignment.bottomCenter,
        colors: opacityStops
            .map(((double, double) point) => Colors.white.withValues(alpha: point.$2))
            .toList(growable: false),
        stops: opacityStops.map(((double, double) point) => point.$1).toList(growable: false),
      ).createShader(bounds),
      child: frame,
    );
  }

  void _persistPreviewWidthPercent() {
    final double? percent = _previewWidthPercent;
    if (percent == null) return;
    unawaited(Boxes.updateSettings(_previewWidthPercentPreferenceKey, percent));
  }

  Widget _buildHeightResizeHandle(Color accent, Color onSurface) {
    final bool isVisible = _isResizeHandleHovered || _isResizingResults;
    final bool disableAnimations = MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return MouseRegion(
      cursor: SystemMouseCursors.resizeUpDown,
      onEnter: (_) {
        if (!_isResizeHandleHovered) setState(() => _isResizeHandleHovered = true);
      },
      onExit: (_) {
        if (_isResizeHandleHovered) setState(() => _isResizeHandleHovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: (DragStartDetails details) {
          final RenderObject? resultsObject = _resultsHeightKey.currentContext?.findRenderObject();
          if (resultsObject is! RenderBox || !resultsObject.hasSize) return;
          _heightResizeStart = (
            pointerY: details.globalPosition.dy,
            height: math.min(_resultsMaxHeight, resultsObject.size.height + _resultsHeightInset),
          );
          if (!_isResizingResults) setState(() => _isResizingResults = true);
        },
        onVerticalDragEnd: (_) {
          _heightResizeStart = null;
          if (_isResizingResults) setState(() => _isResizingResults = false);
          unawaited(Boxes.updateSettings('launcherResultsHeight', _resultsMaxHeight));
        },
        onVerticalDragCancel: () {
          _heightResizeStart = null;
          if (_isResizingResults) setState(() => _isResizingResults = false);
          unawaited(Boxes.updateSettings('launcherResultsHeight', _resultsMaxHeight));
        },
        onVerticalDragUpdate: (DragUpdateDetails details) {
          final ({double pointerY, double height})? start = _heightResizeStart;
          if (start == null) return;
          final RenderObject? frameObject = context.findRenderObject();
          final RenderObject? resultsObject = _resultsHeightKey.currentContext?.findRenderObject();
          if (frameObject is! RenderBox ||
              resultsObject is! RenderBox ||
              !frameObject.hasSize ||
              !resultsObject.hasSize ||
              !frameObject.constraints.hasBoundedHeight) return;

          // Measure all theme chrome (including footer, borders and controls),
          // and use the parent's logical-pixel limit, which already excludes
          // outer window padding. No per-theme or screen-size allowance needed.
          final double chromeHeight = math.max(0, frameObject.size.height - resultsObject.size.height);
          final double maxHeight =
              math.max(_resultsHeightInset, frameObject.constraints.maxHeight - chromeHeight + _resultsHeightInset);
          final double minHeight = math.min(_minResultsHeight, maxHeight);
          // Anchor to the visible height once per gesture. Reading it on every
          // update loses movement when several pointer events precede layout.
          // Global displacement also stays stable as the handle itself moves.
          final double nextHeight =
              (start.height + details.globalPosition.dy - start.pointerY).clamp(minHeight, maxHeight).toDouble();

          if (nextHeight == _resultsMaxHeight) return;

          setState(() => _resultsMaxHeight = nextHeight);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            final RenderObject? renderObject = context.findRenderObject();
            if (renderObject is RenderBox) Globals.launcherCurrentSize = renderObject.size;
          });
        },
        child: SizedBox(
          height: 16,
          child: Center(
            child: AnimatedOpacity(
              opacity: isVisible ? 1 : 0,
              duration: disableAnimations ? Duration.zero : Duration(milliseconds: isVisible ? 140 : 90),
              curve: Curves.easeOutQuart,
              child: Container(
                width: 64,
                height: 3,
                decoration: BoxDecoration(
                  color: Color.alphaBlend(accent.withAlpha(80), onSurface.withAlpha(35)),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Returns the badge shown in the search bar trailing area.
  /// Priority: info badge (transient) > copied files bubble (persistent).
  Widget _buildResultsHeaderWithBadges(Color accent, Color onSurface) {
    _scheduleResultsSectionHeaderUpdate();
    final bool hasPluginsSection = _results.any(
      (LauncherSearchResultItem result) => result.shortcut?.showDividerBefore == true,
    );
    return Row(
      children: <Widget>[
        Expanded(
          child:
              _design.buildSectionHeader(label: hasPluginsSection && _isPluginsSectionActive ? 'Plugins' : 'Results'),
        ),
        _LauncherStatusBadges(
          accent: accent,
          onSurface: onSurface,
          onOpenTimers: () => _openLauncherPanel(context, const TimersWidget()),
          onOpenReminders: () => _openLauncherPanel(context, const RemindersPanel()),
        ),
      ],
    );
  }

  void _scheduleResultsSectionHeaderUpdate() {
    if (_resultsSectionHeaderUpdateScheduled) return;
    _resultsSectionHeaderUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _resultsSectionHeaderUpdateScheduled = false;
      _updateResultsSectionHeader();
    });
  }

  void _updateResultsSectionHeader() {
    if (!mounted) return;

    final bool hasPluginsSection = _results.any(
      (LauncherSearchResultItem result) => result.shortcut?.showDividerBefore == true,
    );
    if (!hasPluginsSection) {
      _pluginsSectionResultsIdentity = _results;
      _pluginsSectionStartOffset = null;
      if (_isPluginsSectionActive) setState(() => _isPluginsSectionActive = false);
      return;
    }

    if (!identical(_pluginsSectionResultsIdentity, _results)) {
      _pluginsSectionResultsIdentity = _results;
      _pluginsSectionStartOffset = null;
      if (_isPluginsSectionActive) {
        setState(() => _isPluginsSectionActive = false);
        return;
      }
    }

    final RenderObject? headerObject = _pluginsSectionHeaderKey.currentContext?.findRenderObject();
    final RenderObject? viewportObject = _resultsViewportKey.currentContext?.findRenderObject();
    if (headerObject is RenderBox &&
        viewportObject is RenderBox &&
        headerObject.hasSize &&
        viewportObject.hasSize &&
        _scrollController.hasClients) {
      final double headerTop = headerObject.localToGlobal(Offset.zero).dy;
      final double viewportTop = viewportObject.localToGlobal(Offset.zero).dy;
      _pluginsSectionStartOffset = _scrollController.offset + headerTop - viewportTop;
    }

    final double? sectionStartOffset = _pluginsSectionStartOffset;
    if (sectionStartOffset == null || !_scrollController.hasClients) return;

    // The section becomes active when its heading reaches the top of the
    // scrolling viewport, which is the point at which the fixed heading is
    // representing the Plugins section rather than the preceding results.
    final bool isPluginsSectionActive = _scrollController.offset >= sectionStartOffset - 0.5;
    if (isPluginsSectionActive == _isPluginsSectionActive) return;
    setState(() => _isPluginsSectionActive = isPluginsSectionActive);
  }

  Widget? _buildTrailingBadge(Color accent, Color onSurface) {
    if (_infoText != null) return _buildInfoBadge(accent, onSurface);
    if (_copiedFiles.isNotEmpty) return _buildCopiedFilesBubble(accent, onSurface);
    return _buildSaveSessionButton(accent, onSurface);
  }

  Widget _buildCopiedFilesBubble(Color accent, Color onSurface) {
    return GestureDetector(
      onTap: _clearCopiedFiles,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: accent.withAlpha(35),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: accent.withAlpha(70)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.file_copy_rounded,
              size: 14,
              color: accent,
            ),
            const SizedBox(width: 5),
            Text(
              '${_copiedFiles.length}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: onSurface,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                  ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.close_rounded,
              size: 12,
              color: onSurface.withAlpha(160),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoBadge(Color accent, Color onSurface) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: accent.withAlpha(35),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: accent.withAlpha(70)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            _infoIcon ?? Icons.check_circle_outline_rounded,
            size: 14,
            color: accent,
          ),
          const SizedBox(width: 6),
          Text(
            _infoText!,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: onSurface,
                  fontWeight: FontWeight.w600,
                  fontSize: 11,
                ),
          ),
        ],
      ),
    );
  }
}
