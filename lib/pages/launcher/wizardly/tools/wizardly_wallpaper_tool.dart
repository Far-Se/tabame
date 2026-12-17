import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../models/classes/boxes.dart';
import '../../../../models/classes/saved_maps.dart';
import '../../../../models/win32/mixed.dart';
import '../../../../models/win32/win_utils.dart';
import '../../../../platform/file_picker_service.dart';
import '../../../../platform/windows/tabamewin32_api.dart';
import '../../../../services/wallpaper_service.dart';
import '../../../../widgets/widgets/windows_scroll.dart';
import '../wizardly_kit.dart';

const List<String> _wallpaperExtensions = <String>['jpg', 'jpeg', 'png', 'bmp', 'gif', 'webp'];

bool _isWallpaperImage(String path) {
  final int dot = path.lastIndexOf('.');
  return dot >= 0 && _wallpaperExtensions.contains(path.substring(dot + 1).toLowerCase());
}

String _clock(int hour, int minute) => '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

/// Parses `9`, `9:30`, `0930` or `21.15` into hour and minute.
(int, int)? _parseClock(String text) {
  final String value = text.trim();
  final RegExpMatch? match = RegExp(r'^(\d{1,2})(?:[:.h]?(\d{2}))?$').firstMatch(value) ??
      RegExp(r'^(\d{1,2})[:.](\d{1,2})$').firstMatch(value);
  if (match == null) return null;
  final int hour = int.parse(match.group(1)!);
  final int minute = int.tryParse(match.group(2) ?? '0') ?? 0;
  if (hour > 23 || minute > 59) return null;
  return (hour, minute);
}

/// `wiz wall`: the wallpaper schedules as a list with a 24-hour timeline and an
/// editor for the selected schedule. The query filters schedules by name.
class WizardlyWallpaperTool extends StatefulWidget {
  const WizardlyWallpaperTool({super.key, required this.query});

  final String query;

  @override
  State<WizardlyWallpaperTool> createState() => _WizardlyWallpaperToolState();
}

class _WizardlyWallpaperToolState extends WizardlyToolState<WizardlyWallpaperTool> {
  static const double _rowHeight = 44;

  final TextEditingController _name = TextEditingController();
  final TextEditingController _start = TextEditingController();
  final TextEditingController _end = TextEditingController();
  final TextEditingController _interval = TextEditingController();
  final FocusNode _nameFocus = FocusNode(debugLabel: 'Wallpaper schedule name');
  final ScrollController _scroll = ScrollController();

  late List<WallpaperSchedule> _schedules;
  String? _selectedId;
  Timer? _saveDebounce;
  Timer? _clockTick;
  bool _startError = false;
  bool _endError = false;

  /// Images found in each schedule folder, so the preview does not list the
  /// folder on every build.
  final Map<String, List<String>> _folderImages = <String, List<String>>{};

  List<WallpaperSchedule> get _visible {
    final String filter = widget.query.trim().toLowerCase();
    if (filter.isEmpty) return _schedules;
    return _schedules.where((WallpaperSchedule s) => s.name.toLowerCase().contains(filter)).toList();
  }

  WallpaperSchedule? get _selected {
    for (final WallpaperSchedule s in _schedules) {
      if (s.id == _selectedId) return s;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _schedules = List<WallpaperSchedule>.of(Boxes.wallpaperSchedules);
    _select(_schedules.isEmpty ? null : _schedules.first);
    // Keeps the "now" marker and the active badges current.
    _clockTick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant WizardlyWallpaperTool oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query == oldWidget.query) return;
    final List<WallpaperSchedule> visible = _visible;
    if (_selected != null && visible.contains(_selected)) return;
    _select(visible.isEmpty ? null : visible.first);
  }

