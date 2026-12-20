import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../../../models/classes/music_server.dart';
import '../../../models/classes/music_queue_history.dart';
import '../../../models/classes/music_server_manager.dart';
import '../../../models/db/music_library_db.dart';
import '../../../platform/file_picker_service.dart';
import '../../../services/music_local_indexer.dart';
import '../launcher_design.dart';

part 'launcher_music_browser.dart';
part 'launcher_music_playback.dart';
part 'launcher_music_queues.dart';

enum _MusicSection { library, artists, favorites, recent, playing, queue, sources }

typedef _MusicLocation = ({String title, MusicItem? item, String? playlistId});

/// A full launcher workspace sharing only the mini player's data and transport.
class LauncherMusicPlayer extends StatefulWidget {
  const LauncherMusicPlayer({
    super.key,
    required this.query,
    required this.onSearchRequested,
    required this.onClearSearch,
    required this.onExit,
  });

  final String query;
  final VoidCallback onSearchRequested;
  final VoidCallback onClearSearch;
  final VoidCallback onExit;

  @override
  State<LauncherMusicPlayer> createState() => LauncherMusicPlayerState();
}

class LauncherMusicPlayerState extends State<LauncherMusicPlayer> {
  final AudioPlayer _player = MusicServerManager.player;
  final FocusNode _trackFocus = FocusNode(debugLabel: 'Launcher music tracks');
  final ScrollController _tracksScroll = ScrollController();
  final TextEditingController _queueHistoryNameController = TextEditingController();
  final List<StreamSubscription<dynamic>> _subscriptions = <StreamSubscription<dynamic>>[];
  final List<_MusicLocation> _history = <_MusicLocation>[];
  final Map<String, bool> _favoriteOverrides = <String, bool>{};
  _MusicSection _section = _MusicSection.library;
  _MusicLocation _location = (title: 'Your library', item: null, playlistId: null);
  List<MusicItem> _items = <MusicItem>[];
  List<MusicPlaylist> _playlists = <MusicPlaylist>[];
  List<MusicRoot> _roots = <MusicRoot>[];
  Timer? _searchDebounce;
  int _loadVersion = 0;
  int _selected = 0;
  bool _ready = false;
  bool _loading = true;
  bool _connecting = false;
  bool _savedQueueAvailable = false;
  bool _queueHistoryVisible = false;
  bool _queueHistoryBusy = false;
  String? _queueHistoryRenameId;
  String? _message;

  Color get _ink => Theme.of(context).colorScheme.onSurface;
  Color get _accent => LauncherTheme.accentOf(context);
  Color get _line => _ink.withValues(alpha: 0.10);
  Color get _muted => _ink.withValues(alpha: 0.60);
  bool get _searching => widget.query.trim().isNotEmpty;
  bool get _showQueue => !_searching && _section == _MusicSection.queue;
  List<MusicItem> get _queue => _player.sequence
      .map((IndexedAudioSource source) => source.tag)
      .whereType<MusicItem>()
      .map(_withFavorite)
      .toList(growable: false);
  List<MusicItem> get _visibleItems => _showQueue ? _queue : _items;
  MusicItem? get _current {
    final Object? tag = _player.sequenceState.currentSource?.tag;
    return tag is MusicItem ? _withFavorite(tag) : null;
  }

  MusicItem _withFavorite(MusicItem item) =>
      _favoriteOverrides.containsKey(item.id) ? item.copyWith(starred: _favoriteOverrides[item.id]) : item;

  @override
  void initState() {
    super.initState();
    _subscriptions.add(_player.sequenceStateStream.listen((SequenceState state) => _rebuild()));
    _subscriptions.add(_player.playerStateStream.listen((PlayerState state) => _rebuild()));
    _subscriptions.add(_player.loopModeStream.listen((LoopMode mode) => _rebuild()));
    _subscriptions.add(_player.shuffleModeEnabledStream.listen((bool enabled) => _rebuild()));
    _subscriptions.add(_player.errorStream
        .listen((PlayerException error) => _showMessage('Playback failed. Try another track or source.')));
    MusicLocalIndexer.instance.isIndexingNotifier.addListener(_indexingChanged);
    unawaited(_initialize());
    unawaited(_loadQueueHistory());
  }

