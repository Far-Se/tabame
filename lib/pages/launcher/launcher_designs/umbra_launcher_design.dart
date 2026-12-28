part of '../launcher_design_builder.dart';

BoxDecoration _umbraOuterDecoration(Color surface) => BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: UmbraTokens.inks.cardEdge),
    );

/// The query in big light type straight on the dark, like a page title.
class _UmbraSearchBar extends StatelessWidget {
  const _UmbraSearchBar(this.content);

  final _LauncherSearchBarContent content;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 14, 10),
        child: Row(children: <Widget>[
          content.dragHandle,
          const SizedBox(width: 12),
          Expanded(child: _LauncherSearchField(content)),
          const SizedBox(width: 8),
          // Reserved so the query does not reflow when a search starts.
          SizedBox.square(
            dimension: 16,
            child: content.isSearching ? CircularProgressIndicator(strokeWidth: 1.5, color: UmbraTokens.accent) : null,
          ),
        ]),
      );
}

/// A dashboard in deep space: the query as the page title, fading hairlines
/// around the results, and an ember status line with the result count and the
/// date and time at the foot. Sparse stars and a shaft of light behind
/// everything.
class UmbraLauncherFrame extends StatelessWidget {
  const UmbraLauncherFrame({
    super.key,
    required this.searchChild,
    required this.resultCount,
    required this.child,
  });

  final Widget searchChild;
  final int resultCount;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final UmbraInks inks = UmbraTokens.inks;
    final Widget rule = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: UmbraRule(color: inks.rule),
    );
    return LauncherSurface(
      decoration: _umbraOuterDecoration(inks.ground),
      // The outer decoration fills the ground; the space adds stars and light.
      child: UmbraSpace(
        inks: inks,
        paintGround: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          searchChild,
          rule,
          Flexible(fit: FlexFit.loose, child: child),
          rule,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 14, 10),
            child: Row(children: <Widget>[
              UmbraDot(color: inks.accent),
              const SizedBox(width: 7),
              Text(
                Globals.isLauncherPluginActive ? 'Plugin' : '$resultCount ${resultCount == 1 ? 'result' : 'results'}',
                maxLines: 1,
                style: UmbraTokens.font(size: 11.5, color: inks.dim, weight: FontWeight.w500),
              ),
              DateTimeWidget(
                padding: const EdgeInsets.only(left: 14),
                style: launcherTextStyle(umbraTextStyle(size: 11.5, color: inks.dim, tabular: true)),
              ),
              const SizedBox(width: 14),
              // Hints are listed by priority. Ones that do not fit wrap to a
              // second line, which the fixed height clips away.
              Expanded(
                child: SizedBox(
                  height: 18,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 14,
                    runSpacing: 18,
                    clipBehavior: Clip.hardEdge,
                    children: <Widget>[
                      _hint(inks, '↵', 'Open'),
                      _hint(inks, 'Tab', 'Actions'),
                      _hint(inks, '↑↓', 'Navigate'),
                    ],
                  ),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _hint(UmbraInks inks, String key, String label) => Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
        Text(key, style: UmbraTokens.font(size: 11, color: inks.dim, weight: FontWeight.w700)),
        const SizedBox(width: 5),
        Text(label, style: UmbraTokens.font(size: 11, color: inks.faint)),
      ]);
}
