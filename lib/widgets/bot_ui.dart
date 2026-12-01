import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../data/images.dart';
import '../data/models.dart';
import '../data/scope.dart';
import '../theme.dart';
import 'depth.dart';
import 'glass.dart';
import 'attachment_link.dart';
import 'link_embeds.dart' show InviteCardSkeleton;
import 'media.dart';
import 'message_content.dart';
import 'rows.dart';
import 'skeleton.dart';
import '../l10n/l10n.dart';

/// The choices a select offers: its own options, or the chat's members,
/// rooms or roles.
typedef SelectChoices = List<ComponentOption> Function(UiComponent select);

/// A bot's message components: rows of buttons and selects, texts, sections
/// and containers. Using one tells the bot; a modal it answers with opens.
class BotComponents extends StatefulWidget {
  final List<UiComponent> components;
  final MessageDirectory directory;
  final SelectChoices choices;

  /// Their message, whose files they show.
  final String messageId;

  /// Uses a button (no values) or a select (its values).
  final Future<void> Function(UiComponent component, List<String>? values) onUse;
  const BotComponents({
    required this.components,
    required this.directory,
    required this.choices,
    required this.onUse,
    required this.messageId,
    super.key,
  });

  @override
  State<BotComponents> createState() => _BotComponentsState();
}

class _BotComponentsState extends State<BotComponents> {
  String? _busy;

