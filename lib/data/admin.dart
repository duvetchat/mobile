/// Running a Space: its permissions, roles, rooms' overwrites, invites,
/// emojis and stickers, webhooks and storage.
library;

import 'dart:math' as math;
import 'dart:ui' show Color;

import '../l10n/l10n.dart';
import 'models.dart' show BucketUsage, Member, MyFile, StorageInfo;

/// The permission bits, as the API's Go constants (`1 << iota`).
abstract final class Perm {
  static const administrator = 1 << 0;
  static const viewChannels = 1 << 1;
  static const sendMessages = 1 << 2;
  static const manageMessages = 1 << 3;
  static const manageChannels = 1 << 4;
  static const changeNickname = 1 << 5;
  static const joinVoice = 1 << 6;
  static const speakInVoice = 1 << 7;
  static const manageRoles = 1 << 8;
  static const manageInvites = 1 << 9;
  static const createInvites = 1 << 10;
  static const manageEmojis = 1 << 11;
  static const manageBuckets = 1 << 12;
  static const manageStickers = 1 << 13;
  static const manageBots = 1 << 14;
  static const manageAttachments = 1 << 15;
  static const manageWebhooks = 1 << 16;
  static const pinMessages = 1 << 17;
  static const video = 1 << 18;
  static const kickMembers = 1 << 19;
  static const banMembers = 1 << 20;

  /// A moderator's mute and deafen, in every voice room of the Space (mobile#416).
  static const muteMembers = 1 << 21;

  /// Moving someone to another voice room of the Space, or out of voice.
  static const moveMembers = 1 << 22;

  /// Every bit: the owner, or an administrator.
  static const all = (1 << 23) - 1;

  /// Any of these opens Space settings.
  static const anyAdmin =
      administrator |
      manageChannels |
      manageRoles |
      manageInvites |
      manageEmojis |
      manageStickers |
      manageWebhooks |
      manageAttachments |
      manageBuckets |
      manageBots |
      kickMembers |
      banMembers;

  static bool has(int perms, int bit) => perms & administrator != 0 || perms & bit == bit;
}

/// A permission as people read it, grouped as the role editor shows them.
typedef PermissionInfo = ({int bit, String label, String description});

List<(String, List<PermissionInfo>)> get permissionGroups => [
  (
    deviceL10n.permGroupMessages,
    [
      (bit: Perm.viewChannels, label: deviceL10n.permSeeRooms, description: deviceL10n.permSeeRoomsDetail),
      (bit: Perm.sendMessages, label: deviceL10n.permSendMessages, description: deviceL10n.permSendMessagesDetail),
      (
        bit: Perm.manageMessages,
        label: deviceL10n.permDeleteOthersMessages,
        description: deviceL10n.permDeleteOthersMessagesDetail,
      ),
      (bit: Perm.pinMessages, label: deviceL10n.permPinMessages, description: deviceL10n.permPinMessagesDetail),
    ],
  ),
  (
    deviceL10n.permGroupVoice,
    [
      (bit: Perm.joinVoice, label: deviceL10n.permJoinVoice, description: deviceL10n.permJoinVoiceDetail),
      (bit: Perm.speakInVoice, label: deviceL10n.permSpeak, description: deviceL10n.permSpeakDetail),
      (bit: Perm.video, label: deviceL10n.permCameraScreen, description: deviceL10n.permCameraScreenDetail),
      (bit: Perm.muteMembers, label: deviceL10n.permMuteMembers, description: deviceL10n.permMuteMembersDetail),
      (bit: Perm.moveMembers, label: deviceL10n.permMoveMembers, description: deviceL10n.permMoveMembersDetail),
    ],
  ),
  (
    deviceL10n.permGroupMembers,
    [
      (
        bit: Perm.changeNickname,
        label: deviceL10n.permChangeNickname,
        description: deviceL10n.permChangeNicknameDetail,
      ),
      (bit: Perm.createInvites, label: deviceL10n.permInvitePeople, description: deviceL10n.permInvitePeopleDetail),
      (bit: Perm.manageInvites, label: deviceL10n.permManageInvites, description: deviceL10n.permManageInvitesDetail),
      (bit: Perm.manageRoles, label: deviceL10n.permManageRoles, description: deviceL10n.permManageRolesDetail),
      (bit: Perm.kickMembers, label: deviceL10n.permKickMembers, description: deviceL10n.permKickMembersDetail),
      (bit: Perm.banMembers, label: deviceL10n.permBanMembers, description: deviceL10n.permBanMembersDetail),
    ],
  ),
  (
    deviceL10n.permGroupSpace,
    [
      (bit: Perm.manageChannels, label: deviceL10n.permManageRooms, description: deviceL10n.permManageRoomsDetail),
      (bit: Perm.manageEmojis, label: deviceL10n.permManageEmojis, description: deviceL10n.permUploadRenameDelete),
      (bit: Perm.manageStickers, label: deviceL10n.permManageStickers, description: deviceL10n.permUploadRenameDelete),
      (
        bit: Perm.manageWebhooks,
        label: deviceL10n.permManageWebhooks,
        description: deviceL10n.permManageWebhooksDetail,
      ),
      (bit: Perm.manageBots, label: deviceL10n.permManageBots, description: deviceL10n.permManageBotsDetail),
      (bit: Perm.manageAttachments, label: deviceL10n.permManageFiles, description: deviceL10n.permManageFilesDetail),
      (bit: Perm.manageBuckets, label: deviceL10n.permManageStorage, description: deviceL10n.permManageStorageDetail),
      (bit: Perm.administrator, label: deviceL10n.permAdministrator, description: deviceL10n.permAdministratorDetail),
    ],
  ),
];