  @override
  void dispose() {
    if (_saveDebounce?.isActive ?? false) {
      _saveDebounce!.cancel();
      unawaited(_persist());
    }
    _clockTick?.cancel();
    _name.dispose();
    _start.dispose();
    _end.dispose();
    _interval.dispose();
    _nameFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _select(WallpaperSchedule? schedule) {
    _selectedId = schedule?.id;
    _name.text = schedule?.name ?? '';
    _start.text = schedule == null ? '' : _clock(schedule.startHour, schedule.startMinute);
    _end.text = schedule == null ? '' : _clock(schedule.endHour, schedule.endMinute);
    _interval.text = schedule == null ? '' : '${schedule.shuffleDelayMinutes}';
    _startError = false;
    _endError = false;
    if (mounted) setState(() {});
    if (schedule != null) _ensureVisible(schedule);
  }

  void _ensureVisible(WallpaperSchedule schedule) {
    final int index = _visible.indexOf(schedule);
    if (index < 0 || !_scroll.hasClients) return;
    final double top = index * _rowHeight;
    final ScrollPosition position = _scroll.position;
    if (top < position.pixels) {
      _scroll.jumpTo(top.clamp(0.0, position.maxScrollExtent));
    } else if (top + _rowHeight > position.pixels + position.viewportDimension) {
      _scroll.jumpTo((top + _rowHeight - position.viewportDimension).clamp(0.0, position.maxScrollExtent));
    }
  }

  Future<void> _persist() async {
    Boxes.wallpaperSchedules = _schedules;
    await Boxes.updateSettings('wallpaperSchedules', _schedules);
    WallpaperService.instance.forceUpdate();
  }

  /// Saves now, for discrete changes (toggles, chips, pickers).
  void _save() {
    _saveDebounce?.cancel();
    setState(() {});
    unawaited(_persist());
  }

  /// Saves shortly after typing stops.
  void _saveSoon() {
    setState(() {});
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 600), () => unawaited(_persist()));
  }

  void _add() {
    final DateTime now = DateTime.now();
    final WallpaperSchedule schedule = WallpaperSchedule(
      id: now.millisecondsSinceEpoch.toString(),
      name: 'Schedule ${_schedules.length + 1}',
      startHour: 9,
      startMinute: 0,
      endHour: 17,
      endMinute: 0,
      images: <String>[],
    );
    _schedules.add(schedule);
    WizardlyScope.of(context).setToolQuery('');
    _select(schedule);
    _save();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _nameFocus.requestFocus();
      _name.selection = TextSelection(baseOffset: 0, extentOffset: _name.text.length);
    });
  }

  void _delete(WallpaperSchedule schedule) {
    final int index = _visible.indexOf(schedule);
    _schedules.remove(schedule);
    final List<WallpaperSchedule> visible = _visible;
    _select(visible.isEmpty ? null : visible[index.clamp(0, visible.length - 1)]);
    _save();
  }

  void _toggle(WallpaperSchedule schedule) {
    schedule.enabled = !schedule.enabled;
    _save();
  }

  void _setTime(String text, {required bool start}) {
    final WallpaperSchedule? schedule = _selected;
    if (schedule == null) return;
    final (int, int)? time = _parseClock(text);
    setState(() => start ? _startError = time == null : _endError = time == null);
    if (time == null) return;
    if (start) {
      schedule.startHour = time.$1;
      schedule.startMinute = time.$2;
    } else {
      schedule.endHour = time.$1;
      schedule.endMinute = time.$2;
    }
    _saveSoon();
  }

  void _normalizeTimeField({required bool start}) {
    final WallpaperSchedule? schedule = _selected;
    if (schedule == null) return;
    final TextEditingController field = start ? _start : _end;
    field.text =
        start ? _clock(schedule.startHour, schedule.startMinute) : _clock(schedule.endHour, schedule.endMinute);
    setState(() => start ? _startError = false : _endError = false);
  }

  Future<void> _pickFolder(WallpaperSchedule schedule) async {
    if (!FilePickerService.instance.isAvailable) {
      WizardlyScope.of(context).showMessage(FilePickerService.instance.unavailableReason);
      return;
    }
    final Directory? directory = await (DirectoryPicker()
          ..title = 'Wallpapers folder'
          ..initialDirectory = schedule.folderPath)
        .getDirectoryAsync();
    if (directory == null || !mounted) return;
    schedule.folderPath = directory.path;
    schedule.images = <String>[];
    schedule.currentImageIndex = 0;
    _folderImages.remove(directory.path);
    _save();
  }

  Future<void> _pickImages(WallpaperSchedule schedule) async {
    if (!FilePickerService.instance.isAvailable) {
      WizardlyScope.of(context).showMessage(FilePickerService.instance.unavailableReason);
      return;
    }
    final List<File> files = await (OpenFilePicker()
          ..title = 'Wallpaper images'
          ..filterSpecification = <String, String>{
            'Images': _wallpaperExtensions.map((String e) => '*.$e').join(';'),
          })
        .getFilesAsync();
    if (files.isEmpty || !mounted) return;
    final bool wasFolder = (schedule.folderPath ?? '').isNotEmpty;
    schedule.folderPath = null;
    schedule.images = <String>{
      if (!wasFolder) ...schedule.images,
      ...files.map((File f) => f.path),
    }.toList();
    _save();
  }

  void _removeImage(WallpaperSchedule schedule, String path) {
    schedule.images = List<String>.of(schedule.images)..remove(path);
    if (schedule.currentImageIndex >= schedule.images.length) schedule.currentImageIndex = 0;
    _save();
  }

  List<String> _imagesOf(WallpaperSchedule schedule) {
    final String folder = schedule.folderPath ?? '';
    if (folder.isEmpty) return schedule.images;
    return _folderImages.putIfAbsent(folder, () {
      try {
        return Directory(folder).listSync().whereType<File>().map((File f) => f.path).where(_isWallpaperImage).toList();
      } catch (_) {
        return <String>[];
      }
    });
  }

  bool _isActive(WallpaperSchedule schedule, DateTime now) {
    if (!schedule.enabled) return false;
    final int current = now.hour * 60 + now.minute;
    final int start = schedule.startHour * 60 + schedule.startMinute;
    final int end = schedule.endHour * 60 + schedule.endMinute;
    return start <= end ? current >= start && current <= end : current >= start || current <= end;
  }

  String _monitorLabel(int index) => index < 0 ? 'All monitors' : 'Monitor ${index + 1}';

  @override
  KeyEventResult handleKey(KeyEvent event) {
    if (!isWizardlyKeyDown(event)) return KeyEventResult.ignored;
    final bool ctrl = HardwareKeyboard.instance.isControlPressed;
    final LogicalKeyboardKey key = event.logicalKey;
    final List<WallpaperSchedule> visible = _visible;
    final WallpaperSchedule? selected = _selected;
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      if (visible.isEmpty) return KeyEventResult.handled;
      final int index = selected == null ? -1 : visible.indexOf(selected);
      _select(visible[stepWizardlyIndex(index, key == LogicalKeyboardKey.arrowDown ? 1 : -1, visible.length)]);
      return KeyEventResult.handled;
    }
    if (!ctrl) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.keyN) {
      _add();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyD && selected != null) {
      _toggle(selected);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyR) {
      WallpaperService.instance.forceUpdate();
      WizardlyScope.of(context).showMessage('Wallpapers refreshed for the active schedules.');
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void submit() {
    if (_selected == null) {
      _add();
      return;
    }
    _nameFocus.requestFocus();
    _name.selection = TextSelection.collapsed(offset: _name.text.length);
  }

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    final DateTime now = DateTime.now();
    final List<WallpaperSchedule> visible = _visible;
    final WallpaperSchedule? selected = _selected;
    final bool hasWallpaper = WinUtils.hasDesktopWallpaper();

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      if (!hasWallpaper)
        const WizNotice(
          'The desktop background is not set to Picture, so schedules will not change it.',
          icon: Icons.warning_amber_rounded,
          color: WizStyle.warning,
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: _Timeline(
          schedules: _schedules,
          selectedId: _selectedId,
          now: now,
          onSelect: _select,
        ),
      ),
      Expanded(
        child: _schedules.isEmpty
            ? WizEmpty(
                Icons.wallpaper_rounded,
                'No wallpaper schedules',
                'A schedule rotates wallpapers from a folder or a set of images between two times of day.',
                action: WizButton('New schedule', Icons.add_rounded, _add),
              )
            : LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
                final bool wide = constraints.maxWidth >= 600;
                final Widget list = _buildList(s, visible, now);
                final Widget editor = selected == null
                    ? const WizEmpty(
                        Icons.search_off_rounded, 'No schedule matches', 'Clear the search to see all schedules.')
                    : _buildEditor(s, selected);
                if (wide) {
                  return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                    SizedBox(width: constraints.maxWidth * 0.42, child: list),
                    VerticalDivider(width: 1, color: s.line),
                    Expanded(child: editor),
                  ]);
                }
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                  SizedBox(height: constraints.maxHeight * 0.38, child: list),
                  Divider(height: 1, color: s.line),
                  Expanded(child: editor),
                ]);
              }),
      ),
      const WizHints(<(String, String)>[
        ('↑↓', 'select'),
        ('Enter', 'edit name'),
        ('Ctrl+D', 'on/off'),
        ('Ctrl+N', 'new'),
        ('Ctrl+R', 'apply now'),
      ]),
    ]);
  }

  Widget _buildList(WizStyle s, List<WallpaperSchedule> visible, DateTime now) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      WizPaneHeader('Schedules', count: '${visible.length}', trailing: <Widget>[
        WizIconButton(Icons.add_rounded, 'New schedule (Ctrl+N)', _add),
      ]),
      Expanded(
        child: ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemExtent: _rowHeight,
          itemCount: visible.length,
          itemBuilder: (BuildContext context, int index) {
            final WallpaperSchedule schedule = visible[index];
            final bool active = _isActive(schedule, now);
            final String folder = schedule.folderPath ?? '';
            final String source = folder.isNotEmpty
                ? folder.split(RegExp(r'[\\/]')).where((String part) => part.isNotEmpty).last
                : '${schedule.images.length} image${schedule.images.length == 1 ? '' : 's'}';
            return WizRow(
              selected: schedule.id == _selectedId,
              dimmed: !schedule.enabled,
              onTap: () => _select(schedule),
              onDoubleTap: () => _toggle(schedule),
              child: Row(children: <Widget>[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: active ? WizStyle.success : (schedule.enabled ? s.accent.withValues(alpha: 0.5) : s.faint),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(schedule.name.isEmpty ? 'Untitled' : schedule.name,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(12, weight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text('${_monitorLabel(schedule.monitorIndex)} · $source',
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: s.text(10.5, color: s.muted)),
                      ]),
                ),
                const SizedBox(width: 6),
                Text(
                  '${_clock(schedule.startHour, schedule.startMinute)}–${_clock(schedule.endHour, schedule.endMinute)}',
                  style: s.text(11, color: active ? WizStyle.success : s.muted, tabular: true, weight: FontWeight.w600),
                ),
              ]),
            );
          },
        ),
      ),
    ]);
  }

  Widget _buildEditor(WizStyle s, WallpaperSchedule schedule) {
    final List<int> monitors = Monitor.list;
    final List<String> images = _imagesOf(schedule);
    final String folder = schedule.folderPath ?? '';
    final bool overnight = schedule.endHour * 60 + schedule.endMinute < schedule.startHour * 60 + schedule.startMinute;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      WizPaneHeader('Schedule', trailing: <Widget>[
        WizChip(schedule.enabled ? 'Enabled' : 'Disabled',
            selected: schedule.enabled, onTap: () => _toggle(schedule), tooltip: 'Ctrl+D'),
        const SizedBox(width: 4),
        WizIconButton(Icons.refresh_rounded, 'Apply now (Ctrl+R)', WallpaperService.instance.forceUpdate),
        WizConfirmButton(
          icon: Icons.delete_outline_rounded,
          tooltip: 'Delete schedule',
          confirmLabel: 'Delete',
          onConfirmed: () => _delete(schedule),
        ),
      ]),
      Expanded(
        child: WindowsScrollView(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            WizField(
              controller: _name,
              focusNode: _nameFocus,
              label: 'Name',
              onChanged: (String value) {
                schedule.name = value;
                _saveSoon();
              },
              onSubmitted: (_) => WizardlyScope.of(context).focusSearch(),
            ),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: <Widget>[
              Expanded(
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onFocusChange: (bool focused) {
                    if (!focused) _normalizeTimeField(start: true);
                  },
                  child: WizField(
                    controller: _start,
                    label: 'From',
                    hint: '09:00',
                    mono: true,
                    error: _startError,
                    onChanged: (String value) => _setTime(value, start: true),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onFocusChange: (bool focused) {
                    if (!focused) _normalizeTimeField(start: false);
                  },
                  child: WizField(
                    controller: _end,
                    label: overnight ? 'Until (next day)' : 'Until',
                    hint: '17:00',
                    mono: true,
                    error: _endError,
                    onChanged: (String value) => _setTime(value, start: false),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: WizField(
                  controller: _interval,
                  label: 'Every (min)',
                  hint: '30',
                  mono: true,
                  keyboardType: TextInputType.number,
                  onChanged: (String value) {
                    final int? minutes = int.tryParse(value.trim());
                    if (minutes == null) return;
                    schedule.shuffleDelayMinutes = minutes.clamp(0, 9999);
                    _saveSoon();
                  },
                ),
              ),
            ]),
            const SizedBox(height: 12),
            Text('MONITOR', style: s.label),
            const SizedBox(height: 5),
            Wrap(spacing: 5, runSpacing: 5, children: <Widget>[
              WizChip('All', selected: schedule.monitorIndex < 0, onTap: () {
                schedule.monitorIndex = -1;
                _save();
              }),
              for (int i = 0; i < monitors.length; i++)
                WizChip('${i + 1}', icon: Icons.desktop_windows_outlined, selected: schedule.monitorIndex == i,
                    onTap: () {
                  schedule.monitorIndex = i;
                  _save();
                }),
            ]),
            const SizedBox(height: 12),
            Text('FIT', style: s.label),
            const SizedBox(height: 5),
            Wrap(spacing: 5, runSpacing: 5, children: <Widget>[
              for (final WallpaperFillMode mode in WallpaperFillMode.values)
                WizChip(
                  mode.name[0].toUpperCase() + mode.name.substring(1),
                  selected: schedule.fillMode == mode.index,
                  onTap: () {
                    schedule.fillMode = mode.index;
                    _save();
                  },
                ),
            ]),
            const SizedBox(height: 12),
            Text('SOURCE', style: s.label),
            const SizedBox(height: 5),
            WizPathBar(
              path: folder,
              placeholder: schedule.images.isEmpty
                  ? 'Pick a folder of wallpapers'
                  : 'Using ${schedule.images.length} picked images',
              onPick: () => unawaited(_pickFolder(schedule)),
              pickLabel: 'Folder',
              trailing: <Widget>[
                const SizedBox(width: 6),
                WizButton('Images', Icons.add_photo_alternate_outlined, () => unawaited(_pickImages(schedule)),
                    quiet: true, tooltip: folder.isEmpty ? 'Add images' : 'Replace the folder with picked images'),
              ],
            ),
            const SizedBox(height: 8),
            if (images.isEmpty)
              Text(folder.isEmpty ? 'No images yet.' : 'This folder has no images.', style: s.text(11, color: s.faint))
            else
              _Thumbnails(
                images: images,
                current: schedule.currentImageIndex,
                onRemove: folder.isEmpty ? (String path) => _removeImage(schedule, path) : null,
              ),
          ]),
        ),
      ),
    ]);
  }
}

