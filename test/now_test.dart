// Now and pinned chats: the helpers ported from the desktop's now.ts, a pin on
// Chats, and a room's Space viewed from its menu there.
import 'package:duvet/main.dart';
import 'package:duvet/data/models.dart';
import 'package:duvet/tabs.dart';
import 'package:duvet/widgets/chrome.dart';
import 'package:duvet/widgets/now.dart';
import 'package:duvet_client/duvet.dart' as duvet;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';

import 'support/fake_repository.dart';

void main() {
  group('helpers', () {
    test('busiestRooms: empty rooms go, the busiest first, ties keep their order, capped', () {
      final counts = {'a': 1, 'b': 3, 'c': 0, 'd': 3, 'e': 2};
      expect(busiestRooms(counts.keys, (r) => counts[r]!), ['b', 'd', 'e']);
      expect(busiestRooms(counts.keys, (r) => counts[r]!, max: 10), ['b', 'd', 'e', 'a']);
    });

    test('liveIn: a screen beats a camera', () {
      const quiet = duvet.VoiceParticipant(userId: 'u', roomId: 'r');
      const cam = duvet.VoiceParticipant(userId: 'v', roomId: 'r', camera: true);
      const screen = duvet.VoiceParticipant(userId: 'w', roomId: 'r', screenSharing: true);
      expect(liveIn([quiet]), isNull);
      expect(liveIn([quiet, cam]), NowLive.camera);
      expect(liveIn([cam, screen]), NowLive.screen);
    });

    test('capFaces and fitFaces leave a place for the "+N"', () {
      // A record holding a List compares it by identity, so check the fields.
      void faces(({List<int> faces, int more}) got, List<int> faces, int more) {
        expect(got.faces, faces);
        expect(got.more, more);
      }

      faces(capFaces([1, 2, 3, 4, 5], 4), [1, 2, 3, 4], 1);
      faces(fitFaces([1, 2, 3], 3), [1, 2, 3], 0);
      faces(fitFaces([1, 2, 3, 4], 3), [1, 2], 2);
    });

    test('joinableCalls drops what is skipped; pinKey tells rooms from conversations', () {
      expect(joinableCalls({'a', 'b'}, (id) => id == 'a'), ['b']);
      expect(pinKey(const RoomTarget(spaceId: 's', roomId: 'r')), 'room:r');
      expect(pinKey(const ConversationTarget('c')), 'conv:c');
    });
  });

  testWidgets('long-press pins a chat to the top, and it stays after a refresh', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repository = FakeRepository();
    await tester.pumpWidget(DuvetApp(repository: repository));
    await tester.pumpAndSettle();
    double top(String t) => tester.getTopLeft(find.text(t).first).dy;
    expect(top('Design crew'), greaterThan(top('Maya')));

    await tester.longPress(find.text('Design crew'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pin to top'));
    await tester.pumpAndSettle();
    expect(repository.pinnedChats.value, {'conv:c-team'});
    expect(top('Design crew'), lessThan(top('Maya')));

    // The list rebuilds with new data: the pin holds.
    repository.conversations.value = [...repository.conversations.value];
    await tester.pumpAndSettle();
    expect(top('Design crew'), lessThan(top('Maya')));

    await tester.longPress(find.text('Design crew'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unpin'));
    await tester.pumpAndSettle();
    expect(repository.pinnedChats.value, isEmpty);
  });

  group('long-press on a room in Chats views its Space, on the Spaces tab', () {
    Future<void> pumpApp(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final repository = FakeRepository();
      await tester.pumpWidget(DuvetApp(repository: repository));
      await tester.pumpAndSettle();
      repository.recentChats.opened(const RoomTarget(spaceId: 's-guild', roomId: 'r-general'), '# general');
      await tester.pumpAndSettle();
    }

    Future<void> viewSpace(WidgetTester tester) async {
      // A conversation has no Space to view.
      await tester.longPress(find.text('Design crew'));
      await tester.pumpAndSettle();
      expect(find.text('Pin to top'), findsOneWidget);
      expect(find.text('View space'), findsNothing);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();

      await tester.longPress(find.textContaining('# general'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View space'));
      await tester.pumpAndSettle();
      expect(find.byType(SpaceDirectory), findsOneWidget);
      expect((tester.widget(find.byType(SpaceDirectory)) as SpaceDirectory).spaceId, 's-guild');
      // In place of Chats, on its tab: not a page over the app.
      expect(find.byType(ChatsTab), findsNothing);
    }

    testWidgets('on a phone', (tester) async {
      await pumpApp(tester, const Size(390, 844));
      await viewSpace(tester);
      expect(tester.widget<DuvetTabBar>(find.byType(DuvetTabBar)).index, 1, reason: 'Spaces is the tab');
      // Back leaves the directory for the Launchpad, Spaces still the tab.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SpaceDirectory), findsNothing);
      expect(find.byType(SpacesTab), findsOneWidget);
      expect(tester.widget<DuvetTabBar>(find.byType(DuvetTabBar)).index, 1);
    });

    testWidgets('on a wide window, the rail marks the Space', (tester) async {
      await pumpApp(tester, const Size(1194, 834));
      await viewSpace(tester);
      final rail = tester.widget<RailButton>(
        find.byWidgetPredicate((w) => w is RailButton && w.label == 'Design Guild'),
      );
      expect(rail.selected, isTrue);
    });
  });
}
