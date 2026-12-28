import 'dart:async';

import 'package:duvet/data/favourites.dart';
import 'package:duvet/data/models.dart';
import 'package:duvet/data/recent_chats.dart';
import 'package:duvet/data/recent_chats.dart' as recent show previewOf;
import 'package:duvet/data/repository.dart';
import 'package:duvet/e2e/engine.dart'
    show
        BackupShown,
        ContactsShown,
        DeviceSetupActions,
        DevicesAlong,
        EngineStage,
        EngineState,
        HistoryOffer,
        KeyChange,
        KnownDevice,
        SafetyNumber,
        ScannedDevice,
        SharedHistory,
        ShownChange;
import 'package:duvet/e2e/members.dart' show sameUsers;
import 'package:duvet/e2e/sync.dart' show ConversationState;
import 'package:duvet_client/duvet.dart' as duvet show Device;
import 'package:duvet_client/duvet.dart' show Activity;
import 'package:flutter/foundation.dart';

import 'fake_voice.dart';

/// An in-memory [ChatRepository]: the shell's old sample data, and hooks for
/// tests to push what the gateway would.
/// A conversation's notice of a call [authorId] placed, which [others] joined, as the API keeps it: rang from
/// [startedAt], over [lasted] later.
CallEntry callIn(
  String conversationId,
  String id, {
  required String authorId,
  required String authorName,
  required DateTime startedAt,
  List<String> others = const [],
  Duration lasted = const Duration(seconds: 30),
}) => (
  conversationId: conversationId,
  notice: ChatMessage(
    id: id,
    authorId: authorId,
    authorName: authorName,
    content: '',
    createdAt: startedAt.add(lasted),
    call: CallNotice(participants: [authorId, ...others], startedAt: startedAt, endedAt: startedAt.add(lasted)),
  ),
);

class FakeRepository implements ChatRepository {
  // UUID-shaped, as mentions are written.
  static const me = Profile(id: '0a0a0a0a-0000-4000-8000-000000000001', username: 'gaby', alias: 'Gaby');
  static const maya = '0a0a0a0a-0000-4000-8000-000000000002';
  static const leo = '0a0a0a0a-0000-4000-8000-000000000003';

  static const party = CustomEmoji(
    id: '0e0e0e0e-0000-4000-8000-000000000001',
    name: 'party',
    url: 'https://example.invalid/party.png',
    spaceId: 's-guild',
  );
  static const ghostWave = DefaultStickerArt(
    id: 'ghost/wave',
    name: 'Ghost waving',
    packName: 'Duvet ghost',
    tags: ['hi', 'bye'],
    animated: (
      light: 'https://example.invalid/stickers/ghost/wave/light.webp',
      dark: 'https://example.invalid/stickers/ghost/wave/dark.webp',
    ),
    still: (
      light: 'https://example.invalid/stickers/ghost/wave/light.still.webp',
      dark: 'https://example.invalid/stickers/ghost/wave/dark.still.webp',
    ),
  );

  /// The default stickers [stickers] lists before the Spaces'.
  List<Sticker> defaultStickers = [Sticker.defaultOne(ghostWave)];

  static const wave = Sticker(
    id: '05050505-0000-4000-8000-000000000001',
    name: 'wave',
    attachmentId: '05050505-0000-4000-8000-0000000000aa',
    url: 'https://example.invalid/wave.png',
    spaceId: 's-guild',
  );
  static const everyone = [
    Member(userId: '0a0a0a0a-0000-4000-8000-000000000001', username: 'gaby', alias: 'Gaby'),
    Member(userId: maya, username: 'maya', alias: 'Maya'),
    Member(userId: leo, username: 'leo'),
  ];

  final bool signedIn;
  final String password;
  FakeRepository({this.signedIn = true, this.password = 'secret'});

  @override
  final ValueNotifier<Profile?> profile = ValueNotifier(null);
  @override
  final ValueNotifier<List<Space>> spaces = ValueNotifier(const []);
  @override
  final ValueNotifier<List<ConversationSummary>> conversations = ValueNotifier(const []);
  @override
  final ValueNotifier<Set<String>> unread = ValueNotifier(const {});
  @override
  final ValueNotifier<Set<String>> collapsedCategories = ValueNotifier(const {});

  @override
  final ValueNotifier<Set<String>> pinnedChats = ValueNotifier(const {});

  @override
  void setChatPinned(String key, bool pinned) => pinnedChats.value = {
    for (final k in pinnedChats.value)
      if (k != key) k,
    if (pinned) key,
  };

  @override
  void setCategoryCollapsed(String categoryId, bool collapsed) => collapsedCategories.value = {
    for (final id in collapsedCategories.value)
      if (id != categoryId) id,
    if (collapsed) categoryId,
  };
  final recentChats = RecentChats(MemoryRecentChatsStore());
  @override
  ValueListenable<List<RecentChat>> get recents => recentChats.chats;
  @override
  final ValueNotifier<LiveStatus> status = ValueNotifier(LiveStatus.offline);

  /// The gateway's voice side: tests push its events and read what went out.
  @override
  final FakeVoiceSignaling voiceSignaling = FakeVoiceSignaling();
  @override
  final ValueNotifier<Map<String, ChatMessage>> latest = ValueNotifier(const {});
  @override
  final ValueNotifier<Map<String, List<TypingUser>>> typingNow = ValueNotifier(const {});
  @override
  final ValueNotifier<Map<String, int>> mentions = ValueNotifier(const {});

  @override
  final ValueNotifier<Map<String, NotificationLevel>> notificationLevels = ValueNotifier(const {});

  /// The user's favourites: not known, as with an API from before them, until a test loads a list ([haveFavourites]).
  @override
  final Favourites favourites = Favourites();

  void haveFavourites(List<Favourite> list) => favourites.loaded(favourites.asked(), list);

  /// The favourites' changes made in the app, as `add <kind> <target>`; and what refuses the next one, while set.
  final favouriteChanges = <String>[];
  Object? favouriteRefusal;

  @override
  Future<void> setFavourite(Favourite favourite, {required bool add}) => favourites.change(
    favourite,
    add: add,
    send: () async {
      favouriteChanges.add('${add ? 'add' : 'remove'} ${favourite.kind.name} ${favourite.target}');
      if (favouriteRefusal case final refusal?) {
        favouriteRefusal = null;
        throw refusal;
      }
      return null;
    },
  );

  /// Each Space's default, as its owner set it: only mentions when it isn't here.
  final spaceDefaults = <String, NotificationLevel>{};

  /// The levels chosen in the app, as `<target ID> <kind> <level, or default>`.
  final levelChoices = <String>[];

  @override
  NotificationLevel spaceLevel(String spaceId) => notificationLevels.value[spaceId] ?? spaceDefault(spaceId);

  @override
  NotificationLevel spaceDefault(String spaceId) => spaceDefaults[spaceId] ?? NotificationLevel.mentions;

  @override
  NotificationLevel roomLevel(String roomId) =>
      notificationLevels.value[roomId] ??
      switch (spaces.value.where((s) => s.rooms.any((r) => r.id == roomId)).firstOrNull) {
        final space? => spaceLevel(space.id),
        null => NotificationLevel.mentions,
      };

  @override
  NotificationLevel conversationLevel(String conversationId) =>
      notificationLevels.value[conversationId] ?? NotificationLevel.all;

  @override
  bool quiet(String chatId) =>
      (spaces.value.any((s) => s.rooms.any((r) => r.id == chatId)) ? roomLevel(chatId) : conversationLevel(chatId)) ==
      NotificationLevel.nothing;

  /// The FIDs the app registered, in order, and how many times it deleted its registration; and how many of the
  /// next registrations fail.
  final pushRegistrations = <String>[];
  int pushDeletes = 0;
  int pushRegistrationFailures = 0;

  @override
  Future<void> setPushRegistration(String fid) async {
    if (pushRegistrationFailures > 0) {
      pushRegistrationFailures--;
      throw Exception('the API is unreachable');
    }
    pushRegistrations.add(fid);
  }

  @override
  Future<void> deletePushRegistration() async => pushDeletes++;

  @override
  Future<void> setNotificationLevel(String targetId, NotificationTarget target, NotificationLevel? level) async {
    levelChoices.add('$targetId ${target.name} ${level?.name ?? 'default'}');
    // As the server's NOTIFICATION_SETTINGS_UPDATE would.
    notificationLevels.value = level == null
        ? ({...notificationLevels.value}..remove(targetId))
        : {...notificationLevels.value, targetId: level};
  }

  @override
  final ValueNotifier<List<MentionNotice>> mentionNotices = ValueNotifier(const []);

  @override
  void dismissMentionNotice(String messageId) =>
      mentionNotices.value = [...mentionNotices.value.where((n) => n.messageId != messageId)];

  /// The chat on screen, as its screen says it.
  ({String chatId, String? threadOf})? onScreen;

  @override
  void chatShown(ChatTarget target, {String? threadOf, bool opened = true}) {
    onScreen = (chatId: target.id, threadOf: threadOf);
    if (opened && threadOf == null) {
      mentionNotices.value = [...mentionNotices.value.where((n) => n.target != target)];
    }
  }

  @override
  void chatHidden(ChatTarget target, {String? threadOf}) {
    if (onScreen == (chatId: target.id, threadOf: threadOf)) onScreen = null;
  }

  @override
  final drafts = <String, ChatDraft>{};
  final lastRead = <String, String>{};
  final _resumed = StreamController<void>.broadcast();
  final edits = <(String, String)>[];

  /// What an edit is refused with, while a test sets it: nothing of it is made.
  Object? editRefusal;
  final deletes = <String>[];
  final reactions = <(String, String, bool)>[];

  /// Fails sends while set.
  bool failSends = false;

  /// The server refuses files as too large while set.
  bool tooLarge = false;

  /// The upload limit [uploadLimit] answers.
  int? limit;
  bool cancelled = false;

  /// Reports the last upload's progress, as the client would.
  void Function(double progress)? lastUpload;
  final voiceNotes = <(List<int>, String)>[];

  /// Each voice note's waveform and length as they were sent (an encrypted conversation's convention).
  final voiceWaveforms = <List<int>?>[];
  final voiceLengths = <Duration?>[];
  final recordings = <ChatTarget>[];
  final joined = <String>[];
  final invites = <String, InvitePreview>{};

  @override
  Future<ChatMessage> sendVoiceNote(
    ChatTarget target,
    List<int> audio, {
    required String nonce,
    String format = 'ogg',
    List<int>? waveform,
    Duration? length,
  }) async {
    voiceNotes.add((audio, format));
    voiceWaveforms.add(waveform);
    voiceLengths.add(length);
    return ChatMessage(
      id: 'voice-${voiceNotes.length}',
      authorId: me.id,
      authorName: me.displayName,
      content: '',
      createdAt: DateTime(2026, 10, 23, 9, 30),
      nonce: nonce,
      isVoice: true,
      attachments: [
        MessageAttachment(
          id: 'v${voiceNotes.length}',
          filename: 'voice-note.$format',
          contentType: 'audio/$format',
          url: 'https://example.invalid/voice.$format',
        ),
      ],
    );
  }

  @override
  Future<void> sendRecording(ChatTarget target) async => recordings.add(target);

  /// Set, [uploadLimit] answers once it completes.
  Completer<void>? holdUploadLimit;

  @override
  Future<int?> uploadLimit() async {
    await holdUploadLimit?.future;
    return limit;
  }

