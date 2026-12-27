import 'dart:io';

import 'package:path/path.dart' as p;

// Helpers shared by the CLI Book panel, the `cli ` launcher workspace and the
// session runner: command placeholders and the folders a command runs in.

/// `${name}` placeholders the user fills in before a command runs. Names with a
/// colon (`${env:PATH}`) are PowerShell's own syntax and are left alone.
final RegExp cliVariablePattern = RegExp(r'\$\{([^}:]+)\}');

/// The placeholder names in [command], in order of first appearance.
List<String> cliCommandVariables(String command) {
  final List<String> names = <String>[];
  for (final RegExpMatch match in cliVariablePattern.allMatches(command)) {
    final String name = match.group(1)!.trim();
    if (name.isNotEmpty && !names.contains(name)) names.add(name);
  }
  return names;
}

/// [command] with each placeholder replaced by its value from [values].
/// Placeholders without a value become empty.
String resolveCliCommand(String command, Map<String, String> values) {
  return command.replaceAllMapped(cliVariablePattern, (Match match) => values[match.group(1)!.trim()] ?? '');
}

/// The folder commands run in when none is chosen.
String cliHomeFolder() {
  final String home = Platform.environment['USERPROFILE'] ?? '';
  return home.isNotEmpty ? home : Directory.current.path;
}

/// [folder] trimmed, unquoted and without a trailing separator (drive roots
/// keep theirs: `C:\`).
String normalizeCliFolder(String folder) {
  String value = folder.trim();
  if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
    value = value.substring(1, value.length - 1).trim();
  }
  if (value.isEmpty) return '';
  value = value.replaceAll('/', r'\');
  while (value.length > 3 && value.endsWith(r'\')) {
    value = value.substring(0, value.length - 1);
  }
  if (RegExp(r'^[A-Za-z]:$').hasMatch(value)) value = '$value\\';
  return value;
}

/// Whether two folder paths name the same folder (Windows paths ignore case).
bool sameCliFolder(String a, String b) => normalizeCliFolder(a).toLowerCase() == normalizeCliFolder(b).toLowerCase();

/// [folders] with [folder] moved to the front, without duplicates, at most
/// [limit] long. Returns the list unchanged when [folder] is empty.
List<String> rememberCliFolder(List<String> folders, String folder, {required int limit}) {
  final String normalized = normalizeCliFolder(folder);
  if (normalized.isEmpty) return folders;
  return <String>[
    normalized,
    ...folders.where((String existing) => !sameCliFolder(existing, normalized)),
  ].take(limit).toList();
}

/// A short name for [folder]: its last segment, or the whole path for a drive
/// root. The home folder reads as `~`.
String cliFolderLabel(String folder) {
  final String normalized = normalizeCliFolder(folder);
  if (normalized.isEmpty) return '~';
  if (sameCliFolder(normalized, cliHomeFolder())) return '~';
  final String name = p.windows.basename(normalized);
  return name.isEmpty ? normalized : name;
}

/// [folder] shortened for display: the home folder becomes `~`.
String cliFolderDisplay(String folder) {
  final String normalized = normalizeCliFolder(folder);
  final String home = normalizeCliFolder(cliHomeFolder());
  if (home.isEmpty || normalized.isEmpty) return normalized;
  if (normalized.toLowerCase() == home.toLowerCase()) return '~';
  if (normalized.toLowerCase().startsWith('${home.toLowerCase()}\\')) return '~${normalized.substring(home.length)}';
  return normalized;
}

/// The path to show beside [cliFolderLabel]: the short form, or the full path
/// when the short form would only repeat the label (home is `~ ~`), or nothing
/// when even that adds nothing (a drive root).
String cliFolderDetail(String folder) {
  final String label = cliFolderLabel(folder);
  final String display = cliFolderDisplay(folder);
  if (display != label) return display;
  final String full = normalizeCliFolder(folder);
  return full == label ? '' : full;
}
