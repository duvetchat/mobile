/// The encryption engine (PLAN-E2E-CLIENTES.md, «El motor»): it carries what the core makes to the API and what the
/// API hands out to the core, never opening or making anything itself. A class with its parts given to it, so the app
/// runs one (lib/data/duvet_repository.dart) and a test as many as it needs, each with its own core, session and
/// gateway connection. The desktop's engine is its twin in TypeScript, and the two share their tests' names.
///
/// Its work goes one flow at a time, in the order it came: the start («Arranque», steps 1 to 7), the person's taps,
/// and what the gateway's events ask for. bootstrap.dart, identity.dart, key_packages.dart and inbox.dart hold the
/// steps, sync.dart each conversation's queue and group; this class keeps the state the app shows, and what's due
/// later.
library;

import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart' as time;
import 'package:duvet_client/duvet.dart' as duvet;
import 'package:flutter/foundation.dart';

import 'approval.dart';
import 'backup.dart';
import 'bootstrap.dart';
import 'cbor.dart' show listDevices;
import 'contacts.dart';
import 'content.dart';
import 'content.dart' as content show heldBefore, sentUnder;
import 'devices.dart';
import 'devices.dart' as devices show devicesAlong, knownDevice, noteDevices, removeDevice, unsentRemovals;
import 'host.dart';
import 'identity.dart';
import 'inbox.dart';
import 'failures.dart';
import 'files.dart' as files show fileNames;
import 'history.dart';
import 'key_packages.dart';
import 'legacy.dart' show LegacyRecord;
import 'members.dart';
import 'recover.dart';
import 'search.dart';
import 'send.dart';
import 'start_over.dart';
import 'store.dart';
import 'sync.dart';

export 'approval.dart'
    show ApprovalEnd, ApprovalPhase, DeviceApproval, DeviceSetup, ScannedDevice, SetupWay, attemptLife;
export 'backup.dart' show BackupPause, BackupShown, BackupStage;
export 'contacts.dart' show ContactsShown, KeyChange, SafetyNumber, ShownChange, changedIn, waitingForYes;
export 'content.dart' show Authored, MessageStatus, ShownMessage;
export 'devices.dart' show DeviceNotice, DeviceNoticeKind, DevicesAlong, KnownDevice, inactiveDevice, onlyDevice;
export 'files.dart' show FilesGone;
export 'history.dart' show HistoryOffer, NoDeviceToShareWith, ShareLimit, SharedHistory, quietBeforeImport, shareRanges;
export 'members.dart' show maxGroupMembers;
export 'send.dart' show Outgoing, Pending, TooManyWaiting;
export 'sync.dart' show ConversationNotice, ConversationState, Restart, ShownConversation, drawnMember, drawnOf;

/// What the engine waits with: the system's timers in the app, a test's clock in its tests.
abstract interface class EngineClock {
  /// Runs [run] once [wait] has passed; what it gives calls it off.
  void Function() later(Duration wait, void Function() run);

  /// The time now: an approval's question ends when its attempt does, by the time the API gave its request (Task 27).
  DateTime now();
}

class SystemClock implements EngineClock {
  const SystemClock();

  @override
  void Function() later(Duration wait, void Function() run) => Timer(wait, run).cancel;

  @override
  DateTime now() => time.clock.now();
}

/// Where the engine is (PLAN-E2E-CLIENTES.md, «El motor», its states), which the app shows.
enum EngineStage { starting, firstDevice, newDevice, ready, removed, locked, unsupported, failed, update }

/// The engine's [stage], and what goes with it. A first device waits for the person's tap to make its identity, then
/// shows its [recoveryKey] until it's saved; [finishing] when an identity it made before the app closed still waits
/// for its upload. A ready device [rotating] its keys (Task 25) shows the new [recoveryKey] until it's saved, and none
/// once the rotation waits for the person to finish it (Later, or the app closed before its upload), or [stuck] once
/// it can't go up as it is, another device having changed the user's devices or keys meanwhile (review 24's I1): it
/// goes on without the devices [gone] names, which another device took off, on the person's yes (duvetchat/e2e#49);
/// for good when another device's change of keys kept a device this one took off ([relisted]). A ready device whose
/// last change of keys left devices out with gone offers another one ([keysAgain]): one such device may still hold
/// the keys. A [lostKey] is a database no key opens any more. [minimum] is the lowest version with encryption of a
/// client the API told to update, null where its platform has none. A new device shows its [setup] (Tasks 26 and
/// 27): its approval's attempt, or, its core holding the identity, starting over's (its [recoveryKey] until it's
/// saved, [finishing] once its upload waits for Finish) or its first list still to go up; [listChanged] once it
/// started again as a new one, the user's devices or keys changed while it was being set up (another list, or another
/// identity, went up first), until it's set up. A ready device shows a new device's [approval] it takes part in.
@immutable
class EngineState {
  const EngineState(
    this.stage, {
    this.recoveryKey,
    this.finishing = false,
    this.lostKey = false,
    this.minimum,
    this.rotating = false,
    this.stuck = false,
    this.gone = const [],
    this.relisted = false,
    this.keysAgain = false,
    this.setup,
    this.listChanged = false,
    this.approval,
  });

  const EngineState.rotation({this.recoveryKey, this.stuck = false, this.gone = const [], this.relisted = false})
    : stage = EngineStage.ready,
      finishing = false,
      lostKey = false,
      minimum = null,
      rotating = true,
      keysAgain = false,
      setup = null,
      listChanged = false,
      approval = null;

  const EngineState.firstDevice({this.recoveryKey, this.finishing = false})
    : stage = EngineStage.firstDevice,
      lostKey = false,
      minimum = null,
      rotating = false,
      stuck = false,
      gone = const [],
      relisted = false,
      keysAgain = false,
      setup = null,
      listChanged = false,
      approval = null;

  const EngineState.failed({this.lostKey = false})
    : stage = EngineStage.failed,
      recoveryKey = null,
      finishing = false,
      minimum = null,
      rotating = false,
      stuck = false,
      gone = const [],
      relisted = false,
      keysAgain = false,
      setup = null,
      listChanged = false,
      approval = null;

  const EngineState.update(this.minimum)
    : stage = EngineStage.update,
      recoveryKey = null,
      finishing = false,
      lostKey = false,
      rotating = false,
      stuck = false,
      gone = const [],
      relisted = false,
      keysAgain = false,
      setup = null,
      listChanged = false,
      approval = null;

  /// A new device as it's being set up, with what it shows ([setup]), or starting over's recovery key ([recoveryKey],
  /// [finishing]).
  const EngineState.settingUp(DeviceSetup this.setup, {this.recoveryKey, this.finishing = false})
    : stage = EngineStage.newDevice,
      lostKey = false,
      minimum = null,
      rotating = false,
      stuck = false,
      gone = const [],
      relisted = false,
      keysAgain = false,
      listChanged = false,
      approval = null;

  static const starting = EngineState(EngineStage.starting);
  static const newDevice = EngineState(EngineStage.newDevice);
  static const ready = EngineState(EngineStage.ready);
  static const removed = EngineState(EngineStage.removed);
  static const locked = EngineState(EngineStage.locked);
  static const unsupported = EngineState(EngineStage.unsupported);

  final EngineStage stage;
  final String? recoveryKey;
  final bool finishing;
  final bool lostKey;
  final String? minimum;
  final bool rotating;
  final bool stuck;
  final List<String> gone;
  final bool relisted;
  final bool keysAgain;
  final DeviceSetup? setup;
  final bool listChanged;
  final DeviceApproval? approval;

  @override
  bool operator ==(Object other) =>
      other is EngineState &&
      other.stage == stage &&
      other.recoveryKey == recoveryKey &&
      other.finishing == finishing &&
      other.lostKey == lostKey &&
      other.minimum == minimum &&
      other.rotating == rotating &&
      other.stuck == stuck &&
      listEquals(other.gone, gone) &&
      other.relisted == relisted &&
      other.keysAgain == keysAgain &&
      other.setup == setup &&
      other.listChanged == listChanged &&
      other.approval == approval;

  @override
  int get hashCode => Object.hash(
    stage,
    recoveryKey,
    finishing,
    lostKey,
    minimum,
    rotating,
    stuck,
    Object.hashAll(gone),
    relisted,
    keysAgain,
    setup,
    listChanged,
    approval,
  );

  // Never the recovery key itself, an attempt's QR nor an approval's code: a state may end up in a log.
  @override
  String toString() =>
      'EngineState(${stage.name}${rotating ? ', rotating' : ''}${stuck ? ', stuck' : ''}'
      '${gone.isEmpty ? '' : ', gone ${gone.join(', ')}'}${relisted ? ', relisted' : ''}'
      '${keysAgain ? ', keys again' : ''}${recoveryKey == null ? '' : ', a key shown'}'
      '${finishing ? ', finishing' : ''}'
      '${lostKey ? ', its key lost' : ''}${stage == EngineStage.update ? ', minimum $minimum' : ''}'
      '${setup == null ? '' : ', $setup'}${listChanged ? ', its devices changed' : ''}'
      '${approval == null ? '' : ', $approval'})';
}

/// What the person does to set up a new device, and to approve one from this device (PLAN-E2E-CLIENTES.md, Tasks 26
/// and 27; decisions 22, 24 and 47): the screens' acts, which the engine runs in its turn, each only in the state it's
/// for. The engine with a screen alone has them (Review Focus 2): no background engine recovers, approves or starts
/// over.
abstract interface class DeviceSetupActions {
  /// A new device set up with the person's recovery key, as they typed it.
  Future<void> recover(String recoveryKey);

  /// The setup's page opened: an approval's attempt begins, shown as its QR.
  Future<void> beginApproval();

  /// «Use a code instead»: an attempt by the code.
  Future<void> useCode();

  /// The code the person typed, from the approving device's screen.
  Future<void> acceptCode(String code);

  /// The setup's page closed: its attempt is over.
  Future<void> endApproval();

  /// Starting over, after its warning.
  Future<void> resetIdentity();

  /// Finish of a setup that waits: its first list, or starting over's key again.
  Future<void> finishSetup();

