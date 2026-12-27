import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../logic/error_handler.dart';
import '../../models/classes/saved_maps.dart';
import '../../models/util/cli_command.dart';
import '../../models/win32/process_control.dart';
import 'cli_output_buffer.dart';

// Commands from the CLI Book that run inside Tabame instead of in a terminal
// window: each is a hidden PowerShell process whose output streams into a
// session the QuickMenu panel and the `cli ` launcher workspace show.

enum CliSessionStatus { starting, running, stopping, exited, failed }

class CliSession extends ChangeNotifier {
  CliSession._({
    required this.id,
    required this.title,
    required this.command,
    required this.folder,
    this.bookKey,
    this.bookValue,
  });

  final int id;
  final String title;

  /// The command as it runs, placeholders filled in.
  final String command;
  final String folder;

  /// The saved command this session came from, if any: its title and the
  /// command as saved, to find it in the CLI Book again.
  final String? bookKey;
  final String? bookValue;

  final CliOutputBuffer output = CliOutputBuffer();

  CliSessionStatus _status = CliSessionStatus.starting;
  CliSessionStatus get status => _status;

  int? _pid;
  int? get pid => _pid;

  int? _exitCode;
  int? get exitCode => _exitCode;

  DateTime? _startedAt;
  DateTime? get startedAt => _startedAt;

  DateTime? _endedAt;
  DateTime? get endedAt => _endedAt;

  /// Why the command could not start, when [status] is [CliSessionStatus.failed].
  String? _failure;
  String? get failure => _failure;

  /// The user stopped this run (rather than the command finishing by itself).
  bool _stopRequested = false;
  bool get stopRequested => _stopRequested;

  /// The run was ended without waiting for the command to shut down.
  bool _forced = false;
  bool get forced => _forced;

  int _runs = 0;
  int get runs => _runs;

  Process? _process;
  ProcessTreeJob? _job;
  Timer? _forceTimer;
  Timer? _notifyTimer;
  bool _restartAfterExit = false;
  bool _closeAfterExit = false;
  int _generation = 0;

  bool get isActive =>
      _status == CliSessionStatus.starting || _status == CliSessionStatus.running || _status == CliSessionStatus.stopping;

  bool get succeeded => _status == CliSessionStatus.exited && !_stopRequested && _exitCode == 0;

  /// Time since the run started, until it ended.
  Duration get elapsed {
    final DateTime? started = _startedAt;
    if (started == null) return Duration.zero;
    return (_endedAt ?? DateTime.now()).difference(started);
  }

  /// A short status: Running, Stopping, Stopped, Exited 0, Failed.
  String get statusLabel => switch (_status) {
        CliSessionStatus.starting => 'Starting',
        CliSessionStatus.running => 'Running',
        CliSessionStatus.stopping => 'Stopping',
        CliSessionStatus.failed => 'Failed',
        CliSessionStatus.exited => _stopRequested ? 'Stopped' : 'Exited ${_exitCode ?? '?'}',
      };

  bool belongsTo(CliBookItem item) => bookKey == item.key && bookValue == item.value;

  void _setStatus(CliSessionStatus status) {
    _status = status;
    _notifyTimer?.cancel();
    _notifyTimer = null;
    notifyListeners();
  }

  /// Output notifies at most every 60 ms, however chatty the command is.
  void _outputChanged() {
    _notifyTimer ??= Timer(const Duration(milliseconds: 60), () {
      _notifyTimer = null;
      notifyListeners();
    });
  }

  /// Detaches a removed session. It is not disposed: a view may still hold it
  /// for a frame.
  void _retire() {
    _generation++;
    _forceTimer?.cancel();
    _notifyTimer?.cancel();
    _forceTimer = null;
    _notifyTimer = null;
  }
}

/// What the `cli ` workspace should show when it opens next.
class CliRevealRequest {
  const CliRevealRequest({this.sessionId, this.bookKey, this.bookValue});

  final int? sessionId;
  final String? bookKey;
  final String? bookValue;
}

class CliSessionService extends ChangeNotifier {
  CliSessionService._();

  static final CliSessionService instance = CliSessionService._();

  /// Finished sessions beyond this many are dropped, oldest first.
  static const int maxSessions = 20;

