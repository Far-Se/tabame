// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'dart:io';

import '../../platform/file_picker_service.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../../models/classes/boxes.dart';
import '../../models/wizardly/project_analysis.dart';
import '../../models/wizardly/repo_download.dart';
import '../../models/settings.dart';
import '../../models/win32/win_utils.dart';
import '../widgets/checkbox_widget.dart';
import '../widgets/custom_tooltip.dart';
import '../widgets/popup_dialog.dart';


class _DelimitedChipInput extends StatefulWidget {
  final String label;
  final String value;
  final String hintText;
  final ValueChanged<String> onChanged;

  const _DelimitedChipInput({
    required this.label,
    required this.value,
    required this.hintText,
    required this.onChanged,
  });

  @override
  State<_DelimitedChipInput> createState() => _DelimitedChipInputState();
}

class _DelimitedChipInputState extends State<_DelimitedChipInput> {
  late final TextEditingController _entryController;
  late final FocusNode _entryFocusNode;
  late List<String> _items;

  @override
  void initState() {
    super.initState();
    _items = splitProjectSetting(widget.value);
    _entryController = TextEditingController();
    _entryFocusNode = FocusNode()..addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(_DelimitedChipInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value && widget.value != _currentValue) {
      _items = splitProjectSetting(widget.value);
      _entryController.clear();
    }
  }

  String get _currentValue => <String>{..._items, ...splitProjectSetting(_entryController.text)}.join(';');

  void _onFocusChanged() {
    setState(() {});
  }

  void _onEntryChanged(String value) {
    if (value.contains(';')) {
      _entryController.clear();
      _addItems(splitProjectSetting(value));
      return;
    }

    widget.onChanged(_currentValue);
  }

  void _commitEntry(String value) {
    _entryController.clear();
    _addItems(splitProjectSetting(value));
    _entryFocusNode.requestFocus();
  }

  void _addItems(Iterable<String> values) {
    bool changed = false;
    for (final String value in values) {
      final String item = value.trim();
      if (item.isNotEmpty && !_items.contains(item)) {
        _items.add(item);
        changed = true;
      }
    }
    if (changed) setState(() {});
    widget.onChanged(_currentValue);
  }

  void _removeItem(String item) {
    setState(() => _items.remove(item));
    widget.onChanged(_currentValue);
  }

