import 'dart:async';
import 'dart:io';

import 'package:duvet_client/duvet.dart' as duvet;
import 'package:flutter/foundation.dart';

import 'data/caf.dart' show audioLength;
import 'data/models.dart';
import 'data/repository.dart';
import 'e2e/conventions.dart' show canonicalBytes, cleanName, waveformSamples;
import 'e2e/decrypted_files.dart';
import 'e2e/host.dart' show CoreError;
import 'e2e/uuid.dart';
import 'encryption/safety_number.dart' show heldFor;
import 'l10n/l10n.dart';
import 'widgets/media.dart' show fallbackBars;
import 'widgets/media_actions.dart';

// Forwarding a message (#287), as the desktop does: what can be forwarded and where, and one message's way to several
// chats, each on its own. To a room, the API makes the copy (ChatRepository.forward). A conversation is end-to-end
// encrypted, so the API can copy nothing into it: this device sends a message of its own there, with the text, the
// sticker or the files, encrypted as any other of the user's.

/// Whether a copy of the message can go to a conversation: its text, its sticker and its files can. An embed alone
/// can't, as an encrypted message has none.
bool copiesToConversations(ChatMessage m) => m.content.trim().isNotEmpty || m.isSticker || m.attachments.isNotEmpty;

/// Whether a message can be forwarded, as the API has it: not a notice, nor one of components v2, nor one with nothing
/// to copy. Nor what isn't the chat's yet, or isn't whole here: a bot's answer to this user alone or still coming, one
/// being sent, and a conversation's this device doesn't hold.
bool canForward(ChatMessage m) =>
    !m.isNotice &&
    !m.isEphemeral &&
    !m.isLoading &&
    !m.isComponentsV2 &&
    !m.pending &&
    !m.waiting &&
    !m.loading &&
    (copiesToConversations(m) || m.embeds.isNotEmpty);

/// Where a message can't be forwarded.
enum RefusedPlaces { rooms, conversations }

/// Where [m], of [from], can't be forwarded: a conversation's to any room, where what its members alone can read would
/// be in the clear, and one of embeds alone to a conversation. Null when both take it.
RefusedPlaces? refusedPlaces(ChatMessage m, ChatTarget from) => switch (from) {
  ConversationTarget() => RefusedPlaces.rooms,
  RoomTarget() => copiesToConversations(m) ? null : RefusedPlaces.conversations,
};

/// A chat a message can be forwarded to: a room, with its Space, or a direct message or a group.
class ForwardTarget {
  final ChatTarget target;
  final String name;
  final Space? space;
  final ConversationSummary? conversation;
  const ForwardTarget({required this.target, required this.name, this.space, this.conversation});
}

/// The chats [m] can be forwarded to, the one with the newest message first: the user's direct messages and groups, and
/// the text rooms they can send in.
List<ForwardTarget> forwardTargets(ChatRepository repository, ChatMessage m, ChatTarget from) {
  final refused = refusedPlaces(m, from);
  final targets = [
    if (refused != RefusedPlaces.conversations)
      for (final c in repository.conversations.value) ForwardTarget(target: c.target, name: c.title, conversation: c),
    if (refused != RefusedPlaces.rooms)
      for (final space in repository.spaces.value)
        for (final room in space.rooms)
          if (room.kind == RoomKind.text &&
              repository.canInRoom(space.id, room.id, Perm.viewChannels) &&
              repository.canInRoom(space.id, room.id, Perm.sendMessages))
            ForwardTarget(target: room.target, name: room.name, space: space),
  ];
  // Each chat's newest message known: seen this session, the recent chats', a conversation's last change.
  final recents = {for (final chat in repository.recents.value) chat.target.id: chat.at};
  final newest = <ForwardTarget, DateTime>{};
  for (final t in targets) {
    final known = [repository.latest.value[t.target.id]?.createdAt, recents[t.target.id], t.conversation?.updatedAt];
    for (final at in known) {
      if (at != null && !(newest[t]?.isAfter(at) ?? false)) newest[t] = at;
    }
  }
  // One with none known keeps its place, after the others.
  return [
    ...targets.where(newest.containsKey).toList()..sort((a, b) => newest[b]!.compareTo(newest[a]!)),
    ...targets.where((t) => !newest.containsKey(t)),
  ];
}

/// The most chats the picker lists at once: past them, a search finds the rest.
const targetsShown = 50;

