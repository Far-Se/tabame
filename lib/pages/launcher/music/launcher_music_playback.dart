part of 'launcher_music_player.dart';

String _musicTime(Duration? duration) {
  if (duration == null || duration <= Duration.zero || duration > const Duration(hours: 24)) return '–:––';
  final int seconds = duration.inSeconds;
  if (seconds >= 3600)
    return '${seconds ~/ 3600}:${((seconds ~/ 60) % 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

extension _LauncherMusicPlayback on LauncherMusicPlayerState {
  List<MusicItem> get _upNext {
    final List<IndexedAudioSource> sequence = _player.sequenceState.effectiveSequence;
    final IndexedAudioSource? current = _player.sequenceState.currentSource;
    final int index = current == null ? -1 : sequence.indexOf(current);
    return sequence
        .skip(index + 1)
        .map((IndexedAudioSource source) => source.tag)
        .whereType<MusicItem>()
        .take(3)
        .toList(growable: false);
  }

  Widget _buildNowPlaying() {
    final MusicItem? item = _current;
    if (item == null)
      return _emptyState(Icons.album_outlined, 'Nothing playing yet',
          'Choose a track from your library. Your music keeps playing when you leave the launcher.',
          action: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: <Widget>[
            _textButton('Browse music', Icons.library_music_outlined, () => _navigate(_MusicSection.library)),
            if (_savedQueueAvailable)
              _textButton(
                  'Restore queue',
                  Icons.restore_rounded,
                  () => unawaited(_perform(() async {
                        final bool restored = await MusicServerManager.restoreSavedQueue();
                        if (mounted) {
                          _savedQueueAvailable = !restored;
                          _rebuild();
                          if (!restored) _showMessage('The saved queue is unavailable for this source.');
                        }
                      })),
                  quiet: true),
          ]));
    return LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
      final bool wide = constraints.maxWidth >= 470;
      final double artworkSize = wide ? 172 : 140;
      final Widget details = Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Text(_playbackLabel.toUpperCase(),
            style: _style(10, color: _accent, weight: FontWeight.w600).copyWith(letterSpacing: 1.4)),
        const SizedBox(height: 12),
        Text(item.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: _style(24, weight: FontWeight.w600).copyWith(letterSpacing: -0.5)),
        const SizedBox(height: 8),
        if (item.artist?.trim().isNotEmpty == true)
          _nowPlayingLink(item.artist!, 14,
              _loading || _connecting ? null : () => unawaited(_goToNowPlayingItem(item, MusicItemType.artist)))
        else
          Text('Unknown artist', style: _style(14, color: _muted)),
        if (item.album?.trim().isNotEmpty == true) ...<Widget>[
          const SizedBox(height: 4),
          _nowPlayingLink(item.album!, 12,
              _loading || _connecting ? null : () => unawaited(_goToNowPlayingItem(item, MusicItemType.album))),
        ],
        const SizedBox(height: 16),
        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          _textButton('View queue', Icons.queue_music_rounded, () => _navigate(_MusicSection.queue)),
          if (MusicServerManager.isLocalActive && item.localPath?.trim().isNotEmpty == true)
            _textButton('Go to folder', Icons.folder_open_outlined,
                _loading || _connecting ? null : () => unawaited(_goToNowPlayingItem(item, MusicItemType.folder)),
                quiet: true),
          _iconButton(
              item.starred ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              item.starred ? 'Remove favorite' : 'Add to favorites',
              () => unawaited(_perform(() => _toggleFavorite(item))),
              active: item.starred),
        ]),
      ]);
      return SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (_loading)
                Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: LinearProgressIndicator(minHeight: 2, color: _accent)),
              Row(children: <Widget>[
                Expanded(child: Text('Now playing', style: _style(12, color: _muted, weight: FontWeight.w600))),
                Text('${(_player.currentIndex ?? 0) + 1} / ${_queue.length}', style: _style(11, color: _muted)),
              ]),
              const SizedBox(height: 22),
              if (wide)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  _MusicArtwork(item: item, size: artworkSize, accent: _accent),
                  const SizedBox(width: 24),
                  Expanded(child: details),
                ])
              else ...<Widget>[
                _MusicArtwork(item: item, size: artworkSize, accent: _accent),
                const SizedBox(height: 20),
                details,
              ],
              if (_upNext.isNotEmpty) ...<Widget>[
                const SizedBox(height: 28),
                _buildUpNext(),
              ],
            ],
          ));
    });
  }

  Widget _nowPlayingLink(String label, double size, VoidCallback? onTap) => Semantics(
        link: true,
        enabled: onTap != null,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(4),
          child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text(label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _style(size, color: onTap == null ? _muted : _accent).copyWith(
                      decoration: TextDecoration.underline, decorationColor: _accent.withValues(alpha: 0.5)))),
        ),
      );

  String get _playbackLabel => switch (_player.processingState) {
        ProcessingState.loading || ProcessingState.buffering => 'Buffering',
        ProcessingState.completed => 'Finished',
        _ => _player.playing ? 'Playing' : 'Paused',
      };

  Widget _buildListeningPane() => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: _line))),
        child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text('ON THE PLAYER', style: _style(10, color: _muted, weight: FontWeight.w600).copyWith(letterSpacing: 1.1)),
          const SizedBox(height: 16),
          _MusicArtwork(item: _current!, size: 184, accent: _accent),
          const SizedBox(height: 14),
          Text(_current!.title,
              maxLines: 2, overflow: TextOverflow.ellipsis, style: _style(16, weight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(_current!.artist ?? 'Unknown artist',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(11, color: _muted)),
          const SizedBox(height: 24),
          _buildUpNext(),
        ])),
      );

  Widget _buildUpNext() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Row(children: <Widget>[
          Expanded(
              child: Text('UP NEXT',
                  style: _style(10, color: _muted, weight: FontWeight.w600).copyWith(letterSpacing: 1.1))),
          _iconButton(Icons.queue_music_rounded, 'Open queue', () => _navigate(_MusicSection.queue)),
        ]),
        for (final MusicItem item in _upNext)
          Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: <Widget>[
                _MusicArtwork(item: item, size: 28, accent: _accent),
                const SizedBox(width: 10),
                Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(item.title,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(11, weight: FontWeight.w600)),
                  Text(item.artist ?? 'Unknown artist',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(10, color: _muted)),
                ])),
              ])),
      ]);

  Widget _buildTransport(bool compact) {
    final MusicItem? item = _current;
    final bool buffering =
        _player.processingState == ProcessingState.loading || _player.processingState == ProcessingState.buffering;
    final Widget controls = Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
      _iconButton(
          Icons.shuffle_rounded,
          'Shuffle',
          item == null
              ? null
              : () =>
                  unawaited(_perform(() => MusicServerManager.setShuffleEnabled(!MusicServerManager.shuffleEnabled))),
          active: _player.shuffleModeEnabled),
      _iconButton(
          Icons.skip_previous_rounded,
          'Previous track',
          item == null
              ? null
              : () => unawaited(_perform(() async {
                    if (_player.position > const Duration(seconds: 3) || !_player.hasPrevious) {
                      await _player.seek(Duration.zero);
                    } else {
                      await _player.seekToPrevious();
                    }
                  }))),
      const SizedBox(width: 4),
      SizedBox(
          width: 38,
          height: 38,
          child: buffering
              ? Padding(
                  padding: const EdgeInsets.all(9), child: CircularProgressIndicator(strokeWidth: 2, color: _accent))
              : IconButton.filled(
                  tooltip: _player.playing ? 'Pause' : 'Play',
                  onPressed: item == null ? null : () => unawaited(_perform(_togglePlayback)),
                  style: IconButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Theme.of(context).colorScheme.surface),
                  icon: Icon(_player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 22))),
      const SizedBox(width: 4),
      _iconButton(Icons.skip_next_rounded, 'Next track',
          !_player.hasNext ? null : () => unawaited(_perform(_player.seekToNext))),
      _iconButton(
          _player.loopMode == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
          'Repeat: ${_player.loopMode.name}',
          item == null
              ? null
              : () => unawaited(_perform(() => _player.setLoopMode(switch (_player.loopMode) {
                    LoopMode.off => LoopMode.all,
                    LoopMode.all => LoopMode.one,
                    LoopMode.one => LoopMode.off,
                  }))),
          active: _player.loopMode != LoopMode.off),
    ]);
    final Widget track = InkWell(
      onTap: item == null ? null : () => _navigate(_MusicSection.playing),
      borderRadius: BorderRadius.circular(6),
      child: Row(children: <Widget>[
        if (item != null)
          _MusicArtwork(item: item, size: compact ? 30 : 36, accent: _accent)
        else
          Icon(Icons.album_outlined, size: 30, color: _muted),
        const SizedBox(width: 10),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: <Widget>[
          Text(item?.title ?? 'Ready when you are',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(11, weight: FontWeight.w600)),
          Text(item?.artist ?? 'Pick something to play',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(10, color: _muted)),
        ])),
      ]),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
      decoration: BoxDecoration(color: _ink.withValues(alpha: 0.025), border: Border(top: BorderSide(color: _line))),
      child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
        Row(children: <Widget>[
          Expanded(child: track),
          const SizedBox(width: 12),
          controls,
          if (!compact) ...<Widget>[
            const SizedBox(width: 12),
            Expanded(child: Align(alignment: Alignment.centerRight, child: _buildVolume())),
          ],
        ]),
        const SizedBox(height: 4),
        Row(children: <Widget>[
          Expanded(
              child: _MusicTimeline(
                  player: _player,
                  fallbackDuration: item?.duration,
                  accent: _accent,
                  onError: () => _showMessage('Could not seek in this track.'))),
          if (compact) ...<Widget>[const SizedBox(width: 8), _buildVolume()],
        ]),
      ]),
    );
  }

  Widget _buildVolume() => ValueListenableBuilder<double>(
        valueListenable: MusicServerManager.volumeNotifier,
        builder: (BuildContext context, double volume, Widget? child) => SizedBox(
            width: 110,
            child: Row(children: <Widget>[
              _iconButton(volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_outlined,
                  volume == 0 ? 'Unmute' : 'Mute', () => unawaited(_perform(MusicServerManager.toggleMute))),
              Expanded(
                  child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                    trackHeight: 2,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 10)),
                child: Slider(
                    value: volume.clamp(0, 1),
                    activeColor: _accent,
                    inactiveColor: _line,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    semanticFormatterCallback: (double value) => '${(value * 100).round()} percent volume',
                    onChanged: (double value) => unawaited(_perform(() => MusicServerManager.setVolume(value)))),
              )),
            ])),
      );
}

