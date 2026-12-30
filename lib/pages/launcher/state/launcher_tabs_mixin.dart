part of '../../launcher.dart';

// ignore_for_file: annotate_overrides

// ---------------------------------------------------------------------------
// Tabs (Ctrl+T, Ctrl+1…9) and saved sessions (Ctrl+S)
// ---------------------------------------------------------------------------
//
// Each tab is its own Launcher, mounted by LauncherTabsHost. A tab that is
// behind another tab, or parked while the QuickMenu is shown, keeps running:
// these helpers keep it from touching the shared window, focus and globals
// until it is shown again. An untabbed launcher (previews, warm-up) behaves
// exactly as before.

mixin _LauncherTabsMixin on _LauncherStateMembersMixin {
  /// The foreground state last acted on, so a quick hide/show within one
  /// frame isn't handled twice.
  bool _handledForeground = true;

  /// The tab went out of view while still the active tab: the launcher was
  /// closed or another page shown, not a tab switch. Coming back is then a
  /// reopen and refreshes like a freshly opened launcher.
  bool _leftWhileActiveTab = false;

  /// Identifies the current [_focusSearchOnShow] retries; bumping it ends
  /// them.
  int _showFocusRequest = 0;

  LauncherSession get _session => LauncherSession.instance;

  bool get _isActiveTab {
    final LauncherTab? tab = widget.tab;
    return tab == null || _session.isActive(tab);
  }

  /// A tabbed launcher that is not on screen: behind another tab, or parked
  /// while another page is shown.
  bool get _isParked =>
      widget.tab != null &&
      (!_isActiveTab || Globals.quickMenuPage != QuickMenuPage.launcher || !QuickMenuFunctions.isQuickMenuVisible);

  /// Leaving the launcher page parks this launcher instead of disposing it.
  bool get _keepsSessionAlive => widget.tab != null && _session.keepsLauncherAlive;

  void _initLauncherTabs() {
    final LauncherTab? tab = widget.tab;
    if (tab == null) return;
    _handledForeground = widget.isForeground;
    _session.addListener(_onLauncherSessionChanged);
    FocusManager.instance.addEarlyKeyEventHandler(_onTabEarlyKeyEvent);
    // A new tab starts without a plugin, whatever the previous tab showed.
    if (widget.isForeground) Globals.isLauncherPluginActive = false;
    // The window may still be wide for the tab before it, such as a closed
    // plugin tab that showed a preview pane.
    if (widget.isForeground && tab.builtWhileShown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_syncPluginWindowWidth());
      });
    }
    final String quickAction = tab.takePendingQuickAction();
    if (quickAction.isNotEmpty) {
      _pendingLauncherQuickAction = quickAction;
      _pendingLauncherQuickActionAttempt = 0;
    }
  }

  void _disposeLauncherTabs() {
    if (widget.tab == null) return;
    _showFocusRequest++;
    _session.removeListener(_onLauncherSessionChanged);
    FocusManager.instance.removeEarlyKeyEventHandler(_onTabEarlyKeyEvent);
  }

  /// Keeps the visible tab strip current. Tabs behind it are rebuilt by the
  /// host when they are shown again.
  void _onLauncherSessionChanged() {
    if (!mounted || !_isActiveTab) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return;
    }
    setState(() {});
  }

  void _onLauncherWidgetUpdated(Launcher oldWidget) {
    if (widget.tab == null || oldWidget.isForeground == widget.isForeground) return;
    // React after the host's frame: the tab's ExcludeFocus and TickerMode
    // have flipped by then, so focus requests and animations take effect.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.tab == null) return;
      final bool foreground = widget.isForeground;
      if (foreground == _handledForeground) return;
      _handledForeground = foreground;
      foreground ? _onEnteredForeground() : _onLeftForeground();
    });
  }

  void _onLeftForeground() {
    _leftWhileActiveTab = _isActiveTab;
    _showFocusRequest++;
    _keyRepeatTimer?.cancel();
    _lastPressedKey = null;
    _isRepeatingKey.value = false;
    _launcherFocusRetryTimer?.cancel();
    _pluginWidthCollapseTimer?.cancel();
    _pluginWidthCollapseTimer = null;
    // A width fade can't finish while this tab's ticker is muted; never leave
    // the window part-transparent.
    if (_pluginWindowTransitionController.isAnimating || _pluginWindowOpacity != 1) {
      _pluginWindowTransitionVersion++;
      _pluginWindowTransitionController.stop();
      _pluginWindowOpacity = 1;
      unawaited(WindowManager.instance.setOpacity(1));
    }
    _session.updateQuery(widget.tab!, _controller.text);
  }

  /// The tab is on screen again: after a tab switch, or when a saved session
  /// reopens. Shared settings may have changed meanwhile.
  void _onEnteredForeground() {
    final bool reopened = _leftWhileActiveTab;
    _leftWhileActiveTab = false;
    _design = user.launcherDesign;
    _isFilePreviewVisible = Boxes.pref.getBool(LauncherState._filePreviewVisiblePreferenceKey) ?? true;
    _previewWidthPercent =
        Boxes.pref.getDouble(LauncherState._previewWidthPercentPreferenceKey)?.clamp(0.0, 100.0).toDouble();
    _resultsMaxHeight = math.max(
      LauncherState._minResultsHeight,
      Boxes.pref.getDouble('launcherResultsHeight') ?? LauncherState._defaultResultsHeight,
    );
    Globals.isLauncherPluginActive = _activePlugin != null;
    user.launcherSearchText = _controller.text;
    _session.updateQuery(widget.tab!, _controller.text);
    setState(() {});

    unawaited(_syncPluginWindowWidth());
    // Never re-send a plugin's query here: that could reset its navigation.
    if (_activePlugin != null) _pluginHost.sendFocus();
    if (reopened) {
      if (_activePlugin == null && !LauncherQuery.isWorkspace(_searchMode)) {
        // As on a fresh open: window titles, indexed files and apps may have
        // changed while the launcher was closed.
        unawaited(_refreshWindowsBeforeSearch());
      } else {
        _consumePendingQuickMenuSearchInput();
      }
    }
    // On a plain tab switch the window refresh loop updates window results.
    _focusSearchOnShow();
  }

  /// Puts the caret in the search field whenever this tab is shown: when the
  /// launcher reopens on it, and when the user switches to it.
  ///
  /// The tab lost its focus while hidden. The usual focus rules
  /// ([_canFocusLauncher]) never move focus off a plugin form, detail, chat
  /// or preview view, so a plugin tab came back with nothing focused: typing
  /// and the tab shortcuts went nowhere. The window's activation and
  /// Flutter's own focus restore settle over the first few hundred
  /// milliseconds, so the request is repeated until then. It stops as soon as
  /// the user clicks or presses a key, which may move focus on purpose.
  void _focusSearchOnShow() {
    final int request = ++_showFocusRequest;
    void focus() {
      if (request != _showFocusRequest || !_canForceSearchFocus) return;
      if (!_searchFocusNode.hasPrimaryFocus) _focusSearch();
    }

    focus();
    WidgetsBinding.instance.addPostFrameCallback((_) => focus());
    for (final int delay in const <int>[16, 60, 150, 300]) {
      Timer(Duration(milliseconds: delay), focus);
    }
  }

  /// Whether the search field may take focus from anything in this launcher:
  /// when the tab is shown, and on Ctrl+F. Like [_canFocusLauncher], without
  /// the rules that leave focus with a plugin view; those keep automatic
  /// refocusing from interrupting the user. An open dialog keeps focus.
  bool get _canForceSearchFocus =>
      mounted &&
      widget.isForeground &&
      _isActiveTab &&
      QuickMenuFunctions.isQuickMenuVisible &&
      Globals.quickMenuPage == QuickMenuPage.launcher &&
      !Navigator.of(context).canPop();

  /// Ends the focus retries of [_focusSearchOnShow].
  void _endFocusSearchOnShow() => _showFocusRequest++;

  /// Sees every key press before focus routes it. A key pressed while the tab
  /// is shown, such as an arrow that moves to the results, ends the retries.
  KeyEventResult _onTabEarlyKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent) _endFocusSearchOnShow();
    return KeyEventResult.ignored;
  }

  /// Gives the window the width this tab needs: wide while its plugin shows a
  /// preview pane, otherwise the saved launcher width. Tabs share one window,
  /// so the shown tab reapplies its width whenever it comes forward.
  Future<void> _syncPluginWindowWidth() async {
    if (widget.tab == null || _isParked) return;
    _pluginWidthCollapseTimer?.cancel();
    _pluginWidthCollapseTimer = null;
    final bool wide = _activePlugin != null && !_pluginWindowUserResized && (_pluginFrame?.wantsWideWindow ?? false);
    _pluginWindowWidened = wide;
    final double target = wide ? _pluginPreviewWidth : Boxes.launcherSizeWidth;
    final Size size = await WindowManager.instance.getSize();
    // A plugin frame that arrived meanwhile has set the width it needs.
    if (!mounted || _isParked || _pluginWindowWidened != wide || (size.width - target).abs() < 1) return;
    await _setPluginWindowWidth(target, finalize: true);
  }

  /// Ctrl+T, Ctrl+1…9 and Ctrl+Tab. Checked before workspace and plugin keys
  /// so tabs switch the same way everywhere. Ctrl+digit only claims digits
  /// that name an open tab; the rest keep their workspace meaning.
  KeyEventResult _handleTabShortcut(KeyEvent event) {
    if (widget.tab == null || (event is! KeyDownEvent && event is! KeyRepeatEvent)) return KeyEventResult.ignored;
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    if (!keyboard.isControlPressed || keyboard.isAltPressed || keyboard.isMetaPressed) return KeyEventResult.ignored;
    final LogicalKeyboardKey key = event.logicalKey;
    final bool down = event is KeyDownEvent;

    // Ctrl+Shift+T stays the theme picker.
    if (key == LogicalKeyboardKey.keyT && !keyboard.isShiftPressed) {
      if (down) _openLauncherTab();
      return KeyEventResult.handled;
    }
    final int tabCount = _session.tabs.length;
    if (key == LogicalKeyboardKey.tab) {
      if (tabCount < 2) return KeyEventResult.ignored;
      _session.cycle(keyboard.isShiftPressed ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (keyboard.isShiftPressed || tabCount < 2) return KeyEventResult.ignored;
    final int? index = _tabIndexForKey(key);
    if (index == null || index >= tabCount) return KeyEventResult.ignored;
    if (down) _session.activate(index);
    return KeyEventResult.handled;
  }

  static int? _tabIndexForKey(LogicalKeyboardKey key) => switch (key) {
        LogicalKeyboardKey.digit1 || LogicalKeyboardKey.numpad1 => 0,
        LogicalKeyboardKey.digit2 || LogicalKeyboardKey.numpad2 => 1,
        LogicalKeyboardKey.digit3 || LogicalKeyboardKey.numpad3 => 2,
        LogicalKeyboardKey.digit4 || LogicalKeyboardKey.numpad4 => 3,
        LogicalKeyboardKey.digit5 || LogicalKeyboardKey.numpad5 => 4,
        LogicalKeyboardKey.digit6 || LogicalKeyboardKey.numpad6 => 5,
        LogicalKeyboardKey.digit7 || LogicalKeyboardKey.numpad7 => 6,
        LogicalKeyboardKey.digit8 || LogicalKeyboardKey.numpad8 => 7,
        LogicalKeyboardKey.digit9 || LogicalKeyboardKey.numpad9 => 8,
        _ => null,
      };

  /// Ctrl+S (save session) and Ctrl+W (close tab) apply only when nothing
  /// more specific used the chord first: the CLI editor saves with Ctrl+S and
  /// a CLI run closes with Ctrl+W.
  KeyEventResult _handleSessionFallbackShortcut(KeyEvent event) {
    if (widget.tab == null || event is! KeyDownEvent) return KeyEventResult.ignored;
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    if (!keyboard.isControlPressed || keyboard.isShiftPressed || keyboard.isAltPressed || keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyS) {
      _toggleSavedSession();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyW) {
      _session.closeTab(widget.tab!);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Key events from controls inside the launcher (plugin forms, workspace
  /// fields) that neither the control nor the search field consumed.
  KeyEventResult _onLauncherTreeKeyEvent(FocusNode node, KeyEvent event) {
    final KeyEventResult tabResult = _handleTabShortcut(event);
    if (tabResult != KeyEventResult.ignored) return tabResult;
    return _handleSessionFallbackShortcut(event);
  }

  void _openLauncherTab() {
    if (!_session.canOpenTab) {
      _flashLauncherInfo('All ${LauncherSession.maxTabs} tabs are open', icon: Icons.tab_unselected_rounded);
      return;
    }
    _session.updateQuery(widget.tab!, _controller.text);
    _session.openTab();
  }

  void _toggleSavedSession() {
    if (!_session.canSave) {
      _flashLauncherInfo('Sessions are not saved in a separate window', icon: Icons.info_outline_rounded);
      return;
    }
    final bool saved = _session.toggleSaveSession();
    _flashLauncherInfo(
      saved ? 'Session saved' : 'Session not saved',
      icon: saved ? Icons.bookmark_added_rounded : Icons.bookmark_remove_rounded,
    );
  }

  /// Input from outside the launcher (typing in the QuickMenu, a hotkey
  /// action) right after it reopens goes to a new tab, so the tab the user
  /// left keeps its state. An empty tab takes the input itself. Returns true
  /// when a new tab took it.
  bool _openHandoffTab(String pending, String quickAction) {
    if (widget.tab == null || (pending.isEmpty && quickAction.isEmpty)) return false;
    // Take the flag whenever input arrives, so only the first chunk of a
    // hand-off can open a tab; the rest follows it into the same tab.
    final bool handoff = _session.takeHandoff();
    if (!handoff || _controller.text.trim().isEmpty || !_session.canOpenTab) return false;
    _session.updateQuery(widget.tab!, _controller.text);
    _session.openTab(query: pending, pendingQuickAction: quickAction);
    return true;
  }

  /// The search field changed because the user typed in it.
  void _onSearchFieldChanged(String query) {
    if (widget.tab != null) _session.clearHandoff();
    _onSearchChanged(query);
  }

  Widget? _buildLauncherTabStrip(Color accent, Color onSurface) {
    if (widget.tab == null || !_session.showsTabStrip) return null;
    return LauncherTabStrip(
      session: _session,
      accent: accent,
      onSurface: onSurface,
      onSelect: _session.activateTab,
      onClose: _session.closeTab,
      onNewTab: _openLauncherTab,
      onToggleSession: _toggleSavedSession,
    );
  }

  /// The search field's bookmark button, shown until the session is saved;
  /// after that the tab strip's Save button is the way to turn it off.
  Widget? _buildSaveSessionButton(Color accent, Color onSurface) {
    if (widget.tab == null || !_session.canSave || _session.saveSession) return null;
    return LauncherSaveSessionButton(accent: accent, onSurface: onSurface, onTap: _toggleSavedSession);
  }
}
