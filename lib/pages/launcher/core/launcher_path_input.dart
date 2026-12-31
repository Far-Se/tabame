import 'dart:io';

/// Recognises a Windows path pasted into the launcher search field and turns
/// it into a clean, openable path.
///
/// Handles the shapes Explorer, terminals and source code hand out:
/// `C:\Users\me\file.txt`, `"C:\Users\me\file.txt"` (Copy as path),
/// `C:/Users/me`, escaped `C:\\Users\\me`, UNC `\\server\share\dir`,
/// `file:///C:/Users/me`, and `%USERPROFILE%\Desktop`.
///
/// [tryParseQuery] also accepts a recursive name filter after the path:
/// `E:\Projects ~issues` searches every folder under `E:\Projects` for
/// entries whose name contains `issues`.
class LauncherPathInput {
  const LauncherPathInput._();

  static final RegExp _drivePath = RegExp(r'^[A-Za-z]:(\\|$)');
  static final RegExp _uncPath = RegExp(r'^\\\\[^\\]+\\[^\\]+');
  static final RegExp _envVar = RegExp(r'%([A-Za-z_][A-Za-z0-9_()]*)%');
  static final RegExp _separators = RegExp(r'[\\/]+');
  static final RegExp _invalidChars = RegExp(r'[<>|?*"\r\n\t]');

  /// ` ~filter` at the end of the query. Whitespace before `~` keeps short
  /// names like `PROGRA~1` and files like `~$doc.docx` part of the path.
  static final RegExp _filterSuffix = RegExp(r'^(.*\S)\s+~([^~\\/]*)$', dotAll: true);

  /// Like [tryParse], but also splits off a trailing ` ~filter`. An empty
  /// filter (`C:\dir ~`) counts as no filter.
  static LauncherPathQuery? tryParseQuery(String query, {Map<String, String>? environment}) {
    final Match? match = _filterSuffix.firstMatch(query.trim());
    if (match != null) {
      final String? path = tryParse(match.group(1)!, environment: environment);
      if (path != null) {
        final String filter = match.group(2)!.trim();
        return LauncherPathQuery(path, filter.isEmpty ? null : filter);
      }
    }
    final String? path = tryParse(query, environment: environment);
    return path == null ? null : LauncherPathQuery(path, null);
  }

  /// Returns the normalized path when [query] looks like a pasted absolute
  /// path, or null when it is ordinary search text.
  static String? tryParse(String query, {Map<String, String>? environment}) {
    String text = query.trim();
    if (text.length < 2) return null;

    // Strip matching surrounding quotes (Explorer's "Copy as path").
    if (text.length >= 2 &&
        ((text.startsWith('"') && text.endsWith('"')) || (text.startsWith("'") && text.endsWith("'")))) {
      text = text.substring(1, text.length - 1).trim();
    }
    if (text.isEmpty) return null;

    if (text.toLowerCase().startsWith('file:')) {
      try {
        text = Uri.parse(text).toFilePath(windows: true);
      } catch (_) {
        return null;
      }
    }

    if (text.contains('%')) {
      final Map<String, String> env = environment ?? Platform.environment;
      String? lookup(String name) {
        final String? direct = env[name];
        if (direct != null) return direct;
        final String upper = name.toUpperCase();
        for (final MapEntry<String, String> entry in env.entries) {
          if (entry.key.toUpperCase() == upper) return entry.value;
        }
        return null;
      }

      text = text.replaceAllMapped(_envVar, (Match m) => lookup(m.group(1)!) ?? m.group(0)!);
    }

    // UNC paths keep their leading `\\`; everything else collapses repeated
    // separators (`\\`, `//`, mixed) into a single `\`.
    final bool isUnc = text.startsWith(r'\\') || text.startsWith('//');
    final String body = isUnc ? text.replaceFirst(RegExp(r'^[\\/]+'), '') : text;
    String path = body.replaceAll(_separators, r'\');
    if (isUnc) path = '\\\\$path';

    if (_drivePath.hasMatch(path)) {
      path = path[0].toUpperCase() + path.substring(1);
      if (path.length == 2) path = '$path\\';
    } else if (!_uncPath.hasMatch(path)) {
      return null;
    }

    // Anything Windows can't put in a path means this wasn't really a path
    // (the drive colon is the only colon allowed).
    if (_invalidChars.hasMatch(path)) return null;
    if (path.substring(2).contains(':')) return null;

    // Drop a trailing separator, but keep drive roots like `C:\`.
    while (path.length > 3 && path.endsWith(r'\')) {
      path = path.substring(0, path.length - 1);
    }
    return path;
  }
}

/// A pasted path plus an optional recursive name filter (` ~filter`).
class LauncherPathQuery {
  const LauncherPathQuery(this.path, this.filter);

  final String path;

  /// Text after ` ~`; null when the query only names a path.
  final String? filter;
}
