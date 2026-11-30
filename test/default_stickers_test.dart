import 'dart:async';

import 'package:duvet/data/default_stickers.dart';
import 'package:duvet/data/emoji_catalog.dart';
import 'package:duvet/data/models.dart';
import 'package:duvet/data/recent_chats.dart';
import 'package:duvet/deep_links.dart';
import 'package:duvet/main.dart';
import 'package:duvet/theme.dart';
import 'package:duvet/widgets/message_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'support/fake_repository.dart';

class _NoLinks implements DeepLinkSource {
  @override
  Stream<Uri> get links => const Stream.empty();
}

String? _urlOf(Widget w) => switch (w) {
  Image(image: ResizeImage(imageProvider: NetworkImage(:final url))) => url,
  Image(image: NetworkImage(:final url)) => url,
  _ => null,
};

/// The default stickers: packs the API ships, which anyone may send anywhere. The picker lists them first, a message
/// sends one by its ID in the clear, and it's drawn as its animated WebP for the theme, or its still one with reduced
/// motion.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    DeepLinkSource.instance = _NoLinks();
    EmojiCatalog.debugUse(await EmojiCatalog.load());
  });

  const art = FakeRepository.ghostWave;
  const attachment = '05050505-0000-4000-8000-0000000000aa';

  test('a sticker to send goes as default_sticker_id or sticker_attachment_id, by what it is', () {
    expect(isDefaultStickerId('ghost/wave'), isTrue);
    expect(isDefaultStickerId('ghost/heart-eyes'), isTrue);
    expect(isDefaultStickerId(attachment), isFalse);
    expect(isDefaultStickerId('ghost'), isFalse);
    expect(stickerFields('ghost/wave'), (stickerAttachmentId: null, defaultStickerId: 'ghost/wave'));
    expect(stickerFields(attachment), (stickerAttachmentId: attachment, defaultStickerId: null));
    expect(stickerFields(null), (stickerAttachmentId: null, defaultStickerId: null));
    expect(stickerFields(''), (stickerAttachmentId: null, defaultStickerId: null));
    // A default sticker sends its ID, a Space's its attachment.
    expect(Sticker.defaultOne(art).sendId, 'ghost/wave');
    expect(FakeRepository.wave.sendId, FakeRepository.wave.attachmentId);
  });

  test('a default sticker\'s message is a sticker, and reads as one', () {
    final m = ChatMessage(
      id: 'm',
      authorId: FakeRepository.maya,
      authorName: 'Maya',
      content: '',
      createdAt: DateTime(2026, 11, 29),
      defaultStickerId: 'ghost/wave',
    );
    expect(m.isSticker, isTrue);
    expect(previewOf(m, (s) => s), 'Sticker');
    expect(m.copyWith().defaultStickerId, 'ghost/wave');
  });

  Widget themed({Brightness brightness = Brightness.light, bool still = false}) => MaterialApp(
    theme: Duvet.material(brightness),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: FTheme(
          data: Duvet.theme(brightness),
          child: Scaffold(body: Center(child: StickerView.defaultOne(art))),
        ),
      ),
    ),
  );

  testWidgets('a default sticker is its animation for the theme, or its still picture with reduced motion', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final shown = <String?>[];
    for (final (brightness, still) in [
      (Brightness.light, false),
      (Brightness.dark, false),
      (Brightness.light, true),
      (Brightness.dark, true),
    ]) {
      await tester.pumpWidget(themed(brightness: brightness, still: still));
      // MaterialApp animates a change of theme.
      await tester.pumpAndSettle();
      shown.add(_urlOf(tester.widget(find.descendant(of: find.byType(StickerView), matching: find.byType(Image)))));
    }
    expect(shown, [art.animated.light, art.animated.dark, art.still.light, art.still.dark]);
    expect(find.bySemanticsLabel('Sticker, Ghost waving'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets("one the API's list lacks, drawn by its files' names, has no name: it reads as a sticker", (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: Duvet.material(Brightness.light),
        home: FTheme(
          data: Duvet.theme(Brightness.light),
          child: Scaffold(
            body: StickerView.defaultOne(
              const DefaultStickerArt(
                id: 'ghost/new',
                name: '',
                packName: '',
                animated: (
                  light: 'https://example.invalid/stickers/ghost/new/light.webp',
                  dark: 'https://example.invalid/stickers/ghost/new/dark.webp',
                ),
                still: (
                  light: 'https://example.invalid/stickers/ghost/new/light.still.webp',
                  dark: 'https://example.invalid/stickers/ghost/new/dark.still.webp',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Sticker'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a default sticker opens full screen as its picture for a dark background, the viewer\'s', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: Duvet.material(Brightness.light),
        home: FTheme(
          data: Duvet.theme(Brightness.light),
          child: Scaffold(body: Center(child: StickerView.defaultOne(art, zoomable: true))),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(StickerView));
    await tester.pumpAndSettle();
    final urls = tester.widgetList<Image>(find.byType(Image)).map(_urlOf).whereType<String>().toSet();
    expect(urls, contains(art.animated.dark));
  });

  testWidgets('the picker lists the default stickers first, and one sends by its ID', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repository = FakeRepository();
    await tester.pumpWidget(DuvetApp(repository: repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Maya'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Emoji and stickers').hitTestable().last);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Stickers').hitTestable().last);
    await tester.pumpAndSettle();
    final pack = tester.getTopLeft(find.text('DUVET GHOST')).dy;
    expect(pack, lessThan(tester.getTopLeft(find.text('DESIGN GUILD')).dy));

    await tester.tap(find.bySemanticsLabel('Sticker, Ghost waving').hitTestable().last);
    await tester.pumpAndSettle();
    final sent = repository.sent.last;
    expect((sent.target.id, sent.sticker?.defaultId, sent.sticker?.sendId), ('c-maya', 'ghost/wave', 'ghost/wave'));
    // It shows in the chat as the default sticker it is, drawn for the theme.
    expect(find.bySemanticsLabel(RegExp('Sticker, Ghost waving')), findsWidgets);
    expect(
      tester.widgetList<Image>(find.descendant(of: find.byType(StickerView), matching: find.byType(Image))).map(_urlOf),
      contains(art.animated.light),
    );
    semantics.dispose();
  });

  testWidgets('the picker opened again lists the default stickers a failed list left out', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // The API's list of the default stickers failed as the chat opened: the Spaces' show alone.
    final repository = FakeRepository()..defaultStickers = [];
    await tester.pumpWidget(DuvetApp(repository: repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Maya'));
    await tester.pumpAndSettle();
    Future<void> openStickers() async {
      await tester.tap(find.bySemanticsLabel('Emoji and stickers').hitTestable().last);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Stickers').hitTestable().last);
      await tester.pumpAndSettle();
    }

    await openStickers();
    expect(find.text('DUVET GHOST'), findsNothing);
    expect(find.text('DESIGN GUILD'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // It came at the next look, in the same chat.
    repository.defaultStickers = [Sticker.defaultOne(art)];
    await openStickers();
    expect(find.text('DUVET GHOST'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets("a default sticker in a chat waits for the API's list of them, never fetched by its files' names", (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repository = FakeRepository()..holdStickers = Completer();
    await tester.pumpWidget(DuvetApp(repository: repository));
    await tester.pumpAndSettle();
    repository.history['c-maya']!.add(
      ChatMessage(
        id: 'm-sticker',
        authorId: FakeRepository.maya,
        authorName: 'Maya',
        content: '',
        createdAt: DateTime(2026, 10, 23, 9, 31),
        defaultStickerId: 'ghost/wave',
      ),
    );
    await tester.tap(find.text('Maya'));
    // Its square pulses while the list waits: nothing settles.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    Iterable<String?> drawn() => tester
        .widgetList<Image>(find.descendant(of: find.byType(StickerView), matching: find.byType(Image)))
        .map(_urlOf);
    expect(drawn(), isEmpty);
    expect(find.bySemanticsLabel('Sticker'), findsOneWidget);

    repository.holdStickers!.complete();
    await tester.pumpAndSettle();
    expect(drawn(), [art.animated.light]);
    semantics.dispose();
  });
}