  /// How long a command may take to shut down after Ctrl+C before it is ended.
  static Duration stopGracePeriod = const Duration(seconds: 5);

  final List<CliSession> _sessions = <CliSession>[];
  int _nextId = 1;

  /// Sessions in the order they were created.
  List<CliSession> get sessions => List<CliSession>.unmodifiable(_sessions);

  /// How many sessions are running, for badges.
  final ValueNotifier<int> activeCount = ValueNotifier<int>(0);

  CliSession? byId(int id) {
    for (final CliSession session in _sessions) {
      if (session.id == id) return session;
    }
    return null;
  }

  List<CliSession> sessionsFor(CliBookItem item) =>
      _sessions.where((CliSession session) => session.belongsTo(item)).toList();

  // ── Reveal requests ──────────────────────────────────────────────────────

  CliRevealRequest? _reveal;

  /// Bumped when something asks the `cli ` workspace to show a session or command.
  final ValueNotifier<int> revealVersion = ValueNotifier<int>(0);

  void reveal({CliSession? session, CliBookItem? item}) {
    _reveal = CliRevealRequest(sessionId: session?.id, bookKey: item?.key, bookValue: item?.value);
    revealVersion.value++;
  }

  CliRevealRequest? takeReveal() {
    final CliRevealRequest? request = _reveal;
    _reveal = null;
    return request;
  }

  // ── Running ──────────────────────────────────────────────────────────────

  /// Runs [command] in [folder] (the home folder when empty). When the same
  /// command already has a session in that folder, that session is returned:
  /// still running, or started again if it had finished.
  CliSession run(String command, {String folder = '', String? title, CliBookItem? item}) {
    final String runFolder = normalizeCliFolder(folder.trim().isEmpty ? cliHomeFolder() : folder);
    for (final CliSession existing in _sessions) {
      if (existing.command == command && sameCliFolder(existing.folder, runFolder)) {
        if (!existing.isActive) unawaited(_start(existing));
        return existing;
      }
    }
    final CliSession session = CliSession._(
      id: _nextId++,
      title: (title ?? '').trim().isNotEmpty ? title!.trim() : _titleFor(command),
      command: command,
      folder: runFolder,
      bookKey: item?.key,
      bookValue: item?.value,
    );
    _sessions.add(session);
    _trim();
    unawaited(_start(session));
    notifyListeners();
    return session;
  }

  /// Asks the command to stop with Ctrl+C, the way a terminal would, and ends
  /// it after [stopGracePeriod] if it is still running. Stopping a session that
  /// is already stopping ends it at once.
  void stop(CliSession session) {
    if (!session.isActive) return;
    if (session._status == CliSessionStatus.stopping) {
      _forceStop(session);
      return;
    }
    session._stopRequested = true;
    session._setStatus(CliSessionStatus.stopping);
    _changed();
    final Process? process = session._process;
    if (process == null) return; // Still starting: stopped as soon as it has started.
    if (!ConsoleInterrupt.send(process.pid)) {
      _forceStop(session);
      return;
    }
    session.output.addLine('^C', CliLineKind.system);
    session._forceTimer?.cancel();
    session._forceTimer = Timer(stopGracePeriod, () {
      if (session.isActive) _forceStop(session);
    });
  }

  /// Ends the command and everything it started, without waiting.
  void forceStop(CliSession session) {
    if (!session.isActive) return;
    session._stopRequested = true;
    if (session._status != CliSessionStatus.stopping) session._setStatus(CliSessionStatus.stopping);
    _forceStop(session);
  }

  /// Runs the session's command again; a running one is stopped first.
  void restart(CliSession session) {
    if (session.isActive) {
      session._restartAfterExit = true;
      stop(session);
      return;
    }
    unawaited(_start(session));
  }

  /// Removes the session. A running one is stopped first and removed once it ends.
  void close(CliSession session) {
    if (session.isActive) {
      session._closeAfterExit = true;
      stop(session);
      return;
    }
    _remove(session);
  }

  void clearOutput(CliSession session) {
    session.output.clear();
    session.notifyListeners();
  }

