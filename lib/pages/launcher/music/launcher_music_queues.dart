// ignore_for_file: invalid_use_of_protected_member

part of 'launcher_music_player.dart';

extension _LauncherMusicQueueHistory on LauncherMusicPlayerState {
  Future<void> _loadQueueHistory() async {
    setState(() => _queueHistoryBusy = true);
    try {
      await MusicQueueHistory.instance.load();
    } catch (_) {
      _showMessage('Could not load queue history.');
    } finally {
      if (mounted) setState(() => _queueHistoryBusy = false);
    }
  }

  Future<void> _loadHistoryQueue(MusicQueueSnapshot queue) async {
    if (_queueHistoryBusy) return;
    if (queue.sourceId != MusicServerManager.activeConfigId || !MusicServerManager.isConnected) {
      _showMessage('Connect to ${queue.sourceName} in Sources to load this queue.');
      return;
    }
    setState(() => _queueHistoryBusy = true);
    try {
      final bool loaded = await MusicServerManager.loadHistoryQueue(queue.id);
      if (!mounted) return;
      if (loaded) {
        setState(() {
          _queueHistoryVisible = false;
          _selected = 0;
        });
      } else {
        _showMessage('No tracks from this queue are available.');
      }
    } catch (_) {
      _showMessage('Could not load this queue.');
    } finally {
      if (mounted) setState(() => _queueHistoryBusy = false);
    }
  }

  Future<void> _renameHistoryQueue() async {
    final String? id = _queueHistoryRenameId;
    final String name = _queueHistoryNameController.text.trim();
    if (_queueHistoryBusy || id == null) return;
    if (name.isEmpty) {
      _showMessage('Enter a name to keep this queue.');
      return;
    }
    setState(() => _queueHistoryBusy = true);
    try {
      await MusicQueueHistory.instance.rename(id, name);
      if (mounted) setState(() => _queueHistoryRenameId = null);
    } catch (_) {
      _showMessage('Could not rename this queue.');
    } finally {
      if (mounted) setState(() => _queueHistoryBusy = false);
    }
  }

  Future<void> _deleteHistoryQueue(MusicQueueSnapshot queue) async {
    if (_queueHistoryBusy) return;
    if (queue.isSaved) {
      final bool? confirmed = await showDialog<bool>(
          context: context,
          builder: (BuildContext context) => AlertDialog(
                title: const Text('Delete saved queue?'),
                content: Text('Delete “${queue.title}” from saved queues?'),
                actions: <Widget>[
                  TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
                  TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Delete')),
                ],
              ));
      if (confirmed != true || !mounted) return;
    }
    setState(() => _queueHistoryBusy = true);
    try {
      await MusicQueueHistory.instance.delete(queue.id);
      if (mounted && _queueHistoryRenameId == queue.id) setState(() => _queueHistoryRenameId = null);
    } catch (_) {
      _showMessage('Could not delete this queue.');
    } finally {
      if (mounted) setState(() => _queueHistoryBusy = false);
    }
  }

  Widget _buildQueueHistory() => ValueListenableBuilder<List<MusicQueueSnapshot>>(
        valueListenable: MusicQueueHistory.instance.entries,
        builder: (BuildContext context, List<MusicQueueSnapshot> entries, Widget? child) {
          final List<MusicQueueSnapshot> queues = <MusicQueueSnapshot>[
            ...entries.where((MusicQueueSnapshot queue) => queue.isSaved),
            ...entries.where((MusicQueueSnapshot queue) => !queue.isSaved),
          ];
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
                child: Row(children: <Widget>[
                  _iconButton(Icons.arrow_back_rounded, 'Current queue', _back),
                  const SizedBox(width: 6),
                  Expanded(
                      child: Text('Saved & recent queues',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(18, weight: FontWeight.w600))),
                ])),
            Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text('Last 10 recent queues. Rename a queue to keep it until you delete it.',
                    style: _style(11, color: _muted))),
            if (_queueHistoryBusy) LinearProgressIndicator(minHeight: 2, color: _accent),
            Expanded(
                child: queues.isEmpty
                    ? _emptyState(Icons.history_rounded, 'No previous queues',
                        'Play music outside a playlist to start queue history.')
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                        itemCount: queues.length,
                        itemBuilder: (BuildContext context, int index) {
                          final MusicQueueSnapshot queue = queues[index];
                          final bool editing = _queueHistoryRenameId == queue.id;
                          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                            if (index == 0 || queues[index - 1].isSaved != queue.isSaved)
                              Padding(
                                  padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
                                  child: Text(queue.isSaved ? 'SAVED QUEUES' : 'RECENT QUEUES',
                                      style: _style(10, color: _muted, weight: FontWeight.w600)
                                          .copyWith(letterSpacing: 1))),
                            InkWell(
                              onTap: _queueHistoryBusy || editing ? null : () => unawaited(_loadHistoryQueue(queue)),
                              borderRadius: BorderRadius.circular(6),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                                child: Row(children: <Widget>[
                                  Icon(queue.isSaved ? Icons.bookmark_rounded : Icons.history_rounded,
                                      size: 20, color: _accent),
                                  const SizedBox(width: 12),
                                  Expanded(
                                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                                    if (editing)
                                      TextField(
                                        controller: _queueHistoryNameController,
                                        autofocus: true,
                                        enabled: !_queueHistoryBusy,
                                        maxLength: 100,
                                        onSubmitted: (_) => unawaited(_renameHistoryQueue()),
                                        style: _style(12),
                                        decoration: const InputDecoration(
                                            hintText: 'Name this queue',
                                            isDense: true,
                                            counterText: '',
                                            border: OutlineInputBorder(),
                                            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                                      )
                                    else
                                      Text(queue.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: _style(13, weight: FontWeight.w600)),
                                    const SizedBox(height: 4),
                                    Text('${queue.items.length} tracks · ${queue.sourceName} · ${queue.createdLabel}',
                                        maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(10, color: _muted)),
                                  ])),
                                  const SizedBox(width: 8),
                                  _iconButton(
                                      editing ? Icons.check_rounded : Icons.edit_outlined,
                                      editing ? 'Save name' : 'Rename & keep queue',
                                      _queueHistoryBusy
                                          ? null
                                          : editing
                                              ? () => unawaited(_renameHistoryQueue())
                                              : () {
                                                  _queueHistoryNameController.text = queue.name ?? '';
                                                  setState(() => _queueHistoryRenameId = queue.id);
                                                }),
                                  _iconButton(
                                      editing ? Icons.close_rounded : Icons.delete_outline_rounded,
                                      editing ? 'Cancel' : 'Delete queue',
                                      _queueHistoryBusy
                                          ? null
                                          : editing
                                              ? () => setState(() => _queueHistoryRenameId = null)
                                              : () => unawaited(_deleteHistoryQueue(queue))),
                                ]),
                              ),
                            ),
                          ]);
                        },
                      )),
          ]);
        },
      );
}
