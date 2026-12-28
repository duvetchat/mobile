import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:duvet/data/emoji_catalog.dart';
import 'package:duvet/data/models.dart';
import 'package:duvet/deep_links.dart';
import 'package:duvet/e2e/decrypted_files.dart';
import 'package:duvet/e2e/engine.dart' show KeyChange;
import 'package:duvet/e2e/files.dart' show ShownFile;
import 'package:duvet/forward.dart';
import 'package:duvet/main.dart';
import 'package:duvet/widgets/chrome.dart';
import 'package:duvet/widgets/media_actions.dart';
import 'package:duvet/widgets/rows.dart' show DuvetButton, SearchField;
import 'package:duvet_client/duvet.dart' as duvet;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_repository.dart';
import 'support/semantics_actions.dart';

const _general = RoomTarget(spaceId: 's-guild', roomId: 'r-general');
const _news = RoomTarget(spaceId: 's-guild', roomId: 'r-news');
const _dm = ConversationTarget('c-maya');

class _NoLinks implements DeepLinkSource {
  @override
  Stream<Uri> get links => const Stream.empty();
}

/// The fake, with the rooms' permissions a test takes away, and what a conversation's send does as a test says.
class _Fake extends FakeRepository {
  final denied = <(String, int)>{};

  @override
  bool canInRoom(String spaceId, String roomId, int bit) =>
      !denied.contains((roomId, bit)) && super.canInRoom(spaceId, roomId, bit);

  /// The chats whose sends fail, with what they throw.
  final refuses = <String, Object>{};

  /// How many sends and forwards go on at once, at most.
  int most = 0;
  var _now = 0;

  Future<T> _counted<T>(Future<T> Function() work) async {
    _now++;
    if (_now > most) most = _now;
    try {
      return await work();
    } finally {
      _now--;
    }
  }

  @override
  Future<ChatMessage> forward(
    RoomTarget target, {
    required RoomTarget from,
    required String messageId,
    required String nonce,
  }) => _counted(() => super.forward(target, from: from, messageId: messageId, nonce: nonce));

  /// What reading a message by its ID fails with.
  Object? unreadable;

  @override
  Future<ChatMessage> fetchMessage(ChatTarget target, String messageId) async {
    if (unreadable case final error?) throw error;
    return super.fetchMessage(target, messageId);
  }

  /// The files' bytes as each send found them.
  final sentBytes = <List<List<int>>>[];

  @override
  Future<ChatMessage> send(
    ChatTarget target,
    String content, {
    required String nonce,
    List<OutgoingFile> files = const [],
    Sticker? sticker,
    String? replyTo,
    bool? mentionRepliedUser,
    bool mentionsNobody = false,
    void Function(double progress)? onProgress,
    Future<void>? cancel,
  }) => _counted(() async {
    sentBytes.add([for (final f in files) await File(f.path).readAsBytes()]);
    if (refuses[target.id] case final error?) {
      await holdSends?.future;
      throw error;
    }
    return super.send(
      target,
      content,
      nonce: nonce,
      files: files,
      sticker: sticker,
      replyTo: replyTo,
      mentionRepliedUser: mentionRepliedUser,
      mentionsNobody: mentionsNobody,
      onProgress: onProgress,
      cancel: cancel,
    );
  });
}

ChatMessage _message({
  String content = '',
  bool notice = false,
  bool ephemeral = false,
  bool loading = false,
  bool v2 = false,
  bool pending = false,
  bool waiting = false,
  String? stickerUrl,
  List<MessageAttachment> attachments = const [],
  List<MessageEmbed> embeds = const [],
  bool voice = false,
  ForwardOrigin? forwardedFrom,
}) => ChatMessage(
  id: 'm9',
  authorId: FakeRepository.maya,
  authorName: 'Maya',
  content: content,
  createdAt: DateTime(2026, 10, 23, 10),
  isNotice: notice,
  isEphemeral: ephemeral,
  isLoading: loading,
  isComponentsV2: v2,
  pending: pending,
  waiting: waiting,
  stickerUrl: stickerUrl,
  attachments: attachments,
  embeds: embeds,
  isVoice: voice,
  forwardedFrom: forwardedFrom,
);

const _file = MessageAttachment(
  id: 'a1',
  filename: 'notes.pdf',
  contentType: 'application/pdf',
  url: 'https://example.invalid/a1',
  sizeBytes: 5,
);
const _embed = MessageEmbed(title: 'Release notes', description: 'What changed');

