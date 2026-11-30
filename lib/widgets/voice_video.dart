import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../data/scope.dart';
import '../data/voice.dart';
import '../l10n/l10n.dart';
import '../theme.dart';
import 'avatar.dart';
import 'depth.dart';
import 'glass.dart';
import 'rows.dart';

/// Why the camera and the screen are off limits where the user is.
String noVideoReason(VoiceController voice) => deviceL10n.callNoVideoHere(voice.target is RoomVoice ? 'room' : 'call');

/// Someone in voice, as a tile shows them.
class VoicePerson {
  final String id;
  final String name;
  final String? avatarUrl;

  /// Their banner, faintly behind their tile: see [memberBanner].
  final String? bannerUrl;
  final bool muted;
  final bool deafened;

  /// A moderator's mute and deafen, which they can't lift (mobile#416).
  final bool serverMuted;
  final bool serverDeafened;
  final bool camera;
  final bool screenSharing;

  /// Whose screen share they watch, by user ID.
  final List<String> watching;
  final bool isMe;
  const VoicePerson({
    required this.id,
    required this.name,
    this.avatarUrl,
    this.bannerUrl,
    this.muted = false,
    this.deafened = false,
    this.serverMuted = false,
    this.serverDeafened = false,
    this.camera = false,
    this.screenSharing = false,
    this.watching = const [],
    this.isMe = false,
  });
}

/// The faces look at whoever is speaking, as on the desktop: each one's eyes
/// turned toward the speaker's tile, and straight ahead in silence. [places]
/// are where the people's tiles sit, by person ID: a grid's ([gridPlaces]), or
/// the stage's while a tile is shown large ([stagePlaces]).
Map<String, Offset> eyesToward(List<VoicePerson> people, Map<String, double> levels, Map<String, Offset> places) {
  final speaker = people.where((p) => (levels[p.id] ?? 0) > 0).firstOrNull;
  final at = places[speaker?.id];
  if (speaker == null || at == null) return const {};
  return {
    for (final p in people)
      if (places[p.id] case final mine? when p.id != speaker.id) p.id: _toward(at - mine),
  };
}

// A look along [way], 0.8 of the eyes' reach: straight ahead for no way.
Offset _toward(Offset way) => way.distance == 0 ? Offset.zero : way / way.distance * 0.8;

/// Where the people's tiles sit in a grid of [columns], people first and in
/// their order: x the column, y the row.
Map<String, Offset> gridPlaces(List<VoicePerson> people, int columns) => {
  for (final (i, p) in people.indexed) p.id: Offset((i % columns).toDouble(), (i ~/ columns).toDouble()),
};

/// Where the people's tiles sit with [focused] shown large over the strip of
/// [others], as on the desktop's stage: the large one above the strip's middle,
/// the others along the strip. A screen takes its place in the strip, with no
/// face to aim.
Map<String, Offset> stagePlaces(VoiceTile focused, List<VoiceTile> others) => {
  if (!focused.screen) focused.person.id: Offset((others.length - 1) / 2, -1),
  for (final (i, t) in others.indexed)
    if (!t.screen) t.person.id: Offset(i.toDouble(), 0),
};

IconData routeIcon(AudioRouteKind? kind) => switch (kind) {
  AudioRouteKind.bluetooth => FLucideIcons.bluetooth,
  AudioRouteKind.wired => FLucideIcons.headphones,
  AudioRouteKind.earpiece => FLucideIcons.ear,
  AudioRouteKind.speaker || null => FLucideIcons.volume2,
};

String routeName(AudioRoute route) => switch (route.kind) {
  AudioRouteKind.speaker => deviceL10n.callRouteSpeaker,
  AudioRouteKind.earpiece => deviceL10n.callRoutePhone,
  AudioRouteKind.wired => deviceL10n.callRouteHeadphones,
  AudioRouteKind.bluetooth => route.label.isEmpty ? 'Bluetooth' : route.label,
};

