import 'package:duvet/data/emoji_catalog.dart';
import 'package:duvet/data/models.dart';
import 'package:duvet/main.dart';
import 'package:duvet/members_sheet.dart';
import 'package:duvet/people.dart' show ProfileActivities, inlineActivityImage, playbackTime;
import 'package:duvet/theme.dart';
import 'package:duvet/widgets/avatar.dart';
import 'package:duvet/widgets/chrome.dart';
import 'package:duvet/widgets/role_name.dart';
import 'package:duvet/widgets/rows.dart';
import 'package:duvet_client/duvet.dart' as duvet;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'support/fake_repository.dart';

const _maya = FakeRepository.maya;
const _leo = FakeRepository.leo;

/// M5 · People & conversations.
void main() {
  late SemanticsHandle semantics;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    EmojiCatalog.debugUse(await EmojiCatalog.load());
  });

  Future<FakeRepository> pumpApp(WidgetTester tester, {void Function(FakeRepository r)? setUp}) async {
    semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repository = FakeRepository();
    await tester.pumpWidget(DuvetApp(repository: repository));
    await tester.pumpAndSettle();
    setUp?.call(repository);
    await tester.pumpAndSettle();
    return repository;
  }

  Future<void> tapLabel(WidgetTester tester, Pattern label) async {
    await tester.tap(find.bySemanticsLabel(label).last);
    await tester.pumpAndSettle();
  }

  // Their avatar beside their message; screen readers have it among the message's actions (mobile#54).
  Future<void> tapAvatar(WidgetTester tester, String name) async {
    await tester.tap(find.byWidgetPredicate((w) => w is UserAvatar && w.name == name).last);
    await tester.pumpAndSettle();
  }

  testWidgets('an avatar opens a profile: bio, roles, Add friend, Mention', (tester) async {
    final repository = await pumpApp(
      tester,
      setUp: (r) => r.roleTags[_leo] = const [RoleTag('Moderator', color: 0xFF2F9E62, id: 'role-mod')],
    );
    await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('Spaces')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Design Guild'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('# general'));
    await tester.pumpAndSettle();

    await tapAvatar(tester, 'Leo');
    expect(find.text('ROLES IN DESIGN GUILD'), findsOneWidget);
    expect(find.text('Moderator'), findsOneWidget);
    expect(find.text('Nothing here yet.'), findsOneWidget);
    await tapLabel(tester, 'Add friend');
    expect(repository.friendCalls, ['send $_leo']);
    expect(find.bySemanticsLabel('Friend request sent'), findsOneWidget);

    await tapLabel(tester, 'Mention leo');
    expect(find.text('@leo '), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a profile shows what they\'re doing: a game with its picture, Spotify\'s song (#22)', (tester) async {
    const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
    final now = DateTime.now().millisecondsSinceEpoch;
    await pumpApp(
      tester,
      setUp: (r) => r.activities.value = {
        _leo: [
          duvet.Activity(
            name: 'Celeste',
            details: 'Chapter 7',
            state: 'B-side',
            timestamps: duvet.ActivityTimestamps(start: now - 65000),
            assets: const duvet.ActivityAssets(largeImage: 'data:image/png;base64,$png'),
          ),
          // A picture by URL isn't loaded: its host would learn who looks.
          const duvet.Activity(
            name: 'Tracker',
            assets: duvet.ActivityAssets(largeImage: 'https://example.com/tracker.png'),
          ),
          duvet.Activity(
            type: duvet.ActivityType.listening,
            name: 'Spotify',
            details: 'Clair de Lune',
            state: 'Debussy',
            timestamps: duvet.ActivityTimestamps(start: now - 60000, end: now + 240000),
            assets: const duvet.ActivityAssets(largeText: 'Suite bergamasque'),
          ),
          // Ended minutes ago: its app stopped updating it.
          duvet.Activity(
            type: duvet.ActivityType.listening,
            name: 'Spotify',
            details: 'Old song',
            timestamps: duvet.ActivityTimestamps(start: now - 600000, end: now - 300000),
          ),
        ],
      },
    );
    await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('Spaces')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Design Guild'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('# general'));
    await tester.pumpAndSettle();
    await tapAvatar(tester, 'Leo');

    expect(find.text('ACTIVITIES'), findsOneWidget);
    expect(find.text('Celeste'), findsOneWidget);
    expect(find.text('Chapter 7'), findsOneWidget);
    expect(find.text('B-side'), findsOneWidget);
    expect(find.textContaining('elapsed'), findsOneWidget);
    expect(find.descendant(of: find.byType(ProfileActivities), matching: find.byType(Image)), findsOneWidget);
    expect(find.text('Tracker'), findsOneWidget);
    expect(find.text('?'), findsOneWidget);

    expect(find.text('Listening to Spotify'), findsOneWidget);
    expect(find.text('Clair de Lune'), findsOneWidget);
    expect(find.text('by Debussy'), findsOneWidget);
    expect(find.text('on Suite bergamasque'), findsOneWidget);
    expect(find.text('5:00'), findsOneWidget);
    expect(find.bySemanticsLabel('Find Clair de Lune on Spotify'), findsOneWidget);
    expect(find.text('Old song'), findsNothing);
    semantics.dispose();
  });

  test('activity pictures draw only from data URIs of the types the gateway keeps; times read as m:ss', () {
    expect(inlineActivityImage('data:image/png;base64,iVBORw0KGgo=')?.type, 'image/png');
    expect(inlineActivityImage('data:image/svg+xml,%3Csvg%2F%3E')?.type, 'image/svg+xml');
    expect(inlineActivityImage('https://example.com/a.png'), isNull);
    expect(inlineActivityImage('data:text/html,<b>hi</b>'), isNull);
    expect(inlineActivityImage(null), isNull);
    expect(playbackTime(const Duration(seconds: 65)), '1:05');
    expect(playbackTime(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
    expect(playbackTime(const Duration(seconds: -5)), '0:00');
  });

  // #general of Design Guild, with [text] from Leo as its newest message.
  Future<FakeRepository> openWith(WidgetTester tester, String text, {void Function(FakeRepository r)? setUp}) async {
    final repository = await pumpApp(
      tester,
      setUp: (r) {
        r.history['r-general'] = [FakeRepository.message('mm', author: _leo, name: 'Leo', text: text)];
        setUp?.call(r);
      },
    );
    await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('Spaces')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Design Guild'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('# general'));
    await tester.pumpAndSettle();
    return repository;
  }

  // A message's one stop for screen readers: its text, with Reply and
  // Message options.
  SemanticsNode messageNode(WidgetTester tester, Pattern text) {
    final options = CustomSemanticsAction.getIdentifier(const CustomSemanticsAction(label: 'Message options'));
    var node = tester.getSemantics(find.bySemanticsLabel(text).last);
    while (!(node.getSemanticsData().customSemanticsActionIds?.contains(options) ?? false)) {
      node = node.parent!;
    }
    return node;
  }

  List<String> actionsOf(SemanticsNode node) => [
    for (final id in node.getSemanticsData().customSemanticsActionIds ?? const <int>[])
      CustomSemanticsAction.getAction(id)!.label ?? '',
  ];

  Future<void> perform(WidgetTester tester, SemanticsNode node, String action) async {
    node.owner!.performAction(
      node.id,
      SemanticsAction.customAction,
      CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: action)),
    );
    await tester.pumpAndSettle();
  }

  // As a screen reader closes it: its grabber's Close.
  Future<void> closeSheet(WidgetTester tester) async {
    final close = tester.getSemantics(find.bySemanticsLabel('Close').last);
    close.owner!.performAction(close.id, SemanticsAction.tap);
    await tester.pumpAndSettle();
  }

  testWidgets('a mention in a message opens who it names: tapped, or from a screen reader', (tester) async {
    await openWith(
      tester,
      'ask <@$_maya> about the tab bar',
      setUp: (r) => r.roleTags[_maya] = const [RoleTag('Designer', color: 0xFF2F9E62)],
    );

    await tester.tapOnText(find.textRange.ofSubstring('@Maya'));
    // The bubble waits to see if it's a double tap (a reply) first.
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(find.text('ROLES IN DESIGN GUILD'), findsOneWidget);
    expect(find.text('Designer'), findsOneWidget);
    await closeSheet(tester);
    expect(find.text('ROLES IN DESIGN GUILD'), findsNothing);

    // One stop: the text with its time, and the message's actions with the
    // mention's.
    final message = messageNode(tester, RegExp('ask @Maya about the tab bar'));
    expect(message.getSemanticsData().label, 'Leo\nask @Maya about the tab bar\n09:00');

    expect(actionsOf(message), containsAll(['Reply', 'Message options', 'Open Maya’s profile']));
    await perform(tester, message, 'Open Maya’s profile');
    expect(find.text('ROLES IN DESIGN GUILD'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a text message\'s Reply and Message options work from its one stop', (tester) async {
    await openWith(tester, 'ask <@$_maya> about the tab bar');
    await perform(tester, messageNode(tester, RegExp('ask @Maya about the tab bar')), 'Reply');
    expect(find.textContaining('Replying to', findRichText: true), findsOneWidget);
    await perform(tester, messageNode(tester, RegExp('ask @Maya about the tab bar')), 'Message options');
    expect(find.bySemanticsLabel('Copy text'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a message with no text bubble keeps Reply and Message options on itself', (tester) async {
    await openWith(tester, '🎉');
    final message = messageNode(tester, RegExp('🎉'));
    expect(actionsOf(message), containsAll(['Reply', 'Message options']));
    await perform(tester, message, 'Message options');
    expect(find.bySemanticsLabel('Copy text'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a mention offers its profile only where it shows: not in code, a link or a hidden spoiler', (
    tester,
  ) async {
    await openWith(tester, '`<@$_maya>` and [<@$_maya>](https://duvet.chat) and ||<@$_leo> did it||');
    final message = messageNode(tester, RegExp('^Leo\\n@Maya and @Maya and spoiler'));
    expect(actionsOf(message), isNot(contains('Open Maya’s profile')));
    // The spoiler hides who: no action names them until it's revealed.
    expect(actionsOf(message), isNot(contains('Open leo’s profile')));
    await perform(tester, message, 'Reveal spoiler');
    final revealed = messageNode(tester, RegExp('^Leo\\n@Maya and @Maya and @leo did it'));
    expect(actionsOf(revealed), contains('Open leo’s profile'));
    semantics.dispose();
  });

  testWidgets('two people shown by one name get an action each, for the right one', (tester) async {
    const other = '0a0a0a0a-0000-4000-8000-0000000000f2';
    const sam1 = '0a0a0a0a-0000-4000-8000-0000000000f3';
    const sam2 = '0a0a0a0a-0000-4000-8000-0000000000f4';
    await openWith(
      tester,
      '<@$_maya> meet <@$other>, and <@$sam1> <@$sam2>',
      setUp: (r) => r.extraRoomMembers.addAll(const [
        Member(userId: other, username: 'maya.r', alias: 'Maya'),
        Member(userId: sam1, username: 'sam', alias: 'Sam'),
        Member(userId: sam2, username: 'sam.k', alias: 'Sam'),
      ]),
    );
    final message = messageNode(tester, RegExp('^Leo\\n@Maya meet @Maya'));
    // Counted by name: each Sam is told from the other Sam, not from the Mayas.
    expect(
      actionsOf(message),
      containsAll([
        'Open Maya’s profile, mention 1',
        'Open Maya’s profile, mention 2',
        'Open Sam’s profile, mention 1',
        'Open Sam’s profile, mention 2',
      ]),
    );
    await perform(tester, message, 'Open Maya’s profile, mention 2');
    expect(find.text('@maya.r'), findsOneWidget);
    await closeSheet(tester);
    await perform(tester, messageNode(tester, RegExp('^Leo\\n@Maya meet @Maya')), 'Open Maya’s profile, mention 1');
    expect(find.text('@maya'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('someone the app hasn\'t met opens by the name their mention shows, with no made-up handle', (
    tester,
  ) async {
    await openWith(tester, 'cc <@0a0a0a0a-0000-4000-8000-0000000000ff>');
    await tester.tapOnText(find.textRange.ofSubstring('@0a0a0a0a'));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(find.text('Someone'), findsOneWidget);
    // No handle line: no "@…" of the profile's own.
    expect(find.byWidgetPredicate((w) => w is Text && (w.data ?? '').startsWith('@')), findsNothing);
    semantics.dispose();
  });

  testWidgets('someone named but not met here opens by their name, with no made-up handle', (tester) async {
    // A DM with Maya, who mentions Leo: Leo isn't in it, nor among the people
    // the app holds, but the app knows his name.
    await pumpApp(
      tester,
      setUp: (r) {
        r.people = [
          for (final p in FakeRepository.everyone)
            if (p.userId != _leo) p,
        ];
        r.history['c-maya'] = [FakeRepository.message('ml', author: _maya, name: 'Maya', text: 'ask <@$_leo> too')];
      },
    );
    await tester.tap(find.text('Maya').first);
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('@leo'));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(find.text('leo'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is Text && (w.data ?? '').startsWith('@')), findsNothing);
    semantics.dispose();
  });

  testWidgets('a profile from the friends list shows the bio and banner a DM\'s members carry', (tester) async {
    const banner = 'https://api.duvet.chat/attachments/0b0b0b0b-0000-4000-8000-000000000001';
    await pumpApp(
      tester,
      setUp: (r) {
        r.people = [
          for (final m in FakeRepository.everyone)
            m.userId == _maya
                ? const Member(userId: _maya, username: 'maya', alias: 'Maya', bio: 'Night runner', bannerUrl: banner)
                : m,
        ];
        r.friendsOnServer = const Friends(
          friends: [Member(userId: _maya, username: 'maya', alias: 'Maya')],
        );
      },
    );
    await tester.tap(find.bySemanticsLabel('Friends').hitTestable().first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Maya').last);
    await tester.pumpAndSettle();

    expect(find.text('Night runner'), findsOneWidget);
    expect(find.text('Nothing here yet.'), findsNothing);
    expect(
      find.byWidgetPredicate((w) => w is Image && w.image is NetworkImage && (w.image as NetworkImage).url == banner),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('a profile counts the Spaces the person is in as Mutual Spaces', (tester) async {
    await pumpApp(
      tester,
      setUp: (r) {
        r.spaces.value = [...r.spaces.value, const Space(id: 's-runners', name: 'Night Runners')];
        r.spaceMembers['s-guild'] = {FakeRepository.me.id, _leo};
        r.spaceMembers['s-runners'] = {FakeRepository.me.id};
      },
    );
    await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('Spaces')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Design Guild'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('# general'));
    await tester.pumpAndSettle();

    await tapAvatar(tester, 'Leo');
    expect(find.text('MUTUAL SPACES'), findsOneWidget);
    expect(
      find.descendant(
        of: find.ancestor(of: find.text('MUTUAL SPACES'), matching: find.byType(Column)).first,
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('the profile of someone who asked the user offers Accept request, which takes theirs', (tester) async {
    final repository = await pumpApp(
      tester,
      setUp: (r) => r.friendsOnServer = Friends(
        incoming: [
          FriendRequestItem(
            id: 'req-leo',
            person: const Member(userId: _leo, username: 'leo'),
            at: DateTime(2026, 10, 22),
          ),
        ],
      ),
    );
    await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('Spaces')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Design Guild'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('# general'));
    await tester.pumpAndSettle();

    await tapAvatar(tester, 'Leo');
    expect(find.bySemanticsLabel('Add friend'), findsNothing);
    await tapLabel(tester, 'Accept request');
    expect(repository.friendCalls, ['accept req-leo']);
    semantics.dispose();
  });

  testWidgets('in a Space, a bot\'s status there comes first: its members sheet and its profile', (tester) async {
    await pumpApp(
      tester,
      setUp: (r) => r.presence.value = {
        _maya: Presence.online,
        // Offline overall, online in this Space: the shard holding it is connected.
        _leo: Presence.offline,
        '$_leo:s-guild': Presence.online,
      },
    );
    await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('Spaces')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Design Guild'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('# general'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Members'));
    await tester.pumpAndSettle();
    expect(find.text('ONLINE — 2'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel(RegExp('^leo, Online')));
    await tester.pumpAndSettle();
    expect(find.text('Online'), findsWidgets);
    expect(find.text('Offline'), findsNothing);
    semantics.dispose();
  });

  // #84: someone connected only from the mobile app shows a phone rather than the dot.
  testWidgets('a phone for someone only on mobile: in their status\'s color while connected, the ring offline', (
    tester,
  ) async {
    const sam = Member(userId: 'u-sam', username: 'sam');
    Future<void> show(Presence? presence, {bool mobileOnly = true}) => tester.pumpWidget(
      MaterialApp(
        theme: Duvet.material(Brightness.light),
        home: FTheme(
          data: Duvet.theme(Brightness.light),
          child: Center(
            child: PresenceAvatar(member: sam, presence: presence, mobileOnly: mobileOnly, size: 48),
          ),
        ),
      ),
    );
    final live = Duvet.tokens(Brightness.light).live;
    final busy = Duvet.theme(Brightness.light).colors.destructive;
    final phone = find.byType(PresencePhone);
    // What it's filled with, and the bars drawn on it.
    Iterable<Color?> fills() => tester
        .widgetList<DecoratedBox>(find.descendant(of: phone, matching: find.byType(DecoratedBox)))
        .map((b) => (b.decoration as BoxDecoration).color);
    Iterable<Color> bars() => tester
        .widgetList<ColoredBox>(find.descendant(of: phone, matching: find.byType(ColoredBox)))
        .map((b) => b.color);

    await show(Presence.online);
    expect(phone, findsOneWidget);
    final size = tester.getSize(phone);
    expect(size.width, 48 * 0.32, reason: 'as wide as the dot');
    expect(size.height, size.width * 1.5, reason: 'and standing, as a phone does');
    expect(fills(), contains(live));
    expect(bars(), isEmpty);

    // Do not disturb: red, and the dot's bar across its screen, so shape still tells it apart.
    await show(Presence.doNotDisturb);
    expect(fills(), contains(busy));
    expect(fills(), isNot(contains(live)));
    expect(bars(), [busy]);

    // Offline, the ring, as anyone's; on a computer too, the dot; not reported, nothing.
    for (final (presence, mobileOnly) in [(Presence.offline, true), (Presence.online, false), (null, true)]) {
      await show(presence, mobileOnly: mobileOnly);
      expect(phone, findsNothing, reason: '$presence, mobile only: $mobileOnly');
    }
  });

  testWidgets('someone only on mobile shows a phone in the friends list, their profile and the members sheet', (
    tester,
  ) async {
    await pumpApp(
      tester,
      setUp: (r) {
        r.friendsOnServer = const Friends(
          friends: [Member(userId: _maya, username: 'maya', alias: 'Maya')],
        );
        // The user is online too, but not only on mobile.
        r.presence.value = {_maya: Presence.online, FakeRepository.me.id: Presence.online};
        r.mobileOnly.value = {_maya};
      },
    );
    Finder phoneOf(String userId) => find.descendant(
      of: find.byWidgetPredicate((w) => w is PresenceAvatar && w.member.userId == userId),
      matching: find.byType(PresencePhone),
    );
    // The profile's, beside the status's name.
    final inProfile = find.byWidgetPredicate((w) => w is PresencePhone && w.width == 10);

    await tester.tap(find.bySemanticsLabel('Friends').hitTestable().first);
    await tester.pumpAndSettle();
    expect(phoneOf(_maya), findsOneWidget);
    await tester.tap(find.text('Maya').last);
    await tester.pumpAndSettle();
    expect(inProfile, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('Spaces')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Design Guild'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('# general'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Members'));
    await tester.pumpAndSettle();
    expect(phoneOf(_maya), findsOneWidget);
    expect(phoneOf(FakeRepository.me.id), findsNothing);
    semantics.dispose();
  });

  // #154: a role's gradient runs across the name, in the member list and in a mention.
  const gradient = RoleTag('Designer', color: 0xFF2F9E62, colorVia: 0xFFE5484D, colorTo: 0xFF3E63DD);

  testWidgets('a mention takes its member\'s role colors: a gradient across it, a solid color, or violet', (
    tester,
  ) async {
    await openWith(
      tester,
      'ask <@$_maya>, <@$_leo> and <@${FakeRepository.me.id}>',
      setUp: (r) {
        r.roleTags[_maya] = const [gradient];
        r.roleTags[_leo] = const [RoleTag('Crew', color: 0xFFE5484D)];
      },
    );
    final maya = find.widgetWithText(RoleName, '@Maya');
    expect(tester.widget<RoleName>(maya).colors, gradient.colors);
    expect(find.descendant(of: maya, matching: find.byType(ShaderMask)), findsOneWidget);

    // The others stay names in the line: Leo in his role's color, the user,
    // with no colored role, in violet; both made readable on the light the
    // mention throws on its bubble, at its strongest.
    final spans = <String, Color?>{};
    for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
      text.text.visitChildren((span) {
        if (span case TextSpan(:final text?, :final style) when text.startsWith('@')) spans[text] = style?.color;
        return true;
      });
    }
    final context = tester.element(maya);
    final light = context.duvet.prism.behindName;
    expect(spans['@leo'], readableOn(const Color(0xFFE5484D), light));
    expect(spans['@Gaby'], readableOn(context.duvet.violetText, light));
    expect(contrastOf(spans['@Gaby']!, light), greaterThanOrEqualTo(4.5));

    // Still a mention: tapped, it opens Maya.
    await tester.tap(maya);
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(find.text('Designer'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the member list runs a gradient role across the name', (tester) async {
    await openWith(tester, 'hi', setUp: (r) => r.roleTags[_maya] = const [gradient]);
    await tester.tap(find.bySemanticsLabel('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Members'));
    await tester.pumpAndSettle();
    final maya = find.widgetWithText(RoleName, 'Maya');
    expect(tester.widget<RoleName>(maya).colors, gradient.colors);
    expect(find.descendant(of: maya, matching: find.byType(ShaderMask)), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a profile opened in a Space shows the name in the member\'s top role color', (tester) async {
    await openWith(
      tester,
      'hi',
      setUp: (r) => r.roleTags[_leo] = const [RoleTag('Plain'), RoleTag('Crew', color: 0xFFE5484D)],
    );
    await tapAvatar(tester, 'Leo');
    final name = find.byWidgetPredicate((w) => w is RoleName && w.name == 'leo' && w.style == DuvetType.title);
    expect(tester.widget<RoleName>(name).colors, const RoleTag('Crew', color: 0xFFE5484D).colors);
    final text = tester.widget<Text>(find.descendant(of: name, matching: find.byType(Text)));
    expect(text.style?.color, readableOn(const Color(0xFFE5484D), FTheme.of(tester.element(name)).colors.background));
    semantics.dispose();
  });

  testWidgets('friends: requests in and out, accept, decline, cancel, add by username or user ID', (tester) async {
    final repository = await pumpApp(
      tester,
      setUp: (r) => r.friendsOnServer = Friends(
        friends: const [Member(userId: _maya, username: 'maya', alias: 'Maya')],
        incoming: [
          FriendRequestItem(
            id: 'req-in',
            person: const Member(userId: 'u-sam', username: 'sam', alias: 'Sam'),
            at: DateTime(2026, 10, 22),
          ),
        ],
        outgoing: [
          FriendRequestItem(
            id: 'req-out',
            person: const Member(userId: 'u-theo', username: 'theo', alias: 'Theo'),
            at: DateTime(2026, 10, 21),
          ),
        ],
      ),
    );
    await tester.tap(find.bySemanticsLabel('Friends').hitTestable().first);
    await tester.pumpAndSettle();
    expect(find.text('WANTS TO BE FRIENDS'), findsOneWidget);
    expect(find.text('ONLINE — 1'), findsOneWidget);
    expect(find.text('Pending 1'), findsOneWidget);

    await tapLabel(tester, 'Accept');
    await tapLabel(tester, 'Decline Sam');
    await tapLabel(tester, 'Cancel request');
    expect(repository.friendCalls, ['accept req-in', 'reject req-in', 'reject req-out']);

    await tester.enterText(find.byType(EditableText), '@leo');
    await tapLabel(tester, 'Add');
    expect(repository.friendCalls.last, 'send $_leo');
    await tester.enterText(find.byType(EditableText), 'nobody');
    await tapLabel(tester, 'Add');
    expect(find.text('No one called @nobody shares a Space or a chat with you'), findsOneWidget);

    // Anyone, by the user ID they share, as on the desktop; the server says why it won't.
    const stranger = '0a0a0a0a-0000-4000-8000-0000000000ff';
    repository.friendRequestRefused = 'User not found';
    await tester.enterText(find.byType(EditableText), stranger);
    await tapLabel(tester, 'Add');
    expect(find.text('User not found'), findsOneWidget);
    repository.friendRequestRefused = null;
    await tapLabel(tester, 'Add');
    expect(repository.friendCalls.last, 'send $stranger');
    expect(find.text('Friend request sent'), findsOneWidget);

    await tapLabel(tester, 'Sent 1');
    expect(find.text('WANTS TO BE FRIENDS'), findsNothing);
    expect(find.text('YOU ASKED'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    semantics.dispose();
  });

  testWidgets('Friends copies the user\'s own ID, to share', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await pumpApp(tester);
    await tester.tap(find.bySemanticsLabel('Friends').hitTestable().first);
    await tester.pumpAndSettle();
    await tapLabel(tester, 'Copy your ID');
    expect(copied, FakeRepository.me.id);
    expect(find.text('ID copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    semantics.dispose();
  });

  testWidgets('the Friends button counts the requests to the user, as the desktop\'s does', (tester) async {
    final repository = await pumpApp(tester);
    Finder count(String text) => find.descendant(of: find.byType(IconAction), matching: find.text(text));
    FriendRequestItem asks(int i) => FriendRequestItem(
      id: 'req-$i',
      person: Member(userId: 'u-$i', username: 'person$i'),
      at: DateTime(2026, 10, 22),
    );
    expect(find.bySemanticsLabel('Friends'), findsOneWidget);
    expect(count('0'), findsNothing);

    repository.friends.value = Friends(incoming: [asks(1)]);
    await tester.pump();
    expect(find.bySemanticsLabel('Friends, 1 friend request'), findsOneWidget);
    expect(count('1'), findsOneWidget);

    repository.friends.value = Friends(incoming: [for (var i = 0; i < 10; i++) asks(i)]);
    await tester.pump();
    expect(find.bySemanticsLabel('Friends, 10 friend requests'), findsOneWidget);
    expect(count('9+'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('new conversation: one person opens a DM, several a group', (tester) async {
    final repository = await pumpApp(
      tester,
      setUp: (r) => r.friendsOnServer = const Friends(
        friends: [
          Member(userId: _maya, username: 'maya', alias: 'Maya'),
          Member(userId: _leo, username: 'leo'),
        ],
      ),
    );
    await tapLabel(tester, 'New conversation');
    expect(find.bySemanticsLabel('Start conversation'), findsOneWidget);
    await tapLabel(tester, 'Maya, @maya');
    await tapLabel(tester, 'leo, @leo');
    expect(find.text('Start group with 2 people'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, 'Crit crew');
    await tapLabel(tester, 'Start group with 2 people');
    expect(repository.conversationCalls.single, 'group Crit crew $_maya,$_leo');
    expect(find.text('New group'), findsWidgets);
    semantics.dispose();
  });

  // A group of the user's friends Maya and Leo; its members Gaby and Maya.
  Future<FakeRepository> openGroupInfo(
    WidgetTester tester, {
    required String owner,
    List<Member> more = const [],
  }) async {
    final repository = await pumpApp(
      tester,
      setUp: (r) {
        r.extraConversationMembers.addAll(more);
        r.conversations.value = [
          ConversationSummary(
            id: 'c-team',
            title: 'Design crew',
            name: 'Design crew',
            isGroup: true,
            memberCount: 2,
            ownerId: owner,
          ),
          ...r.conversations.value.where((c) => c.id != 'c-team'),
        ];
        r.friendsOnServer = const Friends(
          friends: [
            Member(userId: _maya, username: 'maya', alias: 'Maya'),
            Member(userId: _leo, username: 'leo'),
          ],
        );
      },
    );
    await tester.tap(find.text('Design crew'));
    await tester.pumpAndSettle();
    await tapLabel(tester, 'More');
    await tapLabel(tester, 'Group info');
    expect(find.text('Group info'), findsOneWidget);
    return repository;
  }

  testWidgets('group info: rename, add, remove, leave', (tester) async {
    final repository = await openGroupInfo(tester, owner: FakeRepository.me.id);

    await tapLabel(tester, 'Rename group, Design crew');
    await tester.enterText(find.byType(EditableText).last, 'Crit crew');
    await tapLabel(tester, 'Save');
    await tapLabel(tester, 'Remove Maya');
    await tapLabel(tester, 'Add people');
    // The friends not in it.
    expect(find.widgetWithText(ListRow, 'leo'), findsOneWidget);
    expect(find.widgetWithText(ListRow, 'Maya'), findsNothing);
    await tapLabel(tester, RegExp('^leo'));
    await tapLabel(tester, 'Leave group');
    await tapLabel(tester, 'Leave group');
    expect(repository.conversationCalls, [
      'rename c-team Crit crew',
      'remove c-team $_maya',
      'add c-team $_leo',
      'leave c-team',
    ]);
    semantics.dispose();
  });

  // A full group's Add people says so as it opens, and its friends take no tap: nothing goes to the API (the desktop's
  // way, the comparison's C2).
  testWidgets("a full group's Add people says so, and its friends take no tap", (tester) async {
    final here = FakeRepository.everyone.where((m) => m.userId != _leo).length;
    final repository = await openGroupInfo(
      tester,
      owner: FakeRepository.me.id,
      more: [for (var i = here; i < 20; i++) Member(userId: 'u-crew-$i', username: 'crew$i')],
    );
    await tapLabel(tester, 'Add people');
    expect(find.text('A group can have 20 members at most.'), findsOneWidget);
    await tester.tap(find.widgetWithText(ListRow, 'leo'));
    await tester.pumpAndSettle();
    expect(find.text('Add people'), findsWidgets);
    expect(repository.conversationCalls, isEmpty);
    semantics.dispose();
  });

  testWidgets('group info loads the friends Add people offers, as the new conversation does', (tester) async {
    await pumpApp(
      tester,
      setUp: (r) {
        r.conversations.value = [
          ConversationSummary(
            id: 'c-team',
            title: 'Design crew',
            name: 'Design crew',
            isGroup: true,
            memberCount: 2,
            ownerId: FakeRepository.me.id,
          ),
          ...r.conversations.value.where((c) => c.id != 'c-team'),
        ];
        r.friendsOnServer = const Friends(
          friends: [Member(userId: _leo, username: 'leo')],
        );
      },
    );
    await tester.tap(find.text('Design crew'));
    await tester.pumpAndSettle();
    await tapLabel(tester, 'More');
    await tapLabel(tester, 'Group info');
    await tapLabel(tester, 'Add people');
    expect(find.widgetWithText(ListRow, 'leo'), findsOneWidget);
    expect(find.text('No friends available to add'), findsNothing);
    semantics.dispose();
  });

  testWidgets('Add people shows the friends that come while it\'s open', (tester) async {
    final repository = await openGroupInfo(tester, owner: FakeRepository.me.id);
    // As if the page's load hadn't answered yet.
    repository.friends.value = Friends.none;
    await tester.pumpAndSettle();
    await tapLabel(tester, 'Add people');
    expect(find.text('No friends available to add'), findsOneWidget);

    // The page's load answers, or a FRIEND_* event loads them again.
    repository.friends.value = const Friends(
      friends: [Member(userId: _leo, username: 'leo')],
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListRow, 'leo'), findsOneWidget);
    expect(find.text('No friends available to add'), findsNothing);
    semantics.dispose();
  });

  testWidgets('group info: only its owner renames it and adds or removes people', (tester) async {
    final repository = await openGroupInfo(tester, owner: _maya);
    expect(find.bySemanticsLabel(RegExp('^Rename group')), findsNothing);
    expect(find.bySemanticsLabel('Add people'), findsNothing);
    expect(find.bySemanticsLabel('Remove Maya'), findsNothing);
    expect(find.text('Design crew'), findsWidgets);
    await tapLabel(tester, 'Leave group');
    await tapLabel(tester, 'Leave group');
    expect(repository.conversationCalls, ['leave c-team']);
    semantics.dispose();
  });

  testWidgets('a group change the server refuses says why', (tester) async {
    final repository = await openGroupInfo(tester, owner: FakeRepository.me.id);
    repository.conversationRefused = 'You must be friends with leo';
    await tapLabel(tester, 'Add people');
    await tapLabel(tester, RegExp('^leo'));
    expect(find.text('You must be friends with leo'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    semantics.dispose();
  });

  testWidgets('new conversation offers friends alone, as the API opens DMs and groups only between friends', (
    tester,
  ) async {
    final repository = await pumpApp(tester);
    await tapLabel(tester, 'New conversation');
    expect(find.text('No friends added yet'), findsOneWidget);

    // Leo shares a Space with the user, but isn\'t a friend.
    repository.friends.value = const Friends(
      friends: [Member(userId: _maya, username: 'maya', alias: 'Maya')],
    );
    await tester.pumpAndSettle();
    expect(find.text('FRIENDS'), findsOneWidget);
    expect(find.bySemanticsLabel('Maya, @maya'), findsOneWidget);
    expect(find.bySemanticsLabel('leo, @leo'), findsNothing);
    semantics.dispose();
  });

  // mobile#188: Duvet staff set anyone's flags and badges from their profile, as on the desktop.
  group('flags and badges', () {
    final staff = Profile(id: FakeRepository.me.id, username: 'gaby', alias: 'Gaby', flags: staffFlag);

    Future<void> openLeo(WidgetTester tester) async {
      await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('Spaces')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Design Guild'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('# general'));
      await tester.pumpAndSettle();
      await tapAvatar(tester, 'Leo');
    }

    Future<void> openEditor(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Edit flags and badges'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit flags and badges'));
      await tester.pumpAndSettle();
    }

    bool on(WidgetTester tester, String label) =>
        tester.widget<DuvetSwitch>(find.byWidgetPredicate((w) => w is DuvetSwitch && w.label == label)).value;
    VoidCallback? save(WidgetTester tester) =>
        tester.widget<DuvetButton>(find.widgetWithText(DuvetButton, 'Save')).onPressed;

    testWidgets('nobody but Duvet staff is offered them', (tester) async {
      await pumpApp(tester);
      await openLeo(tester);
      expect(find.text('Ban from Space'), findsOneWidget, reason: 'the profile is drawn to its end');
      expect(find.text('Edit flags and badges'), findsNothing);
      semantics.dispose();
    });

    testWidgets('staff turn them on and off from what the API has, and save them together', (tester) async {
      final repository = await pumpApp(
        tester,
        setUp: (r) => r
          ..profile.value = staff
          ..userFlagsOf[_leo] = (flags: 0, badges: 1),
      );
      await openLeo(tester);
      await openEditor(tester);
      expect(find.text('leo · @leo'), findsOneWidget);
      expect((on(tester, 'Staff'), on(tester, 'Silly')), (false, true));
      expect(save(tester), isNull, reason: 'nothing changed yet');

      await tapLabel(tester, 'Staff');
      await tapLabel(tester, 'Silly');
      await tapLabel(tester, 'Save');
      expect(repository.flagsSaved, [(_leo, staffFlag, 0)]);
      expect(find.text('Saved leo’s flags and badges'), findsOneWidget);
      expect(find.byType(DuvetSwitch), findsNothing, reason: 'the editor closes');
      await tester.pump(const Duration(seconds: 4));
      semantics.dispose();
    });

    testWidgets('what the API doesn\'t give is asked again; a refused save says why and keeps the switches', (
      tester,
    ) async {
      final repository = await pumpApp(
        tester,
        setUp: (r) => r
          ..profile.value = staff
          ..refusals['userFlags'] = 'Duvet didn’t answer'
          ..refusals['setUserFlags'] = 'You aren’t Duvet staff',
      );
      await openLeo(tester);
      await openEditor(tester);
      expect(find.text('Couldn’t load their flags and badges'), findsOneWidget);
      expect(save(tester), isNull);

      repository.refusals.remove('userFlags');
      await tapLabel(tester, 'Try again');
      expect((on(tester, 'Staff'), on(tester, 'Silly')), (false, false));
      await tapLabel(tester, 'Silly');
      await tapLabel(tester, 'Save');
      expect(find.text('You aren’t Duvet staff'), findsOneWidget);
      expect(repository.flagsSaved, isEmpty);
      expect(on(tester, 'Silly'), isTrue, reason: 'the editor stays, as it was');
      expect(save(tester), isNotNull);
      await tester.pump(const Duration(seconds: 4));
      semantics.dispose();
    });
  });

  // mobile#435: what someone set beside their name.
  group('custom status', () {
    const sketching = CustomStatus(text: 'Out sketching', emoji: '🎨');

    testWidgets('shows beside the name: the Chats tab, the members sheet, the profile, the You tab', (tester) async {
      await pumpApp(
        tester,
        setUp: (r) {
          r.customStatuses[_maya] = sketching;
          r.conversations.value = [
            for (final c in r.conversations.value)
              c.id == 'c-maya'
                  ? const ConversationSummary(
                      id: 'c-maya',
                      title: 'Maya',
                      isGroup: false,
                      otherUserId: _maya,
                      customStatus: sketching,
                    )
                  : c,
          ];
          r.profile.value = Profile(
            id: FakeRepository.me.id,
            username: 'gaby',
            alias: 'Gaby',
            customStatus: const CustomStatus(text: 'Shipping'),
          );
        },
      );
      expect(find.bySemanticsLabel(RegExp(r'^Maya, 🎨 Out sketching')), findsOneWidget, reason: 'the Chats tab');
      await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('You')));
      await tester.pumpAndSettle();
      expect(find.text('Shipping'), findsOneWidget, reason: 'the You tab');

      await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('Spaces')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Design Guild'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('# general'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('More').hitTestable().last);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Members').hitTestable().last);
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Maya, 🎨 Out sketching, Online · @maya · owner'),
        findsOneWidget,
        reason: 'its row',
      );
      expect(find.bySemanticsLabel('leo, @leo'), findsOneWidget, reason: 'none for Leo');

      expect(find.text('🎨 Out sketching'), findsOneWidget, reason: 'the row\'s');
      await tester.tap(find.text('Maya').last);
      await tester.pumpAndSettle();
      expect(find.text('🎨 Out sketching'), findsNWidgets(2), reason: 'the profile\'s too, over the row');
      semantics.dispose();
    });

    testWidgets('is set from the You tab with an emoji and a line, and cleared; a refusal says why', (tester) async {
      final repository = await pumpApp(tester);
      await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('You')));
      await tester.pumpAndSettle();
      VoidCallback? button(String label) =>
          tester.widget<DuvetButton>(find.widgetWithText(DuvetButton, label)).onPressed;

      await tapLabel(tester, 'Set a custom status');
      expect((button('Save'), button('Clear')), (null, null), reason: 'nothing set yet');
      await tester.enterText(find.byType(TextField).last, 'Deep in Figma');
      await tester.pump();
      // A custom emoji of the user's Spaces, kept by its ID.
      await tapLabel(tester, 'Choose an emoji');
      await tapLabel(tester, 'party');
      expect(find.bySemanticsLabel('Change the emoji'), findsOneWidget);
      await tapLabel(tester, 'Save');
      expect(repository.account.last, 'custom status ${FakeRepository.party.id} Deep in Figma');
      expect(repository.profile.value!.customStatus?.text, 'Deep in Figma');
      expect(find.text('Set a custom status'), findsOneWidget, reason: 'the sheet closed, the row stays');

      // Cleared.
      await tapLabel(tester, 'Set a custom status');
      await tapLabel(tester, 'Clear');
      expect(repository.account.last, 'custom status');
      expect(repository.profile.value!.customStatus, isNull);

      // Refused: the API's words, and the sheet stays.
      repository.refusals['setCustomStatus'] = 'Status text must be one line, without control characters';
      await tapLabel(tester, 'Set a custom status');
      await tester.enterText(find.byType(TextField).last, 'Again');
      await tester.pump();
      await tapLabel(tester, 'Save');
      expect(find.text('Status text must be one line, without control characters'), findsOneWidget);
      expect(find.text('Again'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      semantics.dispose();
    });
  });
}
