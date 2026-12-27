import 'package:duvet/data/call_notices.dart';
import 'package:duvet/data/emoji_catalog.dart';
import 'package:duvet/data/markdown.dart';
import 'package:duvet/data/models.dart';
import 'package:duvet/data/appearance.dart';
import 'package:duvet/e2e/notices.dart';
import 'package:duvet/main.dart';
import 'package:duvet/theme.dart' show Duvet;
import 'package:duvet/widgets/disintegrate.dart' show dustOf;
import 'package:duvet/widgets/code_highlight.dart';
import 'package:duvet/widgets/message_content.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart' show FLucideIcons;

import 'support/fake_repository.dart';
import 'support/semantics_actions.dart';

const _maya = FakeRepository.maya;
final _me = FakeRepository.me.id;

/// M2 · Everyday messaging.
void main() {
  late SemanticsHandle semantics;

  Future<FakeRepository> openMaya(
    WidgetTester tester, {
    void Function(FakeRepository r)? setUp,
    ReplyGesture reply = ReplyGesture.swipeLeft,
    // A bubble colour an older version kept on the device.
    int? bubble,
  }) async {
    semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repository = FakeRepository();
    final appearance = Appearance(
      MemoryAppearanceStore()
        ..replyGesture = reply.name
        ..bubbleColor = bubble?.toString(),
    );
    await appearance.load();
    addTearDown(appearance.dispose);
    await tester.pumpWidget(DuvetApp(repository: repository, appearance: appearance));
    await tester.pumpAndSettle();
    setUp?.call(repository);
    await tester.tap(find.text('Maya'));
    await tester.pumpAndSettle();
    return repository;
  }

  Future<void> longPress(WidgetTester tester, String text) async {
    await tester.longPress(find.text(text));
    await tester.pumpAndSettle();
  }

  Future<void> tapLabel(WidgetTester tester, Pattern label) async {
    await tester.tap(find.bySemanticsLabel(label).last);
    await tester.pumpAndSettle();
  }

  group('markdown', () {
    String shape(List<MdInline> list) => list
        .map(
          (i) => switch (i) {
            MdText(:final text) => text,
            MdCode(:final code) => '`$code`',
            MdStyled(:final styles, :final children) => '${styles.map((s) => s.name).join('+')}(${shape(children)})',
            MdSpoiler(:final children) => 'spoiler(${shape(children)})',
            MdLink(:final url, :final children) => 'link($url, ${shape(children)})',
          },
        )
        .join();

    test('inline markup as desktop reads it', () {
      expect(
        shape(parseInline('**bold** *it* _it_ __under__ ~~gone~~ `x*y` ||secret|| ***both***')),
        'bold(bold) italic(it) italic(it) underline(under) strike(gone) `x*y` spoiler(secret) bold+italic(both)',
      );
      expect(
        shape(parseInline('see [the notes](https://duvet.chat/notes) or https://duvet.chat.')),
        ('see link(https://duvet.chat/notes, the notes) or link(https://duvet.chat, https://duvet.chat).'),
      );
      // A balanced `(…)` belongs to the link; a sentence's `)` doesn't.
      expect(
        shape(parseInline('(see https://en.wikipedia.org/wiki/Foo_(bar)) and https://x.com/a)')),
        '(see link(https://en.wikipedia.org/wiki/Foo_(bar), https://en.wikipedia.org/wiki/Foo_(bar))) '
        'and link(https://x.com/a, https://x.com/a))',
      );
      // Snake case and mentions stay text.
      expect(shape(parseInline('snake_case_name <@$_maya>')), 'snake_case_name <@$_maya>');
    });

    test('markup that overlaps reads from the start on', () {
      for (final (typed, read) in [
        ('*[*a](https://a.b)', 'italic([)a](link(https://a.b, https://a.b))'),
        ('*https://a.b/*c*', 'italic(link(https://a.b/, https://a.b/))c*'),
        ('**a [b** c](https://d)', 'bold(a [b) c](link(https://d, https://d))'),
        // A link opens at the first [ of its text, which ends at the first ] or line break.
        ('[a [b](https://a.b)', 'link(https://a.b, a [b)'),
        ('[](https://a.b) [[](https://c.d)', '[](link(https://a.b, https://a.b)) link(https://c.d, [)'),
        ('[a\n](https://a.b)', '[a\n](link(https://a.b, https://a.b))'),
        // Its URL goes on to a ) or a space, which leaves it no link.
        ('[a](https://b[c](https://d)', 'link(https://b[c](https://d, a)'),
        ('[a](https://a b) [c](https://d)', '[a](link(https://a, https://a) b) link(https://d, c)'),
      ]) {
        expect(shape(parseInline(typed)), read);
      }
    });

    test('blocks: code, quotes, lists, headings', () {
      final blocks = parseMarkdown(
        '# Plan\n> keep it\n> short\n- one\n- two\n1. first\n```dart\nfinal x = 1;\n```\nbye',
      );
      expect(blocks.map((b) => b.runtimeType), [MdHeading, MdQuote, MdList, MdList, MdCodeBlock, MdParagraph]);
      expect(plainInline((blocks[1] as MdQuote).inlines), 'keep it\nshort');
      expect((blocks[2] as MdList).ordered, isFalse);
      expect((blocks[3] as MdList).ordered, isTrue);
      expect(((blocks[4] as MdCodeBlock).language, (blocks[4] as MdCodeBlock).code), ('dart', 'final x = 1;'));
    });

    test('a quote needs the space after its marker, as on the desktop: >:v is text (#263)', () {
      for (final face in ['>:v', '>.<', '>_>', '>:(', '>>>:v', '>']) {
        expect(parseMarkdown(face).map((b) => b.runtimeType), [MdParagraph], reason: face);
        expect(plainInline((parseMarkdown(face).single as MdParagraph).inlines), face, reason: face);
      }
      expect(parseMarkdown('> quoted\n>:v').map((b) => b.runtimeType), [MdQuote, MdParagraph]);
    });

    test('tables, as the desktop reads them: a header, a |---| line and its alignments, rows with a | (#26)', () {
      final blocks = parseMarkdown(
        'Roles:\n| Name | Role | Since |\n|:--|:-:|--:|\n| **Maya** | mod | 2024\n|Leo|\n\nbye',
      );
      expect(blocks.map((b) => b.runtimeType), [MdParagraph, MdTable, MdParagraph]);
      final table = blocks[1] as MdTable;
      expect(table.header.map(plainInline), ['Name', 'Role', 'Since']);
      expect(table.aligns, [MdAlign.start, MdAlign.center, MdAlign.end]);
      expect(table.rows.map((r) => r.map(plainInline).toList()), [
        ['Maya', 'mod', '2024'],
        ['Leo'],
      ]);
      // A | without the line under it is text.
      expect(parseMarkdown('a | b\nc').map((b) => b.runtimeType), [MdParagraph]);
    });

    test("a message's tables have a number of cells in all, and one past it reads as written", () {
      String table(int columns, int rows) => ['h|' * columns, '|-', for (var i = 0; i < rows; i++) 'c|'].join('\n');
      final blocks = parseMarkdown('${table(40, 24)}\nand\n${table(40, 24)}\none\n${table(2, 1)}\nmore');
      expect(blocks.map((b) => b.runtimeType), [MdTable, MdParagraph, MdTable, MdParagraph]);
      expect(plainInline((blocks.last as MdParagraph).inlines), 'one\nh|h|\n|-\nc|\nmore');
    });

    // Backslash escapes, as the desktop reads them (its #297). In r'…', each \ is one backslash.
    test('a backslash before punctuation makes it text, which opens and closes nothing (#239)', () {
      expect(shape(parseInline(r'\*xd*')), '*xd*');
      expect(shape(parseInline(r'\_x_')), '_x_');
      expect(shape(parseInline(r'\*\*bold\*\*')), '**bold**');
      expect(shape(parseInline(r'\_\_init\_\_')), '__init__');
      expect(shape(parseInline(r'\~~struck~~')), '~~struck~~');
      expect(shape(parseInline(r'\|\|shown\|\|')), '||shown||');
      // Inside emphasis, it's the emphasis's text.
      expect(shape(parseInline(r'*a\*b*')), 'italic(a*b)');
      expect(shape(parseInline(r'**2\*3**')), 'bold(2*3)');
      // An escaped backslash is one, and what follows it reads as written.
      expect(shape(parseInline(r'\\*xd*')), r'\italic(xd)');
      // An escaped [ starts no link; a link's text takes escapes.
      expect(shape(parseInline(r'\[x](https://a.example)')), '[x](link(https://a.example, https://a.example))');
      expect(shape(parseInline(r'[a\*b*](https://a.example)')), 'link(https://a.example, a*b*)');
      // The escaped * opens nothing, so the link keeps its own *.
      expect(shape(parseInline(r'\*https://a.example/x*')), '*link(https://a.example/x*, https://a.example/x*)');
      // Before anything else, as in a path, the backslash stays.
      expect(shape(parseInline(r'C:\Users\Admin')), r'C:\Users\Admin');
      expect(shape(parseInline('ends with \\')), 'ends with \\');
      // A message's own placeholder character can't pass for an escape.
      expect(shape(parseInline('a\uFDD0b')), 'ab');
    });

    test('a mention after a backslash is still one, as the API notifies it; an escaped @ makes none (#239)', () {
      expect(parseInline('\\<@$_maya>').map((i) => (i as MdText).text), ['\\<@$_maya>']);
      expect(parseInline('<\\@$_maya>').map((i) => (i as MdText).text), ['<', '@', '$_maya>']);
    });

    test("an escaped ` opens no code, and in code a backslash is the code's (#239)", () {
      expect(parseInline(r'\`not code\`').whereType<MdCode>(), isEmpty);
      expect(plainInline(parseInline(r'\`not code\`')), '`not code`');
      expect(parseInline(r'\\`code`').map((i) => i.runtimeType), [MdText, MdCode]);
      expect((parseInline(r'`\*x*`').single as MdCode).code, r'\*x*');
      expect((parseInline('`C:\\`').single as MdCode).code, 'C:\\');
      expect((parseMarkdown('```\n\\*x*\n```').single as MdCodeBlock).code, r'\*x*');
      expect(parseMarkdown('\\```a```').whereType<MdCodeBlock>(), isEmpty);
      expect(
        plainInline((parseMarkdown('\\`\\`\\`not a block\\`\\`\\`').single as MdParagraph).inlines),
        '```not a block```',
      );
    });

    test('an escaped marker starts no block (#239)', () {
      for (final (typed, shown) in [
        (r'\# not a heading', '# not a heading'),
        (r'\> not a quote', '> not a quote'),
        (r'\- not a list', '- not a list'),
        (r'1\. not a list', '1. not a list'),
        (r'\-# not subtext', '-# not subtext'),
      ]) {
        final blocks = parseMarkdown(typed);
        expect(blocks.map((b) => b.runtimeType), [MdParagraph], reason: typed);
        expect(plainInline((blocks.single as MdParagraph).inlines), shown);
      }
      // An escaped | is a table cell's text, not its edge.
      expect((parseMarkdown('a | b \\| c\n--|--\nd | e').single as MdTable).header.map(plainInline), ['a', 'b | c']);
    });

    test("a reply's one-line quote reads them too (#239)", () {
      expect(plainInline(parseLine(r'\*xd*')), '*xd*');
      expect(plainInline(parseLine(r'\# not a heading')), '# not a heading');
      expect(plainInline(parseLine('\\`\\`\\`a\\`\\`\\`')), '```a```');
    });

    test('code blocks in the desktop\'s languages are colored, by name or alias; others stay plain (#26)', () {
      const base = TextStyle(color: Color(0xFF000000));
      List<(String, Color?)> runs(TextSpan span) => [
        if (span.text case final t? when t.isNotEmpty) (t, span.style?.color),
        for (final c in span.children ?? const <InlineSpan>[]) ...runs(c as TextSpan),
      ];
      final dart = runs(highlightCode('final x = 1;', 'dart', base: base, dark: true)!);
      expect(dart.map((r) => r.$1).join(), 'final x = 1;');
      final keyword = dart.firstWhere((r) => r.$1 == 'final').$2;
      expect(keyword, isNot(base.color), reason: 'a keyword has its own color');
      expect(highlightCode('const a = 1', 'JS', base: base, dark: false), isNotNull);
      expect(highlightCode('fn main() {}', 'zig', base: base, dark: true), isNull);
    });

    testWidgets('a table reads a row a line, each cell after its column', (tester) async {
      final repository = await openMaya(tester);
      repository.push(
        'c-maya',
        MessageCreated(
          FakeRepository.message('t', author: _maya, name: 'Maya', text: '| Name | Role |\n|---|---|\n| Maya | mod |'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Table), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'Name: Maya, Role: mod')), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('renders: links open, spoilers reveal on tap, code is mono', (tester) async {
      final opened = <Uri>[];
      MessageText.openLink = (uri) async {
        opened.add(uri);
        return true;
      };
      final repository = await openMaya(tester);
      repository.push(
        'c-maya',
        MessageCreated(
          FakeRepository.message(
            'md',
            author: _maya,
            name: 'Maya',
            text: '**Plan** is `ready`: [notes](https://duvet.chat/notes) ||friday||',
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Screen readers hear the message in one stop, the spoiler hidden.
      expect(find.bySemanticsLabel('Maya\nPlan is ready: notes spoiler\n09:00'), findsOneWidget);
      final rich = tester.widget<RichText>(
        find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains('Plan is')),
      );
      final spans = <TextSpan>[];
      rich.text.visitChildren((s) {
        if (s is TextSpan && s.text != null) spans.add(s);
        return true;
      });
      expect(spans.firstWhere((s) => s.text!.contains('ready')).style?.fontFamily, 'Fira Mono');
      expect(spans.firstWhere((s) => s.text == 'Plan').style?.fontWeight, FontWeight.w700);

      int id(String label) => CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: label));
      final node = tester.getSemantics(find.bySemanticsLabel(RegExp(r'^Maya\nPlan is ready')));
      // One stop: the message's actions (its author's profile among them, mobile#54), then the spoiler's and the link's.
      expect(node.getSemanticsData().customSemanticsActionIds, [
        id('Reply'),
        id('Message options'),
        id('Maya’s profile'),
        id('Reveal spoiler'),
        id('Open https://duvet.chat/notes'),
      ]);
      tester.binding.renderViews.first.owner!.semanticsOwner!.performAction(
        node.id,
        SemanticsAction.customAction,
        id('Reveal spoiler'),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp(r'notes friday')), findsOneWidget);
      final node2 = tester.getSemantics(find.bySemanticsLabel(RegExp(r'^Maya\nPlan is ready')));
      expect(node2.getSemanticsData().customSemanticsActionIds, isNot(contains(id('Reveal spoiler'))));
      tester.binding.renderViews.first.owner!.semanticsOwner!.performAction(
        node2.id,
        SemanticsAction.customAction,
        id('Open https://duvet.chat/notes'),
      );
      await tester.pumpAndSettle();
      expect(opened, [Uri.parse('https://duvet.chat/notes')]);
      semantics.dispose();
    });
  });

  testWidgets('double-tap replies: the strip, the reference, and the quote above the sent bubble', (tester) async {
    final repository = await openMaya(tester, reply: ReplyGesture.doubleTap);
    await tester.tap(find.text('Hey! Did you see the new tab bar?'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Hey! Did you see the new tab bar?'));
    await tester.pumpAndSettle();
    expect(find.text('Replying to Maya — Hey! Did you see the new tab bar?'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'Yes!');
    await tester.pump();
    await tapLabel(tester, 'Send');
    expect(repository.sent.last.replyTo, 'm1');
    expect(repository.sent.last.mentionRepliedUser, isTrue);
    expect(find.textContaining('Replying to Maya —'), findsNothing);
    expect(find.bySemanticsLabel(RegExp(r'\nReplying to Maya: Hey! Did you see the new tab bar\?\n')), findsOne);
    semantics.dispose();
  });

  testWidgets('@ ON/OFF on the reply strip: a reply can leave its author unpinged, and yours has no toggle', (
    tester,
  ) async {
    final repository = await openMaya(tester, reply: ReplyGesture.doubleTap);
    Future<void> doubleTap(String text) async {
      await tester.tap(find.text(text).last);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    await doubleTap('Hey! Did you see the new tab bar?');
    expect(find.text('@ ON'), findsOneWidget);
    await tapLabel(tester, 'Mention Maya');
    expect(find.text('@ OFF'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'quietly');
    await tester.pump();
    await tapLabel(tester, 'Send');
    expect((repository.sent.last.replyTo, repository.sent.last.mentionRepliedUser), ('m1', false));

    await doubleTap('quietly');
    expect(find.textContaining('Replying to'), findsOneWidget);
    expect(find.text('@ ON'), findsNothing);
    expect(find.text('@ OFF'), findsNothing);
    semantics.dispose();
  });

  // #293: there's no colour to pick, so one an older version kept doesn't show.
  testWidgets('your bubbles are azure with white text, whatever colour an older version kept', (tester) async {
    await openMaya(tester, bubble: 0xD6A400);
    await tester.enterText(find.byType(EditableText), 'sunny side');
    await tester.pump();
    await tapLabel(tester, 'Send');
    Finder filled(Color color) => find.byWidgetPredicate(
      (w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).color == color,
    );
    expect(filled(const Color(0xFFD6A400)), findsNothing);
    expect(find.ancestor(of: find.text('sunny side').last, matching: filled(Duvet.azure)), findsOneWidget);
    expect(tester.widget<Text>(find.text('sunny side').last).textSpan?.style?.color, const Color(0xFFFFFFFF));
    semantics.dispose();
  });

  testWidgets('swiping a message left replies, as in WhatsApp; a short swipe or one to the right does not', (
    tester,
  ) async {
    await openMaya(tester);
    final message = find.text('Hey! Did you see the new tab bar?');
    final x = tester.getTopLeft(message).dx;
    await tester.drag(message, const Offset(-40, 0));
    await tester.pumpAndSettle();
    await tester.drag(message, const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(find.textContaining('Replying to Maya —'), findsNothing);

    await tester.drag(message, const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Replying to Maya — Hey! Did you see the new tab bar?'), findsOneWidget);
    expect(tester.getTopLeft(message).dx, x, reason: 'it slides back on release');

    // From the row's empty space too, beside the bubble (#50).
    await tester.tap(find.bySemanticsLabel('Cancel reply'));
    await tester.pumpAndSettle();
    final beside = Offset(tester.getSize(find.byType(MaterialApp)).width - 24, tester.getCenter(message).dy);
    await tester.dragFrom(beside, const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Replying to Maya — Hey! Did you see the new tab bar?'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('with swipe right picked, a swipe right replies; a swipe left or a double tap does not', (tester) async {
    await openMaya(tester, reply: ReplyGesture.swipeRight);
    final message = find.text('Hey! Did you see the new tab bar?');
    await tester.drag(message, const Offset(-120, 0));
    await tester.pumpAndSettle();
    await tester.tap(message);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(message);
    await tester.pumpAndSettle();
    expect(find.textContaining('Replying to Maya —'), findsNothing);

    await tester.drag(message, const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(find.text('Replying to Maya — Hey! Did you see the new tab bar?'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a reply to a message not loaded opens it on its own', (tester) async {
    final repository = await openMaya(
      tester,
      setUp: (r) {
        r.older['c-maya'] = [FakeRepository.message('m0', author: _maya, name: 'Maya', text: 'Way back')];
        r.history['c-maya']!.add(
          FakeRepository.message(
            'm5',
            author: _maya,
            name: 'Maya',
            text: 'About that',
            reply: const MessageReply(messageId: 'm0', authorId: _maya, authorName: 'Maya', content: 'Way back'),
          ),
        );
      },
    );
    expect(repository.history['c-maya'], hasLength(3));
    await tester.tap(find.textContaining(RegExp(r'^@?Maya Way back')));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Original message'), findsOneWidget);
    expect(find.text('Way back'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a reply\'s quote shows @ before the author when it mentioned them (#85)', (tester) async {
    await openMaya(
      tester,
      setUp: (r) => r.history['c-maya']!.addAll([
        FakeRepository.message(
          'm5',
          author: _maya,
          name: 'Maya',
          text: 'Quiet',
          reply: const MessageReply(messageId: 'm1', authorId: _maya, authorName: 'Maya', content: 'Was it'),
        ),
        FakeRepository.message(
          'm6',
          author: _maya,
          name: 'Maya',
          text: 'Loud',
          reply: const MessageReply(
            messageId: 'm1',
            authorId: _maya,
            authorName: 'Maya',
            content: 'Was it',
            mentionAuthor: true,
          ),
        ),
      ]),
    );
    expect(find.text('Maya Was it', findRichText: true), findsOneWidget);
    expect(find.text('@Maya Was it', findRichText: true), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a quote follows its original live: edited, then deleted', (tester) async {
    final repository = await openMaya(
      tester,
      setUp: (r) => r.history['c-maya']!.add(
        FakeRepository.message(
          'm5',
          author: _maya,
          name: 'Maya',
          text: 'About that',
          reply: const MessageReply(messageId: 'm1', authorId: _maya, authorName: 'Maya', content: 'Hey!'),
        ),
      ),
    );
    repository.push(
      'c-maya',
      MessageUpdated(FakeRepository.message('m1', author: _maya, name: 'Maya', text: 'Hey, edited')),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'\nReplying to Maya: Hey, edited')), findsOneWidget);

    repository.push('c-maya', const MessageDeleted('m1'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'\nReplying to Maya')), findsNothing);
    expect(find.text('Original message was deleted'), findsOneWidget);
    expect(find.text('About that'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('scrolled up, a button jumps back to the newest messages', (tester) async {
    await openMaya(
      tester,
      setUp: (r) => r.history['c-maya'] = [
        for (var i = 0; i < 60; i++) FakeRepository.message('h$i', author: _maya, name: 'Maya', text: 'Message $i'),
      ],
    );
    const button = 'Jump to the newest messages';
    expect(find.bySemanticsLabel(button), findsNothing);

    await tester.fling(find.text('Message 59'), const Offset(0, 2000), 3000);
    await tester.pumpAndSettle();
    expect(find.text('Message 59'), findsNothing);

    await tapLabel(tester, button);
    expect(find.text('Message 59'), findsOneWidget);
    expect(find.bySemanticsLabel(button), findsNothing);
    semantics.dispose();
  });

  testWidgets('a reply to a message a page back scrolls to it, however long the page takes', (tester) async {
    await openMaya(
      tester,
      setUp: (r) {
        ChatMessage said(String id, String text, {MessageReply? reply}) =>
            FakeRepository.message(id, author: _maya, name: 'Maya', text: text, reply: reply);
        r
          ..pageDelay = const Duration(seconds: 10)
          ..olderPages['c-maya'] = [
            [said('m-old', 'Way back'), for (var i = 0; i < 20; i++) said('o$i', 'Older $i')],
          ]
          ..history['c-maya'] = [
            for (var i = 0; i < 100; i++) said('h$i', 'Message $i'),
            said(
              'm-new',
              'About that',
              reply: const MessageReply(messageId: 'm-old', authorId: _maya, authorName: 'Maya', content: 'Way back'),
            ),
          ];
      },
    );
    await tester.tap(find.textContaining(RegExp(r'^@?Maya Way back')));
    await tester.pumpAndSettle();
    // The page on its way, then the scroll to the message.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Original message'), findsNothing);
    expect(find.text('Way back'), findsOneWidget);
    expect(tester.getCenter(find.text('Way back')).dy, inInclusiveRange(0, tester.view.physicalSize.height));
    semantics.dispose();
  });

  testWidgets('a pinned message below the view is scrolled down to, not shown on its own (#301)', (tester) async {
    await openMaya(
      tester,
      setUp: (r) {
        r.history['c-maya'] = [
          for (var i = 0; i < 100; i++) FakeRepository.message('h$i', author: _maya, name: 'Maya', text: 'Message $i'),
        ];
        r.pinned['c-maya'] = [r.history['c-maya']![97]];
      },
    );
    // Up into the history: the newest messages, Message 97 among them, are below the view and not built.
    await tester.fling(find.text('Message 99'), const Offset(0, 2000), 3000);
    await tester.pumpAndSettle();
    expect(find.text('Message 97'), findsNothing);

    await tapLabel(tester, 'More');
    await tapLabel(tester, 'Pinned messages');
    await tapLabel(tester, 'Jump to Maya’s message');
    expect(find.bySemanticsLabel('Original message'), findsNothing);
    expect(find.text('Message 97'), findsOneWidget);
    expect(tester.getCenter(find.text('Message 97')).dy, inInclusiveRange(0, 844));
    await tester.pump(const Duration(seconds: 1)); // the message's flash runs out
    semantics.dispose();
  });

  testWidgets('a pin notice links its message and the pins, and those who may delete it (#26)', (tester) async {
    final repository = await openMaya(
      tester,
      setUp: (r) => r.history['c-maya']!.add(
        ChatMessage(
          id: 'n1',
          authorId: _maya,
          authorName: 'Maya',
          content: '',
          createdAt: DateTime(2026, 10, 23, 9, 5),
          isNotice: true,
          reply: const MessageReply(messageId: 'm1', authorId: _maya, authorName: 'Maya', content: ''),
        ),
      ),
    );
    final notice = find.bySemanticsLabel('Maya pinned a message to this conversation');
    expect(notice, findsOneWidget);
    expect(find.text('Maya pinned a message to this conversation. See all pinned messages.'), findsOneWidget);
    void act(String label) {
      final node = tester.getSemantics(notice);
      node.owner!.performAction(
        node.id,
        SemanticsAction.customAction,
        CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: label)),
      );
    }

    act('See all pinned messages');
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Pinned'), findsWidgets);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    // Either of a DM's two may delete it.
    await tester.longPress(find.textContaining('See all pinned messages'));
    await tester.pumpAndSettle();
    await tapLabel(tester, 'Delete');
    await tapLabel(tester, 'Delete');
    expect(repository.deletes, ['n1']);
    expect(notice, findsNothing);
    semantics.dispose();
  });

  testWidgets('call notices say who called and for how long, or that the call was missed (#158)', (tester) async {
    ChatMessage notice(String id, String author, String name, List<String> participants, Duration lasted) {
      final start = DateTime(2026, 10, 23, 9, 5);
      return ChatMessage(
        id: id,
        authorId: author,
        authorName: name,
        content: '',
        createdAt: start.add(lasted),
        isNotice: true,
        call: CallNotice(participants: participants, startedAt: start, endedAt: start.add(lasted)),
      );
    }

    final repository = await openMaya(
      tester,
      setUp: (r) => r.history['c-maya']!.addAll([
        notice('n1', _maya, 'Maya', [_maya, _me], const Duration(minutes: 12)),
        notice('n2', _maya, 'Maya', [_maya], const Duration(seconds: 30)),
        notice('n3', _me, 'Gaby', [_me, _maya], const Duration(hours: 1, minutes: 3)),
        notice('n4', _me, 'Gaby', [_me], const Duration(seconds: 40)),
      ]),
    );
    expect(find.text('Maya started a call that lasted 12 minutes.'), findsOneWidget);
    expect(find.text('You missed a call from Maya.'), findsOneWidget);
    expect(find.text('You started a call that lasted 1 hour 3 minutes.'), findsOneWidget);
    expect(find.text('You started a call. No one answered.'), findsOneWidget);
    expect(find.byIcon(FLucideIcons.phoneMissed), findsOneWidget);

    // Either of a DM's two may delete one; it can't be replied to or pinned.
    await longPress(tester, 'You missed a call from Maya.');
    expect(find.bySemanticsLabel('Reply'), findsNothing);
    expect(find.bySemanticsLabel('Pin'), findsNothing);
    await tapLabel(tester, 'Delete');
    await tapLabel(tester, 'Delete');
    expect(repository.deletes, ['n2']);
    expect(find.text('You missed a call from Maya.'), findsNothing);
    semantics.dispose();
  });

  test('a call notice\'s case for each reader, and its length in words', () {
    final call = CallNotice(participants: const ['a', 'b'], startedAt: DateTime(2026), endedAt: DateTime(2026));
    final alone = CallNotice(participants: const ['a'], startedAt: DateTime(2026), endedAt: DateTime(2026));
    expect(callNoticeCase(call, 'a', 'b'), CallNoticeCase.joined);
    expect(callNoticeCase(call, 'a', 'a'), CallNoticeCase.joined);
    expect(callNoticeCase(call, 'a', 'c'), CallNoticeCase.missed);
    expect(callNoticeCase(alone, 'a', 'a'), CallNoticeCase.unanswered);
    expect(callNoticeCase(alone, 'a', 'b'), CallNoticeCase.missedUnanswered);
    expect(callNoticeCase(alone, 'a', null), CallNoticeCase.missedUnanswered);
    expect(callDuration(const Duration(seconds: 59)), 'a few seconds');
    expect(callDuration(const Duration(minutes: 1, seconds: 59)), '1 minute');
    expect(callDuration(const Duration(minutes: 59)), '59 minutes');
    expect(callDuration(const Duration(hours: 1)), '1 hour');
    expect(callDuration(const Duration(hours: 2, minutes: 1)), '2 hours 1 minute');
  });

  testWidgets('editing your own message: the strip, Save, and "edited"', (tester) async {
    final repository = await openMaya(tester);
    await longPress(tester, 'Yes, way better than the side panels.');
    expect(find.bySemanticsLabel('Message options'), findsWidgets);
    await tapLabel(tester, 'Edit');
    expect(find.text('Editing message'), findsOneWidget);
    expect(find.text('Editing'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'Yes, much better.');
    await tester.pump();
    await tapLabel(tester, 'Save edit');
    expect(repository.edits.single, ('m2', 'Yes, much better.'));
    expect(find.text('Yes, much better.'), findsOneWidget);
    expect(find.textContaining('edited'), findsOneWidget);
    expect(find.text('Editing message'), findsNothing);
    semantics.dispose();
  });

  // The first question of step 4's third closing re-review: an edit refused (here as the conversation's group holds
  // someone the chat doesn't draw) is said at the message, in the conversation's own words, and what was typed goes
  // back in the box, as nothing was made of it.
  testWidgets('an edit refused says why, and what was typed goes back in the box', (tester) async {
    final repository = await openMaya(tester);
    repository.editRefusal = ActionFailed(Notice.membersChanged.text);
    await longPress(tester, 'Yes, way better than the side panels.');
    await tapLabel(tester, 'Edit');
    await tester.enterText(find.byType(EditableText), 'Yes, much better.');
    await tester.pump();
    await tapLabel(tester, 'Save edit');
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t save your edit. ${Notice.membersChanged.text}'), findsOneWidget);
    expect(find.text('Yes, way better than the side panels.'), findsOneWidget);
    expect(find.textContaining('edited'), findsNothing);
    expect(find.text('Editing message'), findsOneWidget);
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'Yes, much better.');
    semantics.dispose();
  });

  testWidgets('return starts a new line; only Send sends, every line in one message', (tester) async {
    final repository = await openMaya(tester);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.textInputAction, TextInputAction.newline);
    expect(field.keyboardType, TextInputType.multiline);

    await tester.enterText(find.byType(EditableText), 'the list:\n- one\n- two');
    await tester.testTextInput.receiveAction(TextInputAction.newline);
    await tester.pump();
    expect(repository.sent, isEmpty);

    await tapLabel(tester, 'Send');
    expect(repository.sent.single.content, 'the list:\n- one\n- two');
    semantics.dispose();
  });

  testWidgets('deleting your own message asks first', (tester) async {
    final repository = await openMaya(tester);
    // Typing first: the keyboard goes, and stays gone through the delete.
    await tester.showKeyboard(find.byType(EditableText).last);
    await tester.pumpAndSettle();
    await longPress(tester, 'Yes, way better than the side panels.');
    expect(tester.testTextInput.isVisible, isFalse);
    await tapLabel(tester, 'Delete');
    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.text('Delete this message?'), findsOneWidget);
    expect(find.text('It will be removed for everyone in this conversation. This can’t be undone.'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Delete for everyone').last);
    // Asked for at once, before the sheet has gone: leaving now can't lose it.
    await tester.pump();
    expect(repository.deletes, ['m2']);
    // Once the sheet has gone, the message goes to dust in its place, hidden,
    // before the list closes up.
    await tester.pump(const Duration(milliseconds: 400));
    final bubble = find.text('Yes, way better than the side panels.');
    final hidden = find.ancestor(
      of: bubble,
      matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Vanish'),
    );
    expect((tester.widget(hidden) as dynamic).hidden, isTrue);
    final dust = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Dust');
    expect(dust, findsOneWidget);
    // Here its pixels are never read: the dust goes anyway, picture and all.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(dust, findsNothing);
    expect(bubble, findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
    semantics.dispose();
  });

  testWidgets('a deleted message\'s dust goes when the chat closes', (tester) async {
    await openMaya(tester);
    await longPress(tester, 'Yes, way better than the side panels.');
    await tapLabel(tester, 'Delete');
    await tester.tap(find.bySemanticsLabel('Delete for everyone').last);
    await tester.pump(const Duration(milliseconds: 400));
    final dust = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Dust');
    expect(dust, findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Back').last);
    // The page's way out, long before the dust would end on its own.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(dust, findsNothing);
    // The delete's own waits run out.
    await tester.pump(const Duration(seconds: 1));
    semantics.dispose();
  });

  testWidgets('a deleted message\'s dust follows its place, inside the list and off its bars', (tester) async {
    await openMaya(tester);
    await longPress(tester, 'Yes, way better than the side panels.');
    await tapLabel(tester, 'Delete');
    await tester.tap(find.bySemanticsLabel('Delete for everyone').last);
    await tester.pump(const Duration(milliseconds: 400));
    final bubble = find.text('Yes, way better than the side panels.');
    final dust = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Dust');
    expect(dust, findsOneWidget);
    // Moved with the bubble's own place, by the compositor, as the list scrolls.
    final follower = tester.widget<CompositedTransformFollower>(
      find.ancestor(of: dust, matching: find.byType(CompositedTransformFollower)),
    );
    final target = tester.widget<CompositedTransformTarget>(
      find.ancestor(of: bubble, matching: find.byType(CompositedTransformTarget)).first,
    );
    expect(identical(follower.link, target.link), isTrue);
    // Clipped to where the list shows messages: not over the top bar or the
    // composer.
    final list = tester.getRect(find.ancestor(of: bubble, matching: find.byType(Scrollable)).first);
    final clip = tester.getRect(find.ancestor(of: dust, matching: find.byType(ClipRect)).first);
    expect(clip.top, greaterThan(list.top));
    expect(clip.bottom, lessThan(list.bottom));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    semantics.dispose();
  });

  testWidgets('a long chat keeps a layer only for the messages near the screen', (tester) async {
    await openMaya(
      tester,
      setUp: (r) => r.history['c-maya'] = [
        for (var i = 0; i < 1000; i++)
          FakeRepository.message(
            'b$i',
            author: i.isEven ? _maya : _me,
            name: i.isEven ? 'Maya' : 'Gaby',
            text: 'line $i',
          ),
      ],
    );
    expect(find.text('line 999'), findsOneWidget);
    // Each message built has the layer its dust is taken from, and the list's
    // own around it: none for the hundreds off screen.
    final list = find.ancestor(of: find.text('line 999'), matching: find.byType(Scrollable)).first;
    final built = find.descendant(
      of: list,
      matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Vanish'),
    );
    final count = built.evaluate().length;
    // A screenful and the list's cache: the 48pt composer (mobile#54) leaves room for nine in this window.
    expect(count, inInclusiveRange(5, 60));
    expect(find.descendant(of: list, matching: find.byType(RepaintBoundary)), findsNWidgets(count * 2));
    expect(
      find.ancestor(of: built.first, matching: find.byType(RepaintBoundary)).evaluate().first.renderObject,
      isA<RenderRepaintBoundary>().having((b) => b.size, 'size', tester.getSize(built.first)),
    );
    semantics.dispose();
  });

  test('a big message makes no more dust than a small one can', () {
    // A 3x phone's small bubble: specks 3 px wide.
    expect(dustOf(300, 120, 3), (34 * 14, 3.0));
    // A big picture: far fewer squares than its pixels would give, bigger.
    final (count, side) = dustOf(1080, 1920, 3);
    expect(count, lessThanOrEqualTo(2500));
    expect(side, greaterThan(3));
  });

  testWidgets('others’ messages offer no edit or delete', (tester) async {
    await openMaya(tester);
    await longPress(tester, 'Hey! Did you see the new tab bar?');
    expect(find.bySemanticsLabel('Edit'), findsNothing);
    expect(find.bySemanticsLabel('Delete'), findsNothing);
    expect(find.bySemanticsLabel('Reply'), findsWidgets);
    semantics.dispose();
  });

  testWidgets('reactions: chips read their count, a tap toggles, the quick bar adds, events update', (tester) async {
    final repository = await openMaya(
      tester,
      setUp: (r) {
        r.history['c-maya']![0] = FakeRepository.message(
          'm1',
          author: _maya,
          name: 'Maya',
          text: 'Hey! Did you see the new tab bar?',
          reactions: [
            Reaction(emoji: '👍', users: {_maya, _me}),
          ],
        );
      },
    );
    // Read with their message; a chip's tap is the message's action for a screen reader (mobile#54).
    expect(find.bySemanticsLabel(RegExp(r'\nReactions: 👍 2, you reacted$')), findsOneWidget);
    await tester.tap(find.text('👍').last);
    await tester.pumpAndSettle();
    expect(repository.reactions.last, ('m1', '👍', false));
    expect(find.bySemanticsLabel(RegExp(r'\nReactions: 👍 1$')), findsOneWidget);
    await performAction(tester, 'React with 👍');
    expect(repository.reactions.last, ('m1', '👍', true));
    await performAction(tester, 'Remove your 👍 reaction');
    expect(repository.reactions.last, ('m1', '👍', false));

    await longPress(tester, 'Hey! Did you see the new tab bar?');
    expect(find.bySemanticsLabel('Quick reactions'), findsOneWidget);
    await tapLabel(tester, RegExp('^React with heart'));
    expect(repository.reactions.last, ('m1', '❤️', true));
    expect(find.bySemanticsLabel(RegExp(r'\nReactions: 👍 1, ❤️ 1, you reacted$')), findsOneWidget);

    repository.push('*', const ReactionChanged(messageId: 'm1', userId: FakeRepository.leo, emoji: '❤️', added: true));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'\nReactions: 👍 1, ❤️ 2, you reacted$')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the quick bar leads with your most used emoji, and a quick reaction counts as a use', (tester) async {
    EmojiCatalog.used('🔥');
    await openMaya(tester);
    await longPress(tester, 'Hey! Did you see the new tab bar?');
    // 🔥 takes the last default's place.
    expect(find.bySemanticsLabel(RegExp('^React with (fire|🔥)')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^React with clapping')), findsNothing);
    await tapLabel(tester, RegExp('^React with heart'));
    expect(EmojiCatalog.recent, contains('❤️'));
    semantics.dispose();
  });

  testWidgets('who reacted: held chip or options, each emoji, oldest first, the API for anyone else (#94)', (
    tester,
  ) async {
    const gone = '0a0a0a0a-0000-4000-8000-000000000099';
    await openMaya(
      tester,
      setUp: (r) {
        r.users[gone] = const Member(userId: gone, username: 'nell', alias: 'Nell');
        r.history['c-maya']![0] = FakeRepository.message(
          'm1',
          author: _maya,
          name: 'Maya',
          text: 'Hey! Did you see the new tab bar?',
          reactions: [
            Reaction(emoji: '👍', users: {_maya, _me}),
            Reaction(emoji: '❤️', users: {gone, FakeRepository.leo}),
          ],
        );
      },
    );
    List<String> people() => [
      for (final label in ['Maya, @maya', 'Gaby, @gaby', 'Nell, @nell', 'leo, @leo'])
        if (find.bySemanticsLabel(label).evaluate().isNotEmpty) label,
    ];

    await tester.longPress(find.text('❤️').last);
    await tester.pumpAndSettle();
    expect(people(), ['Nell, @nell', 'leo, @leo']);

    await tapLabel(tester, '👍 2');
    expect(people(), ['Maya, @maya', 'Gaby, @gaby']);
    expect(
      tester.getSemantics(find.bySemanticsLabel('👍 2').last).flagsCollection.isChecked.toString(),
      contains('isTrue'),
    );

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await longPress(tester, 'Hey! Did you see the new tab bar?');
    await tapLabel(tester, 'Reactions');
    expect(people(), ['Maya, @maya', 'Gaby, @gaby']);
    semantics.dispose();
  });

  testWidgets('a spoiler picture stays covered until tapped', (tester) async {
    final repository = await openMaya(tester);
    repository.push(
      'c-maya',
      MessageCreated(
        ChatMessage(
          id: 'sp',
          authorId: _maya,
          authorName: 'Maya',
          content: '',
          createdAt: DateTime(2026, 10, 23, 10),
          attachments: const [
            MessageAttachment(
              id: 'a',
              filename: 'SPOILER_ending.png',
              contentType: 'image/png',
              url: 'https://example.invalid/ending.png',
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final cover = find.bySemanticsLabel('Spoiler, Photo, ending.png');
    expect(cover, findsOneWidget);
    await tester.tap(cover);
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Photo, ending.png'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('after a reconnect the chat fetches what it missed', (tester) async {
    final repository = await openMaya(tester);
    repository.missed['c-maya'] = [
      FakeRepository.message('m7', author: _maya, name: 'Maya', text: 'Sent while you were away'),
    ];
    repository.resume();
    await tester.pumpAndSettle();
    expect(find.text('Sent while you were away'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('an unread chat opens at a "2 new messages" divider after the last read', (tester) async {
    await openMaya(
      tester,
      setUp: (r) {
        r.lastRead['c-maya'] = 'm1';
        r.history['c-maya']!.add(FakeRepository.message('m3', author: _maya, name: 'Maya', text: 'Hello?'));
      },
    );
    final divider = find.text('2 new messages');
    expect(divider, findsOneWidget);
    expect(
      tester.getTopLeft(divider).dy,
      greaterThan(tester.getTopLeft(find.text('Hey! Did you see the new tab bar?')).dy),
    );
    expect(tester.getTopLeft(divider).dy, lessThan(tester.getTopLeft(find.text('Hello?')).dy));
    semantics.dispose();
  });

  testWidgets('mentions show as a count on the Chats row, not a dot', (tester) async {
    semantics = tester.ensureSemantics();
    final repository = FakeRepository();
    await tester.pumpWidget(DuvetApp(repository: repository));
    await tester.pumpAndSettle();
    repository.mentions.value = {'c-maya': 2};
    await tester.pumpAndSettle();
    expect(find.text('@2'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Maya, unread, 2 mentions')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a draft waits in its chat: text, files and reply', (tester) async {
    await openMaya(tester);
    await tester.drag(find.text('Hey! Did you see the new tab bar?'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'half a thought');
    await tester.pump();
    await tapLabel(tester, 'Back');
    await tester.tap(find.text('Maya'));
    await tester.pumpAndSettle();
    expect(find.text('half a thought'), findsOneWidget);
    expect(find.textContaining('Replying to Maya'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a failed message keeps Retry, and can be deleted', (tester) async {
    final repository = await openMaya(tester);
    repository.failSends = true;
    await tester.enterText(find.byType(EditableText), 'into the void');
    await tester.pump();
    await tapLabel(tester, 'Send');
    expect(find.bySemanticsLabel('Message not sent'), findsWidgets);
    expect(find.bySemanticsLabel('Retry'), findsOneWidget);

    await tapLabel(tester, 'Delete');
    expect(find.text('into the void'), findsNothing);
    semantics.dispose();
  });

  // Encrypted conversations (PLAN-E2E-CLIENTES.md, Task 17, «La vista de una conversación»): what this device's own
  // database holds of each row.
  group('a conversation drawn from the device', () {
    ChatMessage held(
      String id, {
      String text = '',
      bool waiting = false,
      bool beforeDevice = false,
      String? sharedBy,
      bool pending = false,
    }) => ChatMessage(
      id: id,
      authorId: pending ? _me : _maya,
      authorName: pending ? 'Gaby' : 'Maya',
      content: text,
      createdAt: DateTime(2026, 10, 23, 9, 10),
      nonce: pending ? id.substring('pending:'.length) : null,
      waiting: waiting,
      beforeDevice: beforeDevice,
      sharedBy: sharedBy,
      pending: pending,
    );

    // mobile#409: a message from before this device joined, which nothing will deliver, says it's not on this device
    // where the waiting row would be; a read again that finds it so takes the waiting row's place.
    testWidgets("a message from before this device joined says it's not on this device", (tester) async {
      final repository = await openMaya(tester, setUp: (r) => r.history['c-maya']!.add(held('w1', waiting: true)));
      expect(find.text(Notice.waiting.text), findsOneWidget);
      expect(find.text(Notice.beforeDevice.text), findsNothing);

      repository.contents['w1'] = held('w1', waiting: true, beforeDevice: true);
      repository.push('c-maya', const ContentChanged());
      await tester.pumpAndSettle();
      expect(find.text(Notice.beforeDevice.text), findsOneWidget);
      expect(find.text(Notice.beforeDeviceDetail.text), findsOneWidget);
      expect(find.text(Notice.waiting.text), findsNothing);
      expect(find.text(Notice.waitingDetail.text), findsNothing);
      semantics.dispose();
    });

    testWidgets("the Chats tab's line says a message from before this device joined isn't on it", (tester) async {
      final repository = await openMaya(tester);
      await tapLabel(tester, 'Back');
      repository.push('c-maya', MessageCreated(held('w2', waiting: true, beforeDevice: true).copyWith(seq: 3)));
      await tester.pumpAndSettle();
      expect(find.text(Notice.beforeDevice.text), findsOneWidget);
      expect(find.text(Notice.waiting.text), findsNothing);
      semantics.dispose();
    });

    testWidgets("a message the device doesn't hold waits, and shows once it's read again", (tester) async {
      final repository = await openMaya(tester, setUp: (r) => r.history['c-maya']!.add(held('w1', waiting: true)));
      expect(find.text(Notice.waiting.text), findsOneWidget);
      expect(find.text(Notice.waitingDetail.text), findsOneWidget);

      // The device's database changed (an import filled it): the chat reads what it shows again.
      repository.contents['w1'] = held('w1', text: 'here now', sharedBy: 'Leo');
      repository.push('c-maya', const ContentChanged());
      await tester.pumpAndSettle();
      expect(find.text('here now'), findsOneWidget);
      expect(find.text(Notice.waiting.text), findsNothing);
      expect(find.text(Notice.sharedBy.fill({'name': 'Leo'})), findsOneWidget);
      semantics.dispose();
    });

    // I4 of task 17's review: an encrypted message's copy from the API (an edit's echo, a create's) brings none of its
    // text: the chat keeps what the device gave it, and the quotes of it too.
    testWidgets("an encrypted message's copy from the API leaves the text the device gave", (tester) async {
      final repository = await openMaya(
        tester,
        setUp: (r) => r.history['c-maya']!.addAll([
          held('e1', text: 'from the device').copyWith(seq: 4),
          held('e2', text: 'an answer').copyWith(
            seq: 5,
            reply: const MessageReply(messageId: 'e1', authorId: _maya, authorName: 'Maya', content: 'from the device'),
          ),
        ]),
      );
      void shown() {
        expect(find.text('from the device'), findsWidgets);
        expect(find.bySemanticsLabel(RegExp('Replying to Maya: from the device')), findsOneWidget);
      }

      shown();
      final copy = held('e1').copyWith(seq: 4);
      repository.push('c-maya', MessageUpdated(copy));
      await tester.pumpAndSettle();
      shown();
      repository.push('c-maya', MessageCreated(copy));
      await tester.pumpAndSettle();
      shown();
      semantics.dispose();
    });

    // The desktop's M2 of step 4's closing review: the server knows a message's nonce. A copy of another's that carries
    // the person's takes nothing of their message being sent: its row and its text stay theirs, and never show under
    // the name the copy gives.
    testWidgets("another's message with the person's nonce takes nothing of theirs being sent", (tester) async {
      final repository = await openMaya(
        tester,
        setUp: (r) => r.history['c-maya']!.add(held('pending:n1', text: 'my words', pending: true)),
      );
      expect(find.bySemanticsLabel('Retry'), findsOneWidget);
      repository.push('c-maya', MessageCreated(held('forged', waiting: true).copyWith(nonce: 'n1', seq: 7)));
      await tester.pumpAndSettle();
      expect(find.text('my words'), findsOneWidget);
      expect(find.bySemanticsLabel('Retry'), findsOneWidget);
      expect(find.text(Notice.waiting.text), findsOneWidget);
      semantics.dispose();
    });

    // N-M5 of step 4's closing re-review: a copy of another's with the ID of the person's row being sent, which the
    // server can give it, takes nothing of theirs either: the typed text shows only under the person's own ID.
    testWidgets("another's message with the ID of the person's row being sent takes nothing of it", (tester) async {
      final repository = await openMaya(
        tester,
        setUp: (r) => r.history['c-maya']!.add(held('pending:n1', text: 'my words', pending: true)),
      );
      expect(find.bySemanticsLabel('Retry'), findsOneWidget);
      repository.push('c-maya', MessageCreated(held('pending:n1', waiting: true).copyWith(seq: 7)));
      await tester.pumpAndSettle();
      expect(find.text('my words'), findsOneWidget);
      expect(find.bySemanticsLabel('Retry'), findsOneWidget);
      expect(find.text(Notice.waiting.text), findsNothing);
      semantics.dispose();
    });

    // N1 of task 17's re-review: a Retry of a message the page lists already (its copy beside its waiting row) takes
    // the place of the row it retried, and no other row of the message stays.
    testWidgets('a Retry takes the place of the row it retried, and no other row of its message stays', (tester) async {
      final repository = await openMaya(
        tester,
        setUp: (r) => r.history['c-maya']!.addAll([
          ChatMessage(
            id: 'sent-n1',
            authorId: _me,
            authorName: 'Gaby',
            content: 'went',
            createdAt: DateTime(2026, 10, 23, 9, 10),
            nonce: 'n1',
            seq: 9,
          ),
          held('pending:n1', text: 'went', pending: true),
        ]),
      );
      expect(find.text('went'), findsNWidgets(2));
      await tester.tap(find.bySemanticsLabel('Retry'));
      await tester.pumpAndSettle();
      expect(repository.resent, ['n1']);
      expect(find.text('went'), findsOneWidget);
      expect(find.bySemanticsLabel('Retry'), findsNothing);
      semantics.dispose();
    });

    // I5 of task 17's review, its chat half: a read again that drops a row (one from before the user joined that the
    // device doesn't hold) takes it out of the chat.
    testWidgets('a read again that drops a row takes it out of the chat', (tester) async {
      final repository = await openMaya(
        tester,
        setUp: (r) => r.history['c-maya']!.addAll([
          held('e1').copyWith(seq: 1, loading: true),
          held('e2', text: 'since joining').copyWith(seq: 2),
        ]),
      );
      expect(find.bySemanticsLabel(RegExp('Loading message')), findsOneWidget);
      repository.dropped.add('e1');
      repository.push('c-maya', const ContentChanged());
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('Loading message')), findsNothing);
      expect(find.text('since joining'), findsOneWidget);
      semantics.dispose();
    });

    // N5 of task 17's re-review: a read again that drops every row of a page read before the device could be read
    // loads the page again, which reads on to what the device holds.
    testWidgets('a read again that drops every row of a page loads the page again', (tester) async {
      final repository = await openMaya(
        tester,
        setUp: (r) => r.history['c-maya'] = [
          held('e1').copyWith(seq: 5, loading: true),
          held('e2').copyWith(seq: 6, loading: true),
        ],
      );
      repository.dropped.addAll(['e1', 'e2']);
      repository.history['c-maya'] = [held('e0', text: 'from my first membership').copyWith(seq: 1)];
      repository.push('c-maya', const ContentChanged());
      await tester.pumpAndSettle();
      expect(find.text('from my first membership'), findsOneWidget);
      semantics.dispose();
    });

    // I3 of task 31's review: a share that came in where rows from before the user joined gave way has the chat read
    // its pages again: what it brought shows, shared by its sender, and the notice at the start goes.
    testWidgets('an import reads the pages again where rows from before joining gave way', (tester) async {
      final repository = await openMaya(
        tester,
        setUp: (r) {
          r.history['c-maya'] = [held('e2', text: 'since joining').copyWith(seq: 2)];
          r.chatStarts['c-maya'] = (legacy: false, cutoverAt: null, beforeJoining: true);
        },
      );
      expect(find.text(Notice.beforeJoining.text), findsOneWidget);
      // The share brought the one from before: the device holds it now, and none gives way any more.
      repository.history['c-maya'] = [
        held('e1', text: 'from before you joined', sharedBy: 'Maya').copyWith(seq: 1),
        held('e2', text: 'since joining').copyWith(seq: 2),
      ];
      repository.push('c-maya', const ContentChanged(imported: true));
      // Heard while rows still give way; the page read again leaves none out.
      await tester.pump();
      repository.chatStarts['c-maya'] = quietStart;
      await tester.pumpAndSettle();
      expect(find.text('from before you joined'), findsOneWidget);
      expect(find.text(Notice.sharedBy.fill({'name': 'Maya'})), findsOneWidget);
      expect(find.text(Notice.beforeJoining.text), findsNothing);
      semantics.dispose();
    });

    testWidgets("a message the device hasn't applied yet loads, neither empty nor waiting", (tester) async {
      final repository = await openMaya(
        tester,
        setUp: (r) => r.history['c-maya']!.add(held('l1').copyWith(loading: true)),
      );
      // Read as one stop with its author and time.
      expect(find.bySemanticsLabel(RegExp('Loading message')), findsOneWidget);
      expect(find.text(Notice.waiting.text), findsNothing);
      // Applied: the chat reads it again, and it shows.
      repository.contents['l1'] = held('l1', text: 'applied now');
      repository.push('c-maya', const ContentChanged());
      await tester.pumpAndSettle();
      expect(find.text('applied now'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Loading message')), findsNothing);
      semantics.dispose();
    });

    testWidgets('a message the device turns out not to hold, read again, waits', (tester) async {
      // Listed before the device could be read: neither its text nor waiting. Read again, the device holds none of it.
      final repository = await openMaya(
        tester,
        setUp: (r) => r.history['c-maya']!.add(held('w2').copyWith(content: '')),
      );
      expect(find.text(Notice.waiting.text), findsNothing);
      repository.contents['w2'] = held('w2', waiting: true);
      repository.push('c-maya', const ContentChanged());
      await tester.pumpAndSettle();
      expect(find.text(Notice.waiting.text), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a message that waits on the device to be sent offers Retry and Dismiss', (tester) async {
      final repository = await openMaya(
        tester,
        setUp: (r) => r.history['c-maya']!.addAll([
          held('pending:n1', text: 'stuck once', pending: true),
          held('pending:n2', text: 'stuck twice', pending: true),
        ]),
      );
      expect(find.bySemanticsLabel('Retry'), findsNWidgets(2));
      // Retry sends one again as the device keeps it, by its nonce.
      await tester.tap(find.bySemanticsLabel('Retry').first);
      await tester.pumpAndSettle();
      expect(repository.resent, hasLength(1));
      expect(find.bySemanticsLabel('Retry'), findsOneWidget);
      // Dismiss drops the other on the device.
      await tapLabel(tester, 'Delete');
      expect({...repository.resent, ...repository.discarded}, {'n1', 'n2'});
      final dismissed = repository.discarded.single;
      expect(find.text(dismissed == 'n1' ? 'stuck once' : 'stuck twice'), findsNothing);
      semantics.dispose();
    });

    testWidgets('a conversation from before the cutover says when its messages went, and who joined late is told', (
      tester,
    ) async {
      await openMaya(
        tester,
        setUp: (r) =>
            r.chatStarts['c-maya'] = (legacy: true, cutoverAt: DateTime.utc(2026, 12, 1, 9, 30), beforeJoining: true),
      );
      expect(find.text(Notice.cutover.fill({'date': '1 December 2026'})), findsOneWidget);
      expect(find.text(Notice.beforeJoining.text), findsOneWidget);
      semantics.dispose();
    });

    testWidgets("a conversation's message goes with a UUID as its nonce", (tester) async {
      final repository = await openMaya(tester);
      await tester.enterText(find.byType(EditableText), 'with a nonce');
      await tester.pump();
      await tapLabel(tester, 'Send');
      expect(
        repository.sent.last.nonce,
        matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')),
      );
      semantics.dispose();
    });
  });
}
