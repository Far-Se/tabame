import 'cli_ansi.dart';

enum CliLineKind {
  /// Standard output.
  output,

  /// Standard error.
  error,

  /// What the user typed into the session.
  input,

  /// Notes from Tabame: started, stopped, exited with code N.
  system,
}

class CliLine {
  CliLine(this.seq, this.spans, this.kind);

  /// Increases by one for every line a buffer ever held; stable across trims.
  final int seq;
  final List<CliSpan> spans;
  final CliLineKind kind;

  String get text => spans.map((CliSpan span) => span.text).join();
}

/// The text still waiting for its line break on one stream.
class _PendingLine {
  _PendingLine(this.kind);

  final CliLineKind kind;
  final StringBuffer raw = StringBuffer();

  /// The style where [raw] starts.
  CliTextStyle style = CliTextStyle.plain;

  /// A `\r` arrived last; a `\n` next makes it a line break, anything else
  /// starts the line over (progress bars redraw a line this way).
  bool carriageReturn = false;
}

/// The scrollback of one session: complete lines plus the partial line of each
/// stream, kept to [maxLines] lines.
class CliOutputBuffer {
  CliOutputBuffer({this.maxLines = 4000, this.maxLineLength = 4000});

  final int maxLines;

  /// Longer lines are broken, so one runaway line cannot stall the view.
  final int maxLineLength;

  final List<CliLine> _lines = <CliLine>[];
  final Map<CliLineKind, _PendingLine> _pending = <CliLineKind, _PendingLine>{};
  int _nextSeq = 0;
  int _droppedLines = 0;

  /// Bumped on every change, so a view can tell whether to repaint.
  int revision = 0;

  /// Lines that fell off the top.
  int get droppedLines => _droppedLines;

  List<CliLine> get lines => _lines;

  /// Partial lines still waiting for a line break, as they would show now.
  List<CliLine> get pendingLines {
    final List<CliLine> result = <CliLine>[];
    int seq = _nextSeq;
    for (final _PendingLine pending in _pending.values) {
      if (pending.raw.isEmpty) continue;
      result.add(CliLine(seq++, CliAnsiParser(pending.style).parse(pending.raw.toString()), pending.kind));
    }
    return result;
  }

  bool get isEmpty => _lines.isEmpty && _pending.values.every((_PendingLine pending) => pending.raw.isEmpty);

  /// Adds terminal text from a stream. [kind] is [CliLineKind.output] or
  /// [CliLineKind.error].
  void write(String text, {CliLineKind kind = CliLineKind.output}) {
    if (text.isEmpty) return;
    final _PendingLine pending = _pending.putIfAbsent(kind, () => _PendingLine(kind));
    for (int i = 0; i < text.length; i++) {
      final int unit = text.codeUnitAt(i);
      if (pending.carriageReturn) {
        // `\r\r\n` (text-mode writes of `\r\n`) is still one line break.
        if (unit == 0x0D) continue;
        pending.carriageReturn = false;
        if (unit == 0x0A) {
          _commit(pending);
          continue;
        }
        _restartLine(pending);
      }
      if (unit == 0x0A) {
        _commit(pending);
      } else if (unit == 0x0D) {
        pending.carriageReturn = true;
      } else if (unit == 0x08) {
        _backspace(pending);
      } else {
        pending.raw.writeCharCode(unit);
        if (pending.raw.length >= maxLineLength && unit != 0x1B) _commit(pending);
      }
    }
    revision++;
  }

  /// Adds a whole line of [kind] ([CliLineKind.system] or [CliLineKind.input]),
  /// after whatever partial output came before it.
  void addLine(String text, CliLineKind kind) {
    flush();
    for (final String line in text.split('\n')) {
      _append(CliLine(_nextSeq++, <CliSpan>[CliSpan(line.replaceAll('\r', ''))], kind));
    }
    revision++;
  }

  /// Turns partial lines into complete ones, e.g. when the process ends.
  void flush() {
    for (final _PendingLine pending in _pending.values) {
      pending.carriageReturn = false;
      if (pending.raw.isNotEmpty) _commit(pending);
    }
  }

  void clear() {
    _lines.clear();
    _pending.clear();
    _droppedLines = 0;
    revision++;
  }

  /// The text as plain lines, without colors.
  String get plainText {
    final StringBuffer out = StringBuffer();
    for (final CliLine line in <CliLine>[..._lines, ...pendingLines]) {
      if (line.kind == CliLineKind.input) out.write('> ');
      out.writeln(line.text);
    }
    return out.toString();
  }

  void _commit(_PendingLine pending) {
    final CliAnsiParser parser = CliAnsiParser(pending.style);
    final List<CliSpan> spans = parser.parse(pending.raw.toString());
    pending.raw.clear();
    pending.style = parser.style;
    _append(CliLine(_nextSeq++, spans, pending.kind));
  }

  /// Drops the line so far (keeping any style it switched on) after a lone `\r`.
  void _restartLine(_PendingLine pending) {
    if (pending.raw.isEmpty) return;
    final CliAnsiParser parser = CliAnsiParser(pending.style)..parse(pending.raw.toString());
    pending.style = parser.style;
    pending.raw.clear();
  }

  void _backspace(_PendingLine pending) {
    if (pending.raw.isEmpty) return;
    final String raw = pending.raw.toString();
    // Only printable text is erased; an escape sequence at the end stays whole.
    final int escape = raw.lastIndexOf('\x1B');
    if (escape >= 0 && _escapeEnd(raw, escape) >= raw.length) return;
    pending.raw
      ..clear()
      ..write(raw.substring(0, raw.length - 1));
  }

  /// The index just past the escape sequence starting at [start].
  static int _escapeEnd(String raw, int start) {
    if (start + 1 >= raw.length) return raw.length;
    if (raw.codeUnitAt(start + 1) != 0x5B) return start + 2;
    for (int i = start + 2; i < raw.length; i++) {
      final int unit = raw.codeUnitAt(i);
      if (unit >= 0x40 && unit <= 0x7E) return i + 1;
    }
    return raw.length;
  }

  void _append(CliLine line) {
    _lines.add(line);
    // Trim in batches so a busy stream does not shift the list on every line.
    final int excess = _lines.length - maxLines;
    if (excess >= 200 || (excess > 0 && maxLines < 200)) {
      _lines.removeRange(0, excess);
      _droppedLines += excess;
    }
  }
}
