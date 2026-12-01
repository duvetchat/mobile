import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import 'data/models.dart';
import 'data/repository.dart';
import 'data/scope.dart';
import 'data/voice.dart';
import 'l10n/l10n.dart';
import 'space_admin.dart' show adminTry, mayRemove;
import 'theme.dart';
import 'widgets/chrome.dart';
import 'widgets/depth.dart';
import 'widgets/glass.dart' show GlassRow, showGlassDialogSheet;
import 'widgets/rows.dart';
import 'widgets/voice_video.dart';

/// Opens a voice room's screen: who's in, and Join voice, or the controls
/// once the user is in.
Future<void> openVoiceRoom(BuildContext context, Room room) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute<void>(
    builder: (_) => VoiceRoomScreen(spaceId: room.spaceId, roomId: room.id),
  ),
);

/// Who's in [roomId]'s voice (a room, or a call's conversation), named from
/// what the app knows; the user too while their voice is there, with their
/// own mute and watching as they are here, before the gateway echoes them.
List<VoicePerson> voicePeople(ChatRepository repository, VoiceController voice, String roomId) {
  final me = repository.profile.value;
  final known = {for (final m in repository.people) m.userId: m};
  final here = voice.target?.id == roomId;
  VoicePerson mine() => VoicePerson(
    id: me!.id,
    name: me.displayName,
    avatarUrl: me.avatarUrl,
    bannerUrl: me.bannerUrl,
    muted: voice.muted,
    deafened: voice.deafened,
    serverMuted: voice.serverMuted,
    serverDeafened: voice.serverDeafened,
    camera: voice.cameraOn,
    screenSharing: voice.screenSharing,
    watching: voice.incomingVideo ? voice.watching : const [],
    isMe: true,
  );
  final people = [
    for (final p in voice.participants(roomId))
      if (p.userId == me?.id && here)
        mine()
      else
        VoicePerson(
          id: p.userId,
          name: known[p.userId]?.displayName ?? repository.nameOf(p.userId) ?? deviceL10n.commonSomeone,
          avatarUrl: known[p.userId]?.avatarUrl,
          bannerUrl: known[p.userId]?.bannerUrl,
          muted: p.muted,
          deafened: p.deafened,
          serverMuted: p.serverMuted,
          serverDeafened: p.serverDeafened,
          camera: p.camera,
          screenSharing: p.screenSharing,
          watching: p.watching,
          isMe: p.userId == me?.id,
        ),
  ];
  if (here && me != null && !people.any((p) => p.id == me.id)) people.add(mine());
  return people;
}

/// The connection's state, for the top bar's banner; none once connected.
Widget? voiceLinkBanner(VoiceLink? link) => switch (link) {
  VoiceLink.starting ||
  VoiceLink.connecting => ConnectionBanner(text: deviceL10n.callStatusConnecting, icon: FLucideIcons.audioLines),
  VoiceLink.waiting => ConnectionBanner(text: deviceL10n.callWaitingForDuvet, detail: deviceL10n.callJoinWhenBack),
  VoiceLink.reconnecting => ConnectionBanner(text: deviceL10n.callStatusReconnecting),
  VoiceLink.connected || null => null,
};

/// A voice control: a 56pt rounded square (circles are for people) over its
/// caption. On, it's sunk into `ink` with the icon in `base`; the destructive
/// one is filled `destructive`.
class VoiceButton extends StatelessWidget {
  final IconData icon;
  final String label;

  /// Read by screen readers in place of [label], e.g. "Hang up the call".
  final String? semanticLabel;

  /// Why it's disabled: read by screen readers, and shown on a long press.
  final String? hint;

  /// A switch, on or off; null for a plain button.
  final bool? on;
  final bool destructive;
  final VoidCallback? onPressed;

