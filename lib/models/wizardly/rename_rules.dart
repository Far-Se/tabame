import 'dart:io';

import 'package:intl/intl.dart';

// Bulk-rename rules behind Wizardly's Rename Files, shared by the Interface
// page and the Launcher workspace.

/// A regex rule: matches of [search] become [replace] (with `$1`-style group
/// references), or, in list mode, each captured group found in [replaceList]
/// becomes its mapped value.
class RenameRule {
  RenameRule({required this.search, String? replace, this.listReplace = false, List<List<String>>? replaceList})
      : replace = replace ?? '',
        replaceList = replaceList ?? <List<String>>[];

  String search;
  String replace;
  bool listReplace;

  /// `[equals, renameTo]` pairs used when [listReplace] is on.
  List<List<String>> replaceList;

  /// Month numbers `01`–`12` mapped to their localized names.
  static List<List<String>> monthNames() => List<List<String>>.generate(12, (int index) {
        final String number = (index + 1).toString().padLeft(2, '0');
        return <String>[number, DateFormat('MMMM').format(DateTime(2022, index + 1))];
      });
}

class RenameOutcome {
  const RenameOutcome(this.name, {required this.matches, required this.invalidRules});

  final String name;

  /// How many rules matched the name.
  final int matches;

  /// Indexes of rules whose pattern is not a valid regex.
  final Set<int> invalidRules;
}

/// Applies [rules] in order to the file name [name].
RenameOutcome applyRenameRules(String name, List<RenameRule> rules) {
  String result = name;
  int matches = 0;
  final Set<int> invalid = <int>{};
  for (int index = 0; index < rules.length; index++) {
    final RenameRule rule = rules[index];
    if (rule.search.isEmpty) continue;
    final RegExp regex;
    try {
      regex = RegExp(rule.search);
    } on FormatException {
      invalid.add(index);
      continue;
    }
    if (!regex.hasMatch(result)) continue;
    matches++;
    result = result.replaceAllMapped(regex, (Match match) {
      if (rule.listReplace) {
        String replaced = match[0]!;
        for (int group = 1; group <= match.groupCount; group++) {
          final String? captured = match[group];
          if (captured == null || captured.isEmpty) continue;
          for (final List<String> pair in rule.replaceList) {
            if (pair.length < 2 || pair[0] != captured) continue;
            replaced = replaced.replaceAll(captured, pair[1]);
            break;
          }
        }
        return replaced;
      }
      String replaced = rule.replace;
      // Highest groups first, so `$1` never eats the start of `$10`.
      for (int group = match.groupCount; group >= 1; group--) {
        replaced = replaced.replaceAll('\$$group', match[group] ?? '');
      }
      return replaced;
    });
  }
  return RenameOutcome(result, matches: matches, invalidRules: invalid);
}

class RenamePreview {
  const RenamePreview({
    required this.fullPath,
    required this.oldName,
    required this.newName,
    required this.isSelected,
  });

  final String fullPath;
  final String oldName;
  final String newName;
  final bool isSelected;

  bool get changes => oldName != newName;
}

class RenamePlan {
  const RenamePlan({required this.previews, required this.matches, required this.invalidRules});

  final List<RenamePreview> previews;
  final int matches;
  final Set<int> invalidRules;

  int get changedCount => previews.where((RenamePreview preview) => preview.changes).length;
  int get selectedCount => previews.where((RenamePreview preview) => preview.changes && preview.isSelected).length;
}

/// Plans new names for [paths]. Names that would collide within a folder get a
/// ` (n)` suffix, and paths in [excluded] are planned but left unselected.
RenamePlan planRenames(List<String> paths, List<RenameRule> rules, {Set<String> excluded = const <String>{}}) {
  final Map<String, Set<String>> takenByFolder = <String, Set<String>>{};
  final Map<String, int> nextIncrementByName = <String, int>{};
  final Set<int> invalid = <int>{};
  int matches = 0;
  final List<(String folder, String oldName, String newName)> planned = <(String, String, String)>[];
  for (final String path in paths) {
    final int separator = path.lastIndexOf(Platform.pathSeparator);
    final String folder = separator < 0 ? '' : path.substring(0, separator);
    final String oldName = separator < 0 ? path : path.substring(separator + 1);
    final RenameOutcome outcome = applyRenameRules(oldName, rules);
    matches += outcome.matches;
    invalid.addAll(outcome.invalidRules);
    planned.add((folder, oldName, outcome.name));
    // Names that stay the same keep their claim, so a rename never pushes them aside.
    if (outcome.name == oldName) takenByFolder.putIfAbsent(folder, () => <String>{}).add(oldName.toLowerCase());
  }
  final List<RenamePreview> previews = <RenamePreview>[];
  for (int index = 0; index < paths.length; index++) {
    final String path = paths[index];
    final (String folder, String oldName, String newName) = planned[index];
    final Set<String> taken = takenByFolder.putIfAbsent(folder, () => <String>{});
    final String unique = newName == oldName ? oldName : uniqueRenameName(newName, taken, nextIncrementByName, folder);
    taken.add(unique.toLowerCase());
    previews.add(RenamePreview(
      fullPath: path,
      oldName: oldName,
      newName: unique,
      isSelected: !excluded.contains(path),
    ));
  }
  return RenamePlan(previews: previews, matches: matches, invalidRules: invalid);
}

/// Returns [name], or `name (n)` when [taken] (lower-cased names) already has it.
String uniqueRenameName(String name, Set<String> taken, Map<String, int> nextIncrementByName, [String scope = '']) {
  final String key = '$scope|${name.toLowerCase()}';
  if (!taken.contains(name.toLowerCase())) {
    nextIncrementByName[key] = 1;
    return name;
  }
  int increment = nextIncrementByName[key] ?? 1;
  String unique = renameNameWithIncrement(name, increment);
  while (taken.contains(unique.toLowerCase())) {
    increment++;
    unique = renameNameWithIncrement(name, increment);
  }
  nextIncrementByName[key] = increment + 1;
  return unique;
}

String renameNameWithIncrement(String name, int increment) {
  final int extensionIndex = name.lastIndexOf('.');
  if (extensionIndex <= 0) return '$name ($increment)';
  return '${name.substring(0, extensionIndex)} ($increment)${name.substring(extensionIndex)}';
}

/// Renames [fullPath] to [newName] in the same folder and returns the new path.
String renameFileInPlace(String fullPath, String newName) {
  final String folder = File(fullPath).parent.path;
  final String target = '$folder${Platform.pathSeparator}$newName';
  final FileSystemEntityType type = FileSystemEntity.typeSync(fullPath, followLinks: false);
  if (type == FileSystemEntityType.directory) {
    Directory(fullPath).renameSync(target);
  } else if (type != FileSystemEntityType.notFound) {
    File(fullPath).renameSync(target);
  }
  return target;
}