  final searches = <SearchQuery>[];
  final pinned = <String, List<ChatMessage>>{};
  final pinChanges = <(String, bool)>[];
  final threads = <String, List<ChatMessage>>{};

  /// How many hits a page of [search] holds; the API's is 25.
  int searchPageSize = 25;

  @override
  Future<SearchPage> search(SearchQuery query) async {
    searches.add(query);
    final q = query.text.toLowerCase();
    final all = [
      for (final MapEntry(:key, :value) in history.entries)
        if ((query.conversationId == null || query.conversationId == key) &&
            (query.roomIds.isEmpty || query.roomIds.contains(key)) &&
            (query.spaceId == null || key.startsWith('r-')) &&
            !(query.spaceId == null && query.conversationId == null))
          for (final m in value.reversed)
            if (m.content.toLowerCase().contains(q) &&
                (query.authorIds.isEmpty || query.authorIds.contains(m.authorId)) &&
                (query.pinned == null || m.pinned == query.pinned))
              SearchHit(
                target: key.startsWith('c-') ? ConversationTarget(key) : RoomTarget(spaceId: 's-guild', roomId: key),
                message: m,
              ),
    ];
    final from = query.cursor == null ? 0 : all.indexWhere((h) => h.message.id == query.cursor) + 1;
    final hits = all.skip(from).take(searchPageSize).toList();
    return (hits: hits, total: all.length, next: hits.isEmpty ? null : query.from(cursor: hits.last.message.id));
  }

  /// The calls the API keeps, the newest first; [callsFail] makes the next [calls] fail.
  List<CallEntry> callHistory = [];
  bool callsFail = false;

  /// Each [calls] asked, by its `before`.
  final callsAsked = <String?>[];

  @override
  Future<List<CallEntry>> calls({String? before}) async {
    callsAsked.add(before);
    if (callsFail) {
      callsFail = false;
      throw Exception('offline');
    }
    final at = before == null ? 0 : callHistory.indexWhere((c) => c.notice.id == before) + 1;
    return callHistory.skip(at).take(callsPage).toList();
  }

  @override
  Future<List<ChatMessage>> pins(ChatTarget target) async => [...?pinned[target.id]];

  @override
  Future<void> pin(ChatTarget target, String messageId, {required bool pinned}) async =>
      pinChanges.add((messageId, pinned));

  @override
  Future<List<ChatMessage>> thread(ChatTarget target, String messageId) async => [...?threads[messageId]];

  @override
  List<Member> people = everyone;

  final created = <(String, String?, String?)>[];
  final left = <String>[];
  final invitesMade = <(String, Duration?)>[];

  @override
  Future<String> createSpace(String name, {String? description, String? iconPath}) async {
    created.add((name, description, iconPath));
    _refuse('createSpace');
    return 's-new';
  }

  final deletedSpaces = <String>[];

  @override
  Future<void> deleteSpace(String spaceId) async {
    deletedSpaces.add(spaceId);
    spaces.value = spaces.value.where((s) => s.id != spaceId).toList();
  }

  @override
  Future<void> leaveSpace(String spaceId) async {
    left.add(spaceId);
    spaces.value = spaces.value.where((s) => s.id != spaceId).toList();
  }

  /// How many invites fail before one works.
  int inviteFailures = 0;

  /// While set, new invites wait for it: a link on its way.
  Completer<void>? holdInvites;

  @override
  Future<String> createInvite(String spaceId, String roomId, {Duration? maxAge}) async {
    invitesMade.add((roomId, maxAge));
    await holdInvites?.future;
    if (inviteFailures > 0) {
      inviteFailures--;
      throw const ActionFailed('You can’t invite people to #general');
    }
    return 'https://duvet.chat/invite?code=k7Qe2m';
  }

  @override
  void markSpaceRead(String spaceId) {
    final rooms = {for (final s in spaces.value.where((s) => s.id == spaceId)) ...s.rooms.map((r) => r.id)};
    unread.value = unread.value.difference(rooms);
  }

  @override
  final ValueNotifier<Friends> friends = ValueNotifier(Friends.none);
  final friendCalls = <String>[];
  Friends friendsOnServer = Friends.none;
  final roleTags = <String, List<RoleTag>>{};
  final conversationCalls = <String>[];

  @override
  Future<void> loadFriends() async {
    await Future<void>.value();
    friends.value = friendsOnServer;
  }

  @override
  Future<void> sendFriendRequest(String userId) async {
    if (friendRequestRefused != null) throw ActionFailed(friendRequestRefused!);
    friendCalls.add('send $userId');
  }

  /// Why the server refuses a friend request, if it does.
  String? friendRequestRefused;

  @override
  Future<void> acceptFriendRequest(String requestId) async => friendCalls.add('accept $requestId');

  @override
  Future<void> rejectFriendRequest(String requestId) async => friendCalls.add('reject $requestId');

  @override
  Future<void> unfriend(String userId) async => friendCalls.add('unfriend $userId');

  @override
  List<RoleTag> rolesOf(String spaceId, String userId) => roleTags[userId] ?? const [];

  /// Who's in each Space, by its ID.
  final spaceMembers = <String, Set<String>>{};

  @override
  bool isMember(String spaceId, String userId) => spaceMembers[spaceId]?.contains(userId) ?? false;

  /// Why the server refuses to make or change a group, if it does.
  String? conversationRefused;

  @override
  Future<ConversationSummary> createGroup(String name, List<String> userIds) async {
    if (conversationRefused != null) throw ActionFailed(conversationRefused!);
    conversationCalls.add('group $name ${userIds.join(',')}');
    const group = ConversationSummary(id: 'c-new', title: 'New group', isGroup: true, memberCount: 3);
    conversations.value = [group, ...conversations.value];
    return group;
  }

  @override
  Future<void> renameConversation(String conversationId, String name) async =>
      conversationCalls.add('rename $conversationId $name');

  @override
  Future<void> addToConversation(String conversationId, String userId) async {
    if (conversationRefused != null) throw ActionFailed(conversationRefused!);
    conversationCalls.add('add $conversationId $userId');
  }

  @override
  Future<void> removeFromConversation(String conversationId, String userId) async =>
      conversationCalls.add('remove $conversationId $userId');

  @override
  Future<void> leaveConversation(String conversationId) async {
    conversationCalls.add('leave $conversationId');
    conversations.value = conversations.value.where((c) => c.id != conversationId).toList();
  }

  final account = <String>[];
  List<MyFile> files = [];
  StorageInfo usage = const StorageInfo(used: 0, max: 5 * 1024 * 1024 * 1024);

  /// Why the server refuses a sign-up, if it does.
  String? signUpRefused;

  @override
  Future<void> signUp({
    required String username,
    required String email,
    required String password,
    String? alias,
  }) async {
    if (signUpRefused != null) throw ActionFailed(signUpRefused!);
    account.add(['signup', username, email, ?alias].join(' '));
    _seed();
    profile.value = Profile(id: me.id, username: username, alias: alias, emailVerified: false);
  }

  @override
  Future<void> sendVerificationEmail() async => account.add('send verification');

  /// What [sendResetPasswordEmail] fails with, when set.
  String? resetPasswordRefused;

  @override
  Future<void> sendResetPasswordEmail() async {
    if (resetPasswordRefused != null) throw ActionFailed(resetPasswordRefused!);
    account.add('send reset password');
  }

  @override
  Future<void> verifyEmail(String token) async {
    account.add('verify $token');
    if (profile.value case final p?) {
      profile.value = Profile(id: p.id, username: p.username, alias: p.alias, emailVerified: true);
    }
  }

  @override
  Future<void> forgotPassword(String email) async {
    if (!email.contains('@')) throw Exception('no account');
    account.add('forgot $email');
  }

  /// Why the server refuses a new password, if it does.
  String? newPasswordRefused;

  @override
  Future<void> resetPassword(String token, String password) async {
    if (newPasswordRefused != null) throw ActionFailed(newPasswordRefused!);
    account.add('reset $token');
  }

  @override
  Future<void> sendChangeEmail(String email) async => account.add('change-send $email');

  @override
  Future<void> changeEmail(String token, String email) async => account.add('change $token $email');

  /// What the next deletions throw, in turn ([AccountOwnsPlaces], [ActionFailed]); with none left, the account goes.
  final deletionRefusals = <Object>[];

  /// Completes a deletion when set; otherwise it answers at once.
  Completer<void>? holdDeletion;

  @override
  Future<void> deleteAccount(String password) async {
    account.add('delete-account $password');
    await holdDeletion?.future;
    if (deletionRefusals.isNotEmpty) throw deletionRefusals.removeAt(0);
    await endSession();
  }

  /// Why the server refuses a profile change or a picture, if it does.
  String? profileRefused;
  String? pictureRefused;

  @override
  Future<void> updateProfile({required String alias, String? bio, String? username}) async {
    if (profileRefused != null) throw ActionFailed(profileRefused!);
    account.add('alias $alias');
    if (bio != null) account.add('bio $bio');
    if (username != null) account.add('username $username');
    final p = profile.value!;
    profile.value = Profile(
      id: p.id,
      username: username ?? p.username,
      alias: alias.isEmpty ? null : alias,
      bio: bio == null ? p.bio : (bio.trim().isEmpty ? null : bio.trim()),
      status: p.status,
    );
  }

  /// Why the server refuses a status, if it does.
  String? statusRefused;

  /// Completes status changes when set; otherwise they answer at once.
  Completer<void>? holdStatus;

  @override
  Future<void> setStatus(Presence status) async {
    account.add('status ${status.name}');
    await holdStatus?.future;
    if (statusRefused != null) throw ActionFailed(statusRefused!);
    profile.value = profile.value!.withStatus(status);
  }

  @override
  Future<void> setCustomStatus(CustomStatus? status) async {
    account.add('custom status ${status?.emoji ?? ''} ${status?.text ?? ''}'.trim());
    _refuse('setCustomStatus');
    final p = profile.value!;
    profile.value = Profile(
      id: p.id,
      username: p.username,
      alias: p.alias,
      avatarUrl: p.avatarUrl,
      bannerUrl: p.bannerUrl,
      bio: p.bio,
      emailVerified: p.emailVerified,
      status: p.status,
      flags: p.flags,
      customStatus: status,
    );
  }

  @override
  Future<void> uploadProfileImage(ProfileImage kind, String path, {void Function(double progress)? onProgress}) async {
    await _upload(onProgress);
    if (pictureRefused != null) throw ActionFailed(pictureRefused!);
    account.add('${kind.name} $path');
  }

  @override
  Future<void> removeProfileImage(ProfileImage kind) async {
    if (pictureRefused != null) throw ActionFailed(pictureRefused!);
    account.add('remove ${kind.name}');
    final p = profile.value!;
    profile.value = Profile(
      id: p.id,
      username: p.username,
      alias: p.alias,
      avatarUrl: kind == ProfileImage.avatar ? null : p.avatarUrl,
      bannerUrl: kind == ProfileImage.banner ? null : p.bannerUrl,
      bio: p.bio,
      emailVerified: p.emailVerified,
      status: p.status,
    );
  }

  /// Held, an upload waits on it, its progress in [lastUpload].
  Completer<void>? holdUploads;

  Future<void> _upload(void Function(double progress)? onProgress) async {
    if (onProgress == null) return;
    onProgress(0);
    lastUpload = onProgress;
    await holdUploads?.future;
  }