/// A Space as its settings show it.
class SpaceProfile {
  final String id;
  final String name;
  final String? description;
  final String? iconUrl;
  final String? bannerUrl;

  /// The language the Space mostly speaks, as free text (e.g. "en").
  final String? locale;
  final int memberCount;
  final bool owner;

  /// The user's permissions in the Space (every bit for its owner).
  final int perms;

  /// May manage some room the user sees: ManageChannels there, which the API
  /// checks room by room, overwrites included. Making a room takes it in the
  /// Space ([can]).
  final bool managesRooms;
  const SpaceProfile({
    required this.id,
    required this.name,
    this.description,
    this.iconUrl,
    this.bannerUrl,
    this.locale,
    this.memberCount = 0,
    this.owner = false,
    this.perms = 0,
    this.managesRooms = false,
  });

  bool can(int bit) => owner || Perm.has(perms, bit);

  /// May change anything in Space settings.
  bool get helpsRun => owner || perms & Perm.anyAdmin != 0 || managesRooms;

  /// What the header says about the user.
  String get standing => owner
      ? deviceL10n.spaceStandingOwner
      : Perm.has(perms, Perm.administrator)
      ? deviceL10n.spaceStandingAdmin
      : deviceL10n.spaceStandingHelper;
}

/// A role, highest first in a list.
class SpaceRole {
  final String id;
  final String name;

  /// RGB, or null for the default ink: a solid color, or a gradient's
  /// start.
  final int? color;

  /// A gradient's middle (optional) and end, left to right, in RGB; without
  /// [colorTo] the color is solid.
  final int? colorVia;
  final int? colorTo;
  final int perms;
  final int position;
  final int memberCount;

  /// The role everyone has: it shares the Space's ID.
  final bool everyone;

  /// Its members show apart in the member list, under its name.
  final bool hoisted;
  const SpaceRole({
    required this.id,
    required this.name,
    this.color,
    this.colorVia,
    this.colorTo,
    this.perms = 0,
    this.position = 0,
    this.memberCount = 0,
    this.everyone = false,
    this.hoisted = false,
  });

  /// Its colors as one value, to compare and to save.
  RoleColors get colors => (from: color, via: colorVia, to: colorTo);
}

/// A role's color: none (no [from]), solid ([from] alone), or a gradient
/// from [from] through [via] to [to], always left to right.
typedef RoleColors = ({int? from, int? via, int? to});

