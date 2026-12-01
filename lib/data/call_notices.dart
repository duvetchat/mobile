import 'models.dart';
import '../l10n/l10n.dart';

/// Which of its sentences a call notice says to whoever reads it, as the
/// desktop has them:
/// - [joined]: others got into the call, and so did the reader, or it was
///   theirs: "Alice started a call that lasted 5 minutes.";
/// - [missed]: others got into it, but not the reader (a group's call): "You
///   missed a call from Alice that lasted 12 minutes.";
/// - [unanswered]: nobody but its caller got in, and the reader is the
///   caller: "You started a call. No one answered.";
/// - [missedUnanswered]: nobody but its caller got in, and the reader is
///   someone it rang: "You missed a call from Alice.".
enum CallNoticeCase { joined, missed, unanswered, missedUnanswered }

/// The case of [call], placed by [callerId], for the reader [me] (null:
/// nobody it knows).
CallNoticeCase callNoticeCase(CallNotice call, String callerId, String? me) {
  final mine = me != null && me == callerId;
  if (!call.participants.any((id) => id != callerId)) {
    return mine ? CallNoticeCase.unanswered : CallNoticeCase.missedUnanswered;
  }
  return mine || (me != null && call.participants.contains(me)) ? CallNoticeCase.joined : CallNoticeCase.missed;
}

/// How long a call lasted, ringing included: "a few seconds" under a minute,
/// then in whole minutes, and from an hour in hours and minutes.
String callDuration(Duration d) {
  final minutes = d.inMinutes;
  final l10n = deviceL10n;
  if (minutes < 1) return l10n.chatCallDurationSeconds;
  if (minutes < 60) return l10n.chatCallDurationMinutes(minutes);
  return minutes % 60 == 0
      ? l10n.chatCallDurationHours(minutes ~/ 60)
      : l10n.chatCallDurationHoursMinutes(minutes ~/ 60, minutes % 60);
}

/// A call notice's sentence for its reader: [before], then the caller's
/// [name], which stands out as the pin notice's names do (empty when the
/// sentence says "You" for them), then [after]. [missed]: the reader missed
/// the call, and its phone is red.
typedef CallNoticeLine = ({bool missed, String before, String name, String after});

/// What [m]'s call notice says to the reader [me]; null for any other
/// message.
CallNoticeLine? callNoticeLine(ChatMessage m, String? me) {
  final call = m.call;
  final callerId = m.authorId;
  if (call == null || callerId == null) return null;
  final name = m.authorName;
  final lasted = callDuration(call.duration);
  final l10n = deviceL10n;
  return switch (callNoticeCase(call, callerId, me)) {
    CallNoticeCase.joined when callerId == me => _around(false, l10n.chatCallNoticeYouStarted(lasted)),
    CallNoticeCase.joined => _around(false, l10n.chatCallNoticeStarted(_name, lasted), name),
    CallNoticeCase.missed => _around(true, l10n.chatCallNoticeMissed(_name, lasted), name),
    CallNoticeCase.unanswered => _around(false, l10n.chatCallNoticeYouUnanswered),
    CallNoticeCase.missedUnanswered => _around(true, l10n.chatCallNoticeMissedUnanswered(_name), name),
  };
}

/// Where a sentence's {name} goes, which [_around] fills: a mark no name holds.
const _name = '\u0000';

/// [sentence] as a call notice's line, its caller's [name] where its {name} was, wherever the language puts it.
CallNoticeLine _around(bool missed, String sentence, [String name = '']) {
  final at = sentence.indexOf(_name);
  if (at < 0) return (missed: missed, before: sentence, name: '', after: '');
  return (missed: missed, before: sentence.substring(0, at), name: name, after: sentence.substring(at + 1));
}

/// Whether [me] saw the call, as the API counts it for its notice: they were
/// in it, or [answered] it from one of their devices, accepting or declining
/// it. The API leaves the conversation read for them up to the notice; it's
/// unread only for those the call rang who never answered.
bool callNoticeSeen(CallNotice call, String me, {required bool answered}) => answered || call.participants.contains(me);