  /// Where each of [files] is, by its ID: a bucket's ID, or the default storage's when it isn't here.
  final fileStorage = <String, String>{};

  @override
  Future<List<MyFile>> myFiles({String? bucket}) async => [
    for (final f in files)
      if (bucket == null || (fileStorage[f.id] ?? defaultStorage) == bucket) f,
  ];

  @override
  Future<void> deleteMyFile(String id) async {
    account.add('delete $id');
    files.removeWhere((f) => f.id == id);
  }

  @override
  Future<void> deleteAllMyFiles() async {
    account.add('delete all');
    _refuse('deleteAllMyFiles');
    files = [];
  }

  @override
  Future<StorageInfo> storage() async => usage;

  StorageInfo _withBuckets(List<Bucket> buckets) =>
      StorageInfo(used: usage.used, max: usage.max, uploadLimit: usage.uploadLimit, buckets: buckets);

  @override
  Future<void> createMyBucket(BucketDraft draft) async {
    account.add('bucket+ ${draft.name} ${_limits(draft)}');
    _refuse('createMyBucket');
    usage = _withBuckets([
      ...usage.buckets,
      Bucket(
        id: 'b-${draft.name}',
        name: draft.name,
        region: draft.region,
        endpoint: draft.endpoint,
        bucketName: draft.bucketName,
        accessKey: draft.accessKey,
        pathStyle: draft.pathStyle,
        max: draft.max,
        uploadLimit: draft.uploadLimit,
      ),
    ]);
  }

  @override
  Future<void> updateMyBucket(String bucketId, BucketDraft draft) async {
    account.add('bucket* $bucketId ${draft.name} ${_limits(draft)}');
    _refuse('updateMyBucket');
    usage = _withBuckets([
      for (final b in usage.buckets)
        b.id != bucketId
            ? b
            : Bucket(
                id: b.id,
                name: draft.name,
                region: draft.region,
                endpoint: draft.endpoint,
                bucketName: draft.bucketName,
                accessKey: draft.accessKey,
                pathStyle: draft.pathStyle,
                active: b.active,
                used: b.used,
                max: draft.max,
                uploadLimit: draft.uploadLimit,
              ),
    ]);
  }

  @override
  Future<void> deleteMyBucket(String bucketId, {bool deleteFiles = false}) async {
    account.add('bucket- $bucketId${deleteFiles ? ' with files' : ''}');
    _refuse('deleteMyBucket');
    final held = files.where((f) => fileStorage[f.id] == bucketId).length;
    // The API's 409 while it holds files.
    if (held > 0 && !deleteFiles) throw BucketHasFiles(held);
    files.removeWhere((f) => fileStorage[f.id] == bucketId);
    usage = _withBuckets([...usage.buckets.where((b) => b.id != bucketId)]);
  }

  @override
  Future<void> setMyBucketActive(String bucketId, bool active) async {
    account.add('bucket ${active ? 'on' : 'off'} $bucketId');
    _refuse('setMyBucketActive');
    // One active at most, as the API keeps it.
    usage = _withBuckets([
      for (final b in usage.buckets)
        Bucket(
          id: b.id,
          name: b.name,
          region: b.region,
          endpoint: b.endpoint,
          bucketName: b.bucketName,
          accessKey: b.accessKey,
          pathStyle: b.pathStyle,
          active: b.id == bucketId ? active : (!active && b.active),
          used: b.used,
          max: b.max,
          uploadLimit: b.uploadLimit,
        ),
    ]);
  }

  // Storage transfers: what the routes were asked, in order, and what's known of each, by ID.
  final transferCalls = <String>[];
  @override
  final ValueNotifier<Map<String, StorageTransfer>> transfers = ValueNotifier(const {});
  final _transferEnded = StreamController<StorageTransfer>.broadcast();

  @override
  Stream<StorageTransfer> get transferEnded => _transferEnded.stream;

  /// A start refused as the API refuses one whose files don't fit.
  NotEnoughRoom? noRoom;

  /// The files that didn't move, by transfer.
  final failedFiles = <String, List<TransferFile>>{};

  /// A state of a transfer, as the repository keeps it: from a list, a start, or the gateway's update ([live]).
  void transferUpdate(StorageTransfer t, {bool live = true}) {
    final prev = transfers.value[t.id];
    if (prev != null && !t.isNoOlderThan(prev)) return;
    transfers.value = {...transfers.value, t.id: t};
    if (!t.active && (prev?.active ?? live)) _transferEnded.add(t);
  }

  @override
  Future<void> loadTransfers({String? spaceId}) async => transferCalls.add('load ${spaceId ?? 'mine'}');

  @override
  Future<void> refreshTransfers({String? spaceId}) async {}

  @override
  Future<StorageTransfer> startTransfer({
    String? spaceId,
    required String source,
    required String target,
    List<String>? ids,
    List<FileKind>? kinds,
    bool keepSource = false,
  }) async {
    transferCalls.add(
      'start ${spaceId ?? 'mine'} $source>$target ids=${ids?.join(',')} kinds=${kinds?.map((k) => k.name).join(',')}'
      '${keepSource ? ' keep' : ''}',
    );
    if (noRoom case final refused?) throw refused;
    _refuse('startTransfer');
    final t = StorageTransfer(
      id: 't-${transferCalls.length}',
      ownerId: spaceId ?? me.id,
      startedBy: me.id,
      sourceBucketId: source == defaultStorage ? null : source,
      targetBucketId: target == defaultStorage ? null : target,
      totalFiles: ids?.length ?? 0,
    );
    transferUpdate(t, live: false);
    return t;
  }

  @override
  Future<void> cancelTransfer(StorageTransfer transfer) async {
    transferCalls.add('cancel ${transfer.id}');
    _refuse('cancelTransfer');
  }

  @override
  Future<List<TransferFile>> failedTransferFiles(StorageTransfer transfer, {String? after}) async {
    final all = failedFiles[transfer.id] ?? const <TransferFile>[];
    final from = after == null ? 0 : all.indexWhere((f) => f.id == after) + 1;
    return all.skip(from).take(failedFilesPage).toList();
  }

  // Running a Space: what the admin screens did, in order.
  final admin = <String>[];

  /// Why the server refuses a call, by the method's name, as the real
  /// repository says it (the API's reason).
  final refusals = <String, String>{};
  void _refuse(String call) {
    if (refusals[call] case final why?) throw ActionFailed(why);
  }

  int spacePerms = Perm.all;
  bool spaceOwner = true;
  final adminRoomList = <String, List<AdminRoom>>{};
  final roleList = <String, List<SpaceRole>>{};
  final roleHolders = <String, Set<String>>{};
  final overwriteList = <String, List<RoomOverwrite>>{};
  List<SpaceInvite> inviteList = [];
  final assetList = <AssetKind, List<SpaceAsset>>{AssetKind.emoji: [], AssetKind.sticker: []};
  List<SpaceWebhook> webhookList = [];
  SpaceStorage storageOfSpace = const SpaceStorage(used: 0);

  /// Rooms the user can't invite to.
  final noInvites = <String>{};

  /// Voice rooms the user can't join, or can't speak in.
  final noJoin = <String>{};
  final noSpeak = <String>{};

  /// Permissions the user lacks in a room, by room ID.
  final deniedInRoom = <String, int>{};

  /// What [spaceProfile] says of ManageChannels in some room.
  bool managesRooms = false;

  /// The Space's locale, as [updateSpace] leaves it.
  String? spaceLocale;

  @override
  bool canInRoom(String spaceId, String roomId, int bit) => switch (bit) {
    _ when (deniedInRoom[roomId] ?? 0) & bit != 0 => false,
    Perm.createInvites => !noInvites.contains(roomId),
    Perm.joinVoice => !noJoin.contains(roomId),
    Perm.speakInVoice => !noSpeak.contains(roomId),
    _ => true,
  };

  @override
  SpaceProfile? spaceProfile(String spaceId) {
    final space = spaces.value.where((s) => s.id == spaceId).firstOrNull;
    if (space == null) return null;
    return SpaceProfile(
      id: space.id,
      name: space.name,
      iconUrl: space.iconUrl,
      bannerUrl: space.bannerUrl,
      locale: spaceLocale,
      memberCount: everyone.length,
      owner: spaceOwner,
      perms: spacePerms,
      managesRooms: managesRooms,
    );
  }

  @override
  Future<void> updateSpace(
    String spaceId, {
    String? name,
    String? description,
    String? locale,
    String? iconPath,
    String? bannerPath,
    bool removeBanner = false,
    bool removeIcon = false,
    NotificationLevel? defaultNotifications,
    void Function(double progress)? onProgress,
  }) async {
    if (iconPath != null || bannerPath != null) await _upload(onProgress);
    if (locale != null) spaceLocale = locale;
    if (defaultNotifications != null) spaceDefaults[spaceId] = defaultNotifications;
    admin.add(
      'space ${[if (name != null) 'name=$name', if (description != null) 'about=$description', if (locale != null) 'locale=$locale', if (iconPath != null) 'icon=$iconPath', if (removeIcon && iconPath == null) 'icon=none', if (bannerPath != null) 'banner=$bannerPath', if (removeBanner && bannerPath == null) 'banner=none', if (defaultNotifications != null) 'notifications=${defaultNotifications.name}'].join(' ')}',
    );
    if (name != null || iconPath != null || bannerPath != null || removeBanner || removeIcon) {
      spaces.value = [
        for (final s in spaces.value)
          s.id == spaceId
              ? Space(
                  id: s.id,
                  name: name ?? s.name,
                  iconUrl: iconPath != null
                      ? 'https://example.invalid/icon.png'
                      : removeIcon
                      ? null
                      : s.iconUrl,
                  sections: s.sections,
                  onlineCount: s.onlineCount,
                  ownerId: s.ownerId,
                  // As SPACE_UPDATE brings it: an uploaded banner, or none.
                  bannerUrl: bannerPath != null
                      ? 'https://example.invalid/banner.png'
                      : removeBanner
                      ? null
                      : s.bannerUrl,
                )
              : s,
      ];
    }
  }

  @override
  List<AdminRoom> adminRooms(String spaceId) => adminRoomList[spaceId] ??= [
    for (final section in spaces.value.where((s) => s.id == spaceId).firstOrNull?.sections ?? const <RoomSection>[])
      for (final r in section.rooms)
        AdminRoom(
          id: r.id,
          name: r.name,
          kind: r.kind == RoomKind.voice ? AdminRoomKind.voice : AdminRoomKind.text,
          position: r.position,
          description: r.description,
        ),
  ];

  /// [roomId] in the Spaces as [change] leaves it (null: gone), as the
  /// gateway's ROOM_UPDATE or ROOM_DELETE would: the chat reads its room there.
  void _editRoom(String spaceId, String roomId, Room? Function(Room room) change) => spaces.value = [
    for (final s in spaces.value)
      s.id != spaceId
          ? s
          : Space(
              id: s.id,
              name: s.name,
              iconUrl: s.iconUrl,
              onlineCount: s.onlineCount,
              bannerUrl: s.bannerUrl,
              ownerId: s.ownerId,
              sections: [
                for (final section in s.sections)
                  RoomSection(
                    id: section.id,
                    name: section.name,
                    rooms: [
                      for (final r in section.rooms)
                        if (r.id != roomId) r else ?change(r),
                    ],
                  ),
              ],
            ),
  ];