  /// The approving device's person: yes to «Is this device yours?» (to the [question] they answered, the
  /// approval's), no, and Confirm.
  Future<void> approveDevice(String deviceId, String question);
  Future<void> declineDevice(String deviceId);
  Future<void> confirmApproval(String deviceId);

  /// The device a QR the person scanned names, which they're asked about first; then their yes, true once its transfer
  /// went (false: its send failed, and the transfer waits), and a send again of that transfer, which throws `not_found`
  /// `transfer` once none waits for that device any more.
  Future<ScannedDevice?> scannedDevice(String qr);
  Future<bool> approveScanned(String qr, ScannedDevice device);
  Future<void> sendScanned(String deviceId);
}

const _day = Duration(days: 1);

/// How long the engine goes without work before the encrypted backup's pass («Lo periódico»).
const _quietBeforeBackup = Duration(minutes: 1);

/// A start that failed goes again after 2 s, then twice as long each time, up to a minute apart.
const _retryFirst = Duration(seconds: 2);
const _retryMost = Duration(minutes: 1);

/// The binding's refusals no try changes (a proof that doesn't verify, a body the API refuses), which end the tries
/// with the failed state. A rate limit, a renewal's 401 and an update's 426 pass.
bool _refusedForGood(Object error) =>
    error is duvet.DuvetApiException &&
    error.statusCode >= 400 &&
    error.statusCode < 500 &&
    !const [401, 426, 429].contains(error.statusCode);

class E2EEngine implements DeviceSetupActions {
  E2EEngine({
    required this.host,
    required this.api,
    required this.events,
    required this.store,
    required this.clock,
    required this.user,
    required this.deviceName,
    required this.registered,
    ({String challenge, DateTime at})? loginChallenge,
    double Function()? random,
    required this.shown,
  }) : _challenge = loginChallenge,
       random = random ?? Random().nextDouble {
    // Every observation this device's core answers, whoever asked (a push's engine through the port too), reaches the
    // contacts (review 28's rule 2): the core says `changed` once.
    if (host case final ObservingHost observing) observing.onObserved = _contacts.observed;
  }

  final CoreHost host;

  /// The routes, for the session the engine works for.
  final duvet.E2eApi api;

  /// The gateway's events of that session.
  final Stream<duvet.GatewayEventPayload> events;
  final EngineStore store;
  final EngineClock clock;

  /// The session's user.
  final String user;

  /// This installation's name among the user's devices: the phone's model (bootstrap.dart's phoneName).
  final String deviceName;

  /// The session is bound to this device, which every identify names from now on (Ruling 30).
  final void Function(String deviceId) registered;

  /// A number from 0 to 1, at random: how much of its 5 s a due commit waits.
  final double Function() random;

  /// The conversation as the person sees it (its chat's), [fresh] from a listing made now, or none for one not drawn:
  /// whom a group this device founds without a record of it holds, and whom any group it holds may hold (C1 of step 4's
  /// closing reviews). Never the engine's own listing, which the server can make another than the chat's: nothing goes
  /// to a conversation not drawn, and while what's drawn can't be read yet it throws, and nothing goes (N-C1 of the
  /// re-review).
  final Future<ShownConversation?> Function(String conversationId, {required bool fresh}) shown;

  /// How long a login's challenge is taken for: the API's 10 minutes (its challengeLife), less one for the way there.
  static const challengeLife = Duration(minutes: 9);

  // The login's device_challenge and when it came, used for the first binding alone: a refused or cut one spends it,
  // so the next binding asks for one (bootstrap.dart).
  ({String challenge, DateTime at})? _challenge;

  /// The login's challenge, once and while it's fresh: null after, once it's too old for the API, and without one.
  String? takeChallenge() {
    final login = _challenge;
    _challenge = null;
    if (login == null || time.clock.now().difference(login.at) >= challengeLife) return null;
    return login.challenge;
  }

  final _state = ValueNotifier(EngineState.starting);

  /// What the app shows, as it changes.
  ValueListenable<EngineState> get state => _state;

  // The flow under way: each one waits for the one before.
  Future<void> _turn = Future.value();
  var _stopped = false;
  StreamSubscription<duvet.GatewayEventPayload>? _heard;

  // A start that failed and goes again (calls it off), and the uploads every day.
  void Function()? _retry;
  var _retries = 0;
  void Function()? _daily;

  /// The device this session is bound to, once it is.
  String? _device;

  /// This installation's device, as its database names it, whether or not the session is bound to it yet (the
  /// desktop's #self): its DEVICE_ADD is never told (review 25's M3).
  String? _self;

  /// What create_identity answered, until it's uploaded: kept nowhere else, as the core gives it again.
  IdentityMade? _made;

  /// What rotate_keys answered while its key shows, until it's uploaded or put off (Task 25).
  Rotation? _rotation;

  /// Another device's change of keys kept a device this one's waiting change takes off, and the core refused its
  /// transfer (`removed_device_listed`, duvetchat/e2e#49): this change can never finish. Said while it waits, from the
  /// record after a restart too, as that transfer isn't read again.
  var _relisted = false;

  /// This new device started again as a new one: the user's devices or keys changed while it was being set up (Task
  /// 27's review, M3). Its setup says so until it's set up.
  var _listChanged = false;

  /// The last change of keys of this device's left devices out with gone, one of which may still hold its keys if the
  /// API worked with its holder: another change is offered (e2e#49), from the record, until a new one starts.
  var _keysAgain = false;

  /// How many rounds each inbox message's call was cut (inbox.dart).
  final _tries = <String, int>{};

  /// What failed to open, waiting for its report.
  late final _failures = Failures(api, clock);

  /// The conversations' queues and groups.
  late final Conversations _groups = Conversations(
    this,
    (work) => _soon(() => _whenReady(work)),
    _failures,
    _conversationChanged,
    _messageChanged,
    _messagesGone,
    (conversationId) => _sends.forgot(conversationId),
  );

  /// The person's shares of a conversation's history, and the packages this device receives (history.dart).
  late final _histories = Histories(
    this,
    _act,
    (work) => _soon(() => _whenReady(work)),
    (conversationId) => _groups.sync(conversationId),
    (conversationId) => _groups.left(conversationId),
    _historyImported,
    (conversationId, shareId) => _changeRefused(conversationId, shareId, 'share'),
  );

  /// The messages this device sends, edits and deletes.
  late final _sends = Sends(
    this,
    _groups,
    (work) => _soon(() => _whenReady(work)),
    _act,
    _messageChanged,
    _messageSent,
    _changeRefused,
    _messagesGone,
    _held,
  );

  /// A new device's approval, and the approvals this device takes part in for the user's new ones (Task 27).
  late final _approvals = Approvals(this, _soon, () => _set(_state.value), _takeApprovals);

  /// The encrypted backup (Task 33): its core's calls, and the inbox it takes first, go in the turn without counting as
  /// the app's work, so its own never keep it from quiet. What an import brings in shows as a history's does.
  late final _backups = Backups(
    host: host,
    api: api,
    store: store,
    clock: clock,
    failures: _failures,
    turn: _backingUp,
    inbox: () => _queue(_inbox, quiet: true),
    changed: _historyImported,
    update: (error) => _set(EngineState.update(error.minimum)),
  );

  /// The minute without the engine's work the backup's pass waits for (calls it off).
  void Function()? _untilQuiet;

  /// What the views show of the encrypted backup (backup.dart): a ready device's restore, a pause and why, that it's
  /// up to date, or else days going up.
  ValueListenable<BackupShown> get backup => _backups.shown;

  /// The backup's pass under way, settled: a test's wait, as its requests run outside the turn.
  @visibleForTesting
  Future<void> backupSettled() => _backups.settled();

  /// A new device whose core holds an identity already: starting over's, until its upload, or one whose first list
  /// hasn't gone up (Task 27).
  EngineState? _setup;

  /// The identity the start over under way replaces (also kept in the record, which a later start reads).
  String? _replaces;

  /// The cutover's instant, as GET /api/e2e gave it: a conversation from before it says when its messages went.
  DateTime? cutoverAt;

  final _messagesChanged = StreamController<String>.broadcast();
  // Told as it's told, as the desktop calls its listeners: a start that warns has told its listeners as it ends.
  final _deviceNotices = StreamController<DeviceNotice>.broadcast(sync: true);
  final _deleted = StreamController<({String conversationId, List<String> ids})>.broadcast();

  /// The messages this device learned were deleted (a tombstone it applied, a message the queue serves as deleted, the
  /// person's own deletion): their files go from the app's folder of decrypted files (task 18's review, M4).
  Stream<({String conversationId, List<String> ids})> get messagesDeleted => _deleted.stream;

  void _messagesGone(String conversationId, List<String> ids) {
    if (!_deleted.isClosed && ids.isNotEmpty) _deleted.add((conversationId: conversationId, ids: ids));
  }

  final _imports = StreamController<String>.broadcast();

  /// Each conversation a shared history, a catch-up or a day of the backup was imported into (history.dart,
  /// backup.dart): rows its chat's pages left out may show now, as well as the ones [messagesChanged] has read again.
  Stream<String> get historiesImported => _imports.stream;

  void _historyImported(String conversationId) {
    _messageChanged(conversationId);
    if (!_imports.isClosed) _imports.add(conversationId);
  }

  final _sent = StreamController<({String conversationId, String nonce, duvet.DirectMessage message})>.broadcast();
  final _refused = StreamController<({String conversationId, String messageId, String kind})>.broadcast();

  /// Each conversation whose messages changed on this device (an apply, a send, an edit, a deletion): what shows of
  /// them is read again.
  Stream<String> get messagesChanged => _messagesChanged.stream;

  /// Each message of the person's that the API took, by the nonce they sent it with ([nonce]): their copy of it is the
  /// API's [message], whose nonce is another when no member could open the first bytes any more.
  Stream<({String conversationId, String nonce, duvet.DirectMessage message})> get sent => _sent.stream;

  /// Each edit (`edit`) or deletion (`delete`) of the person's the API refused for good with nobody waiting for its
  /// answer: shown done here, it never reached the others, which the person is told. A share of a conversation's
  /// history (`share`, by the package's ID) the person was told went and that ended for good is one too.
  Stream<({String conversationId, String messageId, String kind})> get changesRefused => _refused.stream;

