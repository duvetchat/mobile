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
};
