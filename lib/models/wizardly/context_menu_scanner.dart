import '../win32/registry.dart';
import 'context_menu_item.dart';

// Registry scanning behind Wizardly's Context Menu Cleaner, shared by the
// Interface page and the Launcher workspace.

/// Which Explorer context menu to inspect.
enum ContextTarget { allFiles, folder, directory, extension }

class ContextMenuScanner {
  ContextMenuScanner._();

  /// Built-in verbs that Windows owns; they are never listed.
  static const Set<String> _systemVerbs = <String>{
    'open',
    'print',
    'edit',
    'explore',
    'find',
    'runas',
    'runasuser',
    'openas',
    'printto',
  };

  /// Normalizes an extension such as `txt` to `.txt`.
  static String normalizeExtension(String extension) {
    final String trimmed = extension.trim();
    if (trimmed.isEmpty || trimmed.startsWith('.')) return trimmed;
    return '.$trimmed';
  }

  /// Lists the app-added items in the [target] menu, with their icons loaded.
  static Future<List<ContextMenuItem>> scan(ContextTarget target, {String extension = '.txt'}) async {
    final List<String> paths = <String>[];
    switch (target) {
      case ContextTarget.allFiles:
        paths.addAll(<String>['*', 'AllFilesystemObjects']);
      case ContextTarget.folder:
        paths.addAll(<String>['Folder', 'Directory', 'AllFilesystemObjects']);
      case ContextTarget.directory:
        paths.add(r'Directory\Background');
      case ContextTarget.extension:
        final String ext = normalizeExtension(extension);
        if (ext.isNotEmpty) {
          paths.addAll(<String>[ext, 'SystemFileAssociations\\$ext']);
          // Follow the ProgID and perceived type the extension points to.
          final RegistryKey? extKey = _open(ext);
          if (extKey != null) {
            final String? progid = extKey.getValueAsString('');
            if (progid != null && progid.isNotEmpty) paths.add(progid);
            final String? perceivedType = extKey.getValueAsString('PerceivedType');
            if (perceivedType != null && perceivedType.isNotEmpty) {
              paths.add('SystemFileAssociations\\$perceivedType');
            }
            extKey.close();
          }
          // Global handlers also apply.
          paths.addAll(<String>['*', 'AllFilesystemObjects']);
        }
    }

    final List<ContextMenuItem> items = <ContextMenuItem>[];
    for (final String path in paths) {
      _scanStaticItems(path, items);
      _scanShellExtensions(path, items);
    }

    final Map<String, ContextMenuItem> unique = <String, ContextMenuItem>{};
    for (final ContextMenuItem item in items) {
      final String key = '${item.type}_${item.registryPath}';
      if (unique.containsKey(key)) continue;
      item.fetchIcon();
      unique[key] = item;
    }
    return unique.values.toList();
  }

  static RegistryKey? _open(String path) {
    try {
      return Registry.openPath(RegistryHive.classesRoot, path: path, desiredAccessRights: AccessRights.readOnly64);
    } catch (_) {
      return null;
    }
  }

  static void _scanStaticItems(String basePath, List<ContextMenuItem> items) {
    final String shellPath = '$basePath\\shell';
    final RegistryKey? key = _open(shellPath);
    if (key == null) return;
    for (final String subkeyName in key.subkeyNames) {
      if (_systemVerbs.contains(subkeyName.toLowerCase())) continue;
      final RegistryKey? subkey = _open('$shellPath\\$subkeyName');
      if (subkey == null) continue;
      final String name = subkey.getValueAsString('MUIVerb') ?? subkey.getValueAsString('') ?? subkeyName;
      // Resource strings from the shell itself belong to Windows.
      if (name.startsWith('@') && (name.contains('shell32.dll') || name.contains('explorer.exe'))) {
        subkey.close();
        continue;
      }
      items.add(ContextMenuItem(
        name: name,
        registryPath: '$shellPath\\$subkeyName',
        hive: RegistryHive.classesRoot,
        type: ContextMenuItemType.static,
        isEnabled: subkey.getValueAsString('LegacyDisable') == null,
        command: subkey.getValueAsString('', path: 'command'),
        iconSource: subkey.getValueAsString('Icon'),
      ));
      subkey.close();
    }
    key.close();
  }

  static void _scanShellExtensions(String basePath, List<ContextMenuItem> items) {
    final String handlerPath = '$basePath\\shellex\\ContextMenuHandlers';
    final RegistryKey? key = _open(handlerPath);
    if (key == null) return;
    for (final String subkeyName in key.subkeyNames) {
      final RegistryKey? subkey = _open('$handlerPath\\$subkeyName');
      if (subkey == null) continue;
      String? clsid = subkey.getValueAsString('');
      // Some handlers use the key name as the CLSID.
      if (clsid == null || clsid.isEmpty) clsid = subkeyName;
      final bool isEnabled = !clsid.startsWith('-');
      final String cleanClsid = isEnabled ? clsid : clsid.substring(1);

      String name = subkeyName;
      String? iconSource;
      final RegistryKey? clsidKey = _open('CLSID\\$cleanClsid');
      if (clsidKey != null) {
        final String? clsidName = clsidKey.getValueAsString('');
        if (clsidName != null && clsidName.isNotEmpty) name = clsidName;
        iconSource = clsidKey.getValueAsString('', path: 'DefaultIcon');
        clsidKey.close();
      }
      items.add(ContextMenuItem(
        name: name,
        registryPath: '$handlerPath\\$subkeyName',
        hive: RegistryHive.classesRoot,
        type: ContextMenuItemType.shellEx,
        isEnabled: isEnabled,
        clsid: cleanClsid,
        iconSource: iconSource,
      ));
      subkey.close();
    }
    key.close();
  }
}