  /// What the engine tells of the user's other devices (Task 25): one added, and once each, one not seen in 45 days.
  Stream<DeviceNotice> get deviceNotices => _deviceNotices.stream;

  void _tell(DeviceNoticeKind kind, duvet.UserDevice device) {
    if (!_deviceNotices.isClosed) _deviceNotices.add((kind: kind, device: device));
  }

  void _changeRefused(String conversationId, String messageId, String kind) {
    if (!_refused.isClosed) _refused.add((conversationId: conversationId, messageId: messageId, kind: kind));
  }

  void _messageChanged(String conversationId) {
    if (!_messagesChanged.isClosed) _messagesChanged.add(conversationId);
  }

  void _messageSent(String conversationId, String nonce, duvet.DirectMessage message) {
    if (!_sent.isClosed) _sent.add((conversationId: conversationId, nonce: nonce, message: message));
  }

  // ---------------------------------------------------------------------------------------------------------------
  // Contacts (Task 29; decision 25)

  /// The person's contacts (contacts.dart): whom they verified, and their changed keys.
  late final _contacts = Contacts(store, user);

  /// What the views show of the person's contacts: their changed keys, and whom they verified.
  ValueListenable<ContactsShown> get contacts => _contacts.shown;

  /// Whether the person verified the user, as this device's core holds them once it observed them as the API serves
  /// them now: a changed key leaves its notice, and one the core refuses changes nothing. False for one the API serves
  /// no identity of, and before this device is ready.
  Future<bool> contact(String userId) async {
    // One that fails (logged by the turn) leaves what the core held before.
    await _queue(() => _whenReady(() => observeUsers(this, [userId]))).catchError((Object _) {});
    return _contacts.shown.value.verified[userId] ?? false;
  }

  /// The security number with a contact (decision 25): its 60 digits in 12 groups of 5, and its QR's text, the core's
  /// `qr` as it gives it, which the other's phone scans (e2e-conventions.json's safety_qr). The contact is observed as
  /// the API serves them first, so the number is of the identity they have now; one the core refuses leaves the number
  /// of the identity this device holds of them.
  Future<SafetyNumber> safetyNumber(String userId) => _act(() async {
    await _observed([userId]);
    return _safetyNumber(userId);
  });

  /// The person marks the contact verified, having compared these [digits] with theirs: only while they're still the
  /// number the core holds, read again in the same turn, and by that number's QR, so the core marks only while it pins
  /// the identities the person compared, whatever another engine asks of it meanwhile (review 28's rule 4). Whether
  /// they're verified now.
  Future<bool> verifyContact(String userId, String digits) => _act(() async {
    final number = await _safetyNumber(userId);
    if (number.digits != digits) return false;
    return _verify(userId, number.qr);
  });

  /// The person scanned the contact's code from their phone (Ruling 21): its text, as read, goes to the core for this
  /// contact, never one the code names. The core verifies them only if the code holds the identities it pins; for the
  /// same two users with other keys it unmarks them, and another pair's code changes nothing. Whether they're verified
  /// now. A text that isn't a security number's code throws the core's `bad_command`.
  Future<bool> verifyScanned(String userId, String qr) => _act(() => _verify(userId, qr));

  /// verify_user by [qr]: a yes once verified, as verifying the new number is (review 28's Minor 7). A code that
  /// didn't match takes the mark down at once, which the contact's observation after it puts back while the core still
  /// holds it (review 29's Minor 3): no changed key, and nothing held.
  Future<bool> _verify(String userId, String qr) async {
    final answered = await withIdentities(
      this,
      () => host.handle<Map<String, Object?>>({'cmd': 'verify_user', 'user_id': userId, 'qr': qr}),
    );
    final verified = answered['verified'] == true;
    if (!verified) {
      _contacts.refused(userId);
      await _observed([userId]);
      return false;
    }
    _contacts.verifiedNow(userId, true);
    _releaseHeld();
    return true;
  }

  /// The core's security number with the contact, as it holds them now: observed first when it asks.
  Future<SafetyNumber> _safetyNumber(String userId) async {
    final number = await withIdentities(
      this,
      () => host.handle<Map<String, Object?>>({'cmd': 'safety_number', 'user_id': userId}),
    );
    final (digits, qr) = (number['digits'], number['qr']);
    // Without its QR, verify_user would mark whatever the core pins as it runs (review 28's rule 4).
    if (digits is! String || qr is! String || qr.isEmpty) {
      throw CoreError('internal', message: 'the core gave the security number no QR');
    }
    return (digits: digits, qr: qr);
  }

  /// The changed keys of the conversation's people (review 28's I1): the users its group holds on this device, members
  /// and leaves, with those the API lists, as a server could list it without someone its group still holds. None
  /// while this device isn't ready, where nothing is sent.
  Future<Map<String, KeyChange>> keyChangesIn(String conversationId) async {
    var found = const <String, KeyChange>{};
    await _queue(
      () => _whenReady(() async {
        final changes = _contacts.shown.value.changes;
        found = {for (final user in await _groups.people(conversationId)) user: ?changes[user]};
      }),
    );
    return found;
  }

  /// The person closes the notice of the contact's change they were shown: it shows no more, wherever it showed.
  Future<void> closeKeyChange(String userId, String change) async => _contacts.close(userId, change);

  /// The person's yes to sending, the changes they were shown known (decision 25): what waited for it goes, as at a
  /// READY.
  Future<void> confirmKeyChanges(List<ShownChange> changes) async {
    _contacts.confirm(changes);
    _releaseHeld();
  }

  /// Of these users, those whose changed key makes what goes to them wait for the person's yes (deviceless.dart's
  /// catch-ups).
  List<String> holding(List<String> users) => _contacts.holding(users);

  /// Whom what goes to the conversation reaches, of those whose changed key waits for the person's yes: its group's
  /// people, read in the turn (send.dart's hold).
  Future<List<String>> _held(String conversationId) async => _contacts.holding(await _groups.people(conversationId));

  /// What waited for the person's yes goes: messages and edits, as at a READY, and the catch-ups and shares held for
  /// it.
  void _releaseHeld() {
    _soon(() => _whenReady(_sends.resendAll));
    _groups.catchUpsAgain();
    _histories.again();
  }

  /// Other users observed as the API serves them now, a failure logged: what the core held of them stays.
  Future<void> _observed(List<String> users) async {
    if (users.isEmpty) return;
    try {
      await observeUsers(this, users);
    } catch (error) {
      debugPrint("e2e: contacts weren't observed: ${error.runtimeType}");
    }
  }

  /// The person's message, sent after what waits in its conversation (PLAN-E2E-CLIENTES.md, «Enviar»): the API's
  /// message, or null when it was sent already. A refusal or a lost answer throws, the message kept for Retry and
  /// Dismiss; while this device isn't ready nothing is sent or kept.
  /// Its files go sealed («Adjuntos»), [onProgress] following their upload and [cancel] stopping it: a Cancel is then
  /// its Dismiss. Only the core's calls take the engine's turn: its request waits in its conversation's lane.
  Future<duvet.DirectMessage?> sendMessage(
    Outgoing message, {
    void Function(int sent, int total)? onProgress,
    Future<void>? cancel,
  }) => _updating(() => _sends.send(message, onProgress: onProgress, cancel: cancel));

  /// The person's Retry of their message [nonce] that waits on this device: what the record keeps of it goes with it.
  Future<duvet.DirectMessage?> resendMessage(String conversationId, String nonce) =>
      _updating(() => _sends.resend(conversationId, nonce));

  /// A request of the person's that came outside the turn: its 426 has this device wait for its update.
  Future<T> _updating<T>(Future<T> Function() work) async {
    try {
      return await work();
    } on duvet.DuvetUpdateRequiredException catch (error) {
      if (_state.value.stage != EngineStage.update) _set(EngineState.update(error.minimum));
      rethrow;
    }
  }

  /// A file of a message opened by this device's core, part by part: the app's engine's alone (Review Focus 2).
  Future<Uint8List> openFile(String key, String id, Uint8List sealed, {void Function(int done)? progress}) =>
      host.openFile(key, id, sealed, progress: progress);

  /// A file of a message that didn't open, or opened to other bytes than its message says: counted (decision 40).
  void fileFailed() => _failures.note('attachment');

  /// The names of the files whose messages this device holds, by their IDs (Ruling 31): the person's attachments'.
  Future<Map<String, String>> fileNames() => files.fileNames(host);

  /// Whether this run holds the sealed bytes of the files of the person's message [nonce], which a Retry sends.
  bool holdsFiles(String nonce) => _sends.holdsFiles(nonce);

  /// An edit of the user's message: shown here at once, sent, and its answer's entry applied. [taken] is told once it's
  /// made and shown here, before its request: what the chat waits for.
  Future<void> editMessage(String conversationId, String messageId, String text, {void Function()? taken}) =>
      _act(() => _sends.change(conversationId, messageId, text, taken: taken));

  /// A deletion of the user's message, for everyone: done here at once, sent, and its answer's entry applied.
  Future<void> deleteMessage(String conversationId, String messageId) =>
      _act(() => _sends.change(conversationId, messageId, null));

  /// The person's Dismiss of a message the API never took: whatever the device's state, as it only drops it here. The
  /// API's ID of a message that went after all (its answer and its event lost), whose copy the views show in its place;
  /// else null.
  Future<String?> discardMessage(String conversationId, String nonce) async {
    // Its request, when one is out, stopped and settled first, outside the turn (task 19's review, M4).
    await _sends.settle(nonce);
    String? went;
    await _queue(() async => went = await _sends.discard(conversationId, nonce));
    _messageChanged(conversationId);
    return went;
  }

  /// What this device's database shows of these messages of the conversation: a row for each it holds.
  Future<List<ShownMessage>> messages(String conversationId, List<String> ids) =>
      shownMessages(host, conversationId, ids);

  /// The core's search of this device's conversations (lib/e2e/search.dart): a read, as [messages] is.
  Future<DeviceFound> search(DeviceSearch request) => searchDevice(host, request);