// OpusHead: version 1, mono, 312 samples of pre-skip, 48 kHz.
final _opusHead = [...ascii.encode('OpusHead'), 1, 1, 0x38, 0x01, 0x80, 0xbb, 0, 0, 0, 0, 0];

/// An Ogg Opus of [frames] packets of 20 ms, in one page after its head's and its tags'.
Uint8List _ogg(int frames) {
  List<int> page(int flags, List<List<int>> packets) => [
    ...ascii.encode('OggS'),
    0,
    flags,
    ...List.filled(20, 0),
    packets.length,
    for (final p in packets) p.length,
    for (final p in packets) ...p,
  ];
  return Uint8List.fromList([
    ...page(2, [_opusHead]),
    ...page(0, [
      [...ascii.encode('OpusTags'), 0, 0, 0, 0, 0, 0, 0, 0],
    ]),
    ...page(4, List.filled(frames, const [0xf8, 1, 2])),
  ]);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    DeepLinkSource.instance = _NoLinks();
    EmojiCatalog.debugUse(await EmojiCatalog.load());
  });

  group('what can be forwarded, and where', () {
    test('a text, a sticker, files, a voice note, embeds; as the API has it', () {
      expect(canForward(_message(content: 'hey')), isTrue);
      expect(canForward(_message(stickerUrl: 'https://example.invalid/wave.png')), isTrue);
      expect(canForward(_message(attachments: const [_file])), isTrue);
      expect(canForward(_message(attachments: const [_file], voice: true)), isTrue);
      expect(canForward(_message(embeds: const [_embed])), isTrue);
      expect(
        canForward(
          _message(
            content: 'again',
            forwardedFrom: const ForwardOrigin(messageId: 'm1', roomId: 'r-general', spaceId: 's-guild'),
          ),
        ),
        isTrue,
      );
    });

    test('not a notice, a bot\'s answer to the user alone or still coming, components v2, or nothing at all', () {
      expect(canForward(_message(content: 'x', notice: true)), isFalse);
      expect(canForward(_message(content: 'x', ephemeral: true)), isFalse);
      expect(canForward(_message(content: 'x', loading: true)), isFalse);
      expect(canForward(_message(content: 'x', v2: true)), isFalse);
      expect(canForward(_message(content: '  \n')), isFalse);
    });

    test('nor one being sent, or one this device doesn\'t hold', () {
      expect(canForward(_message(content: 'x', pending: true)), isFalse);
      expect(canForward(_message(content: 'x', waiting: true)), isFalse);
    });

    test('a conversation\'s goes to no room, and one of embeds alone to no conversation', () {
      expect(refusedPlaces(_message(content: 'x'), _dm), RefusedPlaces.rooms);
      expect(refusedPlaces(_message(embeds: const [_embed]), _general), RefusedPlaces.conversations);
      expect(refusedPlaces(_message(content: 'x', embeds: const [_embed]), _general), isNull);
    });
  });

  group('the chats', () {
    late _Fake repository;
    setUp(() async {
      repository = _Fake();
      await repository.restore();
      repository.spaces.value = [
        const Space(
          id: 's-guild',
          name: 'Design Guild',
          onlineCount: 1,
          ownerId: FakeRepository.maya,
          sections: [
            RoomSection(
              name: null,
              rooms: [
                Room(id: 'r-general', spaceId: 's-guild', name: 'general', kind: RoomKind.text, position: 0),
                Room(id: 'r-news', spaceId: 's-guild', name: 'news', kind: RoomKind.text, position: 1),
                Room(id: 'r-lounge', spaceId: 's-guild', name: 'lounge', kind: RoomKind.voice, position: 2),
              ],
            ),
          ],
        ),
      ];
    });

    List<String> names(List<ForwardTarget> targets) => [for (final t in targets) t.name];

    test('the direct messages, the groups and the text rooms the user can send in', () {
      final m = _message(content: 'x');
      expect(names(forwardTargets(repository, m, _general)), ['Maya', 'Leo', 'Design crew', 'general', 'news']);
      repository.denied.add(('r-news', Perm.sendMessages));
      expect(names(forwardTargets(repository, m, _general)), ['Maya', 'Leo', 'Design crew', 'general']);
      repository.denied.add(('r-general', Perm.viewChannels));
      expect(names(forwardTargets(repository, m, _general)), ['Maya', 'Leo', 'Design crew']);
    });

    test('the one with the newest message first', () {
      repository.latest.value = {
        'r-news': FakeRepository.message(
          'm5',
          author: FakeRepository.leo,
          name: 'Leo',
          text: 'x',
          at: DateTime(2026, 10, 23, 12),
        ),
        'c-leo': FakeRepository.message(
          'm4',
          author: FakeRepository.leo,
          name: 'Leo',
          text: 'x',
          at: DateTime(2026, 10, 23, 11),
        ),
      };
      expect(names(forwardTargets(repository, _message(content: 'x'), _general)), [
        'news',
        'Leo',
        'Maya',
        'Design crew',
        'general',
      ]);
    });

    test('a conversation\'s message offers conversations alone; one of embeds alone, rooms', () {
      expect(names(forwardTargets(repository, _message(content: 'x'), _dm)), ['Maya', 'Leo', 'Design crew']);
      expect(names(forwardTargets(repository, _message(embeds: const [_embed]), _general)), ['general', 'news']);
    });

    test('a search: the names that start with it, then those that have it, any case; 50 at most', () {
      final targets = forwardTargets(repository, _message(content: 'x'), _general);
      expect(names(searchTargets(targets, ' GE ')), ['general']);
      expect(names(searchTargets(targets, 'e')), ['Leo', 'Design crew', 'general', 'news']);
      expect(names(searchTargets(targets, 'ne')), ['news', 'general']);
      expect(searchTargets(targets, 'zzz'), isEmpty);
      expect(
        searchTargets([for (var i = 0; i < 80; i++) ForwardTarget(target: _news, name: 'n$i')], ''),
        hasLength(targetsShown),
      );
    });
  });

  group('on its way', () {
    late _Fake repository;
    late Directory media;
    late DecryptedFiles before;
    late _Downloads downloads;
    setUp(() async {
      repository = _Fake();
      await repository.restore();
      media = Directory.systemTemp.createTempSync('duvet-forward-');
      before = DecryptedFiles.instance;
      DecryptedFiles.instance = DecryptedFiles(folder: () async => media);
      downloads = _Downloads();
      MediaActions.instance = downloads;
    });
    tearDown(() {
      DecryptedFiles.instance = before;
      MediaActions.instance = const MediaActions();
      media.deleteSync(recursive: true);
    });

    final asked = <String>[];
    var yes = true;
    setUp(() {
      asked.clear();
      yes = true;
    });

    // As the API has the message now, which a send to a conversation reads.
    void isNow(ChatMessage message, {ChatTarget from = _general}) => repository.older[from.id] = [message];

    Forwarding forwarding(ChatMessage message, {ChatTarget from = _general}) {
      isNow(message, from: from);
      return Forwarding(
        repository,
        message: message,
        from: from,
        mayGo: (id) async {
          asked.add(id);
          return yes;
        },
      );
    }

    ForwardTarget to(ChatTarget target) => ForwardTarget(target: target, name: target.id);
    ChatMessage original() => repository.history['r-general']!.single;
    List<File> copies() => media.listSync(recursive: true).whereType<File>().toList();

    test('to a room, the API makes the copy, and the note is a message of its own after it', () async {
      final f = forwarding(original());
      await f.send([to(_news)], '  look at this ');
      expect(f.done, isTrue);
      expect(repository.forwards.single.target, _news);
      expect(repository.forwards.single.from, _general);
      expect(repository.forwards.single.messageId, 'm3');
      final note = repository.sent.single;
      expect((note.target, note.content), (_news, 'look at this'));
      expect(note.nonce, isNot(repository.forwards.single.nonce));
      // Nobody's asked about a room, and the note mentions whom it names.
      expect(asked, isEmpty);
      expect(repository.mentioningNobody, isEmpty);
    });

    test('to a conversation, a message of this device\'s own: the text, mentioning nobody, then the note', () async {
      final f = forwarding(original());
      await f.send([to(_dm)], 'look');
      expect(f.done, isTrue);
      expect(repository.forwards, isEmpty);
      expect(
        [for (final s in repository.sent) (s.target, s.content)],
        [(_dm, 'Pushed the new type ramp'), (_dm, 'look')],
      );
      expect(repository.mentioningNobody, [repository.sent.first.nonce]);
      expect(asked, ['c-maya', 'c-maya']);
    });

    test('no note, nothing after it', () async {
      final f = forwarding(original());
      await f.send([to(_news), to(_dm)], '   ');
      expect((repository.forwards.length, repository.sent.length), (1, 1));
    });

    test('a conversation gets the message as it is when it\'s sent, edited since the sheet opened', () async {
      final f = forwarding(_message(content: 'see you at five'));
      isNow(_message(content: 'see you at six'));
      await f.send([to(_dm)], '');
      expect(repository.sent.single.content, 'see you at six');
    });

    test('a retry too: what this device kept of the text from before is let go of first', () async {
      repository.refuses['c-maya'] = Exception('offline');
      final f = forwarding(_message(content: 'see you at five'));
      await f.send([to(_dm)], '');
      expect(f.deliveries.single.error, 'Message not sent');
      // Nothing changed: it goes again as this device holds it.
      await f.retry();
      expect(repository.discarded, isEmpty);

      isNow(_message(content: 'see you at six'));
      repository.refuses.clear();
      await f.retry();
      expect(f.done, isTrue);
      final nonce = f.deliveries.single.nonce;
      expect(repository.discarded, [nonce]);
      expect((repository.sent.single.content, repository.sent.single.nonce), ('see you at six', nonce));
    });

    test('unless it had gone as it was, its answer lost: it isn\'t sent twice', () async {
      repository.refuses['c-maya'] = Exception('offline');
      final f = forwarding(_message(content: 'see you at five'));
      await f.send([to(_dm)], '');
      isNow(_message(content: 'see you at six'));
      repository.refuses.clear();
      repository.wentAfterAll.add(f.deliveries.single.nonce);
      await f.retry();
      expect(f.done, isTrue);
      expect(repository.sent, isEmpty);
    });

    test('one deleted since, or whose room was lost, doesn\'t go; one that couldn\'t be read may later', () async {
      final f = forwarding(_message(content: 'see you at five'));
      for (final status in [404, 403]) {
        repository.unreadable = duvet.DuvetApiException(action: 'get message', statusCode: status);
        await f.send([to(_dm)], 'look');
        expect(f.deliveries.single.error, 'That message is gone');
      }
      repository.unreadable = const duvet.DuvetApiException(action: 'get message', statusCode: 502);
      await f.send([to(_dm)], 'look');
      expect(f.deliveries.single.error, 'Message not sent');
      expect(repository.sent, isEmpty);
      repository.unreadable = null;
      await f.retry();
      expect([for (final s in repository.sent) s.content], ['see you at five', 'look']);
    });

    test('a file that lands after it ended leaves no copy', () async {
      final landing = downloads.holds = Completer();
      downloads.bytes[_file.url] = [1, 2, 3, 4, 5];
      final f = forwarding(_message(attachments: const [_file]));
      final sending = f.send([to(_dm)], '');
      await pumpEventQueue();
      f.cancel();
      await sending;
      await f.letGo();
      landing.complete();
      final aside = Directory('${media.path}/forward');
      for (var i = 0; i < 400 && !(aside.existsSync() && aside.listSync().isEmpty); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(aside.listSync(), isEmpty);
      expect(repository.sent, isEmpty);
    });

    test('its files go whole, downloaded once for every conversation, and the copies go as it ends', () async {
      downloads.bytes[_file.url] = [1, 2, 3, 4, 5];
      final f = forwarding(_message(content: 'the notes', attachments: const [_file]));
      await f.send([to(_dm), to(const ConversationTarget('c-leo'))], '');
      expect(f.done, isTrue);
      expect(downloads.asked, [_file.url]);
      for (final sent in repository.sent) {
        expect(sent.content, 'the notes');
        expect([for (final file in sent.files) (file.name, file.contentType)], [('notes.pdf', 'application/pdf')]);
      }
      expect(repository.sentBytes, [
        [
          [1, 2, 3, 4, 5],
        ],
        [
          [1, 2, 3, 4, 5],
        ],
      ]);
      expect(copies(), hasLength(1));
      expect(await f.letGo(), 0);
      expect(copies(), isEmpty);
    });

    test('a link the storage refuses is renewed; a file that can\'t be read says which, and sends nothing', () async {
      repository.renewedLinks['a1'] = _file.url;
      final f = forwarding(_message(content: 'the notes', attachments: const [_file]));
      await f.send([to(_dm)], 'look');
      expect(f.deliveries.single.status, DeliveryStatus.failed);
      expect(f.deliveries.single.error, '“notes.pdf” couldn’t be downloaded');
      expect(repository.sent, isEmpty);
      expect(repository.linksAsked.last, (id: 'a1', refused: true));
      // Then its new link works.
      repository.renewedLinks['a1'] = 'https://example.invalid/renewed';
      downloads.bytes['https://example.invalid/renewed'] = [1, 2, 3, 4, 5];
      await f.retry();
      expect(f.done, isTrue);
      expect([for (final s in repository.sent) s.content], ['the notes', 'look']);
    });

    test('a file that came short is not forwarded', () async {
      downloads.bytes[_file.url] = [1, 2];
      final f = forwarding(_message(attachments: const [_file]));
      await f.send([to(_dm)], '');
      expect(f.deliveries.single.error, '“notes.pdf” couldn’t be downloaded');
      expect(repository.sent, isEmpty);
    });

    test('a room\'s voice note goes as a voice note, with the length its audio plays', () async {
      final audio = _ogg(150);
      const note = MessageAttachment(
        id: 'v1',
        filename: 'voice-note.ogg',
        contentType: 'audio/ogg',
        url: 'https://example.invalid/v1',
      );
      downloads.bytes[note.url] = audio;
      final f = forwarding(_message(attachments: const [note], voice: true));
      await f.send([to(_dm)], '');
      expect(f.done, isTrue);
      expect(repository.sent, isEmpty);
      expect(repository.voiceNotes.single.$1, audio);
      expect(repository.voiceNotes.single.$2, 'ogg');
      expect(repository.voiceWaveforms.single, hasLength(64));
      expect(repository.voiceLengths.single, const Duration(milliseconds: (150 * 960 - 312) ~/ 48));
    });

    test('and a conversation\'s, with its own waveform and length, decrypted here', () async {
      final waveform = Uint8List.fromList([for (var i = 0; i < 64; i++) i]);
      final sealed = ShownFile(
        id: 'v2',
        key: 'k',
        sha256: base64Encode(sha256.convert(const [7, 8, 9]).bytes),
        size: 3,
        name: 'voice-note.ogg',
        said: 'audio/ogg',
        durationMs: 4200,
        waveform: base64Encode(waveform),
      );
      DecryptedFiles.instance.useOpener(
        _Opener({
          'v2': Uint8List.fromList([7, 8, 9]),
        }),
      );
      final f = forwarding(
        _message(
          voice: true,
          attachments: [
            MessageAttachment(
              id: 'v2',
              filename: 'voice-note.ogg',
              contentType: 'audio/ogg',
              url: 'https://example.invalid/v2',
              sealed: sealed,
            ),
          ],
        ),
        from: _dm,
      );
      await f.send([to(const ConversationTarget('c-leo'))], '');
      expect(f.deliveries.single.error, isNull);
      expect(repository.voiceNotes.single.$1, [7, 8, 9]);
      expect(repository.voiceWaveforms.single, waveform);
      expect(repository.voiceLengths.single, const Duration(milliseconds: 4200));
      expect(downloads.asked, isEmpty);
    });

    test('a sticker goes by the ID its messages have, alone', () async {
      const id = '05050505-0000-4000-8000-0000000000aa';
      final f = forwarding(_message(stickerUrl: 'https://example.invalid/attachments/$id'));
      await f.send([to(_dm)], '');
      expect((repository.sent.single.sticker?.sendId, repository.sent.single.content), (id, ''));
    });

    test('three at once, each on its own: one that fails holds up none', () async {
      repository.refusesForwards['r-1'] = 'You can’t send messages in this room';
      final f = forwarding(original());
      await f.send([for (var i = 0; i < 7; i++) to(RoomTarget(spaceId: 's-guild', roomId: 'r-$i'))], '');
      expect(repository.most, 3);
      expect(f.done, isFalse);
      expect(
        [for (final d in f.deliveries) d.status],
        [for (var i = 0; i < 7; i++) i == 1 ? DeliveryStatus.failed : DeliveryStatus.sent],
      );
      expect(f.deliveries[1].error, 'You can’t send messages in this room');

      // A retry goes there alone, under the same nonce, so what the API had posted is posted once.
      final first = repository.forwards.firstWhere((r) => r.target.roomId == 'r-1').nonce;
      repository.refusesForwards.clear();
      await f.retry();
      expect(f.done, isTrue);
      expect(repository.forwards, hasLength(8));
      expect((repository.forwards.last.target.roomId, repository.forwards.last.nonce), ('r-1', first));
    });

    test('a note that fails says so, and its retry forwards nothing twice', () async {
      repository.refuses['r-news'] = const ActionFailed('Slow down');
      final f = forwarding(original());
      await f.send([to(_news)], 'look');
      expect(f.deliveries.single.error, 'Forwarded, but without your message. Slow down');
      repository.refuses.clear();
      await f.retry();
      expect(f.done, isTrue);
      expect((repository.forwards.length, repository.sent.single.content), (1, 'look'));
    });

    test(
      'a verified contact\'s changed key asks first: a no sends nothing there, and holds up no other chat',
      () async {
        yes = false;
        final f = forwarding(original());
        await f.send([to(_dm), to(_news)], '');
        expect([for (final d in f.deliveries) d.status], [DeliveryStatus.failed, DeliveryStatus.sent]);
        expect(f.deliveries.first.error, 'Not sent');
        expect(repository.sent, isEmpty);
      },
    );

    test('Cancel: what hasn\'t gone doesn\'t, and what had gone after all is told once it closes', () async {
      final hold = repository.holdSends = Completer();
      repository.refuses['c-maya'] = Exception('cancelled');
      final f = forwarding(original());
      final sending = f.send([
        to(_dm),
        to(_news),
        to(const RoomTarget(spaceId: 's-guild', roomId: 'r-2')),
        to(const RoomTarget(spaceId: 's-guild', roomId: 'r-3')),
      ], 'look');
      await pumpEventQueue();
      expect(f.sending.value, isTrue);
      f.cancel();
      hold.complete();
      await sending;
      expect(f.sending.value, isFalse);
      // Those under way had their forward; none sent its note, and the fourth never started.
      expect(repository.forwards, hasLength(2));
      expect([for (final s in repository.sent) s.content], isEmpty);
      expect(
        [for (final d in f.deliveries) d.error],
        [
          'Not sent',
          'Forwarded, but without your message. Not sent',
          'Forwarded, but without your message. Not sent',
          'Not sent',
        ],
      );
      // It ends: the conversation's message is dropped from this device, or it had gone.
      repository.wentAfterAll.add(f.deliveries.first.nonce);
      expect(await f.letGo(), 1);
      expect(repository.discarded, [f.deliveries.first.nonce, f.deliveries.first.nonce]);
    });

    test('a message the API had when Cancel came counts as sent', () async {
      final hold = repository.holdSends = Completer();
      repository.refuses['c-maya'] = Exception('cancelled');
      final f = forwarding(original());
      final sending = f.send([to(_dm)], '');
      await pumpEventQueue();
      repository.wentAfterAll.add(f.deliveries.single.nonce);
      f.cancel();
      hold.complete();
      await sending;
      expect(f.done, isTrue);
    });
  });

  group('in the app', () {
    late SemanticsHandle semantics;

    Future<_Fake> pumpApp(WidgetTester tester, void Function(_Fake r)? setUp) async {
      semantics = tester.ensureSemantics();
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final repository = _Fake();
      await tester.pumpWidget(DuvetApp(repository: repository));
      await tester.pumpAndSettle();
      repository.spaces.value = [
        const Space(
          id: 's-guild',
          name: 'Design Guild',
          onlineCount: 1,
          ownerId: FakeRepository.maya,
          sections: [
            RoomSection(
              name: null,
              rooms: [
                Room(id: 'r-general', spaceId: 's-guild', name: 'general', kind: RoomKind.text, position: 0),
                Room(id: 'r-news', spaceId: 's-guild', name: 'news', kind: RoomKind.text, position: 1),
              ],
            ),
          ],
        ),
      ];
      setUp?.call(repository);
      return repository;
    }

    Future<_Fake> openMaya(WidgetTester tester, {void Function(_Fake r)? setUp}) async {
      final repository = await pumpApp(tester, setUp);
      await tester.tap(find.text('Maya'));
      await tester.pumpAndSettle();
      return repository;
    }

    Future<_Fake> openGeneral(WidgetTester tester, {void Function(_Fake r)? setUp}) async {
      final repository = await pumpApp(tester, setUp);
      await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('Spaces')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Design Guild'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('# general'));
      await tester.pumpAndSettle();
      return repository;
    }

    Future<void> openMenu(WidgetTester tester, String text) async {
      await tester.longPress(find.text(text));
      await tester.pumpAndSettle();
    }

    Future<void> openSheet(WidgetTester tester, String text) async {
      await openMenu(tester, text);
      await tester.tap(find.text('Forward'));
      await tester.pumpAndSettle();
    }

    Finder row(String label) => find.bySemanticsLabel(label).hitTestable();
    Finder search() => find.descendant(of: find.byType(SearchField), matching: find.byType(EditableText)).last;
    Finder note() => find.bySemanticsLabel(RegExp('Your message')).last;

    Future<void> tapForward(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(DuvetButton, 'Forward'));
      await tester.pumpAndSettle();
    }

    testWidgets('a message\'s menu forwards it, from the sheet, to several chats at once', (tester) async {
      final repository = await openGeneral(tester);
      await openSheet(tester, 'Pushed the new type ramp');
      expect(find.text('Forward message'), findsOneWidget);
      // Nothing picked, nothing to send.
      await tapForward(tester);
      expect(repository.forwards, isEmpty);

      expect(tester.getSemantics(row('# news, Design Guild')), isSemantics(hasCheckedState: true, isChecked: false));
      await tester.tap(row('# news, Design Guild'));
      await tester.tap(row('Maya').last);
      await tester.pumpAndSettle();
      expect(tester.getSemantics(row('# news, Design Guild')), isSemantics(hasCheckedState: true, isChecked: true));
      await tester.enterText(note(), 'have a look');
      await tapForward(tester);

      expect(repository.forwards.single.target, _news);
      expect(
        {for (final s in repository.sent) (s.target, s.content)},
        {(_news, 'have a look'), (_dm, 'Pushed the new type ramp'), (_dm, 'have a look')},
      );
      // The sheet closes, and it says it went.
      expect(find.text('Forward message'), findsNothing);
      expect(find.text('Message forwarded'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      semantics.dispose();
    });

    testWidgets('a search finds a chat by its name, and says when there\'s none', (tester) async {
      await openGeneral(tester);
      await openSheet(tester, 'Pushed the new type ramp');
      await tester.enterText(search(), 'crew');
      await tester.pumpAndSettle();
      expect(row('Design crew'), findsOneWidget);
      expect(row('# news, Design Guild'), findsNothing);
      await tester.enterText(search(), 'zzz');
      await tester.pumpAndSettle();
      expect(find.textContaining('zzz'), findsNWidgets(2));
      semantics.dispose();
    });

    testWidgets('a conversation\'s message offers conversations alone, and says why', (tester) async {
      await openMaya(tester);
      await openSheet(tester, 'Hey! Did you see the new tab bar?');
      expect(find.textContaining('end-to-end encrypted, so its messages can only'), findsOneWidget);
      expect(row('Leo'), findsOneWidget);
      expect(row('# news, Design Guild'), findsNothing);
      semantics.dispose();
    });

    testWidgets('one that fails says why, and Try again sends it there alone', (tester) async {
      final repository = await openGeneral(
        tester,
        setUp: (r) => r.refusesForwards['r-news'] = 'You’re sending too fast',
      );
      await openSheet(tester, 'Pushed the new type ramp');
      await tester.tap(row('# news, Design Guild'));
      await tester.tap(row('Leo').last);
      await tester.pumpAndSettle();
      await tapForward(tester);
      expect(find.text('You’re sending too fast'), findsOneWidget);
      expect(find.bySemanticsLabel('# news, Design Guild, You’re sending too fast'), findsOneWidget);
      expect(find.bySemanticsLabel('Leo, Sent'), findsOneWidget);
      expect(find.text('Not everything was sent. Try again to send only what’s missing.'), findsOneWidget);

      repository.refusesForwards.clear();
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect([for (final f in repository.forwards) f.target], [_news, _news]);
      expect(repository.sent, hasLength(1));
      expect(find.text('Forward message'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      semantics.dispose();
    });

    testWidgets('while it goes out the sheet stays, back and a tap outside included; Cancel stops it', (tester) async {
      final repository = await openGeneral(tester);
      final hold = repository.holdSends = Completer();
      await openSheet(tester, 'Pushed the new type ramp');
      await tester.tap(row('# news, Design Guild'));
      await tester.pump();
      await tester.enterText(note(), 'look');
      await tester.tap(find.widgetWithText(DuvetButton, 'Forward'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.bySemanticsLabel('# news, Design Guild, Forwarding…'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tapAt(const Offset(195, 20));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Forward message'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text('Forwarded, but without your message. Not sent'), findsOneWidget);
      expect(repository.sent, isEmpty);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Forward message'), findsNothing);
      semantics.dispose();
    });

    testWidgets('a verified contact\'s changed key asks over the sheet before anything goes there', (tester) async {
      final repository = await openGeneral(
        tester,
        setUp: (r) => r.keyChanges['c-maya'] = {FakeRepository.maya: const KeyChange(verified: true, change: 'c1')},
      );
      await openSheet(tester, 'Pushed the new type ramp');
      await tester.tap(row('Maya').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(DuvetButton, 'Forward'));
      // Its row turns meanwhile: nothing settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(repository.sent, isEmpty);
      await tester.tap(find.text('Send anyway').last);
      await tester.pumpAndSettle();
      expect(repository.sent.single.content, 'Pushed the new type ramp');
      await tester.pump(const Duration(seconds: 10));
      semantics.dispose();
    });

    testWidgets('a notice offers no Forward, nor does a message that didn\'t go', (tester) async {
      final repository = await openMaya(tester, setUp: (r) => r.failSends = true);
      await tester.enterText(find.byType(EditableText).last, 'offline');
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Send').hitTestable().last);
      await tester.pumpAndSettle();
      expect(repository.sent.single.content, 'offline');
      await openMenu(tester, 'offline');
      expect(find.text('Forward'), findsNothing);
      semantics.dispose();
    });

    ChatMessage forward({String? author = FakeRepository.leo, String room = 'r-news'}) => ChatMessage(
      id: 'm9',
      authorId: FakeRepository.me.id,
      authorName: 'Gaby',
      content: 'The old one',
      createdAt: DateTime(2026, 10, 23, 10),
      forwardedFrom: ForwardOrigin(messageId: 'm8', roomId: room, spaceId: 's-guild', authorId: author),
    );

    testWidgets('a forward says whose message it was, opens it, and can\'t be edited', (tester) async {
      await openGeneral(
        tester,
        setUp: (r) {
          r.nicknames['s-guild'] = {FakeRepository.leo: 'Leonardo'};
          r.history['r-news'] = [
            FakeRepository.message('m8', author: FakeRepository.leo, name: 'Leo', text: 'The old one, there'),
          ];
          r.history['r-general']!.add(forward());
        },
      );
      expect(find.textContaining('Forwarded from Leonardo', findRichText: true), findsOneWidget);
      // The user's own, but the API refuses to edit a forward.
      await openMenu(tester, 'The old one');
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Delete'), findsOneWidget);
      expect(find.text('Forward'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(customActions(tester), contains('Jump to message'));
      await tester.tap(find.textContaining('Forwarded from', findRichText: true));
      await tester.pumpAndSettle();
      expect(find.text('The old one, there'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      semantics.dispose();
    });

    testWidgets('without a name or a way there for someone unknown and a room the user can\'t view', (tester) async {
      await openGeneral(
        tester,
        setUp: (r) => r.history['r-general']!.add(forward(author: 'a-webhook', room: 'r-hidden')),
      );
      expect(find.text('Forwarded', findRichText: true), findsOneWidget);
      expect(customActions(tester), isNot(contains('Jump to message')));
      semantics.dispose();
    });
  });
}

/// A room's files, by their links: any other link is refused.
class _Downloads extends MediaActions {
  final bytes = <String, List<int>>{};
  final asked = <String>[];

  /// While it isn't completed, none comes.
  Completer<void>? holds;

  @override
  Future<List<int>> download(String url) async {
    asked.add(url);
    await holds?.future;
    return bytes[url] ?? (throw const HttpException('403'));
  }
}

/// A conversation's files, each opening to its own bytes.
class _Opener implements FileOpener {
  _Opener(this.plain);
  final Map<String, Uint8List> plain;

  @override
  Future<Uint8List> download(String id, String url, int most, void Function(int received)? progress) async =>
      Uint8List(most);

  @override
  Future<Uint8List> open(String key, String id, Uint8List sealed, void Function(int done)? progress) async =>
      plain[id]!;

  @override
  void failed() {}
}
