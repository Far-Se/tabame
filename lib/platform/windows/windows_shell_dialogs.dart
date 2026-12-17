import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Thin wrapper over the Windows common item dialogs (IFileOpenDialog /
/// IFileSaveDialog) that, unlike `filepicker_windows`, always accepts an owner
/// window – including for multi-select. An owned dialog sits above Tabame, is
/// centered on it, and hands activation back to Tabame when it closes, so the
/// focus-loss hide logic never sees a stray foreground window.
///
/// All calls are synchronous and run a modal message loop on the calling
/// thread. Use [NativeDialogGuard] (via the picker service) around them.
class WindowsShellDialogs {
  WindowsShellDialogs._();

  /// HRESULT returned by CoInitializeEx when the thread already uses another
  /// apartment model. The thread is still usable for the dialogs.
  static const int _rpcEChangedMode = -2147417850; // 0x80010106
  static bool _comReady = false;

  /// Shows an Open dialog. Returns the selected paths, or an empty list when the
  /// user cancels. With [folders] the dialog picks directories instead of files.
  static List<String> open({
    int owner = NULL,
    String title = '',
    Map<String, String> filters = const <String, String>{},
    int defaultFilterIndex = 0,
    String defaultExtension = '',
    String? initialDirectory,
    bool alwaysShowInitialDirectory = false,
    bool multiple = false,
    bool folders = false,
  }) {
    _ensureCom();
    final FileOpenDialog dialog = FileOpenDialog.createInstance();
    return using((Arena arena) {
      int options = FOS_FORCEFILESYSTEM;
      options |= folders ? FOS_PICKFOLDERS | FOS_PATHMUSTEXIST : FOS_FILEMUSTEXIST;
      if (multiple) options |= FOS_ALLOWMULTISELECT;
      _configure(
        dialog,
        arena,
        options: options,
        title: title,
        filters: folders ? const <String, String>{} : filters,
        defaultFilterIndex: defaultFilterIndex,
        defaultExtension: folders ? '' : defaultExtension,
        initialDirectory: initialDirectory,
        alwaysShowInitialDirectory: alwaysShowInitialDirectory,
      );
      if (!_show(dialog, owner)) return <String>[];

      if (!multiple) {
        final Pointer<Pointer<COMObject>> ppsi = calloc<Pointer<COMObject>>();
        _check(dialog.getResult(ppsi));
        return <String>[_filesystemPath(IShellItem(ppsi.cast()), arena)];
      }

      final Pointer<Pointer<COMObject>> ppsia = calloc<Pointer<COMObject>>();
      _check(dialog.getResults(ppsia));
      final IShellItemArray items = IShellItemArray(ppsia.cast());
      final Pointer<Uint32> count = arena<Uint32>();
      _check(items.getCount(count));
      final List<String> paths = <String>[];
      for (int i = 0; i < count.value; i++) {
        final Pointer<Pointer<COMObject>> ppsi = calloc<Pointer<COMObject>>();
        _check(items.getItemAt(i, ppsi));
        paths.add(_filesystemPath(IShellItem(ppsi.cast()), arena));
      }
      return paths;
    });
  }

  /// Shows a Save dialog. Returns the chosen path, or null when cancelled.
  static String? save({
    int owner = NULL,
    String title = '',
    Map<String, String> filters = const <String, String>{},
    int defaultFilterIndex = 0,
    String defaultExtension = '',
    String fileName = '',
    String? initialDirectory,
    bool alwaysShowInitialDirectory = false,
  }) {
    _ensureCom();
    final FileSaveDialog dialog = FileSaveDialog.createInstance();
    return using((Arena arena) {
      _configure(
        dialog,
        arena,
        options: FOS_FORCEFILESYSTEM | FOS_OVERWRITEPROMPT,
        title: title,
        filters: filters,
        defaultFilterIndex: defaultFilterIndex,
        defaultExtension: defaultExtension,
        fileName: fileName,
        initialDirectory: initialDirectory,
        alwaysShowInitialDirectory: alwaysShowInitialDirectory,
      );
      if (!_show(dialog, owner)) return null;
      final Pointer<Pointer<COMObject>> ppsi = calloc<Pointer<COMObject>>();
      _check(dialog.getResult(ppsi));
      return _filesystemPath(IShellItem(ppsi.cast()), arena);
    });
  }

  static void _ensureCom() {
    if (_comReady) return;
    final int hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    if (FAILED(hr) && hr != _rpcEChangedMode) throw WindowsException(hr);
    _comReady = true;
  }

  static void _configure(
    IFileDialog dialog,
    Arena arena, {
    required int options,
    required String title,
    required Map<String, String> filters,
    required int defaultFilterIndex,
    required String defaultExtension,
    String fileName = '',
    String? initialDirectory,
    bool alwaysShowInitialDirectory = false,
  }) {
    final Pointer<Uint32> pfos = arena<Uint32>();
    _check(dialog.getOptions(pfos));
    _check(dialog.setOptions(pfos.value | options));

    if (title.isNotEmpty) _check(dialog.setTitle(title.toNativeUtf16(allocator: arena)));

    if (filters.isNotEmpty) {
      final Pointer<COMDLG_FILTERSPEC> specs = arena<COMDLG_FILTERSPEC>(filters.length);
      int index = 0;
      for (final MapEntry<String, String> filter in filters.entries) {
        specs[index]
          ..pszName = filter.key.toNativeUtf16(allocator: arena)
          ..pszSpec = filter.value.toNativeUtf16(allocator: arena);
        index++;
      }
      _check(dialog.setFileTypes(filters.length, specs));
      // SetFileTypeIndex is one-based.
      if (defaultFilterIndex > 0 && defaultFilterIndex < filters.length) {
        _check(dialog.setFileTypeIndex(defaultFilterIndex + 1));
      }
    }

    final String extension = defaultExtension.startsWith('.') ? defaultExtension.substring(1) : defaultExtension;
    if (extension.isNotEmpty) _check(dialog.setDefaultExtension(extension.toNativeUtf16(allocator: arena)));
    if (fileName.isNotEmpty) _check(dialog.setFileName(fileName.toNativeUtf16(allocator: arena)));

    // A stale initial folder must not prevent the picker from opening.
    final String? folder = initialDirectory;
    if (folder != null && folder.isNotEmpty && Directory(folder).existsSync()) {
      final Pointer<Pointer<NativeType>> ppv = calloc<Pointer<NativeType>>();
      final int hr = SHCreateItemFromParsingName(
          folder.toNativeUtf16(allocator: arena), nullptr, convertToIID(IID_IShellItem, allocator: arena), ppv);
      if (FAILED(hr)) {
        free(ppv);
      } else {
        final IShellItem item = IShellItem(ppv.cast());
        final Pointer<COMObject> raw = item.ptr.cast<Pointer<COMObject>>().value;
        if (alwaysShowInitialDirectory) {
          dialog.setFolder(raw);
        } else {
          dialog.setDefaultFolder(raw);
        }
      }
    }
  }

  /// Returns false when the user cancelled.
  static bool _show(IFileDialog dialog, int owner) {
    final int hr = dialog.show(owner);
    if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) return false;
    _check(hr);
    return true;
  }

  static String _filesystemPath(IShellItem item, Arena arena) {
    final Pointer<Pointer<Utf16>> name = arena<Pointer<Utf16>>();
    _check(item.getDisplayName(SIGDN_FILESYSPATH, name));
    try {
      return name.value.toDartString();
    } finally {
      CoTaskMemFree(name.value);
    }
  }

  static void _check(int hr) {
    if (FAILED(hr)) throw WindowsException(hr);
  }
}