class _MusicArtwork extends StatelessWidget {
  const _MusicArtwork({required this.item, required this.size, required this.accent});
  final MusicItem item;
  final double size;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final Widget fallback = ColoredBox(
        color: accent.withValues(alpha: 0.09),
        child: Center(
            child: Icon(
                switch (item.type) {
                  MusicItemType.folder => Icons.folder_outlined,
                  MusicItemType.artist => Icons.person_outline_rounded,
                  _ => Icons.album_outlined,
                },
                size: size * 0.42,
                color: accent.withValues(alpha: 0.55))));
    final String? path = size > 80
        ? item.localArtworkLargePath ?? item.localArtworkSmallPath
        : item.localArtworkSmallPath ?? item.localArtworkLargePath;
    final Widget artwork;
    if (path != null && path.isNotEmpty) {
      artwork = Image.file(File(path),
          fit: BoxFit.cover,
          cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
          errorBuilder: (BuildContext context, Object error, StackTrace? stack) => fallback);
    } else if (item.coverUrl?.isNotEmpty == true) {
      artwork = Image.network(item.coverUrl!,
          fit: BoxFit.cover,
          cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
          errorBuilder: (BuildContext context, Object error, StackTrace? stack) => fallback);
    } else {
      artwork = fallback;
    }
    return ExcludeSemantics(
        child: SizedBox(
            width: size,
            height: size,
            child: ClipRRect(borderRadius: BorderRadius.circular(size > 80 ? 8 : 4), child: artwork)));
  }
}