/// A 24-hour strip with one lane per enabled schedule and a marker for now.
class _Timeline extends StatelessWidget {
  const _Timeline({required this.schedules, required this.selectedId, required this.now, required this.onSelect});

  final List<WallpaperSchedule> schedules;
  final String? selectedId;
  final DateTime now;
  final ValueChanged<WallpaperSchedule> onSelect;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    final List<WallpaperSchedule> lanes = schedules.where((WallpaperSchedule e) => e.enabled).take(4).toList();
    const double laneHeight = 7;
    const double laneGap = 3;
    final double height = 4 + (lanes.isEmpty ? 1 : lanes.length) * (laneHeight + laneGap);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        double x(int hour, int minute) => width * (hour * 60 + minute) / (24 * 60);
        final List<Widget> bars = <Widget>[];
        for (int lane = 0; lane < lanes.length; lane++) {
          final WallpaperSchedule schedule = lanes[lane];
          final double top = 2 + lane * (laneHeight + laneGap);
          final double start = x(schedule.startHour, schedule.startMinute);
          final double end = x(schedule.endHour, schedule.endMinute);
          final List<(double, double)> spans =
              end >= start ? <(double, double)>[(start, end)] : <(double, double)>[(start, width), (0, end)];
          final bool selected = schedule.id == selectedId;
          for (final (double left, double right) in spans) {
            bars.add(Positioned(
              left: left,
              top: top,
              width: (right - left).clamp(2.0, width),
              height: laneHeight,
              child: Tooltip(
                message:
                    '${schedule.name} · ${_clock(schedule.startHour, schedule.startMinute)}–${_clock(schedule.endHour, schedule.endMinute)}',
                waitDuration: const Duration(milliseconds: 400),
                child: GestureDetector(
                  onTap: () => onSelect(schedule),
                  child: Container(
                    decoration: BoxDecoration(
                      color: s.accent.withValues(alpha: selected ? 0.85 : 0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ));
          }
        }
        return Container(
          height: height,
          decoration: BoxDecoration(
            color: s.panel,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: s.line),
          ),
          child: Stack(clipBehavior: Clip.none, children: <Widget>[
            for (int hour = 6; hour < 24; hour += 6)
              Positioned(left: x(hour, 0), top: 0, bottom: 0, child: Container(width: 1, color: s.line)),
            ...bars,
            Positioned(
              left: x(now.hour, now.minute) - 1,
              top: -2,
              bottom: -2,
              child: Container(width: 2, color: WizStyle.success),
            ),
          ]),
        );
      }),
      const SizedBox(height: 3),
      Row(children: <Widget>[
        for (final String hour in <String>['00', '06', '12', '18', '24'])
          Expanded(
            child: Text(hour,
                textAlign: hour == '00'
                    ? TextAlign.left
                    : hour == '24'
                        ? TextAlign.right
                        : TextAlign.center,
                style: s.text(9, color: s.faint, tabular: true)),
          ),
      ]),
    ]);
  }
}