  @override
  void didUpdateWidget(covariant LauncherMusicPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query) {
      _searchDebounce?.cancel();
      ++_loadVersion;
      setState(() => _loading = true);
      _searchDebounce = Timer(const Duration(milliseconds: 180), () {
        if (_ready) unawaited(_load());
      });
    }
  }

  @override
  void dispose() {
    ++_loadVersion;
    _searchDebounce?.cancel();
    for (final StreamSubscription<dynamic> subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    MusicLocalIndexer.instance.isIndexingNotifier.removeListener(_indexingChanged);
    _tracksScroll.dispose();
    _trackFocus.dispose();
    _queueHistoryNameController.dispose();
    // The shared player intentionally keeps playing after this view closes.
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _indexingChanged() {
    if (!mounted) return;
    _rebuild();
    if (_ready && !MusicLocalIndexer.instance.isIndexing) unawaited(_refreshLibrary());
  }

  Future<void> _initialize() async {
    try {
      if (!MusicServerManager.wasInitiated) await MusicServerManager.init();
      if (!MusicServerManager.isConnected && MusicServerManager.configs.isEmpty) {
        await MusicServerManager.setLocalActive();
      }
      if (MusicServerManager.isConnected) {
        // Restore without starting playback or replacing an existing queue.
        await MusicServerManager.restoreSavedQueue();
      }
      final bool savedQueue = await MusicServerManager.hasSavedQueue;
      if (!mounted) return;
      _ready = true;
      _savedQueueAvailable = savedQueue;
      if (!MusicServerManager.isConnected) {
        _section = _MusicSection.sources;
        _message = MusicServerManager.lastConnectionError ?? 'Choose a music source to connect.';
      }
      await _refreshLibrary();
    } catch (error, stack) {
      debugPrint('Launcher music initialization: $error\n$stack');
      if (mounted)
        setState(() {
          _ready = true;
          _loading = false;
          _section = _MusicSection.sources;
          _message = 'Could not load music. Choose a source and try again.';
        });
    }
  }

  Future<void> _refreshLibrary() async {
    final String? sourceId = MusicServerManager.activeConfigId;
    try {
      final List<MusicRoot> roots = await MusicServerManager.getLocalRoots();
      final List<MusicPlaylist> playlists =
          MusicServerManager.isConnected ? await MusicServerManager.getPlaylists() : <MusicPlaylist>[];
      if (!mounted || sourceId != MusicServerManager.activeConfigId) return;
      setState(() {
        _roots = roots;
        _playlists = playlists;
      });
      await _load();
    } catch (error) {
      if (mounted)
        setState(() {
          _loading = false;
          _message = 'Could not refresh the music library.';
        });
    }
  }

  Future<void> _load() async {
    if (!_ready) return;
    final int version = ++_loadVersion;
    final String query = widget.query.trim();
    if (query.isEmpty &&
        (_section == _MusicSection.playing || _section == _MusicSection.queue || _section == _MusicSection.sources)) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (!MusicServerManager.isConnected) {
      if (mounted)
        setState(() {
          _loading = false;
          _items = <MusicItem>[];
        });
      return;
    }
    setState(() {
      _loading = true;
      _selected = 0;
    });
    try {
      final List<MusicItem> items;
      final MusicItem? locationItem = _location.item;
      if (query.isNotEmpty) {
        items = await MusicServerManager.search(query);
      } else if (_location.playlistId != null) {
        items = await MusicServerManager.getPlaylistSongs(_location.playlistId!);
      } else if (locationItem != null) {
        items = await switch (locationItem.type) {
          MusicItemType.artist => MusicServerManager.getAlbums(locationItem.id),
          MusicItemType.album => MusicServerManager.getSongs(locationItem.id),
          _ => MusicServerManager.getMusicDirectory(locationItem.id),
        };
      } else {
        List<MusicItem> rootItems = await switch (_section) {
          _MusicSection.artists => MusicServerManager.getArtists(),
          _MusicSection.favorites => MusicServerManager.getStarredSongs(),
          _MusicSection.recent => MusicServerManager.getAlbumListSongs('recent'),
          _ => MusicServerManager.getIndexedFolders(),
        };
        // A library with a single folder has nothing to choose from: open it directly.
        // It is not pushed to the history, so Back leaves the library instead of re-opening it.
        if (_section == _MusicSection.library && rootItems.length == 1 && rootItems.first.isFolder) {
          final MusicItem onlyFolder = rootItems.first;
          rootItems = await MusicServerManager.getMusicDirectory(onlyFolder.id);
          if (!mounted || version != _loadVersion) return;
          _location = (title: onlyFolder.title, item: onlyFolder, playlistId: null);
        }
        items = rootItems;
      }
      if (!mounted || version != _loadVersion) return;
      setState(() {
        _items = items;
        _loading = false;
      });
      if (_tracksScroll.hasClients) _tracksScroll.jumpTo(0);
    } catch (error, stack) {
      debugPrint('Launcher music library: $error\n$stack');
      if (!mounted || version != _loadVersion) return;
      setState(() {
        _loading = false;
        _items = <MusicItem>[];
        _message = 'Could not load this music. Try refreshing.';
      });
    }
  }

  void _navigate(_MusicSection section, {MusicPlaylist? playlist}) {
    _history.clear();
    setState(() {
      _section = section;
      _selected = 0;
      _message = null;
      _location = (title: playlist?.name ?? _sectionLabel(section), item: null, playlistId: playlist?.id);
    });
    if (_searching) {
      widget.onClearSearch();
    } else {
      unawaited(_load());
    }
  }

  String _sectionLabel(_MusicSection section) => switch (section) {
        _MusicSection.library => 'Your library',
        _MusicSection.artists => 'Artists & albums',
        _MusicSection.favorites => 'Favorites',
        _MusicSection.recent => 'Recently played',
        _MusicSection.playing => 'Now playing',
        _MusicSection.queue => 'Play queue',
        _MusicSection.sources => 'Music sources',
      };

  void navigateBack() => _back();

  void _back() {
    if (_showQueue && _queueHistoryVisible) {
      setState(() {
        _queueHistoryVisible = false;
        _queueHistoryRenameId = null;
      });
      return;
    }
    if (_searching) {
      widget.onClearSearch();
      return;
    }
    if (_history.isEmpty) {
      widget.onExit();
      return;
    }
    setState(() => _location = _history.removeLast());
    unawaited(_load());
  }

  Future<void> _activate(MusicItem item, int index) async {
    if (item.type != MusicItemType.song || item.isFolder) {
      setState(() {
        if (_section == _MusicSection.queue || _section == _MusicSection.playing || _section == _MusicSection.sources) {
          _section = _MusicSection.library;
          _location = (title: 'Your library', item: null, playlistId: null);
        }
        _history.add(_location);
        _location = (title: item.title, item: item, playlistId: null);
      });
      if (_searching) {
        widget.onClearSearch();
      } else {
        await _load();
      }
    } else if (_showQueue) {
      await _player.seek(Duration.zero, index: index);
      unawaited(_perform(_player.play));
    } else {
      final List<MusicItem> songs = _visibleItems.where(_isSong).toList();
      final int songIndex =
          songs.indexWhere((MusicItem song) => song.id == item.id && song.localPath == item.localPath);
      await _playBrowserQueue(songs, initialIndex: songIndex < 0 ? 0 : songIndex);
    }
  }

  bool _isSong(MusicItem item) => item.type == MusicItemType.song && !item.isFolder;

  bool get _fromPlaylist => !_searching && _location.playlistId != null;

  Future<void> _playBrowserQueue(List<MusicItem> songs, {int initialIndex = 0}) =>
      MusicServerManager.playQueue(songs, initialIndex: initialIndex, fromPlaylist: _fromPlaylist);

  Future<void> _playBrowserContents({bool shuffle = false}) async {
    if (_loading || _connecting || !_ready || !MusicServerManager.isConnected) return;
    final List<MusicItem> items = List<MusicItem>.of(_visibleItems);
    if (items.isEmpty) return;
    final bool fromPlaylist = _fromPlaylist;
    final String? sourceId = MusicServerManager.activeConfigId;
    final int version = ++_loadVersion;
    final List<MusicItem> songs = <MusicItem>[];
    final Set<String> seenSongs = <String>{};
    final Set<String> seenCollections = <String>{};
    bool isCurrent() => mounted && version == _loadVersion && sourceId == MusicServerManager.activeConfigId;

    Future<void> collect(MusicItem item) async {
      if (!isCurrent()) return;
      if (_isSong(item)) {
        if (seenSongs.add(item.id)) songs.add(item);
        return;
      }
      if (!seenCollections.add('${item.type.name}:${item.id}')) return;
      final List<MusicItem> children = await switch (item.type) {
        MusicItemType.artist => MusicServerManager.getAlbums(item.id),
        MusicItemType.album => MusicServerManager.getSongs(item.id),
        _ => MusicServerManager.isLocalActive
            ? MusicServerManager.getMusicDirectorySongsRecursive(item.id)
            : MusicServerManager.getMusicDirectory(item.id),
      };
      if (!isCurrent()) return;
      for (final MusicItem child in children) {
        await collect(child);
      }
    }

    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      for (final MusicItem item in items) {
        await collect(item);
        if (!isCurrent()) return;
      }
      if (songs.isEmpty) {
        _showMessage('No playable tracks were found in this collection.');
        return;
      }
      if (shuffle) songs.shuffle();
      await MusicServerManager.setShuffleEnabled(shuffle);
      if (!isCurrent()) return;
      // Queue playback can stay pending until it stops; loading covers only collection.
      setState(() => _loading = false);
      await MusicServerManager.playQueue(songs, fromPlaylist: fromPlaylist);
    } finally {
      if (isCurrent()) setState(() => _loading = false);
    }
  }

  Future<void> _goToNowPlayingItem(MusicItem track, MusicItemType type) async {
    if (_loading || _connecting || !_ready || !MusicServerManager.isConnected) return;
    final int version = ++_loadVersion;
    final String? sourceId = MusicServerManager.activeConfigId;
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      final String artist = track.artist?.trim() ?? '';
      MusicItem? target;
      if (type == MusicItemType.folder) {
        final String path = track.localPath?.trim() ?? '';
        if (!MusicServerManager.isLocalActive || path.isEmpty) {
          _showMessage('Folder navigation is available for local tracks.');
          return;
        }
        final String parent = track.parentPath?.trim() ?? '';
        final String folderPath = parent.isEmpty ? File(path).parent.path : parent;
        final List<String> segments = Directory(folderPath)
            .uri
            .pathSegments
            .where((String segment) => segment.isNotEmpty)
            .toList(growable: false);
        target = MusicItem(
            id: folderPath,
            title: segments.isEmpty ? folderPath : segments.last,
            localPath: folderPath,
            isFolder: true,
            type: MusicItemType.folder);
      } else {
        final List<MusicItem> artists = await MusicServerManager.getArtists();
        if (!mounted || version != _loadVersion || sourceId != MusicServerManager.activeConfigId) return;
        MusicItem? matchedArtist;
        for (final MusicItem candidate in artists) {
          if (_sameMusicLabel(candidate.title, artist)) {
            matchedArtist = candidate;
            break;
          }
        }
        if (type == MusicItemType.artist) {
          target = matchedArtist;
        } else {
          final String album = track.album?.trim() ?? '';
          if (matchedArtist != null) {
            final List<MusicItem> albums = await MusicServerManager.getAlbums(matchedArtist.id);
            if (!mounted || version != _loadVersion || sourceId != MusicServerManager.activeConfigId) return;
            for (final MusicItem candidate in albums) {
              if (_sameMusicLabel(candidate.title, album)) {
                target = candidate;
                break;
              }
            }
          }
          if (target == null && album.isNotEmpty) {
            final List<MusicItem> results = await MusicServerManager.search(album);
            if (!mounted || version != _loadVersion || sourceId != MusicServerManager.activeConfigId) return;
            final List<MusicItem> albums = results
                .where((MusicItem candidate) =>
                    candidate.type == MusicItemType.album && _sameMusicLabel(candidate.title, album))
                .toList();
            for (final MusicItem candidate in albums) {
              if (_sameMusicLabel(candidate.artist ?? '', artist)) {
                target = candidate;
                break;
              }
            }
            if (target == null && albums.length == 1) target = albums.single;
          }
        }
      }
      if (!mounted || version != _loadVersion || sourceId != MusicServerManager.activeConfigId) return;
      if (target == null) {
        _showMessage('Could not find this ${type.name} in the music library.');
        return;
      }
      final MusicItem destination = target;
      final _MusicSection section = type == MusicItemType.folder ? _MusicSection.library : _MusicSection.artists;
      setState(() {
        _section = section;
        _history
          ..clear()
          ..add((title: _sectionLabel(section), item: null, playlistId: null));
        _location = (title: destination.title, item: destination, playlistId: null);
        _selected = 0;
      });
      await _load();
    } catch (error, stack) {
      debugPrint('Launcher music navigation: $error\n$stack');
      if (mounted && version == _loadVersion) _showMessage('Could not open this ${type.name}.');
    } finally {
      if (mounted && version == _loadVersion) setState(() => _loading = false);
    }
  }

  bool _sameMusicLabel(String left, String right) => left.trim().toLowerCase() == right.trim().toLowerCase();

  void submit() {
    final List<MusicItem> items = _visibleItems;
    if (_loading || !_ready || _connecting) return;
    if (!_searching && _section == _MusicSection.sources) return;
    if (_showQueue && _queueHistoryVisible) return;
    if (items.isEmpty || (!_searching && _section == _MusicSection.playing)) {
      unawaited(_perform(_togglePlayback));
      return;
    }
    final int index = _selected.clamp(0, items.length - 1);
    unawaited(_perform(() => _activate(items[index], index)));
  }

  KeyEventResult handleSearchKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.browserBack || event.logicalKey == LogicalKeyboardKey.goBack) {
      if (event is KeyDownEvent) _back();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) widget.onExit();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown || event.logicalKey == LogicalKeyboardKey.arrowUp) {
      if (event is KeyDownEvent && _trackFocus.context != null) _trackFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) submit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleWorkspaceKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.browserBack || event.logicalKey == LogicalKeyboardKey.goBack) {
      if (event is KeyDownEvent) _back();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape && _queueHistoryRenameId != null) {
      if (event is KeyDownEvent) setState(() => _queueHistoryRenameId = null);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape ||
        (event.logicalKey == LogicalKeyboardKey.keyF && HardwareKeyboard.instance.isControlPressed)) {
      if (event is KeyDownEvent) widget.onSearchRequested();
      return KeyEventResult.handled;
    }
    if (!_trackFocus.hasPrimaryFocus) return KeyEventResult.ignored;
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) submit();
    } else if (key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) unawaited(_perform(_togglePlayback));
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.home ||
        key == LogicalKeyboardKey.end) {
      final int length = _visibleItems.length;
      if (length == 0) return KeyEventResult.handled;
      if (key == LogicalKeyboardKey.arrowUp && _selected == 0) {
        widget.onSearchRequested();
      } else {
        setState(() => _selected = switch (key) {
              LogicalKeyboardKey.home => 0,
              LogicalKeyboardKey.end => length - 1,
              LogicalKeyboardKey.arrowUp => (_selected - 1).clamp(0, length - 1),
              _ => (_selected + 1).clamp(0, length - 1),
            });
        if (_tracksScroll.hasClients) {
          final double top = _selected * 56.0;
          final ScrollPosition position = _tracksScroll.position;
          if (top < position.pixels || top + 56 > position.pixels + position.viewportDimension) {
            _tracksScroll.jumpTo((top < position.pixels ? top : top + 56 - position.viewportDimension)
                .clamp(0.0, position.maxScrollExtent));
          }
        }
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _togglePlayback() async {
    if (_current == null) return;
    if (_player.playing) {
      await _player.pause();
    } else {
      if (_player.processingState == ProcessingState.completed) await _player.seek(Duration.zero);
      await _player.play();
    }
  }

  Future<void> _perform(Future<void> Function() action) async {
    try {
      await action();
    } catch (error, stack) {
      debugPrint('Launcher music action: $error\n$stack');
      _showMessage('That action failed. Check your music source and try again.');
    }
  }

  void _showMessage(String message) {
    if (mounted) setState(() => _message = message);
  }

  Future<void> _connect(MusicServerConfig? config, {bool saveNew = false}) async {
    if (_connecting || !_ready) return;
    setState(() {
      _connecting = true;
      _message = null;
    });
    ++_loadVersion;
    try {
      await MusicServerManager.resetPlayback();
      if (saveNew && config != null && !await MusicServerManager.addServer(config)) {
        throw StateError('Could not save this music server.');
      }
      final bool success =
          config == null ? await MusicServerManager.setLocalActive() : await MusicServerManager.setActiveServer(config);
      if (!mounted) return;
      if (success) {
        _favoriteOverrides.clear();
        _history.clear();
        setState(() {
          _section = _MusicSection.library;
          _location = (title: 'Your library', item: null, playlistId: null);
        });
        await _refreshLibrary();
      } else {
        _showMessage(MusicServerManager.lastConnectionError ?? 'Could not connect to this music source.');
      }
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _addFolder() async {
    if (!FilePickerService.instance.isAvailable) {
      _showMessage(FilePickerService.instance.unavailableReason);
      return;
    }
    final Directory? directory = await (DirectoryPicker()..title = 'Add a music folder').getDirectoryAsync();
    if (directory == null || !mounted) return;
    await MusicServerManager.addLocalRoot(directory.path);
    _rebuild();
    await MusicServerManager.reindexLocalFolder(directory.path);
    if (mounted) await _refreshLibrary();
  }

  Future<void> _toggleFavorite(MusicItem item) async {
    final bool starred = !item.starred;
    if (!await MusicServerManager.setSongStarred(songId: item.id, starred: starred)) {
      _showMessage('Could not update this favorite.');
      return;
    }
    if (!mounted) return;
    setState(() {
      _favoriteOverrides[item.id] = starred;
      _items = _items.map(_withFavorite).toList();
    });
    if (_section == _MusicSection.favorites && !_searching) await _load();
  }

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: _handleWorkspaceKey,
          child: LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
            final bool compact = constraints.maxWidth < 640;
            return Column(children: <Widget>[
              Expanded(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                _buildSidebar(compact),
                Expanded(
                    child: Column(children: <Widget>[
                  if (_message != null) _buildMessage(),
                  Expanded(child: _buildContent()),
                ])),
                if (constraints.maxWidth >= 1000 && _section != _MusicSection.playing && _current != null)
                  SizedBox(width: 220, child: _buildListeningPane()),
              ])),
              _buildTransport(compact),
            ]);
          }),
        ),
      );
}
