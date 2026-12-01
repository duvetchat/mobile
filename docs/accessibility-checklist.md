# Accessibility checklist

What to try on a phone, screen by screen, and what should happen. The widget tests cover what a test can see
(`test/accessibility_test.dart`, `contrast_test.dart`, `keyboard_test.dart`, `screen_reader_test.dart`); TalkBack,
VoiceOver, Switch Access and a real 200% text size only run on a device.

Go through it four times:

- **TalkBack** (Android: Settings → Accessibility → TalkBack) and **VoiceOver** (iOS: Settings → Accessibility →
  VoiceOver). Swipe right and left to move, double tap to activate, and open the actions menu (TalkBack: swipe up then
  right, or the three-finger tap; VoiceOver: swipe up or down on the rotor's Actions).
- **200% text**: Android's largest Font size with Display size at Default; iOS's largest Larger Accessibility Size.
  Then Android 14's nonlinear scaling at its largest step.
- **Switch Access** (Android) with two switches, or a Bluetooth keyboard's Tab and Enter, which move the focus as a
  switch does.
- **All of it in English and in Spanish**: the phone's language set to Español (Latinoamérica), then back.

Mark each item when it holds in all four runs, and note the phone, its OS version and the app's version.

## Everywhere

- [ ] Every button, image, avatar and switch is read with a name; no control reads only as "button" or "unlabeled".
- [ ] No label or hint says "Double tap to…", "Toca dos veces para…" or "touch and hold" on its own: the screen
  reader says that itself. Where a tap does something the name doesn't say (rows that open options, invites that revoke,
  bans that open, files, GIFs, spoilers), TalkBack ends with its own "Double tap to show options", "…to revoke",
  "…to open", "…to play", "…to reveal".
- [ ] Group headers written in capitals (THEME, VOICE, a Space's categories, the emoji picker's sections) read as
  words in normal case ("Theme"), and as headings.
- [ ] Every Spanish label is Spanish, in Spanish word order: nothing reads "unread", "pinned", "+1" or another English
  word on a Spanish phone.
- [ ] At 200% text nothing is cut off or overlaps: rows grow, text wraps between words (a word is never broken), a line
  too long for its row ends in "…".
  No text is smaller than the rest of the app at that size.
- [ ] Every control is at least a fingertip wide (48 pt on Android, 44 on iOS): top bar icons, Back, Cancel, switches,
  chips, the reply bar's @, the quick reactions, the emoji picker's tabs and emoji.
- [ ] With Switch Access or a keyboard, every control takes the focus in turn, with a blue ring round it, and Enter or
  the select switch presses it. The focus never stops on one control, and comes back round to the start.
- [ ] A sheet or a menu closes with the screen reader's close gesture (TalkBack: back; VoiceOver: two-finger scrub), and
  from a keyboard with Escape.
- [ ] Text reads clearly in the light and the dark theme, on glass bars too, with whatever scrolls under them.

## Sign in and sign up

- [ ] Each field reads its name (Email, Password) and, when empty, its placeholder; an error is read as it appears.
- [ ] At 200%, the forms scroll and every button is whole.

## Chats

- [ ] The title, Friends (with its count of requests) and New conversation read in that order.
- [ ] A chat's row reads as one: its name, its status, "unread" ("sin leer") when it is, its mentions, "Pinned"
  ("Fijado") when pinned, its last message and its time.
- [ ] Holding a row (TalkBack: double tap and hold) opens its menu: Pin to top, Notifications.
- [ ] The tab bar reads "Chats, tab 1 of 4", and so on; at 200% its labels grow and the bar grows with them.

## A conversation and a room

- [ ] Each message is one stop that reads, in order: who wrote it ("You" for your own), the message it replies to, its
  text, its time (every message, though only a run's last shows it), then its reactions ("Reactions: 👍 2, you
  reacted").
- [ ] Its pictures, GIFs, files and a bot's buttons come right after it, each a stop of its own: "GIF, cat.gif",
  "Spoiler, Photo, dog.png", "PDF, notes.pdf, 2 KB". A GIF's badge is never read on its own.
- [ ] A message's actions menu has Reply, Message options, the author's profile, Jump to message (on a reply), each
  reaction's toggle and who reacted, and Add reaction.
- [ ] A spoiler in a message's text reads "spoiler" until "Reveal spoiler" is picked from the actions; then its text
  is read.
- [ ] A spoiler picture reads "Spoiler, Photo, …"; a double tap reveals it, then it reads "Photo, …".
- [ ] The top bar reads Back, the chat's name with its status or the room's description, then Call, Search and More.
  A room's name reads as a button that switches room.
- [ ] Replying: the reply bar reads "Replying to Maya", its @ reads "Mention Maya" ("Mencionar a Maya") with its state,
  on or off, and changes when pressed.
- [ ] The message field reads "Message Maya"; the mic reads "Record a voice note" ("Grabar una nota de voz"), and a
  double tap starts a hands-free recording with its own Cancel and Send. Touch still holds the mic to record.
- [ ] Holding a message (or Message options) opens the quick reactions, read "React with thumbs up" ("Reaccionar con
  pulgar arriba"), and its actions.
- [ ] At 200%, the top bar grows to fit the name and the status under it, the composer grows with its text, and the
  bubbles wrap.

## The emoji picker

- [ ] Its tabs (Emoji, Stickers, GIFs) read as buttons with the chosen one selected; at 200% they grow, and stand one
  under another when they don't fit side by side.
- [ ] Each emoji reads its name; at any text size the emoji keep their size and each cell is at least 48 pt.
- [ ] A sticker reads "Sticker …", and TalkBack offers "Double tap to send".

## Spaces

- [ ] View and sort Spaces, and Join or create a Space, read and work.
- [ ] Each Space reads its name, "unread" when it is, and who's online; at 200% the tiles grow to fit two lines of name.
- [ ] A Space's rooms: categories read as headings that expand and collapse; each room reads "# name" and its unread
  state.
- [ ] The Space's name in its top bar reads as a button that opens the Space menu.

## Calls

- [ ] The list reads each call's people, when and how long; the note about this phone's history is read.
- [ ] An incoming call reads its caller; Accept and Decline say what they do. In a call, mute and deafen are switches.

## You and settings

- [ ] Your card reads your name and username; Edit opens My account.
- [ ] Online and Do not disturb read as a choice of two, the chosen one selected; at 200% they stand one under another
  when they don't fit side by side, rather than shrink.
- [ ] Each section (My account, Attachments, Security, Devices, Audio, Appearance, Developer) opens a page whose title
  reads as a heading.
- [ ] My account: Change banner and Change profile photo read and open; each field reads its name.
- [ ] Appearance: Theme, Messages and Reply to a message read as choices; Faces in voice reads as a switch with its
  state.
- [ ] Audio: each volume reads as a slider with its value.
- [ ] Sign out asks first; the dialog's Close and its buttons read, and Escape closes it.

## Sheets and dialogs

- [ ] Set a custom status: the field reads "Status", Choose an emoji reads and opens the picker, Save and Clear read
  (dimmed while they can't be used).
- [ ] New conversation: Cancel, the search field and each person read; the picked people read as "Remove …" chips.
- [ ] Friends: All, Pending and Sent read as tabs with their counts; Add and Scan a friend's code read.
- [ ] Members: each member reads their name and status; TalkBack offers "Double tap to show options" for others.
- [ ] Notifications: each level reads with its state.
