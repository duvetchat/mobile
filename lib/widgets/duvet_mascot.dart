import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../l10n/l10n.dart';

/// The six moods of the Duvet ghost.
enum MascotState {
  /// Welcome and sign in.
  hello('hello'),

  /// Loading and "someone is typing".
  typing('typing'),

  /// Privacy, encryption, "only you can see this".
  underDuvet('under_duvet'),

  /// Empty chats, rooms and search results.
  empty('empty'),

  /// No connection, do not disturb.
  offline('offline'),

  /// Failed send, something went wrong.
  oops('oops');

  const MascotState(this.file);

  /// Asset file name, without folder or extension.
  final String file;

  /// Default screen-reader description.
  String get label => switch (this) {
    hello => deviceL10n.mascotHello,
    typing => deviceL10n.mascotTyping,
    underDuvet => deviceL10n.mascotUnderDuvet,
    empty => deviceL10n.mascotEmpty,
    offline => deviceL10n.mascotOffline,
    oops => deviceL10n.mascotOops,
  };
}

/// Draws the Duvet ghost in [state], picking the light or dark artwork from
/// the current [Theme]'s brightness. Pass [dark] to force one.
///
/// ```dart
/// const DuvetMascot(MascotState.empty, size: 160)
/// ```
class DuvetMascot extends StatelessWidget {
  const DuvetMascot(
    this.state, {
    super.key,
    this.size = 160,
    this.dark,
    this.semanticLabel,
    this.excludeFromSemantics = false,
  });

  final MascotState state;

  /// Width and height in logical pixels. The art is square.
  final double size;

  /// Forces the dark (`true`) or light (`false`) artwork. Null follows the theme.
  final bool? dark;

  /// Overrides [MascotState.label] for screen readers.
  final String? semanticLabel;

  /// Set when the ghost is decorative and nearby text already says the same.
  final bool excludeFromSemantics;

  static String assetPath(MascotState state, {required bool dark}) =>
      'assets/mascot/${dark ? 'dark' : 'light'}/${state.file}.svg';

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? Theme.of(context).brightness == Brightness.dark;
    return SvgPicture.asset(
      assetPath(state, dark: isDark),
      width: size,
      height: size,
      semanticsLabel: semanticLabel ?? state.label,
      excludeFromSemantics: excludeFromSemantics,
    );
  }
}
