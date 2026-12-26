import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import 'data/models.dart';
import 'data/repository.dart';
import 'encryption/safety_number.dart' show askBeforeSending;
import 'forward.dart';
import 'l10n/l10n.dart';
import 'people.dart' show SquareCheck;
import 'theme.dart';
import 'widgets/avatar.dart';
import 'widgets/depth.dart' show Pressable;
import 'widgets/glass.dart';
import 'widgets/rows.dart';

/// Forwards [message], of the chat [from], to the chats the person picks, with a note of theirs if they write one.
/// Answers what there is to tell once it's closed, or null.
Future<String?> showForwardSheet(
  BuildContext context,
  ChatRepository repository, {
  required ChatMessage message,
  required ChatTarget from,
}) async {
  final forwarding = Forwarding(
    repository,
    message: message,
    from: from,
    mayGo: (conversationId) async =>
        context.mounted &&
        await askBeforeSending(
          context,
          repository,
          conversationId,
          nameOf: (userId) => repository.nameOf(userId) ?? deviceL10n.commonSomeone,
        ),
  );
  try {
    await showGlassSheet<void>(
      context,
      label: context.l10n.chatForwardTitle,
      initialSize: 0.92,
      held: forwarding.sending,
      builder: (context, scroll) => _ForwardSheet(repository: repository, forwarding: forwarding, scroll: scroll),
    );
    final went = await forwarding.letGo();
    if (forwarding.done) return deviceL10n.chatForwardDone;
    return went > 0 ? deviceL10n.chatForwardWentAfterAll : null;
  } finally {
    forwarding.dispose();
  }
}

class _ForwardSheet extends StatefulWidget {
  final ChatRepository repository;
  final Forwarding forwarding;
  final ScrollController scroll;
  const _ForwardSheet({required this.repository, required this.forwarding, required this.scroll});

  @override
  State<_ForwardSheet> createState() => _ForwardSheetState();
}

class _ForwardSheetState extends State<_ForwardSheet> {
  /// Taken as it opens: a message that comes meanwhile moves no row under a finger.
  late final _targets = forwardTargets(widget.repository, widget.forwarding.message, widget.forwarding.from);
  final _picked = <ForwardTarget>{};
  final _query = TextEditingController();
  final _note = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    FocusScope.of(context).unfocus();
    final forwarding = widget.forwarding;
    await (forwarding.deliveries.isEmpty
        ? forwarding.send(_targets.where(_picked.contains), _note.text)
        : forwarding.retry());
    if (!mounted || !forwarding.done) return;
    // Something over it (a chat its notification opened): it goes from under that.
    final route = ModalRoute.of(context)!;
    route.isCurrent ? Navigator.of(context).pop() : Navigator.of(context).removeRoute(route);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.forwarding,
    builder: (context, _) {
      final going = widget.forwarding.deliveries;
      return Column(
        children: [
          Expanded(
            child: ListView(
              controller: widget.scroll,
              padding: EdgeInsets.zero,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                SheetTitle(title: context.l10n.chatForwardTitle),
                if (going.isEmpty) ..._pick(context) else for (final d in going) _DeliveryRow(d),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: going.isEmpty ? _compose(context) : _outcome(context),
              ),
            ),
          ),
        ],
      );
    },
  );

  List<Widget> _pick(BuildContext context) {
    final query = _query.text.trim();
    final shown = searchTargets(_targets, query);
    final refused = switch (refusedPlaces(widget.forwarding.message, widget.forwarding.from)) {
      RefusedPlaces.rooms => context.l10n.chatForwardEncryptedOnly,
      RefusedPlaces.conversations => context.l10n.chatForwardEmbedOnly,
      null => null,
    };
    return [
      if (refused != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(refused, style: DuvetType.caption.copyWith(color: context.theme.colors.mutedForeground)),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: SearchField(controller: _query, hint: context.l10n.chatForwardSearch, onChanged: (_) => setState(() {})),
      ),
      for (final t in shown)
        _TargetRow(
          key: ValueKey(t.target.id),
          target: t,
          checked: _picked.contains(t),
          onTap: () => setState(() => _picked.contains(t) ? _picked.remove(t) : _picked.add(t)),
        ),
      if (shown.isEmpty)
        ListNote(query.isEmpty ? context.l10n.chatForwardNoChats : context.l10n.searchNothingFor(query)),
    ];
  }

  List<Widget> _compose(BuildContext context) => [
    DuvetTextField(
      label: context.l10n.chatForwardNote,
      hint: context.l10n.chatForwardNoteAfter,
      controller: _note,
      // As a message's.
      maxLength: 5000,
    ),
    const SizedBox(height: 12),
    DuvetButton(
      label: context.l10n.chatForward,
      variant: ButtonVariant.primary,
      expand: true,
      onPressed: _picked.isEmpty ? null : _send,
    ),
  ];

  List<Widget> _outcome(BuildContext context) => widget.forwarding.sending.value || widget.forwarding.done
      ? [
          DuvetButton(
            label: context.l10n.commonCancel,
            expand: true,
            onPressed: widget.forwarding.cancelled ? null : widget.forwarding.cancel,
          ),
        ]
      : [
          Semantics(
            liveRegion: true,
            child: Text(
              context.l10n.chatForwardFailed,
              style: DuvetType.caption.copyWith(color: context.theme.colors.foreground),
            ),
          ),
          const SizedBox(height: 12),
          DuvetButton(
            label: context.l10n.commonTryAgain,
            variant: ButtonVariant.primary,
            expand: true,
            onPressed: _send,
          ),
          const SizedBox(height: 12),
          DuvetButton(label: context.l10n.commonClose, expand: true, onPressed: () => Navigator.of(context).pop()),
        ];
}

