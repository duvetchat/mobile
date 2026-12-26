import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';

import '../data/emoji_catalog.dart';
import '../data/favourites.dart';
import '../data/gifs.dart';
import '../data/images.dart';
import '../data/models.dart';
import '../data/recent_emoji.dart';
import '../data/scope.dart';
import '../l10n/l10n.dart';
import '../theme.dart';
import 'depth.dart' show FocusTarget;
import 'favourite_menu.dart';
import 'glass.dart';
import 'rows.dart';
import 'skeleton.dart';

sealed class PickerChoice {
  const PickerChoice();
}

final class PickedEmoji extends PickerChoice {
  final String emoji;
  const PickedEmoji(this.emoji);
}

final class PickedCustomEmoji extends PickerChoice {
  final CustomEmoji emoji;
  const PickedCustomEmoji(this.emoji);
}

final class PickedSticker extends PickerChoice {
  final Sticker sticker;
  const PickedSticker(this.sticker);
}

final class PickedGif extends PickerChoice {
  final Gif gif;
  const PickedGif(this.gif);
}

enum PickerTab { emoji, stickers, gifs }

/// The emoji and sticker picker, as a glass sheet: search, the user's favourites, the recently used, each of the user's
/// Spaces' own emoji, then every category; stickers on their own tab, the favourites first and by Space too. The Spaces
/// go in [spaces]' order, [currentSpaceId]'s first. A long press on one adds it to the favourites, or removes it.
Future<PickerChoice?> showEmojiPicker(
  BuildContext context, {
  required Future<List<CustomEmoji>> customEmojis,
  required Future<List<Sticker>> stickers,
  required List<Space> spaces,
  String? currentSpaceId,
  PickerTab tab = PickerTab.emoji,
  bool gifs = false,
}) => showGlassSheet<PickerChoice>(
  context,
  label: gifs ? context.l10n.mediaPickerLabelGifs : context.l10n.mediaPickerLabel,
  initialSize: 0.62,
  builder: (context, scroll) => _Picker(
    scroll: scroll,
    customEmojis: customEmojis,
    stickers: stickers,
    spaces: spaces,
    currentSpaceId: currentSpaceId,
    initialTab: tab,
    gifs: gifs,
  ),
);

class _Picker extends StatefulWidget {
  final ScrollController scroll;
  final Future<List<CustomEmoji>> customEmojis;
  final Future<List<Sticker>> stickers;
  final List<Space> spaces;
  final String? currentSpaceId;
  final PickerTab initialTab;

  /// With the GIFs tab: the composer's picker, not a reaction's, whose stickers there are none of.
  final bool gifs;
  const _Picker({
    required this.scroll,
    required this.customEmojis,
    required this.stickers,
    required this.spaces,
    required this.currentSpaceId,
    required this.initialTab,
    this.gifs = false,
  });

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  late PickerTab _tab = widget.initialTab;
  final _search = TextEditingController();
  EmojiCatalog? _catalog;
  List<CustomEmoji> _custom = const [];
  List<Sticker>? _stickers;
  Object? _stickersError;
  final _sectionKeys = <String, GlobalKey>{};
  ({String query, List<EmojiEntry> found})? _searched;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    EmojiCatalog.load().then((c) {
      if (mounted) setState(() => _catalog = c);
    });
    widget.customEmojis.then((list) {
      if (mounted) setState(() => _custom = list);
    }, onError: (_) {});
    widget.stickers.then(
      (list) {
        if (mounted) setState(() => _stickers = list);
      },
      onError: (Object e) {
        if (mounted) setState(() => _stickersError = e);
      },
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _pick(PickerChoice choice) {
    HapticFeedback.selectionClick();
    switch (choice) {
      case PickedEmoji(:final emoji):
        EmojiCatalog.used(emoji);
      case PickedCustomEmoji(:final emoji):
        EmojiCatalog.used(emoji.code);
      case PickedSticker() || PickedGif():
    }
    Navigator.of(context).pop(choice);
  }

  // The favourites, once the app knows them.
  List<Favourite> get _favourites => context.repository.favourites.value ?? const [];

  // Whether the user is in the Space of a favourite: they can use it then, though the list that has it may still come.
  bool _isIn(String? spaceId) => widget.spaces.any((s) => s.id == spaceId);

  // What a long press on a cell offers: the favourites' item, and in Recently used ([recent], its emoji or code), to
  // take it out of there.
  List<_CellAction> _actions(Favourite favourite, {bool usable = true, String? recent}) => [
    if (favouriteOffer(context.repository.favourites.value, favourite, usable: usable) case final add?)
      (
        item: favouriteItem(context, add: add),
        destructive: false,
        run: () => changeFavourite(context, favourite, add: add),
      ),
    if (recent != null)
      (
        item: (icon: FLucideIcons.trash2, label: context.l10n.mediaEmojiRemoveRecent),
        destructive: true,
        run: () => _forget(recent),
      ),
  ];

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: context.repository.favourites, builder: (context, _) => _tabs(context));