/// The chats the picker lists: the latest ones, or those [query] is in the name of, the ones it starts first.
List<ForwardTarget> searchTargets(List<ForwardTarget> targets, String query) {
  final q = query.trim().toLowerCase();
  bool starts(ForwardTarget t) => t.name.toLowerCase().startsWith(q);
  if (q.isEmpty) return targets.take(targetsShown).toList();
  return [
    ...targets.where(starts),
    ...targets.where((t) => !starts(t) && t.name.toLowerCase().contains(q)),
  ].take(targetsShown).toList();
}

enum DeliveryStatus { waiting, sending, sent, failed }

/// A message's way to one chat, and the user's note after it.
class Delivery {
  Delivery(this.to);
  final ForwardTarget to;

  /// The nonces its two messages are sent with, kept for a retry, which then posts neither twice.
  final nonce = uuidv4();
  final noteNonce = uuidv4();

  /// Whether the message went: a retry then sends the note alone.
  bool forwarded = false;
  DeliveryStatus status = DeliveryStatus.waiting;

  /// Why it failed, in the app's words.
  String? error;
}

/// What goes to a conversation: a message's text, its sticker or its files, or the voice note it is.
typedef _Copy = ({
  String text,
  Sticker? sticker,
  List<OutgoingFile> files,
  ({Uint8List audio, String format, Uint8List waveform, Duration length})? voice,
});

/// What stopped a forward before anything was sent, said in the app's words.
class _NotForwarded implements Exception {
  const _NotForwarded(this.message);
  final String message;
}

/// How many chats a message goes to at once.
const _atOnce = 3;

/// One message on its way to the chats picked for it, with the user's note.
class Forwarding extends ChangeNotifier {
  Forwarding(this._repository, {required this.message, required this.from, required this.mayGo});

  final ChatRepository _repository;
  final ChatMessage message;
  final ChatTarget from;

  /// Asks the person before anything goes to a conversation whose verified contact's key changed: whether it may.
  final Future<bool> Function(String conversationId) mayGo;

  /// The chats it was sent to, as they are now; none until [send].
  List<Delivery> deliveries = const [];
  var _note = '';

  /// Whether it's going out now.
  ValueListenable<bool> get sending => _sending;
  final _sending = ValueNotifier(false);

  /// The user's Cancel of the sends going on.
  var _cancel = Completer<void>();
  bool get cancelled => _cancel.isCompleted;

  /// Whether every chat has it.
  bool get done => deliveries.isNotEmpty && deliveries.every((d) => d.status == DeliveryStatus.sent);

  /// Sends it to each chat of [targets], with the [note] after it.
  Future<void> send(Iterable<ForwardTarget> targets, String note) {
    deliveries = [for (final t in targets) Delivery(t)];
    _note = note.trim();
    return retry();
  }

  /// Sends it to each chat it hasn't gone to yet, three at a time, from where each one stopped: the message, then the
  /// note once it went. One that fails says why and holds up none of the others, and what [cancel] finds not gone
  /// fails too.
  Future<void> retry() => _sending.value ? _run : _run = _deliverAll();

  /// The sends going on, or the last ones.
  Future<void> _run = Future.value();

  Future<void> _deliverAll() async {
    _cancel = Completer();
    _sending.value = true;
    final left = [...deliveries.where((d) => d.status != DeliveryStatus.sent)];
    for (final d in left) {
      _now(d, DeliveryStatus.waiting);
    }
    Future<void> work() async {
      while (left.isNotEmpty) {
        await _deliver(left.removeAt(0));
      }
    }

    await Future.wait([for (var i = 0; i < _atOnce; i++) work()]);
    _sending.value = false;
    notifyListeners();
  }

  void cancel() {
    if (!cancelled) _cancel.complete();
    notifyListeners();
  }

  void _now(Delivery d, DeliveryStatus status, [String? error]) {
    d
      ..status = status
      ..error = error;
    notifyListeners();
  }

  Future<void> _deliver(Delivery d) async {
    _now(d, DeliveryStatus.sending);
    try {
      if (!d.forwarded) {
        _goOn();
        await _forward(d);
        d.forwarded = true;
      }
      if (_note.isNotEmpty) {
        _goOn();
        await _sendNote(d);
      }
      _now(d, DeliveryStatus.sent);
    } catch (error) {
      debugPrint("forward: a message wasn't forwarded: ${error.runtimeType}");
      final why = _why(error);
      _now(d, DeliveryStatus.failed, d.forwarded ? deviceL10n.chatForwardNoteFailed(why) : why);
    }
  }

  void _goOn() {
    if (cancelled) throw _NotForwarded(deviceL10n.chatNotSentShort);
  }