/// Where the sound plays: switches between the two outputs there are, or,
/// with a headset around, opens the list of outputs under [anchor].
Future<void> pickAudioRoute(BuildContext anchor, VoiceController voice) async {
  final routes = voice.routes.value;
  final available = routes.available;
  final others = available.where((r) => r != routes.current).toList();
  if (available.length == 2 && others.length == 1) {
    await voice.selectRoute(others.single);
    return;
  }
  final picked = await showGlassMenu<AudioRoute>(
    anchor,
    label: anchor.l10n.shellAudioOutput,
    items: [for (final r in available) GlassMenuItem(icon: routeIcon(r.kind), label: routeName(r), value: r)],
  );
  if (picked != null) await voice.selectRoute(picked);
}

/// A tile of the voice stage: a person's, or the [screen] they share.
typedef VoiceTile = ({String key, VoicePerson person, bool screen});

/// The people in voice, a tile each with their camera or their face, and a
/// tile per screen shared. Its layout follows the count: one large, up to
/// three stacked, a 2×2 grid to four, then two columns scrolling. A tap shows a
/// tile large over a strip of the others; another tap, or back, returns.
///
/// [here] says the user's voice is in this room or call: only then are the
/// videos coming in, and their own camera and screen, this place's.
class VoiceStage extends StatefulWidget {
  final List<VoicePerson> people;
  final bool here;
  final EdgeInsets padding;

  /// A long press on someone else's tile: a moderator's options (mobile#416).
  final void Function(VoicePerson person)? onPersonLongPress;
  const VoiceStage({
    required this.people,
    required this.here,
    required this.padding,
    this.onPersonLongPress,
    super.key,
  });

  @override
  State<VoiceStage> createState() => _VoiceStageState();
}

class _VoiceStageState extends State<VoiceStage> {
  String? _focused;

  // A global key per tile's video, by tile key.
  final _videos = <String, GlobalKey>{};

