import 'package:flutter/material.dart';

/// The Wizardly utilities available as launcher workspaces under `wiz `.
enum WizardlyTool {
  findText(
    label: 'Search Text',
    keyword: 'find',
    aliases: <String>['grep', 'text'],
    icon: Icons.find_in_page_outlined,
    description: 'Find text or a regex in every file of a folder',
  ),
  folderSize(
    label: 'Folder Size',
    keyword: 'size',
    aliases: <String>['du', 'disk'],
    icon: Icons.donut_small_outlined,
    description: 'See which folders and files take up space',
  ),
  renameFiles(
    label: 'Rename Files',
    keyword: 'rename',
    aliases: <String>['ren'],
    icon: Icons.drive_file_rename_outline_rounded,
    description: 'Rename files in bulk with regex rules',
  ),
  projectOverview(
    label: 'Project Overview',
    keyword: 'loc',
    aliases: <String>['project', 'code'],
    icon: Icons.analytics_outlined,
    description: 'Count lines of code and break a project down by language',
  ),
  hostsEditor(
    label: 'Hosts Editor',
    keyword: 'hosts',
    aliases: <String>['host'],
    icon: Icons.dns_outlined,
    description: 'Add, edit and toggle entries of the Windows hosts file',
  ),
  contextMenu(
    label: 'Context Menu',
    keyword: 'menu',
    aliases: <String>['ctx', 'context'],
    icon: Icons.cleaning_services_outlined,
    description: 'Turn app-added Explorer context menu items on or off',
  ),
  wallpaper(
    label: 'Wallpapers',
    keyword: 'wall',
    aliases: <String>['wallpaper'],
    icon: Icons.wallpaper_outlined,
    description: 'Rotate wallpapers on a daily schedule, per monitor',
  ),
  imageTools(
    label: 'Image Tools',
    keyword: 'image',
    aliases: <String>['img', 'split'],
    icon: Icons.auto_awesome_mosaic_outlined,
    description: 'Center transparent PNGs or split an image into a grid',
  );

  const WizardlyTool({
    required this.label,
    required this.keyword,
    required this.aliases,
    required this.icon,
    required this.description,
  });

  final String label;

  /// Typed after `wiz ` to open the tool.
  final String keyword;
  final List<String> aliases;
  final IconData icon;
  final String description;

  static WizardlyTool? forKeyword(String word) {
    final String lower = word.toLowerCase();
    for (final WizardlyTool tool in values) {
      if (tool.keyword == lower || tool.aliases.contains(lower)) return tool;
    }
    return null;
  }

  /// Whether the tool should be listed for a hub search for [text].
  bool matches(String text) {
    final String needle = text.trim().toLowerCase();
    if (needle.isEmpty) return true;
    return label.toLowerCase().contains(needle) ||
        keyword.startsWith(needle) ||
        aliases.any((String alias) => alias.startsWith(needle)) ||
        description.toLowerCase().contains(needle);
  }
}

/// Splits what follows `wiz ` into the tool its first word names and the rest,
/// which the tool reads as its own query. Without a tool keyword followed by a
/// space, the whole text searches the tool list.
({WizardlyTool? tool, String rest}) parseWizardlyQuery(String query) {
  final String text = query.trimLeft();
  final Match? match = RegExp(r'^(\S+)(?:\s+|$)').matchAsPrefix(text);
  if (match == null) return (tool: null, rest: text);
  final WizardlyTool? tool = WizardlyTool.forKeyword(match.group(1)!);
  // A bare keyword still searches the hub until a space confirms it, so `wiz re`
  // keeps listing tools while the user types `rename`.
  if (tool == null || match.end == match.group(1)!.length && !text.endsWith(' ')) {
    return (tool: null, rest: text);
  }
  return (tool: tool, rest: text.substring(match.end));
}
