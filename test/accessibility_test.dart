// mobile#54: the app's main screens, dialogs and sheets meet Flutter's accessibility guidelines, at 100% and 200% text,
// in both themes and in English and Spanish, and their text fits: nothing overflows (an overflow fails the test as it
// happens), nothing is cut, and no hint says what a screen reader already says. In the app's own fonts, as a phone
// lays the text out. Contrast is contrast_test.dart's, in the test font.
import 'package:clock/clock.dart';
import 'package:duvet/data/emoji_catalog.dart';
import 'package:duvet/deep_links.dart';
import 'package:duvet/widgets/rows.dart' show lineWidth;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/a11y_screens.dart';
import 'support/fonts.dart';

class _NoLinks implements DeepLinkSource {
  @override
  Stream<Uri> get links => const Stream.empty();
}

/// Text a parent squeezed: drawn past its box, cut off at it, or a word of it broken.
List<String> _cutText(WidgetTester tester) {
  final cut = <String>[];
  void visit(RenderObject o) {
    if (o is RenderParagraph && o.hasSize && o.size.width > 0) {
      final needs = o.getMaxIntrinsicHeight(o.size.width);
      if (needs > o.size.height + 0.5) cut.add('"${o.text.toPlainText()}": ${o.size.height} of $needs');
      // A word wider than its box, where the text wraps: broken in two ("Syste" over "m").
      final word = o.getMinIntrinsicWidth(double.infinity);
      if (o.softWrap && o.maxLines != 1 && word > o.size.width + 0.5) {
        cut.add('"${o.text.toPlainText()}": a word of $word in ${o.size.width}');
      }
    }
    o.visitChildren(visit);
  }

  for (final view in tester.binding.renderViews) {
    visit(view);
  }
  return cut;
}

/// What screen readers say about a tap themselves ("double tap to activate"), written into a label or a hint again.
final _doubleTap = RegExp(
  'double tap (to|for)|toca dos veces para|touch and hold|mantén presionado',
  caseSensitive: false,
);

List<String> _repeatedHints(WidgetTester tester) {
  final found = <String>[];
  void visit(SemanticsNode node) {
    final data = node.getSemanticsData();
    for (final text in [data.label, data.hint]) {
      if (_doubleTap.hasMatch(text)) found.add(text);
    }
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  for (final view in tester.binding.renderViews) {
    if (view.owner?.semanticsOwner?.rootSemanticsNode case final root?) visit(root);
  }
  return found;
}

void main() {
  setUpAll(() async {
    DeepLinkSource.instance = _NoLinks();
    await loadAppFonts();
    final icons = FontLoader('packages/forui_lucide/ForuiLucideIcons')
      ..addFont(rootBundle.load('packages/forui_lucide/assets/lucide.ttf'));
    await icons.load();
    EmojiCatalog.debugUse(await EmojiCatalog.load());
  });

  testWidgets('a line is measured as a Text lays it out: in the style it inherits, at the text size', (tester) async {
    late double measured;
    const style = TextStyle(fontWeight: FontWeight.w500);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: DefaultTextStyle(
            style: const TextStyle(fontFamily: 'Inter', fontSize: 15, letterSpacing: 0.3),
            child: Builder(
              builder: (context) {
                measured = lineWidth(context, 'System', style);
                return const Align(
                  alignment: Alignment.topLeft,
                  child: Text('System', style: style),
                );
              },
            ),
          ),
        ),
      ),
    );
    expect(measured, closeTo(tester.getSize(find.text('System')).width, 0.01));
  });

  for (final c in configs) {
    for (final MapEntry(key: name, value: go) in screens.entries) {
      testWidgets('$name, ${describe(c)}', (tester) async {
        final semantics = tester.ensureSemantics();
        await withClock(day, () async {
          final r = await app(tester, c);
          await go(tester, words(tester), r);
        });
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(_cutText(tester), isEmpty, reason: 'text cut short');
        expect(_repeatedHints(tester), isEmpty, reason: 'hints a screen reader says itself');
        semantics.dispose();
      });
    }
  }
}
