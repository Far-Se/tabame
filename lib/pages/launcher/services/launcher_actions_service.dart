part of '../../launcher_actions_panel.dart';

class LauncherActionsBuilder {
  static Future<List<LauncherAction>> build(
    BuildContext context,
    LauncherSearchResultItem item,
  ) async {
    if (item.isFile) {
      final bool isDir = item.entity is Directory;
      return isDir ? _buildFolderActions(item.entity!.path) : _buildFileActions(item.entity!.path);
    }
    if (item.isApp) return _buildAppActions(item.appResult!);
    if (item.isWindow) return _buildWindowActions(item.window!);
    if (item.isBookmark) return _buildBookmarkActions(context, item.bookmarkResult!);
    if (item.isNotion) return _buildNotionActions(item.notionResult!);
    if (item.isObsidian) return _buildObsidianActions(context, item.obsidianResult!);
    if (item.isSteam) return _buildSteamActions(item.steamResult!);
    if (item.quickAction != null) return _buildQuickActionActions(context, item.quickAction!);
    return <LauncherAction>[];
  }

  // == Files ==================================================================

  static IconData _iconForVerb(String verb) {
    switch (verb.toLowerCase()) {
      case 'open':
        return Icons.open_in_new_rounded;
      case 'edit':
        return Icons.edit_rounded;
      case 'print':
        return Icons.print_rounded;
      case 'delete':
        return Icons.delete_outline_rounded;
      case 'rename':
        return Icons.drive_file_rename_outline_rounded;
      case 'properties':
        return Icons.info_outline_rounded;
      case 'cut':
        return Icons.content_cut_rounded;
      case 'copy':
        return Icons.content_copy_rounded;
      case 'paste':
        return Icons.content_paste_rounded;
      case 'runas':
        return Icons.shield_outlined;
      default:
        return Icons.arrow_forward_ios_rounded;
    }
  }