  @override
  Future<void> createRoom(String spaceId, String name, AdminRoomKind kind, {String? parentId}) async {
    admin.add('room+ $name ${kind.name}');
    final rooms = adminRooms(spaceId);
    rooms.add(AdminRoom(id: 'r-$name', name: name, kind: kind, parentId: parentId, position: rooms.length));
  }

  @override
  Future<void> renameRoom(String spaceId, String roomId, String name) async {
    admin.add('room~ $roomId $name');
    final rooms = adminRooms(spaceId);
    final i = rooms.indexWhere((r) => r.id == roomId);
    rooms[i] = AdminRoom(
      id: roomId,
      name: name,
      kind: rooms[i].kind,
      parentId: rooms[i].parentId,
      position: rooms[i].position,
      description: rooms[i].description,
    );
    _editRoom(
      spaceId,
      roomId,
      (r) => Room(
        id: r.id,
        spaceId: r.spaceId,
        name: name,
        kind: r.kind,
        position: r.position,
        description: r.description,
      ),
    );
  }

  @override
  Future<void> setRoomDescription(String spaceId, String roomId, String? description) async {
    final text = description == null || description.trim().isEmpty ? null : description.trim();
    admin.add('room¶ $roomId ${text ?? '-'}');
    final rooms = adminRooms(spaceId);
    final i = rooms.indexWhere((r) => r.id == roomId);
    rooms[i] = AdminRoom(
      id: roomId,
      name: rooms[i].name,
      kind: rooms[i].kind,
      parentId: rooms[i].parentId,
      position: rooms[i].position,
      description: text,
    );
    _editRoom(
      spaceId,
      roomId,
      (r) => Room(id: r.id, spaceId: r.spaceId, name: r.name, kind: r.kind, position: r.position, description: text),
    );
  }

  @override
  Future<void> deleteRoom(String spaceId, String roomId) async {
    admin.add('room- $roomId');
    adminRooms(spaceId).removeWhere((r) => r.id == roomId);
    _editRoom(spaceId, roomId, (_) => null);
  }

  @override
  Future<void> moveRoom(String spaceId, String roomId, {String? parentId, required int position}) async {
    admin.add('room> $roomId ${parentId ?? '-'} $position');
    // As the API does: out of the old place, then in before [position].
    final rooms = adminRooms(spaceId);
    final moved = rooms.firstWhere((r) => r.id == roomId);
    final to = moved.kind == AdminRoomKind.category ? null : parentId;
    var at = position;
    if (moved.parentId == to && at > moved.position) at--;
    for (final (i, r) in rooms.indexed.toList()) {
      var p = r.position;
      if (r.id == roomId) {
        p = at;
      } else {
        if (r.parentId == moved.parentId && p > moved.position) p--;
        if (r.parentId == to && p >= at) p++;
      }
      rooms[i] = AdminRoom(
        id: r.id,
        name: r.name,
        kind: r.kind,
        parentId: r.id == roomId ? to : r.parentId,
        position: p,
        description: r.description,
      );
    }
    rooms.sort((a, b) => a.position.compareTo(b.position));
  }

  @override
  List<RoomOverwrite> overwrites(String spaceId, String roomId) => [...?overwriteList[roomId]];

  @override
  Future<void> setOverwrite(String spaceId, String roomId, RoomOverwrite overwrite) async {
    admin.add('overwrite $roomId ${overwrite.targetId} +${overwrite.allow} -${overwrite.deny}');
    final list = overwriteList[roomId] ??= [];
    list.removeWhere((o) => o.targetId == overwrite.targetId);
    if (!overwrite.isEmpty) list.add(overwrite);
  }

  @override
  List<SpaceRole> roles(String spaceId) => [
    for (final r in roleList[spaceId] ??= [
      const SpaceRole(
        id: 'role-mod',
        name: 'Moderator',
        color: 0x30A46C,
        perms: Perm.pinMessages | Perm.manageMessages,
        position: 2,
      ),
      SpaceRole(id: spaceId, name: '@everyone', perms: Perm.viewChannels | Perm.sendMessages, everyone: true),
    ])
      SpaceRole(
        id: r.id,
        name: r.name,
        color: r.color,
        colorVia: r.colorVia,
        colorTo: r.colorTo,
        perms: r.perms,
        position: r.position,
        everyone: r.everyone,
        memberCount: r.everyone ? everyone.length : roleMembers(spaceId, r.id).length,
      ),
  ];

  @override
  Future<SpaceRole> createRole(String spaceId, String name) async {
    admin.add('role+ $name');
    _refuse('createRole');
    roles(spaceId);
    final role = SpaceRole(id: 'role-$name', name: name, position: 1);
    roleList[spaceId]!.insert(roleList[spaceId]!.length - 1, role);
    return role;
  }

