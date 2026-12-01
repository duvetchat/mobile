// mobile#54: what TalkBack and VoiceOver read, in English and Spanish: a message as one stop (its author, quote, text,
// time, then its reactions; its files after it), spoilers kept until revealed, the reply's mention toggle, overlines
// in their own case, the voice note's mic, and the words of the rows and quick reactions in the phone's language.
import 'dart:ui' show Tristate;

import 'package:clock/clock.dart';
import 'package:duvet/deep_links.dart';
import 'package:duvet/l10n/l10n.dart';
import 'package:duvet/widgets/media.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/a11y_screens.dart';
import 'support/fake_repository.dart';

class _NoLinks implements DeepLinkSource {
  @override
  Stream<Uri> get links => const Stream.empty();
}

class _Recorder implements VoiceRecorder {
  final void Function() onStart;
  _Recorder(this.onStart);

  @override
  Future<bool> start() async {
    onStart();
    return true;
  }

  @override
  Stream<double> get levels => const Stream.empty();

  @override
  Future<Recording?> stop() async => null;

  @override
  Future<void> cancel() async {}
}

SemanticsNode _node(WidgetTester tester, Pattern label) => tester.getSemantics(find.bySemanticsLabel(label));

List<String> _actions(SemanticsNode node) => [
  for (final id in node.getSemanticsData().customSemanticsActionIds ?? const <int>[])
    ?CustomSemanticsAction.getAction(id)!.label,
];

void _perform(WidgetTester tester, SemanticsNode node, String action) =>
    tester.binding.renderViews.first.owner!.semanticsOwner!.performAction(
      node.id,
      SemanticsAction.customAction,
      CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: action)),
    );

List<String> _childLabels(SemanticsNode node) => [
  for (final child in node.debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)) child.label,
];

Future<(FakeRepository, AppLocalizations)> _open(WidgetTester tester, {bool spanish = false}) async {
  late FakeRepository repository;
  await withClock(day, () async {
    repository = await app(tester, (dark: false, scale: 1, spanish: spanish));
  });
  return (repository, words(tester));
}

Future<AppLocalizations> _richChat(WidgetTester tester, {bool spanish = false}) async {
  final (repository, l) = await _open(tester, spanish: spanish);
  await withClock(day, () async => screens['rich chat']!(tester, l, repository));
  return l;
}

