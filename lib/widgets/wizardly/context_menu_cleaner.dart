import 'dart:io';

import 'package:flutter/material.dart';

import '../../models/settings.dart';
import '../../models/win32/win_utils.dart';
import '../../models/wizardly/context_menu_item.dart';
import '../../models/wizardly/context_menu_scanner.dart';
import '../widgets/custom_tooltip.dart';
import '../widgets/extracted_icon.dart';
import '../widgets/mini_switch.dart';
import '../widgets/text_input.dart';

class ContextMenuCleaner extends StatefulWidget {
  const ContextMenuCleaner({super.key});

  @override
  ContextMenuCleanerState createState() => ContextMenuCleanerState();
}

class ContextMenuCleanerState extends State<ContextMenuCleaner> {
  ContextTarget target = ContextTarget.allFiles;
  String extension = ".txt";
  List<ContextMenuItem> items = <ContextMenuItem>[];
  bool isLoading = false;
  bool isAdmin = false;

  @override
  void initState() {
    super.initState();
    isAdmin = WinUtils.isAdministrator();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
  }

  Future<void> _scan() async {
    setState(() {
      isLoading = true;
      items.clear();
    });
    final List<ContextMenuItem> found = await ContextMenuScanner.scan(target, extension: extension);
    if (!mounted) return;
    setState(() {
      items = found;
      isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final Color accent = Design.accent;
    final Color background = Design.background;
    final Color onSurface = Theme.of(context).colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (!isAdmin) _buildAdminWarning(),
          _buildHeader(accent, background, onSurface),
          const SizedBox(height: 12),
          _buildTargetSelector(accent, onSurface),
          if (isLoading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (items.isNotEmpty)
            Expanded(child: _buildItemList(accent, onSurface))
          else if (!isLoading)
            const Expanded(child: Center(child: Text("No custom items found or scan required."))),
        ],
      ),
    );
  }

  Widget _buildAdminWarning() {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.orange.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              "Not running as Administrator. You may not be able to modify some items.",
              style: TextStyle(fontSize: Design.baseFontSize + 2, fontWeight: FontWeight.w500),
            ),
          ),
          TextButton(
            onPressed: () => WinUtils.runAsAdmin(Platform.resolvedExecutable),
            child: Text("Restart as Admin", style: TextStyle(fontSize: Design.baseFontSize + 1)),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(Color accent, Color background, Color onSurface) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text("Context Menu Cleaner", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
              Text("Manage app-added context menu items.",
                  style: TextStyle(fontSize: Design.baseFontSize + 2, color: onSurface.withValues(alpha: 0.7))),
            ],
          ),
        ),
        ElevatedButton.icon(
          onPressed: _scan,
          style: ElevatedButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: background,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          icon: const Icon(Icons.search_rounded, size: 18),
          label: const Text("SCAN"),
        ),
      ],
    );
  }

  Widget _buildTargetSelector(Color accent, Color onSurface) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _buildTypeButton(ContextTarget.allFiles, "All Files", Icons.insert_drive_file_outlined),
              _buildTypeButton(ContextTarget.folder, "Folders", Icons.folder_outlined),
              _buildTypeButton(ContextTarget.directory, "Directory", Icons.snippet_folder_outlined),
              _buildTypeButton(ContextTarget.extension, "By Extension", Icons.extension_outlined),
            ],
          ),
          if (target == ContextTarget.extension) ...<Widget>[
            const SizedBox(height: 12),
            SizedBox(
              width: 220,
              child: CustomTextInput(
                labelText: "Extension",
                value: extension,
                onChanged: (String val) => setState(() => extension = val),
                onSubmitted: (String val) {
                  setState(() => extension = val);
                  _scan();
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTypeButton(ContextTarget type, String label, IconData icon) {
    final bool isSelected = target == type;
    final Color accent = Design.accent;
    return InkWell(
      onTap: () {
        setState(() => target = type);
        _scan();
      },
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? accent.withValues(alpha: 0.15) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: isSelected ? accent : Colors.transparent),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 16, color: isSelected ? accent : null),
            const SizedBox(width: 8),
            Text(label,
                style: TextStyle(fontSize: Design.baseFontSize + 2, fontWeight: isSelected ? FontWeight.bold : null)),
          ],
        ),
      ),
    );
  }

  Widget _buildItemList(Color accent, Color onSurface) {
    return ListView.builder(
      padding: const EdgeInsets.only(top: 12),
      itemCount: items.length,
      itemBuilder: (BuildContext context, int index) {
        final ContextMenuItem item = items[index];
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: onSurface.withValues(alpha: 0.03),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: onSurface.withValues(alpha: 0.05)),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: onSurface.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: buildExtractedIcon(
                  item.iconBytes,
                  fallback: Icon(Icons.apps_rounded, size: 18, color: onSurface.withValues(alpha: 0.3)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(item.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                    Text(
                      item.type == ContextMenuItemType.static ? "Static Item" : "Shell Extension",
                      style: TextStyle(fontSize: Design.baseFontSize + 1, color: onSurface.withValues(alpha: 0.5)),
                    ),
                  ],
                ),
              ),
              CustomTooltip(
                message: item.isEnabled ? "Disable Item" : "Enable Item",
                child: MiniToggleSwitch(
                  value: item.isEnabled,
                  onChanged: (bool val) async {
                    await item.toggle();
                    setState(() {});
                  },
                  activeThumbColor: accent,
                  activeTrackColor: accent.withValues(alpha: 0.5),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
