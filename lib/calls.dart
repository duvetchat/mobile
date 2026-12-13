import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';

import 'chat_view.dart' show openChat;
import 'data/call_notices.dart';
import 'data/models.dart';
import 'data/repository.dart' show CallEntry, ChatRepository, callsPage;
import 'data/scope.dart';
import 'data/voice.dart';
import 'tabs.dart' show voiceSnippet;
import 'theme.dart';
import 'voice_room.dart';
import 'widgets/avatar.dart';
import 'widgets/chrome.dart';
import 'widgets/duvet_mascot.dart';
import 'widgets/depth.dart';
import 'widgets/rows.dart';
import 'widgets/sheets.dart' show LoadingSkeleton, placeholderRows;
import 'widgets/voice_video.dart';
import 'l10n/l10n.dart';

/// Opens the call screen of [conversationId]'s call.
Future<void> openCall(BuildContext context, String conversationId) => Navigator.of(
  context,
  rootNavigator: true,
).push(MaterialPageRoute<void>(builder: (_) => CallScreen(conversationId: conversationId)));

// Set while a Call button places or joins a call (the members, then the
// permissions): a second tap meanwhile would stack a second call screen. Not
// kept while the screen is up: it covers the buttons, and its push doesn't
// finish if it's removed instead of popped.
bool _placing = false;

/// Calls [conversationId], or joins its call going on, and opens the call
/// screen. A [video] call turns the camera on as the user's voice joins.
Future<void> callConversation(BuildContext context, String conversationId, {bool video = false}) async {
  if (_placing) return;
  final voice = context.voice;
  if (voice.call?.conversationId != conversationId) {
    _placing = true;
    try {
      if (voice.callsInProgress.contains(conversationId)) {
        await voice.joinCall(conversationId, video: video);
      } else {
        await voice.startCall(conversationId, video: video);
      }
    } finally {
      _placing = false;
    }
  }
  if (context.mounted && voice.call?.conversationId == conversationId) await openCall(context, conversationId);
}

/// Whether the user's own call in [conversationId] still rings the others
/// from another of their devices: nothing to join from here until someone
/// answers it, as its device joins then.
bool callingElsewhere(VoiceController voice, String conversationId) =>
    voice.call?.conversationId != conversationId && voice.ownCallRinging(conversationId);

/// "2:05", or "1:02:05".
String callClock(Duration d) {
  final s = d.inSeconds;
  String two(int n) => n.toString().padLeft(2, '0');
  return s >= 3600 ? '${s ~/ 3600}:${two(s ~/ 60 % 60)}:${two(s % 60)}' : '${s ~/ 60}:${two(s % 60)}';
}

/// A call's state in words: calling, connecting, or how long it's been.
String callStatus(VoiceController voice, ActiveCall call, DateTime now) {
  if (call.phase == CallPhase.ringing) return deviceL10n.callIncoming;
  if (call.phase == CallPhase.calling) return deviceL10n.callCalling;
  return switch (voice.target == CallVoice(call.conversationId) ? voice.link : null) {
    VoiceLink.connected => callClock(now.difference(call.connectedAt ?? now)),
    VoiceLink.waiting => deviceL10n.callWaitingForDuvet,
    VoiceLink.reconnecting => deviceL10n.callStatusReconnecting,
    null => deviceL10n.callNotConnected,
    _ => deviceL10n.callStatusConnecting,
  };
}

/// Ticks once a second while built: a call's clock.
mixin _Ticking<T extends StatefulWidget> on State<T> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }
}

/// Builds [builder] again each second, and only it: the clock's text, not the videos around it.
class _EverySecond extends StatefulWidget {
  final WidgetBuilder builder;
  const _EverySecond({required this.builder});

  @override
  State<_EverySecond> createState() => _EverySecondState();
}

class _EverySecondState extends State<_EverySecond> with _Ticking {
  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// The call: who's in it, how long it's been, and the controls. Back keeps
/// the call going; the bar over the tabs brings it back.
class CallScreen extends StatefulWidget {
  final String conversationId;
  const CallScreen({required this.conversationId, super.key});

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  bool _closing = false;