class _MusicTimeline extends StatefulWidget {
  const _MusicTimeline(
      {required this.player, required this.fallbackDuration, required this.accent, required this.onError});
  final AudioPlayer player;
  final Duration? fallbackDuration;
  final Color accent;
  final VoidCallback onError;
  @override
  State<_MusicTimeline> createState() => _MusicTimelineState();
}

class _MusicTimelineState extends State<_MusicTimeline> {
  double? _dragPosition;

  Future<void> _seek(double value) async {
    try {
      await widget.player.seek(Duration(milliseconds: value.round()));
    } catch (_) {
      widget.onError();
    } finally {
      if (mounted) setState(() => _dragPosition = null);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<Duration>(
        stream: widget.player.positionStream,
        initialData: widget.player.position,
        builder: (BuildContext context, AsyncSnapshot<Duration> snapshot) {
          final Duration duration = widget.player.duration ?? widget.fallbackDuration ?? Duration.zero;
          final bool seekable = duration > Duration.zero && duration <= const Duration(hours: 24);
          final double max = seekable ? duration.inMilliseconds.toDouble() : 1;
          final double position =
              (_dragPosition ?? (snapshot.data ?? Duration.zero).inMilliseconds.toDouble()).clamp(0, max);
          final TextStyle? style = Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(fontSize: 10, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6));
          return Row(children: <Widget>[
            SizedBox(
                width: 36,
                child: Text(_musicTime(Duration(milliseconds: position.round())).replaceFirst('–:––', '0:00'),
                    style: style)),
            Expanded(
                child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                  trackHeight: 2,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 10)),
              child: Slider(
                value: position,
                max: max,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                activeColor: widget.accent,
                inactiveColor: widget.accent.withValues(alpha: 0.15),
                semanticFormatterCallback: (double value) => _musicTime(Duration(milliseconds: value.round())),
                onChanged: seekable ? (double value) => setState(() => _dragPosition = value) : null,
                onChangeEnd: seekable ? (double value) => unawaited(_seek(value)) : null,
              ),
            )),
            SizedBox(
                width: 40,
                child: Text(_musicTime(seekable ? duration : null), textAlign: TextAlign.right, style: style)),
          ]);
        },
      );
}
