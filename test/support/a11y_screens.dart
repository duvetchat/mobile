// The app's main screens, each reached from the start as a person would (mobile#54): the accessibility tests run
// Flutter's guidelines on every one of them.
import 'package:clock/clock.dart';
import 'package:duvet/data/appearance.dart';
import 'package:duvet/data/models.dart';
import 'package:duvet/l10n/l10n.dart';
import 'package:duvet/main.dart';
import 'package:duvet/widgets/avatar.dart';
import 'package:duvet/widgets/chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_repository.dart';

typedef Config = ({bool dark, double scale, bool spanish});

/// Both themes, both text sizes (100% and Android's largest, 200%) and both languages, each pair of them together
/// once: four runs, where every combination would take eight.
const configs = <Config>[
  (dark: false, scale: 1, spanish: false),
  (dark: true, scale: 1, spanish: true),
  (dark: false, scale: 2, spanish: true),
  (dark: true, scale: 2, spanish: false),
];

String describe(Config c) =>
    '${c.dark ? 'dark' : 'light'}, ${(c.scale * 100).round()}% text, ${c.spanish ? 'Spanish' : 'English'}';

final day = Clock.fixed(DateTime(2026, 10, 23, 12));

Future<FakeRepository> app(WidgetTester tester, Config c) async {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = c.scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  if (c.spanish) {
    tester.platformDispatcher.localesTestValue = const [Locale('es', 'MX')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  }
  final repository = FakeRepository();
  final appearance = Appearance(MemoryAppearanceStore())..value = c.dark ? ThemeMode.dark : ThemeMode.light;
  await tester.pumpWidget(DuvetApp(repository: repository, appearance: appearance));
  await tester.pumpAndSettle();
  return repository;
}

AppLocalizations words(WidgetTester tester) => tester.element(find.byType(DuvetTabBar)).l10n;

Future<void> tab(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text(label)));
  await tester.pumpAndSettle();
}

Future<void> tapText(WidgetTester tester, String text) async {
  final f = find.text(text).hitTestable();
  await tester.tap(f.first);
  await tester.pumpAndSettle();
}

Future<void> section(WidgetTester tester, String label) async {
  final row = find.text(label);
  await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).last);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

List<String> clipped(WidgetTester tester) {
  final out = <String>[];
  void visit(RenderObject o) {
    if (o is RenderParagraph && o.hasSize && o.size.width > 0) {
      final need = o.getMaxIntrinsicHeight(o.size.width);
      if (need > o.size.height + 0.5) {
        out.add('cut "${o.text.toPlainText()}" ${o.size.height.toStringAsFixed(1)} < ${need.toStringAsFixed(1)}');
      }
    }
    o.visitChildren(visit);
  }

  for (final v in tester.binding.renderViews) {
    visit(v);
  }
  return out;
}

Future<void> tapLabel(WidgetTester tester, String label) async {
  await tester.tap(find.bySemanticsLabel(label).hitTestable().first);
  await tester.pumpAndSettle();
}

/// A chat with what a message can carry: a reply, reactions, a GIF, a spoiler and a file.
void richChat(FakeRepository r) => r.history['c-maya']!.addAll([
  ChatMessage(
    id: 'm5',
    authorId: FakeRepository.maya,
    authorName: 'Maya',
    content: 'Look ||the surprise|| here',
    createdAt: DateTime(2026, 10, 23, 9, 5),
    reactions: [
      Reaction(emoji: '👍', users: {FakeRepository.maya, FakeRepository.me.id}),
    ],
    attachments: const [
      MessageAttachment(
        id: 'a1',
        filename: 'cat.gif',
        contentType: 'image/gif',
        url: 'https://x.invalid/cat.gif',
        width: 100,
        height: 80,
      ),
      MessageAttachment(
        id: 'a2',
        filename: 'SPOILER_dog.png',
        contentType: 'image/png',
        url: 'https://x.invalid/dog.png',
        width: 100,
        height: 80,
      ),
      MessageAttachment(
        id: 'a3',
        filename: 'notes.pdf',
        contentType: 'application/pdf',
        url: 'https://x.invalid/notes.pdf',
        sizeBytes: 2048,
      ),
    ],
  ),
  FakeRepository.message(
    'm6',
    author: FakeRepository.me.id,
    name: 'Gaby',
    text: 'Sure',
    reply: const MessageReply(messageId: 'm5', authorName: 'Maya', content: 'Look'),
  ),
]);

