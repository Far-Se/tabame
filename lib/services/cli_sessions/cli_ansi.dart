import 'package:flutter/foundation.dart';

// Terminal output parsing for CLI Book sessions: SGR colors and attributes
// become styled spans; cursor movement, titles and other control sequences are
// dropped, since the output is shown as a log rather than a screen.

/// A color as a terminal names it: a palette index (0–255) or a 24-bit value
/// from `38;2;r;g;b`. The view maps palette colors to the current theme.
@immutable
class CliColor {
  const CliColor.indexed(int index)
      : value = index,
        isRgb = false;
  const CliColor.rgb(int r, int g, int b)
      : value = (r << 16) | (g << 8) | b,
        isRgb = true;

  final int value;
  final bool isRgb;

  @override
  bool operator ==(Object other) => other is CliColor && other.value == value && other.isRgb == isRgb;

  @override
  int get hashCode => Object.hash(value, isRgb);
}

@immutable
class CliTextStyle {
  const CliTextStyle({
    this.foreground,
    this.background,
    this.bold = false,
    this.faint = false,
    this.italic = false,
    this.underline = false,
    this.inverse = false,
  });

  static const CliTextStyle plain = CliTextStyle();

  final CliColor? foreground;
  final CliColor? background;
  final bool bold;
  final bool faint;
  final bool italic;
  final bool underline;
  final bool inverse;

  bool get isPlain => this == plain;

