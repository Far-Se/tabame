// ignore_for_file: invalid_use_of_protected_member

part of 'launcher_music_player.dart';

enum _MusicTrackAction { next, enqueue, favorite, moveUp, moveDown, remove }

extension _LauncherMusicBrowser on LauncherMusicPlayerState {
  TextStyle _style(double size, {Color? color, FontWeight weight = FontWeight.w400}) =>
      launcherTextStyle((Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
          .copyWith(fontSize: size, color: color ?? _ink, fontWeight: weight, height: 1.3));

  Widget _buildSidebar(bool compact) => Container(
        width: compact ? 54 : 174,
        decoration:
            BoxDecoration(color: _ink.withValues(alpha: 0.025), border: Border(right: BorderSide(color: _line))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Padding(
              padding: EdgeInsets.fromLTRB(compact ? 16 : 18, 18, 12, 16),
              child: Row(children: <Widget>[
                Icon(Icons.graphic_eq_rounded, size: 22, color: _accent),
                if (!compact) ...<Widget>[
                  const SizedBox(width: 10),
                  Text('Music', style: _style(18, weight: FontWeight.w700)),
                ],
              ])),
          Expanded(
              child: ListView(padding: const EdgeInsets.symmetric(horizontal: 8), children: <Widget>[
            _navItem('Library', Icons.library_music_outlined, _MusicSection.library, compact),
            _navItem('Artists & albums', Icons.album_outlined, _MusicSection.artists, compact),
            _navItem('Favorites', Icons.favorite_border_rounded, _MusicSection.favorites, compact),
            _navItem('Recently played', Icons.history_rounded, _MusicSection.recent, compact),
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                child: Divider(height: 1, color: _line)),
            _navItem('Now playing', Icons.equalizer_rounded, _MusicSection.playing, compact),
            _navItem('Queue', Icons.queue_music_rounded, _MusicSection.queue, compact, count: _queue.length),
            if (_playlists.isNotEmpty) ...<Widget>[
              const SizedBox(height: 18),
              if (!compact)
                Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 0, 6),
                    child: Text('PLAYLISTS',
                        style: _style(10, color: _muted, weight: FontWeight.w600).copyWith(letterSpacing: 1.2))),
              for (final MusicPlaylist playlist in _playlists)
                _navItem(playlist.name, Icons.playlist_play_rounded, _MusicSection.library, compact,
                    playlist: playlist),
            ],
          ])),
          Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
              child: Column(children: <Widget>[
                _navItem('Sources', Icons.dns_outlined, _MusicSection.sources, compact),
                Semantics(
                    label: compact ? 'Back to launcher' : null,
                    child: InkWell(
                      onTap: widget.onExit,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                          child: Row(children: <Widget>[
                            Icon(Icons.arrow_back_rounded, size: 17, color: _muted),
                            if (!compact) ...<Widget>[
                              const SizedBox(width: 10),
                              Text('Launcher', style: _style(12, color: _muted)),
                            ],
                          ])),
                    )),
              ])),
        ]),
      );

  Widget _navItem(String label, IconData icon, _MusicSection section, bool compact,
      {int? count, MusicPlaylist? playlist}) {
    final bool selected = !_searching &&
        _section == section &&
        (playlist == null ? _location.playlistId == null : _location.playlistId == playlist.id);
    return Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Semantics(
          label: compact ? label : null,
          selected: selected,
          child: InkWell(
            onTap: () => _navigate(section, playlist: playlist),
            borderRadius: BorderRadius.circular(6),
            child: Container(
              constraints: const BoxConstraints(minHeight: 34),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                  color: selected ? _accent.withValues(alpha: 0.12) : null, borderRadius: BorderRadius.circular(6)),
              child: Row(children: <Widget>[
                Icon(icon, size: 17, color: selected ? _accent : _muted),
                if (!compact) ...<Widget>[
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _style(12,
                              color: selected ? _accent : _ink, weight: selected ? FontWeight.w600 : FontWeight.w400))),
                  if (count != null && count > 0) Text('$count', style: _style(10, color: _muted)),
                ],
              ]),
            ),
          ),
        ));
  }

  String get _sourceLabel {
    if (MusicServerManager.isLocalActive) return 'Local music';
    for (final MusicServerConfig config in MusicServerManager.configs) {
      if (config.id == MusicServerManager.activeConfigId) return config.name;
    }
    return 'No source connected';
  }

  Widget _buildContent() {
    if (!_searching && _section == _MusicSection.sources) return _buildSources();
    if (!_searching && _section == _MusicSection.playing) return _buildNowPlaying();
    if (_showQueue && _queueHistoryVisible) return _buildQueueHistory();
    return LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
      final List<MusicItem> items = _visibleItems;
      final bool canPlayContents = items.isNotEmpty && !_showQueue;
      final bool hasCollections = items.any((MusicItem item) => !_isSong(item));
      final bool compactActions = constraints.maxHeight < 240;
      final bool actionsDisabled = _loading || _connecting || !_ready;
      final bool wide = constraints.maxWidth >= 500;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 12, 12),
            child: Row(children: <Widget>[
              if (_history.isNotEmpty || _searching) _iconButton(Icons.arrow_back_rounded, 'Back', _back),
              Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Text(_searching ? 'Search music' : _location.title,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(20, weight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(
                    _searching
                        ? 'Results for “${widget.query.trim()}”'
                        : '${items.length} ${_showQueue ? 'tracks' : 'items'} · $_sourceLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _style(11, color: _muted)),
              ])),
              if (canPlayContents && compactActions) ...<Widget>[
                _iconButton(Icons.play_arrow_rounded, 'Play all',
                    actionsDisabled ? null : () => unawaited(_perform(_playBrowserContents))),
                _iconButton(Icons.shuffle_rounded, 'Shuffle all',
                    actionsDisabled ? null : () => unawaited(_perform(() => _playBrowserContents(shuffle: true)))),
              ],
              if (_showQueue)
                wide
                    ? _textButton(
                        'Saved & recent', Icons.history_rounded, () => setState(() => _queueHistoryVisible = true),
                        quiet: true)
                    : _iconButton(Icons.history_rounded, 'Saved & recent queues',
                        () => setState(() => _queueHistoryVisible = true)),
              _iconButton(Icons.search_rounded, 'Search music · Ctrl+F', widget.onSearchRequested),
              _iconButton(Icons.refresh_rounded, 'Refresh library',
                  _loading ? null : () => unawaited(_perform(_refreshLibrary))),
            ])),
        if (canPlayContents && !compactActions)
          Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
              child: Row(children: <Widget>[
                _textButton('Play all', Icons.play_arrow_rounded,
                    actionsDisabled ? null : () => unawaited(_perform(_playBrowserContents))),
                const SizedBox(width: 8),
                _textButton('Shuffle', Icons.shuffle_rounded,
                    actionsDisabled ? null : () => unawaited(_perform(() => _playBrowserContents(shuffle: true))),
                    quiet: true),
                const Spacer(),
                if (wide)
                  Text(
                      _loading
                          ? 'Loading tracks…'
                          : hasCollections
                              ? 'Includes all tracks inside'
                              : '${items.length} tracks',
                      style: _style(11, color: _muted)),
              ])),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 7),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _line))),
          child: Row(children: <Widget>[
            SizedBox(width: 26, child: Text('#', style: _style(10, color: _muted))),
            Expanded(flex: 5, child: Text('TITLE', style: _style(10, color: _muted).copyWith(letterSpacing: 0.8))),
            if (wide)
              Expanded(flex: 3, child: Text('ALBUM', style: _style(10, color: _muted).copyWith(letterSpacing: 0.8))),
            Icon(Icons.schedule_rounded, size: 12, color: _muted),
            const SizedBox(width: 42),
          ]),
        ),
        Expanded(
            child: Focus(
          focusNode: _trackFocus,
          onFocusChange: (bool focused) => _rebuild(),
          child: _loading
              ? Center(
                  child:
                      SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: _accent)))
              : items.isEmpty
                  ? _buildEmptyList()
                  : ListView.builder(
                      controller: _tracksScroll,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      itemExtent: 56,
                      itemCount: items.length,
                      itemBuilder: (BuildContext context, int index) => _buildTrackRow(items[index], index, wide),
                    ),
        )),
        if (_showQueue && items.isNotEmpty && constraints.maxHeight >= 200)
          Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 12, 8),
              child: Row(children: <Widget>[
                Icon(Icons.sync_rounded, size: 12, color: _muted),
                const SizedBox(width: 6),
                Expanded(child: Text('Queue is saved automatically', style: _style(10, color: _muted))),
              ])),
      ]);
    });
  }

  Widget _buildTrackRow(MusicItem item, int index, bool wide) {
    final bool song = _isSong(item);
    final bool current =
        _showQueue ? index == _player.currentIndex : item.id == _current?.id && item.localPath == _current?.localPath;
    final bool selected = _trackFocus.hasFocus && _selected == index;
    final String subtitle = song
        ? item.artist ?? 'Unknown artist'
        : switch (item.type) {
            MusicItemType.artist => 'Artist',
            MusicItemType.album => item.artist ?? 'Album',
            _ => 'Folder',
          };
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Semantics(
          selected: selected,
          child: InkWell(
            canRequestFocus: false,
            onTap: _connecting
                ? null
                : () {
                    setState(() => _selected = index);
                    _trackFocus.requestFocus();
                    unawaited(_perform(() => _activate(item, index)));
                  },
            borderRadius: BorderRadius.circular(6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                  color: current || selected ? _accent.withValues(alpha: current ? 0.08 : 0.05) : null,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: selected ? _accent.withValues(alpha: 0.5) : Colors.transparent)),
              child: Row(children: <Widget>[
                SizedBox(
                    width: 26,
                    child: current
                        ? Icon(_player.playing ? Icons.graphic_eq_rounded : Icons.pause_rounded,
                            size: 15, color: _accent)
                        : Text('${index + 1}', style: _style(10, color: _muted))),
                Expanded(
                    flex: 5,
                    child: Row(children: <Widget>[
                      _MusicArtwork(item: item, size: 32, accent: _accent),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                            Text(item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: _style(12, color: current ? _accent : _ink, weight: FontWeight.w600)),
                            const SizedBox(height: 2),
                            Text(subtitle,
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(10, color: _muted)),
                          ])),
                    ])),
                if (wide)
                  Expanded(
                      flex: 3,
                      child: Padding(
                          padding: const EdgeInsets.only(left: 12, right: 8),
                          child: Text(item.album ?? '',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(11, color: _muted)))),
                if (song) ...<Widget>[
                  Text(_musicTime(item.duration), style: _style(10, color: _muted)),
                  SizedBox(
                      width: 34,
                      child: PopupMenuButton<_MusicTrackAction>(
                        tooltip: 'Track actions',
                        padding: EdgeInsets.zero,
                        icon: Icon(Icons.more_horiz_rounded, size: 18, color: _muted),
                        onSelected: (_MusicTrackAction action) => unawaited(_perform(() async {
                          switch (action) {
                            case _MusicTrackAction.next:
                              await MusicServerManager.playNext(<MusicItem>[item], fromPlaylist: _fromPlaylist);
                            case _MusicTrackAction.enqueue:
                              await MusicServerManager.addToQueue(<MusicItem>[item], fromPlaylist: _fromPlaylist);
                            case _MusicTrackAction.favorite:
                              await _toggleFavorite(item);
                            case _MusicTrackAction.moveUp:
                              await MusicServerManager.moveQueueItem(index, index - 1);
                            case _MusicTrackAction.moveDown:
                              await MusicServerManager.moveQueueItem(index, index + 1);
                            case _MusicTrackAction.remove:
                              await MusicServerManager.removeFromQueueAt(index);
                          }
                          _rebuild();
                        })),
                        itemBuilder: (BuildContext context) => <PopupMenuEntry<_MusicTrackAction>>[
                          const PopupMenuItem<_MusicTrackAction>(
                              value: _MusicTrackAction.next, child: Text('Play next')),
                          const PopupMenuItem<_MusicTrackAction>(
                              value: _MusicTrackAction.enqueue, child: Text('Add to queue')),
                          PopupMenuItem<_MusicTrackAction>(
                              value: _MusicTrackAction.favorite,
                              child: Text(item.starred ? 'Remove favorite' : 'Add to favorites')),
                          if (_showQueue && index > 0)
                            const PopupMenuItem<_MusicTrackAction>(
                                value: _MusicTrackAction.moveUp, child: Text('Move up')),
                          if (_showQueue && index + 1 < _queue.length)
                            const PopupMenuItem<_MusicTrackAction>(
                                value: _MusicTrackAction.moveDown, child: Text('Move down')),
                          if (_showQueue)
                            const PopupMenuItem<_MusicTrackAction>(
                                value: _MusicTrackAction.remove, child: Text('Remove from queue')),
                        ],
                      )),
                ] else
                  SizedBox(width: 48, child: Icon(Icons.chevron_right_rounded, size: 18, color: _muted)),
              ]),
            ),
          ),
        ));
  }

  Widget _buildEmptyList() {
    final String title = _searching
        ? 'No music found'
        : _showQueue
            ? 'Your queue is clear'
            : _section == _MusicSection.favorites
                ? 'Keep your favorites here'
                : _section == _MusicSection.recent
                    ? 'Your listening starts here'
                    : 'Make room for music';
    final String help = _searching
        ? 'Try another title, artist, or album.'
        : _showQueue
            ? 'Play a track or use “Add to queue” in the library.'
            : _section == _MusicSection.favorites
                ? 'Use a track’s menu to add it to your favorites.'
                : _section == _MusicSection.recent
                    ? 'Tracks you listen to will appear here.'
                    : 'Add a local folder or connect a music server in Sources.';
    return _emptyState(Icons.library_music_outlined, title, help,
        action: !_searching && _section == _MusicSection.library
            ? _textButton('Music sources', Icons.dns_outlined, () => _navigate(_MusicSection.sources))
            : null);
  }

  Widget _emptyState(IconData icon, String title, String help, {Widget? action}) => Center(
        child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 34, color: _accent.withValues(alpha: 0.6)),
                const SizedBox(height: 14),
                Text(title, textAlign: TextAlign.center, style: _style(16, weight: FontWeight.w600)),
                const SizedBox(height: 6),
                ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 300),
                    child: Text(help, textAlign: TextAlign.center, style: _style(12, color: _muted))),
                if (action != null) ...<Widget>[const SizedBox(height: 16), action],
              ],
            )),
      );

  Widget _buildSources() => ListView(padding: const EdgeInsets.all(20), children: <Widget>[
        Text('Music sources', style: _style(20, weight: FontWeight.w600)),
        if (!_ready || _connecting)
          Padding(padding: const EdgeInsets.only(top: 8), child: LinearProgressIndicator(minHeight: 2, color: _accent)),
        const SizedBox(height: 4),
        Text('Your folders and connected music servers.', style: _style(12, color: _muted)),
        const SizedBox(height: 24),
        _sourceRow(
            'Local music',
            '${_roots.length} watched folders',
            Icons.folder_outlined,
            MusicServerManager.isLocalActive && MusicServerManager.isConnected,
            () => unawaited(_perform(() => _connect(null)))),
        for (final MusicRoot root in _roots)
          Padding(
              padding: const EdgeInsets.fromLTRB(34, 6, 0, 6),
              child: Text(root.path, maxLines: 2, overflow: TextOverflow.ellipsis, style: _style(11, color: _muted))),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          _textButton(
              'Add folder',
              Icons.create_new_folder_outlined,
              !_ready || _connecting || MusicLocalIndexer.instance.isIndexing
                  ? null
                  : () => unawaited(_perform(_addFolder))),
          if (_roots.isNotEmpty)
            _textButton(
                'Rescan',
                Icons.refresh_rounded,
                !_ready || _connecting || MusicLocalIndexer.instance.isIndexing
                    ? null
                    : () => unawaited(_perform(() async {
                          await MusicServerManager.reindexLocalAll();
                          if (mounted) await _refreshLibrary();
                        })),
                quiet: true),
        ]),
        ValueListenableBuilder<int>(
            valueListenable: MusicLocalIndexer.instance.indexedCount,
            builder: (BuildContext context, int count, Widget? child) => MusicLocalIndexer.instance.isIndexing
                ? Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text('Indexing · $count tracks', style: _style(11, color: _accent)))
                : const SizedBox.shrink()),
        const SizedBox(height: 24),
        Divider(height: 1, color: _line),
        const SizedBox(height: 20),
        Text('MUSIC SERVERS', style: _style(10, color: _muted, weight: FontWeight.w600).copyWith(letterSpacing: 1.1)),
        const SizedBox(height: 12),
        if (MusicServerManager.configs.isEmpty)
          Text('No saved servers. Add a Subsonic-compatible server below.', style: _style(12, color: _muted)),
        for (final MusicServerConfig config in MusicServerManager.configs)
          _sourceRow(
              config.name,
              config.url,
              Icons.dns_outlined,
              MusicServerManager.isConnected && MusicServerManager.activeConfigId == config.id,
              () => unawaited(_perform(() => _connect(config)))),
        const SizedBox(height: 14),
        _MusicServerForm(
            enabled: _ready && !_connecting, onSave: (MusicServerConfig config) => _connect(config, saveNew: true)),
      ]);

  Widget _sourceRow(String title, String subtitle, IconData icon, bool active, VoidCallback onConnect) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: <Widget>[
          Icon(icon, size: 20, color: active ? _accent : _muted),
          const SizedBox(width: 12),
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(13, weight: FontWeight.w600)),
            Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(11, color: _muted)),
          ])),
          const SizedBox(width: 8),
          active
              ? Text('Connected', style: _style(10, color: _accent))
              : _textButton(_connecting ? 'Connecting…' : 'Connect', Icons.link_rounded,
                  _connecting || !_ready ? null : onConnect,
                  quiet: true),
        ]),
      );

  Widget _buildMessage() => Container(
        color: _accent.withValues(alpha: 0.06),
        padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
        child: Row(children: <Widget>[
          Icon(Icons.info_outline_rounded, size: 15, color: _accent),
          const SizedBox(width: 8),
          Expanded(child: Text(_message!, maxLines: 3, overflow: TextOverflow.ellipsis, style: _style(11))),
          _iconButton(Icons.close_rounded, 'Dismiss', () => setState(() => _message = null)),
        ]),
      );

  Widget _iconButton(IconData icon, String tooltip, VoidCallback? onPressed, {bool active = false}) => IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        color: active ? _accent : _muted,
        disabledColor: _ink.withValues(alpha: 0.2),
        padding: const EdgeInsets.all(7),
        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        visualDensity: VisualDensity.compact,
      );

  Widget _textButton(String text, IconData icon, VoidCallback? onPressed, {bool quiet = false}) => TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(text),
        style: TextButton.styleFrom(
            foregroundColor: quiet ? _ink : _accent,
            disabledForegroundColor: _muted,
            backgroundColor: quiet ? _ink.withValues(alpha: 0.035) : _accent.withValues(alpha: 0.12),
            textStyle: _style(11, weight: FontWeight.w600),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            minimumSize: const Size(0, 32),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6))),
      );
}

