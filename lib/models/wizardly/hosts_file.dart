import 'dart:io';

import '../../platform/windows/win32_api.dart';
import '../win32/win_utils.dart';

// The Windows hosts file behind Wizardly's Hosts Editor, shared by the
// Interface page and the Launcher workspace.

enum HostsAccess {
  /// The file cannot be read.
  none,

  /// The file can be read but not saved; Tabame needs administrator rights.
  readOnly,
  readWrite,
}

/// One address mapping, enabled or commented out with `#`.
class HostsEntry {
  HostsEntry({required this.enabled, required this.address, required this.hosts, this.comment = ''});

  bool enabled;
  String address;

  /// One or more host names separated by spaces.
  String hosts;
  String comment;

  static final RegExp _address = RegExp(r'^(?:[0-9]{1,3}(?:\.[0-9]{1,3}){3}|[0-9a-fA-F]*:[0-9a-fA-F:.%]*)$');
  static final RegExp _hostName = RegExp(r'^[\w.\-]+$');

  /// Parses an entry line such as `# 127.0.0.1 example.com  # note`; returns
  /// null for blank lines and prose comments.
  static HostsEntry? parse(String line) {
    String text = line.trim();
    if (text.isEmpty) return null;
    final bool enabled = !text.startsWith('#');
    if (!enabled) text = text.replaceFirst(RegExp(r'^#+\s*'), '');
    String comment = '';
    final int hash = text.indexOf('#');
    if (hash >= 0) {
      comment = text.substring(hash + 1).trim();
      text = text.substring(0, hash).trim();
    }
    final List<String> tokens = text.split(RegExp(r'\s+')).where((String token) => token.isNotEmpty).toList();
    if (tokens.length < 2 || !_address.hasMatch(tokens.first)) return null;
    final List<String> hosts = tokens.sublist(1);
    if (!hosts.every(_hostName.hasMatch)) return null;
    return HostsEntry(enabled: enabled, address: tokens.first, hosts: hosts.join(' '), comment: comment);
  }

  static bool isValidAddress(String value) => _address.hasMatch(value.trim());
  static bool isValidHosts(String value) {
    final List<String> hosts = value.trim().split(RegExp(r'\s+')).where((String h) => h.isNotEmpty).toList();
    return hosts.isNotEmpty && hosts.every(_hostName.hasMatch);
  }

  String toLine() {
    final StringBuffer line = StringBuffer();
    if (!enabled) line.write('# ');
    line.write('${address.trim()}\t${hosts.trim()}');
    if (comment.trim().isNotEmpty) line.write('\t# ${comment.trim()}');
    return line.toString();
  }

  HostsEntry copy() => HostsEntry(enabled: enabled, address: address, hosts: hosts, comment: comment);
}

class HostsFile {
  HostsFile._();

  static String get path => '${WinUtils.getKnownFolder(FOLDERID_System)}\\drivers\\etc\\hosts';

  /// Checks read and write access without changing the file.
  static HostsAccess probe() {
    final File file = File(path);
    try {
      file.readAsBytesSync();
    } catch (_) {
      return HostsAccess.none;
    }
    try {
      file.openSync(mode: FileMode.append).closeSync();
      return HostsAccess.readWrite;
    } catch (_) {
      return HostsAccess.readOnly;
    }
  }

  static Future<List<String>> readLines() async {
    try {
      return await File(path).readAsLines();
    } on FileSystemException {
      return <String>[];
    }
  }

  /// Saves [lines] with Windows line endings, dropping trailing blank lines.
  static Future<void> writeLines(List<String> lines) async {
    final List<String> output = List<String>.of(lines);
    while (output.isNotEmpty && output.last.trim().isEmpty) {
      output.removeLast();
    }
    await File(path).writeAsString('${output.join('\r\n')}\r\n', flush: true);
  }
}