  Future<void> _use(UiComponent c, List<String>? values) async {
    if (_busy != null) return;
    setState(() => _busy = c.customId);
    try {
      await widget.onUse(c, values);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _pick(UiComponent select) async {
    final options = widget.choices(select);
    final picked = await showSelectSheet(context, select: select, options: options, directory: widget.directory);
    if (picked != null) await _use(select, picked);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (i, c) in widget.components.indexed)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
          child: _component(context, c),
        ),
    ],
  );

  Widget _component(BuildContext context, UiComponent c) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    switch (c.type) {
      case ComponentKind.actionRow:
        return Wrap(spacing: 8, runSpacing: 8, children: [for (final child in c.children) _component(context, child)]);
      case ComponentKind.button:
        return _BotButton(
          component: c,
          directory: widget.directory,
          busy: _busy != null && _busy == c.customId,
          onPressed: () => _use(c, null),
        );
      case final t when ComponentKind.selects.contains(t):
        final chosen = [
          for (final o in widget.choices(c))
            if (o.isDefault) o.label,
        ];
        return Semantics(
          container: true,
          button: true,
          enabled: !c.disabled,
          label: c.placeholder ?? context.l10n.botChoose,
          value: chosen.join(', '),
          excludeSemantics: true,
          onTap: c.disabled ? null : () => _pick(c),
          child: GestureDetector(
            onTap: c.disabled ? null : () => _pick(c),
            child: Container(
              width: 268,
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
                border: Border.all(color: tokens.hairline),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      chosen.isEmpty ? (c.placeholder ?? context.l10n.botChoose) : chosen.join(', '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DuvetType.body.copyWith(
                        color: chosen.isEmpty ? colors.mutedForeground : colors.foreground,
                      ),
                    ),
                  ),
                  if (_busy != null && _busy == c.customId)
                    const FCircularProgress(size: .sm)
                  else
                    Icon(FLucideIcons.chevronDown, size: 16, color: colors.mutedForeground),
                ],
              ),
            ),
          ),
        );
      case ComponentKind.textDisplay:
        return MessageText(
          content: c.content ?? '',
          directory: widget.directory,
          style: DuvetType.body.copyWith(color: colors.foreground),
        );
      case ComponentKind.section:
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final child in c.children) _component(context, child)],
              ),
            ),
            if (c.accessory case final a?) ...[const SizedBox(width: 12), _component(context, a)],
          ],
        );
      case ComponentKind.container:
        return Container(
          width: 300,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(DuvetTokens.radiusCard),
            boxShadow: tokens.shadowRaised,
          ),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: _Spoiler(
                  hidden: c.spoiler,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (i, child) in c.children.indexed)
                        Padding(
                          padding: EdgeInsets.only(top: i == 0 ? 0 : 12),
                          child: _component(context, child),
                        ),
                    ],
                  ),
                ),
              ),
              // Its accent color, as the desktop's left border.
              if (c.accentColor case final accent?)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 4,
                  child: ColoredBox(color: Color(0xFF000000 | (accent & 0xFFFFFF))),
                ),
            ],
          ),
        );
      case ComponentKind.file:
        final url = c.mediaUrl;
        if (url == null) return const SizedBox.shrink();
        return _Spoiler(
          hidden: c.spoiler,
          child: MessageAttachments(
            messageId: widget.messageId,
            maxWidth: 268,
            attachments: [
              MessageAttachment(
                id: c.mediaAttachmentId ?? url,
                filename: c.fileName ?? 'file',
                contentType: 'application/octet-stream',
                url: url,
                sizeBytes: c.fileSize ?? 0,
              ),
            ],
          ),
        );
      case ComponentKind.separator:
        return Container(height: 1, width: 268, color: tokens.hairline);
      case ComponentKind.thumbnail:
        final url = c.mediaUrl;
        if (url == null) return const SizedBox.shrink();
        return _Spoiler(
          hidden: c.spoiler,
          child: _Enlargeable(
            pictures: [_picture(url, c.description, c.mediaAttachmentId)],
            child: ClipRRect(
              borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
              child: _MediaImage(
                picture: _picture(url, c.description, c.mediaAttachmentId),
                width: 64,
                height: 64,
                fit: BoxFit.cover,
              ),
            ),
          ),
        );
      case ComponentKind.mediaGallery:
        // A video item: a dark tile with a play mark that plays it full
        // screen, from the link the API gave.
        Widget video(GalleryItem item, double width, double height) {
          void open() => openVideo(
            context,
            MessageAttachment(
              id: item.url,
              filename: context.l10n.mediaKindVideo,
              contentType: item.contentType!,
              url: item.url,
            ),
          );
          return Semantics(
            container: true,
            button: true,
            label: context.l10n.mediaKindVideo,
            excludeSemantics: true,
            onTap: open,
            child: GestureDetector(
              onTap: open,
              child: Container(
                width: width,
                height: height,
                decoration: BoxDecoration(
                  color: videoBackdrop,
                  borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
                ),
                child: const Center(child: PlayMark()),
              ),
            ),
          );
        }
        bool isVideo(GalleryItem item) => item.contentType?.startsWith('video/') ?? false;
        MessageAttachment pictureOf(GalleryItem item) =>
            _picture(item.url, item.description, item.attachmentId, item.contentType);
        // Its pictures, to swipe between full screen, as a message's are. A
        // spoiler opens alone: a swipe mustn't show one still covered here.
        bool swiped(GalleryItem item) => !isVideo(item) && !item.spoiler;
        final pictures = [
          for (final item in c.gallery)
            if (swiped(item)) pictureOf(item),
        ];
        // The item at [at] in the gallery: by its place, as two can share a link.
        Widget picture(int at, Widget image) {
          final item = c.gallery[at];
          return _Spoiler(
            hidden: item.spoiler,
            child: _Enlargeable(
              pictures: item.spoiler ? [pictureOf(item)] : pictures,
              index: item.spoiler ? 0 : c.gallery.take(at).where(swiped).length,
              child: image,
            ),
          );
        }
        // One picture shows whole, at its own ratio (the desktop's
        // object-contain); several are square thumbnails.
        if (c.gallery.length == 1) {
          final item = c.gallery.single;
          if (isVideo(item)) return _Spoiler(hidden: item.spoiler, child: video(item, 268, 268 * 168 / 248));
          return picture(
            0,
            ClipRRect(
              borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
              child: _MediaImage(
                picture: pictureOf(item),
                width: 268,
                // Decoded at its shown width: a big GIF's every frame at full size runs the phone out of memory.
                cacheWidth: (268 * MediaQuery.devicePixelRatioOf(context)).round(),
                fit: BoxFit.contain,
                broken: 128,
              ),
            ),
          );
        }
        return Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final (at, item) in c.gallery.indexed)
              if (isVideo(item))
                _Spoiler(hidden: item.spoiler, child: video(item, 128, 128))
              else
                picture(
                  at,
                  ClipRRect(
                    borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
                    child: _MediaImage(picture: pictureOf(item), width: 128, height: 128, fit: BoxFit.cover),
                  ),
                ),
          ],
        );
      default:
        return const SizedBox.shrink();
    }
  }
}

/// A component's picture as a file the viewer opens: the message's own file,
/// when it carries it, so its link renews.
MessageAttachment _picture(String url, String? description, String? attachmentId, [String? contentType]) =>
    MessageAttachment(
      id: attachmentId ?? url,
      filename: description ?? deviceL10n.mediaImage,
      contentType: contentType ?? 'image/png',
      url: url,
    );

