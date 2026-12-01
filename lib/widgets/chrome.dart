import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../l10n/l10n.dart';
import '../shell.dart';
import '../theme.dart';
import 'depth.dart';
import 'duvet_mascot.dart';
import 'ghost_art.dart';
import 'glass.dart';
import 'rows.dart' show lineWidth;

/// Liquid Glass chrome: the bars (top, tab, composer). The lighter
/// `blur-chrome` over the saturated backdrop, and a 1px hairline on the edge
/// facing the content, shown once content scrolls beneath it.
class GlassChrome extends StatelessWidget {
  final Widget child;

  /// Where the hairline goes: the bottom edge for a top bar, the top for a
  /// bottom bar.
  final bool top;
  final bool hairline;

  const GlassChrome({required this.child, this.top = true, this.hairline = true, super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = context.duvet;
    final colors = context.theme.colors;
    final opaque = MediaQuery.highContrastOf(context);
    final edge = BorderSide(color: hairline ? tokens.hairline : Colors.transparent);
    final fill = DecoratedBox(
      decoration: BoxDecoration(
        color: opaque ? colors.background : tokens.glass,
        border: top ? Border(bottom: edge) : Border(top: edge),
      ),
      child: child,
    );
    if (opaque) return fill;
    return ClipRect(
      child: BackdropFilter(filter: glassBackdrop(DuvetTokens.blurChrome), child: fill),
    );
  }
}

/// An icon button: a 24px line icon in `ink`; pressing sinks it into a 40×40
/// `radius-field` well. It takes [tapTarget] square, the touch target Android
/// asks for (iOS 44).
class IconAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;

  /// A count on its corner, as on the desktop's Friends button: none at 0,
  /// 9+ past 9. [label] says it for screen readers.
  final int badge;

  /// The square it takes: Android's touch target (iOS asks for 44).
  static const tapTarget = 48.0;

  const IconAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color,
    this.badge = 0,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    const radius = BorderRadius.all(Radius.circular(DuvetTokens.radiusField));
    return Semantics(
      container: true,
      button: true,
      enabled: onPressed != null,
      label: label,
      excludeSemantics: true,
      onTap: onPressed,
      child: Pressable(
        onTap: onPressed,
        builder: (context, pressed) {
          final button = SizedBox.square(
            dimension: 40,
            child: AnimatedContainer(
              duration: pressed ? DuvetTokens.pressIn : DuvetTokens.pressOut,
              decoration: BoxDecoration(color: pressed ? colors.secondary : Colors.transparent, borderRadius: radius),
              child: InsetShadow(
                shadows: pressed ? tokens.shadowPressed : const [],
                borderRadius: radius,
                child: Center(
                  child: Icon(
                    icon,
                    size: 24,
                    color: onPressed == null ? colors.mutedForeground : (color ?? colors.foreground),
                  ),
                ),
              ),
            ),
          );
          if (badge <= 0) {
            return SizedBox.square(
              dimension: tapTarget,
              child: Center(child: button),
            );
          }
          final badged = Stack(
            clipBehavior: Clip.none,
            children: [
              button,
              Positioned(
                top: 1,
                right: 1,
                child: Container(
                  // As tall as large text needs.
                  constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.destructive,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: colors.background, width: 1.5),
                  ),
                  child: Text(
                    badge > 9 ? '9+' : '$badge',
                    style: DuvetType.tabLabel.copyWith(
                      color: colors.destructiveForeground,
                      fontWeight: FontWeight.w700,
                      height: 1,
                    ),
                  ),
                ),
              ),
            ],
          );
          return SizedBox.square(
            dimension: tapTarget,
            child: Center(child: badged),
          );
        },
      ),
    );
  }
}

/// The inline top bar of a pushed screen: glass, 52pt below the status bar, a
/// back chevron at x8, the title centered in `nav-title`, actions on the right.
/// From three icon actions the title has the room they leave, centered while
/// it fits there. Large text makes it taller rather than smaller: see
/// [rowHeight].
class GlassTopBar extends StatelessWidget {
  final Widget? title;
  final VoidCallback? onBack;
  final List<Widget> actions;
  final bool hairline;