  /// Types [text] and Enter into the running command.
  bool sendInput(CliSession session, String text) {
    final Process? process = session._process;
    if (process == null || !session.isActive) return false;
    session.output.addLine(text, CliLineKind.input);
    session._outputChanged();
    try {
      process.stdin.add(utf8.encode('$text\r\n'));
    } catch (_) {
      return false;
    }
    return true;
  }

  /// Ends every running session, e.g. before Tabame restarts.
  void stopAll() {
    for (final CliSession session in List<CliSession>.of(_sessions)) {
      forceStop(session);
    }
  }

  // ── Internals ────────────────────────────────────────────────────────────

  static String _titleFor(String command) {
    final String firstLine = command.trim().split(RegExp(r'\r?\n')).first.trim();
    return firstLine.length > 48 ? '${firstLine.substring(0, 47)}…' : firstLine;
  }

  static String get _powerShell {
    final String root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final String path = '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    return File(path).existsSync() ? path : 'powershell.exe';
  }

  /// Runs the command from an environment variable, so no quoting can break
  /// it. Output is UTF-8, PATH is read again (tools installed after Tabame
  /// started are found), and the exit code follows the command: its native
  /// exit code, or 1 when PowerShell reported an error.
  static const String _wrapperScript = r'''
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch {}
try { [Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false) } catch {}
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$__seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$env:Path = ((@([Environment]::GetEnvironmentVariable('Path', 'Machine'), [Environment]::GetEnvironmentVariable('Path', 'User'), $env:Path) -join ';').Split(';') | Where-Object { $_ -and $__seen.Add($_.TrimEnd('\')) }) -join ';'
Remove-Variable __seen
$__cmd = $env:TABAME_CLI_COMMAND
Remove-Item Env:TABAME_CLI_COMMAND -ErrorAction SilentlyContinue
$global:LASTEXITCODE = 0
$__errors = $Error.Count
. ([ScriptBlock]::Create($__cmd))
$__code = $global:LASTEXITCODE
if ($__code) { exit $__code } elseif ($Error.Count -gt $__errors) { exit 1 } else { exit 0 }
''';

  Future<void> _start(CliSession session) async {
    final int generation = ++session._generation;
    session._runs++;
    session._exitCode = null;
    session._failure = null;
    session._endedAt = null;
    session._stopRequested = false;
    session._forced = false;
    session._restartAfterExit = false;
    session._pid = null;
    session._startedAt = DateTime.now();
    if (session._runs > 1 && !session.output.isEmpty) session.output.addLine('', CliLineKind.system);
    session.output.addLine(
      session._runs > 1 ? '▶ Run ${session._runs} · ${_clock(session._startedAt!)}' : '▶ ${_clock(session._startedAt!)}',
      CliLineKind.system,
    );
    session._setStatus(CliSessionStatus.starting);
    _changed();

    if (!Directory(session.folder).existsSync()) {
      _fail(session, 'Folder not found: ${session.folder}');
      return;
    }

    // A process started while Tabame ignores Ctrl+C (just after stopping
    // another session) would ignore Ctrl+C for good.
    await ConsoleInterrupt.settled;
    if (generation != session._generation) return;

    final Process process;
    try {
      process = await Process.start(
        _powerShell,
        <String>['-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-OutputFormat', 'Text', '-Command', _wrapperScript],
        workingDirectory: session.folder,
        environment: <String, String>{
          'TABAME_CLI_COMMAND': session.command,
          'PYTHONUNBUFFERED': '1',
          'PYTHONIOENCODING': 'utf-8',
          'PYTHONUTF8': '1',
        },
      );
    } catch (error, stack) {
      ErrorLogger.log('CliSessionService', 'Could not start "${session.command}": $error', stack);
      _fail(session, 'Could not start PowerShell: $error');
      return;
    }

    session._process = process;
    session._pid = process.pid;
    session._job = ProcessTreeJob.adopt(process.pid);
    unawaited(process.stdin.done.then((_) {}, onError: (Object _) {}));
    if (session._status == CliSessionStatus.starting) session._setStatus(CliSessionStatus.running);
    _changed();

    final Completer<void> stdoutDone = Completer<void>();
    final Completer<void> stderrDone = Completer<void>();
    process.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen(
      (String text) {
        session.output.write(text);
        session._outputChanged();
        // `cmd` asks before ending a batch file on Ctrl+C; answer for the user.
        if (session._status == CliSessionStatus.stopping && text.contains('(Y/N)?')) {
          try {
            process.stdin.add(utf8.encode('Y\r\n'));
          } catch (_) {}
        }
      },
      onDone: stdoutDone.complete,
      onError: (Object _) {},
      cancelOnError: false,
    );
    process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(
      (String text) {
        session.output.write(text, kind: CliLineKind.error);
        session._outputChanged();
      },
      onDone: stderrDone.complete,
      onError: (Object _) {},
      cancelOnError: false,
    );

    // Stopped while PowerShell was starting.
    if (session._stopRequested) {
      if (session._forced) {
        _forceStop(session);
      } else {
        session._status = CliSessionStatus.running;
        stop(session);
      }
    }

    final int code = await process.exitCode;
    // Let the last output arrive. Something the command left running may hold
    // the pipes open, so do not wait for them for long.
    await Future.wait(<Future<void>>[stdoutDone.future, stderrDone.future])
        .timeout(const Duration(milliseconds: 1500), onTimeout: () => <void>[]);
    if (generation != session._generation) return;
    _finished(session, code);
  }