/// A chat's face, its name, and its Space's under a room's; [note] under them, and [trailing] at the end.
class _TargetLine extends StatelessWidget {
  final ForwardTarget target;
  final Widget trailing;
  final Widget? note;
  const _TargetLine({required this.target, required this.trailing, this.note});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          switch (target) {
            ForwardTarget(:final space?) => SpaceIcon(space: space, size: 40),
            ForwardTarget(conversation: ConversationSummary(otherUserId: _?, :final avatarUrl)) => UserAvatar(
              name: target.name,
              url: avatarUrl,
            ),
            _ => const GroupMark(),
          },
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      if (target.space != null)
                        TextSpan(
                          text: '# ',
                          style: TextStyle(color: colors.mutedForeground),
                        ),
                      TextSpan(text: target.name),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DuvetType.rowTitle.copyWith(color: colors.foreground),
                ),
                if (target.space case final space?)
                  Text(
                    space.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                  ),
                ?note,
              ],
            ),
          ),
          const SizedBox(width: 12),
          trailing,
        ],
      ),
    );
  }
}

String _said(ForwardTarget t) => t.space == null ? t.name : '# ${t.name}, ${t.space!.name}';

/// A chat to pick, or picked.
class _TargetRow extends StatelessWidget {
  final ForwardTarget target;
  final bool checked;
  final VoidCallback onTap;
  const _TargetRow({required this.target, required this.checked, required this.onTap, super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    checked: checked,
    label: _said(target),
    excludeSemantics: true,
    onTap: onTap,
    child: Pressable(
      onTap: onTap,
      scale: 1,
      builder: (context, _) => _TargetLine(
        target: target,
        trailing: SquareCheck(checked: checked),
      ),
    ),
  );
}

/// A chat it was sent to: how it went there, and why it didn't.
class _DeliveryRow extends StatelessWidget {
  final Delivery delivery;
  const _DeliveryRow(this.delivery);

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final error = delivery.error;
    final state = switch (delivery.status) {
      DeliveryStatus.waiting => context.l10n.chatForwardWaiting,
      DeliveryStatus.sending => context.l10n.chatForwardSending,
      DeliveryStatus.sent => context.l10n.chatForwardSent,
      DeliveryStatus.failed => context.l10n.chatNotSentShort,
    };
    return Semantics(
      container: true,
      label: [_said(delivery.to), error ?? state].join(', '),
      excludeSemantics: true,
      child: _TargetLine(
        target: delivery.to,
        note: error == null || error == state
            ? null
            : Text(error, style: DuvetType.caption.copyWith(color: colors.destructive)),
        trailing: switch (delivery.status) {
          DeliveryStatus.sending => const FCircularProgress(size: .sm),
          DeliveryStatus.sent => Icon(FLucideIcons.check, size: 20, color: context.duvet.accentText),
          _ => Text(
            state,
            style: DuvetType.caption.copyWith(
              color: delivery.status == DeliveryStatus.failed ? colors.destructive : colors.mutedForeground,
            ),
          ),
        },
      ),
    );
  }
}