  // For dispose, where the context can't look it up.
  late VoiceController _voice;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _voice = context.voice;
  }

  @override
  void dispose() {
    // What the user watches is what this screen shows: none once it's closed.
    if (widget.here) _voice.stopWatching();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final people = widget.people;
    // People first, so a person's tile index is their place in the grid, for the eyes.
    final tiles = <VoiceTile>[
      for (final p in people) (key: 'person:${p.id}', person: p, screen: false),
      for (final p in people)
        if (p.screenSharing) (key: 'screen:${p.id}', person: p, screen: true),
    ];
    _videos.removeWhere((key, _) => tiles.every((t) => t.key != key));
    // A focused tile that's gone (its person left, or stopped sharing) is forgotten: back, it shows in the grid.
    final focused = tiles.where((t) => t.key == _focused).firstOrNull;
    if (focused == null) _focused = null;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return PopScope(
      canPop: focused == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _focused = null);
      },
      // The new layout comes in alone, not crossfaded with the old: a video
      // can be in one place only, and moves into it by its global key.
      child: TweenAnimationBuilder<double>(
        key: ValueKey(focused?.key),
        tween: Tween(begin: 0, end: 1),
        duration: reduce ? Duration.zero : DuvetTokens.panelIn,
        // The spring's tiny overshoot on the scale only: an opacity can't pass 1.
        builder: (context, t, child) => Opacity(
          opacity: DuvetTokens.decelerate.transform(t),
          child: Transform.scale(scale: 0.97 + 0.03 * DuvetTokens.overshoot.transform(t), child: child),
        ),
        child: focused == null ? _grid(tiles) : _focus(tiles, focused),
      ),
    );
  }

  // A tile's video keeps its widget, and so its renderer, between the grid
  // and the focus: a new one would flash black while it starts.
  Widget? _keep(String tile, Widget? video) =>
      video == null ? null : KeyedSubtree(key: _videos.putIfAbsent(tile, GlobalKey.new), child: video);

  Widget _grid(List<VoiceTile> tiles) => LayoutBuilder(
    builder: (context, box) {
      final n = tiles.length;
      // Three stacked, not two over one beside a hole.
      final columns = n <= 3 ? 1 : 2;
      final places = gridPlaces(widget.people, columns);
      final rows = (n / columns).ceil();
      final fill = (box.maxHeight - widget.padding.vertical - (rows - 1) * 12) / rows;
      final extent = n <= 4 ? math.max(156.0, fill) : 180.0;
      return GridView.builder(
        padding: widget.padding,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          mainAxisExtent: extent,
        ),
        itemCount: n,
        // A tile that moves (someone before it left) keeps its video view.
        findChildIndexCallback: (key) {
          final i = tiles.indexWhere((t) => ValueKey(t.key) == key);
          return i < 0 ? null : i;
        },
        itemBuilder: (context, i) => _tile(tiles[i], places: places, size: extent),
      );
    },
  );

  Widget _focus(List<VoiceTile> tiles, VoiceTile focused) {
    final others = tiles.where((t) => t != focused).toList();
    final places = stagePlaces(focused, others);
    return Padding(
      padding: widget.padding,
      child: Column(
        children: [
          Expanded(child: _tile(focused, places: places, size: 300)),
          if (others.isNotEmpty) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 120,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: others.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, i) => SizedBox(width: 160, child: _tile(others[i], places: places, size: 120)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// [places] are where the people's tiles sit, for the eyes.
  Widget _tile(VoiceTile t, {required Map<String, Offset> places, required double size}) {
    final focused = _focused == t.key;
    void toggle() => setState(() => _focused = focused ? null : t.key);
    return t.screen
        ? _screenTile(t.person, focused: focused, onTap: toggle, key: ValueKey(t.key))
        : _personTile(t.person, places: places, size: size, focused: focused, onTap: toggle, key: ValueKey(t.key));
  }

  Widget _personTile(
    VoicePerson p, {
    required Map<String, Offset> places,
    required double size,
    required bool focused,
    required VoidCallback onTap,
    Key? key,
  }) {
    final voice = context.voice;
    // Only this place's: the user's own capture, else the camera coming in.
    final camera = voice.camera;
    final video = _keep(
      'person:${p.id}',
      !p.camera || !widget.here
          ? null
          : p.isMe && camera != null
          ? camera.preview(mirror: camera.facing == CameraFacing.front)
          : voice.remoteVideos.value
                .where((v) => v.userId == p.id && v.kind == VideoKind.camera)
                .firstOrNull
                ?.view(false),
    );
    final faceSize = (size * 0.4).clamp(48.0, 120.0);
    final faces = VoicePrefsScope.maybeOf(context)?.facesInVoice ?? false;
    final reduce = MediaQuery.disableAnimationsOf(context);
    // The levels tick about five times a second: only the frame and the face
    // follow them, the same video widget passing through untouched.
    return ValueListenableBuilder(
      key: key,
      valueListenable: voice.levels,
      child: video,
      builder: (context, levels, video) {
        final level = levels[p.id] ?? 0;
        final speaking = level > 0 && !p.muted;
        final eyes = eyesToward(widget.people, levels, places)[p.id] ?? Offset.zero;
        return _TileFrame(
          label: [
            p.isMe ? context.l10n.callNameYou(p.name) : p.name,
            if (p.serverDeafened)
              context.l10n.callTileServerDeafened
            else if (p.deafened)
              context.l10n.callTileDeafened
            else if (p.serverMuted)
              context.l10n.callTileServerMuted
            else if (p.muted)
              context.l10n.callTileMuted,
            // Out of this place's voice no video comes in: the camera is only on, not off here.
            if (p.camera)
              widget.here && video == null ? context.l10n.callTileCameraVideoOff : context.l10n.callCameraOn,
            if (speaking) context.l10n.callTileSpeaking,
          ].join(', '),
          name: p.name,
          moderated: p.serverDeafened
              ? FLucideIcons.headphoneOff
              : p.serverMuted
              ? FLucideIcons.micOff
              : null,
          marks: [
            if (p.deafened && !p.serverDeafened)
              FLucideIcons.headphoneOff
            else if (p.muted && !p.serverMuted && !p.serverDeafened)
              FLucideIcons.micOff,
            if (p.camera && video == null) widget.here ? FLucideIcons.videoOff : FLucideIcons.video,
          ],
          speaking: speaking,
          bannerUrl: video == null ? p.bannerUrl : null,
          media: video != null,
          focused: focused,
          onTap: onTap,
          onLongPress: p.isMe || widget.onPersonLongPress == null ? null : () => widget.onPersonLongPress!(p),
          child:
              video ??
              Center(
                child: faces
                    ? VoiceFace(name: p.name, level: speaking ? level : 0, eyeOffset: eyes, size: faceSize)
                    : TweenAnimationBuilder<double>(
                        tween: Tween(end: speaking ? level : 0),
                        duration: reduce ? Duration.zero : const Duration(milliseconds: 150),
                        builder: (context, open, _) => UserAvatar(
                          name: p.name,
                          url: p.avatarUrl,
                          size: faceSize,
                          mouthOpen: open,
                          eyeOffset: eyes,
                        ),
                      ),
              ),
        );
      },
    );
  }

  Widget _screenTile(VoicePerson p, {required bool focused, required VoidCallback onTap, Key? key}) {
    final voice = context.voice;
    final watching = voice.watching.contains(p.id);
    void watch(bool on) => voice.watch(p.id, on: on);
    final viewers = [
      for (final v in widget.people)
        if (v.id != p.id && v.watching.contains(p.id)) v,
    ];
    final Widget content;
    var media = false;
    if (!widget.here) {
      content = _Note(icon: FLucideIcons.monitorUp, text: context.l10n.callLiveScreen);
    } else if (p.isMe) {
      // Not its preview: the screen would show itself, smaller and smaller.
      content = _Note(icon: FLucideIcons.monitorUp, text: context.l10n.callYouAreSharing);
    } else if (!voice.incomingVideo) {
      content = _Note(
        icon: FLucideIcons.videoOff,
        text: context.l10n.callVideoOff,
        action: DuvetButton(label: context.l10n.callTurnOnVideo, onPressed: () => voice.setIncomingVideo(true)),
      );
    } else if (!watching) {
      // Secondary: the speaking ring is the screen's one accent.
      content = Center(
        child: DuvetButton(label: context.l10n.callWatch, icon: FLucideIcons.monitorUp, onPressed: () => watch(true)),
      );
    } else {
      final screen = voice.remoteVideos.value.where((v) => v.userId == p.id && v.kind == VideoKind.screen).firstOrNull;
      media = screen != null;
      content = Stack(
        fit: StackFit.expand,
        children: [
          _keep('screen:${p.id}', screen?.view(false)) ?? _ScreenWait(name: p.name),
          Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: _MediaChip(label: context.l10n.callStopWatching, onTap: () => watch(false)),
            ),
          ),
        ],
      );
    }
    final name = p.isMe ? context.l10n.callStreamOwn : context.l10n.callScreenOf(p.name);
    return _TileFrame(
      key: key,
      label: name,
      name: name,
      marks: const [FLucideIcons.monitorUp],
      media: media,
      focused: focused,
      onTap: onTap,
      buttonsInside: true,
      trailing: _MediaChip(
        icon: FLucideIcons.eye,
        label: '${viewers.length}',
        semanticLabel: context.l10n.callWatchingCount(viewers.length),
        hint: context.l10n.callShowWho,
        media: media,
        onTap: () => _showViewers(context, name, viewers),
      ),
      child: content,
    );
  }
}

/// Who watches a screen share: the eye's tap on its tile.
Future<void> _showViewers(BuildContext context, String screen, List<VoicePerson> viewers) => showGlassSheet<void>(
  context,
  label: context.l10n.callWatching,
  initialSize: 0.4,
  builder: (context, scroll) => ListView(
    controller: scroll,
    children: [
      SheetTitle(title: context.l10n.callWatching, caption: screen),
      if (viewers.isEmpty) ListNote(context.l10n.callStreamNoViewers),
      for (final v in viewers)
        ListRow(
          leading: UserAvatar(name: v.name, url: v.avatarUrl, size: 48),
          title: v.isMe ? context.l10n.callNameYou(v.name) : v.name,
          banner: v.bannerUrl,
        ),
    ],
  ),
);

/// A tile: `base-raised`, `radius-card`, `shadow-raised`, its content
/// clipped to it, its name on a pill, and the `accent-text` ring while its
/// person speaks. It presses like a card. The pill is solid, not glass: a
/// grid that scrolls takes no blur.
class _TileFrame extends StatelessWidget {
  final String label;
  final String name;

  /// Glyphs before the name: muted, deafened, video off.
  final List<IconData> marks;
  final bool speaking;
  final String? bannerUrl;

  /// Whether a video fills it: the name then sits on the media scrim, light
  /// in both themes, since a camera is as likely dark as light.
  final bool media;
  final bool focused;
  final VoidCallback onTap;

  /// Whether screen readers reach the buttons in it (Watch).
  final bool buttonsInside;

  /// After the name pill, which gives way to it: a screen's viewers.
  final Widget? trailing;
  final Widget child;

  /// Before the other marks, in red: a moderator's mute or deafen.
  final IconData? moderated;
  final VoidCallback? onLongPress;
  const _TileFrame({
    this.moderated,
    this.onLongPress,
    required this.label,
    required this.name,
    required this.marks,
    required this.focused,
    required this.onTap,
    required this.child,
    this.speaking = false,
    this.bannerUrl,
    this.media = false,
    this.buttonsInside = false,
    this.trailing,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    final ink = media ? DuvetTokens.mediaInk : colors.foreground;
    final reduce = MediaQuery.disableAnimationsOf(context);
    const radius = BorderRadius.all(Radius.circular(DuvetTokens.radiusCard));
    return Semantics(
      container: true,
      button: true,
      label: label,
      hint: focused ? context.l10n.callShowEveryone : context.l10n.callShowLarge,
      onTap: onTap,
      onLongPress: onLongPress,
      excludeSemantics: !buttonsInside,
      explicitChildNodes: buttonsInside,
      child: Pressable(
        scale: 0.98,
        onTap: onTap,
        onLongPress: onLongPress,
        builder: (context, pressed) => AnimatedContainer(
          duration: reduce ? Duration.zero : DuvetTokens.pressOut,
          curve: DuvetTokens.decelerate,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: colors.card,
            image: memberBanner(context, bannerUrl),
            borderRadius: radius,
            boxShadow: pressed ? null : tokens.shadowRaised,
          ),
          // Over the video, not under it.
          foregroundDecoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: speaking ? tokens.accentText : Colors.transparent, width: 2),
          ),
          child: InsetShadow(
            shadows: pressed ? tokens.shadowPressed : const [],
            borderRadius: radius,
            child: Stack(
              fit: StackFit.expand,
              children: [
                child,
                Align(
                  alignment: Alignment.bottomLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomLeft,
                            heightFactor: 1,
                            child: ExcludeSemantics(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: media ? DuvetTokens.mediaScrim : colors.secondary,
                                  borderRadius: BorderRadius.circular(DuvetTokens.radiusChip),
                                  border: media ? Border.all(color: DuvetTokens.mediaScrimEdge) : null,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (moderated case final icon?) ...[
                                      Icon(icon, size: 16, color: colors.destructive),
                                      const SizedBox(width: 4),
                                    ],
                                    for (final m in marks) ...[Icon(m, size: 16, color: ink), const SizedBox(width: 4)],
                                    Flexible(
                                      child: Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: DuvetType.caption.copyWith(color: ink),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (trailing case final trailing?) ...[const SizedBox(width: 8), trailing],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A small button over a video, as the name pill is: light ink on the media
/// scrim, so it reads on a dark or a light picture and never crowds the tile.
/// Off [media], it's the name pill's `secondary`.
class _MediaChip extends StatelessWidget {
  final String label;
  final IconData? icon;

  /// Read by screen readers in place of [label].
  final String? semanticLabel;
  final String? hint;
  final bool media;
  final VoidCallback onTap;
  const _MediaChip({
    required this.label,
    required this.onTap,
    this.icon,
    this.semanticLabel,
    this.hint,
    this.media = true,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final ink = media ? DuvetTokens.mediaInk : colors.foreground;
    return Semantics(
      container: semanticLabel != null,
      button: true,
      label: semanticLabel,
      hint: hint,
      // Excluded, the Pressable's own tap goes with it.
      onTap: semanticLabel == null ? null : onTap,
      excludeSemantics: semanticLabel != null,
      child: Pressable(
        onTap: onTap,
        builder: (context, _) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: media ? DuvetTokens.mediaScrim : colors.secondary,
            borderRadius: BorderRadius.circular(DuvetTokens.radiusChip),
            border: media ? Border.all(color: DuvetTokens.mediaScrimEdge) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon case final icon?) ...[Icon(icon, size: 16, color: ink), const SizedBox(width: 4)],
              // Wraps in a narrow tile, as it did before the chip had a Row.
              Flexible(
                child: Text(label, style: DuvetType.caption.copyWith(color: ink)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A quiet line in a tile, in `ink-secondary`, with an optional button under it.
class _Note extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? action;
  const _Note({required this.icon, required this.text, this.action});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 24, color: colors.mutedForeground),
            const SizedBox(height: 8),
            Text(
              text,
              textAlign: TextAlign.center,
              style: DuvetType.caption.copyWith(color: colors.mutedForeground),
            ),
            if (action case final action?) ...[const SizedBox(height: 12), action],
          ],
        ),
      ),
    );
  }
}

/// A watched screen whose video hasn't come: a spinner, then after ten
/// seconds, or at once with animations off, a calm note, never an endless spin.
class _ScreenWait extends StatefulWidget {
  final String name;
  const _ScreenWait({required this.name});

  @override
  State<_ScreenWait> createState() => _ScreenWaitState();
}

class _ScreenWaitState extends State<_ScreenWait> {
  late final Timer _timer;
  bool _late = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 10), () => setState(() => _late = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _late || MediaQuery.disableAnimationsOf(context)
      ? _Note(icon: FLucideIcons.monitorUp, text: context.l10n.callWaitingScreen(widget.name))
      : Center(child: FCircularProgress(semanticsLabel: context.l10n.callLoadingScreen));
}

/// The voice options past the bar's: share the screen, where the sound
/// plays, flip or pick the camera, and whether others' video comes in.
Future<void> showVoiceMore(BuildContext context, VoiceController voice) => showGlassDialogSheet<void>(
  context,
  label: context.l10n.callMoreOptions,
  builder: (_) => _VoiceMore(voice: voice),
);

class _VoiceMore extends StatefulWidget {
  final VoiceController voice;
  const _VoiceMore({required this.voice});

  @override
  State<_VoiceMore> createState() => _VoiceMoreState();
}

class _VoiceMoreState extends State<_VoiceMore> {
  late final _cameras = widget.voice.cameras();

  // Closes the sheet, then does [action]: a system prompt (the screen's
  // consent) never comes up over it.
  void _then(Future<void> Function() action) {
    Navigator.of(context).pop();
    unawaited(action());
  }

  @override
  Widget build(BuildContext context) {
    final voice = widget.voice;
    final colors = context.theme.colors;
    return ListenableBuilder(
      listenable: Listenable.merge([voice, voice.routes]),
      builder: (context, _) {
        final routes = voice.routes.value;
        final current = routes.current;
        final reason = voice.canVideo ? null : noVideoReason(voice);
        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Disabled(
                reason: reason,
                child: GlassRow(
                  icon: voice.screenSharing ? FLucideIcons.screenShareOff : FLucideIcons.screenShare,
                  label: voice.screenSharing ? context.l10n.callStopSharing : context.l10n.callShareScreen,
                  onPressed: () => _then(voice.screenSharing ? voice.stopScreenShare : voice.startScreenShare),
                ),
              ),
              if (routes.available.length > 1)
                Builder(
                  builder: (anchor) => GlassRow(
                    icon: routeIcon(current?.kind),
                    label: context.l10n.callSoundPlaysOn,
                    detail: current == null ? context.l10n.callRouteSpeaker : routeName(current),
                    onPressed: () => pickAudioRoute(anchor, voice),
                  ),
                ),
              // Without Video, shown out of reach with why, as Share screen is.
              if (voice.cameraOn || !voice.canVideo)
                _Disabled(
                  reason: reason,
                  child: GlassRow(
                    icon: FLucideIcons.switchCamera,
                    label: context.l10n.callFlipCamera,
                    onPressed: () => _then(voice.switchCamera),
                  ),
                ),
              FutureBuilder(
                future: _cameras,
                builder: (context, cameras) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // One camera is nothing to pick from.
                    if ((cameras.data?.length ?? 0) > 1)
                      for (final c in cameras.data!)
                        _Disabled(
                          reason: reason,
                          child: GlassRow(
                            icon: FLucideIcons.camera,
                            label: c.label.isEmpty ? _facing(c.facing) : c.label,
                            detail: _facing(c.facing),
                            selected: c.id == voice.selectedCameraId,
                            trailing: c.id == voice.selectedCameraId
                                ? Icon(FLucideIcons.check, size: 24, color: context.duvet.accentText)
                                : null,
                            onPressed: () => _then(() => voice.selectCamera(c.id)),
                          ),
                        ),
                  ],
                ),
              ),
              // One node: the switch's state read with its label, once.
              Semantics(
                container: true,
                label: context.l10n.callIncomingVideo,
                hint: context.l10n.callIncomingVideoHint,
                toggled: voice.incomingVideo,
                onTap: () => voice.setIncomingVideo(!voice.incomingVideo),
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => voice.setIncomingVideo(!voice.incomingVideo),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      children: [
                        Icon(FLucideIcons.video, size: 24, color: colors.foreground),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                context.l10n.callIncomingVideo,
                                style: DuvetType.label.copyWith(color: colors.foreground),
                              ),
                              Text(
                                context.l10n.callIncomingVideoHint,
                                style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        DuvetSwitch(
                          label: context.l10n.callIncomingVideo,
                          value: voice.incomingVideo,
                          onChanged: voice.setIncomingVideo,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  static String _facing(CameraFacing facing) => switch (facing) {
    CameraFacing.front => deviceL10n.callCameraFront,
    CameraFacing.back => deviceL10n.callCameraBack,
    CameraFacing.external => deviceL10n.callCameraExternal,
  };
}

/// [child] dimmed and out of reach while there's a [reason], which screen
/// readers hear.
class _Disabled extends StatelessWidget {
  final String? reason;
  final GlassRow child;
  const _Disabled({required this.reason, required this.child});

  @override
  Widget build(BuildContext context) {
    final reason = this.reason;
    if (reason == null) return child;
    return Semantics(
      container: true,
      button: true,
      enabled: false,
      label: child.detail == null ? child.label : '${child.label}, ${child.detail}',
      hint: reason,
      child: ExcludeSemantics(
        child: IgnorePointer(child: Opacity(opacity: 0.5, child: child)),
      ),
    );
  }
}
