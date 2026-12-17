// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'dart:io';

import 'package:intl/intl.dart';

// Line-count analysis behind Wizardly's Project Overview, shared by the
// Interface page and the Launcher workspace. [analyzeProject] runs in an isolate.

// -----------------------------------------
// DATA CLASSES
// -----------------------------------------

class ProjectAnalysisArgs {
  final String folder;
  final String included;
  final String excluded;
  final bool useGitIgnore;
  final bool useCloc;

  ProjectAnalysisArgs({
    required this.folder,
    required this.included,
    required this.excluded,
    required this.useGitIgnore,
    required this.useCloc,
  });
}

class ProjectAnalysisResult {
  final List<ProjectFile> files;
  final int totalLines;
  final int totalCode;
  final int totalComments;
  final int totalEmpty;
  final int totalNonCode;
  final int totalChars;
  final List<List<String>> programmingLanguages;

  ProjectAnalysisResult({
    required this.files,
    required this.totalLines,
    required this.totalCode,
    required this.totalComments,
    required this.totalEmpty,
    required this.totalNonCode,
    required this.totalChars,
    required this.programmingLanguages,
  });

  double get commentDensity => totalLines > 0 ? (totalComments / totalLines) * 100 : 0;
  double get codeIntensity => totalLines > 0 ? totalChars / totalLines : 0;
  double get avgLinesPerFile => files.isNotEmpty ? totalLines / files.length : 0;
  double get compactedLines => totalChars / 70;
}

class TotalCode {
  int lines = 0;
  int comments = 0;
  int code = 0;
  int empty = 0;
  int nonCode = 0;
  int characters = 0;
  double get compactedLines => characters / 70;
  @override
  String toString() {
    return 'TotalCode(lines: $lines, comments: $comments, code: $code, empty: $empty, nonCode: $nonCode, characters: $characters)';
  }
}

class ProjectFile {
  String path;
  String name;
  String ext;
  TotalCode total;
  ProjectFile({
    required this.path,
    required this.name,
    required this.ext,
    required this.total,
  });

  @override
  String toString() => 'ProjectFile(path: $path, name: $name, total: $total)';
}

class MultiLineComment {
  String multiCommentStart;
  String multiCommentEnd;
  MultiLineComment(this.multiCommentStart, this.multiCommentEnd);
}

Map<String, MultiLineComment> multiLineComment = <String, MultiLineComment>{
  "htm": MultiLineComment("<!--", "-->"),
  "html": MultiLineComment("<!--", "-->"),
  "ruby": MultiLineComment("=begin", "=end"),
  "ps1": MultiLineComment("<#", "#>"),
  "hs": MultiLineComment("{-", "-}"),
  "lhs": MultiLineComment("{-", "-}"),
  "pas": MultiLineComment("(*", "*)"),
  "cpp": MultiLineComment("/*", "*/"),
  "dart": MultiLineComment("/*", "*/"),
  "js": MultiLineComment("/*", "*/"),
  "css": MultiLineComment("/*", "*/"),
  "java": MultiLineComment("/*", "*/"),
  "go": MultiLineComment("/*", "*/"),
  "rs": MultiLineComment("/*", "*/"),
};

extension DecimalFormat on int {
  String get decimal => NumberFormat.decimalPattern().format(this);
}

List<String> _parseCsvRow(String line) {
  final List<String> values = <String>[];
  final StringBuffer current = StringBuffer();
  bool inQuotes = false;

  for (int i = 0; i < line.length; i++) {
    final String char = line[i];
    if (char == '"') {
      if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
        current.write('"');
        i++;
      } else {
        inQuotes = !inQuotes;
      }
    } else if (char == ',' && !inQuotes) {
      values.add(current.toString());
      current.clear();
    } else {
      current.write(char);
    }
  }

  values.add(current.toString());
  return values;
}

