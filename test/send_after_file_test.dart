import 'package:duvet/chat_view.dart';
import 'package:duvet/data/emoji_catalog.dart';
import 'package:duvet/data/models.dart';
import 'package:duvet/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_repository.dart';

// Send follows the box after the files change without a key: a send clears the box before its files go, a file leaves
// the tray, a draft comes back before the box is listened to.
void main() {
  late SemanticsHandle semantics;
  const voice = 'Voice note, touch and hold to record';

  setUp(() => ChatView.debugPickFiles = null);

  Future<FakeRepository> open(WidgetTester tester, {FakeRepository? repository, String? dm}) async {
    semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    repository ??= FakeRepository();
    await tester.pumpWidget(DuvetApp(repository: repository));
    EmojiCatalog.debugUse((await tester.runAsync(EmojiCatalog.load))!);
    await tester.pumpAndSettle();
    if (dm != null) {
      await tester.tap(find.text(dm));
    } else {
      await tester.tap(find.text('Spaces').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Design Guild'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('# general'));
    }
    await tester.pumpAndSettle();
    return repository;
  }

  Future<void> attachFile(WidgetTester tester) async {
    ChatView.debugPickFiles = () async => const [
      OutgoingFile(path: '/nowhere/notes.pdf', name: 'notes.pdf', contentType: 'application/pdf', sizeBytes: 1000),
    ];
    await tester.tap(find.bySemanticsLabel('Add photos, a sticker or a mention'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('File'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('File, notes.pdf'), findsOneWidget);
  }

  Future<void> tapSend(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Send'));
    await tester.pumpAndSettle();
  }

  /// Types [text] as a person would: a tap on the field, then the keys.
  Future<void> type(WidgetTester tester, String text) async {
    await tester.tap(find.byType(EditableText));
    await tester.pump();
    await tester.enterText(find.byType(EditableText), text);
    await tester.pump();
  }

  Future<void> textGoesOut(WidgetTester tester, FakeRepository repository, String text) async {
    expect(find.bySemanticsLabel(voice), findsNothing, reason: 'with "$text" typed, Send is still the mic');
    final before = repository.sent.length;
    await tapSend(tester);
    expect(repository.sent.length, before + 1);
    expect(repository.sent.last.content, text);
    expect(repository.sent.last.files, isEmpty);
  }

  testWidgets('a file sent alone, then a text', (tester) async {
    final repository = await open(tester);
    await attachFile(tester);
    await tapSend(tester);
    expect(repository.sent.single.files.single.name, 'notes.pdf');
    await type(tester, 'hello');
    await textGoesOut(tester, repository, 'hello');
    semantics.dispose();
  });

  testWidgets('a file sent with a text, then another text', (tester) async {
    final repository = await open(tester);
    await type(tester, 'the notes');
    await attachFile(tester);
    await tapSend(tester);
    expect(repository.sent.single.content, 'the notes');
    await type(tester, 'hello');
    await textGoesOut(tester, repository, 'hello');
    semantics.dispose();
  });

  testWidgets('in a DM, a file sent alone, then a text', (tester) async {
    final repository = await open(tester, dm: 'Maya');
    await attachFile(tester);
    await tapSend(tester);
    expect(repository.sent.single.files.single.name, 'notes.pdf');
    await type(tester, 'hello');
    await textGoesOut(tester, repository, 'hello');
    semantics.dispose();
  });

  testWidgets('a file taken out of the tray, then a text', (tester) async {
    final repository = await open(tester);
    await type(tester, 'the notes');
    await attachFile(tester);
    await tester.enterText(find.byType(EditableText), '');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Remove notes.pdf'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(voice), findsOneWidget);
    await type(tester, 'hello');
    await textGoesOut(tester, repository, 'hello');
    semantics.dispose();
  });

  testWidgets('a draft erased leaves nothing to send', (tester) async {
    final repository = FakeRepository()..drafts['r-general'] = const ChatDraft(text: 'saved');
    await open(tester, repository: repository);
    expect(find.bySemanticsLabel('Send'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '');
    await tester.pump();
    expect(find.bySemanticsLabel(voice), findsOneWidget, reason: 'with the box empty, Send is still on');
    semantics.dispose();
  });
}
