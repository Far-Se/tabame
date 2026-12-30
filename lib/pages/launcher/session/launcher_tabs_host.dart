import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../../models/globals.dart';
import '../../../models/settings.dart';
import '../../launcher.dart';
import 'launcher_session.dart';

/// Hosts one [Launcher] per tab of [LauncherSession].
///
/// Only the active tab is shown; the others stay mounted offstage with their
/// tickers muted and focus excluded, so each tab keeps its plugin, workspace,
/// results and scroll position. With [visible] false the whole host is parked
/// the same way – the QuickMenu does this while a saved session should
/// survive the launcher page closing.
class LauncherTabsHost extends StatefulWidget {
  const LauncherTabsHost({super.key, required this.visible});

  final bool visible;

  @override
  State<LauncherTabsHost> createState() => _LauncherTabsHostState();
}

class _LauncherTabsHostState extends State<LauncherTabsHost> {
  final LauncherSession _session = LauncherSession.instance;

  /// Reused widget per tab. An identical widget is not rebuilt, so a title
  /// change (each keystroke) doesn't rebuild every hidden tab; the shown tab
  /// redraws its strip itself.
  final Map<int, Launcher> _launchers = <int, Launcher>{};

  @override
  void initState() {
    super.initState();
    _session.attachHost(initialQuery: user.launcherSearchText, canSave: !Globals.isStandaloneLauncher);
    _session.addListener(_onSessionChanged);
  }

  @override
  void didUpdateWidget(LauncherTabsHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Whatever arrives next comes from outside the launcher.
    if (oldWidget.visible && !widget.visible) _session.markHandoffPending();
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    _session.detachHost();
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    // Tab changes can be triggered from a child's build-time callback.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return;
    }
    setState(() {});
  }

  Launcher _launcherFor(LauncherTab tab, bool foreground) {
    final Launcher? cached = _launchers[tab.id];
    if (cached != null && identical(cached.tab, tab) && cached.isForeground == foreground) return cached;
    return _launchers[tab.id] = Launcher(key: tab.key, tab: tab, isForeground: foreground);
  }

  @override
  Widget build(BuildContext context) {
    final LauncherTab? active = _session.activeTab;
    final List<LauncherTab> tabs = _session.tabs;
    _launchers.removeWhere((int id, _) => !tabs.any((LauncherTab tab) => tab.id == id && tab.built));
    return Stack(
      children: <Widget>[
        for (final LauncherTab tab in tabs)
          if (tab.built)
            _LauncherTabSlot(
              key: ValueKey<int>(tab.id),
              shown: widget.visible && identical(tab, active),
              child: _launcherFor(tab, widget.visible && identical(tab, active)),
            ),
      ],
    );
  }
}

class _LauncherTabSlot extends StatelessWidget {
  const _LauncherTabSlot({super.key, required this.shown, required this.child});

  final bool shown;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Offstage still lays the tab out (sized to nothing) but skips painting
    // and hit testing. Every wrapper is always present so toggling a tab never
    // changes the tree shape and never rebuilds its state.
    return Offstage(
      offstage: !shown,
      child: TickerMode(
        enabled: shown,
        child: ExcludeFocus(excluding: !shown, child: child),
      ),
    );
  }
}