  // The call ended or moved on: this screen goes, wherever it is.
  void _close() {
    if (_closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route == null || !route.isActive) return;
      if (route.isCurrent) {
        Navigator.of(context).pop();
      } else {
        Navigator.of(context).removeRoute(route);
      }
    });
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
        repository.conversations,
        repository.profile,
      ]),
      builder: (context, _) {
        final call = voice.call;
        if (call == null || call.conversationId != widget.conversationId) {
          _close();
          return Scaffold(backgroundColor: colors.background);
        }
        final summary = repository.conversations.value.where((c) => c.id == call.conversationId).firstOrNull;
        final title = summary?.title ?? call.initiatorName;
        String status() => callStatus(voice, call, voice.now());
        final people = voicePeople(repository, voice, call.conversationId);
        final inVoice = voice.target == CallVoice(call.conversationId);
        final media = MediaQuery.of(context);
        return Scaffold(
          backgroundColor: colors.background,
          body: Stack(
            children: [
              Positioned.fill(
                child: call.phase == CallPhase.calling || people.isEmpty
                    ? _EverySecond(
                        builder: (_) => _Waiting(
                          name: title,
                          avatarUrl: summary?.avatarUrl,
                          group: summary?.isGroup == true,
                          status: status(),
                        ),
                      )
                    : VoiceStage(
                        people: people,
                        here: inVoice,
                        padding: EdgeInsets.fromLTRB(
                          16,
                          GlassTopBar.heightOf(context) + 16,
                          16,
                          140 + media.padding.bottom,
                        ),
                      ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: GlassTopBar(
                  onBack: () => Navigator.of(context).maybePop(),
                  title: _EverySecond(
                    builder: (_) {
                      final now = status();
                      return Semantics(
                        label: context.l10n.callWithLabel(title, now),
                        excludeSemantics: true,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                            Text(now, style: DuvetType.caption.copyWith(color: colors.mutedForeground)),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: inVoice
                    ? VoiceControls(
                        voice: voice,
                        onLeave: voice.hangUp,
                        leaveLabel: context.l10n.callHangUp,
                        leaveSemanticLabel: context.l10n.callHangUpLabel,
                      )
                    : GlassChrome(
                        top: false,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + media.padding.bottom),
                          child: Center(
                            child: VoiceButton(
                              icon: FLucideIcons.phoneOff,
                              label: call.phase == CallPhase.calling
                                  ? context.l10n.commonCancel
                                  : context.l10n.callHangUp,
                              semanticLabel: call.phase == CallPhase.calling
                                  ? context.l10n.callCancelLabel
                                  : context.l10n.callHangUpLabel,
                              destructive: true,
                              onPressed: voice.hangUp,
                            ),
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
}

/// While the call rings out: who's called, large; a group, its mark.
class _Waiting extends StatelessWidget {
  final String name;
  final String? avatarUrl;
  final bool group;
  final String status;
  const _Waiting({required this.name, required this.avatarUrl, required this.group, required this.status});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: group ? const GroupMark(size: 120) : UserAvatar(name: name, url: avatarUrl, size: 120),
          ),
          const SizedBox(height: 20),
          Text(name, style: DuvetType.title.copyWith(color: colors.foreground)),
          const SizedBox(height: 4),
          Semantics(
            liveRegion: true,
            child: Text(status, style: DuvetType.body.copyWith(color: colors.mutedForeground)),
          ),
        ],
      ),
    );
  }
}

/// Someone calls: Accept or Decline, full screen, the phone buzzing (not in do not disturb).
class IncomingCallScreen extends StatefulWidget {
  const IncomingCallScreen({super.key});

  @override
  State<IncomingCallScreen> createState() => _IncomingCallScreenState();
}

class _IncomingCallScreenState extends State<IncomingCallScreen> {
  Timer? _buzz;
  ValueListenable<Profile?>? _profile;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _profile = context.repository.profile;
    if (_buzz != null) return;
    _buzzOnce();
    _buzz = Timer.periodic(const Duration(milliseconds: 1500), (_) => _buzzOnce());
  }

  // In do not disturb the call shows without buzzing, as the desktop's doesn't ring (callRings), and a
  // switch to it mid-ring stops the buzz.
  void _buzzOnce() {
    if (_profile?.value?.status == Presence.doNotDisturb) return;
    unawaited(HapticFeedback.heavyImpact());
  }

  @override
  void dispose() {
    _buzz?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repository = context.repository;
    final voice = context.voice;
    final colors = context.theme.colors;
    return ListenableBuilder(
      listenable: Listenable.merge([voice, repository.conversations]),
      builder: (context, _) {
        final call = voice.call;
        if (call == null || call.phase != CallPhase.ringing) return Scaffold(backgroundColor: colors.background);
        final summary = repository.conversations.value.where((c) => c.id == call.conversationId).firstOrNull;
        final group = summary?.isGroup == true;
        // Answer or decline: back doesn't dismiss a ringing call.
        return PopScope(
          canPop: false,
          child: Scaffold(
            backgroundColor: colors.background,
            body: SafeArea(
              child: Column(
                children: [
                  const Spacer(),
                  ExcludeSemantics(
                    // A DM's avatar is the caller's; a group's call shows its caller's.
                    child: UserAvatar(
                      name: call.initiatorName,
                      url: group ? repository.avatarUrl(call.initiatorAvatar) : summary?.avatarUrl,
                      size: 120,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Semantics(
                    header: true,
                    liveRegion: true,
                    label: group
                        ? context.l10n.callIsCallingGroup(call.initiatorName, summary!.title)
                        : context.l10n.callIncomingFrom(call.initiatorName),
                    excludeSemantics: true,
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Text(
                            call.initiatorName,
                            textAlign: TextAlign.center,
                            style: DuvetType.largeTitle.copyWith(color: colors.foreground),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          group ? context.l10n.callCallingGroup(summary!.title) : context.l10n.callIncoming,
                          style: DuvetType.body.copyWith(color: colors.mutedForeground),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(flex: 2),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _AnswerButton(
                        icon: FLucideIcons.phoneOff,
                        label: context.l10n.callDecline,
                        semanticLabel: context.l10n.callDeclineLabel,
                        color: colors.destructive,
                        ink: colors.destructiveForeground,
                        onPressed: voice.declineCall,
                      ),
                      _AnswerButton(
                        icon: FLucideIcons.phone,
                        label: context.l10n.callAccept,
                        semanticLabel: context.l10n.callAcceptLabel,
                        color: Duvet.accent,
                        ink: colors.primaryForeground,
                        onPressed: voice.acceptCall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 48),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Accept and Decline: 72pt filled rounded squares, Accept the screen's
/// accent.
class _AnswerButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String semanticLabel;
  final Color color;
  final Color ink;
  final VoidCallback onPressed;
  const _AnswerButton({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.color,
    required this.ink,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.duvet;
    const radius = BorderRadius.all(Radius.circular(DuvetTokens.radiusCard));
    return Semantics(
      container: true,
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onPressed,
      child: Pressable(
        onTap: onPressed,
        builder: (context, pressed) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: pressed ? DuvetTokens.pressIn : DuvetTokens.pressOut,
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: color,
                borderRadius: radius,
                boxShadow: pressed ? null : tokens.shadowControl,
              ),
              child: InsetShadow(
                shadows: pressed ? tokens.shadowPressed : const [],
                borderRadius: radius,
                child: Center(child: Icon(icon, size: 32, color: ink)),
              ),
            ),
            const SizedBox(height: 8),
            Text(label, style: DuvetType.label.copyWith(color: context.theme.colors.foreground)),
          ],
        ),
      ),
    );
  }
}

/// Voice or a call going on: a glass strip over the tab bar, to go back to
/// it, mute, or leave.
class VoiceBar extends StatefulWidget {
  const VoiceBar({super.key});

  static const height = DuvetTokens.sizeTabBar;

  /// Whether there's something for it to show.
  static bool shows(VoiceController voice) => voice.inVoice;

  @override
  State<VoiceBar> createState() => _VoiceBarState();
}

class _VoiceBarState extends State<VoiceBar> with _Ticking {
  @override
  Widget build(BuildContext context) {
    final repository = context.repository;
    final voice = context.voice;
    final colors = context.theme.colors;
    final call = voice.call;
    final target = voice.target;
    final String title;
    final String status;
    final VoidCallback open;
    switch (target) {
      case RoomVoice(:final spaceId, :final roomId):
        final space = repository.spaces.value.where((s) => s.id == spaceId).firstOrNull;
        final room = space?.rooms.where((r) => r.id == roomId).firstOrNull;
        title = '${room?.name ?? context.l10n.callVoiceFallback}${space == null ? '' : ' · ${space.name}'}';
        status = switch (voice.link) {
          VoiceLink.connected => voice.muted ? context.l10n.callInVoiceMuted : context.l10n.callInVoice,
          VoiceLink.waiting => context.l10n.callWaitingForDuvet,
          VoiceLink.reconnecting => context.l10n.callStatusReconnecting,
          _ => context.l10n.callStatusConnecting,
        };
        open = () {
          if (room != null) openVoiceRoom(context, room);
        };
      case _:
        if (call == null) return const SizedBox.shrink();
        final summary = repository.conversations.value.where((c) => c.id == call.conversationId).firstOrNull;
        title = summary?.title ?? call.initiatorName;
        status = callStatus(voice, call, voice.now());
        open = () => openCall(context, call.conversationId);
    }
    final isCall = target is! RoomVoice;
    // The bar ticks each second, so it follows the ping without listening to it.
    final ping = target != null && voice.link == VoiceLink.connected ? voice.ping.value : null;
    final caption = ping == null ? status : '$status · $ping ms';
    // Desktop's red from 250 ms.
    final poor = ping != null && ping >= 250;
    return GlassChrome(
      top: false,
      child: SizedBox(
        height: VoiceBar.height,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                container: true,
                button: true,
                label: (isCall
                    ? context.l10n.callBarCallLabel(title, caption)
                    : context.l10n.callBarVoiceLabel(title, caption)),
                excludeSemantics: true,
                onTap: open,
                child: Pressable(
                  onTap: open,
                  scale: 1,
                  // The bar's full height, so all of it opens; no vertical padding: two
                  // lines (≈41) fit the 56 bar up to ~1.38× text.
                  builder: (context, _) => Container(
                    height: VoiceBar.height,
                    padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                    child: Row(
                      children: [
                        Icon(
                          isCall ? FLucideIcons.phoneCall : FLucideIcons.volume2,
                          size: 24,
                          color: colors.foreground,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: DuvetType.rowTitle.copyWith(color: colors.foreground),
                              ),
                              Text(
                                caption,
                                maxLines: 1,
                                style: DuvetType.caption.copyWith(
                                  color: poor ? colors.destructive : colors.mutedForeground,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (target != null)
              IconAction(
                icon: voice.muted ? FLucideIcons.micOff : FLucideIcons.mic,
                label: voice.muted ? context.l10n.callUnmute : context.l10n.callMute,
                onPressed: voice.toggleMute,
              ),
            IconAction(
              icon: FLucideIcons.phoneOff,
              label: isCall ? context.l10n.callHangUp : context.l10n.settingsSoundLeaveVoice,
              color: colors.destructive,
              onPressed: voice.leave,
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

/// Over the signed-in app: shows the incoming call screen while a call
/// rings, the call screen once it's answered here, and voice's notices as
/// toasts.
class VoiceListener extends StatefulWidget {
  final Widget child;
  const VoiceListener({required this.child, super.key});

  @override
  State<VoiceListener> createState() => _VoiceListenerState();
}

class _VoiceListenerState extends State<VoiceListener> {
  VoiceController? _voice;
  StreamSubscription<String>? _notices;
  Route<void>? _ringing;
  NavigatorState? _navigator;
  String? _ringingFor;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final voice = context.voice;
    if (identical(voice, _voice)) return;
    _voice?.removeListener(_changed);
    _notices?.cancel();
    _voice = voice..addListener(_changed);
    _notices = voice.notices.listen((text) {
      if (mounted) showFToast(context: context, title: Text(text), duration: const Duration(seconds: 4));
    });
    // A call may ring already: its screen goes up once this frame is built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _changed();
    });
  }

  @override
  void dispose() {
    _voice?.removeListener(_changed);
    _notices?.cancel();
    // Signed out while a call rang: its screen goes too, after this frame.
    final route = _ringing;
    final navigator = _navigator;
    if (route != null && navigator != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (navigator.mounted && route.isActive) navigator.removeRoute(route);
      });
    }
    super.dispose();
  }

  void _changed() {
    final call = _voice?.call;
    final ringing = call?.phase == CallPhase.ringing ? call!.conversationId : null;
    if (ringing == _ringingFor) return;
    final was = _ringingFor;
    _ringingFor = ringing;
    final navigator = _navigator = Navigator.of(context, rootNavigator: true);
    if (_ringing case final route?) {
      _ringing = null;
      if (route.isActive) navigator.removeRoute(route);
    }
    if (ringing != null) {
      final route = _ringing = MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => const IncomingCallScreen(),
      );
      unawaited(navigator.push(route));
    } else if (was != null && call?.conversationId == was && call?.phase == CallPhase.connected) {
      // Answered here: the call screen.
      unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => CallScreen(conversationId: was))));
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The Calls tab's list: the user's calls, the newest first, as the API keeps them ([ChatRepository.calls]), whichever
/// of their devices was in each, as the desktop's Calls tab lists them. The newest page loads each time the list shows
/// (its tab opened, the chat over it closed, the app back in front) and as a call ends while it does, the next as the
/// list reaches its end.
class CallHistoryList extends StatefulWidget {
  const CallHistoryList({super.key});

  /// What a call's row says of it, from its [notice], for the user [me], and whether they missed it: the tab's own
  /// words, shorter than the notice's sentence in the chat. How long it lasted counts its ringing, as the notice's does.
  static ({String line, bool missed}) describe(ChatMessage notice, String? me) {
    final call = notice.call!;
    final caller = notice.authorId ?? '';
    return switch (callNoticeCase(call, caller, me)) {
      CallNoticeCase.joined => (
        line: '${caller == me ? deviceL10n.callOutgoing : deviceL10n.callIncomingShort} · ${callClock(call.duration)}',
        missed: false,
      ),
      CallNoticeCase.unanswered => (line: deviceL10n.callNoAnswer, missed: false),
      CallNoticeCase.missed || CallNoticeCase.missedUnanswered => (line: deviceL10n.callMissed, missed: true),
    };
  }

  @override
  State<CallHistoryList> createState() => _CallHistoryListState();
}

class _CallHistoryListState extends State<CallHistoryList> {
  ChatRepository? _repository;
  late final AppLifecycleListener _lifecycle;

  /// The calls loaded, the newest first; null until the first page comes.
  List<CallEntry>? _calls;

  /// Whether a page may follow the last one loaded.
  bool _more = false;
  bool _loadingMore = false;
  bool _failed = false;

  /// Whether the list shows: its tab open, nothing over it.
  bool _shown = false;

  /// How many times the newest page was asked for: only the last one's answer counts.
  int _asks = 0;

  /// The notices it was asked for again over, each once ([_onLatest]).
  final _noticed = <String>{};

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_shown) unawaited(_loadNewest());
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repository = context.repository;
    if (!identical(repository, _repository)) {
      _repository?.latest.removeListener(_onLatest);
      _repository = repository..latest.addListener(_onLatest);
    }
    // As the app's icon tells: an IndexedStack's hidden tab reads as invisible; a covered route, as ticker-less. The
    // home builds its tabs before they're opened.
    final shown = Visibility.of(context) && TickerMode.valuesOf(context).enabled;
    if (shown && !_shown) unawaited(_loadNewest());
    _shown = shown;
  }

  @override
  void dispose() {
    _repository?.latest.removeListener(_onLatest);
    _lifecycle.dispose();
    super.dispose();
  }

  // The newest page takes the place of the calls the list had up to its end, so one the API no longer gives (its notice
  // deleted) goes. The pages past it stay, where the list may be scrolled to, unless more calls came since than it
  // holds: it ends before them then, and they load again after it.
  Future<void> _loadNewest() async {
    final ask = ++_asks;
    try {
      final page = await _repository!.calls();
      if (!mounted || ask != _asks) return;
      setState(() {
        final calls = _calls ?? const <CallEntry>[];
        _more = page.length >= callsPage;
        final end = _more ? calls.indexWhere((c) => c.notice.id == page.last.notice.id) : -1;
        _calls = [...page, if (end >= 0) ...calls.skip(end + 1)];
        _failed = false;
      });
      // Those that ended while the first page was on its way.
      _onLatest();
    } catch (e) {
      debugPrint('calls: $e');
      if (mounted && ask == _asks) setState(() => _failed = true);
    }
  }

  Future<void> _loadMore() async {
    final calls = _calls;
    if (calls == null || calls.isEmpty || !_more || _loadingMore) return;
    _loadingMore = true;
    try {
      final page = await _repository!.calls(before: calls.last.notice.id);
      if (!mounted) return;
      setState(() {
        _calls = _merged(_calls ?? calls, page);
        _more = page.length >= callsPage;
      });
    } catch (e) {
      // Not asked for again at each build of the last row (the voice's changes rebuild them): once the newest page
      // loads again, as the list shows next.
      debugPrint('calls: $e');
      _more = false;
    } finally {
      _loadingMore = false;
    }
  }

  /// A call's notice came as its chat's newest message: the API says whether the call is the user's, as a group's from
  /// before they joined it isn't.
  void _onLatest() {
    final calls = _calls;
    if (calls == null || !_shown) return;
    final newest = calls.firstOrNull?.notice.createdAt;
    final came = [
      for (final m in _repository!.latest.value.values)
        if (m.call != null && (newest == null || m.createdAt.isAfter(newest)) && _noticed.add(m.id)) m,
    ];
    if (came.isNotEmpty) unawaited(_loadNewest());
  }

  /// [a] and [b] as one list, each call once, the newest first.
  static List<CallEntry> _merged(List<CallEntry> a, List<CallEntry> b) {
    final ids = <String>{};
    return [
      for (final c in [...a, ...b])
        if (ids.add(c.notice.id)) c,
    ]..sort((x, y) => y.notice.createdAt.compareTo(x.notice.createdAt));
  }

  @override
  Widget build(BuildContext context) {
    final calls = _calls;
    if (calls == null && _failed) {
      // As a chat whose messages couldn't load says it.
      return SliverFillRemaining(
        hasScrollBody: false,
        child: EmptyState(
          mascot: MascotState.oops,
          text: context.l10n.callHistoryLoadFailed,
          action: DuvetButton(
            label: context.l10n.commonTryAgain,
            onPressed: () {
              setState(() => _failed = false);
              unawaited(_loadNewest());
            },
          ),
        ),
      );
    }
    if (calls == null) {
      return SliverPadding(
        padding: const EdgeInsets.only(top: 8),
        sliver: SliverToBoxAdapter(
          child: LoadingSkeleton(label: context.l10n.callHistoryLoading, children: placeholderRows(avatar: 48)),
        ),
      );
    }
    final repository = context.repository;
    final voice = context.voice;
    return ListenableBuilder(
      listenable: Listenable.merge([repository.conversations, repository.profile, voice]),
      builder: (context, _) {
        final summaries = {for (final c in repository.conversations.value) c.id: c};
        final me = repository.profile.value?.id;
        // A group left takes its calls with it, as from the desktop's.
        final listed = [
          for (final c in calls)
            if (summaries.containsKey(c.conversationId)) c,
        ];
        if (listed.isEmpty) {
          return SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(mascot: MascotState.empty, text: context.l10n.callHistoryEmpty),
          );
        }
        return SliverPadding(
          padding: const EdgeInsets.only(top: 8),
          sliver: SliverList.builder(
            itemCount: listed.length,
            itemBuilder: (context, i) {
              if (i == listed.length - 1) unawaited(_loadMore());
              final (:conversationId, :notice) = listed[i];
              final (:line, :missed) = CallHistoryList.describe(notice, me);
              final summary = summaries[conversationId]!;
              return _CallRow(
                key: ValueKey(notice.id),
                title: summary.title,
                snippet: line,
                missed: missed,
                at: notice.call!.startedAt,
                avatarUrl: summary.avatarUrl,
                // A DM's row shows the other person; a group's, the group's mark, as the desktop's calls have it.
                group: summary.otherUserId == null,
                onOpen: () => openChat(context, ConversationTarget(conversationId), summary.title),
                // As the banner's Join, it waits for someone to answer the
                // user's own call ringing from another device.
                onCall: callingElsewhere(voice, conversationId)
                    ? null
                    : () => callConversation(context, conversationId),
              );
            },
          ),
        );
      },
    );
  }
}

class _CallRow extends StatelessWidget {
  final String title;
  final String snippet;

  /// The user missed it: the row reads like an unread chat.
  final bool missed;

  /// When it started ringing.
  final DateTime at;
  final String? avatarUrl;
  final bool group;
  final VoidCallback onOpen;
  final VoidCallback? onCall;
  const _CallRow({
    required this.title,
    required this.snippet,
    required this.missed,
    required this.at,
    required this.avatarUrl,
    required this.group,
    required this.onOpen,
    required this.onCall,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: ListRow(
          leading: group ? const GroupMark(size: 48) : UserAvatar(name: title, url: avatarUrl, size: 48),
          title: title,
          snippet: snippet,
          trailing: shortTime(at),
          // A missed call reads like an unread chat: weight, never a dot.
          unread: missed,
          onTap: onOpen,
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(right: 8),
        child: IconAction(icon: FLucideIcons.phone, label: context.l10n.callNamed(title), onPressed: onCall),
      ),
    ],
  );
}

/// A conversation's call, in its chat's top bar: "Call in progress", with
/// who is in it, and Join; "You’re in this call · Open" for the one here; or
/// "Calling from another device", with nothing to join yet, while the user's
/// own call still rings the others from there. A `base-sunken` strip, as the
/// connection banner is.
class CallBanner extends StatelessWidget {
  final String conversationId;
  const CallBanner({required this.conversationId, super.key});

  /// Whether [conversationId] has a call to show.
  static bool shows(VoiceController voice, String conversationId) =>
      voice.callsInProgress.contains(conversationId) || voice.call?.conversationId == conversationId;

  @override
  Widget build(BuildContext context) {
    final voice = context.voice;
    final colors = context.theme.colors;
    final mine = voice.call?.conversationId == conversationId && voice.call?.phase != CallPhase.ringing;
    final elsewhere = callingElsewhere(voice, conversationId);
    final text = mine
        ? context.l10n.callYouAreInThisCall
        : elsewhere
        ? context.l10n.peopleConversationCallingElsewhere
        : voice.participants(conversationId).isEmpty
        ? context.l10n.callInProgress
        : context.l10n.callInProgressWith(voiceSnippet(context.repository, voice, conversationId));
    const radius = BorderRadius.all(Radius.circular(DuvetTokens.radiusField));
    return Container(
      height: 36,
      decoration: BoxDecoration(color: colors.secondary, borderRadius: radius),
      child: InsetShadow(
        shadows: context.duvet.shadowWell,
        borderRadius: radius,
        padding: EdgeInsets.only(left: 12, right: elsewhere ? 12 : 0),
        child: Row(
          children: [
            ExcludeSemantics(child: Icon(FLucideIcons.phoneCall, size: 16, color: colors.foreground)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DuvetType.caption.copyWith(color: colors.foreground),
              ),
            ),
            // The user's voice would be in it alone: the device that placed
            // it joins at the first answer.
            if (!elsewhere)
              TextAction(
                label: mine ? context.l10n.commonOpen : context.l10n.commonJoin,
                onPressed: () => mine ? openCall(context, conversationId) : callConversation(context, conversationId),
              ),
          ],
        ),
      ),
    );
  }
}