String _normalizeProjectPath(String folder, String path) {
  String normalized = path.trim().replaceAll('/', r'\');
  final String normalizedFolder = folder.trim().replaceAll('/', r'\');
  if (normalized.startsWith('.\\')) normalized = normalized.substring(2);
  if (normalized.toLowerCase().startsWith(normalizedFolder.toLowerCase())) {
    normalized = normalized.substring(normalizedFolder.length);
  }
  while (normalized.startsWith(r'\')) {
    normalized = normalized.substring(1);
  }
  return normalized;
}

List<String> splitProjectSetting(String setting) {
  return setting.split(';').map((String value) => value.trim()).where((String value) => value.isNotEmpty).toList();
}

bool _isSimpleClocDirExclude(String pattern) {
  return RegExp(r'^[\w .-]+$').hasMatch(pattern) && !pattern.contains('.');
}

bool _isSimpleClocExtension(String pattern) {
  String ext = pattern.trim();
  if (ext.startsWith('.')) ext = ext.substring(1);
  return RegExp(r'^[A-Za-z0-9_+#-]+$').hasMatch(ext);
}

List<String> _buildClocArguments(ProjectAnalysisArgs args) {
  final List<String> arguments = <String>[
    args.folder,
    '--by-file',
    '--csv',
  ];

  final List<String> includeExtensions = splitProjectSetting(args.included)
      .map((String ext) => ext.startsWith('.') ? ext.substring(1) : ext)
      .where(_isSimpleClocExtension)
      .toList();
  if (includeExtensions.isNotEmpty) {
    arguments.add('--include-ext=${includeExtensions.join(',')}');
  }

  final List<String> excludePatterns = splitProjectSetting(args.excluded);
  final List<String> excludeDirs = excludePatterns.where(_isSimpleClocDirExclude).toList();
  if (excludeDirs.isNotEmpty) {
    arguments.add('--exclude-dir=${excludeDirs.join(',')}');
  }

  final List<String> notMatchFilePatterns = <String>[r'(test|spec)\.js$'];
  notMatchFilePatterns.addAll(excludePatterns.where((String pattern) => !_isSimpleClocDirExclude(pattern)));
  arguments.add('--not-match-f=${notMatchFilePatterns.join('|')}');

  return arguments;
}

bool _matchesProjectFilters(String folder, String filePath, String includedSetting, String excludedSetting) {
  final String normalizedFolder = folder.replaceAll('/', r'\');
  final String normalizedFile = filePath.replaceAll('/', r'\');
  final String absoluteFile = normalizedFile.toLowerCase().startsWith(normalizedFolder.toLowerCase())
      ? normalizedFile
      : '$normalizedFolder\\$normalizedFile';
  final String fileName = normalizedFile.split(r'\').last;
  final List<String> included = splitProjectSetting(includedSetting);
  final List<String> excluded = splitProjectSetting(excludedSetting);

  for (String exclude in excluded) {
    String testExclude = exclude;
    if (testExclude.startsWith('^')) {
      testExclude = testExclude.substring(1);
      if (absoluteFile.contains(RegExp(r"\\" + testExclude + r"[^\\]*\\", caseSensitive: false))) {
        return false;
      }
    } else if (testExclude.startsWith("/") || testExclude.startsWith(r"\\")) {
      testExclude = testExclude.substring(testExclude.startsWith("/") ? 1 : 2);
      if (absoluteFile
          .replaceFirst(normalizedFolder, '')
          .contains(RegExp(r"^\\" + testExclude + r"[^\\]*\\", caseSensitive: false))) {
        return false;
      }
    } else if (absoluteFile.contains(RegExp(r"[^\\]" + testExclude + r"[^\\]*\\", caseSensitive: false))) {
      return false;
    } else if (RegExp(testExclude, caseSensitive: false).hasMatch(absoluteFile)) {
      return false;
    }
  }

  if (included.isEmpty) return true;
  for (final String include in included) {
    if (fileName.contains(RegExp("$include\$", caseSensitive: false))) {
      return true;
    }
  }
  return false;
}

Future<ProjectAnalysisResult> _analyzeProjectWithCloc(ProjectAnalysisArgs args) async {
  final ProcessResult clocResult = await _runCloc(
    args.folder,
    _buildClocArguments(args),
  );

  if (clocResult.exitCode != 0) {
    final String error = clocResult.stderr.toString().trim();
    throw Exception(error.isEmpty ? 'cloc exited with code ${clocResult.exitCode}' : error);
  }

  final List<ProjectFile> projectFiles = <ProjectFile>[];
  final List<String> lines = clocResult.stdout.toString().split(RegExp(r'\r?\n'));

  for (final String line in lines) {
    if (line.trim().isEmpty) continue;
    final List<String> row = _parseCsvRow(line);
    if (row.length < 5) continue;

    final String language = row[0].trim();
    if (language.isEmpty || language.toLowerCase() == 'language' || language.toUpperCase() == 'SUM') continue;

    final int? blank = int.tryParse(row[row.length - 3].trim());
    final int? comments = int.tryParse(row[row.length - 2].trim());
    final int? code = int.tryParse(row[row.length - 1].trim());
    if (blank == null || comments == null || code == null) continue;

    final String filePath = _normalizeProjectPath(args.folder, row.sublist(1, row.length - 3).join(','));
    if (filePath.isEmpty) continue;
    if (!_matchesProjectFilters(args.folder, filePath, args.included, args.excluded)) continue;

    final String fileName = filePath.split(r'\').last;
    final String fileExtension =
        fileName.contains('.') ? fileName.split('.').last.toLowerCase() : language.toLowerCase();
    final TotalCode total = TotalCode()
      ..empty = blank
      ..comments = comments
      ..code = code
      ..lines = blank + comments + code;

    try {
      final File file = File('${args.folder}\\$filePath');
      if (file.existsSync()) {
        total.characters = file.readAsLinesSync().fold<int>(0, (int sum, String line) => sum + line.trim().length);
      }
    } catch (_) {}

    projectFiles.add(ProjectFile(name: fileName, path: filePath, ext: fileExtension, total: total));
  }

  projectFiles.sort((ProjectFile a, ProjectFile b) => b.total.lines.compareTo(a.total.lines));

  int totalComments = 0;
  int totalLines = 0;
  int totalCode = 0;
  int totalEmpty = 0;
  int totalChars = 0;
  final Map<String, int> exts = <String, int>{};

  for (final ProjectFile file in projectFiles) {
    totalComments += file.total.comments;
    totalLines += file.total.lines;
    totalCode += file.total.code;
    totalEmpty += file.total.empty;
    totalChars += file.total.characters;
    exts[file.ext] = (exts[file.ext] ?? 0) + file.total.lines;
  }

  final List<MapEntry<String, int>> extsList = exts.entries.toList();
  extsList.sort((MapEntry<String, int> a, MapEntry<String, int> b) => b.value.compareTo(a.value));

  return ProjectAnalysisResult(
    files: projectFiles,
    totalLines: totalLines,
    totalCode: totalCode,
    totalComments: totalComments,
    totalEmpty: totalEmpty,
    totalNonCode: 0,
    totalChars: totalChars,
    programmingLanguages:
        extsList.map((MapEntry<String, int> entry) => <String>[entry.key, entry.value.toString()]).toList(),
  );
}

Future<ProcessResult> _runCloc(String folder, List<String> arguments) async {
  final List<String> candidates = <String>[];

  try {
    final ProcessResult whereResult = await Process.run('where.exe', <String>['cloc']);
    if (whereResult.exitCode == 0) {
      candidates.addAll(whereResult.stdout
          .toString()
          .split(RegExp(r'\r?\n'))
          .map((String path) => path.trim())
          .where((String path) => path.isNotEmpty));
    }
  } catch (_) {}

  candidates.add('cloc');

  Object? lastError;
  ProcessResult? lastResult;
  for (final String executable in candidates) {
    try {
      final bool needsShell = executable.toLowerCase().endsWith('.cmd') || executable.toLowerCase() == 'cloc';
      final ProcessResult result = await Process.run(
        executable,
        arguments,
        runInShell: needsShell,
      );
      if (result.exitCode == 0) return result;
      lastResult = result;
    } catch (e) {
      lastError = e;
    }
  }

  if (lastResult != null) return lastResult;
  throw Exception('Unable to start cloc for "$folder": $lastError');
}

// -----------------------------------------
// ISOLATE FUNCTION
// -----------------------------------------
Future<ProjectAnalysisResult> analyzeProject(ProjectAnalysisArgs args) async {
  if (args.useCloc) return _analyzeProjectWithCloc(args);

  final File gitignoreFile = File("${args.folder}\\.gitignore");
  final List<String> gitIgnore = <String>[];
  if (args.useGitIgnore && gitignoreFile.existsSync()) {
    try {
      final List<String> lines = gitignoreFile.readAsLinesSync();
      for (String line in lines) {
        if (line.isEmpty) continue;
        line = line.trim();
        if (line.startsWith("#")) continue;
        line = line.replaceAll(RegExp(r'#.*?$'), '').trim();
        line = line.replaceAll('**', '*');
        if (line.startsWith("*")) {
          if (!line.endsWith("/")) line += "/";
          line = line.substring(1);
        } else if (!line.startsWith('/')) {
          line = "/$line";
        }
        line = line.replaceAll('.', r'\.');
        line = line.replaceAll('*', '.*');
        line = line.replaceAll('/', r'\\');
        try {
          RegExp(line).hasMatch("test");
          gitIgnore.add(line);
        } catch (_) {}
      }
    } catch (_) {}
  }

  final List<String> allFiles = <String>[];
  try {
    final List<FileSystemEntity> stream = Directory(args.folder).listSync(recursive: true, followLinks: false);
    for (final FileSystemEntity entity in stream) {
      if (entity is! File) continue;
      bool add = true;
      for (final String gitLine in gitIgnore) {
        if (RegExp(gitLine).hasMatch(entity.path)) {
          add = false;
          break;
        }
      }
      if (add) {
        allFiles.add(entity.path);
      }
    }
  } catch (_) {}

  final List<String> included = args.included.isNotEmpty ? args.included.split(';') : <String>[];
  final List<String> excluded = args.excluded.isNotEmpty ? args.excluded.split(';') : <String>[];
  final List<String> loadedFiles = <String>[];

  for (String file in allFiles) {
    final String fileDirectory = Directory(file).parent.path;
    final String fileName = file.replaceAll("$fileDirectory\\", "");
    final String lowerName = fileName.toLowerCase();

    if (const <String>["svg", "lock", "png", "jpg", "jpeg", "gif", "ico", "exe", "dll", "bin"]
        .any((String ext) => lowerName.endsWith(".$ext"))) {
      continue;
    }
    if (!fileName.contains('.')) continue;

    bool skip = false;
    for (String exclude in excluded) {
      if (exclude.isEmpty) continue;
      String testExclude = exclude;
      if (testExclude.startsWith('^')) {
        testExclude = testExclude.substring(1);
        if (file.contains(RegExp(r"\\" + testExclude + r"[^\\]*\\", caseSensitive: false))) {
          skip = true;
          break;
        }
      } else if (testExclude.startsWith("/") || testExclude.startsWith(r"\\")) {
        testExclude = testExclude.substring(testExclude.startsWith("/") ? 1 : 2);
        if (file
            .replaceFirst(args.folder, '')
            .contains(RegExp(r"^\\" + testExclude + r"[^\\]*\\", caseSensitive: false))) {
          skip = true;
          break;
        }
      } else if (file.contains(RegExp(r"[^\\]" + testExclude + r"[^\\]*\\", caseSensitive: false))) {
        skip = true;
        break;
      } else {
        if (RegExp(testExclude, caseSensitive: false).hasMatch(file)) {
          skip = true;
          break;
        }
      }
    }
    if (skip) continue;

    if (included.isNotEmpty) {
      skip = true;
      for (String include in included) {
        if (include.isEmpty) continue;
        if (fileName.contains(RegExp("$include\$", caseSensitive: false))) {
          skip = false;
          break;
        }
      }
      if (skip) continue;
    }

    loadedFiles.add(file);
  }

  List<ProjectFile> projectFiles = <ProjectFile>[];
  int totalComments = 0;
  int totalLines = 0;
  int totalCode = 0;
  int totalEmpty = 0;
  int totalNonCode = 0;
  int totalChars = 0;

  for (String file in loadedFiles) {
    List<String> fileLines;
    try {
      fileLines = File(file).readAsLinesSync();
    } catch (_) {
      continue;
    }
    if (fileLines.isEmpty) continue;

    final String filePath = file.replaceFirst("${args.folder}\\", "");
    final String fileName = filePath.split(r'\').last;
    final String fileExtension = fileName.contains('.') ? fileName.split('.').last.toLowerCase() : "txt";

    final TotalCode total = TotalCode();
    total.lines = fileLines.length;

    bool inMultiComment = false;
    String multiStart = "/*";
    String multiEnd = "*/";
    String singleComment = "//";

    if (multiLineComment.containsKey(fileExtension)) {
      multiStart = multiLineComment[fileExtension]!.multiCommentStart;
      multiEnd = multiLineComment[fileExtension]!.multiCommentEnd;
    }

    if (const <String>["py", "ps1", "pyi", "pyc", "pyd", "pyo", "pyw", "pyz", "rb", "r", "yaml", "yml", "toml"]
        .contains(fileExtension)) {
      singleComment = "#";
    }

    for (String line in fileLines) {
      final String trimmed = line.trim();
      total.characters += trimmed.length;

      if (inMultiComment) {
        total.comments++;
        if (trimmed.contains(multiEnd)) inMultiComment = false;
      } else if (trimmed.startsWith(multiStart)) {
        total.comments++;
        if (!trimmed.contains(multiEnd)) inMultiComment = true;
      } else if (trimmed.startsWith(singleComment)) {
        total.comments++;
      } else if (trimmed.isEmpty) {
        total.empty++;
      } else if (!RegExp(r'\w').hasMatch(trimmed)) {
        total.nonCode++;
      } else {
        total.code++;
      }
    }

    int categorized = total.code + total.comments + total.nonCode + total.empty;
    if (categorized < total.lines) {
      total.empty += (total.lines - categorized);
    }

    projectFiles.add(ProjectFile(name: fileName, path: filePath, ext: fileExtension, total: total));
  }

  projectFiles.sort((ProjectFile a, ProjectFile b) => b.total.lines.compareTo(a.total.lines));

  for (final ProjectFile file in projectFiles) {
    totalComments += file.total.comments;
    totalLines += file.total.lines;
    totalCode += file.total.code;
    totalEmpty += file.total.empty;
    totalNonCode += file.total.nonCode;
    totalChars += file.total.characters;
  }

  Map<String, int> exts = <String, int>{};
  for (final ProjectFile file in projectFiles) {
    if (!exts.containsKey(file.ext)) {
      exts[file.ext] = file.total.lines;
    } else {
      exts[file.ext] = exts[file.ext]! + file.total.lines;
    }
  }

  final List<MapEntry<String, int>> extsList = exts.entries.toList();
  extsList.sort((MapEntry<String, int> a, MapEntry<String, int> b) => b.value.compareTo(a.value));
  List<List<String>> programmingLanguages =
      extsList.map((MapEntry<String, int> entry) => <String>[entry.key, entry.value.toString()]).toList();

  return ProjectAnalysisResult(
    files: projectFiles,
    totalLines: totalLines,
    totalCode: totalCode,
    totalComments: totalComments,
    totalEmpty: totalEmpty,
    totalNonCode: totalNonCode,
    totalChars: totalChars,
    programmingLanguages: programmingLanguages,
  );
}
