import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../../platform/windows/win32_api.dart';

/// Moves [path] (a file or a folder) to the Recycle Bin without prompting.
/// Throws a [FileSystemException] when Windows refuses.
void moveToRecycleBin(String path) {
  if (!Platform.isWindows) throw FileSystemException('The Recycle Bin is only available on Windows', path);
  // pFrom is a list of paths ended by an extra null terminator.
  final Pointer<Utf16> from = calloc<Uint16>(path.length + 2).cast<Utf16>();
  final Pointer<SHFILEOPSTRUCT> operation = calloc<SHFILEOPSTRUCT>();
  try {
    final Pointer<Uint16> units = from.cast<Uint16>();
    for (int i = 0; i < path.length; i++) {
      units[i] = path.codeUnitAt(i);
    }
    operation.ref
      ..wFunc = FO_DELETE
      ..pFrom = from
      ..fFlags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_NOERRORUI;
    final int result = SHFileOperation(operation);
    if (result != 0 || operation.ref.fAnyOperationsAborted != 0) {
      throw FileSystemException('Could not move to the Recycle Bin (error $result)', path);
    }
  } finally {
    calloc.free(from);
    calloc.free(operation);
  }
}