  String _why(Object error) => switch (error) {
    _ when cancelled => deviceL10n.chatNotSentShort,
    _NotForwarded(:final message) || ActionFailed(:final message) => message,
    UploadTooLarge() => deviceL10n.chatTooLargeToSend,
    CoreError(code: 'key_changed', :final users) => heldFor([
      for (final user in users ?? const <String>[]) _repository.nameOf(user) ?? deviceL10n.commonSomeone,
    ]),
    _ => deviceL10n.chatNotSent,
  };

  Future<void> _forward(Delivery d) async {
    switch ((d.to.target, from)) {
      case (final RoomTarget to, final RoomTarget from):
        await _repository.forward(to, from: from, messageId: message.id, nonce: d.nonce);
      case (final ConversationTarget to, _):
        final copy = await _orCancel(_readCopy());
        // This device keeps the text of one that failed, which its retry sends again: one edited since is let go of
        // first and made anew, unless it had gone as it was.
        if (_kept[d.nonce] case final kept? when kept != copy.text) {
          if (await _orCancel(_repository.discard(to, d.nonce))) return;
        }
        _kept[d.nonce] = copy.text;
        await _encrypted(
          to,
          d.nonce,
          () => switch (copy.voice) {
            final voice? => _repository.sendVoiceNote(
              to,
              voice.audio,
              nonce: d.nonce,
              format: voice.format,
              waveform: voice.waveform,
              length: voice.length,
            ),
            null => _repository.send(
              to,
              copy.text,
              nonce: d.nonce,
              files: copy.files,
              sticker: copy.sticker,
              mentionsNobody: true,
              cancel: _cancel.future,
            ),
          },
        );
      case (RoomTarget(), ConversationTarget()):
        // The picker offers none (refusedPlaces): an encrypted chat's words never go to a room.
        throw _NotForwarded(deviceL10n.chatForwardEncryptedOnly);
    }
  }

  Future<void> _sendNote(Delivery d) async {
    Future<void> send() => _repository.send(d.to.target, _note, nonce: d.noteNonce);
    return switch (d.to.target) {
      RoomTarget() => send(),
      final ConversationTarget to => _encrypted(to, d.noteNonce, send),
    };
  }

  // The question about a verified contact's changed key, one conversation at a time.
  Future<void> _asking = Future.value();

  Future<void> _encrypted(ConversationTarget to, String nonce, Future<void> Function() send) async {
    final asked = _asking.then((_) async => !cancelled && await mayGo(to.conversationId));
    _asking = asked.then((_) {}, onError: (_) {});
    if (!await asked) throw _NotForwarded(deviceL10n.chatNotSentShort);
    try {
      await send();
    } catch (_) {
      // A Cancel that came once the API had it all: it went.
      if (cancelled && await _repository.discard(to, nonce)) return;
      rethrow;
    }
  }

  /// [work]'s answer, or the user's Cancel once it comes, whichever is first.
  Future<T> _orCancel<T>(Future<T> work) =>
      Future.any([work, _cancel.future.then((_) => throw _NotForwarded(deviceL10n.chatNotSentShort))]);

  /// The text each send to a conversation was asked with, by its nonce.
  final _kept = <String, String>{};

  /// The message as it is now, not as the sheet opened on it: the API's copy to a room is made of that too. One edited
  /// meanwhile goes as edited, by a retry too, and one deleted, or whose chat the user lost, doesn't go.
  Future<ChatMessage> _asItIsNow() async {
    final ChatMessage now;
    try {
      now = await _repository.fetchMessage(from, message.id);
    } on duvet.DuvetApiException catch (error) {
      if (error.statusCode != 403 && error.statusCode != 404) rethrow;
      throw _NotForwarded(deviceL10n.chatMessageGone);
    }
    if (now.waiting || now.loading) throw _NotForwarded(deviceL10n.chatMessageGone);
    if (!copiesToConversations(now)) throw _NotForwarded(deviceL10n.chatForwardEmbedOnly);
    return now;
  }

  Future<_Copy> _readCopy() async {
    final now = await _asItIsNow();
    final files = [for (final a in now.attachments) (of: a, file: await _fileOf(a))];
    if (now.isVoice && files.length == 1) {
      final (:of, :file) = files.single;
      final audio = await file.readAsBytes();
      // One whose length can't be told goes as the file it is: a voice note's convention wants it.
      if (switch (of.sealed?.durationMs) {
            final ms? => Duration(milliseconds: ms),
            null => audioLength(audio),
          }
          case final length?) {
        final format = of.filename.contains('.') ? of.filename.split('.').last : 'ogg';
        return (
          text: '',
          sticker: null,
          files: const <OutgoingFile>[],
          voice: (audio: audio, format: format, waveform: _waveformOf(of), length: length),
        );
      }
    }
    // A conversation's message has its sticker alone or not at all: beside a text or files it would go in the clear,
    // and nobody would be shown it.
    final alone = now.content.trim().isEmpty && files.isEmpty;
    return (
      text: now.content,
      sticker: alone ? _stickerOf(now) : null,
      files: [
        for (final (:of, :file) in files)
          OutgoingFile(
            path: file.path,
            name: of.filename,
            contentType: of.contentType,
            width: of.width,
            height: of.height,
            sizeBytes: of.sizeBytes,
          ),
      ],
      voice: null,
    );
  }

