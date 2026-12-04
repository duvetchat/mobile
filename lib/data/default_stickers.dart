// The default stickers: packs the API ships, which anyone may send anywhere, in a room or a conversation, whatever
// Space they're in (`GET /api/stickers/default`). A message names one by its ID, `<pack>/<sticker>`, in
// `default_sticker_id`, beside `sticker_attachment_id`, a Space's sticker's image: a message has one sticker at most.
//
// The app carries a sticker to send as one string ([Sticker.sendId]), through the composer and a conversation's record
// of what waits: a Space's sticker's attachment ID (a UUID) or a default sticker's ID, which always has its `/`. The
// request takes it as one field or the other ([stickerFields]).

/// A default sticker's ID: its pack's and its own, lower-case letters, digits and hyphens.
final _defaultStickerId = RegExp(r'^[a-z0-9][a-z0-9-]*/[a-z0-9][a-z0-9-]*$');

/// Whether a sticker to send is a default sticker's ID, not a Space's sticker's attachment ID.
bool isDefaultStickerId(String sticker) => _defaultStickerId.hasMatch(sticker);

/// A sticker to send as the request's fields: a default sticker's `defaultStickerId`, a Space's
/// `stickerAttachmentId`, the other null.
({String? stickerAttachmentId, String? defaultStickerId}) stickerFields(String? sticker) => switch (sticker) {
  null || '' => (stickerAttachmentId: null, defaultStickerId: null),
  final s when isDefaultStickerId(s) => (stickerAttachmentId: null, defaultStickerId: s),
  final s => (stickerAttachmentId: s, defaultStickerId: null),
};