/// Storage with buckets of the user's own and files in each place (mobile#24).
void storageOf(FakeRepository r) {
  const mb = 1024 * 1024;
  MyFile file(String id, String name, String type, int size) => MyFile(
    id: id,
    name: name,
    contentType: type,
    sizeBytes: size,
    createdAt: DateTime(2026, 10, 20),
    url: 'https://x.invalid/$name',
  );
  r.files = [
    file('f1', 'launch-poster.png', 'image/png', 3 * mb),
    file('f2', 'voice-note.ogg', 'audio/ogg', 220 * 1024),
    file('f3', 'quarterly-report.pdf', 'application/pdf', 1200 * 1024),
  ];
  r.fileStorage['f1'] = 'b-bb';
  r.usage = const StorageInfo(
    used: 220 * 1024 + 1200 * 1024,
    max: 5 * 1024 * mb,
    uploadLimit: 25 * mb,
    buckets: [
      Bucket(id: 'b-bb', name: 'Backblaze', used: 640 * mb, active: true),
      Bucket(id: 'b-r2', name: 'Old R2', max: 10 * 1024 * mb, uploadLimit: 50 * mb),
    ],
  );
}

/// The user's transfer to Backblaze, [moved] of its 10 files moved; [failed] stayed behind once it ended.
StorageTransfer storageTransfer(TransferStatus status, {int moved = 3, int failed = 0}) => StorageTransfer(
  id: 't-1',
  ownerId: FakeRepository.me.id,
  startedBy: FakeRepository.me.id,
  targetBucketId: 'b-bb',
  status: status,
  totalFiles: 10,
  totalBytes: 30 * 1024 * 1024,
  movedFiles: moved,
  movedBytes: moved * 3 * 1024 * 1024,
  failedFiles: failed,
);