  @override
  void dispose() {
    _entryFocusNode.removeListener(_onFocusChanged);
    _entryFocusNode.dispose();
    _entryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color onSurface = Theme.of(context).colorScheme.onSurface;
    final BorderRadius borderRadius = BorderRadius.circular(10);

    return InputDecorator(
      isFocused: _entryFocusNode.hasFocus,
      isEmpty: _currentValue.isEmpty,
      decoration: InputDecoration(
        isDense: true,
        labelText: widget.label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        labelStyle: TextStyle(fontSize: Design.baseFontSize + 2, color: Design.text.withAlpha(110)),
        filled: true,
        fillColor: Design.accent.withAlpha(10),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        border: OutlineInputBorder(borderRadius: borderRadius, borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(
          borderRadius: borderRadius,
          borderSide: BorderSide(color: Design.text.withAlpha(16)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: borderRadius,
          borderSide: BorderSide(color: Design.accent.withAlpha(90)),
        ),
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _entryFocusNode.requestFocus,
        child: Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            for (final String item in _items)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: InputChip(
                  label: Tooltip(
                    message: item,
                    child: Text(item, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  onDeleted: () => _removeItem(item),
                  deleteIcon: const Icon(Icons.close_rounded, size: 16),
                  backgroundColor: Design.accent.withAlpha(12),
                  side: BorderSide(color: Design.accent.withAlpha(32)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            SizedBox(
              width: 150,
              child: TextField(
                controller: _entryController,
                focusNode: _entryFocusNode,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                textInputAction: TextInputAction.done,
                decoration: InputDecoration.collapsed(
                  hintText: widget.hintText,
                  hintStyle: TextStyle(color: onSurface.withValues(alpha: 0.45)),
                ),
                onChanged: _onEntryChanged,
                onSubmitted: _commitEntry,
              ),
            ),
          ],
        ),
      ),
    );
  }
}


// -----------------------------------------
// WIDGET
// -----------------------------------------

class ProjectOverviewWidget extends StatefulWidget {
  const ProjectOverviewWidget({super.key});

  @override
  ProjectOverviewWidgetState createState() => ProjectOverviewWidgetState();
}

class ProjectOverviewWidgetState extends State<ProjectOverviewWidget> {
  final TextEditingController _folderController = TextEditingController();
  String includeFiles = "";
  String excludeFiles = "";
  final TextEditingController _gitLinkController = TextEditingController();

  final List<int> extensionColors = <int>[
    0xff34B7FD,
    0xffCB4802,
    0xffFFA700,
    0xffC3732A,
    0xffA4DDED,
    0xff922724,
    0xff43B3AE,
    0xffA020F0
  ];
  Map<String, Color> extColors = <String, Color>{};

  bool showFilters = true;
  bool showGit = false;
  bool projectUseGitIgnore = true;
  bool projectUseCloc = false;

  bool isAnalyzing = false;
  bool projectAnalyzed = false;

  ProjectAnalysisResult? result;

  int sortColumnIndex = 1; // 1=Lines, 2=Code, 3=Comments, 4=Empty, 5=Chars
  bool sortAscending = false;

  @override
  void initState() {
    super.initState();
    _folderController.text = Boxes.pref.getString("projectOverviewFolder") ?? "";
    includeFiles = Boxes.pref.getString("projectOverviewIncluded") ?? "";
    excludeFiles = Boxes.pref.getString("projectOverviewExcluded") ?? r"^\.[a-z];node_modules;(json|ml)$;\w{5,}$";

    if (user.args.contains("-wizardly")) {
      _folderController.text = user.args[0].replaceAll('"', '');
    }
  }

  @override
  void dispose() {
    _folderController.dispose();
    _gitLinkController.dispose();
    super.dispose();
  }

  void _onAnalyzePressed() async {
    final String folder = _folderController.text;
    if (folder.isEmpty || !Directory(folder).existsSync()) {
      popupDialog(context, "Please select a valid folder");
      return;
    }

    Boxes.updateSettings("projectOverviewIncluded", includeFiles);
    Boxes.updateSettings("projectOverviewExcluded", excludeFiles);

    setState(() {
      isAnalyzing = true;
      projectAnalyzed = false;
      result = null;
    });

    final ProjectAnalysisArgs args = ProjectAnalysisArgs(
      folder: folder,
      included: includeFiles,
      excluded: excludeFiles,
      useGitIgnore: projectUseGitIgnore,
      useCloc: projectUseCloc,
    );

    try {
      final ProjectAnalysisResult res = await compute(analyzeProject, args);

      int i = 0;
      extColors.clear();
      for (List<String> lang in res.programmingLanguages) {
        if (i >= extensionColors.length) break;
        extColors[lang[0]] = Color(extensionColors[i++]);
      }

      setState(() {
        result = res;
        projectAnalyzed = true;
        isAnalyzing = false;
        sortColumnIndex = 1;
        sortAscending = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          isAnalyzing = false;
        });
        popupDialog(context,
            "Analysis failed: $e\n. If you want the cloc command, install it from https://github.com/aldanial/cloc");
      }
    }
  }

  void _pickFolder() async {
    final String currentFolder = _folderController.text;
    final bool hasCurrentFolder = currentFolder.isNotEmpty && Directory(currentFolder).existsSync();
    final DirectoryPicker dirPicker = DirectoryPicker()
      ..title = 'Select project folder'
      ..initialDirectory = hasCurrentFolder ? currentFolder : null
      ..alwaysShowInitialDirectory = hasCurrentFolder;
    final Directory? dir = dirPicker.getDirectory();
    if (dir == null) return;
    _folderController.text = dir.path;
    Boxes.updateSettings("projectOverviewFolder", dir.path);
    if (mounted) setState(() {});
  }

  void _sortFiles(int columnIndex) {
    if (result == null) return;
    setState(() {
      if (sortColumnIndex == columnIndex) {
        sortAscending = !sortAscending;
      } else {
        sortColumnIndex = columnIndex;
        sortAscending = false;
      }

      result!.files.sort((ProjectFile a, ProjectFile b) {
        dynamic valA, valB;
        switch (columnIndex) {
          case 1:
            valA = a.total.lines;
            valB = b.total.lines;
            break;
          case 2:
            valA = a.total.code;
            valB = b.total.code;
            break;
          case 3:
            valA = a.total.comments;
            valB = b.total.comments;
            break;
          case 4:
            valA = a.total.empty;
            valB = b.total.empty;
            break;
          case 5:
            valA = a.total.characters;
            valB = b.total.characters;
            break;
          case 6:
            valA = a.total.compactedLines;
            valB = b.total.compactedLines;
            break;
          case 7:
            valA = a.total.nonCode;
            valB = b.total.nonCode;
            break;
          default:
            valA = a.total.lines;
            valB = b.total.lines;
        }
        return sortAscending ? valA.compareTo(valB) : valB.compareTo(valA);
      });
    });
  }

  Widget _buildLoadingOverlay(Color accent, Color onSurface) {
    if (!isAnalyzing) return const SizedBox.shrink();

    return Container(
      color: Colors.black.withValues(alpha: 0.4),
      child: Center(
        child: Container(
          width: 300,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(20),
            boxShadow: <BoxShadow>[
              BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 20, spreadRadius: 5)
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  SizedBox(
                    width: 80,
                    height: 80,
                    child: CircularProgressIndicator(
                      strokeWidth: 6,
                      backgroundColor: accent.withValues(alpha: 0.1),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              const Text("Analyzing Project", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              Text(
                "Running background tasks...",
                style: TextStyle(fontSize: Design.baseFontSize + 2, color: onSurface.withValues(alpha: 0.6)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Color accent = Design.accent;
    final Color background = Design.background;
    final Color onSurface = Theme.of(context).colorScheme.onSurface;

    return Stack(
      children: <Widget>[
        Column(
          mainAxisAlignment: MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildHeader(accent, background, onSurface),
            const Divider(height: 1),
            Expanded(
              child: _buildResultsView(accent, onSurface),
            ),
          ],
        ),
        _buildLoadingOverlay(accent, onSurface),
      ],
    );
  }

  Widget _buildHeader(Color accent, Color background, Color onSurface) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: <Widget>[
          Expanded(
            child: InkWell(
              onTap: _pickFolder,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: onSurface.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: onSurface.withValues(alpha: 0.1)),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(Icons.folder_open_rounded, color: accent, size: 28),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text("Target Folder", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          Text(
                            _folderController.text.isEmpty
                                ? "No folder selected"
                                : _folderController.text.truncate(60, suffix: "..."),
                            style:
                                TextStyle(fontSize: Design.baseFontSize + 2, color: onSurface.withValues(alpha: 0.6)),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          _buildIconButton(
            icon: Icons.settings_rounded,
            isSelected: showFilters,
            onPressed: () => setState(() => showFilters = !showFilters),
            tooltip: "Filters & Options",
            onSurface: onSurface,
          ),
          _buildIconButton(
            icon: Icons.cloud_download_rounded,
            isSelected: showGit,
            onPressed: () => setState(() => showGit = !showGit),
            tooltip: "Load from Git",
            onSurface: onSurface,
          ),
          const SizedBox(width: 8),
          _buildAnalyzeControls(accent, background),
        ],
      ),
    );
  }

  Widget _buildAnalyzeControls(Color accent, Color background) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _buildActionButton(accent, background),
        const SizedBox(height: 8),
        SizedBox(
          width: 150,
          child: CheckBoxWidget(
            value: projectUseCloc,
            onChanged: (bool e) => setState(() => projectUseCloc = e),
            text: 'Use cloc cmd',
          ),
        ),
      ],
    );
  }

  Widget _buildIconButton(
      {required IconData icon,
      required bool isSelected,
      required VoidCallback onPressed,
      required String tooltip,
      required Color onSurface}) {
    return CustomTooltip(
      message: tooltip,
      child: IconButton(
        icon: Icon(icon, size: 20),
        tooltip: "",
        onPressed: onPressed,
        style: IconButton.styleFrom(
          backgroundColor: isSelected ? Design.accent.withValues(alpha: 0.1) : Colors.transparent,
          foregroundColor: isSelected ? Design.accent : onSurface.withValues(alpha: 0.6),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
  }

  Widget _buildActionButton(Color accent, Color background) {
    return ElevatedButton.icon(
      icon: isAnalyzing
          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
          : Icon(Icons.analytics_rounded, color: background),
      label:
          Text(isAnalyzing ? "Scanning" : "Analyze", style: TextStyle(color: background, fontWeight: FontWeight.bold)),
      onPressed: isAnalyzing ? null : _onAnalyzePressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: isAnalyzing ? Colors.grey : accent,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Widget _buildFilterBar(Color accent, Color onSurface) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: onSurface.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: onSurface.withValues(alpha: 0.1)),
        ),
        child: Column(
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: _buildFilterInput("Include Extensions", includeFiles, (String string) {
                    includeFiles = string;
                  }, "Add extension"),
                ),
                const SizedBox(width: 16),
                Expanded(
                    child: _buildFilterInput("Exclude Patterns", excludeFiles, (String string) {
                  excludeFiles = string;
                }, "Add pattern")),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                "Press Enter or semicolon to add an item. Click × to remove it.",
                style: TextStyle(fontSize: 11, color: onSurface.withValues(alpha: 0.55)),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                SizedBox(
                  width: 200,
                  child: CheckBoxWidget(
                    value: projectUseGitIgnore,
                    onChanged: (bool e) => setState(() => projectUseGitIgnore = e),
                    text: 'Respect .gitignore',
                  ),
                ),
                const Spacer(),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterInput(String label, String value, ValueChanged<String> onChanged, String hintText) {
    return _DelimitedChipInput(
      label: label,
      value: value,
      onChanged: onChanged,
      hintText: hintText,
    );
  }

  Widget _buildGitSection(Color accent, Color onSurface) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: accent.withValues(alpha: 0.2)),
        ),
        child: LoadFromGitWidget(
          onSelected: (String folder) {
            _folderController.text = folder;
            setState(() => showGit = false);
            _onAnalyzePressed();
          },
        ),
      ),
    );
  }

  Widget _buildResultsView(Color accent, Color onSurface) {
    return CustomScrollView(
      slivers: <Widget>[
        SliverToBoxAdapter(
          child: AnimatedSize(
            duration: const Duration(milliseconds: 300),
            child: Column(
              children: <Widget>[
                if (showGit) _buildGitSection(accent, onSurface),
                if (showFilters) _buildFilterBar(accent, onSurface),
              ],
            ),
          ),
        ),
        if (!projectAnalyzed || result == null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(Icons.insert_chart_outlined_rounded, size: 64, color: onSurface.withValues(alpha: 0.1)),
                    const SizedBox(height: 16),
                    Text("Select a folder to analyze your project",
                        style: TextStyle(color: onSurface.withValues(alpha: 0.4))),
                  ],
                ),
              ),
            ),
          )
        else if (result!.files.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: Text("No files found that match your criteria.")),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.all(16),
            sliver: SliverList(
              delegate: SliverChildListDelegate(<Widget>[
                _buildStatsDashboard(accent, onSurface),
                const SizedBox(height: 12),
                _buildOverviewSummary(onSurface),
                const SizedBox(height: 24),
                _buildVisualSection(accent, onSurface),
                const SizedBox(height: 24),
                _buildFilesSection(accent, onSurface),
              ]),
            ),
          ),
      ],
    );
  }

