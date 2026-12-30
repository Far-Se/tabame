import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../../../models/classes/boxes.dart';

/// Where [LauncherSession] keeps its preference and saved tabs. Tests swap in
/// an in-memory implementation; the app uses the shared preference store.
abstract class LauncherSessionStorage {
  bool? readSaveSession();
  Future<void> writeSaveSession(bool value);
  String? readTabs();

  /// Writes the serialized tabs, or removes them when [json] is null.
  Future<void> writeTabs(String? json);
}

class _PreferenceLauncherSessionStorage implements LauncherSessionStorage {
  static const String _saveSessionKey = 'launcherSaveSession';
  static const String _tabsKey = 'launcherSessionTabs';

  @override
  bool? readSaveSession() => Boxes.pref.getBool(_saveSessionKey);

  @override
  Future<void> writeSaveSession(bool value) => Boxes.pref.setBool(_saveSessionKey, value);

  @override
  String? readTabs() => Boxes.pref.getString(_tabsKey);

  @override
  Future<void> writeTabs(String? json) =>
      json == null ? Boxes.pref.remove(_tabsKey) : Boxes.pref.setString(_tabsKey, json);
}

/// One launcher page. Each tab is backed by its own `Launcher` widget, so a
/// tab keeps its plugin process, workspace state, results and selection while
/// another tab is shown.
class LauncherTab {
  LauncherTab._(this.id, this.query, {String pendingQuickAction = ''}) : _pendingQuickAction = pendingQuickAction;

  final int id;

  /// Identifies this tab's `Launcher` state across rebuilds and re-parenting.
  final GlobalKey key = GlobalKey(debugLabel: 'Launcher tab');

  /// The tab's current search text. It names the tab and is what gets saved.
  String query;

  /// Whether this tab's launcher has been built by the current host. Restored
  /// tabs stay unbuilt until first shown, so reopening a session doesn't start
  /// every tab's search or plugin at once.
  bool built = false;

  /// Whether the tab's launcher was first built while the launcher was
  /// already on screen: a new tab, the tab replacing the last one closed, or
  /// a restored tab shown for the first time. Such a tab takes over a window
  /// sized for the tab before it, so it applies its own width. A tab built
  /// with the host gets its window sized by the QuickMenu as it opens.
  bool builtWhileShown = false;

  String _pendingQuickAction;
  bool _closing = false;

  /// True while the tab's launcher is being disposed because the tab closed.
  bool get isClosing => _closing;

  String get title => LauncherSession.titleFor(query);

  /// A quick action handed to this tab when it was opened for a hand-off.
  String takePendingQuickAction() {
    final String action = _pendingQuickAction;
    _pendingQuickAction = '';
    return action;
  }
}

/// The launcher's tabs and the "save session" toggle (Ctrl+S).
///
/// While the session is saved the launcher's widget tree outlives the
/// launcher page: hiding it, or switching to the QuickMenu, parks every tab
/// instead of disposing it, so reopening the launcher resumes exactly where
/// it was left. The tab queries are also written to preferences, so tabs come
/// back (as searches) after Tabame restarts.
class LauncherSession extends ChangeNotifier {
  LauncherSession({LauncherSessionStorage? storage, this.persistDelay = const Duration(milliseconds: 500)})
      : _storage = storage;

  static final LauncherSession instance = LauncherSession();

  /// Ctrl+1 … Ctrl+9 reach every tab.
  static const int maxTabs = 9;

  static const String emptyTitle = 'New tab';

  final Duration persistDelay;
  LauncherSessionStorage? _storage;
  LauncherSessionStorage get _store => _storage ??= _PreferenceLauncherSessionStorage();

  final List<LauncherTab> _tabs = <LauncherTab>[];
  int _activeIndex = 0;
  int _nextId = 1;
  int _hosts = 0;
  bool _canSave = true;
  bool? _saveSession;
  bool _handoffPending = false;
  Timer? _persistTimer;

  bool get saveSession => _saveSession ??= _store.readSaveSession() ?? false;

  /// False in a standalone launcher window, which closes instead of hiding.
  bool get canSave => _canSave;

  bool get isSaving => _canSave && saveSession;

  List<LauncherTab> get tabs => List<LauncherTab>.unmodifiable(_tabs);
  int get activeIndex => _activeIndex;
  LauncherTab? get activeTab => _tabs.isEmpty ? null : _tabs[_activeIndex];
  bool isActive(LauncherTab tab) => identical(activeTab, tab);
  bool get canOpenTab => _tabs.length < maxTabs;
  bool get isHostAttached => _hosts > 0;

  /// Whether the launcher's widget tree must stay mounted (parked) while
  /// another page is shown.
  bool get keepsLauncherAlive => isHostAttached && isSaving;

  /// The strip appears once there is something to switch between, or to show
  /// that the session is being saved.
  bool get showsTabStrip => _tabs.length > 1 || isSaving;

  /// A host is about to build the tabs. Restores saved tabs when the session
  /// is saved and none are in memory, otherwise starts one tab.
  void attachHost({String initialQuery = '', bool canSave = true}) {
    _hosts++;
    _canSave = canSave;
    _handoffPending = true;
    if (_tabs.isEmpty && isSaving) _restore();
    if (_tabs.isEmpty) {
      _tabs.add(_createTab(initialQuery));
      _activeIndex = 0;
    }
    // A previous host's launchers are gone; tabs rebuild from their queries
    // as they are shown.
    for (final LauncherTab tab in _tabs) {
      tab.built = false;
      tab.builtWhileShown = false;
    }
    _tabs[_activeIndex].built = true;
  }

