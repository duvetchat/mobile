// The record of its calls versions before kept on each phone, in the keystore: it goes as its account shows, and every
// account's at a sign-out.
import 'dart:async';

import 'package:duvet/data/models.dart' show Profile;
import 'package:duvet/data/recent_chats.dart' show SecureRecentChatsStore;
import 'package:duvet/main.dart';
import 'package:flutter/widgets.dart' show UniqueKey;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_repository.dart';

/// A keystore that keeps [data], whose deletions go as [deletion] says, each call record's key it was asked to delete in
/// [deleted].
class _Keystore extends TestFlutterSecureStoragePlatform {
  _Keystore(super.data, {this.deletion}) {
    FlutterSecureStoragePlatform.instance = this;
  }

  final Future<void> Function()? deletion;
  final deleted = <String>[];

  /// How often it was read whole, which on Android can cost all it keeps.
  int readWhole = 0;

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async {
    if (key.startsWith('duvet_call_history_')) deleted.add(key);
    await deletion?.call();
    await super.delete(key: key, options: options);
  }

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) async {
    readWhole++;
    return {...data};
  }
}

void main() {
  const other = '0a0a0a0a-0000-4000-8000-0000000000ff';
  final mine = 'duvet_call_history_${FakeRepository.me.id}';
  const others = 'duvet_call_history_$other';
  Map<String, String> kept() => {
    'duvet_session': 'tokens',
    'duvet_e2e_db_key.${FakeRepository.me.id}': 'key',
    mine: '[]',
    others: '[]',
  };
  tearDown(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets("each account's record goes once, as the app shows it, without the keystore being read whole", (
    tester,
  ) async {
    final keystore = _Keystore(kept());
    final repository = FakeRepository();
    await tester.pumpWidget(DuvetApp(repository: repository));
    await tester.pumpAndSettle();
    expect(keystore.data.keys, unorderedEquals([...kept().keys]..remove(mine)));

    // Another signs in, then the first again, whose record was seen to already.
    final before = repository.profile.value;
    repository.profile.value = const Profile(id: other, username: 'sam', emailVerified: true);
    await tester.pumpAndSettle();
    repository.profile.value = before;
    await tester.pumpAndSettle();
    expect(keystore.deleted, [mine, others]);
    expect(keystore.data.keys, unorderedEquals([...kept().keys]..removeWhere({mine, others}.contains)));
    expect(keystore.readWhole, 0);
  });

  testWidgets('a keystore that refuses, or never answers, costs the app nothing', (tester) async {
    for (final deletion in [() async => throw Exception('no keystore'), () => Completer<void>().future]) {
      final keystore = _Keystore(kept(), deletion: deletion);
      await tester.pumpWidget(DuvetApp(key: UniqueKey(), repository: FakeRepository()));
      await tester.pumpAndSettle();
      expect(keystore.deleted, [mine]);
      expect(find.text('Chats'), findsWidgets);
      expect(tester.takeException(), isNull);
    }
  });

  test("a sign-out takes every account's, with the recent chats, in one reading of the keystore", () async {
    final keystore = _Keystore({...kept(), 'duvet_recent_chats_$other': '[]'});
    await const SecureRecentChatsStore().clearAll();
    expect(keystore.data.keys, ['duvet_session', 'duvet_e2e_db_key.${FakeRepository.me.id}']);
    expect(keystore.readWhole, 1);
  });
}