  Widget _tabs(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: _Segmented(
            value: _tab,
            onChanged: (t) => setState(() => _tab = t),
            options: {
              PickerTab.emoji: context.l10n.chatPickerEmoji,
              PickerTab.stickers: context.l10n.chatPickerStickers,
              if (widget.gifs) PickerTab.gifs: context.l10n.chatPickerGifs,
            },
          ),
        ),
        Expanded(
          child: switch (_tab) {
            PickerTab.emoji => _emojiTab(context),
            PickerTab.stickers => _stickerTab(context),
            PickerTab.gifs => _GifTab(scroll: widget.scroll, onPick: (gif) => _pick(PickedGif(gif))),
          },
        ),
      ],
    );
  }

  Widget _emojiTab(BuildContext context) {
    final catalog = _catalog;
    if (catalog == null) {
      return _loadingGrid(
        48,
        Center(child: Bone.square(size: 30, borderRadius: BorderRadius.circular(DuvetTokens.radiusField))),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      );
    }
    final query = _search.text.trim();
    final colors = context.theme.colors;

    // Each Space's, under its name.
    List<Widget> bySpaces(Iterable<CustomEmoji> emojis) => [
      for (final g in bySpace(emojis, (e) => e.spaceId, widget.spaces, first: widget.currentSpaceId))
        ..._section(g.space.name, g.items, key: _spaceKey(g.space)),
    ];

    var favourites = const <Object>[];
    final List<Widget> slivers;
    // A search looks where every favourite that can be picked is: it has no section of theirs.
    if (query.isNotEmpty) {
      final q = query.toLowerCase();
      final custom = bySpaces(_custom.where((e) => e.name.toLowerCase().contains(q)));
      // Once per query: a rebuild that isn't a keystroke doesn't search again.
      if (_searched?.query != query) _searched = (query: query, found: catalog.search(query));
      final found = _searched!.found;
      slivers = [
        if (custom.isEmpty && found.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                context.l10n.mediaEmojiNoMatch(query),
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.mutedForeground),
              ),
            ),
          ),
        ...custom,
        if (found.isNotEmpty) ..._section(context.l10n.mediaEmojiResults, found),
      ];
    } else {
      final customById = {for (final e in _custom) e.code: e};
      // Cut after leaving out the emoji of Spaces the user left, so they take no place.
      final recent = <Object>[
        for (final r in EmojiCatalog.recent)
          if (customById[r] case final custom?)
            custom
          else if (!r.startsWith('<:'))
            EmojiEntry(r, catalog.nameOf(r) ?? r),
      ].take(RecentEmoji.shown).toList();
      favourites = [
        for (final f in _favourites)
          if (f.kind == FavouriteKind.emoji)
            EmojiEntry(f.target, catalog.nameOf(f.target) ?? f.target)
          else if (f.kind == FavouriteKind.customEmoji)
            customById['<:${f.target}:>'] ?? (_isIn(f.emoji?.spaceId) ? f.emoji! : f),
      ];
      slivers = [
        if (favourites.isNotEmpty) ..._section(context.l10n.mediaFavourites, favourites, key: _favouritesKey),
        if (recent.isNotEmpty) ..._section(context.l10n.mediaEmojiRecent, recent, recent: true),
        ...bySpaces(_custom),
        for (final c in catalog.categories) ..._section(c.label, c.emojis),
      ];
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: _SearchField(controller: _search, hint: context.l10n.mediaEmojiSearch),
        ),
        if (query.isEmpty) _categoryBar(catalog, favourites: favourites.isNotEmpty),
        Expanded(
          child: CustomScrollView(
            controller: widget.scroll,
            // Scrolling to look puts the search's keyboard away.
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              ...slivers,
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        ),
      ],
    );
  }

  // Jumps between sections, the favourites' first, each Space's with its icon; each tab is named for screen readers.
  Widget _categoryBar(EmojiCatalog catalog, {required bool favourites}) {
    final entries = <(String, String, Widget)>[
      if (favourites) (_favouritesKey, context.l10n.mediaFavourites, const Icon(FLucideIcons.star, size: 22)),
      for (final g in bySpace(_custom, (e) => e.spaceId, widget.spaces, first: widget.currentSpaceId))
        (_spaceKey(g.space), g.space.name, SpaceIcon(space: g.space, size: 24)),
      for (final c in catalog.categories)
        (c.label, c.label, Text(c.icon, textScaler: TextScaler.noScaling, style: DuvetType.emojiStyle(22))),
    ];
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final (key, label, icon) in entries)
            Semantics(
              button: true,
              label: context.l10n.mediaJumpToSection(label),
              excludeSemantics: true,
              onTap: () => _jumpTo(key),
              child: InkResponse(
                radius: 24,
                onTap: () => _jumpTo(key),
                child: SizedBox(width: 48, height: 48, child: Center(child: icon)),
              ),
            ),
        ],
      ),
    );
  }

  // A Space's section: by its ID, as two Spaces can share a name, or take a category's.
  static String _spaceKey(Space space) => 'space:${space.id}';

  // The favourites' section, which a Space or a category can share the name of too.
  static const _favouritesKey = 'favourites';

  void _jumpTo(String key) {
    final target = _sectionKeys[key]?.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : DuvetTokens.dropdownIn,
      curve: DuvetTokens.decelerate,
    );
  }

  // A section's title, which [key] (else its label) jumps to.
  Widget _header(String label, {String? key}) => SliverToBoxAdapter(
    child: Padding(
      key: _sectionKeys.putIfAbsent(key ?? label, GlobalKey.new),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: OverlineText(label, style: DuvetType.overline.copyWith(color: context.theme.colors.mutedForeground)),
    ),
  );

  // Each section's cells are built as they scroll into view, from the entries
  // (an EmojiEntry, a CustomEmoji, or a Favourite that can't be picked), not made up front: there are ~1,900.
  List<Widget> _section(String label, List<Object> entries, {bool recent = false, String? key}) => [
    _header(label, key: key),
    SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) => SliverGrid(
          // As many columns as fit 48pt wide: each cell a whole touch target.
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: math.max(1, constraints.crossAxisExtent ~/ 48),
          ),
          delegate: SliverChildBuilderDelegate(
            (context, i) => switch (entries[i]) {
              final CustomEmoji e => _customCell(e, recent: recent),
              final EmojiEntry e => _unicodeCell(e, recent: recent),
              final Favourite f => _goneCell(f),
              _ => const SizedBox.shrink(),
            },
            childCount: entries.length,
            addAutomaticKeepAlives: false,
          ),
        ),
      ),
    ),
  ];

  void _forget(String emojiOrCode) {
    RecentEmoji.instance.remove(emojiOrCode);
    if (mounted) setState(() {});
  }

  Widget _unicodeCell(EmojiEntry e, {bool recent = false}) => _Cell(
    label: e.name,
    onTap: () => _pick(PickedEmoji(e.emoji)),
    actions: _actions(Favourite.ofEmoji(e.emoji), recent: recent ? e.emoji : null),
    // A picture to pick, as an icon is: the cell's size, whatever the text size.
    child: Text(e.emoji, textScaler: TextScaler.noScaling, style: DuvetType.emojiStyle(28, height: 1.15)),
  );

  Widget _customCell(CustomEmoji e, {bool recent = false}) => _Cell(
    label: e.name,
    onTap: () => _pick(PickedCustomEmoji(e)),
    actions: _actions(Favourite.ofCustomEmoji(e), recent: recent ? e.code : null),
    child: _customImage(e),
  );

  // A favourite of a Space the user left, or deleted: where it was, dimmed, to remove.
  Widget _goneCell(Favourite f) => _Cell(
    label: context.l10n.mediaFavouriteUnusable(':${f.emoji?.name ?? 'emoji'}:'),
    onTap: null,
    actions: _actions(f, usable: false),
    child: switch (f.emoji) {
      final e? => _customImage(e),
      null => _emojiName('emoji'),
    },
  );

  Widget _customImage(CustomEmoji e) => Image(
    image: cachedImage(e.url, cacheWidth: (30 * MediaQuery.devicePixelRatioOf(context)).round()),
    width: 30,
    height: 30,
    fit: BoxFit.contain,
    excludeFromSemantics: true,
    errorBuilder: (_, _, _) => _emojiName(e.name),
  );

  static Widget _emojiName(String name) => Text(':$name:', maxLines: 1, overflow: TextOverflow.fade, softWrap: false);

  Widget _stickerTab(BuildContext context) {
    final colors = context.theme.colors;
    Widget message(String text) => Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: colors.mutedForeground),
        ),
      ),
    );
    if (_stickersError != null) return message(context.l10n.spaceStickersLoadFailed);
    final stickers = _stickers;
    if (stickers == null) {
      return _loadingGrid(
        112,
        Padding(
          padding: const EdgeInsets.all(6),
          child: Bone(borderRadius: BorderRadius.circular(DuvetTokens.radiusField)),
        ),
        spacing: 8,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      );
    }
    final query = _search.text.trim().toLowerCase();
    bool matches(Sticker s) =>
        query.isEmpty ||
        s.name.toLowerCase().contains(query) ||
        (s.art?.tags.any((t) => t.toLowerCase().contains(query)) ?? false);
    final shown = stickers.where(matches);
    // The default ones first, under their pack's name, which anyone may send anywhere; then each Space's, under its
    // name.
    final packs = <String, List<Sticker>>{};
    for (final s in shown) {
      if (s.art case final art?) (packs[art.packName] ??= []).add(s);
    }
    final byId = {for (final s in stickers) s.id: s};
    // The favourites, first of all: as the list has each, else as its favourite does. A search has none, and a reaction
    // takes no sticker.
    final favourites = [
      if (query.isEmpty && widget.gifs)
        for (final f in _favourites)
          if (f.kind == FavouriteKind.sticker || f.kind == FavouriteKind.defaultSticker)
            _favouriteSticker(f, byId[f.target]),
    ];
    final groups = [
      if (favourites.isNotEmpty) (key: 'stickers:favourites', name: context.l10n.mediaFavourites, cells: favourites),
      for (final MapEntry(key: name, value: items) in packs.entries)
        (key: 'stickers:pack:$name', name: name, cells: items),
      for (final g in bySpace(
        shown.where((s) => s.art == null),
        (s) => s.spaceId,
        widget.spaces,
        first: widget.currentSpaceId,
      ))
        (key: 'stickers:${g.space.id}', name: g.space.name, cells: g.items),
    ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: _SearchField(controller: _search, hint: context.l10n.mediaStickerSearch),
        ),
        Expanded(
          child: groups.isEmpty
              ? message(
                  query.isEmpty || stickers.isEmpty
                      ? context.l10n.mediaStickersNone
                      : context.l10n.mediaStickersNoMatch(_search.text.trim()),
                )
              : CustomScrollView(
                  controller: widget.scroll,
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    for (final g in groups) ...[
                      _header(g.name, key: g.key),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        sliver: SliverGrid(
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 112,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (context, i) => switch (g.cells[i]) {
                              final Sticker s => _stickerCell(s),
                              final Favourite f => _goneSticker(f),
                              _ => const SizedBox.shrink(),
                            },
                            childCount: g.cells.length,
                          ),
                        ),
                      ),
                    ],
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  ],
                ),
        ),
      ],
    );
  }

  // A favourite sticker to send, [listed] being the user's own of its ID; else the favourite, which can't be: it was
  // deleted, or the user left its Space. A default one the list lacks shows by its files' names.
  Object _favouriteSticker(Favourite f, Sticker? listed) {
    if (listed != null) return listed;
    if (f.kind == FavouriteKind.defaultSticker) {
      final art = context.repository.defaultStickerArt(f.target);
      return art == null ? f : Sticker.defaultOne(art);
    }
    return _isIn(f.sticker?.spaceId) ? f.sticker! : f;
  }

  Widget _stickerCell(Sticker s) => _Cell(
    label: s.name.isEmpty ? context.l10n.chatPreviewSticker : context.l10n.mediaStickerNamed(s.name),
    tapHint: context.l10n.tapHintSend,
    onTap: () => _pick(PickedSticker(s)),
    actions: _actions(Favourite.ofSticker(s)),
    child: _stickerImage(s),
  );

  Widget _goneSticker(Favourite f) => _Cell(
    label: switch (f.sticker) {
      final s? => context.l10n.mediaFavouriteUnusable(s.name),
      null => context.l10n.mediaStickerDeleted,
    },
    onTap: null,
    actions: _actions(f, usable: false),
    child: switch (f.sticker) {
      final s? => _stickerImage(s),
      null => Text(context.l10n.mediaStickerDeleted, textAlign: TextAlign.center),
    },
  );

  Widget _stickerImage(Sticker s) => Padding(
    padding: const EdgeInsets.all(6),
    child: Image(
      image: cachedImage(switch (s.art) {
        // A default sticker's picture for the theme, still when the system asks for less motion.
        final art? => art.url(
          dark: Theme.of(context).brightness == Brightness.dark,
          still: MediaQuery.disableAnimationsOf(context),
        ),
        null => s.url,
      }, cacheWidth: (100 * MediaQuery.devicePixelRatioOf(context)).round()),
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => Center(child: Text(s.name, textAlign: TextAlign.center)),
    ),
  );
}