/// A component's picture inline. One the message carries (an attachment, its
/// link signed for a day) gets a new link when it's about to expire or the API
/// refuses it, as a message's own pictures do; any other loads as it is.
class _MediaImage extends StatelessWidget {
  final MessageAttachment picture;
  final double width;
  final double? height;
  final BoxFit fit;
  final int? cacheWidth;

  /// The side of the box left where it failed to load.
  final double? broken;
  const _MediaImage({
    required this.picture,
    required this.width,
    this.height,
    required this.fit,
    this.cacheWidth,
    this.broken,
  });

  @override
  Widget build(BuildContext context) {
    // A pulse in its box until it shows: a Wrap's height is unbounded, so the box is sized.
    final loading = SkeletonBox(width: broken ?? width, height: broken ?? height ?? width);
    Widget image(String url, VoidCallback? refused) => Image(
      image: cachedImage(url, cacheWidth: cacheWidth),
      width: width,
      height: height,
      fit: fit,
      frameBuilder: (_, child, frame, sync) => frame == null && !sync ? loading : child,
      errorBuilder: (_, error, _) {
        if (error is NetworkImageLoadException && error.statusCode == 403) refused?.call();
        return SizedBox(width: broken ?? width, height: broken ?? height ?? width);
      },
    );
    // Its id is its link when it isn't the message's file: nothing to renew.
    if (picture.id == picture.url) return image(picture.url, null);
    return AttachmentLinkBuilder(
      attachment: picture,
      // Its own box while a new link comes.
      waiting: loading,
      builder: (context, url, refused) => image(url, refused),
    );
  }
}

/// A thumbnail or a gallery's picture: a tap opens [pictures] full screen,
/// at [index], as the desktop's click enlarges it.
class _Enlargeable extends StatelessWidget {
  final List<MessageAttachment> pictures;
  final int index;
  final Widget child;
  const _Enlargeable({required this.pictures, this.index = 0, required this.child});

  @override
  Widget build(BuildContext context) {
    void open() => openImageViewer(context, pictures, index);
    return Semantics(
      container: true,
      image: true,
      button: true,
      label: pictures[index].filename,
      excludeSemantics: true,
      onTap: open,
      onTapHint: context.l10n.tapHintOpen,
      // Opaque: a picture that failed to load still opens on a tap.
      child: FocusTarget(
        onPressed: open,
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: open, child: child),
      ),
    );
  }
}

/// A component or a gallery's item marked as a spoiler: blurred under a
/// "Spoiler" badge until a tap reveals it, as the desktop's `SpoilerCover`;
/// what it hides takes no taps meanwhile.
class _Spoiler extends StatefulWidget {
  final bool hidden;
  final Widget child;
  const _Spoiler({required this.hidden, required this.child});

  @override
  State<_Spoiler> createState() => _SpoilerState();
}

class _SpoilerState extends State<_Spoiler> {
  bool _revealed = false;

  void _reveal() => setState(() => _revealed = true);