  Widget _buildOverviewSummary(Color onSurface) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: onSurface.withValues(alpha: 0.1)),
      ),
      child: MarkdownBody(
        selectable: true,
        data: '''
**${result!.files.length.decimal}** files found with **${result!.totalLines.decimal}** lines in total, of these, **${result!.totalCode.decimal}** are code lines, **${result!.totalNonCode.decimal}** are non-code lines, **${result!.totalComments.decimal}** are comments, and **${result!.totalEmpty.decimal}** are empty lines.

There is a total of **${result!.totalChars.decimal}** characters.
That's roughly **${result!.compactedLines.floor().decimal} compacted lines** (70 chars each), **${((result!.totalChars / 250).floor()).decimal} pages** or **${(result!.totalChars / 250 / 400).toStringAsFixed(1)} books**!
''',
        styleSheet: MarkdownStyleSheet(
          h3: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          p: TextStyle(fontSize: 14, color: onSurface.withValues(alpha: 0.8), height: 1.5),
        ),
      ),
    );
  }

  Widget _buildStatsDashboard(Color accent, Color onSurface) {
    return SizedBox(
      height: 90,
      child: GridView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(0),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          mainAxisExtent: 60,
        ),
        children: <Widget>[
          _buildMetricCard("Total Lines", result!.totalLines.decimal, Icons.reorder_rounded, accent, onSurface),
          CustomTooltip(
            message: "All characters divided by 70",
            child: _buildMetricCard("Compacted Lns", result!.compactedLines.floor().decimal, Icons.compress_rounded,
                Colors.purple, onSurface),
          ),
          CustomTooltip(
            message: "${result!.totalComments.formatNum()} Comment Lines",
            child: _buildMetricCard("Comment Density", "${result!.commentDensity.toStringAsFixed(1)}%",
                Icons.comment_bank_rounded, Colors.green, onSurface),
          ),
          _buildMetricCard("Code Intensity", "${result!.codeIntensity.toStringAsFixed(1)} ch/ln", Icons.bolt_outlined,
              Colors.orange, onSurface),
          _buildMetricCard("Avg. File Length", "${result!.avgLinesPerFile.floor().decimal} lns",
              Icons.file_present_rounded, Colors.blue, onSurface),
        ],
      ),
    );
  }

  Widget _buildMetricCard(String label, String value, IconData icon, Color color, Color onSurface) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: onSurface.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: onSurface.withValues(alpha: 0.05)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(value,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13), overflow: TextOverflow.ellipsis),
                Text(
                  label,
                  style: TextStyle(fontSize: 9, color: onSurface.withValues(alpha: 0.5), height: 1.0),
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVisualSection(Color accent, Color onSurface) {
    return Container(
      height: 220,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: onSurface.withValues(alpha: 0.02),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: onSurface.withValues(alpha: 0.05)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 2,
            child: PieChart(
              PieChartData(
                sectionsSpace: 4,
                centerSpaceRadius: 40,
                sections: List<PieChartSectionData>.generate(result!.programmingLanguages.length, (int index) {
                  final String lang = result!.programmingLanguages[index][0];
                  final double percentage =
                      (int.parse(result!.programmingLanguages[index][1]) / result!.totalLines) * 100;
                  return PieChartSectionData(
                    title: percentage > 10 ? "$lang\n${percentage.toStringAsFixed(0)}%" : "",
                    value: percentage,
                    color: extColors[lang] ?? Colors.grey,
                    radius: 50,
                    titleStyle:
                        TextStyle(fontSize: Design.baseFontSize, fontWeight: FontWeight.bold, color: Colors.white),
                  );
                }),
              ),
            ),
          ),
          const VerticalDivider(width: 40),
          Expanded(
            flex: 3,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: result!.programmingLanguages.take(12).map((List<String> langData) {
                final String lang = langData[0];
                final int lines = int.parse(langData[1]);
                return _buildLanguageChip(lang, lines, extColors[lang] ?? Colors.grey, onSurface);
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLanguageChip(String lang, int lines, Color color, Color onSurface) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Text(lang, style: TextStyle(fontWeight: FontWeight.bold, fontSize: Design.baseFontSize + 2)),
          const SizedBox(width: 6),
          Text(lines.decimal,
              style: TextStyle(fontSize: Design.baseFontSize + 1, color: onSurface.withValues(alpha: 0.6))),
        ],
      ),
    );
  }

  Widget _buildFilesSection(Color accent, Color onSurface) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Text("File Breakdown", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const Spacer(),
            Text("${result!.files.length} files tracked",
                style: TextStyle(fontSize: Design.baseFontSize + 2, color: onSurface.withValues(alpha: 0.5))),
          ],
        ),
        const SizedBox(height: 12),
        _buildFileTableHeader(onSurface),

        // Ensure infinite lists are responsive without restricting to 150 items.
        // We use shrinkWrap since it's inside a ListView, but ideally,
        // a large chunk of files should be virtualized properly.
        ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: result!.files.length,
          itemBuilder: (BuildContext context, int index) {
            final ProjectFile file = result!.files[index];
            return _buildFileRow(file, index, accent, onSurface);
          },
        ),
      ],
    );
  }

  Widget _buildFileTableHeader(Color onSurface) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
              flex: 4,
              child:
                  Text("File Path", style: TextStyle(fontWeight: FontWeight.bold, fontSize: Design.baseFontSize + 2))),
          _buildSortableHeader("Lines", 1, 70, onSurface, tooltip: "Total Lines"),
          _buildSortableHeader("Code", 2, 70, onSurface, tooltip: "Lines of code"),
          _buildSortableHeader("Comms.", 3, 70, onSurface, tooltip: "Comments"),
          _buildSortableHeader("Empty", 4, 70, onSurface, tooltip: "Empty lines"),
          _buildSortableHeader("Non", 7, 70, onSurface, tooltip: "Non codes such as {});"),
          _buildSortableHeader("Chars", 5, 80, onSurface, tooltip: "Characters"),
          _buildSortableHeader("Comp.", 6, 80, onSurface, tooltip: "Compacted Lines"),
        ],
      ),
    );
  }

  Widget _buildSortableHeader(String label, int index, double width, Color onSurface, {String? tooltip}) {
    final bool isSelected = sortColumnIndex == index;
    return InkWell(
      onTap: () => _sortFiles(index),
      child: CustomTooltip(
        message: tooltip ?? "",
        child: SizedBox(
          width: width,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              Text(label,
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: Design.baseFontSize + 2,
                      color: isSelected ? Design.accent : onSurface.withValues(alpha: 0.5))),
              if (isSelected)
                Icon(sortAscending ? Icons.arrow_drop_up : Icons.arrow_drop_down, size: 16, color: Design.accent),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFileRow(ProjectFile file, int index, Color accent, Color onSurface) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: onSurface.withValues(alpha: 0.05))),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 4,
            child: Row(
              children: <Widget>[
                Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: extColors[file.ext] ?? Colors.grey, shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Expanded(
                    child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                      onTap: () {
                        WinUtils.open("${_folderController.text}\\${file.path}");
                      },
                      child: Text(file.path.lastChars(35, addDots: true),
                          style: TextStyle(fontSize: Design.baseFontSize + 2), overflow: TextOverflow.ellipsis)),
                )),
              ],
            ),
          ),
          _buildColText(file.total.lines.decimal, 70, onSurface),
          _buildColText(file.total.code.decimal, 70, onSurface),
          _buildColText(file.total.comments.decimal, 70, onSurface, color: Colors.green),
          _buildColText(file.total.empty.decimal, 70, onSurface, opacity: 0.4),
          _buildColText(file.total.nonCode.decimal, 70, onSurface, opacity: 0.4),
          _buildColText(file.total.characters.decimal, 80, onSurface),
          _buildColText(file.total.compactedLines.floor().decimal, 80, onSurface),
        ],
      ),
    );
  }

  Widget _buildColText(String text, double width, Color onSurface, {Color? color, double opacity = 1.0}) {
    return SizedBox(
      width: width,
      child: Text(
        text,
        textAlign: TextAlign.end,
        style: TextStyle(
            fontSize: Design.baseFontSize + 2,
            fontWeight: FontWeight.w500,
            color: (color ?? onSurface).withValues(alpha: opacity)),
      ),
    );
  }
}