enum AdminRoomKind { text, voice, category }

/// A room, or a category of rooms, as settings list them.
class AdminRoom {
  final String id;
  final String name;
  final AdminRoomKind kind;
  final String? parentId;
  final int position;

  /// What the room is for, or null; a category has none.
  final String? description;
  const AdminRoom({
    required this.id,
    required this.name,
    required this.kind,
    this.parentId,
    this.position = 0,
    this.description,
  });
}

/// A role's or member's allows and denies in one room.
class RoomOverwrite {
  final String targetId;

  /// 0 a role, 1 a member.
  final int targetType;
  final int allow;
  final int deny;
  const RoomOverwrite({required this.targetId, this.targetType = 0, this.allow = 0, this.deny = 0});

  /// Allowed (true), denied (false) or as the role says (null).
  bool? stateOf(int bit) => allow & bit != 0
      ? true
      : deny & bit != 0
      ? false
      : null;

  RoomOverwrite withState(int bit, bool? state) => RoomOverwrite(
    targetId: targetId,
    targetType: targetType,
    allow: state == true ? allow | bit : allow & ~bit,
    deny: state == false ? deny | bit : deny & ~bit,
  );

  bool get isEmpty => allow == 0 && deny == 0;
}

class SpaceInvite {
  final String id;
  final String code;
  final String roomName;
  final String createdBy;
  final DateTime createdAt;
  final DateTime? expiresAt;
  const SpaceInvite({
    required this.id,
    required this.code,
    required this.roomName,
    required this.createdBy,
    required this.createdAt,
    this.expiresAt,
  });
}

/// Someone banned from a Space: who, why, by whom and when.
class SpaceBan {
  final Member user;

  /// Why, as the API keeps it (trimmed); null without one.
  final String? reason;

  /// Who banned them, by name.
  final String bannedBy;
  final DateTime at;
  const SpaceBan({required this.user, this.reason, required this.bannedBy, required this.at});
}

enum AssetKind { emoji, sticker }

/// An emoji or sticker of the Space.
class SpaceAsset {
  final String id;
  final String name;
  final String url;
  const SpaceAsset({required this.id, required this.name, required this.url});
}

class SpaceWebhook {
  final String id;
  final String roomId;
  final String roomName;
  final String name;
  final String? avatarUrl;
  final DateTime createdAt;
  const SpaceWebhook({
    required this.id,
    required this.roomId,
    required this.roomName,
    required this.name,
    required this.createdAt,
    this.avatarUrl,
  });
}

/// A developer team. Its owner is its only admin: the API makes whoever accepts
/// an invite a member, and has no way to promote one.
class DevTeam {
  final String id;
  final String name;
  final String ownerId;
  const DevTeam({required this.id, required this.name, required this.ownerId});
}

/// An invite to join a team, waiting on the user.
class TeamInvite {
  final String id;
  final String teamName;
  final String invitedBy;
  const TeamInvite({required this.id, required this.teamName, required this.invitedBy});
}

/// A team's application, and its bot when it has one.
class DevApp {
  final String id;
  final String teamId;
  final String name;
  final String? description;
  final bool public;
  final String? botUserId;
  const DevApp({
    required this.id,
    required this.teamId,
    required this.name,
    this.description,
    this.public = false,
    this.botUserId,
  });
}

/// Where a Space's files are, and how much they take.
class SpaceStorage {
  final int used;
  final List<Bucket> buckets;

  /// Largest first.
  final List<MyFile> files;
  const SpaceStorage({required this.used, this.buckets = const [], this.files = const []});
}

/// An S3-compatible bucket and its settings, all but the secret, which the
/// API never gives back.
class Bucket {
  final String id;
  final String name;
  final String region;
  final String endpoint;
  final String bucketName;
  final String accessKey;
  final bool pathStyle;
  final bool active;
  final int used;
  final int? max;
  final int? uploadLimit;
  const Bucket({
    required this.id,
    required this.name,
    this.region = '',
    this.endpoint = '',
    this.bucketName = '',
    this.accessKey = '',
    this.pathStyle = false,
    this.active = false,
    this.used = 0,
    this.max,
    this.uploadLimit,
  });

