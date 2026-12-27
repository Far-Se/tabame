import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

// Process-tree control for commands Tabame runs itself (CLI Book sessions).
//
// `Process.kill` on Windows ends only the one process it started. A command
// such as `bun run dev` is a tree (powershell -> bun -> node ...), so each
// session lives in its own job object: the job can end the whole tree at
// once, and because it is created with kill-on-close, the tree also ends if
// Tabame exits or crashes instead of lingering on a port.

const int _jobObjectLimitKillOnJobClose = 0x00002000;

final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');

final int Function(int ctrlEvent, int processGroupId) _generateConsoleCtrlEvent = _kernel32
    .lookupFunction<Int32 Function(Uint32 ctrlEvent, Uint32 processGroupId), int Function(int, int)>(
        'GenerateConsoleCtrlEvent');

/// JOBOBJECT_BASIC_LIMIT_INFORMATION.
final class _JobBasicLimitInformation extends Struct {
  @Int64()
  external int perProcessUserTimeLimit;
  @Int64()
  external int perJobUserTimeLimit;
  @Uint32()
  external int limitFlags;
  @IntPtr()
  external int minimumWorkingSetSize;
  @IntPtr()
  external int maximumWorkingSetSize;
  @Uint32()
  external int activeProcessLimit;
  @IntPtr()
  external int affinity;
  @Uint32()
  external int priorityClass;
  @Uint32()
  external int schedulingClass;
}

/// IO_COUNTERS.
final class _IoCounters extends Struct {
  @Uint64()
  external int readOperationCount;
  @Uint64()
  external int writeOperationCount;
  @Uint64()
  external int otherOperationCount;
  @Uint64()
  external int readTransferCount;
  @Uint64()
  external int writeTransferCount;
  @Uint64()
  external int otherTransferCount;
}

/// JOBOBJECT_EXTENDED_LIMIT_INFORMATION.
final class _JobExtendedLimitInformation extends Struct {
  external _JobBasicLimitInformation basicLimitInformation;
  external _IoCounters ioInfo;
  @IntPtr()
  external int processMemoryLimit;
  @IntPtr()
  external int jobMemoryLimit;
  @IntPtr()
  external int peakProcessMemoryUsed;
  @IntPtr()
  external int peakJobMemoryUsed;
}

/// A job object holding one process tree.
class ProcessTreeJob {
  ProcessTreeJob._(this._handle);

  int _handle;

  bool get isOpen => _handle != 0;

  /// Moves [pid] into a new kill-on-close job. Processes it starts afterwards
  /// join the job too. Returns null when the job cannot be set up; the caller
  /// then falls back to `taskkill /T`.
  static ProcessTreeJob? adopt(int pid) {
    if (!Platform.isWindows) return null;
    final int job = CreateJobObject(nullptr, nullptr);
    if (job == 0) return null;
    if (!_setKillOnClose(job, true)) {
      CloseHandle(job);
      return null;
    }
    final int process = OpenProcess(PROCESS_SET_QUOTA | PROCESS_TERMINATE, FALSE, pid);
    if (process == 0) {
      CloseHandle(job);
      return null;
    }
    final bool assigned = AssignProcessToJobObject(job, process) != 0;
    CloseHandle(process);
    if (!assigned) {
      CloseHandle(job);
      return null;
    }
    return ProcessTreeJob._(job);
  }

  /// Ends every process still in the job.
  bool terminate({int exitCode = 1}) => _handle != 0 && TerminateJobObject(_handle, exitCode) != 0;

  /// Lets whatever is left in the job outlive it, then closes it. Used once a
  /// command finishes on its own, so apps it opened (an editor, a browser)
  /// are not closed later with Tabame.
  void release() {
    if (_handle == 0) return;
    _setKillOnClose(_handle, false);
    CloseHandle(_handle);
    _handle = 0;
  }

  static bool _setKillOnClose(int job, bool kill) {
    final Pointer<_JobExtendedLimitInformation> info = calloc<_JobExtendedLimitInformation>();
    try {
      info.ref.basicLimitInformation.limitFlags = kill ? _jobObjectLimitKillOnJobClose : 0;
      return SetInformationJobObject(
              job, JobObjectExtendedLimitInformation, info, sizeOf<_JobExtendedLimitInformation>()) !=
          0;
    } finally {
      calloc.free(info);
    }
  }
}

/// Sends Ctrl+C into the hidden console of a process Tabame started, the way
/// pressing Ctrl+C in a terminal would, so servers can shut down cleanly.
class ConsoleInterrupt {
  ConsoleInterrupt._();

  static int _pending = 0;
  static Completer<void>? _settled;

  /// Completes once Tabame handles Ctrl+C normally again. A process started
  /// while Tabame ignores Ctrl+C would inherit that and ignore it as well.
  static Future<void> get settled => _settled?.future ?? Future<void>.value();

  /// Delivers Ctrl+C to every process attached to [pid]'s console. Returns
  /// false when it cannot: for example when Tabame is attached to a console of
  /// its own (debug runs, or started from a terminal).
  static bool send(int pid) {
    if (!Platform.isWindows) return false;
    // The event also reaches this process while it is attached to that console.
    if (SetConsoleCtrlHandler(nullptr, TRUE) == 0) return false;
    _pending++;
    _settled ??= Completer<void>();
    bool delivered = false;
    try {
      if (AttachConsole(pid) != 0) {
        try {
          delivered = _generateConsoleCtrlEvent(CTRL_C_EVENT, 0) != 0;
        } finally {
          FreeConsole();
        }
      }
    } catch (_) {
      delivered = false;
    }
    if (delivered) {
      // Delivery is asynchronous: keep ignoring it for a while before restoring.
      Timer(const Duration(seconds: 2), _restore);
    } else {
      _restore();
    }
    return delivered;
  }

  static void _restore() {
    _pending--;
    if (_pending > 0) return;
    _pending = 0;
    SetConsoleCtrlHandler(nullptr, FALSE);
    final Completer<void>? settled = _settled;
    _settled = null;
    settled?.complete();
  }
}