  void _finished(CliSession session, int code) {
    session._forceTimer?.cancel();
    session._forceTimer = null;
    final ProcessTreeJob? job = session._job;
    session._job = null;
    if (job != null) {
      // After a stop, nothing the command started may linger (a dev server
      // child still holding its port). After a normal exit, what it opened on
      // purpose (an editor, a browser) stays open.
      if (session._stopRequested) job.terminate();
      job.release();
    }
    session._process = null;
    session._exitCode = code;
    session._endedAt = DateTime.now();
    session.output.flush();
    final String took = formatCliDuration(session.elapsed);
    session.output.addLine(
      session._stopRequested
          ? (session._forced ? '■ Ended after $took' : '■ Stopped after $took')
          : '■ Exited with code $code after $took',
      CliLineKind.system,
    );
    session._setStatus(CliSessionStatus.exited);
    _changed();

    if (session._closeAfterExit) {
      _remove(session);
    } else if (session._restartAfterExit) {
      unawaited(_start(session));
    }
  }

  void _fail(CliSession session, String message) {
    session._failure = message;
    session._endedAt = DateTime.now();
    session.output.addLine('✕ $message', CliLineKind.system);
    session._setStatus(CliSessionStatus.failed);
    _changed();
    if (session._closeAfterExit) _remove(session);
  }

  void _forceStop(CliSession session) {
    session._forced = true;
    session._stopRequested = true;
    final Process? process = session._process;
    if (process == null) {
      // Not started yet: the start sees the stop request and ends it.
      return;
    }
    if (session._job?.terminate() ?? false) return;
    // No job object: end the tree by parent id, then PowerShell itself.
    unawaited(Process.run('taskkill', <String>['/PID', '${process.pid}', '/T', '/F'])
        .then((_) {}, onError: (Object _) {})
        .whenComplete(process.kill));
  }

  void _remove(CliSession session) {
    if (!_sessions.remove(session)) return;
    session._retire();
    _changed();
  }

  void _trim() {
    while (_sessions.length > maxSessions) {
      final int index = _sessions.indexWhere((CliSession session) => !session.isActive);
      if (index < 0) return;
      _sessions.removeAt(index)._retire();
    }
  }

  void _changed() {
    activeCount.value = _sessions.where((CliSession session) => session.isActive).length;
    notifyListeners();
  }

  static String _clock(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:${time.second.toString().padLeft(2, '0')}';
}

/// `850ms`, `12s`, `3m 05s`, `1h 02m`.
String formatCliDuration(Duration duration) {
  if (duration.inSeconds < 1) return '${duration.inMilliseconds}ms';
  if (duration.inMinutes < 1) return '${duration.inSeconds}s';
  if (duration.inHours < 1) return '${duration.inMinutes}m ${(duration.inSeconds % 60).toString().padLeft(2, '0')}s';
  return '${duration.inHours}h ${(duration.inMinutes % 60).toString().padLeft(2, '0')}m';
}