  static Future<List<LauncherAction>> _buildFileActions(String path) async {
    final List<LauncherAction> actions = <LauncherAction>[
      // == Built-in primary actions ==
      LauncherAction(
        label: 'Open',
        icon: Icons.open_in_new_rounded,
        kbdHint: '↵',
        onExecute: (_) {
          WinUtils.open(path);
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'Run as Administrator',
        icon: Icons.shield_outlined,
        subtitle: 'Elevated privileges',
        onExecute: (_) {
          WinUtils.runAsAdmin(path);
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'Run with Parameters',
        icon: Icons.tune_rounded,
        subtitle: 'Specify arguments before launching',
        keepPanelOpen: true,
        onExecute: (BuildContext ctx) async {
          final TextEditingController controller = TextEditingController();
          final String? args = await showDialog<String>(
            context: ctx,
            builder: (_) => _ParametersDialog(
              title: 'Run "${p.basename(path)}" with parameters',
              controller: controller,
            ),
          );
          controller.dispose();
          if (args == null) return;
          WinUtils.open(path, arguments: args);
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'Open Containing Folder',
        icon: Icons.folder_open_rounded,
        onExecute: (_) {
          WinUtils.open('explorer.exe', arguments: '/select,"$path"', parseParamaters: true);
        },
      ),
      LauncherAction(
        label: 'Copy Path',
        icon: Icons.content_copy_rounded,
        onExecute: (_) => ClipboardService.instance.writeText(path),
      ),
      LauncherAction(
        label: 'Copy File',
        icon: Icons.content_paste_go_outlined,
        onExecute: (_) => ClipboardService.instance.writeFile(path),
      ),
      LauncherAction(
        label: 'Copy Filename',
        icon: Icons.title_rounded,
        subtitle: p.basename(path),
        onExecute: (_) => Clipboard.setData(ClipboardData(text: p.basename(path))),
      ),
      const LauncherAction.separator(label: 'Shell'),
    ];

    // == Shell context-menu items ==
    final List<ShellMenuItem> shellActions = await ShellContextMenu.getMenuItems(path);
    final List<LauncherAction> newList = <LauncherAction>[];
    for (final ShellMenuItem action in shellActions) {
      if (<String>["Cut", "Copy"].contains(action.verb)) continue;
      newList.add(LauncherAction(
        label: action.label,
        icon: action.iconBytes == null ? _iconForVerb(action.label) : null,
        iconImage: action.iconBytes,
        onExecute: (_) => Win32.invokeShellMenuItem(path, Win32.hWnd, verb: action.verb, id: action.id),
      ));
    }
    actions.addAll(newList);

    if (shellActions.isEmpty) {
      // Graceful fallback when native bridge isn't available
      actions.addAll(<LauncherAction>[
        LauncherAction(
          label: 'Open with',
          icon: Icons.open_with_rounded,
          onExecute: (_) {
            WinUtils.open('shell:AppsFolder', arguments: '', parseParamaters: false);
            // The standard "Open With" dialog via openwith.exe
            WinUtils.open('openwith.exe', arguments: '"$path"', parseParamaters: true);
          },
        ),
        LauncherAction(
          label: 'Show Properties',
          icon: Icons.info_outline_rounded,
          onExecute: (_) {
            WinUtils.open('properties', arguments: path, parseParamaters: true);
          },
        ),
      ]);
    }

    return actions;
  }

  // == Folders ================================================================

  static Future<List<LauncherAction>> _buildFolderActions(String path) async {
    final List<LauncherAction> actions = <LauncherAction>[
      LauncherAction(
        label: 'Open in Explorer',
        icon: Icons.folder_open_rounded,
        kbdHint: '↵',
        onExecute: (_) {
          WinUtils.open(path);
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'Open Terminal Here',
        icon: Icons.terminal_rounded,
        subtitle: 'Windows Terminal / PowerShell',
        onExecute: (_) {
          // Try wt.exe (Windows Terminal), fall back to PowerShell
          try {
            WinUtils.open('wt.exe', arguments: '-d "$path"', parseParamaters: true);
          } catch (_) {
            WinUtils.runPowerShellDetachedVisible('', workingDirectory: path, keepOpen: true);
          }
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'Open CMD Here',
        icon: Icons.code_rounded,
        onExecute: (_) {
          WinUtils.open('cmd.exe', arguments: '/k cd /d "$path"', parseParamaters: true);
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'Open PowerShell Here',
        icon: Icons.terminal_rounded,
        onExecute: (_) {
          WinUtils.open(
            'powershell.exe',
            arguments: '-NoExit -Command "Set-Location \'$path\'"',
            parseParamaters: true,
          );
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'Copy Path',
        icon: Icons.content_copy_rounded,
        onExecute: (_) => ClipboardService.instance.writeText(path),
      ),
      LauncherAction(
        label: 'Copy Folder',
        icon: Icons.content_paste_go_outlined,
        onExecute: (_) => ClipboardService.instance.writeFile(path),
      ),
      LauncherAction(
        label: 'Copy Folder Name',
        icon: Icons.title_rounded,
        subtitle: p.basename(path),
        onExecute: (_) => Clipboard.setData(ClipboardData(text: p.basename(path))),
      ),
      const LauncherAction.separator(label: 'Shell'),
    ];

    // == Shell context-menu items ==
    // final List<LauncherAction> shellActions = await Win32ContextMenuBridge.getActionsForPath(path);
    // actions.addAll(shellActions);

    final List<ShellMenuItem> shellActions = await ShellContextMenu.getMenuItems(path);
    final List<LauncherAction> newList = <LauncherAction>[];
    for (final ShellMenuItem action in shellActions) {
      if (<String>["Cut", "Copy"].contains(action.verb)) continue;
      newList.add(LauncherAction(
        label: action.label,
        icon: action.iconBytes == null ? _iconForVerb(action.label) : null,
        iconImage: action.iconBytes,
        onExecute: (_) => Win32.invokeShellMenuItem(path, Win32.hWnd, verb: action.verb, id: action.id),
      ));
    }
    actions.addAll(newList);
    if (shellActions.isEmpty) {
      actions.addAll(<LauncherAction>[
        LauncherAction(
          label: 'Show Properties',
          icon: Icons.info_outline_rounded,
          onExecute: (_) {
            WinUtils.open('properties', arguments: path, parseParamaters: true);
          },
        ),
      ]);
    }

    return actions;
  }

  // == Apps ===================================================================

  static List<LauncherAction> _buildAppActions(LauncherAppResult app) {
    return <LauncherAction>[
      LauncherAction(
        label: 'Launch',
        icon: Icons.launch_rounded,
        kbdHint: '↵',
        onExecute: (_) {
          final String target = app.launchTarget;
          if (target.isNotEmpty) WinUtils.open(target, parseParamaters: false);
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'Launch as Administrator',
        icon: Icons.shield_outlined,
        subtitle: 'Elevated privileges',
        onExecute: (_) {
          final String target = app.launchTarget;
          if (target.isNotEmpty) WinUtils.runAsAdmin(target);
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'Reload Icon',
        icon: Icons.refresh_rounded,
        subtitle: 'Delete and recreate the cached icon',
        onExecute: (_) => LauncherAppCatalogService.instance.reloadIcon(
          appUserModelId: app.appUserModelId,
          parsingName: app.parsingName,
        ),
      ),
      LauncherAction(
        label: 'Copy App ID',
        icon: Icons.content_copy_rounded,
        subtitle: app.appUserModelId,
        onExecute: (_) => Clipboard.setData(ClipboardData(text: app.appUserModelId)),
      ),
      if (app.subtitle.isNotEmpty)
        LauncherAction(
          label: 'Copy Executable Path',
          icon: Icons.content_copy_rounded,
          subtitle: app.subtitle,
          onExecute: (_) => Clipboard.setData(ClipboardData(text: app.subtitle)),
        ),
    ];
  }

  // == Window service ==========================================================

  static List<LauncherAction> _buildWindowActions(PlatformWindow window) {
    final WindowWatcherService watcher = WindowWatcherService.instance;
    return <LauncherAction>[
      if (watcher.isActivationAvailable)
        LauncherAction(
          label: 'Focus Window',
          icon: Icons.open_in_full_rounded,
          kbdHint: '↵',
          onExecute: (_) async {
            await watcher.activate(window);
            _closeLauncher();
          },
        ),
      LauncherAction(
        label: 'Copy Window Title',
        icon: Icons.content_copy_rounded,
        subtitle: window.title,
        onExecute: (_) => Clipboard.setData(ClipboardData(text: window.title)),
      ),
      LauncherAction(
        label: 'Copy Process Name',
        icon: Icons.content_copy_rounded,
        subtitle: window.executable.isNotEmpty ? window.executable : window.applicationName,
        onExecute: (_) => Clipboard.setData(
          ClipboardData(text: window.executable.isNotEmpty ? window.executable : window.applicationName),
        ),
      ),
      if (window.executablePath.isNotEmpty)
        LauncherAction(
          label: 'Copy Executable Path',
          icon: Icons.content_copy_rounded,
          subtitle: window.executablePath,
          onExecute: (_) => Clipboard.setData(ClipboardData(text: window.executablePath)),
        ),
    ];
  }

  // == Bookmarks ==============================================================

  static Future<List<LauncherAction>> _buildBookmarkActions(
    BuildContext context,
    BookmarkSearchResult result,
  ) async {
    switch (result.kind) {
      case BookmarkResultKind.bookmark:
        return <LauncherAction>[
          LauncherAction(
            label: 'Open',
            icon: Icons.open_in_new_rounded,
            kbdHint: '↵',
            onExecute: (_) {
              WinUtils.open(result.bookmark!.stringToExecute, parseParamaters: true);
              _closeLauncher();
            },
          ),
          LauncherAction(
            label: 'Copy URL / Path',
            icon: Icons.content_copy_rounded,
            subtitle: result.bookmark!.stringToExecute,
            onExecute: (_) => Clipboard.setData(ClipboardData(text: result.bookmark!.stringToExecute)),
          ),
          LauncherAction(
            label: 'Copy Title',
            icon: Icons.title_rounded,
            subtitle: result.bookmark!.title,
            onExecute: (_) => Clipboard.setData(ClipboardData(text: result.bookmark!.title)),
          ),
        ];

      case BookmarkResultKind.cliBook:
        return _buildCliActions(context, result.cli!);

      case BookmarkResultKind.appItem:
        return <LauncherAction>[
          LauncherAction(
            label: 'Launch',
            icon: Icons.launch_rounded,
            kbdHint: '↵',
            onExecute: (_) {
              WinUtils.open(result.app!.path, arguments: result.app!.arguments);
              _closeLauncher();
            },
          ),
          LauncherAction(
            label: 'Launch as Administrator',
            icon: Icons.shield_outlined,
            onExecute: (_) {
              WinUtils.runAsAdmin(result.app!.path, arguments: result.app!.arguments);
              _closeLauncher();
            },
          ),
          LauncherAction(
            label: 'Copy Path',
            icon: Icons.content_copy_rounded,
            subtitle: result.app!.path,
            onExecute: (_) => Clipboard.setData(ClipboardData(text: result.app!.path)),
          ),
        ];
    }
  }

  // == CLI ====================================================================

  /// Switches the launcher to the `cli ` workspace, showing [cli] or [session].
  static void _openCliWorkspace({CliBookItem? cli, CliSession? session}) {
    CliSessionService.instance.reveal(item: cli, session: session);
    Globals.replaceLauncherSearchInput('cli ');
  }

  static List<LauncherAction> _buildCliActions(
    BuildContext context,
    CliBookItem cli,
  ) {
    final CliBookItem item = CliBookStore.instance.find(cli.key, cli.value) ?? cli;
    // Commands with ${placeholders} need their values first, in the workspace.
    final bool needsValues = cliCommandVariables(item.value).isNotEmpty;
    final String lastFolder = item.lastFolder.isEmpty ? normalizeCliFolder(cliHomeFolder()) : item.lastFolder;

    void runInTabame(String folder) {
      final String runFolder = normalizeCliFolder(folder);
      unawaited(CliBookStore.instance.recordFolder(runFolder, item: item));
      final CliSession session =
          CliSessionService.instance.run(item.value, folder: runFolder, title: item.key, item: item);
      _openCliWorkspace(session: session);
    }

    return <LauncherAction>[
      LauncherAction(
        label: 'Open in CLI Book',
        icon: Icons.terminal_rounded,
        kbdHint: '↵',
        subtitle: needsValues ? 'Fill in its values, pick a folder and run it' : 'Pick a folder, run it, follow its output',
        keepLauncherOpen: true,
        onExecute: (_) => _openCliWorkspace(cli: item),
      ),
      if (!needsValues) ...<LauncherAction>[
        LauncherAction(
          label: 'Run in Tabame',
          icon: Icons.play_arrow_rounded,
          subtitle: 'In ${cliFolderDisplay(lastFolder)}, output shown in CLI Book',
          keepLauncherOpen: true,
          onExecute: (_) => runInTabame(lastFolder),
        ),
        for (final String folder in item.recentFolders.skip(1).take(3))
          LauncherAction(
            label: 'Run in ${cliFolderLabel(folder)}',
            icon: Icons.folder_outlined,
            subtitle: cliFolderDisplay(folder),
            keepLauncherOpen: true,
            onExecute: (_) => runInTabame(folder),
          ),
        LauncherAction(
          label: 'Run in Folder…',
          icon: Icons.folder_open_rounded,
          subtitle: 'Pick a folder, then run inside Tabame',
          keepLauncherOpen: true,
          onExecute: (_) async {
            final Directory? dir = await (DirectoryPicker()
                  ..title = 'Run "${item.key}" in folder'
                  ..initialDirectory = Directory(lastFolder).existsSync() ? lastFolder : null)
                .getDirectoryAsync();
            if (dir == null || dir.path.isEmpty) return;
            runInTabame(dir.path);
          },
        ),
        LauncherAction(
          label: 'Run in Terminal Window',
          icon: Icons.open_in_new_rounded,
          subtitle: 'PowerShell window in ${cliFolderDisplay(lastFolder)}',
          onExecute: (_) {
            unawaited(CliBookStore.instance.recordFolder(lastFolder, item: item));
            WinUtils.runPowerShellDetachedVisible(item.value, workingDirectory: lastFolder, keepOpen: true);
            _closeLauncher();
          },
        ),
      ],
      LauncherAction(
        label: 'Copy Command',
        icon: Icons.content_copy_rounded,
        subtitle: item.value,
        onExecute: (_) {
          Clipboard.setData(ClipboardData(text: item.value));
          _closeLauncher();
        },
      ),
    ];
  }

  // == Notion =================================================================

  static List<LauncherAction> _buildNotionActions(NotionResult result) {
    return <LauncherAction>[
      LauncherAction(
        label: 'Open in Browser',
        icon: Icons.open_in_new_rounded,
        kbdHint: '↵',
        onExecute: (_) {
          if (result.url.isNotEmpty) WinUtils.open(result.url);
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'Copy URL',
        icon: Icons.content_copy_rounded,
        subtitle: result.url,
        onExecute: (_) => Clipboard.setData(ClipboardData(text: result.url)),
      ),
      LauncherAction(
        label: 'Copy Title',
        icon: Icons.title_rounded,
        subtitle: result.title,
        onExecute: (_) => Clipboard.setData(ClipboardData(text: result.title)),
      ),
    ];
  }

  // == Obsidian ================================================================

  static List<LauncherAction> _buildObsidianActions(BuildContext context, ObsidianNote note) {
    return <LauncherAction>[
      LauncherAction(
        label: 'Open in Obsidian',
        icon: Icons.open_in_new_rounded,
        kbdHint: '↵',
        onExecute: (_) {
          WinUtils.open(note.obsidianProtocolUri);
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'Copy Obsidian URI',
        icon: Icons.content_copy_rounded,
        subtitle: note.obsidianProtocolUri,
        onExecute: (_) => Clipboard.setData(ClipboardData(text: note.obsidianProtocolUri)),
      ),
      LauncherAction(
        label: 'Copy File Path',
        icon: Icons.content_copy_rounded,
        subtitle: note.absolutePath,
        onExecute: (_) => Clipboard.setData(ClipboardData(text: note.absolutePath)),
      ),
      LauncherAction(
        label: 'Reveal in Explorer',
        icon: Icons.folder_open_rounded,
        onExecute: (_) {
          WinUtils.open('explorer.exe', arguments: '/select,"${note.absolutePath}"', parseParamaters: true);
        },
      ),
      LauncherAction(
        label: 'Quick Append',
        icon: Icons.post_add_rounded,
        subtitle: 'Add text to the end of the note',
        keepPanelOpen: true,
        onExecute: (BuildContext ctx) async {
          final TextEditingController controller = TextEditingController();
          final String? text = await showDialog<String>(
            context: ctx,
            builder: (_) => _AppendNoteDialog(title: 'Append to "${note.name}"', controller: controller),
          );
          controller.dispose();
          if (text == null || text.trim().isEmpty) return;
          await ObsidianVaultService.appendToNote(note, text);
        },
      ),
    ];
  }

  // == Steam ==================================================================

  static List<LauncherAction> _buildSteamActions(SteamGame game) {
    return <LauncherAction>[
      LauncherAction(
        label: 'Play',
        icon: Icons.play_arrow_rounded,
        kbdHint: '↵',
        onExecute: (_) {
          WinUtils.open(game.launchUri);
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'View in Store / Library',
        icon: Icons.storefront_rounded,
        onExecute: (_) {
          WinUtils.open(game.storeUri);
          _closeLauncher();
        },
      ),
      LauncherAction(
        label: 'Open Install Folder',
        icon: Icons.folder_open_rounded,
        subtitle: game.installDir,
        onExecute: (_) {
          if (Directory(game.installDir).existsSync()) WinUtils.open(game.installDir);
        },
      ),
      LauncherAction(
        label: 'Copy App ID',
        icon: Icons.content_copy_rounded,
        subtitle: game.appId,
        onExecute: (_) => Clipboard.setData(ClipboardData(text: game.appId)),
      ),
      LauncherAction(
        label: 'Copy Name',
        icon: Icons.title_rounded,
        subtitle: game.name,
        onExecute: (_) => Clipboard.setData(ClipboardData(text: game.name)),
      ),
    ];
  }

  // == Quick Actions ==========================================================

  static List<LauncherAction> _buildQuickActionActions(
    BuildContext context,
    QuickActionMenuEntry entry,
  ) {
    return <LauncherAction>[
      LauncherAction(
        label: 'Execute "${entry.title}"',
        icon: Icons.bolt_rounded,
        kbdHint: '↵',
        onExecute: (_) {
          if (entry.onExecute != null) entry.onExecute!();
        },
      ),
      LauncherAction(
        label: 'Copy Name',
        icon: Icons.content_copy_rounded,
        subtitle: entry.title,
        onExecute: (_) => Clipboard.setData(ClipboardData(text: entry.title)),
      ),
      if (_isDisabledQuickActionButton(entry))
        LauncherAction(
          label: 'Add to Quick Actions',
          icon: Icons.add_circle_outline_rounded,
          onExecute: (_) => _enableQuickActionButton(entry.id.substring('standard-'.length)),
        ),
    ];
  }

  /// True for a quickActionsMap button that sits in the "Deactivated:" part of `topBarWidgets`.
  static bool _isDisabledQuickActionButton(QuickActionMenuEntry entry) {
    if (!entry.id.startsWith('standard-')) return false;
    final String key = entry.id.substring('standard-'.length);
    final List<String> saved = Boxes().topBarWidgets;
    final int marker = saved.indexOf('Deactivated:');
    final int index = saved.indexOf(key);
    return index >= 0 && marker >= 0 && index > marker;
  }

  /// Same effect as pressing "enable" in Quick Menu settings > Quick Actions:
  /// moves the button to the end of the active list, right before "Deactivated:".
  static Future<void> _enableQuickActionButton(String key) async {
    final List<String> saved = List<String>.of(Boxes().topBarWidgets);
    saved.remove(key);
    int marker = saved.indexOf('Deactivated:');
    if (marker < 0) {
      saved.add('Deactivated:');
      marker = saved.length - 1;
    }
    saved.insert(marker, key);
    await Boxes.updateSettings('topBarWidgets', saved);
  }

  // == Helpers ================================================================

  static void _closeLauncher() {
    // Mirrors the pattern used throughout launcher.dart.
    QuickMenuFunctions.hideQuickMenu();
    Globals.quickMenuPage = QuickMenuPage.quickMenu;
    user.launcherSearchText = '';
  }
}

class Win32Window {
  static void activateWindow(int hWnd) => Win32.activateWindow(hWnd);

  static void minimizeWindow(int hWnd) {
    // ShowWindow(hWnd, SW_MINIMIZE) - Win32 exposes this via win32 package.
    // Use the same WinUtils helper pattern as the rest of the app.
    try {
      WinUtils.minimizeWindow(hWnd);
    } catch (_) {
      // Fallback: just activate so the user sees *something* happened.
      Win32.activateWindow(hWnd);
    }
  }

  static void maximizeOrRestoreWindow(int hWnd) {
    try {
      WinUtils.maximizeOrRestoreWindow(hWnd);
    } catch (_) {}
  }

  static void closeWindow(int hWnd) {
    try {
      Win32.closeWindow(hWnd);
    } catch (_) {}
  }
}

// =============================================================================
// _ParametersDialog - simple "run with args" input dialog
// =============================================================================