  /// The text this device's database holds of [messageId] of the conversation, from [authorId], the author the API
  /// names: its row read now, and again each time the conversation's messages change here (its entry applied), [wait]
  /// at most, each read raced against it; a read that fails is none yet. Once the row is opened (`ok`) it's decided:
  /// its text, or null for one without text (a sticker, files) or another author's. Null too without it by then, or
  /// once [settled] says what would bring it came and one more read found none. A notice then says who wrote it and
  /// that a message came, as the desktop's deviceText does. It's kept nowhere.
  Future<String?> textOf(
    String conversationId,
    String messageId,
    String authorId,
    Duration wait, {
    Future<void>? settled,
  }) async {
    final timeUp = Completer<void>();
    var changed = Completer<void>();
    var done = false;
    final heard = messagesChanged.listen((id) {
      if (id == conversationId && !changed.isCompleted) changed.complete();
    });
    unawaited(
      settled?.then((_) {
        done = true;
        if (!changed.isCompleted) changed.complete();
      }),
    );
    final cancel = clock.later(wait, timeUp.complete);
    try {
      while (!timeUp.isCompleted) {
        // A change that comes while it reads has it read again.
        final next = changed = Completer<void>();
        final last = done;
        final row = await Future.any([
          shownMessages(host, conversationId, [messageId]).then(
            (rows) => rows.where((row) => row.messageId == messageId && row.status == MessageStatus.ok).firstOrNull,
            onError: (Object _) => null,
          ),
          timeUp.future.then((_) => null),
        ]);
        if (row != null) return row.userId == authorId ? row.text : null;
        if (last) return null;
        await Future.any([next.future, timeUp.future]);
      }
      return null;
    } finally {
      cancel();
      await heard.cancel();
    }
  }

  /// A push's message, as the push's engine asks this one for it while this one holds the core (lib/e2e/
  /// push_decrypt.dart; decision 29): its [entry] taken in its conversation's turn, or, without one, the conversation's
  /// queue read; then the texts this device's database holds of [lines] (the push's message first, then its chat's
  /// earlier ones), the first waited for until its entry is taken, all of it [wait] at most: past it, the first line's
  /// text alone, if it came.
  Future<Map<String, String>> pushTexts(
    String conversationId,
    Map<String, Object?>? entry,
    List<Authored> lines,
    Duration wait,
  ) async {
    final timeUp = Completer<void>();
    final cancel = clock.later(wait, timeUp.complete);
    try {
      final taken = _queue(
        () => _whenReady(
          () => entry == null ? _groups.sync(conversationId, read: true) : _groups.take(conversationId, [entry]),
        ),
      ).catchError((Object _) {});
      final first = lines.firstOrNull;
      final text = first == null ? null : await textOf(conversationId, first.id, first.author, wait, settled: taken);
      final alone = {if (first != null && text != null) first.id: text};
      if (timeUp.isCompleted) return alone;
      return await Future.any([textsOf(host, conversationId, lines), timeUp.future.then((_) => alone)]);
    } finally {
      cancel();
    }
  }

  /// The person's messages of the conversation still being sent, in their order, with what goes with them.
  Future<List<Pending>> pendingMessages(String conversationId) => _sends.pending(conversationId);

  /// The shares of a conversation's history whose keys this device holds, waiting for the person's yes, by
  /// conversation (history.dart).
  ValueListenable<Map<String, List<HistoryOffer>>> get historyOffers => _histories.offers;

  /// The person's share of a conversation's history from [range]'s start (day, week, month or all) with one of its
  /// other members (PLAN-E2E-CLIENTES.md, Task 31): what came of it, once the API took it; the rest goes by itself, and
  /// a share that then ends for good is told on [changesRefused]. A refusal throws: [ShareLimit] for the API's ten an
  /// hour, [NoDeviceToShareWith], or the API's; a client too old for it waits for its update.
  Future<SharedHistory> shareHistory(String conversationId, String userId, String range) =>
      _updating(() => _histories.share(conversationId, userId, range));

  /// The person's yes to a share of a conversation's history ([historyOffers]): its messages imported here.
  Future<void> takeHistoryOffer(String shareId) => _updating(() => _histories.take(shareId));

  /// The person's Dismiss of a share of a conversation's history ([historyOffers]): it shows no more, and the API is
  /// told this device is done with it.
  Future<void> dismissHistoryOffer(String shareId) => _histories.dismiss(shareId);

  /// Whether this device's database holds any message of the conversation numbered before [seq].
  Future<bool> heldBefore(String conversationId, int seq) => content.heldBefore(host, conversationId, seq);

  /// How far this device applied the conversation's queue this run: none before its first apply, `through` null while
  /// it's out of the conversation's group. A message numbered past it isn't applied yet, and loads.
  ({int? through})? appliedThrough(String conversationId) => _groups.applied(conversationId);

  /// The number from which this device has had a leaf in the conversation's group: null without one, or while that
  /// isn't known here. A message numbered before it that the device doesn't hold was never sealed for it (mobile#409).
  int? joinedSeq(String conversationId) => _groups.joinedSeq(conversationId);

  /// The person's message this device sent under [nonce] (the nonce they sent it with: made again, it went under
  /// another), as its database holds it once the API has it.
  Future<ShownMessage?> sentUnder(String conversationId, String nonce) =>
      content.sentUnder(host, conversationId, _sends.current(nonce));

  /// The nonce the person sent their message under, whose nonce is [nonce] now: another once it was made again.
  String firstNonceOf(String nonce) => _sends.firstOf(nonce);

  /// The person's act on a conversation's messages, in the engine's turn: refused while this device isn't ready, or
  /// once the engine stopped; a client too old for it waits for its update.
  Future<T> _act<T>(Future<T> Function() work) async {
    late T value;
    var done = false;
    await _queue(() async {
      if (_state.value.stage != EngineStage.ready) throw StateError("encrypted conversations aren't ready here");
      try {
        value = await work();
        done = true;
      } on duvet.DuvetUpdateRequiredException catch (error) {
        _set(EngineState.update(error.minimum));
        rethrow;
      }
    });
    if (!done) throw StateError('the encryption engine stopped');
    return value;
  }

  /// The API's external sender as this device pinned it, for the session too.
  String? _sender;

  /// The conversations the person has open: they get their groups once the engine can (M6 of the desktop's review).
  final _shown = <String>{};

  final _conversations = ValueNotifier<Map<String, ConversationState>>(const {});

  /// What each conversation says over its message box of its group, by its ID: none while its group goes on.
  ValueListenable<Map<String, ConversationState>> get conversations => _conversations;

  /// What the conversation says of its group: null while it goes on.
  ConversationState? conversationState(String conversationId) => _conversations.value[conversationId];

  /// The person opened the conversation: its group goes on, or is made here when it has none and this user may, and
  /// its members without a device are asked for («Quien no tenía dispositivo»). One opened before the engine can work
  /// goes once it's ready, while it stays open ([closeConversation]).
  Future<void> openConversation(String conversationId) {
    _shown.add(conversationId);
    return _queue(() => _whenReady(() => _open(conversationId)));
  }

  /// A conversation the person opened, its members without a device asked for once its group goes on.
  Future<void> _open(String conversationId) async {
    await _groups.open(conversationId);
    // Its people observed as the API serves them now: a changed key leaves its notice there, an event missed or not.
    await _observed([
      for (final person in await _groups.people(conversationId))
        if (person != user) person,
    ]);
    await _groups.checkDevices(conversationId);
  }

  /// The person's new DM (PLAN-E2E-CLIENTES.md, Task 23): the API makes the conversation (or answers the one they
  /// have), then this device its group at once, as either member of a DM may. Before this device is ready, its group is
  /// made once it is. The API's conversation.
  Future<duvet.Conversation> createDM(String userId) =>
      _created(() => api.api.createDM(userId), (owner: null, members: [user, userId], exact: false));

  /// The person's new group, which they own: as [createDM], its group made at once. One past 20 members, its owner
  /// among them, is refused before anything is asked.
  Future<duvet.Conversation> createGroup(String name, List<String> userIds) async {
    checkRoom({user, ...userIds}.length);
    return _created(() => api.api.createGroup(name, userIds), (
      owner: user,
      members: {user, ...userIds}.toList(),
      exact: false,
    ));
  }

  /// A conversation the person made with [picked], of the kind they asked for: its group is founded with them alone,
  /// whatever the API lists (C1 of step 4's closing reviews), and joined held to them when the answer has one already
  /// (N-M3 of the re-review).
  Future<duvet.Conversation> _created(Future<duvet.Conversation> Function() create, LegacyRecord picked) async {
    final conv = await _updating(create);
    await _groups.created(conv.id, picked);
    // A DM they had, with its group, goes on as its chat opens it.
    if (conv.mls != null) return conv;
    await openConversation(conv.id).catchError((Object error) {
      debugPrint("e2e: the new conversation's group waits for its next open: $error");
    });
    return conv;
  }

  /// The owner's addition of a user to a group, one commit of exactly that user (sync.dart's add): the member added.
  Future<duvet.ConversationMember> addMember(String conversationId, String userId) =>
      _act(() => _groups.add(conversationId, userId));

  /// The owner's removal of a member of a group, one commit that takes them and their devices out.
  Future<void> removeMember(String conversationId, String userId) => _act(() => _groups.remove(conversationId, userId));

  /// The person leaves a group, with the statement this device signs: a member's commit takes them out later.
  Future<void> leaveConversation(String conversationId) => _act(() => _groups.leave(conversationId));

  /// The account's deletion (DELETE /api/users/@me): the statement leaving each of [conversationIds], as
  /// [leaveConversation] signs one, by conversation. None is sent: the deletion carries them.
  Future<List<(String, String)>> leaveStatements(List<String> conversationIds) =>
      _act(() => _groups.leaveStatements(conversationIds));

  /// The person left the conversation.
  void closeConversation(String conversationId) => _shown.remove(conversationId);

  /// The person's tap on Restart encryption, over a blocked group they may restart: whom it would leave out that the
  /// person hasn't confirmed yet ([leaving]), and nothing restarted while there are some; else it restarts, and
  /// answers none.
  Future<List<String>> restartGroup(String conversationId, {List<String> leaving = const []}) async {
    var out = const <String>[];
    await _queue(() => _whenReady(() async => out = await _groups.restart(conversationId, leaving)));
    return out;
  }

  /// The person's yes to a conversation's members of today, which its record from before the cutover didn't have:
  /// [users], those its question named as the person was shown it.
  Future<void> acceptMembers(String conversationId, List<String> users) =>
      _queue(() => _whenReady(() => _groups.accept(conversationId, users)));

