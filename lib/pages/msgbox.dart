import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../logic/app_startup.dart';
import '../models/classes/boxes/boxes_base.dart';
import '../models/settings.dart';
import '../models/theme.dart';
import '../models/win32/win32.dart';
import '../platform/windows/win32_api.dart';

const Size _messageBoxSize = Size(420, 280);

Future<void> showMessage(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppStartup.initialize();
  await windowManager.ensureInitialized();
  const WindowOptions windowOptions = WindowOptions(
    size: _messageBoxSize,
    center: true,
    backgroundColor: Colors.transparent,
    skipTaskbar: true,
    titleBarStyle: TitleBarStyle.hidden,
    alwaysOnTop: true,
    title: 'Tabame Message',
  );

  await Boxes.registerBoxes(justLoad: true);
  checkThemeChange();
  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.setAsFrameless();
    await windowManager.setHasShadow(false);
    await windowManager.show();
    await windowManager.focus();
  });

  runApp(MessageBoxApp(arguments));
}

class MessageBoxApp extends StatelessWidget {
  const MessageBoxApp(this.arguments, {super.key});

  final List<String> arguments;

  @override
  Widget build(BuildContext context) {
    ThemeMode scheduled = ThemeMode.system;
    final ThemeType themeType = user.themeType;
    if (themeType.index == 3) {
      scheduled = user.themeTypeMode == ThemeType.dark ? ThemeMode.dark : ThemeMode.light;
    }
    final ThemeMode themeMode =
        <ThemeMode>[ThemeMode.system, ThemeMode.light, ThemeMode.dark, scheduled][themeType.index];

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.getLightThemeData(context),
      darkTheme: AppTheme.getDarkThemeData(context),
      themeMode: themeMode,
      home: MessageBoxWindow(arguments),
    );
  }
}

class MessageBoxWindow extends StatefulWidget {
  const MessageBoxWindow(this.arguments, {super.key});

  final List<String> arguments;

  @override
  State<MessageBoxWindow> createState() => _MessageBoxWindowState();
}

class _MessageBoxWindowState extends State<MessageBoxWindow> with WindowListener {
  late final _MessageArguments _message = _MessageArguments.fromArgs(widget.arguments);
  late final FocusNode _focusNode = FocusNode();
  final GlobalKey _contentKey = GlobalKey();

