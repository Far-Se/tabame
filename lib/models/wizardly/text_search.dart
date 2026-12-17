import 'dart:io';

// Text search behind Wizardly's Search Text, shared by the Interface page and
// the Launcher workspace.

/// One match inside a file: its 1-based position and the lines around it.
class TextOccurrence {
  TextOccurrence({required this.line, required this.col, required this.lines});

  int line;
  int col;

  /// The matched line with up to one line of context on each side.
  List<String> lines;

  @override
  String toString() => 'TextOccurrence(line: $line, col: $col, lines: $lines)';
}

class TextSearchOptions {
  const TextSearchOptions({
    required this.pattern,
    this.useRegex = false,
    this.dotAll = false,
    this.caseSensitive = false,
    this.wholeWord = false,
  });

  final String pattern;
  final bool useRegex;
  final bool dotAll;
  final bool caseSensitive;
  final bool wholeWord;

  /// Throws a [FormatException] when [useRegex] is set and [pattern] is invalid.
  RegExp buildRegex() {
    String source = useRegex ? pattern : RegExp.escape(pattern);
    if (wholeWord) source = '\\b$source\\b';
    return RegExp(source, caseSensitive: caseSensitive, dotAll: dotAll, multiLine: true);
  }
}

/// Splits a `;`-separated filter setting into its non-empty parts.
List<String> splitTextSearchFilter(String setting) =>
    setting.split(';').map((String part) => part.trim()).where((String part) => part.isNotEmpty).toList();

/// Whether [path] passes the included-extension and excluded-path filters.
/// Files without an extension are skipped, as they usually are binaries.
bool textSearchAccepts(String path, List<String> included, List<String> excluded) {
  final String fileName = path.split(Platform.pathSeparator).last;
  if (!fileName.contains('.')) return false;
  final String lowerPath = path.toLowerCase();
  for (final String exclude in excluded) {
    if (lowerPath.contains(exclude.toLowerCase())) return false;
  }
  if (included.isEmpty) return true;
  final String lowerName = fileName.toLowerCase();
  return included.any((String include) => lowerName.endsWith(include.toLowerCase()));
}

/// Finds up to [maxMatches] matches of [regex] in [content].
List<TextOccurrence> findTextOccurrences(String content, RegExp regex, {int maxMatches = 500}) {
  final List<TextOccurrence> output = <TextOccurrence>[];
  if (content.isEmpty) return output;
  final List<String> lines = content.split('\n');
  final List<int> lineStarts = List<int>.filled(lines.length, 0);
  int offset = 0;
  for (int i = 0; i < lines.length; i++) {
    lineStarts[i] = offset;
    offset += lines[i].length + 1;
  }
  for (final RegExpMatch match in regex.allMatches(content)) {
    // Binary search for the last line that starts at or before the match.
    int low = 0;
    int high = lines.length - 1;
    while (low < high) {
      final int mid = (low + high + 1) >> 1;
      if (lineStarts[mid] <= match.start) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    output.add(TextOccurrence(
      line: low + 1,
      col: match.start - lineStarts[low] + 1,
      lines: <String>[
        if (low > 0) lines[low - 1],
        lines[low],
        if (low < lines.length - 1) lines[low + 1],
      ],
    ));
    if (output.length >= maxMatches) break;
  }
  return output;
}

/// Reads [path] as text and finds matches of [regex]; unreadable or binary
/// files yield no matches.
Future<List<TextOccurrence>> searchFileForText(String path, RegExp regex, {int maxMatches = 500}) async {
  try {
    final String content = await File(path).readAsString();
    return findTextOccurrences(content, regex, maxMatches: maxMatches);
  } catch (_) {
    return <TextOccurrence>[];
  }
}
