import 'dart:io' show sleep;
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:duvet/l10n/app_localizations.dart';
import 'package:duvet/theme.dart';
import 'package:duvet/widgets/code_highlight.dart';
import 'package:duvet/widgets/message_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart' show FTheme;

// Made-up highlighters, run in the blocks' isolates.
List<CodeRun>? _whole(CodeBlock block) => [(block.$1, 'keyword')];
List<CodeRun>? _failing(CodeBlock block) => throw StateError('no');

/// Never ends, and says so again and again.
List<CodeRun>? _endless(CodeBlock block) {
  final still = IsolateNameServer.lookupPortByName(_atIt)!;
  while (true) {
    still.send(null);
    sleep(const Duration(milliseconds: 1));
  }
}

const _atIt = 'code-colors-test';

void main() {
  String textOf(List<CodeRun>? runs) => runs!.map((run) => run.$1).join();

  test('a block is colored off the UI isolate, and kept', () async {
    final colors = CodeColors(isolates: true, limit: const Duration(seconds: 30));
    const block = ('final x = 1;', 'dart');
    expect(colors.known(block), isNull);
    // Asked for twice, it's worked out once.
    final [first, second] = await Future.wait([colors.ask(block), colors.ask(block)]);
    expect(textOf(first), block.$1);
    expect(first, contains(('final', 'keyword')));
    expect(second, same(first));
    expect(colors.known(block)?.runs, same(first));
  });

  test('a block that runs out of time is ended, and stays plain', () async {
    var heard = 0;
    final port = ReceivePort()..listen((_) => heard++);
    addTearDown(port.close);
    IsolateNameServer.registerPortWithName(port.sendPort, _atIt);
    addTearDown(() => IsolateNameServer.removePortNameMapping(_atIt));
    final colors = CodeColors(work: _endless, isolates: true, limit: const Duration(seconds: 2));
    const block = ('final x = 1;', 'dart');
    expect(await colors.ask(block), isNull);
    // Its isolate is gone: it says no more.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final last = heard;
    expect(last, isPositive);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(heard, last);
    // Known as plain: it isn't asked for again.
    expect(colors.known(block), (runs: null));
  });

  test('a block that fails is plain, and the next one gets its colors', () async {
    final failing = CodeColors(work: _failing, isolates: true, limit: const Duration(seconds: 30));
    expect(await failing.ask(('a', 'dart')), isNull);
    expect(await failing.ask(('b', 'dart')), isNull);
    expect(failing.known(('b', 'dart')), (runs: null));
  });

  test('the blocks shown last are kept, up to a number of characters', () async {
    final colors = CodeColors(work: _whole, isolates: true, limit: const Duration(seconds: 30), keptMost: 10);
    await colors.ask(('aaaa', 'dart'));
    await colors.ask(('bbbb', 'dart'));
    expect(colors.known(('aaaa', 'dart')), isNotNull);
    await colors.ask(('cccc', 'dart'));
    expect(colors.known(('bbbb', 'dart')), isNull);
    expect(colors.known(('aaaa', 'dart')), isNotNull);
    expect(colors.known(('cccc', 'dart')), isNotNull);
  });

  test('without isolates a block is colored in place, and a long one stays plain', () {
    final colors = CodeColors(work: _whole, isolates: false);
    final most = 'a' * CodeColors.inPlaceMost;
    expect(textOf(colors.known((most, 'dart'))!.runs), most);
    expect(colors.known(('${most}a', 'dart')), (runs: null));
  });

  test('a language with no rules is plain at once', () {
    expect(CodeColors(isolates: true).known(('fn main() {}', 'zig')), (runs: null));
  });

  test('a block its rules fail on is plain, not cut short', () {
    const code = 'const A = () => <div';
    expect(CodeColors(isolates: false).known((code, 'tsx')), (runs: null));
  });

  group('in a message', () {
    Widget message(String content) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      theme: Duvet.material(Brightness.light),
      home: FTheme(
        data: Duvet.theme(Brightness.light),
        child: Scaffold(
          body: SingleChildScrollView(
            child: MessageText(content: content, directory: MessageDirectory.empty, style: DuvetType.body),
          ),
        ),
      ),
    );

    TextSpan span(WidgetTester tester) =>
        tester.widget<RichText>(find.descendant(of: find.byType(CodeText), matching: find.byType(RichText))).text
            as TextSpan;
    bool colored(WidgetTester tester) {
      final colors = <Color?>{};
      span(tester).visitChildren((s) {
        if (s case TextSpan(text: _?, :final style)) colors.add(style?.color);
        return true;
      });
      return colors.length > 1;
    }

    // The isolates' answers come in real time.
    Future<void> settle(WidgetTester tester, bool Function() done) => tester.runAsync(() async {
      for (var i = 0; i < 300 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    });

    testWidgets('code shows plain until its colors come, at the same height, and with them when built again', (
      tester,
    ) async {
      CodeColors.instance = CodeColors(isolates: true, limit: const Duration(seconds: 30));
      // Blank lines, one last too.
      const code = 'final x = 1;\n\n\n// two\n\n';
      await tester.pumpWidget(message('```dart\n$code\n```'));
      expect(span(tester).toPlainText(), code);
      expect(colored(tester), isFalse);
      final size = tester.getSize(find.byType(CodeText));

      await settle(tester, () => colored(tester));
      expect(colored(tester), isTrue);
      expect(span(tester).toPlainText(), code);
      expect(tester.getSize(find.byType(CodeText)), size);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(message('```dart\n$code\n```'));
      expect(colored(tester), isTrue);
    });

    testWidgets('colors that come once the message changed are not put on its new code', (tester) async {
      CodeColors.instance = CodeColors(work: _whole, isolates: true, limit: const Duration(seconds: 30));
      await tester.pumpWidget(message('```dart\nfinal x = 1;\n```'));
      await tester.pumpWidget(message('```zig\nfn main() {}\n```'));
      await settle(tester, () => CodeColors.instance.known(('final x = 1;', 'dart')) != null);
      expect(span(tester).toPlainText(), 'fn main() {}');
      expect(colored(tester), isFalse);
    });
  });
}
