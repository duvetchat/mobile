import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/favourites.dart';
import '../data/models.dart';
import '../data/scope.dart';
import '../l10n/l10n.dart';
import '../space_admin.dart';

/// A menu's item for a favourite: to [add] it, or to remove it.
({IconData icon, String label}) favouriteItem(BuildContext context, {required bool add}) => add
    ? (icon: FLucideIcons.star, label: context.l10n.mediaFavouriteAdd)
    : (icon: FLucideIcons.starOff, label: context.l10n.mediaFavouriteRemove);

/// Adds [favourite], or removes it, and answers whether it was done. The favourites show it at once; one that fails
/// goes back, and says why over the screen, though what asked for it (a picker, closed since) went meanwhile.
Future<bool> changeFavourite(BuildContext context, Favourite favourite, {required bool add}) async {
  if (!context.mounted) return false;
  final screen = Navigator.of(context, rootNavigator: true).context;
  try {
    await context.repository.setFavourite(favourite, add: add);
    return true;
  } catch (e) {
    debugPrint('favourite: $e');
    if (screen.mounted) adminToast(screen, e is ActionFailed ? e.message : screen.l10n.mediaFavouriteChangeFailed);
    return false;
  }
}