// -----------------------------------------
// LoadFromGitWidget
// -----------------------------------------
class LoadFromGitWidget extends StatefulWidget {
  final void Function(String folder) onSelected;
  const LoadFromGitWidget({super.key, required this.onSelected});
  @override
  LoadFromGitWidgetState createState() => LoadFromGitWidgetState();
}

class LoadFromGitWidgetState extends State<LoadFromGitWidget> {
  final String baseDir = repoDownloadsDirectory;
  String downloadMessage = "Download Project";
  bool isDownloading = false;
  String headerMsg = "Fetch repository content from GitHub or GitLab";
  final List<String> allDirs = <String>[];
  final TextEditingController _linkController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadLocalSaves();
  }

  @override
  void dispose() {
    _linkController.dispose();
    super.dispose();
  }

  void _loadLocalSaves() {
    if (!Directory(baseDir).existsSync()) Directory(baseDir).createSync(recursive: true);
    final List<FileSystemEntity> dirs = Directory(baseDir).listSync(followLinks: false);
    allDirs.clear();
    for (FileSystemEntity x in dirs) {
      if (x is Directory) allDirs.add(x.path);
    }
    if (mounted) setState(() {});
  }

  void _startDownload() async {
    final RepoSource? source = parseRepoLink(_linkController.text);
    if (source == null) {
      setState(() => headerMsg = "Invalid or unsupported repository link");
      return;
    }
    setState(() {
      isDownloading = true;
      downloadMessage = "Connecting...";
      headerMsg = "Fetch repository content from GitHub or GitLab";
    });
    try {
      await downloadRepo(source, onProgress: (String status) {
        if (mounted) setState(() => downloadMessage = status);
      });
      _loadLocalSaves();
    } catch (e) {
      if (mounted) setState(() => headerMsg = "Download failed: $e");
    } finally {
      if (mounted) {
        setState(() {
          isDownloading = false;
          downloadMessage = "Download Project";
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final Color accent = Design.accent;
    final Color onSurface = Theme.of(context).colorScheme.onSurface;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(headerMsg, style: TextStyle(fontSize: Design.baseFontSize + 2, color: onSurface.withValues(alpha: 0.6))),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _linkController,
                decoration: InputDecoration(
                  hintText: "GitHub or GitLab repository link",
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
                style: const TextStyle(fontSize: 13),
              ),
            ),
            const SizedBox(width: 12),
            ElevatedButton(
              onPressed: isDownloading ? null : _startDownload,
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              child: Text(downloadMessage, style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        if (allDirs.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          Text("Locally Saved Projects",
              style: TextStyle(fontSize: Design.baseFontSize + 1, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          SizedBox(
            height: 50,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: allDirs.length,
              itemBuilder: (BuildContext context, int index) {
                final String path = allDirs[index];
                final String name = path.split(r'\').last;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: CustomTooltip(
                    message: "Right Click to Delete",
                    child: GestureDetector(
                      onSecondaryTapUp: (TapUpDetails e) {
                        if (!Directory('$baseDir\\$name').existsSync()) return;
                        Directory('$baseDir\\$name').deleteSync(recursive: true);
                        setState(() {
                          allDirs.remove(path);
                        });
                      },
                      child: ActionChip(
                        avatar: const Icon(Icons.folder_zip_rounded, size: 16),
                        label: Text(name, style: TextStyle(fontSize: Design.baseFontSize + 2)),
                        onPressed: () => widget.onSelected(path),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}