  void _conversationChanged(String conversationId, ConversationState? state) {
    final next = {..._conversations.value};
    if (state == null) {
      next.remove(conversationId);
    } else {
      next[conversationId] = state;
    }
    _conversations.value = next;
  }

  /// Starts: hears the gateway's events, then runs «Arranque». It settles when the start's flow ended, whatever state.
  Future<void> start() {
    _heard ??= events.listen(_hear);
    return _queue(_boot);
  }

  /// Stops hearing and waiting, lets the flow under way end, and closes the core: its database stays (decision 13).
  Future<void> stop() async {
    await _halt();
    await _turn;
    await host.close();
    await _messagesChanged.close();
    await _imports.close();
    await _deleted.close();
    await _sent.close();
    await _refused.close();
    await _deviceNotices.close();
  }

  /// Hears and waits for nothing more: the flow under way ends, and none starts after it.
  Future<void> _halt() async {
    _stopped = true;
    final heard = _heard;
    _heard = null;
    _retry?.call();
    _retry = null;
    _daily?.call();
    _daily = null;
    _untilQuiet?.call();
    _untilQuiet = null;
    _groups.stop();
    _sends.stop();
    _failures.stop();
    _approvals.stop();
    _histories.stop();
    _backups.stop();
    await heard?.cancel();
  }

  /// The person's tap on a first device: create_identity, whose recovery key the app shows next. A device whose user
  /// was set up elsewhere meanwhile makes none (I1 of the desktop's review).
  Future<void> makeIdentity() => _queue(() async {
    final now = _state.value;
    if (now.stage != EngineStage.firstDevice || !await _stillFirst()) return;
    _made = IdentityMade.of(await host.handle<Map<String, Object?>>({'cmd': 'create_identity'}));
    _set(EngineState.firstDevice(recoveryKey: _made!.recoveryKey, finishing: now.finishing));
  });

  /// The person saved the recovery key: the identity goes up, and only once the API took it is it confirmed. A
  /// refusal or a lost answer throws, the key still shown, and the same bytes go next time; another first device's
  /// identity there (409) has this one start over as a new device (Ruling 26). Too old a client goes to update. A
  /// rotation's new key the same: its identity goes up with its transfers ([_rotationSaved]).
  Future<void> keySaved() => _queue(() async {
    if (_state.value.rotating) return _rotationSaved();
    if (_state.value.stage == EngineStage.newDevice && _setup?.setup?.way == SetupWay.reset) return _resetSaved();
    final made = _made;
    if (made == null || _state.value.stage != EngineStage.firstDevice) return;
    final bool published;
    try {
      published = await publishIdentity(this, made);
    } on duvet.DuvetUpdateRequiredException catch (error) {
      // The core keeps the identity for its upload, which an update finishes.
      _made = null;
      return _set(EngineState.update(error.minimum));
    }
    if (!published) return _startOver();
    // Published and confirmed: the key is done with, and the start's last steps follow.
    _made = null;
    _set(EngineState.starting);
    try {
      await _settle();
    } catch (error) {
      _failed(error);
    }
  });

  /// The person closes the key's screen after its upload failed, the key saved: the upload waits for Finish, which
  /// brings the same key and bytes back, as the core keeps them until identity_uploaded (I2 of the desktop's review).
  Future<void> uploadLater() => _queue(() async {
    final now = _state.value;
    if (now.recoveryKey == null) return;
    if (now.rotating) {
      _rotation = null;
      return _set(const EngineState.rotation());
    }
    // And starting over's: its upload waits for Finish, which brings the same identity and key back.
    if (now.stage == EngineStage.newDevice && _setup?.setup?.way == SetupWay.reset) {
      _made = null;
      _setup = const EngineState.settingUp(DeviceSetup.reset, finishing: true);
      return _set(EngineState.newDevice);
    }
    if (now.stage != EngineStage.firstDevice) return;
    _made = null;
    _set(const EngineState.firstDevice(finishing: true));
  });

  /// The person's removal of another of their devices (Task 25): one never set up by its registration, a listed one by
  /// a list without it, or, lost ([changeKeys]), with new keys, whose recovery key the state then shows until it's
  /// saved. Only while this device is ready, with no rotation of its own waiting: that one goes first. The devices the
  /// API took away go with it only as its confirmation [named] them ([devicesAlong]); another is refused,
  /// `devices_changed`, and nothing is signed.
  Future<void> removeDevice(String deviceId, {bool changeKeys = false, List<String> named = const []}) =>
      _deviceAct(() async {
        if (deviceId == _device) throw ArgumentError.value(deviceId, 'deviceId', "this device's data goes another way");
        if (_state.value.rotating) throw StateError('finish changing the security keys first');
        _holdForApproval();
        if (!changeKeys) return devices.removeDevice(this, deviceId, named: named);
        await _rotate([deviceId], named: named);
      });

  /// The person's Change security keys (Task 25), with no device taken off but those its confirmation [named], as
  /// [removeDevice] has them: or, with a rotation waiting, its Finish, the same rotation again, its key shown again.
  Future<void> changeKeys({List<String> named = const []}) => _deviceAct(() async {
    _holdForApproval();
    // A new change, not the Finish of one that waits, takes up the offer of one after a gone, once it's made: then its
    // waiting change carries it (review 27's M1). One that fails before stays offered.
    final takesUp = !_state.value.rotating && _keysAgain;
    await _rotate(const [], named: named);
    if (takesUp) await _offerKeysAgain(false);
  });

  /// The person's yes to finish a change of keys that waits without the devices another device took off meanwhile
  /// ([EngineState.gone]): the same change, its list signed again without them (duvetchat/e2e#49), its recovery key
  /// shown again to be saved. Once it's up another change is offered ([EngineState.keysAgain]): such a device may still
  /// hold the keys, if the API worked with its holder.
  Future<void> finishKeysWithout() => _deviceAct(() async {
    final gone = _state.value.gone;
    if (!_state.value.rotating || gone.isEmpty) return;
    await _rotate(const [], gone: gone);
    if (_state.value.recoveryKey != null) await _offerKeysAgain(true);
  });

  Future<void> _offerKeysAgain(bool offer) async {
    _keysAgain = offer;
    await store
        .write(keysAgain, offer ? true : null)
        .catchError((Object error) => debugPrint("e2e: the record's offer of new keys: ${error.runtimeType}"));
  }

  /// A device this one approved hasn't put up its list yet (task 24's review, M2): it has no certificate of the
  /// identity until then, so a list or a change of keys now would leave it out, and its own list would lose to it
  /// (409).
  void _holdForApproval() {
    if (_approvals.holds()) {
      throw CoreError('approval_waits', message: "a device this one approved hasn't put up its list yet");
    }
  }

  /// The devices a list of this device's took off that the API didn't take, which the next list or key change takes
  /// along (review 24's M3): its confirmation names them.
  Future<List<String>> unsentRemovals() => devices.unsentRemovals(this);

  /// What a removal of [asked] (none: a change of keys) takes off the list beside it, which its confirmation names.
  Future<DevicesAlong> devicesAlong([String? asked]) => devices.devicesAlong(this, asked);

  /// What this device knows of one of its user's devices (devices.dart's knownDevice), which names one the API no
  /// longer lists.
  KnownDevice? knownDevice(String deviceId) => devices.knownDevice(store, deviceId);

  /// The user's devices as the API listed them to the app (Settings), kept beside what's known of others.
  Future<void> noteDevices(List<duvet.UserDevice> listed) => devices.noteDevices(store, listed);

  Future<void> _rotate(List<String> remove, {List<String> gone = const [], List<String> named = const []}) async {
    final Rotation rotation;
    try {
      rotation = _rotation = await rotateKeys(this, remove, gone: gone, named: named);
    } on CoreError catch (error) {
      // Finish of a change that waits, which the core runs again only with a certificate the API serves, of an identity
      // it knows, for every device it keeps (review 24's I1): another device took one off, which the change can go on
      // without (gone, on the person's yes); or changed the keys, whose transfer the inbox may bring (e2e#49).
      if (!_state.value.rotating) rethrow;
      if (error.code == 'bad_command' && error.field == 'certificates') {
        return _set(EngineState.rotation(stuck: true, gone: await goneDevices(this), relisted: _relisted));
      }
      if (error.code != 'invalid_signature' || error.what != 'certificate') rethrow;
      await _inbox();
      if (_state.value.rotating) _set(EngineState.rotation(stuck: true, relisted: _relisted));
      return;
    }
    _set(EngineState.rotation(recoveryKey: rotation.recoveryKey));
  }

  /// A rotation's key saved: its identity goes up with its transfers, confirmed only after the API's 200. A refusal or
  /// a lost answer throws, the key still shown, and the same rotation goes again.
  Future<void> _rotationSaved() async {
    final rotation = _rotation;
    if (rotation == null || _state.value.recoveryKey == null) return;
    try {
      await publishRotation(this, rotation);
    } on duvet.DuvetUpdateRequiredException catch (error) {
      // The core keeps the rotation for its upload, which an update finishes.
      _rotation = null;
      return _set(EngineState.update(error.minimum));
    } on duvet.DuvetIdentityChangedException {
      // Another device changed the keys first: the inbox brings its transfer, which the core takes over this change,
      // which ends (duvetchat/e2e#49): this device goes on with that identity. One that keeps a device this change
      // takes off is refused (removed_device_listed), and this change can never go up.
      _rotation = null;
      await takeInbox(this, _tries, _failures, _relistedSeen, _histories.keyTaken);
      final next = await _identity();
      return _set(next.rotating ? EngineState.rotation(stuck: true, relisted: _relisted) : next);
    } on duvet.DuvetApiException catch (error) {
      // A device it keeps was taken off on another device meanwhile: its transfer can't go (review 24's I1), and the
      // change goes on without it, on the person's yes.
      if (error.statusCode != 400 || !(error.body ?? '').contains("isn't a registered device of yours")) rethrow;
      _rotation = null;
      return _set(EngineState.rotation(stuck: true, gone: await goneDevices(this), relisted: _relisted));
    }
    _rotation = null;
    _set(EngineState.ready);
    // A new device's request kept while the change waited is asked now.
    await _takeApprovals();
  }