/// Taps what [label] names on a page, scrolled to from the page's top: its list builds what's in view.
Future<void> tapOnPage(WidgetTester tester, Pattern label) async {
  final page = find.byType(Scrollable).first;
  final found = find.bySemanticsLabel(label);
  await tester.drag(page, const Offset(0, 10000));
  await tester.pumpAndSettle();
  for (var i = 0; i < 30 && found.evaluate().isEmpty; i++) {
    await tester.drag(page, const Offset(0, -200));
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(found.first), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(found.hitTestable().first);
  await tester.pumpAndSettle();
}

/// The user's storage page, with buckets and files.
Future<void> storagePage(WidgetTester t, AppLocalizations l, FakeRepository r) async {
  storageOf(r);
  await tab(t, l.shellYou);
  await section(t, l.settingsSectionAttachments);
}

/// One storage's files on the storage page, one of them picked to move.
Future<void> storagePicked(WidgetTester t, AppLocalizations l, FakeRepository r) async {
  await storagePage(t, l, r);
  await tapOnPage(t, l.settingsStorageDefault);
  await tapOnPage(t, RegExp(r'^voice-note\.ogg'));
}

/// The Design Guild's storage page, with two buckets and their files, one bucket's files listed and one of them
/// picked to move, while another admin's transfer runs (mobile#195).
Future<void> spaceStoragePicked(WidgetTester t, AppLocalizations l, FakeRepository r) async {
  const mb = 1024 * 1024;
  MyFile file(String id, String name) => MyFile(
    id: id,
    name: name,
    contentType: 'image/png',
    sizeBytes: mb,
    createdAt: DateTime(2026, 10, 20),
    url: 'https://x.invalid/$name',
  );
  r
    ..spaceFileBucket.addAll({'a-1': 'b-1', 'a-2': 'b-2'})
    ..storageOfSpace = SpaceStorage(
      used: 2 * mb,
      files: [file('a-1', 'party-parrot.gif'), file('a-2', 'old-sticker.png')],
      buckets: const [
        Bucket(id: 'b-1', name: 'Guild R2', used: mb, active: true),
        Bucket(id: 'b-2', name: 'Archive', used: mb, max: 100 * mb),
      ],
    );
  await tab(t, l.shellSpaces);
  await tapText(t, 'Design Guild');
  await tapLabel(t, l.shellSpaceMenuLabel('Design Guild'));
  await tapLabel(t, l.spaceSettings);
  await tapOnPage(t, RegExp('^${l.spaceSectionStorage}, '));
  r.transferUpdate(
    const StorageTransfer(
      id: 't-9',
      ownerId: 's-guild',
      startedBy: FakeRepository.maya,
      sourceBucketId: 'b-2',
      targetBucketId: 'b-1',
      status: TransferStatus.moving,
      totalFiles: 4,
      movedFiles: 1,
    ),
    live: false,
  );
  await t.pumpAndSettle();
  await tapOnPage(t, 'Guild R2');
  await tapOnPage(t, RegExp(r'^party-parrot\.gif'));
}

final screens = <String, Future<void> Function(WidgetTester, AppLocalizations, FakeRepository)>{
  'rich chat': (t, l, r) async {
    richChat(r);
    await tapText(t, 'Maya');
  },
  'message options': (t, l, _) async {
    await tapText(t, 'Maya');
    await t.longPress(find.text('Hey! Did you see the new tab bar?'));
    await t.pumpAndSettle();
  },
  'profile': (t, l, _) async {
    await tapText(t, 'Maya');
    // Their avatar beside their message; screen readers have it among the message's actions.
    await t.tap(find.byType(UserAvatar).hitTestable().last);
    await t.pumpAndSettle();
  },
  'add menu': (t, l, _) async {
    await tapText(t, 'Maya');
    await tapLabel(t, l.chatAddMenuLabel);
  },
  'emoji picker': (t, l, _) async {
    await tapText(t, 'Maya');
    await tapLabel(t, l.mediaPickerLabel);
  },
  'chat search': (t, l, _) async {
    await tapText(t, 'Maya');
    await tapLabel(t, l.commonSearch);
  },
  'chat more': (t, l, _) async {
    await tapText(t, 'Maya');
    await tapLabel(t, l.commonMore);
  },
  'new conversation': (t, l, _) async => tapLabel(t, l.peopleNewConversation),
  'friends': (t, l, _) async => tapLabel(t, l.peopleFriends),
  'join space': (t, l, _) async {
    await tab(t, l.shellSpaces);
    await tapLabel(t, l.shellJoinOrCreateSpace);
  },
  'space menu': (t, l, _) async {
    await tab(t, l.shellSpaces);
    await tapText(t, 'Design Guild');
    await tapLabel(t, l.shellSpaceMenuLabel('Design Guild'));
  },
  'members': (t, l, _) async {
    await tab(t, l.shellSpaces);
    await tapText(t, 'Design Guild');
    await tapText(t, '# general');
    await tapLabel(t, l.commonMore);
    await tapText(t, l.peopleMembersTitle);
  },
  'custom status': (t, l, _) async {
    await tab(t, l.shellYou);
    await tapLabel(t, l.statusCustomTitle);
  },
  'notification menu': (t, l, _) async {
    await t.longPress(find.text('Maya').first);
    await t.pumpAndSettle();
    await tapLabel(t, l.shellNotificationsMenu);
  },
  'chats': (t, l, _) async {},
  'dm': (t, l, _) async => tapText(t, 'Maya'),
  'spaces': (t, l, _) async => tab(t, l.shellSpaces),
  'space rooms': (t, l, _) async {
    await tab(t, l.shellSpaces);
    await tapText(t, 'Design Guild');
  },
  'room': (t, l, _) async {
    await tab(t, l.shellSpaces);
    await tapText(t, 'Design Guild');
    await tapText(t, '# general');
  },
  'calls': (t, l, _) async => tab(t, l.shellCalls),
  'you': (t, l, _) async => tab(t, l.shellYou),
  'my account': (t, l, _) async {
    await tab(t, l.shellYou);
    await section(t, l.settingsSectionAccount);
  },
  'attachments': (t, l, _) async {
    await tab(t, l.shellYou);
    await section(t, l.settingsSectionAttachments);
  },
  'security': (t, l, _) async {
    await tab(t, l.shellYou);
    await section(t, l.settingsSectionSecurity);
  },
  'devices': (t, l, _) async {
    await tab(t, l.shellYou);
    await section(t, l.e2eDevices);
  },
  'appearance': (t, l, _) async {
    await tab(t, l.shellYou);
    await section(t, l.settingsSectionAppearance);
  },
  'developer': (t, l, _) async {
    await tab(t, l.shellYou);
    await section(t, l.settingsGroupDeveloper);
  },
  'sign out': (t, l, _) async {
    await tab(t, l.shellYou);
    await section(t, l.settingsSignOut);
  },
  'storage': (t, l, r) async {
    await storagePage(t, l, r);
    r.transferUpdate(storageTransfer(TransferStatus.moving), live: false);
    await t.pumpAndSettle();
  },
  'storage picked': storagePicked,
  'move sheet': (t, l, r) async {
    await storagePicked(t, l, r);
    await tapLabel(t, l.storageMoveTo);
  },
  'move sheet refused': (t, l, r) async {
    r.noRoom = const NotEnoughRoom('Not enough room in the target', 9 * 1024 * 1024);
    await storagePicked(t, l, r);
    await tapLabel(t, l.storageMoveTo);
    // The sheet's button, under its title of the same words.
    await t.tap(find.bySemanticsLabel(l.storageMoveCount(1)).hitTestable().last);
    await t.pumpAndSettle();
  },
  'move sheet from a bucket': (t, l, r) async {
    r.fileStorage['f3'] = 'b-r2';
    await storagePage(t, l, r);
    await tapOnPage(t, RegExp('^Old R2, '));
    await tapLabel(t, l.storageMoveFiles);
  },
  'bucket files sheet': (t, l, r) async {
    r.fileStorage['f3'] = 'b-r2';
    await storagePage(t, l, r);
    await tapOnPage(t, RegExp('^Old R2, '));
    await tapLabel(t, l.commonDelete);
    await tapLabel(t, l.bucketDelete);
  },
  'transfer ended': (t, l, r) async {
    await storagePage(t, l, r);
    r.failedFiles['t-1'] = [
      (id: 'f9', name: 'scan-2024.pdf', size: 3 * 1024 * 1024, error: 'too large for the target'),
    ];
    r.transferUpdate(storageTransfer(TransferStatus.moving), live: false);
    r.transferUpdate(storageTransfer(TransferStatus.done, moved: 9, failed: 1));
    await t.pumpAndSettle();
  },
  'failed files': (t, l, r) async {
    await storagePage(t, l, r);
    r.failedFiles['t-1'] = [
      (id: 'f9', name: 'scan-2024.pdf', size: 3 * 1024 * 1024, error: 'too large for the target'),
    ];
    r.transferUpdate(storageTransfer(TransferStatus.moving), live: false);
    r.transferUpdate(storageTransfer(TransferStatus.done, moved: 9, failed: 1));
    await t.pumpAndSettle();
    await tapOnPage(t, l.storageTransferShowFailed);
  },
  'space storage': spaceStoragePicked,
};