  @override
  Widget build(BuildContext context) {
    if (!widget.hidden || _revealed) return widget.child;
    return Semantics(
      container: true,
      button: true,
      label: context.l10n.mediaSpoiler,
      excludeSemantics: true,
      onTap: _reveal,
      onTapHint: context.l10n.tapHintReveal,
      child: FocusTarget(
        onPressed: _reveal,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _reveal,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
            child: Stack(
              children: [
                IgnorePointer(
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16, tileMode: TileMode.decal),
                    child: widget.child,
                  ),
                ),
                Positioned.fill(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: const Color(0xB3141416), borderRadius: BorderRadius.circular(6)),
                      child: Text(
                        context.l10n.mediaSpoiler,
                        style: DuvetType.tabLabel.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                      ),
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

/// A bot's button, in Duvet's three variants: Primary for the bot's primary
/// and success, Destructive for danger, Secondary otherwise; a link opens.
class _BotButton extends StatelessWidget {
  final UiComponent component;
  final MessageDirectory directory;
  final bool busy;
  final VoidCallback onPressed;
  const _BotButton({required this.component, required this.directory, required this.busy, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final c = component;
    // A custom emoji is drawn; a Unicode one goes in the text.
    final picture = _customEmoji(context, directory, c.emoji, c.emojiId, 24);
    final text = [if (picture == null) ?c.emoji, ?c.label].join(' ');
    final link = c.style == ButtonStyleKind.link;
    return DuvetButton(
      label: text.isEmpty ? c.emoji ?? context.l10n.botButton : text,
      leading: picture,
      icon: link ? FLucideIcons.externalLink : null,
      busy: busy,
      variant: switch (c.style) {
        ButtonStyleKind.primary || ButtonStyleKind.success => ButtonVariant.primary,
        ButtonStyleKind.danger => ButtonVariant.destructive,
        _ => ButtonVariant.secondary,
      },
      onPressed: c.disabled
          ? null
          : link
          ? switch (Uri.tryParse(c.url ?? '')) {
              final u? when u.scheme == 'http' || u.scheme == 'https' => () => MessageText.launch(u),
              _ => null,
            }
          : onPressed,
    );
  }
}

/// A custom emoji's picture, of any Space ([MessageDirectory.emojiImageOf]), at [size]; null for a Unicode one, or
/// one there's no picture for. Its name stands in if it can't load.
Widget? _customEmoji(BuildContext context, MessageDirectory directory, String? name, String? id, double size) =>
    switch (id == null ? null : directory.emojiImageOf(id)) {
      null => null,
      final url => Image(
        image: cachedImage(url, cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round()),
        width: size,
        height: size,
        fit: BoxFit.contain,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => Text(':${name ?? 'emoji'}:'),
      ),
    };

/// A select's choices in a glass sheet: one, or as many as it takes, with
/// Done. Answers the values chosen. [directory] draws the options' custom emojis.
Future<List<String>?> showSelectSheet(
  BuildContext context, {
  required UiComponent select,
  required List<ComponentOption> options,
  MessageDirectory directory = MessageDirectory.empty,
}) => showGlassSheet<List<String>>(
  context,
  label: select.placeholder ?? context.l10n.botChoose,
  builder: (context, scroll) => _Select(select: select, options: options, directory: directory, scroll: scroll),
);

class _Select extends StatefulWidget {
  final UiComponent select;
  final List<ComponentOption> options;
  final MessageDirectory directory;
  final ScrollController scroll;
  const _Select({required this.select, required this.options, required this.directory, required this.scroll});

  @override
  State<_Select> createState() => _SelectState();
}

class _SelectState extends State<_Select> {
  late final _chosen = {
    for (final o in widget.options)
      if (o.isDefault) o.value,
  };

  int get _max => widget.select.maxValues ?? 1;
  int get _min => widget.select.minValues ?? 1;

  // An option's emoji: a custom one drawn, a Unicode one as text.
  Widget? _emojiOf(ComponentOption o) => o.emojiId == null
      ? (o.emoji == null ? null : Text(o.emoji!, style: DuvetType.emojiStyle(22)))
      : _customEmoji(context, widget.directory, o.emoji, o.emojiId, 24);

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final many = _max > 1;
    return Column(
      children: [
        SheetTitle(
          title: widget.select.placeholder ?? context.l10n.botChoose,
          caption: many ? context.l10n.botUpTo(_max) : null,
        ),
        Expanded(
          child: ListView(
            controller: widget.scroll,
            children: [
              for (final o in widget.options)
                Semantics(
                  container: true,
                  checked: _chosen.contains(o.value),
                  inMutuallyExclusiveGroup: !many,
                  label: [o.label, ?o.description].join(', '),
                  excludeSemantics: true,
                  onTap: () => _toggle(o, many),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _toggle(o, many),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      child: Row(
                        children: [
                          if (_emojiOf(o) case final emoji?) ...[emoji, const SizedBox(width: 12)],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(o.label, style: DuvetType.rowTitle.copyWith(color: colors.foreground)),
                                if (o.description != null)
                                  Text(
                                    o.description!,
                                    style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                                  ),
                              ],
                            ),
                          ),
                          _Check(on: _chosen.contains(o.value)),
                        ],
                      ),
                    ),
                  ),
                ),
              if (widget.options.isEmpty) ListNote(context.l10n.botNothingToChoose),
            ],
          ),
        ),
        if (many)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: DuvetButton(
              label: context.l10n.commonDone,
              variant: ButtonVariant.primary,
              expand: true,
              onPressed: _chosen.length < _min ? null : () => Navigator.of(context).pop(_chosen.toList()),
            ),
          ),
      ],
    );
  }

  void _toggle(ComponentOption o, bool many) {
    if (!many) {
      Navigator.of(context).pop([o.value]);
      return;
    }
    setState(() {
      if (!_chosen.remove(o.value) && _chosen.length < _max) _chosen.add(o.value);
    });
  }
}