/// Where a spinner was: [cell] in each place of a grid of cells at most
/// [extent] wide, as the one coming lays them out, under one pulse.
Widget _loadingGrid(double extent, Widget cell, {double spacing = 0, EdgeInsetsGeometry? padding}) => Semantics(
  label: deviceL10n.commonLoadingShort,
  child: ExcludeSemantics(
    child: DuvetSkeleton(
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: extent,
          mainAxisSpacing: spacing,
          crossAxisSpacing: spacing,
        ),
        itemBuilder: (_, _) => cell,
      ),
    ),
  ),
);

/// The GIFs' two columns while they come: tiles of a few shapes, as GIFs are.
class _LoadingGifs extends StatelessWidget {
  const _LoadingGifs();

  static const _ratios = [
    [1.0, 0.75, 1.33, 1.0],
    [0.8, 1.33, 1.0, 0.75],
  ];

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.l10n.commonLoadingShort,
    child: ExcludeSemantics(
      child: DuvetSkeleton(
        child: SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, column) in _ratios.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    children: [
                      for (final ratio in column)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: AspectRatio(
                            aspectRatio: ratio,
                            child: Bone(borderRadius: BorderRadius.circular(DuvetTokens.radiusField)),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

/// What a long press on a cell offers: a menu's item, and what it does.
typedef _CellAction = ({({IconData icon, String label}) item, bool destructive, VoidCallback run});

/// A picker cell: sinks while pressed. No implicit animations: a grid holds
/// hundreds, and an animation each would cost a controller and a ticker.
class _Cell extends StatefulWidget {
  final String label;

  /// What a tap does, as a verb, in screen readers' own words ("double tap to send").
  final String? tapHint;

  /// Null for one that can't be picked, which is dimmed.
  final VoidCallback? onTap;

  /// A long press's.
  final List<_CellAction> actions;
  final Widget child;
  const _Cell({required this.label, required this.onTap, required this.child, this.tapHint, this.actions = const []});

  @override
  State<_Cell> createState() => _CellState();
}

class _CellState extends State<_Cell> {
  bool _pressed = false;

  // The one picked is the cell's as it was: it may be gone by the time the menu answers.
  Future<void> _openMenu() async {
    final picked = await showGlassMenu<_CellAction>(
      context,
      label: widget.label,
      items: [
        for (final a in widget.actions)
          GlassMenuItem(icon: a.item.icon, label: a.item.label, value: a, destructive: a.destructive),
      ],
    );
    picked?.run();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: widget.onTap != null,
    label: widget.label,
    onTapHint: widget.tapHint,
    excludeSemantics: true,
    onTap: widget.onTap,
    // The long press, for a screen reader; it needs no menu to confirm.
    customSemanticsActions: {for (final a in widget.actions) CustomSemanticsAction(label: a.item.label): a.run},
    child: FocusTarget(
      onPressed: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: widget.actions.isEmpty ? null : _openMenu,
        onTapDown: widget.onTap == null ? null : (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: Transform.scale(
          scale: _pressed && !MediaQuery.disableAnimationsOf(context) ? 0.9 : 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: _pressed ? context.theme.colors.foreground.withValues(alpha: 0.08) : null,
              borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
            ),
            child: Center(child: widget.onTap == null ? Opacity(opacity: 0.4, child: widget.child) : widget.child),
          ),
        ),
      ),
    ),
  );
}

/// The sunken search well; plain, since it sits on glass already.
class _SearchField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  const _SearchField({required this.controller, required this.hint});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return TextField(
      controller: controller,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: TextStyle(color: colors.mutedForeground),
        prefixIcon: Icon(FLucideIcons.search, size: 20, color: colors.mutedForeground),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: context.l10n.mediaSearchClear,
                onPressed: controller.clear,
                icon: Icon(FLucideIcons.x, size: 20, color: colors.mutedForeground),
              ),
        filled: true,
        fillColor: colors.foreground.withValues(alpha: 0.06),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}

/// Two or three options in a pill track; the active one in the accent tint.
class _Segmented<T> extends StatelessWidget {
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  const _Segmented({required this.value, required this.options, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final tokens = context.duvet;
    final colors = context.theme.colors;
    return Container(
      // The recess as the app's other choices have it: opaque, so its words
      // read on whatever the sheet's glass shows through. Each choice a whole
      // 48pt target, the chosen one tinted 4pt inside it; taller with large text.
      constraints: const BoxConstraints(minHeight: 48),
      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(DuvetTokens.radiusField)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Side by side while each fits its cell on one line; else, with large text, one under another, the whole
          // width each: a word is never broken, and the text never shrunk.
          final style = DuvetType.label;
          final cell = constraints.maxWidth / options.length - 16;
          final sideBySide = options.values.every((label) => lineWidth(context, label, style) <= cell);
          final choices = [
            for (final MapEntry(:key, value: label) in options.entries)
              Semantics(
                button: true,
                selected: key == value,
                label: label,
                excludeSemantics: true,
                onTap: () => onChanged(key),
                child: FocusTarget(
                  onPressed: () => onChanged(key),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onChanged(key),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: AnimatedContainer(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 250),
                        curve: DuvetTokens.decelerate,
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        decoration: BoxDecoration(
                          color: key == value ? tokens.accentTint : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          style: DuvetType.label.copyWith(
                            color: key == value ? tokens.accentText : colors.mutedForeground,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ];
          if (!sideBySide) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: choices);
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final c in choices) Expanded(child: c)],
            ),
          );
        },
      ),
    );
  }
}