  /// Under the title, one line in `caption`: who's online, a room's description.
  final String? subtitle;

  /// Under the bar, inside its glass: e.g. a [ConnectionBanner].
  final Widget? bottom;

  /// Tapping the title, e.g. the Channel Switcher: it gets a ⌄ and presses.
  final VoidCallback? onTitle;

  /// What screen readers call the tappable title.
  final String? titleLabel;

  /// In place of Back, e.g. Cancel.
  final Widget? leading;

  const GlassTopBar({
    this.title,
    this.onBack,
    this.actions = const [],
    this.hairline = true,
    this.subtitle,
    this.bottom,
    this.onTitle,
    this.titleLabel,
    this.leading,
    super.key,
  });

  /// The bar's own row, under the status bar: 52pt, or as tall as its title
  /// and [subtitle] need at a large text size.
  static double rowHeight(BuildContext context, {bool subtitle = false}) {
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle style) => scaler.scale(style.fontSize!) * style.height!;
    final lines = line(DuvetType.navTitle) + (subtitle ? line(DuvetType.caption) : 0);
    return math.max(DuvetTokens.sizeTopBar, lines + 8);
  }

  /// The bar's height with the status bar above it, for a title of one line.
  static double heightOf(BuildContext context) => MediaQuery.paddingOf(context).top + rowHeight(context);

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    // Both sides as wide, so the title stays centered; wider only when large
    // text needs it, never scaled down.
    // Text actions (Cancel, Save) take a wider slot than icons.
    final text = leading != null || actions.any((a) => a is! IconAction && a is! Builder);
    // An icon action's 40pt square sits in its 48pt target: 4pt from the
    // edge puts the square 8pt from it.
    final side = text ? 88.0 : 4 + IconAction.tapTarget * (actions.length > 1 ? actions.length : 1);
    // Three icons a side would leave a narrow phone's title little room (64pt
    // of 320): Back takes its own width then, and the title moves over only as
    // far as it must.
    final crowded = !text && actions.length > 2;
    final leadingSlot = ConstrainedBox(
      constraints: BoxConstraints(minWidth: crowded ? 4 + IconAction.tapTarget : side),
      child: Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        child: leading != null
            ? Padding(padding: const EdgeInsets.only(left: 8), child: leading)
            : onBack == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(left: 4),
                child: IconAction(icon: FLucideIcons.chevronLeft, label: context.l10n.commonBack, onPressed: onBack),
              ),
      ),
    );
    final heading = switch (subtitle) {
      null => title ?? const SizedBox.shrink(),
      final subtitle => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?title,
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DuvetType.caption.copyWith(color: colors.mutedForeground),
          ),
        ],
      ),
    };
    final titleSlot = DefaultTextStyle.merge(
      style: DuvetType.navTitle.copyWith(color: colors.foreground),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      child: onTitle == null
          ? Semantics(header: true, child: heading)
          : Semantics(
              container: true,
              header: true,
              button: true,
              label: titleLabel,
              excludeSemantics: titleLabel != null,
              onTap: onTitle,
              child: Pressable(
                onTap: onTitle,
                builder: (context, _) => ConstrainedBox(
                  // A whole touch target, however short the title.
                  constraints: const BoxConstraints(minWidth: IconAction.tapTarget, minHeight: IconAction.tapTarget),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(child: heading),
                      const SizedBox(width: 4),
                      Icon(FLucideIcons.chevronDown, size: 14, color: colors.mutedForeground),
                    ],
                  ),
                ),
              ),
            ),
    );
    final actionsSlot = ConstrainedBox(
      constraints: BoxConstraints(minWidth: side),
      child: Padding(
        padding: EdgeInsets.only(right: text ? 8 : 4),
        child: Align(
          alignment: Alignment.centerRight,
          widthFactor: 1,
          child: Row(mainAxisSize: MainAxisSize.min, children: actions),
        ),
      ),
    );
    return GlassChrome(
      hairline: hairline,
      child: Padding(
        padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: rowHeight(context, subtitle: subtitle != null),
              child: crowded
                  ? NavigationToolbar(leading: leadingSlot, middle: titleSlot, trailing: actionsSlot, middleSpacing: 0)
                  : Row(
                      children: [
                        leadingSlot,
                        Expanded(child: Center(child: titleSlot)),
                        actionsSlot,
                      ],
                    ),
            ),
            if (bottom case final bottom?) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: bottom),
          ],
        ),
      ),
    );
  }
}