class _Thumbnails extends StatelessWidget {
  const _Thumbnails({required this.images, required this.current, this.onRemove});

  static const int _limit = 12;

  final List<String> images;
  final int current;
  final ValueChanged<String>? onRemove;

  @override
  Widget build(BuildContext context) {
    final WizStyle s = WizStyle.of(context);
    final int shown = images.length.clamp(0, _limit);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
      Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
        for (int i = 0; i < shown; i++)
          Tooltip(
            message: images[i],
            waitDuration: const Duration(milliseconds: 600),
            child: Container(
              width: 72,
              height: 46,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                border: Border.all(
                  color: i == current ? s.accent : s.line,
                  width: i == current ? 1.5 : 1,
                ),
              ),
              child: Stack(fit: StackFit.expand, children: <Widget>[
                Image.file(
                  File(images[i]),
                  fit: BoxFit.cover,
                  cacheWidth: 144,
                  errorBuilder: (BuildContext context, Object error, StackTrace? stack) =>
                      Icon(Icons.broken_image_outlined, size: 16, color: s.faint),
                ),
                if (onRemove != null)
                  Positioned(
                    right: 1,
                    top: 1,
                    child: InkWell(
                      canRequestFocus: false,
                      onTap: () => onRemove!(images[i]),
                      child: Container(
                        padding: const EdgeInsets.all(1),
                        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(2)),
                        child: const Icon(Icons.close_rounded, size: 11, color: Colors.white),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
      ]),
      if (images.length > shown) ...<Widget>[
        const SizedBox(height: 5),
        Text('+ ${images.length - shown} more', style: s.text(10.5, color: s.muted)),
      ],
    ]);
  }
}
