// ignore_for_file: invalid_use_of_protected_member

part of '../button_music_player.dart';

extension _MusicServerQueueHistory on _MusicServerPanelState {
  Future<void> _loadQueueHistory() async {
    setState(() => _queueHistoryBusy = true);
    try {
      await MusicQueueHistory.instance.load();
    } catch (_) {
      if (mounted) _showInfo('Could not load queue history.');
    } finally {
      if (mounted) setState(() => _queueHistoryBusy = false);
    }
  }

  Future<void> _loadHistoryQueue(MusicQueueSnapshot queue) async {
    if (_queueHistoryBusy) return;
    if (queue.sourceId != MusicServerManager.activeConfigId || !MusicServerManager.isConnected) {
      _showInfo('Connect to ${queue.sourceName} to load this queue.');
      return;
    }
    setState(() => _queueHistoryBusy = true);
    try {
      final bool loaded = await MusicServerManager.loadHistoryQueue(queue.id);
      if (!mounted) return;
      if (loaded) {
        setState(() {
          _queueHistoryVisible = false;
          _queueSearchController.clear();
        });
        _showInfo('Loaded ${queue.title}.');
      } else {
        _showInfo('No tracks from this queue are available.');
      }
    } catch (_) {
      if (mounted) _showInfo('Could not load this queue.');
    } finally {
      if (mounted) setState(() => _queueHistoryBusy = false);
    }
  }

  Future<void> _renameHistoryQueue() async {
    final String? id = _queueHistoryRenameId;
    final String name = _queueHistoryNameController.text.trim();
    if (_queueHistoryBusy || id == null) return;
    if (name.isEmpty) {
      _showInfo('Enter a name to keep this queue.');
      return;
    }
    setState(() => _queueHistoryBusy = true);
    try {
      await MusicQueueHistory.instance.rename(id, name);
      if (mounted) {
        setState(() => _queueHistoryRenameId = null);
        _showInfo('Saved $name. This queue stays until you delete it.');
      }
    } catch (_) {
      if (mounted) _showInfo('Could not rename this queue.');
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
      if (mounted) _showInfo('Could not delete this queue.');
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
          if (queues.isEmpty)
            return _queueHistoryBusy
                ? Center(child: CircularProgressIndicator(strokeWidth: 2, color: Design.accent))
                : const _EmptyState(
                    icon: Icons.history_rounded,
                    title: 'No previous queues',
                    subtitle: 'Play music outside a playlist to start queue history.');
          return ListView.builder(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            itemCount: queues.length,
            itemBuilder: (BuildContext context, int index) {
              final MusicQueueSnapshot queue = queues[index];
              final bool editing = _queueHistoryRenameId == queue.id;
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                if (index == 0 || queues[index - 1].isSaved != queue.isSaved)
                  Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
                      child: Text(queue.isSaved ? 'SAVED QUEUES' : 'RECENT QUEUES · LAST 10',
                          style: TextStyle(
                              fontSize: Design.baseFontSize - 0.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.5,
                              color: Design.text.withAlpha(155)))),
                InkWell(
                  onTap: _queueHistoryBusy || editing ? null : () => unawaited(_loadHistoryQueue(queue)),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                    child: Row(children: <Widget>[
                      Icon(queue.isSaved ? Icons.bookmark_rounded : Icons.history_rounded,
                          size: 17, color: Design.accent),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                        if (editing)
                          TextField(
                            controller: _queueHistoryNameController,
                            autofocus: true,
                            enabled: !_queueHistoryBusy,
                            maxLength: 100,
                            onSubmitted: (_) => unawaited(_renameHistoryQueue()),
                            style: TextStyle(fontSize: Design.baseFontSize + 1, color: Design.text),
                            decoration: const InputDecoration(
                                hintText: 'Name this queue',
                                isDense: true,
                                counterText: '',
                                contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                                border: OutlineInputBorder()),
                          )
                        else
                          Text(queue.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: Design.baseFontSize + 1, fontWeight: FontWeight.w600, color: Design.text)),
                        const SizedBox(height: 3),
                        Text('${queue.items.length} tracks · ${queue.sourceName} · ${queue.createdLabel}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: Design.baseFontSize - 1, color: Design.text.withAlpha(150))),
                      ])),
                      IconButton(
                        onPressed: _queueHistoryBusy
                            ? null
                            : editing
                                ? () => unawaited(_renameHistoryQueue())
                                : () {
                                    _queueHistoryNameController.text = queue.name ?? '';
                                    setState(() => _queueHistoryRenameId = queue.id);
                                  },
                        tooltip: editing ? 'Save name' : 'Rename & keep queue',
                        icon: Icon(editing ? Icons.check_rounded : Icons.edit_outlined, size: 16),
                        color: Design.accent,
                        visualDensity: VisualDensity.compact,
                      ),
                      IconButton(
                        onPressed: _queueHistoryBusy
                            ? null
                            : editing
                                ? () => setState(() => _queueHistoryRenameId = null)
                                : () => unawaited(_deleteHistoryQueue(queue)),
                        tooltip: editing ? 'Cancel' : 'Delete queue',
                        icon: Icon(editing ? Icons.close_rounded : Icons.delete_outline_rounded, size: 16),
                        color: Design.text.withAlpha(155),
                        visualDensity: VisualDensity.compact,
                      ),
                    ]),
                  ),
                ),
              ]);
            },
          );
        },
      );
}