  /// Keys that dismiss the message box. We only dismiss on key *release* and only if the
  /// matching key *press* was received by this window; otherwise the release (or the
  /// auto-repeat) would be delivered to the previously focused app after we close.
  static final Set<LogicalKeyboardKey> _closeKeys = <LogicalKeyboardKey>{
    LogicalKeyboardKey.escape,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  };
  final Set<LogicalKeyboardKey> _armedKeys = <LogicalKeyboardKey>{};
  final Stopwatch _openedFor = Stopwatch()..start();
  final List<Timer> _focusTimers = <Timer>[];
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _scheduleFocusRetries();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focusNode.requestFocus();
        _resizeWindow();
      }
      if (_message.speak.isNotEmpty) {
        Process.run(
          'powershell',
          <String>[
            '-WindowStyle',
            'Hidden',
            '-Command',
            "(New-Object -ComObject SAPI.SpVoice).Speak('${_message.speak.replaceAll("'", "''")}')",
          ],
        );
      }
    });
  }

  @override
  void dispose() {
    for (final Timer timer in _focusTimers) {
      timer.cancel();
    }
    _focusNode.dispose();
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowBlur() {
    // Windows' foreground lock can hand focus back to the previous app right after we
    // appear. During the first seconds, take it back.
    if (!_closing && _openedFor.elapsedMilliseconds < 3000) {
      Timer(const Duration(milliseconds: 30), _ensureFocus);
    }
  }

  void _scheduleFocusRetries() {
    for (final int delay in <int>[0, 60, 150, 300, 600, 1000, 1600, 2500]) {
      _focusTimers.add(Timer(Duration(milliseconds: delay), _ensureFocus));
    }
  }

  void _ensureFocus() {
    if (_closing || !mounted) return;
    try {
      final int hwnd = Win32.getMainHandle();
      if (hwnd != 0 && GetForegroundWindow() != hwnd) {
        Win32.activateWindow(hwnd);
        unawaited(windowManager.focus());
      }
    } catch (_) {}
    if (!_focusNode.hasPrimaryFocus) _focusNode.requestFocus();
  }

  void _handleKey(KeyEvent e) {
    if (!_closeKeys.contains(e.logicalKey)) return;
    if (e is KeyDownEvent) {
      // Ignore presses in the first instant so a key that was being typed into the
      // previous app doesn't instantly dismiss the box.
      if (_openedFor.elapsedMilliseconds >= 300) _armedKeys.add(e.logicalKey);
    } else if (e is KeyUpEvent && _armedKeys.remove(e.logicalKey)) {
      _exit();
    }
  }

  void _exit() {
    if (_closing) return;
    _closing = true;
    windowManager.close();
  }

  Future<void> _resizeWindow() async {
    // Manual resize disabled to prevent layout breakage with fixed 4-line container
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Color accent = Design.accent;
    final Color panelBase = scheme.surface;
    final Color panelOutline = accent.withValues(alpha: 0.16);
    final Color panelGlow = accent.withValues(alpha: 0.10);
    final Color headerTint = Color.alphaBlend(accent.withValues(alpha: 0.12), panelBase.withValues(alpha: 0.98));
    final Color contentTint = Color.alphaBlend(accent.withValues(alpha: 0.05), panelBase.withValues(alpha: 0.94));
    final Color bodyText = scheme.onSurface.withValues(alpha: 0.86);
    final Color secondaryText = scheme.onSurface.withValues(alpha: 0.58);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: KeyboardListener(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: _handleKey,
        child: Center(
          child: Semantics(
            label: 'Alert Dialog',
            namesRoute: true,
            scopesRoute: true,
            explicitChildNodes: true,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  final double screenWidth = MediaQuery.of(context).size.width;
                  final double boxWidth = screenWidth < 440 ? screenWidth * 0.94 : 420.0;

                  return Container(
                    key: _contentKey,
                    width: boxWidth,
                    constraints: const BoxConstraints(maxWidth: 420),
                    // padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: scheme.shadow.withValues(alpha: 0.18),
                          blurRadius: 32,
                          offset: const Offset(0, 16),
                        ),
                        BoxShadow(
                          color: panelGlow.withValues(alpha: 0.08),
                          blurRadius: 20,
                          spreadRadius: 2,
                        ),
                      ],
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[
                          panelBase.withValues(alpha: 0.98),
                          Color.alphaBlend(accent.withValues(alpha: 0.08), panelBase.withValues(alpha: 0.96)),
                        ],
                      ),
                      border: Border.all(color: panelOutline),
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: scheme.onSurface.withValues(alpha: 0.08)),
                        color: panelBase.withValues(alpha: 0.88),
                      ),
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onPanStart: (DragStartDetails details) {
                          windowManager.startDragging();
                        },
                        child: Column(
                          children: <Widget>[
                            Container(
                              padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
                              decoration: BoxDecoration(
                                  borderRadius: const BorderRadius.vertical(top: Radius.circular(17)),
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: <Color>[
                                      headerTint,
                                      Color.alphaBlend(
                                          accent.withValues(alpha: 0.04), panelBase.withValues(alpha: 0.94)),
                                    ],
                                  ),
                                  border: Border(bottom: BorderSide(color: scheme.onSurface.withValues(alpha: 0.08)))),
                              child: Row(
                                children: <Widget>[
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: 0.13),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: accent.withValues(alpha: 0.22)),
                                    ),
                                    child: Icon(Icons.info_rounded, color: accent, size: 20),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          _message.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleMedium?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.1,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'Tabame message',
                                          style: theme.textTheme.bodySmall?.copyWith(
                                            color: secondaryText,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              height: 1,
                              color: scheme.onSurface.withValues(alpha: 0.08),
                            ),
                            Expanded(
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
                                decoration: BoxDecoration(
                                  color: contentTint,
                                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(17)),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: <Widget>[
                                    SizedBox(
                                      height: 18 * 1.45 * 4, // Exactly 4 lines
                                      child: Center(
                                        child: SingleChildScrollView(
                                          child: SelectableText(
                                            _message.message,
                                            textAlign: TextAlign.center,
                                            style: theme.textTheme.bodyLarge?.copyWith(
                                              height: 1.45,
                                              fontSize: 18,
                                              color: bodyText,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 20),
                                    FilledButton(
                                      onPressed: _exit,
                                      style: FilledButton.styleFrom(
                                        backgroundColor: accent,
                                        foregroundColor: theme.colorScheme.surface,
                                        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 16),
                                        elevation: 0,
                                        textStyle: theme.textTheme.labelLarge?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.5,
                                        ),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                      ),
                                      child: const Text('OK'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MessageArguments {
  const _MessageArguments({
    required this.title,
    required this.message,
    required this.speak,
  });

  final String title;
  final String message;
  final String speak;

  factory _MessageArguments.fromArgs(List<String> args) {
    return _MessageArguments(
      title: _readValue(args, '-title', fallback: 'Tabame'),
      message: _readValue(args, '-message', fallback: 'No message provided.'),
      speak: _readValue(args, '-speak', fallback: ''),
    );
  }

  static String _readValue(List<String> args, String key, {required String fallback}) {
    final int index = args.lastIndexOf(key);
    if (index == -1 || index + 1 >= args.length) return fallback;
    final String value = args[index + 1].trim();
    if (value.startsWith('-')) return fallback;
    return value.isEmpty ? fallback : value;
  }
}
