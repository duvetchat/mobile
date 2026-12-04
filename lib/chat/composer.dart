part of '../chat_view.dart';

/// Above the field, inside the bar: what the composer is doing besides a new
/// message. "Replying to **Maya** — text" or "Editing message", 48pt (taller
/// with large text), `base-sunken`, with a close button. It springs up and the field slides
/// down with it.
class _ComposerStrip extends StatelessWidget {
  final MessageReply? reply;
  final bool editing;
  final VoidCallback onClose;

  /// Turns the reply's mention of its author on or off; null hides the toggle.
  final VoidCallback? onToggleMention;
  const _ComposerStrip({required this.reply, required this.editing, required this.onClose, this.onToggleMention});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final reply = this.reply;
    // Around the name, wherever the language puts it.
    final replyingTo = context.l10n.chatReplyingTo('\u0000').split('\u0000');
    final Widget? strip = editing
        ? _strip(
            context,
            key: const ValueKey('edit'),
            icon: FLucideIcons.pencil,
            text: TextSpan(
              text: context.l10n.chatEditingMessage,
              style: TextStyle(color: colors.foreground, fontWeight: FontWeight.w500),
            ),
            closeLabel: context.l10n.chatCancelEditing,
          )
        : reply == null
        ? null
        : _strip(
            context,
            key: ValueKey(reply.messageId),
            text: TextSpan(
              children: [
                TextSpan(text: replyingTo.first),
                TextSpan(
                  text: reply.authorName,
                  style: TextStyle(color: colors.foreground, fontWeight: FontWeight.w500),
                ),
                if (replyingTo.last.isNotEmpty) TextSpan(text: replyingTo.last),
                if (reply.content.isNotEmpty) TextSpan(text: ' — ${reply.content}'),
              ],
            ),
            closeLabel: context.l10n.chatReplyCancel,
            trailing: onToggleMention == null ? null : _mentionToggle(context, reply),
          );
    return AnimatedSize(
      duration: reduce ? Duration.zero : DuvetTokens.replyStrip,
      curve: DuvetTokens.overshoot,
      alignment: Alignment.bottomCenter,
      child: AnimatedSwitcher(
        duration: reduce ? Duration.zero : DuvetTokens.replyStrip,
        reverseDuration: reduce ? Duration.zero : const Duration(milliseconds: 200),
        switchInCurve: DuvetTokens.overshoot,
        switchOutCurve: Curves.easeOut,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.3), end: Offset.zero).animate(animation),
            child: child,
          ),
        ),
        child: strip ?? const SizedBox(width: double.infinity, key: ValueKey('none')),
      ),
    );
  }

  Widget _strip(
    BuildContext context, {
    required Key key,
    required InlineSpan text,
    required String closeLabel,
    IconData? icon,
    Widget? trailing,
  }) {
    final colors = context.theme.colors;
    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            color: colors.secondary,
            borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
          ),
          child: Row(
            children: [
              if (icon != null) ...[
                ExcludeSemantics(child: Icon(icon, size: 16, color: colors.mutedForeground)),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text.rich(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                ),
              ),
              ?trailing,
              IconAction(icon: FLucideIcons.x, label: closeLabel, color: colors.mutedForeground, onPressed: onClose),
            ],
          ),
        ),
      ),
    );
  }

  // The desktop's `@ ON` / `@ OFF`, as search's filter chips look.
  Widget _mentionToggle(BuildContext context, MessageReply reply) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    final on = reply.mentionAuthor;
    // Off, a white card stands out on the light strip: a faint violet blends in. Dark keeps its card.
    final light = colors.brightness == Brightness.light;
    return Semantics(
      container: true,
      button: true,
      toggled: on,
      label: context.l10n.chatMentionNamed(reply.authorName),
      excludeSemantics: true,
      onTap: onToggleMention,
      child: FocusTarget(
        onPressed: onToggleMention,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onToggleMention,
          // The 32pt chip in a 48pt touch target, taller with large text.
          child: Container(
            constraints: const BoxConstraints(minHeight: 32),
            margin: const EdgeInsets.only(left: 8, top: 8, bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on
                  ? tokens.selectedFill
                  : light
                  ? tokens.violetText.withValues(alpha: 0.08)
                  : colors.card,
              borderRadius: BorderRadius.circular(DuvetTokens.radiusChip),
              boxShadow: on || light ? null : tokens.shadowRest,
            ),
            child: Text(
              on ? '@ ON' : '@ OFF',
              style: DuvetType.snippet.copyWith(
                color: on ? tokens.violetText : colors.mutedForeground,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The composer: one `radius-card` field holding exactly four controls,
/// Attach, the text, Emoji and Send. While there's nothing to send, Send is a
/// mic to hold for a voice note; then a 32pt accent square; editing, it saves.
class _ComposerField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final bool canSend;
  final bool editing;
  final void Function(BuildContext anchor) onAttach;
  final VoidCallback onEmoji;
  final VoidCallback onSend;

  /// Holding Send while there's nothing to send, its mic, records a voice
  /// note: no fifth control.
  final VoidCallback onHoldStart;

  /// A screen reader's double tap on the mic: a voice note recorded
  /// hands-free, with its own Cancel and Send, as Add's Voice note starts one.
  final VoidCallback onRecord;
  final ValueChanged<Offset> onHoldMove;
  final VoidCallback onHoldEnd;

  const _ComposerField({
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.canSend,
    required this.editing,
    required this.onAttach,
    required this.onEmoji,
    required this.onSend,
    required this.onHoldStart,
    required this.onRecord,
    required this.onHoldMove,
    required this.onHoldEnd,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    const radius = BorderRadius.all(Radius.circular(DuvetTokens.radiusCard));
    return Container(
      constraints: const BoxConstraints(minHeight: IconAction.tapTarget),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: radius,
        border: Border.all(color: tokens.hairline),
      ),
      child: InsetShadow(
        shadows: tokens.shadowWell,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            // The controls stay on the bottom line as the text grows.
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Builder(
                builder: (anchor) => IconAction(
                  icon: FLucideIcons.plus,
                  label: context.l10n.chatAddMenuLabel,
                  color: colors.mutedForeground,
                  onPressed: editing ? null : () => onAttach(anchor),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    minLines: 1,
                    maxLines: 5,
                    // Return starts a new line, for lists, quotes and code;
                    // only Send sends.
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    textCapitalization: TextCapitalization.sentences,
                    cursorColor: tokens.accentText,
                    style: DuvetType.body.copyWith(color: colors.foreground),
                    decoration: InputDecoration.collapsed(
                      hintText: hint,
                      hintStyle: DuvetType.body.copyWith(color: colors.mutedForeground),
                    ).copyWith(contentPadding: fieldTouchPadding),
                  ),
                ),
              ),
              IconAction(
                icon: FLucideIcons.smilePlus,
                label: context.l10n.mediaPickerLabel,
                color: colors.mutedForeground,
                onPressed: onEmoji,
              ),
              GestureDetector(
                // The button says what holding it does; screen readers record hands-free instead (onRecord).
                excludeFromSemantics: true,
                onLongPressStart: canSend || editing ? null : (_) => onHoldStart(),
                onLongPressMoveUpdate: canSend || editing ? null : (d) => onHoldMove(d.offsetFromOrigin),
                onLongPressEnd: canSend || editing ? null : (_) => onHoldEnd(),
                child: _SendButton(enabled: canSend, editing: editing, onPressed: onSend, onRecord: onRecord),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  final bool enabled;
  final bool editing;
  final VoidCallback onPressed;
  final VoidCallback? onRecord;
  const _SendButton({required this.enabled, required this.editing, required this.onPressed, this.onRecord});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    const radius = BorderRadius.all(Radius.circular(DuvetTokens.radiusField));
    // Nothing to send: a voice note, held to record (or from Add).
    final voice = !enabled && !editing;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled || voice,
      label: editing
          ? context.l10n.chatSaveEdit
          : voice
          ? context.l10n.chatVoiceNoteRecord
          : context.l10n.chatSend,
      excludeSemantics: true,
      // Touch holds the mic to record; a screen reader's double tap records hands-free.
      onTap: enabled
          ? onPressed
          : voice
          ? onRecord
          : null,
      child: FocusTarget(
        // The keyboard's Enter on the mic records hands-free, as a screen reader's double tap does.
        onPressed: voice ? onRecord : null,
        child: Pressable(
          onTap: enabled ? onPressed : null,
          builder: (context, pressed) => SizedBox.square(
            dimension: IconAction.tapTarget,
            child: Center(
              child: AnimatedContainer(
                duration: pressed ? DuvetTokens.pressIn : DuvetTokens.pressOut,
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: enabled ? Duvet.accent : Colors.transparent,
                  borderRadius: radius,
                  boxShadow: enabled && !pressed ? tokens.shadowControl : null,
                ),
                child: InsetShadow(
                  shadows: enabled && pressed ? tokens.shadowPressed : const [],
                  borderRadius: radius,
                  child: Icon(
                    editing
                        ? FLucideIcons.check
                        : voice
                        ? FLucideIcons.mic
                        : FLucideIcons.arrowUp,
                    size: 24,
                    color: enabled ? colors.primaryForeground : colors.mutedForeground,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The composer while recording: the same field, now the time and the voice's
/// level as it comes. Held, it says how to cancel or lock; locked, it has its
/// own Cancel and Send.
class _RecordingField extends StatelessWidget {
  final Duration elapsed;
  final List<double> levels;
  final bool locked;
  final Offset slide;
  final VoidCallback onCancel;
  final VoidCallback onSend;
  const _RecordingField({
    required this.elapsed,
    required this.levels,
    required this.locked,
    required this.slide,
    required this.onCancel,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    const radius = BorderRadius.all(Radius.circular(DuvetTokens.radiusCard));
    final seconds = elapsed.inSeconds;
    final bars = [
      ...List.filled(math.max(0, 24 - levels.length), 0.0),
      ...levels.skip(math.max(0, levels.length - 24)),
    ];
    return Semantics(
      container: true,
      liveRegion: true,
      explicitChildNodes: true,
      label: locked ? context.l10n.chatRecordingSeconds(seconds) : context.l10n.chatRecordingSecondsHint(seconds),
      child: Container(
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: radius,
          border: Border.all(color: tokens.hairline),
        ),
        child: InsetShadow(
          shadows: tokens.shadowWell,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.only(left: 16, right: 4),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Text(
                    clock(elapsed),
                    style: DuvetType.label.copyWith(
                      color: colors.foreground,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ExcludeSemantics(
                    child: ClipRect(
                      child: Transform.translate(
                        offset: Offset(math.min(0, slide.dx), 0),
                        child: Waveform(
                          bars: [for (final b in bars) 0.12 + b * 0.88],
                          color: tokens.accentText,
                          height: 24,
                        ),
                      ),
                    ),
                  ),
                ),
                if (locked) ...[
                  // The mic's opposite, in red: this one throws the recording away.
                  IconAction(
                    icon: FLucideIcons.micOff,
                    label: context.l10n.chatRecordingCancel,
                    color: colors.destructive,
                    onPressed: onCancel,
                  ),
                  Semantics(
                    container: true,
                    button: true,
                    label: context.l10n.chatRecordingSend,
                    excludeSemantics: true,
                    onTap: onSend,
                    child: _SendButton(enabled: true, editing: false, onPressed: onSend),
                  ),
                ] else
                  const SizedBox.square(dimension: IconAction.tapTarget),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Above the recorder while Send is held: how to cancel, send or lock.
class _RecordingHint extends StatelessWidget {
  const _RecordingHint();

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ExcludeSemantics(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(FLucideIcons.chevronLeft, size: 14, color: colors.mutedForeground),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                context.l10n.chatRecordingSlideHint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DuvetType.caption.copyWith(color: colors.mutedForeground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The glass dropdown of mention or emoji suggestions: it drops in on a spring
/// and tells screen readers how many there are.
class _SuggestionsPanel extends StatelessWidget {
  final String label;
  final List<Widget> children;
  const _SuggestionsPanel({required this.label, required this.children});

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: reduce ? Duration.zero : DuvetTokens.dropdownIn,
      reverseDuration: reduce ? Duration.zero : DuvetTokens.panelOut,
      switchInCurve: DuvetTokens.overshoot,
      switchOutCurve: Curves.easeOut,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(animation),
          child: child,
        ),
      ),
      child: children.isEmpty
          ? const SizedBox.shrink(key: ValueKey('none'))
          : Padding(
              key: const ValueKey('some'),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Semantics(
                liveRegion: true,
                label: '$label, ${children.length}',
                explicitChildNodes: true,
                child: GlassSurface(
                  // Up to 300 points, as the desktop's, and scrolled past
                  // that; less on a short screen, the keyboard up.
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: min(
                        300,
                        (MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom) * 0.4,
                      ),
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(8),
                      child: Column(mainAxisSize: MainAxisSize.min, children: children),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

/// The picked files, above the composer, each removable and each markable
/// as a spoiler.
class _AttachmentTray extends StatelessWidget {
  final List<OutgoingFile> files;
  final ValueChanged<OutgoingFile> onRemove;
  final ValueChanged<OutgoingFile> onToggleSpoiler;
  const _AttachmentTray({required this.files, required this.onRemove, required this.onToggleSpoiler});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return SizedBox(
      height: 84,
      child: ListView(
        scrollDirection: Axis.horizontal,
        // Edge to edge, 16 in as the composer is.
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        children: [
          for (final f in files)
            // The thumbnail sits bottom-left; the remove button's whole 40px
            // target fits in the top-right, where taps reach it.
            SizedBox(
              width: 84,
              height: 76,
              child: Stack(
                children: [
                  Positioned(
                    left: 0,
                    bottom: 0,
                    child: Semantics(
                      container: true,
                      image: true,
                      label:
                          '${f.isSpoiler ? '${context.l10n.mediaSpoiler}, ' : ''}${_kind(f.contentType)}, ${f.displayName}',
                      excludeSemantics: true,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
                        child: Container(
                          width: 64,
                          height: 64,
                          color: colors.secondary,
                          child: isPictureType(f.contentType)
                              ? ImageFiltered(
                                  // A spoiler is blurred here, as it'll be covered in the chat.
                                  enabled: f.isSpoiler,
                                  imageFilter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                                  child: Image(
                                    image: ResizeImage(FileImage(File(f.path)), width: 192),
                                    fit: BoxFit.cover,
                                  ),
                                )
                              : Icon(f.contentType.startsWith('video/') ? FLucideIcons.film : FLucideIcons.file),
                        ),
                      ),
                    ),
                  ),
                  if (f.contentType == 'image/gif' || f.contentType == 'image/apng')
                    const Positioned(
                      left: 4,
                      bottom: 4,
                      child: ExcludeSemantics(child: _TrayBadge(text: 'GIF')),
                    ),
                  Positioned(
                    top: 0,
                    left: 44,
                    child: Semantics(
                      container: true,
                      button: true,
                      label: context.l10n.chatFileRemove(f.displayName),
                      excludeSemantics: true,
                      onTap: () => onRemove(f),
                      child: GestureDetector(
                        onTap: () => onRemove(f),
                        behavior: HitTestBehavior.opaque,
                        // 40px to hit, a 22px disc to see, on the thumbnail's corner.
                        child: SizedBox.square(
                          dimension: 40,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 9, top: 1),
                              child: Container(
                                width: 22,
                                height: 22,
                                // A rounded square: circles are for people.
                                decoration: BoxDecoration(
                                  color: colors.foreground,
                                  borderRadius: BorderRadius.circular(DuvetTokens.radiusChip),
                                  border: Border.all(color: colors.background, width: 1.5),
                                ),
                                child: Icon(FLucideIcons.x, size: 13, color: colors.background),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 0,
                    left: 44,
                    child: Semantics(
                      container: true,
                      button: true,
                      toggled: f.isSpoiler,
                      label: context.l10n.chatFileSpoilerLabel(f.displayName),
                      excludeSemantics: true,
                      onTap: () => onToggleSpoiler(f),
                      child: GestureDetector(
                        onTap: () => onToggleSpoiler(f),
                        behavior: HitTestBehavior.opaque,
                        // As the remove button, on the thumbnail's bottom corner.
                        child: SizedBox(
                          width: 40,
                          height: 36,
                          child: Align(
                            alignment: Alignment.bottomLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 9, bottom: 1),
                              child: Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: f.isSpoiler ? colors.primary : const Color(0xB3141416),
                                  borderRadius: BorderRadius.circular(DuvetTokens.radiusChip),
                                  border: Border.all(color: colors.background, width: 1.5),
                                ),
                                child: Icon(
                                  FLucideIcons.eyeOff,
                                  size: 13,
                                  color: f.isSpoiler ? colors.primaryForeground : Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static String _kind(String type) => type == 'image/gif' || type == 'image/apng'
      ? deviceL10n.mediaKindGif
      : isPictureType(type)
      ? deviceL10n.mediaKindPhoto
      : type.startsWith('video/')
      ? deviceL10n.mediaKindVideo
      : deviceL10n.mediaKindFile;
}

class _TrayBadge extends StatelessWidget {
  final String text;
  const _TrayBadge({required this.text});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
    decoration: BoxDecoration(color: const Color(0xB3141416), borderRadius: BorderRadius.circular(6)),
    child: Text(
      text,
      style: DuvetType.tabLabel.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
    ),
  );
}

/// A contact's changed key over a conversation's message box (PLAN-E2E-CLIENTES.md, Task 29; decision 25), in each
/// conversation with them until the person closes it, with their security number to check. For one the person had
/// verified, the strong notice on a danger tint: it says to check before sending, as what goes there next waits for
/// their yes. The desktop's KeyChangeNotice, in the encryption banner's look.
class _KeyChangeNotice extends StatelessWidget {
  const _KeyChangeNotice({required this.name, required this.verified, required this.onVerify, required this.onClose});

  /// The contact, by the name the app shows them.
  final String name;

  /// The person had verified the identity that changed.
  final bool verified;
  final VoidCallback onVerify;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    const radius = BorderRadius.all(Radius.circular(DuvetTokens.radiusField));
    final named = {'name': name};
    final text = [Notice.keyChanged.fill(named), if (verified) Notice.keyChangedVerified.fill(named)].join(' ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        container: true,
        liveRegion: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: verified
                ? Color.alphaBlend(colors.destructive.withValues(alpha: 0.14), colors.secondary)
                : colors.secondary,
            borderRadius: radius,
          ),
          child: InsetShadow(
            shadows: context.duvet.shadowWell,
            borderRadius: radius,
            padding: const EdgeInsets.only(left: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: ExcludeSemantics(
                    child: Icon(
                      FLucideIcons.shieldAlert,
                      size: 16,
                      color: verified ? colors.destructive : colors.foreground,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // The sentence, then its action under it: both wrap, whatever the text's size.
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(text, style: DuvetType.caption.copyWith(color: colors.foreground)),
                      ),
                      Transform.translate(
                        // Its label lines up with the sentence: the action's own padding is 8.
                        offset: const Offset(-8, 0),
                        child: TextAction(label: Notice.verifyNumber.said, onPressed: onVerify),
                      ),
                    ],
                  ),
                ),
                IconAction(icon: FLucideIcons.x, label: closeNotice, onPressed: onClose),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