class _MusicServerForm extends StatefulWidget {
  const _MusicServerForm({required this.onSave, required this.enabled});
  final Future<void> Function(MusicServerConfig config) onSave;
  final bool enabled;
  @override
  State<_MusicServerForm> createState() => _MusicServerFormState();
}

class _MusicServerFormState extends State<_MusicServerForm> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _url = TextEditingController();
  final TextEditingController _username = TextEditingController();
  final TextEditingController _password = TextEditingController();
  bool _expanded = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !widget.enabled || !_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(MusicServerConfig(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          name: _name.text.trim(),
          url: _url.text.trim(),
          username: _username.text.trim(),
          password: _password.text));
      if (mounted) setState(() => _expanded = false);
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not save this server. Check the connection details.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_expanded)
      return Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Add music server'),
              onPressed: widget.enabled ? () => setState(() => _expanded = true) : null));
    return Form(
        key: _formKey,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          _field(_name, 'Server name'),
          _field(_url, 'Server URL', url: true),
          _field(_username, 'Username'),
          _field(_password, 'Password', secret: true),
          if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_error!)),
          Row(children: <Widget>[
            TextButton(
                onPressed: _saving || !widget.enabled ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save & connect')),
            TextButton(
                onPressed: _saving ? null : () => setState(() => _expanded = false), child: const Text('Cancel')),
          ]),
        ]));
  }

  Widget _field(TextEditingController controller, String label, {bool secret = false, bool url = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextFormField(
          controller: controller,
          obscureText: secret,
          enabled: !_saving && widget.enabled,
          autocorrect: false,
          enableSuggestions: false,
          style: Theme.of(context).textTheme.bodySmall,
          decoration: InputDecoration(labelText: label, isDense: true, border: const OutlineInputBorder()),
          validator: (String? value) {
            if (value == null || value.trim().isEmpty) return 'Enter $label';
            if (url) {
              final Uri? uri = Uri.tryParse(value.trim());
              if (uri == null || !uri.hasAuthority || (uri.scheme != 'http' && uri.scheme != 'https')) {
                return 'Enter an http:// or https:// server URL';
              }
            }
            return null;
          },
        ),
      );
}