  void _relistedSeen() {
    _relisted = true;
    unawaited(_keepRelisted());
  }

  Future<void> _keepRelisted() => store
      .write(keptRelisted, _relisted ? true : null)
      .catchError((Object error) => debugPrint("e2e: the record's refused change: ${error.runtimeType}"));

  /// «Remove this device and delete its data» (decision 13; Task 25): its database destroyed with its key, then the
  /// record's device and what it told of the user's devices forgotten, the engine stopped for good, and last its
  /// registration given up where the API lets it go, as that ends the session (review 24's M5 and M4). The app signs
  /// out after. The pinned external sender (Ruling 32) and the records of conversations from before the cutover (Ruling
  /// 14's anchor) stay: they're the account's on this phone, which a next device here takes up. Not where this device
  /// has no database of its own open ([EngineStage.starting], locked, unsupported). An [accountDeleted] took its
  /// devices with it: no registration is left to give up, and its data goes even once the engine stopped, as the
  /// session it ended may stop it first.
  Future<void> removeThisDevice({bool accountDeleted = false}) => _queue(evenStopped: accountDeleted, () async {
    const none = {EngineStage.starting, EngineStage.locked, EngineStage.unsupported};
    if (none.contains(_state.value.stage)) throw StateError("this device's encrypted data isn't open here");
    await host.destroy(user);
    for (final key in [...deviceRecord, toldAdded, toldInactive]) {
      await store.write(key, null).catchError((Object error) => debugPrint("e2e: the record's $key: $error"));
    }
    _contacts.forget();
    await _halt();
    if (_device case final device? when !accountDeleted) await giveUpRegistration(this, device);
    _made = null;
    _rotation = null;
    _setup = null;
    _replaces = null;
    _device = null;
    _set(EngineState.starting);
  });

  /// The person's act on the user's devices, in the engine's turn: only while this device is ready; a client too old
  /// for it waits for its update.
  Future<void> _deviceAct(Future<void> Function() work) async {
    var done = false;
    await _queue(() async {
      if (_state.value.stage != EngineStage.ready) throw StateError("this device isn't set up");
      try {
        await work();
        done = true;
      } on duvet.DuvetUpdateRequiredException catch (error) {
        _set(EngineState.update(error.minimum));
        rethrow;
      }
    });
    if (!done) throw StateError('the encryption engine stopped');
  }

  /// This installation starts again as a new device: what a removed device, or one whose key is lost, does on the
  /// person's word. Only from those states, whatever a stale tap asks: elsewhere its database is in use.
  Future<void> startOver() => _queue(() async {
    final now = _state.value;
    if (now.stage == EngineStage.removed || (now.stage == EngineStage.failed && now.lostKey)) await _startOver();
  });

  // A new device's setup, and approving one from this device (PLAN-E2E-CLIENTES.md, Task 27; decisions 22, 24, 47).

  /// A new device set up with the person's recovery key, typed as they like, spaces and dashes too: a mistyped one is
  /// the core's refusal (`bad_command` `recovery_key`) before the API is asked for anything; one that doesn't open the
  /// identity is `decrypt_failed`. Then the device's first list goes up, and it's ready, or it names the devices that
  /// list leaves out and waits for the person's Finish. The key goes to the core alone: nothing here keeps or logs it.
  @override
  Future<void> recover(String recoveryKey) => _queue(() async {
    if (!_isNew()) return;
    await checkRecoveryKey(this, recoveryKey);
    await recoverIdentity(this, recoveryKey);
    // One way per attempt: an approval under way is over.
    _approvals.end();
    await _listThisDevice(signOff: false);
  });

  @override
  Future<void> beginApproval() => _queue(() async {
    if (_isNew()) await _approvals.begin();
  });

  @override
  Future<void> useCode() => _queue(() async {
    if (_isNew()) await _approvals.useCode();
  });

  /// The code the person typed, from the approving device's screen: accepted, a transfer kept for it is taken.
  @override
  Future<void> acceptCode(String code) => _queue(() async {
    if (_isNew() && await _approvals.accept(code)) await _takeApprovals();
  });

  @override
  Future<void> endApproval() => _queue(() async => _approvals.end());

  /// The person's start over (decision 47), after the app's warning ([Notice.startOverWarning]): a new identity in the
  /// place of the one the API serves, its recovery key shown next, which goes up once saved ([keySaved]).
  @override
  Future<void> resetIdentity() => _queue(() async {
    if (!_isNew()) return;
    final served = await servedIdentity(this);
    if (served == null) return;
    final made = _made = await makeReset(this, served.identityKey);
    _replaces = served.identityKey;
    _approvals.end();
    _setup = EngineState.settingUp(DeviceSetup.reset, recoveryKey: made.recoveryKey);
    _set(EngineState.newDevice);
  });

  /// The person's Finish on a new device whose setup waits: its first list (signed without the devices the API took
  /// away), or starting over's recovery key again, made before the app closed.
  @override
  Future<void> finishSetup() => _queue(() async {
    final setup = _setup;
    if (_state.value.stage != EngineStage.newDevice || setup == null) return;
    if (setup.setup?.way == SetupWay.finishing) return _listThisDevice(signOff: true);
    final replaces = _replaces;
    if (setup.setup?.way != SetupWay.reset || !setup.finishing || replaces == null) return;
    final made = _made = await makeReset(this, replaces);
    _setup = EngineState.settingUp(DeviceSetup.reset, recoveryKey: made.recoveryKey, finishing: true);
    _set(EngineState.newDevice);
  });

  /// The person's yes to «Is this device yours?», to the [question] they answered (its inbox message): this device
  /// offers to approve it (never without it). Its identity replaced meanwhile, its inbox goes first, which may bring
  /// the change of keys' transfer, and the yes is tried again, on that question alone: one the inbox put in its place
  /// waits for its own yes (mobile#355).
  @override
  Future<void> approveDevice(String deviceId, String question) => _queue(() async {
    if (_role() != ApprovalRole.approver) return;
    if (!await _approvals.approve(deviceId, question)) {
      await _inbox();
      if (_role() != ApprovalRole.approver || !await _approvals.approve(deviceId, question)) return;
    }
    // A reveal kept from before the app started again: taken now.
    await _approvals.take(ApprovalRole.approver);
  });

  /// The person's no: the new device's request goes, and another one waiting its turn is asked.
  @override
  Future<void> declineDevice(String deviceId) => _queue(() async {
    await _approvals.decline(deviceId);
    await _takeApprovals();
  });

  /// The person's Confirm, once the new device accepted the code: the transfer goes, and this device's lists and keys
  /// wait for the new device's list.
  @override
  Future<void> confirmApproval(String deviceId) => _queue(() async {
    if (_role() != ApprovalRole.approver) return;
    await _approvals.confirm(deviceId);
    await _takeApprovals();
  });

  /// The device a QR the person scanned names, so they're asked about it before anything is approved: by its name
  /// among the user's devices, null for a text that isn't an approval's QR, or while this device may approve none.
  @override
  Future<ScannedDevice?> scannedDevice(String qr) async {
    ScannedDevice? scanned;
    await _queue(() async {
      final id = _approvals.scannedDevice(qr);
      if (id == null || _role() != ApprovalRole.approver) return;
      final registered = (await api.devices()).where((device) => device.id == id).firstOrNull;
      final served = await servedIdentity(this);
      final listed = served != null && (listDevices(served.deviceList)?.contains(id) ?? false);
      scanned = (
        id: id,
        name: registered?.name,
        listed: listed,
        unfinished: !listed && await _approvals.unfinished(id),
      );
    });
    return scanned;
  }

  /// The person's yes to the device a QR they scanned names ([scannedDevice]): approved from the QR's text, as it was
  /// scanned, after this device observed its own user (its inbox first while the identity it holds was replaced), its
  /// transfer to that device's inbox. True once it went; false when its send failed, the transfer kept for
  /// [sendScanned] (review 27's M2). Refused for a device the account doesn't have, one set up already, while this
  /// device may approve none, or while another device it approved sets up (`approval_waits`, M5).
  @override
  Future<bool> approveScanned(String qr, ScannedDevice device) async {
    bool? sent;
    await _queue(() async {
      final name = device.name;
      if (_role() != ApprovalRole.approver || name == null || device.listed) {
        throw StateError("this device can't approve that one now");
      }
      sent = await _approvals.approveScanned(qr, device.id, name);
      if (sent != null) return;
      await _inbox();
      if (_role() == ApprovalRole.approver) sent = await _approvals.approveScanned(qr, device.id, name);
      if (sent == null) throw StateError("this device's security keys changed: scan the new device's code again");
    });
    return sent ?? (throw StateError('the encryption engine stopped'));
  }

  /// The person's Try again of a scanned device's transfer whose send failed: the same bytes. None waits for that
  /// device any more (its hold ended, or the engine started again) is `not_found` `transfer`: its QR is scanned again.
  @override
  Future<void> sendScanned(String deviceId) async {
    var sent = false;
    await _queue(() async {
      await _approvals.sendScanned(deviceId);
      sent = true;
    });
    // A stopped engine runs nothing, and keeps no transfer.
    if (!sent) throw CoreError('not_found', message: 'no transfer waits for that device', what: 'transfer');
  }

  void _set(EngineState state) {
    final was = _state.value.stage;
    _state.value = _withSetup(state);
    // Ready: the API listed this device, which no list it serves makes a new one again (firstListWaits).
    final self = _self;
    if (state.stage == EngineStage.ready && self != null && store.read(listedDevice) != self) {
      unawaited(
        store
            .write(listedDevice, self)
            .catchError((Object error) => debugPrint("e2e: the record's listing: ${error.runtimeType}")),
      );
    }
    if (state.stage != EngineStage.ready) {
      // Nothing heard is kept while the device can't work: the queue keeps it all (M3 of the desktop's review).
      _groups.dropHeard();
    } else if (was != EngineStage.ready) {
      for (final id in [..._shown]) {
        _soon(() => _whenReady(() => _open(id)));
      }
    }
  }

