import 'dart:async';

import 'package:duvet/data/emoji_catalog.dart';
import 'package:duvet/data/favourites.dart';
import 'package:duvet/data/models.dart';
import 'package:duvet/data/recent_emoji.dart';
import 'package:duvet/deep_links.dart';
import 'package:duvet/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_repository.dart';
import 'support/semantics_actions.dart';

class _NoLinks implements DeepLinkSource {
  @override
  Stream<Uri> get links => const Stream.empty();
}

// An emoji and a sticker of a Space the user left, as their favourites still have them.
const _cake = CustomEmoji(
  id: '0e0e0e0e-0000-4000-8000-0000000000c1',
  name: 'cake',
  url: 'https://example.invalid/cake.png',
  spaceId: 's-left',
);
const _plate = Sticker(
  id: '05050505-0000-4000-8000-0000000000c1',
  name: 'plate',
  attachmentId: '05050505-0000-4000-8000-0000000000c2',
  url: 'https://example.invalid/attachments/05050505-0000-4000-8000-0000000000c2',
  spaceId: 's-left',
);

String? _urlOf(Widget w) => switch (w) {
  Image(image: ResizeImage(imageProvider: NetworkImage(:final url))) => url,
  Image(image: NetworkImage(:final url)) => url,
  _ => null,
};

Finder _imageAt(String url) => find.byWidgetPredicate((w) => _urlOf(w) == url);

