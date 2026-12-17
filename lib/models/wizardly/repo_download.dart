import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:zip_flutter/zip_flutter.dart';

import '../../platform/app_paths.dart';

// Downloads a GitHub or GitLab repository as a zip archive so Project Overview
// can count its lines without git being installed.

/// A repository named by a GitHub or GitLab link.
class RepoSource {
  const RepoSource({required this.host, required this.path, this.branch});

  /// `github.com` or `gitlab.com`.
  final String host;

  /// `owner/repo`, or `group/subgroup/repo` on GitLab.
  final String path;

  /// The branch named in the link, if any.
  final String? branch;

  String get name => path.split('/').last;

  String get hostLabel => host == 'gitlab.com' ? 'GitLab' : 'GitHub';

  /// The folder, under [repoDownloadsDirectory], the repository extracts to.
  String get folderName => '${host.split('.').first}__${path.replaceAll('/', '__')}${branch == null ? '' : '@$branch'}'
      .replaceAll(RegExp(r'[^A-Za-z0-9._@-]'), '_');

  /// Archive links to try in order: the named branch, or the default branch
  /// (`HEAD`) followed by the usual default branch names.
  List<Uri> get archiveUrls {
    final List<String> refs = branch == null ? <String>['HEAD', 'main', 'master'] : <String>[branch!];
    return <Uri>[
      for (final String ref in refs)
        if (host == 'gitlab.com')
          Uri.https(host, '/$path/-/archive/$ref/$name-${ref.replaceAll('/', '-')}.zip')
        else if (ref == 'HEAD')
          Uri.https(host, '/$path/archive/HEAD.zip')
        else
          Uri.https(host, '/$path/archive/refs/heads/$ref.zip'),
    ];
  }

  @override
  String toString() => '$hostLabel $path${branch == null ? '' : ' ($branch)'}';
}

final RegExp _repoLinkPattern = RegExp(
  r'^(?:(?:https?://)?(?:www\.)?|git@)(github\.com|gitlab\.com)[/:]([^\s?#]+?)(?:\.git)?/?(?:[?#].*)?$',
  caseSensitive: false,
);

/// Parses links like `https://github.com/owner/repo`, `github.com/owner/repo.git`,
/// `git@github.com:owner/repo.git`, `…/tree/dev` or GitLab's `…/-/tree/dev`.
/// Returns null for anything else.
RepoSource? parseRepoLink(String text) {
  final RegExpMatch? match = _repoLinkPattern.firstMatch(text.trim());
  if (match == null) return null;
  final String host = match.group(1)!.toLowerCase();
  List<String> segments = match.group(2)!.split('/').where((String part) => part.isNotEmpty).toList();
  String? branch;
  final int marker = host == 'gitlab.com' ? segments.indexOf('-') : -1;
  if (marker >= 0) {
    if (marker + 2 < segments.length && segments[marker + 1] == 'tree') branch = segments[marker + 2];
    segments = segments.sublist(0, marker);
  } else if (host == 'github.com') {
    if (segments.length > 3 && segments[2] == 'tree') branch = segments[3];
    segments = segments.take(2).toList();
  }
  if (segments.length < 2) return null;
  final bool valid = segments.every((String part) => RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(part) && part != '..');
  if (!valid) return null;
  if (branch != null && !RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(branch)) branch = null;
  return RepoSource(host: host, path: segments.join('/'), branch: branch);
}

/// Where downloaded repositories live (shared with the Interface page).
String get repoDownloadsDirectory => AppPaths.currentPath('projectOverview');

/// A downloaded repository folder.
class DownloadedRepo {
  const DownloadedRepo(this.path, this.label);

  final String path;

  /// `owner/repo` for downloads made here; the folder name for older ones.
  final String label;
}