  /// The state with what a new device shows of its setup, and a ready one of a new device's approval (Task 27), as
  /// they are now: none while a change of keys waits, which approves nothing.
  EngineState _withSetup(EngineState state) {
    if (state.stage == EngineStage.newDevice) {
      return _setup ?? EngineState(EngineStage.newDevice, setup: _approvals.setup(), listChanged: _listChanged);
    }
    if (state.stage != EngineStage.ready || state.rotating) return state;
    // And the offer of a new change of keys after one that left devices out (e2e#49).
    return EngineState(EngineStage.ready, approval: _approvals.shown(), keysAgain: _keysAgain);
  }

  /// Which approvals this device takes part in: as a new one, or as one that may approve the user's new ones.
  ApprovalRole? _role() {
    final state = _state.value;
    if (state.stage == EngineStage.newDevice) return _setup == null ? ApprovalRole.newDevice : null;
    return state.stage == EngineStage.ready && !state.rotating ? ApprovalRole.approver : null;
  }

  /// A new device with no identity in its core yet: one way of setting it up may begin.
  bool _isNew() => _role() == ApprovalRole.newDevice;

  /// The kept approval frames, by this device's role; a transfer that set it up lists it next.
  Future<void> _takeApprovals() async {
    if (!await _approvals.take(_role())) return;
    _approvals.end();
    await _listThisDevice(signOff: false);
  }

  /// This device, holding the user's identity now (recovered, or approved), puts up its first list (recover.dart), and
  /// once it's listed starts its last steps. One that must leave devices out names them, by the start of their IDs as
  /// Settings does, and waits for the person's Finish ([signOff]), at a start too; one that fails leaves Finish too.
  /// One that lost to another list (409) can't be listed any more, as the core adds no device to a list: the
  /// installation starts again as a new device (Ruling 26), which its state says ([EngineState.listChanged]), as the
  /// page it was set up on goes with the old device (review 27's M3).
  Future<void> _listThisDevice({required bool signOff}) async {
    // Set up as a new device: what it holds of before comes from the backup, once it's ready (Task 33).
    await _backups.restoreDue();
    final FirstList listed;
    try {
      listed = await putFirstList(this, signOff: signOff);
    } catch (error) {
      _waitToFinish(_setup?.setup?.leavingOut ?? const []);
      rethrow;
    }
    if (listed.leavingOut.isNotEmpty) return _waitToFinish([for (final id in listed.leavingOut) id.substring(0, 8)]);
    if (listed.lost) return _startOverChanged();
    _setup = null;
    _listChanged = false;
    _set(EngineState.starting);
    // Listed: what fails now goes again later, as a first device's start does, never left starting.
    try {
      await _settle();
    } catch (error) {
      _failed(error);
    }
  }

  /// The user's devices or keys changed while this new device was being set up, which it can't be any more: it starts
  /// again as a new one, saying why until it's set up.
  Future<void> _startOverChanged() async {
    _listChanged = true;
    await _startOver();
  }

  /// Finish is left for the person, naming the devices the list leaves out.
  void _waitToFinish(List<String> leavingOut) {
    _setup = EngineState.settingUp(DeviceSetup.finishing([...leavingOut]..sort()));
    _set(EngineState.newDevice);
  }

  /// The person saved starting over's recovery key: the new identity goes up in the place of the one it replaces, and
  /// only once the API took it is it confirmed; the record lets go of it then. A refusal or a lost answer throws, the
  /// key still shown, and the same bytes go next time. Another identity there meanwhile (409) can't be replaced by
  /// this one, made for the one before: the installation starts again as a new device (Ruling 26), which its state
  /// says once the key's page goes (review 27's M3).
  Future<void> _resetSaved() async {
    final made = _made;
    final replaces = _replaces;
    if (made == null || replaces == null) return;
    final bool published;
    try {
      published = await publishIdentity(this, made, replaces: replaces);
    } on duvet.DuvetUpdateRequiredException catch (error) {
      _made = null;
      _setup = const EngineState.settingUp(DeviceSetup.reset, finishing: true);
      return _set(EngineState.update(error.minimum));
    }
    _made = null;
    _setup = null;
    _replaces = null;
    await store.write(keptReset, null).catchError((Object error) => debugPrint("e2e: the record's start over: $error"));
    if (!published) return _startOverChanged();
    _listChanged = false;
    _set(EngineState.starting);
    try {
      await _settle();
    } catch (error) {
      _failed(error);
    }
  }

  /// This device holds the identity the API serves, and the API's list doesn't name it yet.
  Future<bool> _firstListWaits() async {
    final served = await servedIdentity(this);
    return served != null && firstListWaits(served, await coreStatus(host), store);
  }

  /// Conversations' work, only while this device is ready: a client too old for it waits for its update.
  Future<void> _whenReady(Future<void> Function() work) async {
    if (_state.value.stage != EngineStage.ready) return;
    try {
      await work();
    } on duvet.DuvetUpdateRequiredException catch (error) {
      _set(EngineState.update(error.minimum));
    }
  }

  /// The flows queued and not done yet: with none, the engine is quiet, which a catch-up's import waits for.
  var _queued = 0;

  /// Runs [work] once the flow before it ended (nothing once stopped, unless [evenStopped]). What it throws fails this
  /// call alone. The app's work puts the backup's pass off until a minute after it; the backup's own ([quiet]) doesn't.
  Future<void> _queue(Future<void> Function() work, {bool quiet = false, bool evenStopped = false}) {
    if (!quiet) _notQuiet();
    if (_queued++ == 0) _histories.busy();
    final run = _turn.then((_) async {
      if (!_stopped || evenStopped) await work();
    });
    final turn = _turn = run.catchError((Object error) => debugPrint("e2e: the engine's work failed: $error"));
    unawaited(
      turn.then((_) {
        if (--_queued == 0 && !_stopped) _histories.idle();
      }),
    );
    return run;
  }

  /// The engine has work: the backup's pass waits for a minute after it (none once stopped).
  void _notQuiet() {
    _untilQuiet?.call();
    _untilQuiet = _stopped
        ? null
        : clock.later(_quietBeforeBackup, () {
            _untilQuiet = null;
            _backups.quiet();
          });
  }

  /// The backup's work with the core (Task 33), in the turn without counting as the app's work: only while this device
  /// backs up, ready with no change of keys waiting for its upload, as the API takes no segment under the key that
  /// change made. Refused (`not_ready`) otherwise, or once the engine stopped.
  Future<void> _backingUp(Future<void> Function() work) async {
    var ran = false;
    await _queue(() async {
      final now = _state.value;
      if (now.stage != EngineStage.ready || now.rotating) return;
      ran = true;
      await work();
    }, quiet: true);
    if (!ran) throw CoreError('not_ready', message: "this device doesn't back up now");
  }

  /// Work an event asks for: what fails is logged, and goes again with the next event that asks for it.
  void _soon(Future<void> Function() work) => unawaited(_queue(work).catchError((Object _) {}));

  void _hear(duvet.GatewayEventPayload event) {
    if (_state.value.stage == EngineStage.ready) _groups.heard(event);
    switch (event) {
      case duvet.ReadyEvent():
        // A new gateway session: a start that failed goes again now, and the inbox and the conversations' queues may
        // have filled meanwhile.
        if (_retry case final retry?) {
          retry();
          _retry = null;
          _soon(_boot);
        } else if (_device != null) {
          _soon(_inbox);
          _soon(() => _whenReady(_groups.all));
          // What waits to be sent goes once the queues are applied («Enviar»).
          _soon(() => _whenReady(_sends.resendAll));
          // The packages for this device that came meanwhile, once its groups are as the queues have them.
          _soon(() => _whenReady(_histories.list));
        }
      case duvet.DeviceMessagePayloadEvent(:final data) when data.deviceId == _device:
        _soon(_inbox);
      case duvet.KeyPackagesLowPayloadEvent(:final data) when data.deviceId == _device:
        _soon(_keyPackages);
      // A shared history or a catch-up completed for this user: offered or imported once its key is here too.
      case duvet.HistoryShareCreatedEvent(:final data) when _state.value.stage == EngineStage.ready:
        _histories.heard(data);
      case duvet.DeviceRemovedEvent(:final data) when data.deviceId == _device:
        _soon(() async => _set(EngineState.removed));
      // Another device of the user's: its registration, then its listing, told once (Task 25), and never this one,
      // which its database names from the start's first steps, bound or not (review 25's M3).
      case duvet.DeviceAddedEvent(:final data):
        _soon(() async {
          await devices.noteDevices(store, [data]);
          if (data.id != _self && await addedToTell(store, data)) {
            _tell(DeviceNoticeKind.added, data);
          }
        });
      // The person's message made again goes under a new nonce, which only the engine knows it by (I1 of task 17's
      // review).
      case duvet.DMMessageCreatedEvent(:final data) when data.authorId == user:
        _sends.heard(data);
      // Another user's identity: whether they have a device may have changed, which their conversations tell the core.
      case duvet.IdentityUpdatedEvent(:final data) when data.userId != user:
        _soon(
          () => _whenReady(() async {
            // Observed as the API serves them now: a changed key leaves its notice (contacts.dart).
            await _observed([data.userId]);
            await _groups.identityChanged(data.userId);
          }),
        );
      // A conversation's owner handed on (they left): what it says goes by its new owner.
      case duvet.ConversationUpdatedEvent(:final data):
        _soon(() => _whenReady(() => _groups.changed(data.id)));
      case duvet.IdentityUpdatedEvent(:final data) when data.userId == user:
        // The user's own: another device changed the list or the keys, which may leave this one off it, or published
        // the identity this first device was to make, if it hasn't shown a key yet.
        _soon(() async {
          final now = _state.value;
          if (now.stage == EngineStage.ready) {
            // Its own list may now leave out a device that still has leaves: the groups say whether a commit is due to
            // take them out.
            _set(await _identity());
            await _released();
            await _whenReady(_groups.all);
          } else if (now.stage == EngineStage.firstDevice && now.recoveryKey == null) {
            await _stillFirst();
          }
        });
      default:
    }
  }

  /// Whether this device is still its user's first: the API serves no identity, or its own (an upload cut before its
  /// answer). Another's served, the user was set up elsewhere, and a key made here would open nothing: the device
  /// becomes a new one, by starting over when it made an identity the core can't undo (Ruling 26).
  Future<bool> _stillFirst() async {
    final served = await servedIdentity(this);
    if (served == null) return true;
    final status = await coreStatus(host);
    if (served.identityKey == status.identityKey) return true;
    if (status.hasIdentity) {
      await _startOver();
    } else {
      _set(EngineState.newDevice);
    }
    return false;
  }