  BucketUsage get usage => (name: name, used: used, max: max, active: active);
}

/// A bucket's settings as its form saves them. An empty [secret] keeps the
/// stored one on an edit; null limits are none.
typedef BucketDraft = ({
  String name,
  String region,
  String endpoint,
  String bucketName,
  String accessKey,
  String secret,
  bool pathStyle,
  int? max,
  int? uploadLimit,
});

/// The user's default storage, Duvet's own, as a transfer and a storage's file list name it. A Space has none.
const defaultStorage = 'default';

/// Where a storage transfer is: queued and moving are under way, the rest ended.
enum TransferStatus { queued, moving, done, failed, cancelled }

/// A move of a user's or a Space's files from one of its storages to another, as the desktop's
/// lib/storage-transfers.ts reads it. A null bucket is the user's default storage.
class StorageTransfer {
  final String id;

  /// The user or the Space whose files move.
  final String ownerId;

  /// Who started it: the only one its updates reach.
  final String startedBy;
  final String? sourceBucketId;
  final String? targetBucketId;
  final TransferStatus status;

  /// Why it failed, as the API says it; null otherwise.
  final String? error;
  final int totalFiles;
  final int totalBytes;
  final int movedFiles;
  final int movedBytes;

  /// Left where they were: deleted meanwhile, moved by something else, or too large for the target.
  final int skippedFiles;
  final int failedFiles;

  const StorageTransfer({
    required this.id,
    required this.ownerId,
    required this.startedBy,
    this.sourceBucketId,
    this.targetBucketId,
    this.status = TransferStatus.queued,
    this.error,
    this.totalFiles = 0,
    this.totalBytes = 0,
    this.movedFiles = 0,
    this.movedBytes = 0,
    this.skippedFiles = 0,
    this.failedFiles = 0,
  });

  bool get active => status == TransferStatus.queued || status == TransferStatus.moving;

  /// The Space whose files move, or null for the user's own: a user moves only their own files, so they own the
  /// transfers they start.
  String? get spaceId => ownerId == startedBy ? null : ownerId;

  /// Its files done: moved, skipped or failed.
  int get filesDone => movedFiles + skippedFiles + failedFiles;

  /// How far it is, from 0 to 100: its bytes moved, or its files done when it has no bytes.
  int get percent {
    final ratio = totalBytes > 0 ? movedBytes / totalBytes : (totalFiles > 0 ? filesDone / totalFiles : 0.0);
    return (ratio * 100).floor().clamp(0, 100);
  }

  /// Whether this is a state no older than [prev]: a transfer only goes forward (queued, moving, ended) and its
  /// counts only grow, so an update and a reload that cross are told apart without clocks.
  bool isNoOlderThan(StorageTransfer prev) {
    int stage(StorageTransfer t) => t.active ? t.status.index : TransferStatus.done.index;
    if (stage(this) != stage(prev)) return stage(this) > stage(prev);
    return filesDone >= prev.filesDone;
  }
}

/// One of a transfer's files that didn't move, and why, as the API says it.
typedef TransferFile = ({String id, String name, int size, String? error});

/// The files a page of a transfer's failed files lists: a full page has more after it.
const failedFilesPage = 100;

/// What a file is, by its type, as a transfer takes files by kind: [other] is anything but an image, a video or audio.
enum FileKind { image, video, audio, other }

/// A media type's token: printable ASCII but a space and these (Go's mime tspecials).
bool _isToken(String s) =>
    s.isNotEmpty &&
    s.codeUnits.every((c) => c > 0x20 && c < 0x7f && !r'()<>@,;:\"/[]?='.contains(String.fromCharCode(c)));

/// A file's kind by its type, as the API sorts it (transfers.KindOf): the type of a valid `type/subtype`, else other.
FileKind fileKindOf(String contentType) {
  final parts = contentType.split(';').first.trim().toLowerCase().split('/');
  if (parts.length != 2 || !_isToken(parts[0]) || !_isToken(parts[1])) return FileKind.other;
  return switch (parts[0]) {
    'image' => FileKind.image,
    'video' => FileKind.video,
    'audio' => FileKind.audio,
    _ => FileKind.other,
  };
}

