part of '../launcher_design_builder.dart';

BoxDecoration _spriteOuterDecoration(Color surface) => BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.zero,
      border: Border.all(color: SpriteTokens.inks.ink, width: spriteOutline),
    );

/// The query sits in an inset name-entry box with a hard shadow. The drag
/// handle is held in an item slot at its left.
class _SpriteSearchBar extends StatelessWidget {
  const _SpriteSearchBar(this.content);

  final _LauncherSearchBarContent content;

  @override
  Widget build(BuildContext context) {
    final SpriteInks inks = SpriteTokens.inks;
    final bool highContrast = MediaQuery.highContrastOf(context);
    final Color outline = highContrast ? inks.text : inks.ink;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 13, 9),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: inks.well,
          border: Border.all(color: outline, width: 2),
          boxShadow: highContrast ? null : <BoxShadow>[BoxShadow(color: inks.drop, offset: const Offset(3, 3))],
        ).withLauncherCorners(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
          child: Row(children: <Widget>[
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: inks.ground,
                border: Border.all(color: outline, width: 2),
              ).withLauncherCorners(),
              child: content.dragHandle,
            ),
            const SizedBox(width: 10),
            Expanded(child: _LauncherSearchField(content)),
            const SizedBox(width: 8),
            // Reserved so the query does not reflow when a search starts.
            SizedBox(
              width: 18,
              height: 20,
              child: content.isSearching ? Center(child: SpriteCoin(inks: inks)) : null,
            ),
          ]),
        ),
      ),
    );
  }
}

/// Checkerboard board with stepped corners, dithered rim light, and a HUD
/// ledge for the result count and keys.
class SpriteLauncherFrame extends StatelessWidget {
  const SpriteLauncherFrame({super.key, required this.child, required this.resultCount});

  final Widget child;
  final int resultCount;

  @override
  Widget build(BuildContext context) {
    final SpriteInks inks = SpriteTokens.inks;
    // Square theme corners step like a pixel-art box. Rounded, squircle, and
    // bevelled corners follow the theme through LauncherSurface instead.
    final bool notched = Design.borderRadius < 0.5;
    final Widget frame = LauncherSurface(
      decoration: _spriteOuterDecoration(inks.ground),
      child: SpriteSurface(
        inks: inks,
        paintGround: false,
        child: Stack(children: <Widget>[
          Positioned.fill(child: SpriteFrame(inks: inks, bevel: spriteCell(context))),
          Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            Flexible(fit: FlexFit.loose, child: child),
            _SpriteFooter(inks: inks, resultCount: resultCount),
          ]),
          if (notched) Positioned.fill(child: SpriteFrame(inks: inks, notch: spriteOutline)),
        ]),
      ),
    );
    return notched ? ClipPath(clipper: const SpriteNotchClipper(), child: frame) : frame;
  }
}

class _SpriteFooter extends StatelessWidget {
  const _SpriteFooter({required this.inks, required this.resultCount});

  final SpriteInks inks;
  final int resultCount;

  @override
  Widget build(BuildContext context) {
    final bool highContrast = MediaQuery.highContrastOf(context);
    final bool plugin = Globals.isLauncherPluginActive;
    final Map<String, Color> keyInk = <String, Color>{'x': inks.text};
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 7),
      decoration: BoxDecoration(
        color: highContrast ? null : inks.shelf,
        border: Border(top: BorderSide(color: highContrast ? inks.text : inks.ink, width: 2)),
      ),
      child: Row(children: <Widget>[
        if (!plugin) ...<Widget>[
          SpriteGlyph(
            SpriteGlyphs.coin.first,
            colors: <String, Color>{
              'o': inks.ink,
              'a': inks.accent,
              'l': inks.accentLight,
              's': inks.accentShade,
            },
            pixel: 1.5,
          ),
          const SizedBox(width: 6),
        ],
        Text(
          plugin ? 'PLUGIN' : '$resultCount ${resultCount == 1 ? 'RESULT' : 'RESULTS'}',
          style: SpriteTokens.label(color: inks.text),
        ),
        const SizedBox(width: 16),
        // Hints are listed by priority. Ones that do not fit wrap to a second
        // line, which the fixed height clips away.
        Expanded(
          child: SizedBox(
            height: 18,
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 18,
              clipBehavior: Clip.hardEdge,
              children: <Widget>[
                _hint(SpriteGlyph(SpriteGlyphs.enter, colors: keyInk, pixel: 1.5), 'OPEN'),
                _hint(Text('TAB', style: SpriteTokens.label(color: inks.text)), 'ACTIONS'),
                _hint(SpriteGlyph(SpriteGlyphs.upDown, colors: keyInk, pixel: 1.5), 'MOVE'),
              ],
            ),
          ),
        ),
      ]),
    );
  }

  Widget _hint(Widget key, String label) => Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          decoration: BoxDecoration(
            color: inks.well,
            border: Border.all(color: inks.ink, width: 1),
          ),
          child: key,
        ),
        const SizedBox(width: 5),
        Text(label, style: SpriteTokens.label()),
      ]);
}