/// GIFs, as desktop finds them: search, a few quick topics, then a
/// two-column grid of previews. Picking one sends its link.
class _GifTab extends StatefulWidget {
  final ScrollController scroll;
  final ValueChanged<Gif> onPick;
  const _GifTab({required this.scroll, required this.onPick});

  @override
  State<_GifTab> createState() => _GifTabState();
}

class _GifTabState extends State<_GifTab> {
  static const _topics = ['Trending', 'Celebrate', 'Thanks', 'Yes', 'Tired'];
  final _search = TextEditingController();
  String _topic = 'Trending';

  /// A topic's chip, and what it searches: in the app's language.
  String _topicLabel(String topic) => switch (topic) {
    'Celebrate' => context.l10n.mediaGifCelebrate,
    'Thanks' => context.l10n.mediaGifThanks,
    'Yes' => context.l10n.mediaGifYes,
    'Tired' => context.l10n.mediaGifTired,
    _ => context.l10n.mediaGifTrending,
  };
  Future<List<Gif>>? _results;
  int _request = 0;
  Timer? _typing;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  /// Typing searches once it pauses for half a second, as the desktop app does: each search counts against the GIF
  /// provider's hourly limit, which every user of the app shares.
  void _typed(String _) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 500), _load);
  }

  void _load() {
    final query = _search.text.trim().isNotEmpty
        ? _search.text.trim()
        : (_topic == 'Trending' ? '' : _topicLabel(_topic));
    final request = ++_request;
    final results = query.isEmpty ? GifSource.instance.trending() : GifSource.instance.search(query);
    final shown = results.then((r) => request == _request ? r : const <Gif>[]);
    if (!mounted) return;
    setState(() {
      _results = shown;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: SearchField(hint: context.l10n.mediaGifSearch, controller: _search, onChanged: _typed),
        ),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            children: [
              for (final topic in _topics)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Semantics(
                    button: true,
                    selected: topic == _topic && _search.text.trim().isEmpty,
                    label: _topicLabel(topic),
                    excludeSemantics: true,
                    onTap: () => _choose(topic),
                    child: GestureDetector(
                      onTap: () => _choose(topic),
                      child: _Chip(text: _topicLabel(topic), on: topic == _topic && _search.text.trim().isEmpty),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: FutureBuilder(
            future: _results,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Text(
                    context.l10n.mediaGifLoadFailed,
                    textAlign: TextAlign.center,
                    style: DuvetType.body.copyWith(color: colors.mutedForeground),
                  ),
                );
              }
              final gifs = snapshot.data;
              if (gifs == null) return const _LoadingGifs();
              if (gifs.isEmpty) {
                return Center(
                  child: Text(
                    context.l10n.mediaGifEmpty,
                    style: DuvetType.body.copyWith(color: colors.mutedForeground),
                  ),
                );
              }
              // Two columns, each GIF placed in the shorter one.
              final columns = [<Gif>[], <Gif>[]];
              final heights = [0.0, 0.0];
              for (final g in gifs) {
                final i = heights[0] <= heights[1] ? 0 : 1;
                columns[i].add(g);
                heights[i] += g.height / g.width;
              }
              return SingleChildScrollView(
                controller: widget.scroll,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Column(
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final (i, column) in columns.indexed) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              children: [
                                for (final g in column)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: _GifTile(gif: g, onTap: () => widget.onPick(g), shadow: tokens.shadowRest),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        GifSource.instance.attribution,
                        style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  void _choose(String topic) {
    _typing?.cancel();
    _search.clear();
    _topic = topic;
    _load();
  }
}

class _GifTile extends StatelessWidget {
  final Gif gif;
  final VoidCallback onTap;
  final List<BoxShadow> shadow;
  const _GifTile({required this.gif, required this.onTap, required this.shadow});

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    image: true,
    label: gif.description.isEmpty ? 'GIF' : context.l10n.mediaGifNamed(gif.description),
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      onTap: onTap,
      child: AspectRatio(
        // Its own ratio, as the desktop's grid: a clamp would crop it.
        // A provider's 0 for a side would make it 0 or infinite: AspectRatio throws.
        aspectRatio: gif.width > 0 && gif.height > 0 ? gif.width / gif.height : 1,
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(DuvetTokens.radiusField), boxShadow: shadow),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: context.theme.colors.secondary),
                Image(
                  image: cachedImage(gif.preview, cacheWidth: (180 * MediaQuery.devicePixelRatioOf(context)).round()),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: Container(
                    height: 20,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: DuvetTokens.mediaScrim,
                      borderRadius: BorderRadius.circular(DuvetTokens.radiusChip),
                    ),
                    child: Text('GIF', style: DuvetType.tabLabel.copyWith(color: DuvetTokens.mediaInk)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// A chip: 32pt, `radius-chip`, raised; the chosen one in the selected state.
class _Chip extends StatelessWidget {
  final String text;
  final bool on;
  const _Chip({required this.text, required this.on});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: on ? tokens.selectedFill : colors.card,
        borderRadius: BorderRadius.circular(DuvetTokens.radiusChip),
        boxShadow: on ? null : tokens.shadowRest,
      ),
      child: Text(
        text,
        style: DuvetType.snippet.copyWith(
          color: on ? tokens.violetText : colors.foreground,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}