  /// Step 5, with the inbox for a rotation's transfer this device may need first. A rotation of this device's whose key
  /// shows stays shown, as its saving or Later alone puts it away; one gone (another device's transfer replaced the
  /// identity) is forgotten.
  Future<EngineState> _identity() async {
    final state = await identityState(
      this,
      () => takeInbox(this, _tries, _failures, _relistedSeen, _histories.keyTaken),
    );
    if (!state.rotating) {
      _rotation = null;
      if (_relisted) {
        _relisted = false;
        await _keepRelisted();
      }
    }
    final shown = _rotation?.recoveryKey;
    if (shown != null) return EngineState.rotation(recoveryKey: shown);
    // One another device's keys made impossible, as the record says after a restart, is said at once.
    if (state.rotating && _relisted) return const EngineState.rotation(stuck: true, relisted: true);
    // A change found stuck this run stays said while the core keeps it: only another device's keys end it.
    return state.rotating && _state.value.stuck ? _state.value : state;
  }

  /// The inbox; once it brought a rotation's transfer, the own user observed, which may change what this device is.
  /// Then the approval frames it kept, for this device's role (approval.dart), and a hold the served list ends.
  Future<void> _inbox() async {
    if (await takeInbox(this, _tries, _failures, _relistedSeen, _histories.keyTaken)) _set(await _identity());
    await _takeApprovals();
    await _released();
  }

  /// The list of a device this one approved, up (the served list names it): this device's own changes go on, and the
  /// questions of the new devices that waited for it are asked (review 27's M5). Asked at its IDENTITY_UPDATE and at
  /// each round of the inbox, a READY's too, so a gateway down as it came holds nothing.
  Future<void> _released() async {
    if (!_approvals.holds()) return;
    if (await servedIdentity(this) case final served?) _approvals.listed(served);
    if (!_approvals.holds()) await _takeApprovals();
  }

  /// «Arranque»: the API's configuration, the user's database, this installation's device and the session bound to it.
  Future<void> _boot() async {
    try {
      final config = await api.config();
      // An API with no external sender makes no group (duvetchat/client#54): no encryption there, which this device's
      // start waits out as it does an API that answers no GET /api/e2e, trying again later.
      final sender = config.externalSender ?? (throw StateError('the API serves no external sender'));
      cutoverAt = config.cutoverAt;
      _groups.start(await _pin(sender));
      final opened = await host.open(user);
      if (opened.state != HostState.ready) return _closed(opened);
      // What a push's engine noted in the record while it held the core (contacts.dart), before anything here writes.
      await _contacts.reload();
      // The records of forgotten groups the core kept and this engine lost, before anything can bring a group back
      // (mobile#392): every way back runs after this start opened the core.
      await _groups.takeForgotten();
      _keysAgain = store.read(keysAgain) == true;
      _relisted = store.read(keptRelisted) == true;
      final (:status, :keys) = await ownDevice(this);
      final device = status.deviceId;
      _self = device;
      if (device == null) return _set(EngineState.removed);
      final bool bound;
      try {
        bound = await bindSession(this, device, keys);
      } catch (error) {
        if (!_refusedForGood(error)) rethrow;
        debugPrint('e2e: the API refused this device: $error');
        return _set(const EngineState.failed());
      }
      if (!bound) return _set(EngineState.removed);
      _device = device;
      // Kept so the next start identifies with it before the core opens: one the record can't keep still registers.
      await store.write(keptDevice, device).catchError((Object error) => debugPrint('e2e: the device: $error'));
      registered(device);
      _retries = 0;
      // An identity made before the app closed, still waiting for its upload: the same command gives it again, its
      // recovery key with it, from the person's tap as the first time (step 4). A start over's, as its record says, is
      // a new device's (Task 27), never a first device's that lost its race.
      if (status.waitingUpload == 'create_identity') {
        final replaces = _replaces = replacedByReset(store);
        if (replaces == null) return _set(const EngineState.firstDevice(finishing: true));
        _setup = const EngineState.settingUp(DeviceSetup.reset, finishing: true);
        return _set(EngineState.newDevice);
      }
      await _settle();
    } catch (error) {
      _failed(error);
    }
  }

  /// A start that failed: a client too old waits for its update; anything else goes again later.
  void _failed(Object error) {
    if (error is duvet.DuvetUpdateRequiredException) return _set(EngineState.update(error.minimum));
    debugPrint("e2e: the engine didn't start: $error");
    _later();
  }

  /// Steps 5 to 7: what the user's identity makes of this device, the inbox, then a listed device's conversations'
  /// queues, before its key packages, so a welcome waiting there takes its keys before key_packages lets them go; then
  /// the leaf renewals due («Lo periódico»), as every day after: a phone seldom runs a whole day.
  Future<void> _settle() async {
    final state = await _identity();
    // Set up here before the app closed, its first list not up: it goes up now, or waits for the person's Finish.
    if (state.stage == EngineStage.newDevice && await _firstListWaits()) return _listThisDevice(signOff: false);
    _set(state);
    await _inbox();
    if (_state.value.stage != EngineStage.ready) return;
    // Whom the person verified, looked at again: a change of theirs the record never took holds from the start (review
    // 28's Minor 5).
    await _observed(_contacts.verifiedUsers());
    await _whenReady(_groups.all);
    // What waits to be sent goes once the queues are applied, before anything new («Enviar»).
    try {
      await _whenReady(_sends.resendAll);
    } catch (error) {
      debugPrint('e2e: what waits to be sent waits for the next READY: $error');
    }
    // The packages for this device, once its groups are as the queues have them.
    try {
      await _whenReady(_histories.list);
    } catch (error) {
      debugPrint('e2e: the shared histories wait for the next READY: $error');
    }
    await _keyPackages();
    try {
      await _whenReady(_groups.renew);
    } catch (error) {
      debugPrint("e2e: the leaf renewals wait for tomorrow's: $error");
    }
    await _warnInactive();
    _daily ??= _everyDay();
    // A new device's restore starts now; the rest of the backup waits for the app to be quiet.
    _backups.wake();
  }

  /// The user's devices not seen in 45 days, each warned of once (decision 13): at start and every day after.
  Future<void> _warnInactive() async {
    if (_state.value.stage != EngineStage.ready) return;
    try {
      for (final device in await inactiveToTell(this)) {
        _tell(DeviceNoticeKind.inactive, device);
      }
    } catch (error) {
      debugPrint("e2e: the devices not seen lately wait for tomorrow's look: $error");
    }
  }

  /// Uploads the key packages: none while this device isn't on the list, which the API refuses.
  Future<void> _keyPackages() async {
    if (_state.value.stage == EngineStage.ready) await uploadKeyPackages(this);
  }

  void Function() _everyDay() => clock.later(_day, () {
    _daily = _everyDay();
    _soon(_keyPackages);
    _soon(() => _whenReady(_groups.renew));
    _soon(_warnInactive);
  });

  /// The API's external sender as this device pinned it (Ruling 32): the first one it saw, which the record keeps, and
  /// this session where the record can't (its storage full or refused), so a later start in it keeps it too; the
  /// record is asked again each time (M4 of the desktop's review). Another one served later is refused, said in the
  /// log, and the pinned one stays: groups under it are the only ones this device goes into.
  Future<String> _pin(String served) async {
    final recorded = switch (store.read(externalSender)) {
      final String key when key.isNotEmpty => key,
      _ => null,
    };
    final pinned = recorded ?? _sender ?? served;
    if (recorded == null) {
      await store.write(externalSender, pinned).catchError((Object error) => debugPrint('e2e: the pin: $error'));
    }
    _serverKeyChanged.value = pinned != served;
    if (pinned != served) {
      debugPrint(
        'e2e: the API serves another external sender than the one this device pinned: it stays the pinned one.',
      );
    }
    return _sender = pinned;
  }

  /// Whether the API serves another external sender than the one this device pinned (Ruling 32): said to the person
  /// (Notice.serverKeyChanged), never taken, as long as it's served (M2 of step 4's closing review).
  ValueListenable<bool> get serverKeyChanged => _serverKeyChanged;
  final _serverKeyChanged = ValueNotifier(false);

  /// The core didn't open: unsupported for good, a lost key until the person starts over, anything else again later.
  void _closed(Opened opened) {
    if (opened.state == HostState.unsupported) return _set(EngineState.unsupported);
    final lostKey = opened.state == HostState.failed && opened.reason == 'bad_key';
    _set(opened.state == HostState.locked ? EngineState.locked : EngineState.failed(lostKey: lostKey));
    if (!lostKey) _later();
  }

  /// The start goes again after a while, or at the next READY.
  void _later() {
    _retry?.call();
    final wait = _retryFirst * (1 << min(_retries++, 5));
    _retry = clock.later(wait < _retryMost ? wait : _retryMost, () {
      _retry = null;
      _soon(_boot);
    });
  }

  /// This installation as a new device (Ruling 26): its database destroyed with its key, then a new device registered,
  /// which this session binds to, and only then the old one's registration deleted, as deleting it ends its sessions.
  /// A device still on the list can't be deleted (409): another device of the user's takes it off.
  Future<void> _startOver() async {
    final old = (await api.devices()).where((device) => device.current).firstOrNull?.id;
    await host.destroy(user);
    _backups.forget();
    for (final key in deviceRecord) {
      await store.write(key, null).catchError((Object error) => debugPrint("e2e: the record's $key: $error"));
    }
    _contacts.forget();
    _made = null;
    _setup = null;
    _replaces = null;
    _approvals.stop();
    _device = null;
    _tries.clear();
    _groups.forget();
    _sends.stop();
    _histories.forget();
    _daily?.call();
    _daily = null;
    _set(EngineState.starting);
    await _boot();
    // Not before the session is bound to the new device: it would end with the old one.
    if (old == null || _device == null || old == _device) return;
    try {
      await api.deleteDevice(old);
    } on duvet.DuvetApiException catch (error) {
      if (error.statusCode != 404 && error.statusCode != 409) rethrow;
    }
  }
}