  @override
  Future<void> updateRole(
    String spaceId,
    String roleId, {
    String? name,
    RoleColors? colors,
    int? perms,
    bool? hoisted,
  }) async {
    String hex(int c) => c.toRadixString(16);
    admin.add(
      'role~ $roleId ${[
        if (name != null) 'name=$name',
        if (colors != null) colors.from == null ? 'nocolor' : 'color=${[colors.from, colors.via, colors.to].nonNulls.map(hex).join('..')}',
        if (perms != null) 'perms=$perms',
        if (hoisted != null) 'hoisted=$hoisted',
      ].join(' ')}',
    );
    roles(spaceId);
    final list = roleList[spaceId]!;
    final i = list.indexWhere((r) => r.id == roleId);
    final r = list[i];
    list[i] = SpaceRole(
      id: r.id,
      name: name ?? r.name,
      color: colors == null ? r.color : colors.from,
      colorVia: colors == null ? r.colorVia : colors.via,
      colorTo: colors == null ? r.colorTo : colors.to,
      perms: perms ?? r.perms,
      position: r.position,
      everyone: r.everyone,
      hoisted: hoisted ?? r.hoisted,
    );
  }

  @override
  Future<void> moveRole(String spaceId, String roleId, int position) async {
    admin.add('role^ $roleId $position');
    roles(spaceId);
    final list = roleList[spaceId]!;
    final from = list.firstWhere((r) => r.id == roleId).position;
    // As the API: clamped above @everyone, the roles between shifted one place.
    final to = position.clamp(1, list.length - 1);
    SpaceRole at(SpaceRole r, int position) => SpaceRole(
      id: r.id,
      name: r.name,
      color: r.color,
      colorVia: r.colorVia,
      colorTo: r.colorTo,
      perms: r.perms,
      position: position,
      everyone: r.everyone,
      hoisted: r.hoisted,
    );
    for (final (i, r) in list.indexed) {
      if (r.id == roleId) {
        list[i] = at(r, to);
      } else if (!r.everyone && to > from && r.position > from && r.position <= to) {
        list[i] = at(r, r.position - 1);
      } else if (!r.everyone && to < from && r.position >= to && r.position < from) {
        list[i] = at(r, r.position + 1);
      }
    }
    list.sort((a, b) => a.everyone != b.everyone ? (a.everyone ? 1 : -1) : b.position.compareTo(a.position));
  }

  @override
  Future<void> deleteRole(String spaceId, String roleId) async {
    admin.add('role- $roleId');
    roleList[spaceId]?.removeWhere((r) => r.id == roleId);
  }

  @override
  List<String> roleMembers(String spaceId, String roleId) => [...?roleHolders[roleId]];

  @override
  Future<void> setRole(String spaceId, String roleId, String userId, {required bool has}) async {
    admin.add('${has ? 'give' : 'take'} $roleId ${nameOf(userId)}');
    final holders = roleHolders[roleId] ??= {};
    has ? holders.add(userId) : holders.remove(userId);
    // As the real one: their roles change, and the Space's listeners hear.
    final role = roles(spaceId).where((r) => r.id == roleId).firstOrNull;
    final tags = [...?roleTags[userId]]..removeWhere((t) => t.id == roleId);
    if (has && role != null) tags.add(RoleTag(role.name, color: role.color, id: role.id, position: role.position));
    roleTags[userId] = tags..sort((a, b) => b.position.compareTo(a.position));
    spaces.value = [...spaces.value];
  }

  @override
  Future<List<SpaceInvite>> spaceInvites(String spaceId) async => [...inviteList];

  @override
  Future<void> revokeInvite(String spaceId, String inviteId) async {
    admin.add('revoke $inviteId');
    inviteList = inviteList.where((i) => i.id != inviteId).toList();
  }

  @override
  Future<List<SpaceAsset>> assets(String spaceId, AssetKind kind) async => [...assetList[kind]!];

  @override
  Future<void> addAsset(
    String spaceId,
    AssetKind kind,
    String name,
    String path, {
    void Function(double progress)? onProgress,
  }) async {
    await _upload(onProgress);
    admin.add('${kind.name}+ $name $path');
    assetList[kind]!.add(SpaceAsset(id: '${kind.name}-$name', name: name, url: 'https://x/$name.png'));
  }

  @override
  Future<void> renameAsset(String spaceId, AssetKind kind, String id, String name) async {
    admin.add('${kind.name}~ $id $name');
    final list = assetList[kind]!;
    final i = list.indexWhere((a) => a.id == id);
    list[i] = SpaceAsset(id: id, name: name, url: list[i].url);
  }

  @override
  Future<void> deleteAsset(String spaceId, AssetKind kind, String id) async {
    admin.add('${kind.name}- $id');
    assetList[kind]!.removeWhere((a) => a.id == id);
  }

  @override
  Future<List<SpaceWebhook>> webhooks(String spaceId) async => [...webhookList];

  @override
  Future<String> createWebhook(String spaceId, String roomId, String name) async {
    admin.add('hook+ $roomId $name');
    _refuse('createWebhook');
    webhookList = [
      ...webhookList,
      SpaceWebhook(id: 'w-$name', roomId: roomId, roomName: 'general', name: name, createdAt: DateTime(2026, 10, 23)),
    ];
    return 'https://api.duvet.chat/api/webhooks/w-$name/secret';
  }

  @override
  Future<String> resetWebhook(String spaceId, SpaceWebhook webhook) async {
    admin.add('hook~ ${webhook.id}');
    _refuse('resetWebhook');
    return 'https://api.duvet.chat/api/webhooks/${webhook.id}/fresh';
  }

  @override
  Future<void> updateWebhook(
    String spaceId,
    SpaceWebhook webhook, {
    String? name,
    String? avatarPath,
    bool removeAvatar = false,
  }) async {
    admin.add(
      'hook* ${webhook.id} ${[if (name != null) 'name=$name', if (avatarPath != null) 'avatar', if (removeAvatar) 'noavatar'].join(' ')}',
    );
    webhookList = [
      for (final w in webhookList)
        w.id != webhook.id
            ? w
            : SpaceWebhook(
                id: w.id,
                roomId: w.roomId,
                roomName: w.roomName,
                name: name ?? w.name,
                createdAt: w.createdAt,
                avatarUrl: removeAvatar
                    ? null
                    : (avatarPath == null ? w.avatarUrl : 'https://example.invalid/hook.png'),
              ),
    ];
  }

  @override
  Future<void> deleteWebhook(String spaceId, SpaceWebhook webhook) async {
    admin.add('hook- ${webhook.id}');
    webhookList = webhookList.where((w) => w.id != webhook.id).toList();
  }

  /// Which bucket each of the Space's files is in, by its ID.
  final spaceFileBucket = <String, String>{};

  @override
  Future<SpaceStorage> spaceStorage(String spaceId, {String? bucket}) async => bucket == null
      ? storageOfSpace
      : SpaceStorage(
          used: storageOfSpace.used,
          buckets: storageOfSpace.buckets,
          files: [
            for (final f in storageOfSpace.files)
              if (spaceFileBucket[f.id] == bucket) f,
          ],
        );

  String _limits(BucketDraft d) =>
      'region=${d.region} path=${d.pathStyle} max=${d.max} limit=${d.uploadLimit} secret=${d.secret}';

  @override
  Future<void> createSpaceBucket(String spaceId, BucketDraft draft) async {
    admin.add('bucket+ ${draft.name} ${_limits(draft)}');
    _refuse('createSpaceBucket');
    final s = storageOfSpace;
    storageOfSpace = SpaceStorage(
      used: s.used,
      files: s.files,
      buckets: [
        ...s.buckets,
        Bucket(
          id: 'b-${draft.name}',
          name: draft.name,
          region: draft.region,
          endpoint: draft.endpoint,
          bucketName: draft.bucketName,
          accessKey: draft.accessKey,
          pathStyle: draft.pathStyle,
          max: draft.max,
          uploadLimit: draft.uploadLimit,
        ),
      ],
    );
  }

  @override
  Future<void> updateSpaceBucket(String spaceId, String bucketId, BucketDraft draft) async {
    admin.add('bucket* $bucketId ${draft.name} ${_limits(draft)}');
    _refuse('updateSpaceBucket');
    final s = storageOfSpace;
    storageOfSpace = SpaceStorage(
      used: s.used,
      files: s.files,
      buckets: [
        for (final b in s.buckets)
          b.id != bucketId
              ? b
              : Bucket(
                  id: b.id,
                  name: draft.name,
                  region: draft.region,
                  endpoint: draft.endpoint,
                  bucketName: draft.bucketName,
                  accessKey: draft.accessKey,
                  pathStyle: draft.pathStyle,
                  active: b.active,
                  used: b.used,
                  max: draft.max,
                  uploadLimit: draft.uploadLimit,
                ),
      ],
    );
  }

  @override
  Future<void> deleteSpaceBucket(String spaceId, String bucketId, {bool deleteFiles = false}) async {
    admin.add('bucket- $bucketId${deleteFiles ? ' with files' : ''}');
    _refuse('deleteSpaceBucket');
    final s = storageOfSpace;
    final held = s.files.where((f) => spaceFileBucket[f.id] == bucketId).length;
    // The API's 409 while it holds files.
    if (held > 0 && !deleteFiles) throw BucketHasFiles(held);
    storageOfSpace = SpaceStorage(
      used: s.used,
      files: [
        for (final f in s.files)
          if (spaceFileBucket[f.id] != bucketId) f,
      ],
      buckets: s.buckets.where((b) => b.id != bucketId).toList(),
    );
  }

  @override
  Future<void> setSpaceBucketActive(String spaceId, String bucketId, bool active) async {
    admin.add('bucket ${active ? 'on' : 'off'} $bucketId');
    _refuse('setSpaceBucketActive');
    final s = storageOfSpace;
    // One active at most, as the API keeps it.
    storageOfSpace = SpaceStorage(
      used: s.used,
      files: s.files,
      buckets: [
        for (final b in s.buckets)
          Bucket(
            id: b.id,
            name: b.name,
            region: b.region,
            endpoint: b.endpoint,
            bucketName: b.bucketName,
            accessKey: b.accessKey,
            pathStyle: b.pathStyle,
            active: b.id == bucketId
                ? active
                : active
                ? false
                : b.active,
            used: b.used,
            max: b.max,
            uploadLimit: b.uploadLimit,
          ),
      ],
    );
  }

  @override
  Future<void> deleteSpaceFile(String spaceId, String fileId) async {
    admin.add('file- $fileId');
    _refuse('deleteSpaceFile');
    final s = storageOfSpace;
    storageOfSpace = SpaceStorage(
      used: s.used,
      buckets: s.buckets,
      files: s.files.where((f) => f.id != fileId).toList(),
    );
  }

  @override
  Future<void> deleteAllSpaceFiles(String spaceId) async {
    admin.add('files-');
    _refuse('deleteAllSpaceFiles');
    storageOfSpace = SpaceStorage(used: 0, buckets: storageOfSpace.buckets);
  }

  // The developer portal: teams, their members and apps, by team ID, and the
  // bots' profiles by user ID. Changes go in [admin].
  @override
  final ValueNotifier<List<TeamInvite>> teamInvites = ValueNotifier(const []);
  List<DevTeam> teamList = [];
  final teamMemberList = <String, List<Member>>{};
  final appList = <String, List<DevApp>>{};
  final botList = <String, Member>{};

  void _dropTeamInvite(String id) => teamInvites.value = teamInvites.value.where((i) => i.id != id).toList();

  @override
  Future<void> acceptTeamInvite(String inviteId) async {
    admin.add('team accept $inviteId');
    _refuse('acceptTeamInvite');
    _dropTeamInvite(inviteId);
  }

  @override
  Future<void> declineTeamInvite(String inviteId) async {
    admin.add('team decline $inviteId');
    _dropTeamInvite(inviteId);
  }

  @override
  Future<List<DevTeam>> teams() async => [...teamList];

  @override
  Future<DevTeam> createTeam(String name) async {
    admin.add('team+ $name');
    _refuse('createTeam');
    final team = DevTeam(id: 't-$name', name: name, ownerId: me.id);
    teamList = [...teamList, team];
    teamMemberList[team.id] = [everyone.first];
    return team;
  }

  @override
  Future<void> renameTeam(String teamId, String name) async {
    admin.add('team* $teamId $name');
    teamList = [for (final t in teamList) t.id == teamId ? DevTeam(id: t.id, name: name, ownerId: t.ownerId) : t];
  }

  @override
  Future<void> deleteTeam(String teamId) async {
    admin.add('team- $teamId');
    teamList = teamList.where((t) => t.id != teamId).toList();
  }

  @override
  Future<List<Member>> teamMembers(String teamId) async => [...?teamMemberList[teamId]];

  @override
  Future<void> inviteToTeam(String teamId, String email) async {
    admin.add('team invite $teamId $email');
    _refuse('inviteToTeam');
  }

  @override
  Future<void> removeTeamMember(String teamId, String userId) async {
    admin.add('team kick $teamId $userId');
    teamMemberList[teamId]?.removeWhere((m) => m.userId == userId);
  }

  @override
  Future<void> transferTeam(String teamId, String userId) async {
    admin.add('team owner $teamId $userId');
    _refuse('transferTeam');
    final team = teamList.firstWhere((t) => t.id == teamId);
    teamElsewhere(DevTeam(id: team.id, name: team.name, ownerId: userId));
  }

  final _teamChanged = StreamController<DevTeam>.broadcast();

  @override
  Stream<DevTeam> get teamChanged => _teamChanged.stream;

  /// TEAM_UPDATE: [team] as it is now.
  void teamElsewhere(DevTeam team) {
    teamList = [for (final t in teamList) t.id == team.id ? team : t];
    _teamChanged.add(team);
  }

  @override
  Future<List<DevApp>> applications(String teamId) async => [...?appList[teamId]];

  DevApp _replaceApp(DevApp app) {
    appList[app.teamId] = [for (final a in appList[app.teamId] ?? <DevApp>[]) a.id == app.id ? app : a];
    return app;
  }

  @override
  Future<DevApp> createApplication(String teamId, String name, {String? description}) async {
    admin.add('app+ $teamId $name');
    _refuse('createApplication');
    final app = DevApp(id: 'a-$name', teamId: teamId, name: name, description: description);
    appList[teamId] = [...?appList[teamId], app];
    return app;
  }

  @override
  Future<DevApp> updateApplication(DevApp app, {String? name, String? description, bool? public}) async {
    admin.add(
      'app* ${app.id} ${[if (name != null) 'name=$name', if (description != null) 'description=$description', if (public != null) 'public=$public'].join(' ')}',
    );
    return _replaceApp(
      DevApp(
        id: app.id,
        teamId: app.teamId,
        name: name ?? app.name,
        description: description ?? app.description,
        public: public ?? app.public,
        botUserId: app.botUserId,
      ),
    );
  }

  @override
  Future<void> deleteApplication(DevApp app) async {
    admin.add('app- ${app.id}');
    appList[app.teamId]?.removeWhere((a) => a.id == app.id);
  }

  /// Each application's commands, by its ID.
  final appCommandList = <String, List<BotCommand>>{};
  int _commandIds = 0;

  @override
  Future<List<BotCommand>> appCommands(DevApp app) async =>
      [...?appCommandList[app.id]]..sort((a, b) => a.name.compareTo(b.name));

  @override
  Future<BotCommand> saveAppCommand(DevApp app, BotCommand command) async {
    _refuse('saveAppCommand');
    final saved = BotCommand(
      id: command.id.isEmpty ? 'cmd-${++_commandIds}' : command.id,
      applicationId: app.id,
      appName: app.name,
      name: command.name,
      description: command.description,
      options: command.options,
    );
    admin.add('${command.id.isEmpty ? 'command+' : 'command'} ${saved.name}');
    final list = appCommandList[app.id] ??= [];
    list
      ..removeWhere((c) => c.id == saved.id)
      ..add(saved);
    return saved;
  }

  @override
  Future<void> deleteAppCommand(DevApp app, String commandId) async {
    _refuse('deleteAppCommand');
    admin.add('command- $commandId');
    appCommandList[app.id]?.removeWhere((c) => c.id == commandId);
  }

  @override
  Future<String> createBot(DevApp app) async {
    admin.add('bot+ ${app.id}');
    _refuse('createBot');
    final id = 'b-${app.id}';
    botList[id] = Member(userId: id, username: '${app.name.toLowerCase()}-bot', isBot: true);
    _replaceApp(
      DevApp(
        id: app.id,
        teamId: app.teamId,
        name: app.name,
        description: app.description,
        public: app.public,
        botUserId: id,
      ),
    );
    return 'bot-token-1';
  }

  @override
  Future<String> resetBotToken(DevApp app) async {
    admin.add('bot~ ${app.id}');
    _refuse('resetBotToken');
    return 'bot-token-2';
  }

  @override
  Future<void> deleteBot(DevApp app) async {
    admin.add('bot- ${app.id}');
    botList.remove(app.botUserId);
    _replaceApp(
      DevApp(id: app.id, teamId: app.teamId, name: app.name, description: app.description, public: app.public),
    );
  }

  @override
  Future<Member> botProfile(String botUserId) async => botList[botUserId]!;

  @override
  Future<void> updateBot(
    DevApp app, {
    String? username,
    String? alias,
    bool clearAlias = false,
    String? avatarPath,
    String? bannerPath,
    bool removeAvatar = false,
    bool removeBanner = false,
  }) async {
    admin.add(
      'bot* ${app.id} ${[if (username != null) 'username=$username', if (alias != null) 'alias=$alias', if (clearAlias) 'noalias', if (avatarPath != null) 'avatar', if (bannerPath != null) 'banner', if (removeAvatar) 'noavatar', if (removeBanner) 'nobanner'].join(' ')}',
    );
    _refuse('updateBot');
    final b = botList[app.botUserId]!;
    botList[b.userId] = Member(
      userId: b.userId,
      username: username ?? b.username,
      alias: clearAlias ? null : alias ?? b.alias,
      avatarUrl: removeAvatar ? null : (avatarPath == null ? b.avatarUrl : 'https://example.invalid/bot.png'),
      bannerUrl: removeBanner ? null : (bannerPath == null ? b.bannerUrl : 'https://example.invalid/bot-banner.png'),
      isBot: true,
    );
  }

  List<BotCommand> botCommands = [];
  final interactions = <String>[];
  BotModal? nextModal;
  final submitted = <List<Map<String, dynamic>>>[];
  final botsAdded = <(String, String)>[];

  @override
  Future<List<BotCommand>> commands(String spaceId) async => botCommands;

  @override
  Future<BotModal?> useComponent(
    RoomTarget target,
    String messageId,
    UiComponent component, {
    List<String>? values,
  }) async {
    _refuse('useComponent');
    interactions.add('component ${component.customId}${values == null ? '' : ' ${values.join(',')}'}');
    final modal = nextModal;
    nextModal = null;
    return modal;
  }

  @override
  Future<BotModal?> useCommand(RoomTarget target, BotCommand command, Map<String, Object> options) async {
    interactions.add('command ${command.path} ${options.entries.map((e) => '${e.key}=${e.value}').join(' ')}'.trim());
    final modal = nextModal;
    nextModal = null;
    return modal;
  }

  @override
  Future<void> submitModal(BotModal modal, List<Map<String, dynamic>> components) async => submitted.add(components);

  @override
  Future<BotInfo> bot(String userId) async => BotInfo(id: userId, name: 'Ballot');

  /// Who [user] answers for, by ID; anyone else isn't found.
  Map<String, Member> users = {};

  @override
  Future<Member> user(String userId) async => users[userId] ?? (throw const ActionFailed('Couldn’t find that user'));

  /// Each user's flags and badges, as the API has them; every save, in order.
  final userFlagsOf = <String, ({int flags, int badges})>{};
  final flagsSaved = <(String, int, int)>[];

  @override
  Future<({int flags, int badges})> userFlags(String userId) async {
    _refuse('userFlags');
    return userFlagsOf[userId] ?? (flags: 0, badges: 0);
  }

  @override
  Future<void> setUserFlags(String userId, {required int flags, required int badges}) async {
    _refuse('setUserFlags');
    flagsSaved.add((userId, flags, badges));
    userFlagsOf[userId] = (flags: flags, badges: badges);
  }

  @override
  Future<void> addBot(String spaceId, String botId) async {
    _refuse('addBot');
    botsAdded.add((spaceId, botId));
  }

  final botsRemoved = <(String, String)>[];

  @override
  Future<void> removeBot(String spaceId, String botId) async {
    _refuse('removeBot');
    botsRemoved.add((spaceId, botId));
    // The gateway's SPACE_MEMBER_REMOVE that follows.
    spaceMembers[spaceId]?.remove(botId);
    spaces.value = [...spaces.value];
  }

  final kicked = <(String, String)>[];
  final banned = <(String, String, String?)>[];

  /// Each moderator's say on someone's voice, as `<user> <what>`.
  final voiceModerated = <String>[];

  @override
  Future<void> setMemberVoice(
    String spaceId,
    String userId, {
    bool? muted,
    bool? deafened,
    String? roomId,
    bool disconnect = false,
  }) async {
    _refuse('setMemberVoice');
    voiceModerated.add(
      [
        userId,
        if (muted != null) 'muted:$muted',
        if (deafened != null) 'deafened:$deafened',
        if (roomId != null) 'room:$roomId',
        if (disconnect) 'disconnect',
      ].join(' '),
    );
  }

  @override
  Future<void> kick(String spaceId, String userId) async {
    _refuse('kick');
    kicked.add((spaceId, userId));
    spaceMembers[spaceId]?.remove(userId);
    spaces.value = [...spaces.value];
  }

  @override
  Future<void> ban(String spaceId, String userId, {String? reason}) async {
    _refuse('ban');
    banned.add((spaceId, userId, reason));
    spaceMembers[spaceId]?.remove(userId);
    spaces.value = [...spaces.value];
  }

  /// The Space's bans, newest first; [banElsewhere] adds one as SPACE_BAN_ADD would.
  var banList = <SpaceBan>[];
  final unbanned = <(String, String)>[];

  @override
  Future<List<SpaceBan>> bans(String spaceId) async {
    _refuse('bans');
    return [...banList];
  }

  @override
  Future<void> unban(String spaceId, String userId) async {
    _refuse('unban');
    unbanned.add((spaceId, userId));
    banList = banList.where((b) => b.user.userId != userId).toList();
  }

  final _bansChanged = StreamController<String>.broadcast();

  @override
  Stream<String> get bansChanged => _bansChanged.stream;

  void banElsewhere(String spaceId, SpaceBan ban) {
    banList = [ban, ...banList];
    _bansChanged.add(spaceId);
  }

  @override
  Future<void> transferSpace(String spaceId, String userId) async {
    admin.add('space owner $spaceId $userId');
    _refuse('transferSpace');
    spaceHandedOn(spaceId, userId);
  }

  /// [spaceId]'s SPACE_UPDATE naming [ownerId] its owner, the user no longer it.
  void spaceHandedOn(String spaceId, String ownerId) {
    spaceOwner = false;
    spaces.value = [
      for (final s in spaces.value)
        s.id != spaceId
            ? s
            : Space(
                id: s.id,
                name: s.name,
                iconUrl: s.iconUrl,
                sections: s.sections,
                onlineCount: s.onlineCount,
                bannerUrl: s.bannerUrl,
                ownerId: ownerId,
              ),
    ];
  }

  @override
  List<({String id, String name})> spaceRoles(String spaceId) => const [(id: 'role-mod', name: 'Moderator')];

  @override
  Future<InvitePreview> invite(String code) async {
    // A request takes a moment: the preview waits for its answer.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _refuse('invite');
    return invites[code] ?? (throw Exception('no such invite'));
  }

  @override
  Future<String> joinInvite(String code) async {
    joined.add(code);
    _refuse('joinInvite');
    return invites[code]!.spaceId;
  }

  @override
  String? lastReadOf(ChatTarget target) => lastRead[target.id];

  @override
  Stream<void> get resumed => _resumed.stream;

  final _signedOut = StreamController<void>.broadcast(sync: true);
  @override
  Stream<void> get signedOut => _signedOut.stream;

  /// What the gateway coming back would do.
  void resume() => _resumed.add(null);
  final latestLoads = <String>[];

  final _events = StreamController<(String, MessageEvent)>.broadcast();
  final _typing = StreamController<(String, TypingUser)>.broadcast();

  final history = <String, List<ChatMessage>>{};
  final sent =
      <
        ({
          ChatTarget target,
          String content,
          String nonce,
          List<OutgoingFile> files,
          Sticker? sticker,
          String? replyTo,
          bool? mentionRepliedUser,
        })
      >[];
  final directMessagesOpened = <String>[];
  @override
  final ValueNotifier<Map<String, Presence>> presence = ValueNotifier({maya: Presence.online});
  @override
  final ValueNotifier<Set<String>> mobileOnly = ValueNotifier(const {});

  @override
  final ValueNotifier<Map<String, List<Activity>>> activities = ValueNotifier(const {});
  final reads = <(ChatTarget, String)>[];

  /// Completes sends when set; otherwise they answer at once.
  Completer<void>? holdSends;

  void _seed() {
    profile.value = me;
    recentChats.load(me.id);
    status.value = LiveStatus.online;
    conversations.value = const [
      ConversationSummary(id: 'c-maya', title: 'Maya', isGroup: false, otherUserId: maya),
      ConversationSummary(id: 'c-leo', title: 'Leo', isGroup: false, otherUserId: leo),
      ConversationSummary(id: 'c-team', title: 'Design crew', isGroup: true, memberCount: 4),
    ];
    unread.value = {'c-maya'};
    spaces.value = const [
      Space(
        id: 's-guild',
        name: 'Design Guild',
        onlineCount: 1,
        ownerId: maya,
        sections: [
          RoomSection(
            name: null,
            rooms: [Room(id: 'r-general', spaceId: 's-guild', name: 'general', kind: RoomKind.text, position: 0)],
          ),
          RoomSection(
            name: 'Voice',
            rooms: [Room(id: 'r-lounge', spaceId: 's-guild', name: 'lounge', kind: RoomKind.voice, position: 1)],
          ),
        ],
      ),
    ];
    history['c-maya'] = [
      message('m1', author: maya, name: 'Maya', text: 'Hey! Did you see the new tab bar?'),
      message('m2', author: me.id, name: me.displayName, text: 'Yes, way better than the side panels.'),
    ];
    history['r-general'] = [message('m3', author: leo, name: 'Leo', text: 'Pushed the new type ramp')];
  }

  static ChatMessage message(
    String id, {
    required String author,
    required String name,
    required String text,
    String? nonce,
    DateTime? at,
    MessageReply? reply,
    List<Reaction> reactions = const [],
  }) => ChatMessage(
    id: id,
    authorId: author,
    authorName: name,
    content: text,
    createdAt: at ?? DateTime(2026, 10, 23, 9),
    nonce: nonce,
    reply: reply,
    reactions: reactions,
  );

  /// What the gateway would push. A bot's answer to the user alone is kept
  /// apart, as the real repository keeps it.
  void push(String chatId, MessageEvent event) {
    if (event is MessageCreated && event.message.isEphemeral) {
      (ephemeral[chatId] ??= []).add(event.message);
    } else if (event is MessageCreated) {
      if (event.message.authorId != me.id) unread.value = {...unread.value, chatId};
      latest.value = {...latest.value, chatId: event.message};
      if (chatId.startsWith('c-')) {
        recentChats.conversationMessage(chatId, event.message);
      } else {
        recentChats.roomMessage(chatId, event.message);
      }
    }
    _events.add((chatId, event));
  }

  void pushTyping(String chatId, TypingUser user) => _typing.add((chatId, user));

  @override
  Future<bool> restore() async {
    if (signedIn) _seed();
    return signedIn;
  }

  /// How many times the app came back to the front.
  int cameToFrontTimes = 0;

  @override
  void cameToFront() => cameToFrontTimes++;

  /// How many times the app went to the background.
  int wentToBackTimes = 0;

  @override
  void wentToBack() => wentToBackTimes++;

  /// What the encryption engine shows; a test sets it. Starting, as an app with no engine shows nothing of it.
  @override
  final ValueNotifier<EngineState> encryption = ValueNotifier(EngineState.starting);

  /// What the encrypted backup shows; a test sets it. Days going up, as an engine shows before its first pass.
  @override
  final ValueNotifier<BackupShown> backup = ValueNotifier(BackupShown.uploading);

  /// The person's taps on it, by name, in order.
  final encryptionTaps = <String>[];

  @override
  Future<void> makeIdentity() async => encryptionTaps.add('makeIdentity');

  @override
  Future<void> keySaved() async => encryptionTaps.add('keySaved');

  @override
  Future<void> uploadLater() async => encryptionTaps.add('uploadLater');

  @override
  Future<void> startOver() async => encryptionTaps.add('startOver');

  /// The user's devices the Devices page lists; a test sets them. Null fails the read, as an API out of reach would.
  List<duvet.Device>? deviceList = const [];

  @override
  Future<List<duvet.Device>> devices() async => deviceList ?? (throw Exception("the devices couldn't be read"));

  @override
  Future<void> removeDevice(String deviceId, {bool changeKeys = false, List<String> named = const []}) async =>
      encryptionTaps.add(
        '${changeKeys ? 'removeDevice $deviceId, changeKeys' : 'removeDevice $deviceId'}'
        '${named.isEmpty ? '' : ', named ${named.join(' ')}'}',
      );

  @override
  Future<void> changeKeys({List<String> named = const []}) async =>
      encryptionTaps.add(named.isEmpty ? 'changeKeys' : 'changeKeys, named ${named.join(' ')}');

  @override
  Future<void> finishKeysWithout() async => encryptionTaps.add('finishKeysWithout');

  /// A new device's setup and approvals: each tap recorded in [encryptionTaps], with what it was given; a scanned QR
  /// names [scanned] (none unless a test sets it), and [setupFails] makes the next act throw it.
  @override
  late final DeviceSetupActions deviceSetup = _SetupTaps(this);

  ScannedDevice? scanned;

  /// Whether a scanned device's approval sends its transfer (false: its send failed, and the transfer waits).
  var scanSends = true;
  Object? setupFails;

  @override
  Future<void> removeThisDevice() async {
    encryptionTaps.add('removeThisDevice');
    await endSession();
  }

  /// The devices an earlier removal of this device's takes along with the next list or key change; a test sets them.
  DevicesAlong devicesAlongList = (unsent: const [], unregistered: const []);

  @override
  Future<DevicesAlong> devicesAlong([String? asked]) async => (
    unsent: [...devicesAlongList.unsent.where((id) => id != asked)],
    unregistered: [...devicesAlongList.unregistered.where((id) => id != asked)],
  );

  /// What this device knows of devices the API may no longer list, by ID: their name, client and when they were added.
  final knownDevices = <String, KnownDevice>{};

  @override
  KnownDevice? knownDevice(String deviceId) => knownDevices[deviceId];

  /// What the engine tells of the user's devices, in the notices' words; a test adds to it.
  final deviceNoticesTold = StreamController<String>.broadcast();

  @override
  final ValueNotifier<bool> serverKeyChanged = ValueNotifier(false);

  @override
  Stream<String> get deviceNotices => deviceNoticesTold.stream;

  /// What each encrypted conversation says over its message box; a test sets it.
  @override
  final ValueNotifier<Map<String, ConversationState>> conversationStates = ValueNotifier(const {});

  @override
  Future<List<String>> restartGroup(String conversationId, {List<String> leaving = const []}) async {
    encryptionTaps.add('restartGroup $conversationId${leaving.isEmpty ? '' : ' $leaving'}');
    if (restartRefusal case final refusal?) throw refusal;
    return sameUsers(leaving, restartLeavesOut) ? const [] : restartLeavesOut;
  }

  /// What a restart is refused with, as the engine throws the core's or the API's refusal; none goes through.
  Object? restartRefusal;

  /// Whom a restart leaves out, which the person is asked about first.
  List<String> restartLeavesOut = const [];

  @override
  Future<void> acceptMembers(String conversationId, List<String> users) async =>
      encryptionTaps.add('acceptMembers $conversationId ${users.join(' ')}');

  /// What the engine shows of the person's contacts; a test sets it, and the taps below change it.
  @override
  final ValueNotifier<ContactsShown> contacts = ValueNotifier(ContactsShown.none);

  /// The security number with each user, as the core would give it; a test sets them.
  final safetyNumbers = <String, SafetyNumber>{};

  /// What reading a security number throws, when a test says.
  Object? safetyNumberError;

  /// What Mark as verified and a scan answer, and what a scan throws when a test says.
  bool verifyAnswer = true;
  Object? verifyScannedError;

  /// Each conversation's changed keys, as the engine holds them; a test sets them.
  final keyChanges = <String, Map<String, KeyChange>>{};

  @override
  bool canVerify(String userId) => userId != me.id && encryption.value.stage == EngineStage.ready;

  /// Whom the app looked at as their profile opened ([contactVerified]), in order: none of the person's taps.
  final contactLooks = <String>[];

  @override
  Future<bool> contactVerified(String userId) async {
    contactLooks.add(userId);
    return contacts.value.verified[userId] ?? false;
  }

  @override
  Future<SafetyNumber> safetyNumber(String userId) async {
    if (safetyNumberError case final error?) throw error;
    return safetyNumbers[userId] ?? (throw StateError('no number for $userId'));
  }

  @override
  Future<bool> verifyContact(String userId, String digits) async {
    encryptionTaps.add('verifyContact $userId $digits');
    return _verified(userId, verifyAnswer);
  }

  @override
  Future<bool> verifyScanned(String userId, String qr) async {
    encryptionTaps.add('verifyScanned $userId $qr');
    if (verifyScannedError case final error?) throw error;
    return _verified(userId, verifyAnswer);
  }

  bool _verified(String userId, bool verified) {
    if (verified) {
      contacts.value = ContactsShown(
        changes: {...contacts.value.changes}..remove(userId),
        verified: {...contacts.value.verified, userId: true},
      );
    }
    return verified;
  }

  /// Set, [keyChangesIn] answers once it completes, as the engine's turn answers after the work ahead of it: the
  /// chat's ask before a send waits with it.
  Completer<void>? holdKeyChanges;

  @override
  Future<Map<String, KeyChange>> keyChangesIn(String conversationId) async {
    await holdKeyChanges?.future;
    return {...?keyChanges[conversationId]};
  }

  @override
  Future<void> closeKeyChange(String userId, String change) async {
    encryptionTaps.add('closeKeyChange $userId $change');
    _keyChangeDone(userId, change, (now) => now.verified && !now.confirmed ? now.copyWith(closed: true) : null);
  }

  @override
  Future<void> confirmKeyChanges(List<ShownChange> changes) async {
    encryptionTaps.add('confirmKeyChanges ${[for (final c in changes) '${c.user}:${c.change}'].join(' ')}');
    for (final (:user, :change) in changes) {
      _keyChangeDone(user, change, (now) => now.closed ? null : now.copyWith(confirmed: true));
    }
  }

  // As the engine's contacts: [then] gives what's left of the change, or null once it's done with.
  void _keyChangeDone(String userId, String change, KeyChange? Function(KeyChange now) then) {
    for (final changes in keyChanges.values) {
      final now = changes[userId];
      if (now == null || now.change != change) continue;
      final next = then(now);
      if (next == null) {
        changes.remove(userId);
      } else {
        changes[userId] = next;
      }
    }
    contacts.value = ContactsShown(
      changes: {...contacts.value.changes}..remove(userId),
      verified: contacts.value.verified,
    );
  }

  /// The shares of a conversation's history waiting for the person's yes; a test sets them.
  @override
  final ValueNotifier<Map<String, List<HistoryOffer>>> historyOffers = ValueNotifier(const {});

  /// What a share comes to, or what it's refused with; a share is told in [encryptionTaps].
  SharedHistory shareAnswer = (truncated: false, start: DateTime.utc(2026, 11, 19));
  Object? shareRefusal;

  @override
  Future<SharedHistory> shareHistory(String conversationId, String userId, String range) async {
    encryptionTaps.add('shareHistory $conversationId $userId $range');
    if (shareRefusal case final refusal?) throw refusal;
    return shareAnswer;
  }

  /// What a yes to an offer is refused with; one that goes takes its offer away.
  Object? offerRefusal;

  @override
  Future<void> takeHistoryOffer(String conversationId, String shareId) async {
    encryptionTaps.add('takeHistoryOffer $conversationId $shareId');
    if (offerRefusal case final refusal?) throw refusal;
    _dropOffer(shareId);
  }

  @override
  Future<void> dismissHistoryOffer(String conversationId, String shareId) async {
    encryptionTaps.add('dismissHistoryOffer $conversationId $shareId');
    _dropOffer(shareId);
  }

  void _dropOffer(String shareId) => historyOffers.value = {
    for (final MapEntry(:key, :value) in historyOffers.value.entries)
      key: [
        for (final offer in value)
          if (offer.shareId != shareId) offer,
      ],
  };

  @override
  Future<void> logIn(String email, String password) async {
    if (password != this.password) throw Exception('rejected');
    _seed();
  }

  @override
  Future<void> logOut() => endSession();

  /// What the real repository does when the session ends for good: signed
  /// out, or its tokens refused (one saved at launch included). As there,
  /// the gateway goes before the profile does.
  Future<void> endSession() async {
    _signedOut.add(null);
    await recentChats.close(forget: true);
    voiceSignaling.socket = null;
    profile.value = null;
    conversations.value = const [];
    spaces.value = const [];
  }

  @override
  Future<void> refreshConversations() async {}

  @override
  Future<ChatMessage> edit(ChatTarget target, String messageId, String content) async {
    edits.add((messageId, content));
    if (editRefusal case final refusal?) throw refusal;
    final list = history[target.id] ?? [];
    final i = list.indexWhere((m) => m.id == messageId);
    final edited = (i >= 0 ? list[i] : message(messageId, author: me.id, name: me.displayName, text: '')).copyWith(
      content: content,
      edited: true,
    );
    if (i >= 0) list[i] = edited;
    return edited;
  }

  @override
  Future<void> delete(ChatTarget target, String messageId) async {
    deletes.add(messageId);
    history[target.id]?.removeWhere((m) => m.id == messageId);
  }

  /// What the device's database holds of a message now, by its ID, which [withContent] gives in its place.
  final contents = <String, ChatMessage>{};

  @override
  Future<List<ChatMessage>> withContent(ChatTarget target, List<ChatMessage> messages) async => [
    for (final m in messages)
      if (!dropped.contains(m.id)) contents[m.id] ?? m,
  ];

  /// Messages a read of the device leaves out, as Ruling 15 drops rows from before the user joined.
  final dropped = <String>{};

  /// The nonces of the messages waiting on the device that the user sent again, and those they dismissed.
  final resent = <String>[];
  final discarded = <String>[];

  @override
  Future<ChatMessage> resend(ChatTarget target, String nonce) async {
    resent.add(nonce);
    if (failSends) throw Exception('offline');
    final waiting = history[target.id]?.where((m) => m.nonce == nonce).firstOrNull;
    return ChatMessage(
      id: 'sent-$nonce',
      authorId: me.id,
      authorName: me.displayName,
      content: waiting?.content ?? '',
      createdAt: DateTime(2026, 10, 23, 9, 30),
      nonce: nonce,
    );
  }

  /// The nonces of those that had gone after all, their answers lost.
  final wentAfterAll = <String>{};

  @override
  Future<bool> discard(ChatTarget target, String nonce) async {
    discarded.add(nonce);
    return wentAfterAll.contains(nonce);
  }

  /// What [changesRefused] tells, as a test hands it.
  final changeRefusals = StreamController<ChangeRefused>.broadcast();

  @override
  Stream<ChangeRefused> get changesRefused => changeRefusals.stream;

  @override
  bool olderBeyond(ChatTarget target, String oldestId) => false;

  /// What each chat's start says, by chat ID.
  final chatStarts = <String, ChatStart>{};

  @override
  ChatStart chatStart(ChatTarget target) => chatStarts[target.id] ?? quietStart;

  @override
  Future<void> react(ChatTarget target, String messageId, String emoji, {required bool add, String? emojiId}) async {
    reactions.add((messageId, emoji, add));
  }

  @override
  Future<ChatMessage> fetchMessage(ChatTarget target, String messageId) async =>
      [...?history[target.id], ...?older[target.id]].firstWhere((m) => m.id == messageId);

  /// Messages only a fetch by ID finds: older than the loaded page.
  final older = <String, List<ChatMessage>>{};

  /// The links asked for, and the new link of each file, by ID: one without
  /// keeps its own.
  final linksAsked = <({String id, bool refused})>[];
  final renewedLinks = <String, String>{};

  @override
  Future<String> attachmentLink(MessageAttachment attachment, {bool refused = false}) async {
    linksAsked.add((id: attachment.id, refused: refused));
    return renewedLinks[attachment.id] ?? attachment.url;
  }

  /// What [messagesAfter] answers, by chat ID.
  final missed = <String, List<ChatMessage>>{};

  @override
  Future<List<ChatMessage>> messagesAfter(ChatTarget target, String messageId) async => [...?missed[target.id]];

  /// Each room's ephemeral messages, and those the user dismissed.
  final ephemeral = <String, List<ChatMessage>>{};
  final dismissed = <String>[];

  @override
  List<ChatMessage> ephemeralIn(ChatTarget target) => [...?ephemeral[target.id]];

  @override
  void dismissEphemeral(ChatTarget target, String messageId) {
    dismissed.add(messageId);
    ephemeral[target.id]?.removeWhere((m) => m.id == messageId);
  }

  @override
  Future<void> loadLatest(Iterable<ChatTarget> targets) async {
    for (final t in targets) {
      if (latest.value.containsKey(t.id)) continue;
      latestLoads.add(t.id);
      if (history[t.id]?.lastOrNull case final m?) latest.value = {...latest.value, t.id: m};
    }
  }

  @override
  String previewOf(ChatMessage message) => recent.previewOf(message, (c) => c);

  /// What [cachedMessages] answers, by chat ID.
  final cachedPages = <String, List<ChatMessage>>{};

  @override
  Future<List<ChatMessage>?> cachedMessages(ChatTarget target) async => cachedPages[target.id];

  @override
  Future<List<ChatMessage>> messages(ChatTarget target, {String? before}) async {
    if (before == null) return [...?history[target.id]];
    await Future<void>.delayed(pageDelay);
    final pages = olderPages[target.id];
    return pages == null || pages.isEmpty ? const [] : pages.removeAt(0);
  }

  /// The pages before the history, newest first, one per ask, each after
  /// [pageDelay].
  final olderPages = <String, List<List<ChatMessage>>>{};
  Duration pageDelay = Duration.zero;

  @override
  Stream<MessageEvent> messageEvents(ChatTarget target) =>
      _events.stream.where((e) => e.$1 == target.id || e.$1 == '*').map((e) => e.$2);

  @override
  Stream<TypingUser> typing(ChatTarget target) => _typing.stream.where((e) => e.$1 == target.id).map((e) => e.$2);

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
  }) async {
    if (mentionsNobody) mentioningNobody.add(nonce);
    sent.add((
      target: target,
      content: content,
      nonce: nonce,
      files: files,
      sticker: sticker,
      replyTo: replyTo,
      mentionRepliedUser: mentionRepliedUser,
    ));
    if (files.isNotEmpty) {
      onProgress?.call(0);
      lastUpload = onProgress;
      cancel?.then((_) => cancelled = true);
    }
    await holdSends?.future;
    if (cancelled) throw Exception('cancelled');
    if (tooLarge) throw const UploadTooLarge();
    if (failSends) throw Exception('offline');
    return ChatMessage(
      id: 'sent-${sent.length}',
      authorId: me.id,
      authorName: me.displayName,
      content: content,
      createdAt: DateTime(2026, 10, 23, 9, 30),
      nonce: nonce,
      stickerUrl: sticker?.art == null ? sticker?.url : null,
      defaultStickerId: sticker?.defaultId,
      reply: switch (replyTo) {
        null => null,
        final id => () {
          final original = history[target.id]?.where((m) => m.id == id).firstOrNull;
          return MessageReply(
            messageId: id,
            authorId: original?.authorId,
            authorName: original?.authorName ?? 'Someone',
            content: original?.content ?? '',
          );
        }(),
      },
      attachments: [
        for (final (i, f) in files.indexed)
          MessageAttachment(
            id: 'att-$i',
            filename: f.name,
            contentType: f.contentType,
            url: 'https://example.invalid/${f.name}',
          ),
      ],
    );
  }

  /// The nonces of the messages sent with their mentions left out.
  final mentioningNobody = <String>[];

  /// The forwards asked for, in rooms, and the rooms that refuse them, with the API's reason.
  final forwards = <({RoomTarget target, RoomTarget from, String messageId, String nonce})>[];
  final refusesForwards = <String, String>{};

  @override
  Future<ChatMessage> forward(
    RoomTarget target, {
    required RoomTarget from,
    required String messageId,
    required String nonce,
  }) async {
    forwards.add((target: target, from: from, messageId: messageId, nonce: nonce));
    await holdSends?.future;
    if (refusesForwards[target.roomId] case final reason?) throw ActionFailed(reason);
    final original = history[from.roomId]!.firstWhere((m) => m.id == messageId);
    return ChatMessage(
      id: 'forward-${forwards.length}',
      authorId: me.id,
      authorName: me.displayName,
      content: original.content,
      createdAt: DateTime(2026, 10, 23, 9, 30),
      nonce: nonce,
      forwardedFrom: ForwardOrigin(
        messageId: messageId,
        roomId: from.roomId,
        spaceId: from.spaceId,
        authorId: original.authorId,
      ),
    );
  }

  /// More members of the rooms, after [everyone].
  final extraRoomMembers = <Member>[];

  /// More members of the conversations, after [everyone] but Leo.
  final extraConversationMembers = <Member>[];

  /// Custom statuses by user ID, which the members lists carry.
  final customStatuses = <String, CustomStatus>{};
  Member _withStatus(Member m) => switch (customStatuses[m.userId]) {
    final status? => Member(
      userId: m.userId,
      username: m.username,
      alias: m.alias,
      avatarUrl: m.avatarUrl,
      isBot: m.isBot,
      bio: m.bio,
      bannerUrl: m.bannerUrl,
      customStatus: status,
    ),
    null => m,
  };

  @override
  Future<List<Member>> members(ChatTarget target, {bool refresh = false}) async {
    if (target is! RoomTarget) {
      return [...everyone.where((m) => m.userId != leo), ...extraConversationMembers].map(_withStatus).toList();
    }
    final list = [...everyone, ...extraRoomMembers].map(_withStatus).toList();
    // As the real one: a list loaded tells who's in the Space.
    (spaceMembers[target.spaceId] ??= {}).addAll(list.map((m) => m.userId));
    return list;
  }

  @override
  String? nameOf(String userId) => everyone.where((m) => m.userId == userId).firstOrNull?.displayName;

  /// The nicknames people have in a Space, by its ID.
  final nicknames = <String, Map<String, String>>{};

  @override
  String? nameInSpace(String userId, String spaceId) => nicknames[spaceId]?[userId] ?? nameOf(userId);

  @override
  String? avatarUrl(String? avatar) => avatar == null ? null : 'https://example.invalid/attachments/$avatar';

  @override
  String? emojiNameOf(String emojiId) => emojiId == party.id ? party.name : null;

  @override
  Future<List<CustomEmoji>> customEmojis() async => [...spaceEmojis];

  /// Every emoji and sticker of the user's Spaces, as the API lists them.
  final spaceEmojis = <CustomEmoji>[party];
  final spaceStickers = <Sticker>[wave];

  /// While set, the stickers' list waits for it, as the API's does on a slow network.
  Completer<void>? holdStickers;

  // The default stickers' pictures as the real one knows them: once a list of them came back.
  final _listedArt = <String, DefaultStickerArt>{};
  var _listed = false;

  @override
  Future<List<Sticker>> stickers() async {
    await holdStickers?.future;
    for (final s in defaultStickers) {
      _listedArt[s.id] = s.art!;
    }
    _listed = true;
    return [...defaultStickers, ...spaceStickers];
  }

  @override
  DefaultStickerArt? defaultStickerArt(String id) =>
      _listedArt[id] ??
      (_listed
          ? DefaultStickerArt(
              id: id,
              name: '',
              packName: '',
              animated: (
                light: 'https://example.invalid/stickers/$id/light.webp',
                dark: 'https://example.invalid/stickers/$id/dark.webp',
              ),
              still: (
                light: 'https://example.invalid/stickers/$id/light.still.webp',
                dark: 'https://example.invalid/stickers/$id/dark.still.webp',
              ),
            )
          : null);

  @override
  String emojiUrl(String emojiId) => 'https://example.invalid/emojis/$emojiId';

  /// Why the server refuses a new DM, if it does.
  String? dmRefused;

  /// How long the server takes to answer a new DM.
  Duration dmDelay = Duration.zero;

  @override
  Future<ConversationSummary> directMessage(String userId) async {
    directMessagesOpened.add(userId);
    if (dmDelay > Duration.zero) await Future<void>.delayed(dmDelay);
    if (dmRefused != null) throw ActionFailed(dmRefused!);
    return conversations.value.first;
  }

  @override
  Future<void> sendTyping(ChatTarget target) async {}

  @override
  void opened(ChatTarget target, String title, {ChatMessage? latest}) =>
      recentChats.opened(target, title, latest: latest);

  @override
  void markRead(ChatTarget target, String messageId) {
    reads.add((target, messageId));
    unread.value = {...unread.value}..remove(target.id);
    mentions.value = {...mentions.value}..remove(target.id);
  }

  @override
  void dispose() {
    voiceSignaling.dispose();
    transfers.dispose();
    _transferEnded.close();
    _resumed.close();
    _signedOut.close();
    _events.close();
    _typing.close();
    recentChats.dispose();
    presence.dispose();
    mobileOnly.dispose();
    activities.dispose();
  }
}

