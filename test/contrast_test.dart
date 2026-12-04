// mobile#54: the text of the app's main screens, dialogs and sheets reads at WCAG AA's contrast (4.5:1, 3:1 from 18pt
// or 14pt bold) in both themes. In the test font, whose glyphs are solid boxes of the text's colour: the app's thin
// strokes, read from a screenshot at 1×, come out antialiased and lighter than they're drawn. At 100% text only: what
// it measures, a text's colour against what's behind it, is the same at any size (WCAG's sizes are the style's, not
// scaled), and the test font's wide boxes would overflow at 200%, over other text. Layout is accessibility_test.dart's,
// in the app's fonts, at both sizes.
import 'package:clock/clock.dart';
import 'package:duvet/deep_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/a11y_screens.dart';

class _NoLinks implements DeepLinkSource {
  @override
  Stream<Uri> get links => const Stream.empty();
}

bool _large(RichText text) {
  final style = text.text.style;
  final size = style?.fontSize ?? 14;
  return size >= 18 || (size >= 14 && style?.fontWeight == FontWeight.bold);
}

/// An icon (drawn as a glyph), or a control dimmed as disabled: not text that must read, under WCAG.
bool _exempt(Element element) {
  var exempt = false;
  element.visitAncestorElements((a) {
    final w = a.widget;
    exempt = w is Icon || (w is Opacity && w.opacity < 1);
    return !exempt;
  });
  return exempt;
}

void main() {
  setUpAll(() => DeepLinkSource.instance = _NoLinks());

  // Both themes, in both languages.
  for (final c in <Config>[
    (dark: false, scale: 1, spanish: false),
    (dark: true, scale: 1, spanish: false),
    (dark: false, scale: 1, spanish: true),
    (dark: true, scale: 1, spanish: true),
  ]) {
    for (final MapEntry(key: name, value: go) in screens.entries) {
      testWidgets('$name, ${describe(c)}', (tester) async {
        final semantics = tester.ensureSemantics();
        final previous = FlutterError.onError;
        FlutterError.onError = (details) {
          if (!details.exceptionAsString().contains('overflowed')) previous?.call(details);
        };
        try {
          await withClock(day, () async {
            final r = await app(tester, c);
            await go(tester, words(tester), r);
          });
        } finally {
          FlutterError.onError = previous;
        }
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        // Every text on screen, those read as part of a larger node too (a message, an overline), which the guideline
        // above passes over: it looks a node's label up as one Text.
        for (final large in [false, true]) {
          await expectLater(
            tester,
            meetsGuideline(
              CustomMinimumContrastGuideline(
                finder: find
                    .byElementPredicate(
                      (e) => e.widget is RichText && _large(e.widget as RichText) == large && !_exempt(e),
                    )
                    .hitTestable(),
                minimumRatio: large ? 3 : 4.5,
              ),
            ),
          );
        }
        semantics.dispose();
      });
    }
  }
}