  /// Builds [tab] for a launcher that is already on screen; see
  /// [LauncherTab.builtWhileShown].
  void _buildWhileShown(LauncherTab tab) {
    if (tab.built) return;
    tab.built = true;
    tab.builtWhileShown = true;
  }

  void detachHost() {
    if (_hosts > 0) _hosts--;
    if (_hosts > 0) return;
    if (isSaving) {
      _flushPersist();
    } else {
      // Unsaved tabs live only as long as the launcher is open.
      _persistTimer?.cancel();
      _persistTimer = null;
      _tabs.clear();
      _activeIndex = 0;
    }
  }

  /// Opens a tab after the last one and shows it. Returns null at [maxTabs].
  LauncherTab? openTab({String query = '', String pendingQuickAction = ''}) {
    if (!canOpenTab) return null;
    final LauncherTab tab = _createTab(query, pendingQuickAction: pendingQuickAction);
    _buildWhileShown(tab);
    _tabs.add(tab);
    _activeIndex = _tabs.length - 1;
    _handoffPending = false;
    _changed();
    return tab;
  }

  /// Closes [tab] and shows its right-hand neighbour (or the new last tab).
  /// Closing the only tab replaces it with a fresh one.
  void closeTab(LauncherTab tab) {
    final int index = _tabs.indexOf(tab);
    if (index < 0) return;
    tab._closing = true;
    _tabs.removeAt(index);
    if (_tabs.isEmpty) {
      _tabs.add(_createTab(''));
      _activeIndex = 0;
    } else if (index < _activeIndex) {
      _activeIndex--;
    } else if (index == _activeIndex) {
      _activeIndex = index.clamp(0, _tabs.length - 1);
    }
    _buildWhileShown(_tabs[_activeIndex]);
    _handoffPending = false;
    _changed();
  }

  void activate(int index) {
    if (index < 0 || index >= _tabs.length || index == _activeIndex) return;
    _activeIndex = index;
    _buildWhileShown(_tabs[index]);
    _handoffPending = false;
    _changed();
  }

  void activateTab(LauncherTab tab) => activate(_tabs.indexOf(tab));

  /// Ctrl+Tab / Ctrl+Shift+Tab, wrapping around.
  void cycle(int delta) {
    if (_tabs.length < 2) return;
    activate((_activeIndex + delta) % _tabs.length);
  }

  /// Records a tab's search text. Listeners hear about it only when the
  /// visible title changes.
  void updateQuery(LauncherTab tab, String query) {
    if (tab.query == query) return;
    final String previousTitle = tab.title;
    tab.query = query;
    if (!_tabs.contains(tab)) return;
    _schedulePersist();
    if (tab.title != previousTitle) notifyListeners();
  }

  /// Ctrl+S. Returns whether the session is now saved.
  bool toggleSaveSession() {
    final bool next = !saveSession;
    _saveSession = next;
    unawaited(_store.writeSaveSession(next));
    if (next) {
      _flushPersist();
    } else {
      _persistTimer?.cancel();
      _persistTimer = null;
      unawaited(_store.writeTabs(null));
    }
    notifyListeners();
    return next;
  }

  /// Input that reaches the launcher right after it reopens (typing in the
  /// QuickMenu, hotkey actions) comes from outside it. With a saved session
  /// that input opens a new tab instead of being mixed into the tab the user
  /// left. The flag clears once the user edits the query or changes tabs.
  void markHandoffPending() => _handoffPending = true;

  void clearHandoff() => _handoffPending = false;

  bool takeHandoff() {
    final bool pending = _handoffPending;
    _handoffPending = false;
    return pending;
  }

  /// A tab's label: its search text on one line, or [emptyTitle].
  static String titleFor(String query) {
    final String collapsed = query.trim().replaceAll(RegExp(r'\s+'), ' ');
    return collapsed.isEmpty ? emptyTitle : collapsed;
  }

  LauncherTab _createTab(String query, {String pendingQuickAction = ''}) =>
      LauncherTab._(_nextId++, query, pendingQuickAction: pendingQuickAction);

  void _changed() {
    _schedulePersist();
    notifyListeners();
  }

  void _schedulePersist() {
    if (!isSaving) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(persistDelay, _flushPersist);
  }

  void _flushPersist() {
    _persistTimer?.cancel();
    _persistTimer = null;
    if (!isSaving || _tabs.isEmpty) return;
    unawaited(_store.writeTabs(encodeTabs(_tabs.map((LauncherTab tab) => tab.query).toList(), _activeIndex)));
  }

  void _restore() {
    final ({List<String> queries, int active})? saved = decodeTabs(_store.readTabs());
    if (saved == null) return;
    for (final String query in saved.queries.take(maxTabs)) {
      _tabs.add(_createTab(query));
    }
    if (_tabs.isEmpty) return;
    _activeIndex = saved.active.clamp(0, _tabs.length - 1);
  }

  @visibleForTesting
  static String encodeTabs(List<String> queries, int active) =>
      jsonEncode(<String, Object>{'active': active, 'tabs': queries});

  @visibleForTesting
  static ({List<String> queries, int active})? decodeTabs(String? json) {
    if (json == null || json.isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(json);
      if (decoded is! Map<String, Object?>) return null;
      final Object? tabs = decoded['tabs'];
      if (tabs is! List<Object?>) return null;
      final List<String> queries = tabs.whereType<String>().toList();
      if (queries.isEmpty) return null;
      final Object? active = decoded['active'];
      return (queries: queries, active: active is int ? active : 0);
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _persistTimer?.cancel();
    super.dispose();
  }
}
