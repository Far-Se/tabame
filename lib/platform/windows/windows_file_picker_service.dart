import 'dart:io';

import '../file_picker_service.dart';
import 'native_dialog_guard.dart';
import 'windows_shell_dialogs.dart';

/// Windows implementation of the shared picker boundary.
///
/// Every picker runs through [NativeDialogGuard]: Tabame stays visible (the
/// focus-loss hide is suspended) until the dialog returns, drops out of the
/// topmost band while the dialog is open, and owns the dialog so focus comes
/// back to it afterwards.
class WindowsFilePickerService extends FilePickerService {
  const WindowsFilePickerService();

  @override
  bool get isAvailable => Platform.isWindows;

  @override
  String get unavailableReason => isAvailable ? '' : 'The Windows file picker is unavailable on this platform.';

  @override
  File? openFile(OpenFilePicker request) {
    final List<String> paths = _open(request, multiple: false);
    return paths.isEmpty ? null : File(paths.first);
  }

  @override
  List<File> openFiles(OpenFilePicker request) => _open(request, multiple: true).map(File.new).toList(growable: false);

  @override
  Directory? pickDirectory(DirectoryPicker request) {
    if (!isAvailable) return null;
    final List<String> paths = NativeDialogGuard.run((int owner) => WindowsShellDialogs.open(
          owner: owner,
          title: request.title,
          initialDirectory: request.initialDirectory,
          alwaysShowInitialDirectory: request.alwaysShowInitialDirectory,
          folders: true,
        ));
    return paths.isEmpty ? null : Directory(paths.first);
  }

  @override
  File? saveFile(SaveFilePicker request) {
    if (!isAvailable) return null;
    final String? path = NativeDialogGuard.run((int owner) => WindowsShellDialogs.save(
          owner: owner,
          title: request.title,
          filters: request.filterSpecification,
          defaultFilterIndex: request.defaultFilterIndex,
          defaultExtension: request.defaultExtension,
          fileName: request.fileName,
          initialDirectory: request.initialDirectory,
          alwaysShowInitialDirectory: request.alwaysShowInitialDirectory,
        ));
    return path == null ? null : File(path);
  }

  @override
  Future<File?> pickFile(OpenFilePicker request) async => openFile(request);

  @override
  Future<List<File>> pickFiles(OpenFilePicker request) async => openFiles(request);

  @override
  Future<Directory?> pickDirectoryAsync(DirectoryPicker request) async => pickDirectory(request);

  @override
  Future<File?> pickSaveFile(SaveFilePicker request) async => saveFile(request);

  List<String> _open(OpenFilePicker request, {required bool multiple}) {
    if (!isAvailable) return <String>[];
    return NativeDialogGuard.run((int owner) => WindowsShellDialogs.open(
          owner: owner,
          title: request.title,
          filters: request.filterSpecification,
          defaultFilterIndex: request.defaultFilterIndex,
          defaultExtension: request.defaultExtension,
          initialDirectory: request.initialDirectory,
          alwaysShowInitialDirectory: request.alwaysShowInitialDirectory,
          multiple: multiple,
        ));
  }
}