void main() {
  setUpAll(() => DeepLinkSource.instance = _NoLinks());

  testWidgets('a message is one stop: who, the quote, the text, the time, then its reactions; its files after it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _richChat(tester);
    // Every message says who and when, though a run shows them once.
    expect(find.bySemanticsLabel('Maya\nHey! Did you see the new tab bar?\n09:00'), findsOneWidget);
    expect(find.bySemanticsLabel('You\nYes, way better than the side panels.\n09:00'), findsOneWidget);

    final rich = _node(tester, 'Maya\nLook spoiler here\n09:05\nReactions: 👍 2, you reacted');
    expect(
      _actions(rich),
      containsAll([
        'Reply',
        'Message options',
        'Maya’s profile',
        'Remove your 👍 reaction',
        'See who reacted with 👍',
        'Add reaction',
        'Reveal spoiler',
      ]),
    );
    // Its files, each a stop of its own, right after it; a GIF's badge is no stop.
    expect(_childLabels(rich), ['GIF, cat.gif', 'Spoiler, Photo, dog.png', 'PDF, notes.pdf, 2.0 KB']);
    expect(find.bySemanticsLabel(RegExp(r'^GIF( ▶)?$')), findsNothing);
    // The avatar and the reactions' chips are no stops of their own: their taps are the message's actions.
    expect(find.bySemanticsLabel('Maya’s profile'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('^👍')), findsNothing);

    final reply = _node(tester, 'You\nReplying to Maya: Look\nSure\n09:00');
    expect(_actions(reply), contains('Jump to message'));
    semantics.dispose();
  });

  testWidgets('a message reads in Spanish as a whole, its parts in Spanish word order', (tester) async {
    final semantics = tester.ensureSemantics();
    await _richChat(tester, spanish: true);
    final rich = _node(tester, 'Maya\nLook spoiler here\n09:05\nReacciones: 👍 2, ya reaccionaste');
    expect(_actions(rich), containsAll(['Perfil de Maya', 'Quitar tu reacción 👍', 'Ver quién reaccionó con 👍']));
    expect(find.bySemanticsLabel('Tú\nRespuesta a Maya: Look\nSure\n09:00'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a spoiler keeps its text from screen readers until it is revealed', (tester) async {
    final semantics = tester.ensureSemantics();
    await _richChat(tester);
    final rich = _node(tester, RegExp('^Maya\nLook spoiler here'));
    expect(rich.label, isNot(contains('the surprise')));
    _perform(tester, rich, 'Reveal spoiler');
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('^Maya\nLook the surprise here')), findsOneWidget);
    semantics.dispose();
  });

  for (final spanish in [false, true]) {
    testWidgets('the reply bar\'s @ says what it turns on, and whether it is (${spanish ? 'Spanish' : 'English'})', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final l = await _richChat(tester, spanish: spanish);
      _perform(tester, _node(tester, RegExp('^Maya\nHey!')), l.chatReply);
      await tester.pumpAndSettle();
      final toggle = _node(tester, l.chatMentionNamed('Maya'));
      expect(toggle.getSemanticsData().flagsCollection.isToggled, Tristate.isTrue);
      expect(find.bySemanticsLabel(RegExp('^@ O')), findsNothing);
      tester.semantics.tap(find.semantics.byLabel(l.chatMentionNamed('Maya')));
      await tester.pumpAndSettle();
      expect(_node(tester, l.chatMentionNamed('Maya')).getSemanticsData().flagsCollection.isToggled, Tristate.isFalse);
      semantics.dispose();
    });
  }

  testWidgets('the mic says what it does, and a screen reader\'s double tap records hands-free', (tester) async {
    final semantics = tester.ensureSemantics();
    var recordings = 0;
    VoiceRecorder.create = () => _Recorder(() => recordings++);
    addTearDown(() => VoiceRecorder.create = RecordVoiceRecorder.new);
    final (_, l) = await _open(tester);
    await tapText(tester, 'Maya');
    tester.semantics.tap(find.semantics.byLabel(l.chatVoiceNoteRecord));
    await tester.pumpAndSettle();
    expect(recordings, 1);
    // Hands-free: its own Cancel and Send.
    expect(find.bySemanticsLabel(l.chatRecordingCancel), findsOneWidget);
    expect(find.bySemanticsLabel(l.chatRecordingSend), findsOneWidget);
    semantics.dispose();
  });

  for (final spanish in [false, true]) {
    testWidgets('overlines read as words, in their own case (${spanish ? 'Spanish' : 'English'})', (tester) async {
      final semantics = tester.ensureSemantics();
      final (repository, l) = await _open(tester, spanish: spanish);
      await withClock(day, () async => screens['appearance']!(tester, l, repository));
      final theme = l.settingsThemeTitle;
      expect(find.text(theme.toUpperCase()), findsOneWidget);
      final named = [
        for (final e in find.bySemanticsLabel(theme).evaluate()) tester.getSemantics(find.byWidget(e.widget)),
      ];
      expect(named.any((n) => n.getSemanticsData().flagsCollection.isHeader), isTrue);
      expect(find.bySemanticsLabel(theme.toUpperCase()), findsNothing);
      semantics.dispose();
    });
  }

  testWidgets('a chat\'s row and the quick reactions speak Spanish to a Spanish phone', (tester) async {
    final semantics = tester.ensureSemantics();
    final _ = await _open(tester, spanish: true);
    expect(find.bySemanticsLabel(RegExp('^Maya, sin leer')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'\bunread\b')), findsNothing);
    await tapText(tester, 'Maya');
    await tester.longPress(find.text('Hey! Did you see the new tab bar?'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Reaccionar con pulgar arriba'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'\+1')), findsNothing);
    semantics.dispose();
  });
}