/// The user's favourite emojis and stickers (mobile#503).
void main() {
  group('the list', () {
    const thumb = Favourite.ofEmoji('👍');
    const wave = Favourite(FavouriteKind.defaultSticker, 'ghost/wave');
    List<String>? keys(Favourites f) => f.value?.map((x) => x.target).toList();
    Favourite at(String emoji, int minute) =>
        Favourite(FavouriteKind.emoji, emoji, addedAt: DateTime.utc(2026, 12, 24, 9, minute));

    test('an emoji is one favourite, with its variation selector or without', () {
      expect(const Favourite.ofEmoji('❤️').key, const Favourite.ofEmoji('❤').key);
      final list = Favourites()..loaded(0, const [Favourite.ofEmoji('❤️')]);
      expect(favouriteOffer(list.value, const Favourite.ofEmoji('❤')), isFalse);
    });

    test('offers to remove one, to add another the user can use, and nothing while they aren\'t known', () {
      expect(favouriteOffer(null, thumb), isNull);
      expect(favouriteOffer(const [], thumb), isTrue);
      expect(favouriteOffer(const [], thumb, usable: false), isNull);
      expect(favouriteOffer(const [thumb], thumb, usable: false), isFalse);
    });

    test('what changed while the list was on its way goes over it', () {
      final list = Favourites();
      final ask = list.asked();
      list
        ..heard(at('🎉', 3), add: true)
        ..heard(at('👍', 1), add: false);
      expect(list.value, isNull);
      // The answer was read before both.
      list.loaded(ask, [at('👍', 1), at('🔥', 2)]);
      expect(keys(list), ['🔥', '🎉']);
    });

    test('an older session\'s list changes nothing', () {
      final list = Favourites();
      final older = list.asked();
      list
        ..loaded(list.asked(), [at('🔥', 2)])
        ..loaded(older, [at('👍', 1)]);
      expect(keys(list), ['🔥']);
    });

    test('a change shows at once, and one refused goes back and throws', () async {
      final list = Favourites()..loaded(0, [at('🔥', 2)]);
      final answer = Completer<Favourite?>();
      final change = list.change(thumb, add: true, send: () => answer.future);
      expect(keys(list), ['🔥', '👍']);
      answer.completeError(StateError('refused'));
      await expectLater(change, throwsStateError);
      expect(keys(list), ['🔥']);

      final removal = list.change(at('🔥', 2), add: false, send: () async => throw StateError('refused'));
      expect(keys(list), isEmpty);
      await expectLater(removal, throwsStateError);
      expect(keys(list), ['🔥']);
    });

    test('changes go one at a time, in order: one added and removed at once ends up removed', () async {
      final list = Favourites()..loaded(0, const []);
      final sent = <String>[];
      final first = Completer<Favourite?>();
      final add = list.change(
        thumb,
        add: true,
        send: () {
          sent.add('add');
          return first.future;
        },
      );
      final remove = list.change(
        thumb,
        add: false,
        send: () async {
          sent.add('remove');
          return null;
        },
      );
      await pumpEventQueue();
      expect(sent, ['add']);
      expect(keys(list), isEmpty);
      first.complete(at('👍', 1));
      await Future.wait([add, remove]);
      expect(sent, ['add', 'remove']);
      expect(keys(list), isEmpty);
    });

    test('one added again keeps its place, and the event of a change made here doubles nothing', () async {
      final list = Favourites()..loaded(0, [at('👍', 1), at('🔥', 2)]);
      list.heard(at('👍', 1), add: true);
      expect(keys(list), ['👍', '🔥']);
      final change = list.change(wave, add: true, send: () async => wave);
      list.heard(Favourite(wave.kind, wave.target, addedAt: DateTime.utc(2026, 12, 24, 10)), add: true);
      await change;
      expect(keys(list), ['👍', '🔥', 'ghost/wave']);
    });

    test('signing out forgets them, and drops what hadn\'t gone', () async {
      final list = Favourites()..loaded(0, const []);
      final first = Completer<Favourite?>();
      final sent = <String>[];
      final add = list.change(thumb, add: true, send: () => first.future);
      final next = list.change(
        wave,
        add: true,
        send: () async {
          sent.add('wave');
          return null;
        },
      );
      list.clear();
      first.complete(at('👍', 1));
      await Future.wait([add, next]);
      expect(sent, isEmpty);
      expect(list.value, isNull);
    });
  });

  group('in the app', () {
    late SemanticsHandle semantics;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      DeepLinkSource.instance = _NoLinks();
      EmojiCatalog.debugUse(await EmojiCatalog.load());
    });
    setUp(() => RecentEmoji.instance = RecentEmoji(MemoryRecentEmojiStore()));
    tearDown(() => RecentEmoji.instance = RecentEmoji(MemoryRecentEmojiStore()));

    // Maya's chat; the favourites are [have], or not known without them.
    Future<FakeRepository> openMaya(WidgetTester tester, {List<Favourite>? have, List<ChatMessage>? said}) async {
      semantics = tester.ensureSemantics();
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final repository = FakeRepository();
      await tester.pumpWidget(DuvetApp(repository: repository));
      await tester.pumpAndSettle();
      if (have != null) repository.haveFavourites(have);
      if (said != null) repository.history['c-maya'] = said;
      await tester.tap(find.text('Maya'));
      await tester.pumpAndSettle();
      return repository;
    }

    Future<void> tapLabel(WidgetTester tester, Pattern label) async {
      await tester.tap(find.bySemanticsLabel(label).hitTestable().last);
      await tester.pumpAndSettle();
    }

    Future<void> hold(WidgetTester tester, Finder what) async {
      await tester.longPress(what);
      await tester.pumpAndSettle();
    }

    double top(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dy;

    ChatMessage message(String text, {String? stickerUrl, String? defaultStickerId}) => ChatMessage(
      id: 'm-x',
      authorId: FakeRepository.maya,
      authorName: 'Maya',
      content: text,
      createdAt: DateTime(2026, 10, 23, 9),
      stickerUrl: stickerUrl,
      defaultStickerId: defaultStickerId,
    );

    testWidgets('the emoji picker opens on the favourites, before the recently used', (tester) async {
      EmojiCatalog.used('😀');
      final repository = await openMaya(
        tester,
        have: [const Favourite.ofEmoji('🚀'), Favourite.ofCustomEmoji(FakeRepository.party)],
      );
      await tapLabel(tester, 'Emoji and stickers');
      expect(top(tester, 'FAVORITES'), lessThan(top(tester, 'RECENTLY USED')));
      final under = [
        for (final cell in [find.bySemanticsLabel('rocket').first, _imageAt(FakeRepository.party.url).first])
          tester.getTopLeft(cell).dy,
      ];
      expect(under, everyElement(inInclusiveRange(top(tester, 'FAVORITES'), top(tester, 'RECENTLY USED'))));
      // Its tab is the bar's first.
      expect(
        tester.getTopLeft(find.bySemanticsLabel('Jump to Favorites')).dx,
        lessThan(tester.getTopLeft(find.bySemanticsLabel('Jump to Design Guild')).dx),
      );

      await tester.tap(find.bySemanticsLabel('rocket').first);
      await tester.pumpAndSettle();
      await tapLabel(tester, 'Send');
      expect(repository.sent.last.content, '🚀');
      semantics.dispose();
    });

    testWidgets('a long press in the picker adds one, and removes it', (tester) async {
      final repository = await openMaya(tester, have: const []);
      await tapLabel(tester, 'Emoji and stickers');
      expect(find.text('FAVORITES'), findsNothing);

      await hold(tester, find.bySemanticsLabel('grinning'));
      await tester.tap(find.text('Add to favorites'));
      await tester.pumpAndSettle();
      expect(repository.favouriteChanges, ['add emoji 😀']);
      expect(find.text('FAVORITES'), findsOneWidget);
      expect(find.bySemanticsLabel('grinning'), findsNWidgets(2));

      await hold(tester, find.bySemanticsLabel('grinning').first);
      expect(find.text('Add to favorites'), findsNothing);
      await tester.tap(find.text('Remove from favorites'));
      await tester.pumpAndSettle();
      expect(repository.favouriteChanges.last, 'remove emoji 😀');
      expect(find.text('FAVORITES'), findsNothing);
      semantics.dispose();
    });

    testWidgets('one the API refuses goes back, and says why', (tester) async {
      final repository = await openMaya(tester, have: const []);
      repository.favouriteRefusal = const ActionFailed('You have 200 favorite emojis already, remove one first');
      await tapLabel(tester, 'Emoji and stickers');
      await hold(tester, find.bySemanticsLabel('grinning'));
      await tester.tap(find.text('Add to favorites'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('You have 200 favorite emojis already, remove one first'), findsOneWidget);
      expect(find.text('FAVORITES'), findsNothing);
      await tester.pumpAndSettle();
      semantics.dispose();
    });

    testWidgets('an API from before them leaves the picker and the messages as they were', (tester) async {
      await openMaya(tester, said: [message('look <:${FakeRepository.party.id}:>')]);
      expect(customActions(tester).where((a) => a.contains('favorites')), isEmpty);
      await hold(tester, _imageAt(FakeRepository.party.url));
      expect(find.text('Reply'), findsOneWidget);
      expect(find.text('Add to favorites'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      await tapLabel(tester, 'Emoji and stickers');
      expect(find.text('FAVORITES'), findsNothing);
      expect(customActions(tester).where((a) => a.contains('favorites')), isEmpty);
      await hold(tester, find.bySemanticsLabel('grinning'));
      expect(find.text('Add to favorites'), findsNothing);
      semantics.dispose();
    });

    testWidgets('a favourite of a Space the user left stays where it was, only to remove', (tester) async {
      final repository = await openMaya(
        tester,
        have: [
          Favourite.ofCustomEmoji(_cake),
          const Favourite(FavouriteKind.customEmoji, '0e0e0e0e-0000-4000-8000-0000000000dd'),
          Favourite.ofSticker(_plate),
          const Favourite(FavouriteKind.sticker, '05050505-0000-4000-8000-0000000000dd'),
        ],
      );
      await tapLabel(tester, 'Emoji and stickers');
      final cake = find.bySemanticsLabel('You can’t use :cake: any more');
      expect(tester.getSemantics(cake), isSemantics(isButton: true, hasEnabledState: true, isEnabled: false));
      // Deleted: no name nor picture is left of it.
      expect(find.bySemanticsLabel('You can’t use :emoji: any more'), findsOneWidget);
      await tester.tap(cake);
      await tester.pumpAndSettle();
      expect(find.text('FAVORITES'), findsOneWidget, reason: 'nothing was picked');
      await hold(tester, cake);
      expect(find.text('Add to favorites'), findsNothing);
      await tester.tap(find.text('Remove from favorites'));
      await tester.pumpAndSettle();
      expect(repository.favouriteChanges, ['remove customEmoji ${_cake.id}']);
      expect(cake, findsNothing);

      await tapLabel(tester, 'Stickers');
      expect(find.bySemanticsLabel('You can’t use plate any more'), findsOneWidget);
      await hold(tester, find.bySemanticsLabel('Sticker deleted'));
      await tester.tap(find.text('Remove from favorites'));
      await tester.pumpAndSettle();
      expect(repository.favouriteChanges.last, 'remove sticker 05050505-0000-4000-8000-0000000000dd');
      expect(repository.sent, isEmpty);
      semantics.dispose();
    });

    testWidgets('the stickers\' tab has them first, a Space\'s by its own ID', (tester) async {
      final repository = await openMaya(tester, have: const []);
      await tapLabel(tester, 'Emoji and stickers');
      await tapLabel(tester, 'Stickers');
      for (final sticker in ['Sticker, wave', 'Sticker, Ghost waving']) {
        await hold(tester, find.bySemanticsLabel(sticker).last);
        await tester.tap(find.text('Add to favorites'));
        await tester.pumpAndSettle();
      }
      expect(repository.favouriteChanges, [
        'add sticker ${FakeRepository.wave.id}',
        'add defaultSticker ${FakeRepository.ghostWave.id}',
      ]);
      expect(top(tester, 'FAVORITES'), lessThan(top(tester, 'DUVET GHOST')));
      expect(find.bySemanticsLabel('Sticker, wave'), findsNWidgets(2));

      await tester.tap(find.bySemanticsLabel('Sticker, wave').first);
      await tester.pumpAndSettle();
      expect(repository.sent.last.sticker?.id, FakeRepository.wave.id);
      semantics.dispose();
    });

    testWidgets('a search shows no section of theirs', (tester) async {
      await openMaya(tester, have: const [Favourite.ofEmoji('🚀')]);
      await tapLabel(tester, 'Emoji and stickers');
      await tester.enterText(find.byType(TextField).last, 'rocket');
      await tester.pumpAndSettle();
      expect(find.text('FAVORITES'), findsNothing);
      expect(find.bySemanticsLabel('rocket'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a reaction\'s picker has the favourite emojis', (tester) async {
      final repository = await openMaya(tester, have: const [Favourite.ofEmoji('🚀')], said: [message('shipped')]);
      await hold(tester, find.text('shipped'));
      await tapLabel(tester, 'More reactions');
      expect(find.text('FAVORITES'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('rocket').first);
      await tester.pumpAndSettle();
      expect(repository.reactions.last, ('m-x', '🚀', true));
      semantics.dispose();
    });

    testWidgets('a custom emoji of a message held offers it, and its text held doesn\'t', (tester) async {
      final party = FakeRepository.party;
      final repository = await openMaya(tester, have: const [], said: [message('look at this <:${party.id}:>')]);
      await hold(tester, _imageAt(party.url));
      await tester.tap(find.text('Add to favorites'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(repository.favouriteChanges, ['add customEmoji ${party.id}']);
      expect(find.text('Added to favorites'), findsOneWidget);
      await tester.pumpAndSettle();

      await hold(tester, _imageAt(party.url));
      await tester.tap(find.text('Remove from favorites'));
      await tester.pumpAndSettle();
      expect(repository.favouriteChanges.last, 'remove customEmoji ${party.id}');

      await tester.longPressAt(tester.getTopLeft(find.textContaining('look at this')) + const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('Reply'), findsOneWidget);
      expect(find.text('Add to favorites'), findsNothing);
      semantics.dispose();
    });

    testWidgets('an emoji alone, drawn large, offers it too', (tester) async {
      final party = FakeRepository.party;
      await openMaya(tester, have: const [], said: [message('<:${party.id}:>')]);
      await hold(tester, _imageAt(party.url));
      expect(find.text('Add to favorites'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('an emoji of a Space the user isn\'t in offers nothing, unless it is a favourite', (tester) async {
      final repository = await openMaya(tester, have: const [], said: [message('look <:${_cake.id}:>')]);
      final cake = _imageAt('https://example.invalid/emojis/${_cake.id}');
      await hold(tester, cake);
      expect(find.text('Reply'), findsOneWidget);
      expect(find.text('Add to favorites'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      repository.haveFavourites([Favourite.ofCustomEmoji(_cake)]);
      await tester.pumpAndSettle();
      await hold(tester, cake);
      expect(find.text('Remove from favorites'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a message\'s sticker held offers it: the user\'s, a default one, and to remove one of a Space left', (
      tester,
    ) async {
      const wave = FakeRepository.wave;
      final repository = await openMaya(
        tester,
        have: const [],
        said: [message('', stickerUrl: 'https://example.invalid/attachments/${wave.attachmentId}?sig=x&exp=1')],
      );
      Future<void> pick(String item) async {
        await hold(tester, find.bySemanticsLabel(RegExp(r'^Sticker\b')).hitTestable().last);
        await tester.tap(find.text(item));
        await tester.pumpAndSettle();
      }

      Future<void> show(ChatMessage m) async {
        repository.push('c-maya', MessageDeleted('m-x'));
        await tester.pumpAndSettle();
        repository.push('c-maya', MessageCreated(m));
        await tester.pumpAndSettle();
      }

      await pick('Add to favorites');
      expect(repository.favouriteChanges, ['add sticker ${wave.id}']);

      await show(message('', defaultStickerId: FakeRepository.ghostWave.id));
      await pick('Add to favorites');
      expect(repository.favouriteChanges.last, 'add defaultSticker ${FakeRepository.ghostWave.id}');

      repository.haveFavourites([Favourite.ofSticker(_plate)]);
      await show(message('', stickerUrl: '${_plate.url}?sig=x&exp=1'));
      await pick('Remove from favorites');
      expect(repository.favouriteChanges.last, 'remove sticker ${_plate.id}');
      semantics.dispose();
    });

    testWidgets('a screen reader has them among the actions, of a cell and of a message\'s emojis', (tester) async {
      final party = FakeRepository.party;
      final repository = await openMaya(
        tester,
        have: const [],
        said: [message('look <:${party.id}:> and <:${_cake.id}:>')],
      );
      expect(customActions(tester).where((a) => a.contains('favorites')), ['Add :party: to favorites']);
      await performAction(tester, 'Add :party: to favorites');
      expect(repository.favouriteChanges, ['add customEmoji ${party.id}']);
      expect(customActions(tester).where((a) => a.contains('favorites')), ['Remove :party: from favorites']);

      await tapLabel(tester, 'Emoji and stickers');
      final grinning = find.bySemanticsLabel('grinning');
      expect(actionLabels(tester.getSemantics(grinning)), ['Add to favorites']);
      semantics.dispose();
    });
  });
}