  /// Wraps the label within this width, centred: one too long for a single line.
  final double? labelWidth;
  const VoiceButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.semanticLabel,
    this.hint,
    this.on,
    this.destructive = false,
    this.labelWidth,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    final active = on ?? false;
    const radius = BorderRadius.all(Radius.circular(DuvetTokens.radiusButton));
    final fill = destructive
        ? colors.destructive
        : active
        ? colors.foreground
        : colors.card;
    final ink = destructive
        ? colors.destructiveForeground
        : active
        ? colors.background
        : colors.foreground;
    final button = Semantics(
      container: true,
      button: true,
      toggled: on,
      enabled: onPressed != null,
      label: semanticLabel ?? label,
      hint: hint,
      excludeSemantics: true,
      onTap: onPressed,
      child: Opacity(
        opacity: onPressed == null ? 0.5 : 1,
        child: Pressable(
          onTap: onPressed,
          builder: (context, pressed) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: pressed ? DuvetTokens.pressIn : DuvetTokens.pressOut,
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: radius,
                  boxShadow: pressed || active ? null : tokens.shadowControl,
                ),
                child: InsetShadow(
                  shadows: pressed ? tokens.shadowPressed : const [],
                  borderRadius: radius,
                  child: Center(child: Icon(icon, size: 24, color: ink)),
                ),
              ),
              const SizedBox(height: 6),
              switch (labelWidth) {
                null => Text(label, style: DuvetType.tabLabel.copyWith(color: colors.mutedForeground)),
                // A long label (a moderator's mute) wraps rather than crowding the row.
                final width => SizedBox(
                  width: width,
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: DuvetType.tabLabel.copyWith(color: colors.mutedForeground),
                  ),
                ),
              },
            ],
          ),
        ),
      ),
    );
    return switch (hint) {
      final hint? => Tooltip(
        message: hint,
        excludeFromSemantics: true,
        decoration: BoxDecoration(
          color: colors.foreground,
          borderRadius: BorderRadius.circular(DuvetTokens.radiusChip),
          boxShadow: tokens.shadowFloat,
        ),
        textStyle: DuvetType.caption.copyWith(color: colors.background),
        child: button,
      ),
      null => button,
    };
  }
}

/// The controls while in voice, on a glass bar at the bottom: mute, deafen,
/// the camera, more (screen, sound output, cameras, incoming video), and
/// leave.
class VoiceControls extends StatefulWidget {
  final VoiceController voice;
  final String? leaveLabel;
  final String? leaveSemanticLabel;
  final VoidCallback onLeave;
  const VoiceControls({
    required this.voice,
    required this.onLeave,
    this.leaveLabel,
    this.leaveSemanticLabel,
    super.key,
  });

  @override
  State<VoiceControls> createState() => _VoiceControlsState();
}

class _VoiceControlsState extends State<VoiceControls> {
  // A camera opening: a second tap meanwhile would open it twice.
  bool _cameraBusy = false;

  Future<void> _toggleCamera() async {
    if (_cameraBusy) return;
    setState(() => _cameraBusy = true);
    try {
      await widget.voice.toggleCamera();
    } finally {
      if (mounted) setState(() => _cameraBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final voice = widget.voice;
    return GlassChrome(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.paddingOf(context).bottom),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          // The buttons in one line, whatever their labels' lines.
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // A moderator's mute is theirs to lift (mobile#416).
            if (voice.serverMuted)
              VoiceButton(
                icon: FLucideIcons.micOff,
                label: context.l10n.callServerMuted,
                labelWidth: 72,
                semanticLabel: context.l10n.callServerMuted,
                on: true,
                onPressed: null,
              )
            else
              VoiceButton(
                icon: voice.muted ? FLucideIcons.micOff : FLucideIcons.mic,
                label: voice.muted ? context.l10n.callUnmute : context.l10n.callMute,
                semanticLabel: context.l10n.callMute,
                on: voice.muted,
                onPressed: voice.toggleMute,
              ),
            VoiceButton(
              icon: voice.deafened ? FLucideIcons.headphoneOff : FLucideIcons.headphones,
              label: voice.deafened ? context.l10n.callUndeafen : context.l10n.callDeafen,
              semanticLabel: context.l10n.callDeafen,
              on: voice.deafened,
              onPressed: voice.toggleDeafen,
            ),
            VoiceButton(
              icon: voice.cameraOn ? FLucideIcons.video : FLucideIcons.videoOff,
              label: context.l10n.callCamera,
              on: voice.cameraOn,
              hint: voice.canVideo ? null : noVideoReason(voice),
              onPressed: voice.canVideo && !_cameraBusy ? _toggleCamera : null,
            ),
            VoiceButton(
              icon: FLucideIcons.ellipsis,
              label: context.l10n.commonMore,
              semanticLabel: context.l10n.callMoreOptions,
              onPressed: () => showVoiceMore(context, voice),
            ),
            VoiceButton(
              icon: FLucideIcons.phoneOff,
              label: widget.leaveLabel ?? context.l10n.callLeave,
              semanticLabel: widget.leaveSemanticLabel ?? context.l10n.settingsSoundLeaveVoice,
              destructive: true,
              onPressed: widget.onLeave,
            ),
          ],
        ),
      ),
    );
  }
}

