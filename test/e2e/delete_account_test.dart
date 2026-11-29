import 'dart:convert';

import 'package:duvet/data/models.dart';
import 'package:duvet/e2e/engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/app_repository.dart';
import '../support/core_lib.dart';
import '../support/engines.dart';
import '../support/fake_api.dart';

// Deleting the account through the app's own repository (duvetchat/mobile#291), over a real engine and core. The fake
// has no DELETE /api/users/@me: each test answers it as the API does, in turn. The log has the deletions and the core's
// commands in the order they came.
const _slow = Timeout(Duration(minutes: 3));

http.Response _json(int status, Object body) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

/// The 409 asking for the statements of [conversations].
http.Response _needs(List<String> conversations) => _json(409, {
  'error': "sign a leave statement for each of these groups with this session's device",
  'conversations': conversations,
});

typedef _Deleting = ({String ana, String group, TestApp app, List<String> log, List<Map<String, Object?>> bodies});

/// Ana's app, ready, in a group of Bo's whose group both hold; [answer] answers the nth deletion (from 1).
Future<_Deleting> _anaInAGroup(http.Response Function(String group, int n) answer) async {
  final fake = FakeApi();
  final (ana, bo) = (fake.addUser(), fake.addUser());
  final group = fake.addConversation(group: true, members: [bo, ana], owner: bo);
  final log = <String>[];
  final bodies = <Map<String, Object?>>[];
  final app = await appOn(
    fake,
    ana,
    host: (core) => WatchedHost(core, log),
    answer: (request) async {
      if (request.method != 'DELETE' || request.url.path != '/api/users/@me') return null;
      bodies.add((jsonDecode(request.body) as Map).cast<String, Object?>());
      log.add('DELETE');
      return answer(group, bodies.length);
    },
  );
  await app.ready();
  final b = await firstDevice(fake, bo);
  await b.engine.openConversation(group);
  await until(() async {
    try {
      await app.core.handle<Map<String, Object?>>({'cmd': 'group', 'conversation_id': group});
      return true;
    } catch (_) {
      return false;
    }
  }, what: "the group on Ana's app");
  addTearDown(b.engine.stop);
  return (ana: ana, group: group, app: app, log: log, bodies: bodies);
}

/// The leave statements a deletion carried, by conversation.
Map<String, Object?> _statements(Map<String, Object?> body) => {
  for (final s in (body['statements']! as List).cast<Map<String, Object?>>())
    s['conversation_id']! as String: s['statement'],
};

/// The deletions and the core's leaves, in the order they came.
List<String> _deletionsAndLeaves(List<String> log) => [
  for (final entry in log)
    if (entry == 'DELETE' || entry == 'leave') entry,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (coreLibrary != null) await loadCore();
  });

  test(
    "a_deletion_signs_the_statements_its_refusal_asks_for,_then_this_device's_data_goes_and_it_signs_out",
    () async {
      final (:ana, :group, :app, :log, :bodies) = await _anaInAGroup(
        (group, n) => n == 1 ? _needs([group]) : http.Response('', 204),
      );
      var signedOut = 0;
      app.repository.signedOut.listen((_) => signedOut++);

      await app.repository.deleteAccount('secret');
      // None signed before the API asked: the first went without, the second with the group's.
      expect(_deletionsAndLeaves(log), ['DELETE', 'leave', 'DELETE']);
      expect([for (final body in bodies) body['password']], ['secret', 'secret']);
      expect(_statements(bodies.first), isEmpty);
      expect(_statements(bodies.last).keys, [group]);
      expect(_statements(bodies.last)[group], isA<String>().having((s) => s.isNotEmpty, 'signed', isTrue));
      // Gone: the database with its key, then the session.
      expect(app.keys.keyOf(ana), isNull);
      expect(app.repository.profile.value, isNull);
      expect(signedOut, 1);
      expect(app.repository.encryption.value, EngineState.starting);
    },
    skip: noCore,
    timeout: _slow,
  );

  test(
    'a_deletion_whose_groups_keep_changing_gives_up_after_signing_twice,_and_nothing_goes',
    () async {
      final (:ana, group: _, :app, :log, bodies: _) = await _anaInAGroup((group, _) => _needs([group]));

      await expectLater(
        app.repository.deleteAccount('secret'),
        throwsA(isA<ActionFailed>().having((e) => e.message, 'message', contains('Try again'))),
      );
      expect(_deletionsAndLeaves(log), ['DELETE', 'leave', 'DELETE', 'leave', 'DELETE']);
      expect(app.keys.keyOf(ana), isNotNull);
      expect(app.repository.profile.value, isNotNull);
      expect(app.repository.encryption.value, EngineState.ready);
    },
    skip: noCore,
    timeout: _slow,
  );

  test(
    'a_deletion_refused_for_its_password_or_its_places_signs_nothing,_and_nothing_goes',
    () async {
      final (:ana, group: _, :app, :log, bodies: _) = await _anaInAGroup(
        (_, n) => n == 1
            ? _json(400, {'error': 'invalid password'})
            : _json(409, {
                'error': 'delete or transfer the spaces and teams this account owns first',
                'spaces': [
                  {'id': 's-1', 'name': 'Design Guild'},
                ],
                // As Go writes an empty list.
                'teams': null,
              }),
      );

      await expectLater(
        app.repository.deleteAccount('wrong'),
        throwsA(isA<ActionFailed>().having((e) => e.message, 'message', 'Invalid password')),
      );
      final refused = await app.repository.deleteAccount('secret').then<Object?>((_) => null, onError: (Object e) => e);
      final owned = refused as AccountOwnsPlaces;
      expect([for (final s in owned.spaces) (s.id, s.name)], [('s-1', 'Design Guild')]);
      expect(owned.teams, isEmpty);
      expect(log, isNot(contains('leave')));
      expect(app.keys.keyOf(ana), isNotNull);
      expect(app.repository.profile.value, isNotNull);
    },
    skip: noCore,
    timeout: _slow,
  );
}