  CliTextStyle copyWith({
    CliColor? foreground,
    CliColor? background,
    bool clearForeground = false,
    bool clearBackground = false,
    bool? bold,
    bool? faint,
    bool? italic,
    bool? underline,
    bool? inverse,
  }) {
    return CliTextStyle(
      foreground: clearForeground ? null : foreground ?? this.foreground,
      background: clearBackground ? null : background ?? this.background,
      bold: bold ?? this.bold,
      faint: faint ?? this.faint,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
      inverse: inverse ?? this.inverse,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CliTextStyle &&
      other.foreground == foreground &&
      other.background == background &&
      other.bold == bold &&
      other.faint == faint &&
      other.italic == italic &&
      other.underline == underline &&
      other.inverse == inverse;

  @override
  int get hashCode => Object.hash(foreground, background, bold, faint, italic, underline, inverse);
}

@immutable
class CliSpan {
  const CliSpan(this.text, [this.style = CliTextStyle.plain]);

  final String text;
  final CliTextStyle style;
}

/// Splits one line of terminal text into styled spans. The style carries on
/// from line to line, as it does in a terminal.
class CliAnsiParser {
  CliAnsiParser([this.style = CliTextStyle.plain]);

  /// The style in effect where the next text starts.
  CliTextStyle style;

  static const int _esc = 0x1B;
  static const int _bel = 0x07;

  /// Parses [line] (no line breaks; carriage returns and backspaces already
  /// applied) starting from [style], and leaves [style] as the line ends it.
  List<CliSpan> parse(String line) {
    final List<CliSpan> spans = <CliSpan>[];
    final StringBuffer text = StringBuffer();
    int column = 0;

    void flush() {
      if (text.isEmpty) return;
      final String value = text.toString();
      text.clear();
      if (spans.isNotEmpty && spans.last.style == style) {
        spans[spans.length - 1] = CliSpan(spans.last.text + value, style);
      } else {
        spans.add(CliSpan(value, style));
      }
    }

    int i = 0;
    while (i < line.length) {
      final int unit = line.codeUnitAt(i);
      if (unit == _esc) {
        flush();
        i = _skipEscape(line, i);
        continue;
      }
      if (unit == 0x09) {
        final int spaces = 8 - column % 8;
        text.write(' ' * spaces);
        column += spaces;
        i++;
        continue;
      }
      if (unit < 0x20 || unit == 0x7F) {
        i++;
        continue;
      }
      text.writeCharCode(unit);
      column++;
      i++;
    }
    flush();
    return spans;
  }

  /// Consumes the escape sequence at [start]; returns the index after it.
  int _skipEscape(String line, int start) {
    int i = start + 1;
    if (i >= line.length) return i;
    final int kind = line.codeUnitAt(i);
    if (kind == 0x5B) {
      // CSI: ESC [ params intermediates final.
      i++;
      final int paramsStart = i;
      while (i < line.length) {
        final int unit = line.codeUnitAt(i);
        if (unit >= 0x40 && unit <= 0x7E) break;
        i++;
      }
      if (i >= line.length) return i;
      if (line.codeUnitAt(i) == 0x6D) _applySgr(line.substring(paramsStart, i));
      return i + 1;
    }
    if (kind == 0x5D || kind == 0x50 || kind == 0x5F || kind == 0x5E) {
      // OSC, DCS, APC, PM: up to BEL or ESC \.
      i++;
      while (i < line.length) {
        final int unit = line.codeUnitAt(i);
        if (unit == _bel) return i + 1;
        if (unit == _esc && i + 1 < line.length && line.codeUnitAt(i + 1) == 0x5C) return i + 2;
        i++;
      }
      return i;
    }
    // Two-character sequences (ESC 7, ESC =, ESC ( B, …).
    if (kind >= 0x20 && kind <= 0x2F && i + 1 < line.length) return i + 2;
    return i + 1;
  }

  void _applySgr(String params) {
    if (params.startsWith('?') || params.startsWith('>') || params.startsWith('=')) return;
    final List<int> codes = params.isEmpty
        ? const <int>[0]
        : params.split(RegExp('[;:]')).map((String part) => int.tryParse(part) ?? 0).toList();
    CliTextStyle next = style;
    for (int k = 0; k < codes.length; k++) {
      final int code = codes[k];
      switch (code) {
        case 0:
          next = CliTextStyle.plain;
        case 1:
          next = next.copyWith(bold: true);
        case 2:
          next = next.copyWith(faint: true);
        case 3:
          next = next.copyWith(italic: true);
        case 4:
          next = next.copyWith(underline: true);
        case 7:
          next = next.copyWith(inverse: true);
        case 21:
        case 22:
          next = next.copyWith(bold: false, faint: false);
        case 23:
          next = next.copyWith(italic: false);
        case 24:
          next = next.copyWith(underline: false);
        case 27:
          next = next.copyWith(inverse: false);
        case 39:
          next = next.copyWith(clearForeground: true);
        case 49:
          next = next.copyWith(clearBackground: true);
        case 38:
        case 48:
          final (CliColor? color, int used) = _extendedColor(codes, k + 1);
          k += used;
          if (color != null) {
            next = code == 38 ? next.copyWith(foreground: color) : next.copyWith(background: color);
          }
        default:
          if (code >= 30 && code <= 37) {
            next = next.copyWith(foreground: CliColor.indexed(code - 30));
          } else if (code >= 40 && code <= 47) {
            next = next.copyWith(background: CliColor.indexed(code - 40));
          } else if (code >= 90 && code <= 97) {
            next = next.copyWith(foreground: CliColor.indexed(code - 90 + 8));
          } else if (code >= 100 && code <= 107) {
            next = next.copyWith(background: CliColor.indexed(code - 100 + 8));
          }
      }
    }
    style = next;
  }

  /// Reads `5;n` or `2;r;g;b` after a 38/48; returns the color and how many
  /// codes it used.
  static (CliColor?, int) _extendedColor(List<int> codes, int at) {
    if (at >= codes.length) return (null, 0);
    if (codes[at] == 5 && at + 1 < codes.length) {
      return (CliColor.indexed(codes[at + 1].clamp(0, 255)), 2);
    }
    if (codes[at] == 2 && at + 3 < codes.length) {
      return (
        CliColor.rgb(codes[at + 1].clamp(0, 255), codes[at + 2].clamp(0, 255), codes[at + 3].clamp(0, 255)),
        4,
      );
    }
    return (null, 1);
  }
}