class _Check extends StatelessWidget {
  final bool on;
  const _Check({required this.on});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: on ? Duvet.accent : context.duvet.secondaryFill,
        borderRadius: BorderRadius.circular(DuvetTokens.radiusChip),
      ),
      child: on ? Icon(FLucideIcons.check, size: 16, color: colors.primaryForeground) : null,
    );
  }
}

// -----------------------------------------------------------------------------
// Modals
// -----------------------------------------------------------------------------

/// A bot's modal, as a glass sheet like any other: the bot named, its texts
/// and fields, Cancel and Submit. Submitting checks the fields as the API
/// does; Cancel tells the bot nothing.
Future<void> showBotModal(
  BuildContext context, {
  required BotModal modal,
  required String from,
  required SelectChoices choices,
  required MessageDirectory directory,
}) => showGlassSheet<void>(
  context,
  label: modal.title,
  initialSize: 0.85,
  builder: (context, scroll) =>
      _Modal(modal: modal, from: from, choices: choices, directory: directory, scroll: scroll),
);

class _Modal extends StatefulWidget {
  final BotModal modal;
  final String from;
  final SelectChoices choices;
  final MessageDirectory directory;
  final ScrollController scroll;
  const _Modal({
    required this.modal,
    required this.from,
    required this.choices,
    required this.directory,
    required this.scroll,
  });

  @override
  State<_Modal> createState() => _ModalState();
}

class _ModalState extends State<_Modal> {
  late final Map<String, ModalValue> _values = initialValues(widget.modal);
  late final _texts = {
    for (final (label: _, :input) in widget.modal.inputs)
      if (input.type == ComponentKind.textInput)
        input.customId!: TextEditingController(text: _values[input.customId!] as String? ?? ''),
  };
  Map<String, String> _problems = {};
  bool _sending = false;
  String? _failure;