/// The connection's state, in the chrome and never over content: a 36pt
/// `base-sunken` strip, e.g. "Reconnecting… messages will send when you're
/// back". Screen readers hear it change.
class ConnectionBanner extends StatelessWidget {
  final String text;
  final String? detail;
  final IconData icon;
  const ConnectionBanner({required this.text, this.detail, this.icon = FLucideIcons.wifiOff, super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    const radius = BorderRadius.all(Radius.circular(DuvetTokens.radiusField));
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        height: 36,
        decoration: BoxDecoration(color: colors.secondary, borderRadius: radius),
        child: InsetShadow(
          shadows: context.duvet.shadowWell,
          borderRadius: radius,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              ExcludeSemantics(child: Icon(icon, size: 16, color: colors.foreground)),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: text),
                      if (detail != null)
                        TextSpan(
                          text: ' $detail',
                          style: TextStyle(color: colors.mutedForeground),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DuvetType.caption.copyWith(color: colors.foreground),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tab root: the `large-title` scrolls away with the content, and a 52pt
/// glass bar with the `nav-title` fades in over it. The bar is laid over the
/// list, never inside it: no blur in a scrolling list.
class LargeTitlePage extends StatefulWidget {
  final String title;

  /// Before the title: the app icon on Chats, the screen the app opens on.
  final Widget? titleLeading;

  /// Beside the title, e.g. the connecting spinner.
  final Widget? titleTrailing;

  /// Under the title, scrolling with it, e.g. the search field.
  final Widget? header;
  final List<Widget> slivers;
  final Future<void> Function()? onRefresh;

  const LargeTitlePage({
    required this.title,
    required this.slivers,
    this.titleLeading,
    this.titleTrailing,
    this.header,
    this.onRefresh,
    super.key,
  });

  @override
  State<LargeTitlePage> createState() => _LargeTitlePageState();
}

class _LargeTitlePageState extends State<LargeTitlePage> {
  final _scroll = ScrollController();
  bool _collapsed = false;

  // The large title's height (8 above, then size × line height): past it, the bar shows.
  static final _titleExtent = 8 + DuvetType.largeTitle.fontSize! * DuvetType.largeTitle.height!;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final collapsed = _scroll.offset > _titleExtent;
      if (collapsed != _collapsed) setState(() => _collapsed = collapsed);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final padding = MediaQuery.paddingOf(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    Widget list = CustomScrollView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, padding.top + 8, 16, 0),
          sliver: SliverToBoxAdapter(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final title = Semantics(
                  header: true,
                  child: Text(widget.title, style: DuvetType.largeTitle.copyWith(color: colors.foreground)),
                );
                // Beside its icon and buttons (two at most) while it fits there on one line; with large text, under
                // them and the whole width, so its word is never broken.
                final stacked =
                    lineWidth(context, widget.title, DuvetType.largeTitle) +
                        (widget.titleLeading == null ? 0 : 44) +
                        2 * IconAction.tapTarget +
                        8 >
                    constraints.maxWidth;
                if (stacked) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [?widget.titleLeading, const Spacer(), ?widget.titleTrailing]),
                      const SizedBox(height: 4),
                      title,
                    ],
                  );
                }
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // The night sky beside the title, clear of its buttons (the tab
                    // roots' titles are all one short word); it scrolls away with it.
                    // Not in the wide layout's list, where the title's buttons would sit over it.
                    if (!(Shell.maybeOf(context)?.wide ?? false) || MediaQuery.sizeOf(context).width >= 372)
                      Positioned(
                        left: widget.titleLeading == null ? 128 : 172,
                        top: -6,
                        child: const NightSky.title(width: 120),
                      ),
                    Row(
                      children: [
                        if (widget.titleLeading case final leading?) ...[leading, const SizedBox(width: 12)],
                        Expanded(child: title),
                        ?widget.titleTrailing,
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        if (widget.header case final header?) SliverToBoxAdapter(child: header),
        ...widget.slivers,
        SliverPadding(padding: EdgeInsets.only(bottom: padding.bottom + 16)),
      ],
    );
    if (widget.onRefresh case final refresh?) {
      list = RefreshIndicator(edgeOffset: padding.top, onRefresh: refresh, child: list);
    }
    return Stack(
      children: [
        Positioned.fill(child: list),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: !_collapsed,
            child: ExcludeSemantics(
              excluding: !_collapsed,
              child: AnimatedOpacity(
                opacity: _collapsed ? 1 : 0,
                duration: reduce ? Duration.zero : const Duration(milliseconds: 200),
                curve: DuvetTokens.decelerate,
                // The tab's title, collapsed: Inter like the large one.
                child: GlassTopBar(
                  title: Text(
                    widget.title,
                    style: DuvetType.largeTitle.copyWith(
                      fontSize: 20,
                      letterSpacing: 20 * -0.02,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// One tab of the [DuvetTabBar].
typedef TabItem = ({IconData icon, String label});

/// The bottom tab bar: glass, 56pt above the safe area, four equal columns.
/// The active tab is `accent-text` with a 56×32 `accent-tint` pill behind its
/// icon, which springs between tabs. Large text makes it taller: see
/// [rowHeight].
class DuvetTabBar extends StatelessWidget {
  final int index;
  final List<TabItem> items;
  final ValueChanged<int> onChange;

  const DuvetTabBar({required this.index, required this.items, required this.onChange, super.key});

  /// The bar above the safe area: 56pt, and as much more as large text adds
  /// to the labels' line.
  static double rowHeight(BuildContext context) {
    final label = DuvetType.tabLabel;
    return DuvetTokens.sizeTabBar +
        (MediaQuery.textScalerOf(context).scale(label.fontSize!) - label.fontSize!) * label.height!;
  }

  static double heightOf(BuildContext context) => rowHeight(context) + MediaQuery.paddingOf(context).bottom;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return GlassChrome(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        child: SizedBox(
          height: rowHeight(context),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final column = constraints.maxWidth / items.length;
              return Stack(
                children: [
                  AnimatedPositioned(
                    duration: reduce ? Duration.zero : DuvetTokens.tabPill,
                    curve: DuvetTokens.pillSpring,
                    left: column * index + column / 2 - 28,
                    top: 4,
                    width: 56,
                    height: 32,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: tokens.azureTint, borderRadius: BorderRadius.circular(16)),
                    ),
                  ),
                  Row(
                    children: [
                      for (final (i, item) in items.indexed)
                        Expanded(
                          child: Semantics(
                            button: true,
                            selected: i == index,
                            inMutuallyExclusiveGroup: true,
                            label: item.label,
                            hint: context.l10n.shellTabOf(i + 1, items.length),
                            excludeSemantics: true,
                            onTap: () => onChange(i),
                            child: Pressable(
                              onTap: () => onChange(i),
                              scale: 0.94,
                              builder: (context, _) {
                                final color = i == index ? tokens.accentText : colors.mutedForeground;
                                return Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Column(
                                    children: [
                                      Icon(item.icon, size: 24, color: color),
                                      const SizedBox(height: 4),
                                      // One line, as wide as its column; cut short there rather than wrapped.
                                      Text(
                                        item.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: DuvetType.tabLabel.copyWith(color: color),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The wide layout's rail, in place of the tab bar: the same destinations down the window's edge, the first two
/// over [children] (the user's Spaces, as the desktop's rail has them) and the rest under.
class DuvetNavRail extends StatelessWidget {
  /// The destination shown; none marked when it's one of [children].
  final int index;
  final List<TabItem> items;
  final ValueChanged<int> onChange;
  final List<Widget> children;

  const DuvetNavRail({
    required this.index,
    required this.items,
    required this.onChange,
    this.children = const [],
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.duvet;
    final padding = MediaQuery.paddingOf(context);
    Widget item(int i) => _RailItem(
      item: items[i],
      selected: i == index,
      hint: context.l10n.shellTabOf(i + 1, items.length),
      onTap: () => onChange(i),
    );
    final rule = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      child: SizedBox(height: 1, child: ColoredBox(color: tokens.hairline)),
    );
    return Padding(
      padding: EdgeInsets.only(top: padding.top + 4, bottom: padding.bottom + 4),
      child: Column(
        children: [
          for (var i = 0; i < 2 && i < items.length; i++) item(i),
          if (children.isNotEmpty) rule,
          Expanded(
            child: ListView(padding: EdgeInsets.zero, children: children),
          ),
          if (children.isNotEmpty) rule,
          for (var i = 2; i < items.length; i++) item(i),
        ],
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  final TabItem item;
  final bool selected;
  final String hint;
  final VoidCallback onTap;
  const _RailItem({required this.item, required this.selected, required this.hint, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final tokens = context.duvet;
    final color = selected ? tokens.accentText : context.theme.colors.mutedForeground;
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: item.label,
      hint: hint,
      excludeSemantics: true,
      onTap: onTap,
      child: Pressable(
        onTap: onTap,
        scale: 0.94,
        builder: (context, _) => SizedBox(
          width: double.infinity,
          height: DuvetTokens.sizeTabBar,
          child: Stack(
            alignment: Alignment.topCenter,
            children: [
              if (selected)
                Positioned(
                  top: 4,
                  width: 56,
                  height: 32,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: tokens.azureTint, borderRadius: BorderRadius.circular(16)),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  children: [
                    Icon(item.icon, size: 24, color: color),
                    const SizedBox(height: 4),
                    Text(item.label, style: DuvetType.tabLabel.copyWith(color: color)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One of the rail's own buttons: a Space's icon, say, with a bar at the edge that is short for news in it and
/// tall while it's the one open.
class RailButton extends StatelessWidget {
  final String label;
  final bool selected;
  final bool unread;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget child;

  const RailButton({
    required this.label,
    required this.onTap,
    required this.child,
    this.selected = false,
    this.unread = false,
    this.onLongPress,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Semantics(
      button: true,
      selected: selected,
      label: unread ? context.l10n.shellUnreadLabel(label) : label,
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Pressable(
        onTap: onTap,
        onLongPress: onLongPress,
        scale: 0.94,
        builder: (context, _) => SizedBox(
          width: double.infinity,
          height: 52,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (selected || unread)
                Positioned(
                  left: 0,
                  width: 3,
                  height: selected ? 28 : 8,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.foreground,
                      borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)),
                    ),
                  ),
                ),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

/// A screen title-less placeholder: an icon and a line, centered; or the ghost
/// over a `title`-type heading.
class EmptyState extends StatelessWidget {
  final IconData? icon;
  final MascotState? mascot;
  final String text;
  final Widget? action;
  const EmptyState({this.icon, this.mascot, required this.text, this.action, super.key})
    : assert((icon == null) != (mascot == null), 'Give an icon or a mascot');

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (mascot case final mascot?)
              // Shrinks rather than overflows when the keyboard leaves little room.
              Flexible(
                child: FittedBox(fit: BoxFit.scaleDown, child: DuvetMascot(mascot, excludeFromSemantics: true)),
              )
            else
              Icon(icon, size: 32, color: colors.mutedForeground),
            SizedBox(height: mascot == null ? 12 : 16),
            Text(
              text,
              textAlign: TextAlign.center,
              style: mascot == null
                  ? DuvetType.body.copyWith(color: colors.mutedForeground)
                  : DuvetType.title.copyWith(color: colors.foreground),
            ),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}