class _SetupTaps implements DeviceSetupActions {
  _SetupTaps(this._repository);

  final FakeRepository _repository;

  Future<void> _tap(String tap) async {
    _repository.encryptionTaps.add(tap);
    if (_repository.setupFails case final error?) {
      _repository.setupFails = null;
      throw error;
    }
  }

  @override
  Future<void> recover(String recoveryKey) => _tap('recover $recoveryKey');
  @override
  Future<void> beginApproval() => _tap('beginApproval');
  @override
  Future<void> useCode() => _tap('useCode');
  @override
  Future<void> acceptCode(String code) => _tap('acceptCode $code');
  @override
  Future<void> endApproval() => _tap('endApproval');
  @override
  Future<void> resetIdentity() => _tap('resetIdentity');
  @override
  Future<void> finishSetup() => _tap('finishSetup');
  @override
  Future<void> approveDevice(String deviceId, String question) => _tap('approveDevice $deviceId $question');
  @override
  Future<void> declineDevice(String deviceId) => _tap('declineDevice $deviceId');
  @override
  Future<void> confirmApproval(String deviceId) => _tap('confirmApproval $deviceId');
  @override
  Future<ScannedDevice?> scannedDevice(String qr) async {
    await _tap('scannedDevice $qr');
    return _repository.scanned;
  }

  @override
  Future<bool> approveScanned(String qr, ScannedDevice device) async {
    await _tap('approveScanned $qr ${device.id}');
    return _repository.scanSends;
  }

  @override
  Future<void> sendScanned(String deviceId) => _tap('sendScanned $deviceId');
}