  @override
  void dispose() {
    for (final c in _texts.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    for (final e in _texts.entries) {
      _values[e.key] = e.value.text;
    }
    final answers = modalAnswers(widget.modal, _values);
    if (answers.components == null) {
      setState(() => _problems = answers.problems);
      return;
    }
    final navigator = Navigator.of(context);
    setState(() {
      _problems = {};
      _sending = true;
      _failure = null;
    });
    try {
      await context.repository.submitModal(widget.modal, answers.components!);
      navigator.pop();
    } catch (e) {
      if (mounted) setState(() => _failure = e is ActionFailed ? e.message : context.l10n.chatInteractionFailed);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(
            children: [
              const _BotSquare(size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(widget.modal.title, style: DuvetType.title.copyWith(color: colors.foreground)),
                    ),
                    const SizedBox(height: 2),
                    Text(widget.from, style: DuvetType.caption.copyWith(color: colors.mutedForeground)),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            controller: widget.scroll,
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
            children: [
              for (final c in widget.modal.components)
                Padding(padding: const EdgeInsets.only(bottom: 16), child: _field(context, c)),
              if (_failure != null)
                Semantics(
                  liveRegion: true,
                  child: Text(_failure!, style: DuvetType.caption.copyWith(color: colors.destructive)),
                ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.paddingOf(context).bottom),
          child: Row(
            children: [
              Expanded(
                child: DuvetButton(
                  label: context.l10n.commonCancel,
                  expand: true,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: DuvetButton(
                  label: context.l10n.chatModalSubmit,
                  variant: ButtonVariant.primary,
                  expand: true,
                  busy: _sending,
                  onPressed: _submit,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _field(BuildContext context, UiComponent c) {
    final colors = context.theme.colors;
    if (c.type == ComponentKind.textDisplay) {
      return MessageText(
        content: c.content ?? '',
        directory: widget.directory,
        style: DuvetType.body.copyWith(color: colors.foreground),
      );
    }
    final input = c.input;
    if (c.type != ComponentKind.label || input?.customId == null) return const SizedBox.shrink();
    final id = input!.customId!;
    final label = [
      c.label ?? '',
      if (!isRequired(input) && input.type != ComponentKind.checkbox) context.l10n.botOptionalMark,
    ].join(' ');
    final problem = _problems[id];
    Widget titled(Widget child) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: DuvetType.caption.copyWith(color: colors.foreground, fontWeight: FontWeight.w500),
        ),
        if (c.description != null)
          Text(c.description!, style: DuvetType.caption.copyWith(color: colors.mutedForeground)),
        const SizedBox(height: 8),
        child,
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(problem, style: DuvetType.caption.copyWith(color: colors.destructive)),
          ),
      ],
    );
    switch (input.type) {
      case ComponentKind.textInput:
        return DuvetTextField(
          label: label,
          controller: _texts[id],
          hint: input.placeholder,
          maxLines: input.paragraph ? 4 : 1,
          error: problem,
          helper: c.description,
        );
      case ComponentKind.checkbox:
        final on = _values[id] == true;
        return Semantics(
          container: true,
          checked: on,
          label: c.label,
          excludeSemantics: true,
          onTap: () => setState(() => _values[id] = !on),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _values[id] = !on),
            child: Row(
              children: [
                _Check(on: on),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(c.label ?? '', style: DuvetType.body.copyWith(color: colors.foreground)),
                ),
              ],
            ),
          ),
        );
      case ComponentKind.radioGroup || ComponentKind.checkboxGroup:
        final many = input.type == ComponentKind.checkboxGroup;
        final chosen = many ? {...(_values[id] as List? ?? const [])} : {?_values[id]};
        return titled(
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final o in input.options)
                DuvetChip(
                  label: o.label,
                  selected: chosen.contains(o.value),
                  radio: !many,
                  onTap: () => setState(() {
                    if (!many) {
                      _values[id] = o.value;
                    } else {
                      final list = [...(_values[id] as List? ?? const [])];
                      list.contains(o.value) ? list.remove(o.value) : list.add(o.value);
                      _values[id] = list;
                    }
                  }),
                ),
            ],
          ),
        );
      default:
        // A select: its choices in a sheet of their own.
        final options = widget.choices(input);
        final chosen = {...(_values[id] as List? ?? const [])};
        final names = [
          for (final o in options)
            if (chosen.contains(o.value)) o.label,
        ];
        return titled(
          Semantics(
            container: true,
            button: true,
            label: c.label,
            value: names.join(', '),
            excludeSemantics: true,
            onTap: () => _choose(input, options),
            child: GestureDetector(
              onTap: () => _choose(input, options),
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: colors.card,
                  borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
                  border: Border.all(color: problem == null ? context.duvet.hairline : colors.destructive),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        names.isEmpty ? (input.placeholder ?? context.l10n.botChoose) : names.join(', '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DuvetType.body.copyWith(
                          color: names.isEmpty ? colors.mutedForeground : colors.foreground,
                        ),
                      ),
                    ),
                    Icon(FLucideIcons.chevronDown, size: 16, color: colors.mutedForeground),
                  ],
                ),
              ),
            ),
          ),
        );
    }
  }

  // The choices sheet replaces nothing: it's a route over this one, the one
  // place two sheets stack, as a select needs its list.
  Future<void> _choose(UiComponent input, List<ComponentOption> options) async {
    final picked = await showSelectSheet(context, select: input, options: options, directory: widget.directory);
    if (picked != null && mounted) setState(() => _values[input.customId!] = picked);
  }
}

/// A bot's mark: bots aren't people, so a rounded square, not a circle.
class _BotSquare extends StatelessWidget {
  final double size;
  const _BotSquare({required this.size});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(size * 0.3)),
        child: InsetShadow(
          shadows: context.duvet.shadowWell,
          borderRadius: BorderRadius.circular(size * 0.3),
          child: Icon(FLucideIcons.bot, size: size * 0.55, color: colors.foreground),
        ),
      ),
    );
  }
}

/// A bot's avatar beside its messages.
class BotAvatar extends StatelessWidget {
  final double size;
  const BotAvatar({this.size = 32, super.key});

  @override
  Widget build(BuildContext context) => _BotSquare(size: size);
}