/// The most files a transfer takes by ID.
const maxPickedFiles = 1000;

/// How a transfer takes its files from the source: by [ids] or [kinds], or every file in it with neither.
typedef Pick = ({List<String>? ids, List<FileKind>? kinds});

/// How a transfer takes the [picked] files of a storage's [files]: every file in the storage (neither) when they're
/// all picked, else their IDs; past [maxPickedFiles], their kinds when they're every file of those kinds. Null when
/// they're too many to name: more of them than that, and not every file of their kinds.
Pick? transferPick(List<MyFile> files, Set<String> picked) {
  final chosen = [
    for (final f in files)
      if (picked.contains(f.id)) f,
  ];
  if (chosen.length == files.length) return (ids: null, kinds: null);
  if (chosen.length <= maxPickedFiles) return (ids: [for (final f in chosen) f.id], kinds: null);
  final kinds = {for (final f in chosen) fileKindOf(f.contentType)};
  final ofThoseKinds = files.where((f) => kinds.contains(fileKindOf(f.contentType))).length;
  return ofThoseKinds == chosen.length
      ? (
          ids: null,
          kinds: [
            for (final k in FileKind.values)
              if (kinds.contains(k)) k,
          ],
        )
      : null;
}

/// A storage files can move from or to: [defaultStorage] or a bucket's ID, with its limits; null limits are none.
typedef StorageChoice = ({String id, String name, bool isBucket, bool active, int? max, int used, int? fileLimit});

StorageChoice bucketChoice(Bucket b) =>
    (id: b.id, name: b.name, isBucket: true, active: b.active, max: b.max, used: b.used, fileLimit: b.uploadLimit);

/// The user's default storage, which keeps the uploads while none of their buckets is active.
StorageChoice defaultStorageChoice(StorageInfo s) => (
  id: defaultStorage,
  name: deviceL10n.settingsStorageDefault,
  isBucket: false,
  active: s.activeBucket == null,
  max: s.max,
  used: s.used,
  fileLimit: s.uploadLimit,
);

/// How [files] fit in [target], as the API checks it: those over its per-file limit are skipped and don't count, and
/// the rest must fit in what its total limit leaves. [free] is null without a total limit.
({int files, int bytes, int skipped, int? free, bool fits}) targetRoom(StorageChoice target, List<MyFile> files) {
  final limit = target.fileLimit;
  final going = [
    for (final f in files)
      if (limit == null || f.sizeBytes <= limit) f,
  ];
  final bytes = going.fold(0, (sum, f) => sum + f.sizeBytes);
  final max = target.max;
  return (
    files: going.length,
    bytes: bytes,
    skipped: files.length - going.length,
    free: max == null ? null : math.max(max - target.used, 0),
    fits: max == null || target.used + bytes <= max,
  );
}

// -----------------------------------------------------------------------------
// Role colors
// -----------------------------------------------------------------------------

/// The swatches a role's name can take: checked against both themes by
/// [readableOn], which nudges them when they'd be too faint.
const roleSwatches = <int>[0xE5484D, 0xF76B15, 0xD6A400, 0x30A46C, 0x12A594, 0x0090FF, 0x3E63DD, 0x8E4EC6, 0xD6409F];

double _luminance(Color c) {
  double channel(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

/// WCAG's contrast ratio of two colors.
double contrastOf(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// [color], darkened on a light background or lightened on a dark one until
/// it reads at 4.5:1: role colors tint names, and names must stay legible.
Color readableOn(Color color, Color background) {
  final darken = _luminance(background) > 0.5;
  var c = color;
  for (var i = 0; i < 20 && contrastOf(c, background) < 4.5; i++) {
    c = Color.lerp(c, darken ? const Color(0xFF000000) : const Color(0xFFFFFFFF), 0.1)!;
  }
  return c;
}