  /// The sticker a message is, as another sends it: one string alone, a default sticker's ID or a Space's sticker's
  /// attachment ID ([Sticker.sendId]).
  static Sticker? _stickerOf(ChatMessage m) => switch (m.defaultStickerId ?? m.stickerAttachmentId) {
    final id? => Sticker(id: '', name: '', attachmentId: id, url: m.stickerUrl ?? '', spaceId: ''),
    null => null,
  };

  /// A voice note's 64 peaks: its own in a conversation's, and in a room's, which has none, the bars it's drawn with
  /// here.
  static Uint8List _waveformOf(MessageAttachment note) {
    if (note.sealed?.waveform case final own?) {
      if (canonicalBytes(own) case final peaks? when peaks.length == waveformSamples) return peaks;
    }
    return Uint8List.fromList([for (final bar in fallbackBars(note.id, waveformSamples)) (bar * 255).round()]);
  }

  /// One of the message's files, whole: read once for every conversation, and again by the retry of a read that failed.
  Future<File> _fileOf(MessageAttachment a) => _reads[a.id] ??= _readFile(a).catchError((Object error) {
    _reads.remove(a.id);
    throw error;
  });
  final _reads = <String, Future<File>>{};

  /// The files read, copies of this phone's own: they go as it ends, and one that lands later goes as it does.
  final _files = <File>[];
  var _ended = false;

  /// A file in a copy of its own: a room's downloaded, a conversation's as this device decrypted it.
  Future<File> _readFile(MessageAttachment a) async {
    try {
      final name = cleanName(a.filename);
      final File file;
      if (a.sealed case final sealed?) {
        final state = await DecryptedFiles.instance.open(sealed, a.url, message.id);
        if (state is! FileReady) throw StateError('$state');
        file = await DecryptedFiles.instance.aside(_aside, name, from: state.path);
      } else {
        final bytes = await _download(a);
        if (a.sizeBytes > 0 && bytes.length != a.sizeBytes) throw StateError('${bytes.length} of ${a.sizeBytes} bytes');
        file = await DecryptedFiles.instance.aside(_aside, name, bytes: bytes);
      }
      _files.add(file);
      if (_ended) await _dropFiles();
      return file;
    } catch (error) {
      debugPrint("forward: a file wasn't read: ${error.runtimeType}");
      throw _NotForwarded(deviceL10n.chatForwardFileFailed(a.displayName));
    }
  }

  static const _aside = 'forward';

  /// A room's file, by a link that still works: the one it has, renewed when it's due, or a new one once it's refused.
  Future<List<int>> _download(MessageAttachment a) async {
    final link = await _repository.attachmentLink(a);
    try {
      return await MediaActions.instance.download(link);
    } catch (_) {
      final renewed = await _repository.attachmentLink(a.withUrl(link), refused: true);
      if (renewed == link) rethrow;
      return MediaActions.instance.download(renewed);
    }
  }

  /// It ends: what didn't reach a conversation is let go of, which this device would send with the next message there
  /// otherwise, and so are the copies of its files. How many went after all, their answers lost.
  Future<int> letGo() async {
    // Its sheet gone with the app's screen, at a sign-out: what goes on is cancelled first.
    if (_sending.value) cancel();
    await _run;
    var went = 0;
    for (final d in deliveries) {
      if (d.status == DeliveryStatus.sent || d.to.target is! ConversationTarget) continue;
      try {
        if (await _repository.discard(d.to.target, d.forwarded ? d.noteNonce : d.nonce)) went++;
      } catch (error) {
        debugPrint("forward: one that didn't go wasn't dropped from this device: ${error.runtimeType}");
      }
    }
    _ended = true;
    await _dropFiles();
    return went;
  }

  Future<void> _dropFiles() async {
    while (_files.isNotEmpty) {
      try {
        await _files.removeLast().parent.delete(recursive: true);
      } on FileSystemException catch (error) {
        debugPrint("forward: a file's copy couldn't go: ${error.osError?.message ?? error.message}");
      }
    }
  }

  @override
  void dispose() {
    _sending.dispose();
    super.dispose();
  }
}