/// The quiet tag after a bot's name.
class BotTag extends StatelessWidget {
  /// A webhook's message: WEBHOOK, as on the desktop.
  final bool webhook;
  const BotTag({this.webhook = false, super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      height: 16,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(4)),
      child: Text(
        webhook ? 'WEBHOOK' : 'BOT',
        style: DuvetType.tabLabel.copyWith(fontSize: 10, fontWeight: FontWeight.w700, color: colors.foreground),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Commands
// -----------------------------------------------------------------------------

/// A command's options, to fill before it runs: texts, numbers, a switch,
/// choices, members, rooms, roles. Answers the values by name, once they
/// pass the API's checks.
Future<Map<String, Object>?> showCommandForm(
  BuildContext context, {
  required BotCommand command,
  required List<ComponentOption> Function(BotCommandOption option) choicesFor,
}) => showGlassSheet<Map<String, Object>>(
  context,
  label: '/${command.path}',
  initialSize: 0.75,
  builder: (context, scroll) => _CommandForm(command: command, choicesFor: choicesFor, scroll: scroll),
);

class _CommandForm extends StatefulWidget {
  final BotCommand command;
  final List<ComponentOption> Function(BotCommandOption option) choicesFor;
  final ScrollController scroll;
  const _CommandForm({required this.command, required this.choicesFor, required this.scroll});

  @override
  State<_CommandForm> createState() => _CommandFormState();
}

class _CommandFormState extends State<_CommandForm> {
  final _values = <String, Object>{};
  late final _texts = {
    for (final o in widget.command.options)
      if (o.choices.isEmpty &&
          (o.type == OptionKind.string || o.type == OptionKind.integer || o.type == OptionKind.number))
        o.name: TextEditingController(),
  };
  Map<String, String> _problems = {};

  @override
  void dispose() {
    for (final c in _texts.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _send() {
    final problems = <String, String>{};
    final values = <String, Object>{..._values};
    for (final o in widget.command.options) {
      if (_texts[o.name] case final c?) {
        final text = c.text.trim();
        if (text.isEmpty) {
          values.remove(o.name);
        } else if (o.type == OptionKind.string) {
          // Counted in characters, as the API counts them: 6000 at most when
          // the option says no other, as on the desktop.
          final length = text.runes.length;
          final max = o.maxLength ?? 6000;
          if (o.minLength case final min? when length < min) {
            problems[o.name] = context.l10n.botMinChars(min);
            continue;
          }
          if (length > max) {
            problems[o.name] = context.l10n.botMaxChars(max);
            continue;
          }
          values[o.name] = text;
        } else {
          final n = _numberIn(o, text);
          if (n == null) {
            problems[o.name] = o.type == OptionKind.integer ? context.l10n.botWholeNumber : context.l10n.botANumber;
            continue;
          }
          if (o.minValue != null && n < o.minValue! || o.maxValue != null && n > o.maxValue!) {
            problems[o.name] = context.l10n.botFromTo('${o.minValue ?? '…'}', '${o.maxValue ?? '…'}');
            continue;
          }
          values[o.name] = n;
        }
      }
      if (o.required && !values.containsKey(o.name)) problems[o.name] = context.l10n.botRequired;
    }
    if (problems.isNotEmpty) {
      setState(() => _problems = problems);
      return;
    }
    Navigator.of(context).pop(values);
  }

  // The number in an integer or number option's text, as the desktop reads it
  // and the API takes it (commands.CheckUse): an integer in plain digits,
  // within ±(2^53 - 1); any other number finite, within ±2^53. Null for
  // anything else, NaN and infinities among them, which JSON can't carry.
  static num? _numberIn(BotCommandOption o, String text) {
    if (o.type == OptionKind.integer) {
      final n = RegExp(r'^-?\d+$').hasMatch(text) ? int.tryParse(text) : null;
      return n != null && n.abs() <= _maxSafeInteger ? n : null;
    }
    final n = num.tryParse(text);
    return n != null && n.isFinite && n.abs() <= _maxNumber ? n : null;
  }

  static const _maxSafeInteger = 9007199254740991;
  static const _maxNumber = 9007199254740992;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final command = widget.command;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(
            children: [
              const _BotSquare(size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('/${command.path}', style: DuvetType.code.copyWith(fontSize: 18, color: colors.foreground)),
                    Text(
                      [command.appName, if (command.description.isNotEmpty) command.description].join(' · '),
                      style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            controller: widget.scroll,
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
            children: [
              for (final o in command.options)
                Padding(padding: const EdgeInsets.only(bottom: 16), child: _option(context, o)),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.paddingOf(context).bottom),
          child: DuvetButton(
            label: context.l10n.botSendCommand(command.path),
            variant: ButtonVariant.primary,
            expand: true,
            onPressed: _send,
          ),
        ),
      ],
    );
  }

  Widget _option(BuildContext context, BotCommandOption o) {
    final colors = context.theme.colors;
    final label = '${o.name}${o.required ? '' : ' ${context.l10n.botOptionalMark}'}';
    final problem = _problems[o.name];
    if (_texts[o.name] case final c?) {
      return DuvetTextField(
        label: label,
        controller: c,
        helper: o.description.isEmpty ? null : o.description,
        error: problem,
        keyboardType: o.type == OptionKind.string
            ? null
            : const TextInputType.numberWithOptions(decimal: true, signed: true),
      );
    }
    final List<ComponentOption> choices = o.choices.isNotEmpty
        ? [for (final ch in o.choices) ComponentOption(label: ch.name, value: '${ch.value}')]
        : o.type == OptionKind.boolean
        ? [
            ComponentOption(label: context.l10n.commonYes, value: 'true'),
            ComponentOption(label: context.l10n.commonNo, value: 'false'),
          ]
        : widget.choicesFor(o);
    final raw = {for (final ch in o.choices) '${ch.value}': ch.value};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: DuvetType.caption.copyWith(color: colors.foreground, fontWeight: FontWeight.w500),
        ),
        if (o.description.isNotEmpty)
          Text(o.description, style: DuvetType.caption.copyWith(color: colors.mutedForeground)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final ch in choices)
              DuvetChip(
                label: ch.label,
                selected: '${_values[o.name]}' == ch.value,
                onTap: () => setState(
                  () =>
                      _values[o.name] = o.type == OptionKind.boolean ? ch.value == 'true' : (raw[ch.value] ?? ch.value),
                ),
              ),
          ],
        ),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(problem, style: DuvetType.caption.copyWith(color: colors.destructive)),
          ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Bot invites
// -----------------------------------------------------------------------------

/// A bot's invite link, as a card: the bot, and Add to a Space.
class BotInviteCard extends StatefulWidget {
  final String botId;
  const BotInviteCard({required this.botId, super.key});

  @override
  State<BotInviteCard> createState() => _BotInviteCardState();
}

class _BotInviteCardState extends State<BotInviteCard> {
  late Future<BotInfo> _bot;
  String? _added;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bot = context.repository.bot(widget.botId);
  }

  Future<void> _add(BotInfo bot) async {
    final repository = context.repository;
    final space = await showGlassSheet<Space>(
      context,
      label: context.l10n.botAddToSpace(bot.name),
      builder: (context, scroll) => ListView(
        controller: scroll,
        children: [
          SheetTitle(title: context.l10n.botAddTo(bot.name)),
          for (final s in repository.spaces.value)
            ListRow(
              leading: SpaceIcon(space: s),
              title: s.name,
              onTap: () => Navigator.of(context).pop(s),
            ),
          if (repository.spaces.value.isEmpty) ListNote(context.l10n.shellNoSpaces),
        ],
      ),
    );
    if (space == null || !mounted) return;
    try {
      await repository.addBot(space.id, bot.id);
      if (mounted) setState(() => _added = space.name);
    } catch (e) {
      // The API's reason, as the desktop shows it.
      if (mounted) {
        showFToast(
          context: context,
          title: Text(e is ActionFailed ? e.message : context.l10n.botAddFailed(bot.name, space.name)),
          duration: const Duration(seconds: 3),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    return FutureBuilder(
      future: _bot,
      builder: (context, snapshot) {
        final bot = snapshot.data;
        if (bot == null) {
          return snapshot.hasError ? const SizedBox.shrink() : const InviteCardSkeleton(bot: true);
        }
        return Semantics(
          container: true,
          label: context.l10n.botInviteFor(bot.name),
          explicitChildNodes: true,
          child: Container(
            width: 280,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colors.card,
              borderRadius: BorderRadius.circular(DuvetTokens.radiusCard),
              boxShadow: tokens.shadowRaised,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Text(
                    context.l10n.botAddABot,
                    style: DuvetType.overline.copyWith(color: colors.mutedForeground),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const _BotSquare(size: 48),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              bot.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: DuvetType.rowTitle.copyWith(color: colors.foreground),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const BotTag(),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                DuvetButton(
                  label: _added == null ? context.l10n.botAddToASpace : context.l10n.botAddedTo(_added!),
                  expand: true,
                  onPressed: _added == null ? () => _add(bot) : null,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