List<DownloadedRepo> listDownloadedRepos() {
  final Directory base = Directory(repoDownloadsDirectory);
  if (!base.existsSync()) return <DownloadedRepo>[];
  final List<DownloadedRepo> repos = <DownloadedRepo>[];
  for (final FileSystemEntity entity in base.listSync(followLinks: false)) {
    if (entity is! Directory) continue;
    final String folder = entity.path.split(Platform.pathSeparator).last;
    if (folder.endsWith('.partial')) continue;
    final List<String> parts = folder.split('__');
    repos.add(DownloadedRepo(entity.path, parts.length > 2 ? parts.skip(1).join('/') : folder));
  }
  repos.sort((DownloadedRepo a, DownloadedRepo b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
  return repos;
}

class RepoDownloadException implements Exception {
  const RepoDownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Downloads [source] and extracts it into its own folder, replacing an older
/// download of the same repository. Returns the folder.
///
/// [onProgress] receives short status texts.
Future<String> downloadRepo(RepoSource source, {void Function(String status)? onProgress, http.Client? client}) async {
  final Directory base = Directory(repoDownloadsDirectory);
  await base.create(recursive: true);
  final String target = '${base.path}${Platform.pathSeparator}${source.folderName}';
  final File archive = File('$target.zip');
  final http.Client httpClient = client ?? http.Client();
  try {
    int? lastStatus;
    bool downloaded = false;
    for (final Uri url in source.archiveUrls) {
      onProgress?.call('Connecting…');
      final http.StreamedResponse response =
          await httpClient.send(http.Request('GET', url)).timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        lastStatus = response.statusCode;
        await response.stream.drain<void>();
        continue;
      }
      final IOSink sink = archive.openWrite();
      int received = 0;
      int lastReport = 0;
      try {
        await for (final List<int> chunk in response.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (received - lastReport >= 256 * 1024) {
            lastReport = received;
            onProgress?.call('Downloading ${(received / 1024 / 1024).toStringAsFixed(1)} MB');
          }
        }
      } finally {
        await sink.close();
      }
      downloaded = true;
      break;
    }
    if (!downloaded) {
      throw RepoDownloadException(lastStatus == 404
          ? '$source was not found. Private repositories cannot be downloaded.'
          : 'Could not download $source (HTTP $lastStatus).');
    }

    onProgress?.call('Extracting…');
    final String partial = '$target.partial';
    final String? error = await compute(_extractRepoArchive, (archive.path, partial));
    if (error != null) throw RepoDownloadException(error);
    final Directory existing = Directory(target);
    if (await existing.exists()) await existing.delete(recursive: true);
    await Directory(partial).rename(target);
    return target;
  } on TimeoutException {
    throw RepoDownloadException('$source took too long to respond.');
  } on SocketException catch (error) {
    throw RepoDownloadException('No connection: ${error.message}');
  } finally {
    if (client == null) httpClient.close();
    if (await archive.exists()) await archive.delete();
    final Directory partial = Directory('$target.partial');
    if (await partial.exists()) await partial.delete(recursive: true);
  }
}

/// Extracts the archive at `$1` into `$2`, dropping the archive's top folder
/// (`repo-main/`). Returns an error message, or null on success.
String? _extractRepoArchive((String, String) job) {
  final (String zipPath, String destination) = job;
  final Directory root = Directory(destination);
  if (root.existsSync()) root.deleteSync(recursive: true);
  root.createSync(recursive: true);
  final ZipFile zip;
  try {
    zip = ZipFile.openRead(zipPath);
  } catch (_) {
    return 'The download is not a valid zip archive.';
  }
  try {
    int written = 0;
    for (final ZipEntry entry in zip.getAllEntries()) {
      final String? relative = repoArchiveEntryPath(entry.name);
      if (relative == null) continue;
      final String output = '$destination${Platform.pathSeparator}$relative';
      if (entry.isDir) {
        Directory(output).createSync(recursive: true);
      } else {
        File(output)
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(entry.read());
        written++;
      }
    }
    return written == 0 ? 'The repository archive is empty.' : null;
  } catch (error) {
    return 'Could not extract the archive: $error';
  } finally {
    zip.close();
  }
}

/// The path of an archive entry inside the repository, with the top folder
/// removed and Windows separators, or null for the top folder itself and for
/// names that would escape the destination.
@visibleForTesting
String? repoArchiveEntryPath(String entryName) {
  final List<String> parts =
      entryName.replaceAll('\\', '/').split('/').where((String part) => part.isNotEmpty).toList();
  if (parts.length < 2) return null;
  final List<String> inside = parts.sublist(1);
  if (inside.any((String part) => part == '..' || part == '.' || part.contains(':'))) return null;
  return inside.join(Platform.pathSeparator);
}
