// A throwaway lab of mobile#502, never merged: the app's own stores on a phone's real Keystore, one step a start.
import 'dart:convert';
import 'dart:io';

import 'package:duvet/data/recent_chats.dart';
import 'package:duvet/data/session_store.dart';
import 'package:duvet/e2e/db_key.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

const _user = '01936d4e-8f00-7000-8000-000000000001';
const _keep = FlutterSecureStorage(aOptions: AndroidOptions(resetOnError: false));
const _reset = FlutterSecureStorage(aOptions: AndroidOptions(resetOnError: true));

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = (await getApplicationSupportDirectory()).path;
  final steps = (await File('$dir/lab_step').readAsString()).trim().split(' ');
  final out = StringBuffer();
  Future<void> say(String what, Future<Object?> Function() ask) async {
    try {
      out.writeln('$what: ${await ask() ?? 'null'}');
    } on PlatformException catch (e) {
      final causes = '${e.details}'.split('\n').where((l) => !l.trimLeft().startsWith('at ')).take(6).join(' / ');
      out.writeln('$what: PlatformException ${e.code} | ${e.message} | $causes');
    } catch (e) {
      out.writeln('$what: ${e.runtimeType} $e');
    }
  }

  Future<void> start(FlutterSecureStorage storage, {FlutterSecureStorage? first}) async {
    await say('  a setting', () => (first ?? storage).read(key: 'lab_setting'));
    await say('  the session', () async => (await SecureSessionStore(storage).read())?.token);
    await say('  the key', () async => (await DbKeys(storage).read(_user))?.length);
    await say('  the recent chats', () => SecureRecentChatsStore(storage).read(_user));
  }

  Future<void> signOut(FlutterSecureStorage storage) async {
    await say('  clearAll', () async {
      await SecureRecentChatsStore(storage).clearAll();
      return 'ok';
    });
    await say('  session.clear', () async {
      await SecureSessionStore(storage).clear();
      return 'ok';
    });
  }

  for (final step in steps) {
    out.writeln(step);
    switch (step) {
      case 'seed':
        await say('  write', () async {
          await const SecureSessionStore().write((
            token: 'made-up-access',
            sessionToken: 'made-up-session',
            refreshedAt: null,
            userId: _user,
          ));
          await const DbKeys().readOrMake(_user);
          await const SecureRecentChatsStore().write(_user, jsonEncode(['made-up']));
          await const FlutterSecureStorage().write(key: 'lab_setting', value: 'dark');
          return 'ok';
        });
      case 'start':
        await start(phoneKeychain);
      case 'start-keep':
        await start(_keep);
      case 'start-mixed':
        await start(_keep, first: const FlutterSecureStorage());
      case 'sign-out':
        await signOut(phoneKeychain);
      case 'sign-out-keep':
        await signOut(_keep);
      case 'write-keep':
        await say('  write', () async {
          await _keep.write(key: 'lab_setting', value: 'light');
          return 'ok';
        });
      case 'delete-keep':
        await say('  delete', () async {
          await _keep.delete(key: 'lab_setting');
          return 'ok';
        });
      case 'clear':
        await say('  clear', () => const MethodChannel('chat.duvet/data').invokeMethod<bool>('clear'));
      case 'reset':
        await say('  a read with the option on', () => _reset.read(key: 'lab_setting'));
    }
  }
  await File('$dir/lab_out').writeAsString('${out}done\n', flush: true);
}
