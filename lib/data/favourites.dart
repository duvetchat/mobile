import 'package:flutter/foundation.dart';

import 'models.dart';

/// What a [Favourite] is of, and so what its target names.
enum FavouriteKind {
  /// A Unicode emoji: the character itself.
  emoji,

  /// A Space's emoji, by its ID.
  customEmoji,

  /// A Space's sticker, by its own ID, not the attachment ID a message carries.
  sticker,

  /// A default sticker, by its ID (`<pack>/<sticker>`).
  defaultSticker,
}

/// An emoji or a sticker the user keeps at hand, on their account (#503): every device of theirs has it.
class Favourite {
  final FavouriteKind kind;
  final String target;

  /// When it was added, by the API's clock; null for one it hasn't answered yet.
  final DateTime? addedAt;

  /// A Space's emoji or sticker as it is now, though the user left its Space; null once it's deleted, and for the other
  /// kinds.
  final CustomEmoji? emoji;
  final Sticker? sticker;

  const Favourite(this.kind, this.target, {this.addedAt, this.emoji, this.sticker});

  const Favourite.ofEmoji(String emoji) : this(FavouriteKind.emoji, emoji);

  Favourite.ofCustomEmoji(CustomEmoji emoji) : this(FavouriteKind.customEmoji, emoji.id, emoji: emoji);

  Favourite.ofSticker(Sticker sticker)
    : this(
        sticker.art == null ? FavouriteKind.sticker : FavouriteKind.defaultSticker,
        sticker.id,
        sticker: sticker.art == null ? sticker : null,
      );

  // What has a character drawn as an emoji, which the API always keeps (❤️, never ❤).
  static const _emojiMark = '\u{FE0F}';

  /// One text for each favourite, however its emoji is written.
  String get key => '${kind.index}:${kind == FavouriteKind.emoji ? target.replaceAll(_emojiMark, '') : target}';
}

/// What a menu offers for an emoji or a sticker: false, to remove one that is a favourite; true, to add one the user
/// can use now ([usable]), as the API adds no other; null, nothing, while the app doesn't know the [favourites].
bool? favouriteOffer(List<Favourite>? favourites, Favourite favourite, {bool usable = true}) {
  if (favourites == null) return null;
  if (favourites.any((f) => f.key == favourite.key)) return false;
  return usable ? true : null;
}

class _Change {
  final Favourite favourite;
  final bool add;
  const _Change(this.favourite, {required this.add});
}

/// The user's favourites, in the order they added them, as the desktop keeps them: the list a session asks for, what
/// FAVOURITE_ADD and FAVOURITE_REMOVE changed since, and over them the changes made here, which show at once, until the
/// API answers each. Null while the app doesn't know them (no list came: an API from before them, say).
class Favourites extends ChangeNotifier implements ValueListenable<List<Favourite>?> {
  List<Favourite>? _kept;

  // What changed since the list was asked for last: it goes over the list as it comes, which may have been read before.
  final _since = <_Change>[];

  // The changes made here that the API hasn't answered, the last one of each favourite.
  final _unanswered = <String, _Change>{};

  // Each change waits for the ones before it: the account's order is theirs, and one added and removed at once ends up
  // removed.
  Future<void> _turn = Future.value();
  int _asked = 0;
  int _session = 0;

  List<Favourite>? _value;

  @override
  List<Favourite>? get value => _value;

  void _publish() {
    final kept = _kept;
    final has = {...?kept?.map((f) => f.key)};
    _value = kept == null
        ? null
        : [
            for (final f in kept)
              if (_unanswered[f.key]?.add != false) f,
            for (final MapEntry(:key, value: change) in _unanswered.entries)
              if (change.add && !has.contains(key)) change.favourite,
          ];
    notifyListeners();
  }

  static List<Favourite> _changed(List<Favourite> list, _Change change) {
    final others = [...list]..removeWhere((f) => f.key == change.favourite.key);
    if (!change.add) return others;
    final at = change.favourite.addedAt;
    // Added again, it takes the place it had.
    final after = at == null ? others.length : others.lastIndexWhere((f) => !(f.addedAt?.isAfter(at) ?? false)) + 1;
    return others..insert(after, change.favourite);
  }

  void _apply(_Change change) {
    _since.add(change);
    if (_kept case final kept?) _kept = _changed(kept, change);
    _publish();
  }

  /// A session is asking for the list: the number [loaded] takes its answer with.
  int asked() {
    _since.clear();
    return ++_asked;
  }

  /// The [list] asked for as [ask]: dropped once a later session asked again, or the user signed out.
  void loaded(int ask, List<Favourite> list) {
    if (ask != _asked) return;
    _kept = _since.fold<List<Favourite>>(list, _changed);
    _publish();
  }

  /// Added, or removed, on any of the user's devices.
  void heard(Favourite favourite, {required bool add}) => _apply(_Change(favourite, add: add));

  /// The Space's emoji or sticker [id] deleted: its favourite stays until the user removes it, with nothing to show.
  void gone(String id) {
    _kept = _kept?.map((f) => f.target == id ? Favourite(f.kind, id, addedAt: f.addedAt) : f).toList();
    _publish();
  }

  /// Adds [favourite], or removes it: here at once, then with [send], which gives the added one as the API has it. One
  /// that fails goes back to how it was, and throws what [send] threw.
  Future<void> change(Favourite favourite, {required bool add, required Future<Favourite?> Function() send}) {
    final session = _session;
    final key = favourite.key;
    final change = _Change(favourite, add: add);
    _unanswered
      ..remove(key)
      ..[key] = change;
    _publish();
    final answered = _turn.then((_) async {
      // Signed out meanwhile: it was another account's.
      if (session != _session) return;
      try {
        final saved = await send();
        if (session == _session) _apply(_Change(saved ?? favourite, add: add));
      } finally {
        if (identical(_unanswered[key], change)) {
          _unanswered.remove(key);
          _publish();
        }
      }
    });
    _turn = answered.then((_) {}, onError: (_) {});
    return answered;
  }

  /// Signed out.
  void clear() {
    _asked++;
    _session++;
    _since.clear();
    _unanswered.clear();
    _kept = null;
    _publish();
  }
}