/// A voice room: who's in, and Join voice; once the user is in, the controls.
class VoiceRoomScreen extends StatefulWidget {
  final String spaceId;
  final String roomId;
  const VoiceRoomScreen({required this.spaceId, required this.roomId, super.key});

  @override
  State<VoiceRoomScreen> createState() => _VoiceRoomScreenState();
}

class _VoiceRoomScreenState extends State<VoiceRoomScreen> {
  bool _loadedPeople = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadedPeople) return;
    _loadedPeople = true;
    // The space's members name the people in voice.
    context.repository.members(RoomTarget(spaceId: widget.spaceId, roomId: widget.roomId)).then((_) {
      if (mounted) setState(() {});
    }, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final repository = context.repository;
    final voice = context.voice;
    final colors = context.theme.colors;
    return ListenableBuilder(
      listenable: Listenable.merge([
        voice,
        voice.remoteVideos,
        VoicePrefsScope.maybeOf(context),
        repository.spaces,
        repository.profile,
      ]),
      builder: (context, _) {
        final space = repository.spaces.value.where((s) => s.id == widget.spaceId).firstOrNull;
        final room = space?.rooms.where((r) => r.id == widget.roomId).firstOrNull;
        final here = voice.target == RoomVoice(spaceId: widget.spaceId, roomId: widget.roomId);
        final people = voicePeople(repository, voice, widget.roomId);
        final media = MediaQuery.of(context);
        final top = GlassTopBar.heightOf(context) + (here && voice.link != VoiceLink.connected ? 44 : 0);
        return Scaffold(
          backgroundColor: colors.background,
          body: Stack(
            children: [
              Positioned.fill(
                child: room == null
                    ? EmptyState(icon: FLucideIcons.volumeX, text: context.l10n.callRoomGone)
                    : people.isEmpty
                    ? EmptyState(icon: FLucideIcons.volume2, text: context.l10n.callNoOneHereYet)
                    : VoiceStage(
                        people: people,
                        here: here,
                        padding: EdgeInsets.fromLTRB(16, top + 16, 16, 140 + media.padding.bottom),
                        onPersonLongPress: (p) =>
                            showVoiceModeration(context, spaceId: widget.spaceId, userId: p.id, name: p.name),
                      ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: GlassTopBar(
                  onBack: () => Navigator.of(context).maybePop(),
                  title: Semantics(
                    label: room == null
                        ? context.l10n.chatVoiceRoom
                        : context.l10n.callVoiceRoomIn(room.name, space!.name),
                    excludeSemantics: true,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(FLucideIcons.volume2, size: 18, color: colors.mutedForeground),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(room?.name ?? context.l10n.chatVoiceRoom, overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                  ),
                  bottom: here ? voiceLinkBanner(voice.link) : null,
                ),
              ),
              if (room != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: here
                      ? VoiceControls(voice: voice, onLeave: voice.leave)
                      : _JoinPanel(room: room, voice: voice),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Join voice: the screen's one Primary action, and its one accent.
class _JoinPanel extends StatelessWidget {
  final Room room;
  final VoiceController voice;
  const _JoinPanel({required this.room, required this.voice});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final allowed = voice.canJoin(room);
    final inCall = voice.call != null;
    return GlassChrome(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.paddingOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DuvetButton(
              label: context.l10n.settingsSoundJoinVoice,
              icon: FLucideIcons.audioLines,
              variant: ButtonVariant.primary,
              expand: true,
              onPressed: allowed ? () => voice.joinRoom(room) : null,
            ),
            if (!allowed || inCall)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  !allowed ? context.l10n.callCannotJoinRoom : context.l10n.callJoiningEndsCall,
                  textAlign: TextAlign.center,
                  style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A moderator's options on [userId]'s voice in the Space [spaceId] (mobile#416), in a sheet: only what the user may do
/// ([mayRemove]'s rule), Mute members for Mute and Deafen, Move members for Move to… and Disconnect. Nothing opens
/// when they may do none of it, or when [userId] isn't in the Space's voice.
Future<void> showVoiceModeration(
  BuildContext context, {
  required String spaceId,
  required String userId,
  required String name,
}) async {
  final repository = context.repository;
  final voice = context.voice;
  final mute = mayRemove(repository, spaceId, userId, Perm.muteMembers);
  final move = mayRemove(repository, spaceId, userId, Perm.moveMembers);
  if (!mute && !move) return;
  final space = repository.spaces.value.where((s) => s.id == spaceId).firstOrNull;
  final rooms = [...?space?.rooms.where((r) => r.kind == RoomKind.voice)];
  final from = rooms.where((r) => voice.participants(r.id).any((p) => p.userId == userId)).firstOrNull;
  if (from == null) return;
  final state = voice.participants(from.id).firstWhere((p) => p.userId == userId);
  // Those the user can join; the API refuses one [userId] can't.
  final elsewhere = [
    for (final r in rooms)
      if (r.id != from.id && voice.canJoin(r)) r,
  ];
  Widget title(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
    child: Text(text, style: DuvetType.title.copyWith(color: context.theme.colors.foreground)),
  );
  final action = await showGlassDialogSheet<String>(
    context,
    label: name,
    builder: (context) {
      void pick(String action) => Navigator.of(context).pop(action);
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            title(context, name),
            if (mute) ...[
              GlassRow(
                icon: state.serverMuted ? FLucideIcons.mic : FLucideIcons.micOff,
                label: state.serverMuted ? context.l10n.callUnmute : context.l10n.callMute,
                onPressed: () => pick('mute'),
              ),
              GlassRow(
                icon: state.serverDeafened ? FLucideIcons.headphones : FLucideIcons.headphoneOff,
                label: state.serverDeafened ? context.l10n.callUndeafen : context.l10n.callDeafen,
                onPressed: () => pick('deafen'),
              ),
            ],
            if (move) ...[
              if (elsewhere.isNotEmpty)
                GlassRow(
                  icon: FLucideIcons.arrowRightLeft,
                  label: context.l10n.peopleMenuVoiceMove,
                  onPressed: () => pick('move'),
                ),
              GlassRow(
                icon: FLucideIcons.phoneOff,
                label: context.l10n.callDisconnect,
                destructive: true,
                onPressed: () => pick('disconnect'),
              ),
            ],
          ],
        ),
      );
    },
  );
  if (action == null || !context.mounted) return;
  switch (action) {
    case 'mute':
      await adminTry(
        context,
        (state.serverMuted ? context.l10n.callModUnmuteFailed(name) : context.l10n.callModMuteFailed(name)),
        () => repository.setMemberVoice(spaceId, userId, muted: !state.serverMuted),
      );
    case 'deafen':
      await adminTry(
        context,
        (state.serverDeafened ? context.l10n.callModUndeafenFailed(name) : context.l10n.callModDeafenFailed(name)),
        () => repository.setMemberVoice(spaceId, userId, deafened: !state.serverDeafened),
      );
    case 'disconnect':
      await adminTry(
        context,
        context.l10n.callModDisconnectFailed(name),
        () => repository.setMemberVoice(spaceId, userId, disconnect: true),
      );
    case 'move':
      final to = await showGlassDialogSheet<Room>(
        context,
        label: context.l10n.callModMoveTo(name),
        builder: (context) => Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              title(context, context.l10n.callModMoveTo(name)),
              for (final r in elsewhere)
                GlassRow(icon: FLucideIcons.volume2, label: r.name, onPressed: () => Navigator.of(context).pop(r)),
            ],
          ),
        ),
      );
      if (to != null && context.mounted) {
        await adminTry(
          context,
          context.l10n.callModMoveFailed(name),
          () => repository.setMemberVoice(spaceId, userId, roomId: to.id),
        );
      }
  }
}
