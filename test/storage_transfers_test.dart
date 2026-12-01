// Moving files between storages (mobile#24): what decides a transfer, and the repository's routes and live state.
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:duvet/data/cache.dart';
import 'package:duvet/data/duvet_repository.dart';
import 'package:duvet/data/models.dart';
import 'package:duvet/data/recent_chats.dart';
import 'package:duvet/data/session_store.dart';
import 'package:duvet_client/duvet.dart' as duvet;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _me = '00000000-0000-4000-8000-000000000001';
const _at = '2026-12-01T09:00:00Z';
const _mb = 1024 * 1024;

MyFile _file(String id, String type, {int size = _mb}) =>
    MyFile(id: id, name: '$id.bin', contentType: type, sizeBytes: size, createdAt: DateTime(2026, 12), url: '');

StorageTransfer _transfer({
  TransferStatus status = TransferStatus.moving,
  int moved = 0,
  int skipped = 0,
  int failed = 0,
  String owner = _me,
}) => StorageTransfer(
  id: 't-1',
  ownerId: owner,
  startedBy: _me,
  status: status,
  totalFiles: 10,
  movedFiles: moved,
  skippedFiles: skipped,
  failedFiles: failed,
);

/// The gateway's envelope for [type], parsed as the client parses it.
duvet.GatewayEventPayload _event(String type, Map<String, dynamic> data) => duvet.GatewayEnvelope.fromJson({
  'op': 0,
  's': 1,
  'event': type,
  'd': {'type': type, 'data': data},
}).d!;

Map<String, dynamic> _transferJson({int status = 1, int moved = 0, int failed = 0, String? target = 'b-1'}) => {
  'id': 't-1',
  'owner_id': _me,
  'started_by': _me,
  'source_bucket_id': null,
  'target_bucket_id': target,
  'keep_source': false,
  'same_bucket': false,
  'status': status,
  'total_files': 10,
  'total_bytes': 10 * _mb,
  'moved_files': moved,
  'moved_bytes': moved * _mb,
  'skipped_files': 0,
  'failed_files': failed,
  'created_at': _at,
  'updated_at': _at,
};

Map<String, dynamic> _bucketJson(String id, {bool active = false, int? max, int? limit}) => {
  'id': id,
  'owner_id': _me,
  'name': 'Bucket $id',
  'endpoint': 'https://s3.example.com',
  'region': 'auto',
  'bucket_name': id,
  'access_key_id': 'key',
  'is_active': active,
  'is_default': false,
  'use_path_style': false,
  'max_bytes': max,
  'upload_limit_bytes': limit,
  'used_bytes': 3 * _mb,
  'created_at': _at,
  'updated_at': _at,
};

http.Response _json(Object body, int status) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

void main() {
  group('a file\'s kind, as the API sorts it', () {
    for (final (type, kind) in [
      ('image/png', FileKind.image),
      ('IMAGE/JPEG', FileKind.image),
      ('image/svg+xml', FileKind.image),
      ('video/mp4; codecs="avc1"', FileKind.video),
      ('audio/ogg', FileKind.audio),
      ('application/pdf', FileKind.other),
      ('text/plain; charset=utf-8', FileKind.other),
      ('image', FileKind.other),
      ('image/', FileKind.other),
      ('image/png/x', FileKind.other),
      ('im age/png', FileKind.other),
      ('image/p(n)g', FileKind.other),
      ('', FileKind.other),
    ]) {
      test('"$type" is ${kind.name}', () => expect(fileKindOf(type), kind));
    }
  });

  group('how a transfer takes the picked files', () {
    final files = [_file('a', 'image/png'), _file('b', 'audio/ogg'), _file('c', 'application/pdf')];
    // A pick's fields, which a record compares by identity when they're lists.
    (List<String>?, List<FileKind>?)? fields(Pick? pick) => pick == null ? null : (pick.ids, pick.kinds);

    test('all of them: every file in the storage, by neither IDs nor kinds', () {
      expect(fields(transferPick(files, {'a', 'b', 'c'})), (null, null));
    });

    test('some of them: by their IDs, in the list\'s order', () {
      final pick = transferPick(files, {'c', 'a'})!;
      expect(pick.ids, ['a', 'c']);
      expect(pick.kinds, isNull);
    });

    test('past the most IDs: by their kinds, when they\'re every file of those kinds', () {
      final many = [
        for (var i = 0; i < maxPickedFiles + 1; i++) _file('i$i', 'image/png'),
        for (var i = 0; i < 5; i++) _file('o$i', 'application/pdf'),
      ];
      final images = {for (final f in many.where((f) => f.contentType == 'image/png')) f.id};
      final byKind = transferPick(many, images)!;
      expect(byKind.ids, isNull);
      expect(byKind.kinds, [FileKind.image]);
      // One image fewer: by their IDs, as many as a transfer names.
      final byIds = transferPick(many, {...images}..remove('i0'))!;
      expect(byIds.ids, [for (var i = 1; i <= maxPickedFiles; i++) 'i$i']);
      expect(byIds.kinds, isNull);
      // Too many to name, and not every file of their kinds.
      expect(transferPick(many, {...images, 'o0'}), isNull);
    });
  });

  group('how files fit in a target', () {
    final files = [_file('a', 'image/png', size: 4 * _mb), _file('b', 'image/png', size: 40 * _mb)];
    StorageChoice target({int? max, int used = 0, int? fileLimit}) =>
        (id: 'b-1', name: 'R2', isBucket: true, active: false, max: max, used: used, fileLimit: fileLimit);

    test('without limits, all of them, no free space told', () {
      expect(targetRoom(target(), files), (files: 2, bytes: 44 * _mb, skipped: 0, free: null, fits: true));
    });

    test('a file over the per-file limit is skipped, and doesn\'t count', () {
      expect(targetRoom(target(fileLimit: 10 * _mb), files), (
        files: 1,
        bytes: 4 * _mb,
        skipped: 1,
        free: null,
        fits: true,
      ));
    });

    test('the rest must fit in what the total limit leaves', () {
      expect(targetRoom(target(max: 50 * _mb, used: 6 * _mb), files), (
        files: 2,
        bytes: 44 * _mb,
        skipped: 0,
        free: 44 * _mb,
        fits: true,
      ));
      expect(targetRoom(target(max: 50 * _mb, used: 7 * _mb), files).fits, isFalse);
      expect(targetRoom(target(max: 10 * _mb, used: 20 * _mb), files).free, 0);
    });
  });

  group('a transfer', () {
    test('goes only forward: a later stage, or more files done, is newer', () {
      expect(_transfer(moved: 3).isNoOlderThan(_transfer(moved: 2)), isTrue);
      expect(_transfer(moved: 2).isNoOlderThan(_transfer(moved: 3)), isFalse);
      expect(_transfer(status: TransferStatus.done, moved: 1).isNoOlderThan(_transfer(moved: 9)), isTrue);
      expect(_transfer(status: TransferStatus.queued).isNoOlderThan(_transfer(status: TransferStatus.moving)), isFalse);
      expect(_transfer(status: TransferStatus.moving).isNoOlderThan(_transfer(status: TransferStatus.failed)), isFalse);
    });

    test('is the user\'s own when they own it, a Space\'s otherwise', () {
      expect(_transfer().spaceId, isNull);
      expect(_transfer(owner: 's-1').spaceId, 's-1');
    });

    test('is as far as its bytes moved, or its files done without bytes', () {
      expect(
        const StorageTransfer(id: 't', ownerId: _me, startedBy: _me, totalBytes: 300, movedBytes: 100).percent,
        33,
      );
      expect(_transfer(moved: 2, skipped: 1, failed: 1).percent, 40);
      expect(const StorageTransfer(id: 't', ownerId: _me, startedBy: _me).percent, 0);
    });
  });

  group('the repository', () {
    late List<http.Request> requests;
    late Map<(String, String), Object? Function(http.Request request)> routes;
    late DuvetRepository repository;

    setUp(() {
      requests = [];
      routes = {
        ('POST', '/api/auth/login'): (_) => {'token': 'access-1', 'session_token': 'refresh-1'},
        ('GET', '/api/users/@me'): (_) => {
          'id': _me,
          'username': 'gaby',
          'bio': null,
          'status_id': 1,
          'email_verified': true,
          'created_at': _at,
          'updated_at': _at,
        },
        ('GET', '/api/users/@me/conversations'): (_) => <Object>[],
      };
      final client = MockClient((request) async {
        requests.add(request);
        final json = routes[(request.method, request.url.path)]?.call(request);
        if (json is http.Response) return json;
        if (json == null) return http.Response('not found', 404);
        return _json(json, 200);
      });
      repository = DuvetRepository(
        store: MemorySessionStore(),
        recentsStore: MemoryRecentChatsStore(),
        httpClient: () => client,
        connectGateway: false,
        cacheStore: MemoryChatCacheStore(),
      );
    });

    tearDown(() => repository.dispose());

    Future<void> signIn() async {
      await repository.logIn('gaby@duvet.chat', 'secret');
      await pumpEventQueue();
    }

    test('lists one storage\'s files, and reads the storage with its buckets whole', () async {
      await signIn();
      routes[('GET', '/api/users/@me/attachments')] = (_) => <Object>[];
      routes[('GET', '/api/users/@me/storage')] = (_) => {
        'used_bytes': 2 * _mb,
        'max_bytes': 5 * 1024 * _mb,
        'upload_limit_bytes': 25 * _mb,
        'percentage_used': 0,
      };
      routes[('GET', '/api/users/@me/buckets')] = (_) => [_bucketJson('b-1', active: true, max: 9 * _mb, limit: _mb)];

      await repository.myFiles(bucket: defaultStorage);
      expect(requests.last.url.queryParameters, {'bucket': 'default'});
      await repository.myFiles();
      expect(requests.last.url.queryParameters, isEmpty);

      final storage = await repository.storage();
      expect(storage.uploadLimit, 25 * _mb);
      final b = storage.activeBucket!;
      expect(
        (b.id, b.endpoint, b.bucketName, b.accessKey, b.max, b.uploadLimit),
        ('b-1', 'https://s3.example.com', 'b-1', 'key', 9 * _mb, _mb),
      );
    });

    test('the user\'s buckets: made, saved, turned on and off, and all files deleted', () async {
      await signIn();
      routes[('POST', '/api/users/@me/buckets')] = (_) => _bucketJson('b-1');
      routes[('PATCH', '/api/users/@me/buckets/b-1')] = (_) => _bucketJson('b-1');
      routes[('POST', '/api/users/@me/buckets/b-1/activate')] = (_) => <String, Object?>{};
      routes[('POST', '/api/users/@me/buckets/b-1/deactivate')] = (_) => <String, Object?>{};
      routes[('DELETE', '/api/users/@me/attachments')] = (_) => <String, Object?>{};
      const draft = (
        name: 'R2',
        region: '',
        endpoint: 'https://s3.example.com',
        bucketName: 'r2',
        accessKey: 'key',
        secret: 's3cret',
        pathStyle: false,
        max: null,
        uploadLimit: 5 * _mb,
      );

      await repository.createMyBucket(draft);
      final made = jsonDecode(requests.last.body) as Map<String, dynamic>;
      expect(made, containsPair('secret_access_key', 's3cret'));
      expect(made, containsPair('region', 'auto'));
      expect(made, containsPair('upload_limit_bytes', 5 * _mb));
      await repository.updateMyBucket('b-1', (
        name: draft.name,
        region: draft.region,
        endpoint: draft.endpoint,
        bucketName: draft.bucketName,
        accessKey: draft.accessKey,
        secret: '',
        pathStyle: draft.pathStyle,
        max: draft.max,
        uploadLimit: null,
      ));
      final saved = jsonDecode(requests.last.body) as Map<String, dynamic>;
      expect(saved, containsPair('secret_access_key', ''), reason: 'the API keeps the stored one');
      expect(saved, containsPair('upload_limit_bytes', null), reason: 'null removes the limit');
      await repository.setMyBucketActive('b-1', true);
      expect(requests.last.url.path, '/api/users/@me/buckets/b-1/activate');
      await repository.setMyBucketActive('b-1', false);
      expect(requests.last.url.path, '/api/users/@me/buckets/b-1/deactivate');
      await repository.deleteAllMyFiles();
      expect((requests.last.method, requests.last.url.path), ('DELETE', '/api/users/@me/attachments'));
    });

    test('a bucket that holds files isn\'t deleted, and says how many; with them, it is', () async {
      await signIn();
      routes[('DELETE', '/api/users/@me/buckets/b-1')] = (request) =>
          request.url.queryParameters['delete_files'] == 'true'
          ? http.Response('', 204)
          : _json({'error': 'bucket has files', 'files': 3, 'unlisted': 0}, 409);
      await expectLater(
        repository.deleteMyBucket('b-1'),
        throwsA(isA<BucketHasFiles>().having((e) => e.files, 'files', 3)),
      );
      await repository.deleteMyBucket('b-1', deleteFiles: true);
      expect(requests.last.url.queryParameters, {'delete_files': 'true'});
    });

    test('a bucket whose files are images in use isn\'t deleted with them, as the API says', () async {
      await signIn();
      routes[('DELETE', '/api/users/@me/buckets/b-1')] = (_) => _json({
        'error': 'bucket files are in use as images: change them first',
        'in_use': [
          {'kind': 'user_avatar', 'id': _me},
        ],
      }, 409);
      await expectLater(
        repository.deleteMyBucket('b-1', deleteFiles: true),
        throwsA(
          isA<ActionFailed>().having(
            (e) => e.message,
            'message',
            'Bucket files are in use as images: change them first',
          ),
        ),
      );
    });

    test('a transfer starts with what it takes, and is known from then on', () async {
      await signIn();
      routes[('POST', '/api/users/@me/storage/transfers')] = (_) => _transferJson(status: 0);
      final started = await repository.startTransfer(
        source: defaultStorage,
        target: 'b-1',
        ids: ['a-1', 'a-2'],
        keepSource: false,
      );
      expect(jsonDecode(requests.last.body), {
        'source': 'default',
        'target': 'b-1',
        'attachment_ids': ['a-1', 'a-2'],
        'keep_source': false,
      });
      expect(started.status, TransferStatus.queued);
      expect(repository.transfers.value['t-1']?.targetBucketId, 'b-1');

      await repository.startTransfer(source: 'b-2', target: defaultStorage, kinds: [FileKind.image, FileKind.other]);
      expect(jsonDecode(requests.last.body), {
        'source': 'b-2',
        'target': 'default',
        'kinds': ['image', 'other'],
        'keep_source': false,
      });
    });

    test('a transfer that doesn\'t fit says how much more it needs, and isn\'t known', () async {
      await signIn();
      routes[('POST', '/api/users/@me/storage/transfers')] = (_) =>
          _json({'error': 'not enough room in the target', 'missing_bytes': 9 * _mb}, 413);
      await expectLater(
        repository.startTransfer(source: defaultStorage, target: 'b-1'),
        throwsA(
          isA<NotEnoughRoom>()
              .having((e) => e.reason, 'reason', 'Not enough room in the target')
              .having((e) => e.missingBytes, 'missing', 9 * _mb),
        ),
      );
      expect(repository.transfers.value, isEmpty);
    });

    test('a transfer while another runs is refused as the API says', () async {
      await signIn();
      routes[('POST', '/api/users/@me/storage/transfers')] = (_) =>
          _json({'error': 'a transfer is already running'}, 409);
      await expectLater(
        repository.startTransfer(source: defaultStorage, target: 'b-1'),
        throwsA(isA<ActionFailed>().having((e) => e.message, 'message', 'A transfer is already running')),
      );
    });

    test('live updates move a transfer on, an older one is dropped, and its end is told once', () async {
      await signIn();
      final ends = <StorageTransfer>[];
      final listening = repository.transferEnded.listen(ends.add);
      addTearDown(listening.cancel);

      repository.handleEvent(_event('STORAGE_TRANSFER_UPDATE', _transferJson(moved: 3)));
      expect(repository.transfers.value['t-1']?.movedFiles, 3);
      repository.handleEvent(_event('STORAGE_TRANSFER_UPDATE', _transferJson(moved: 2)));
      expect(repository.transfers.value['t-1']?.movedFiles, 3, reason: 'an older state, which crossed a newer one');

      repository.handleEvent(_event('STORAGE_TRANSFER_UPDATE', _transferJson(status: 2, moved: 9, failed: 1)));
      repository.handleEvent(_event('STORAGE_TRANSFER_UPDATE', _transferJson(status: 2, moved: 9, failed: 1)));
      await pumpEventQueue();
      expect([for (final t in ends) (t.status, t.movedFiles, t.failedFiles)], [(TransferStatus.done, 9, 1)]);
    });

    test('a list\'s ended transfers are old news; an end first heard live is told', () async {
      await signIn();
      final ends = <StorageTransfer>[];
      final listening = repository.transferEnded.listen(ends.add);
      addTearDown(listening.cancel);
      routes[('GET', '/api/users/@me/storage/transfers')] = (_) => [_transferJson(status: 2, moved: 10)];
      await repository.loadTransfers();
      await pumpEventQueue();
      expect(repository.transfers.value['t-1']?.status, TransferStatus.done);
      expect(ends, isEmpty);

      repository.handleEvent(
        _event('STORAGE_TRANSFER_UPDATE', {..._transferJson(status: 3), 'id': 't-2', 'error': 'target full'}),
      );
      await pumpEventQueue();
      expect([for (final t in ends) (t.id, t.error)], [('t-2', 'target full')]);
    });

    test('a transfer cancelled is read again, also when it ended first', () async {
      await signIn();
      repository.handleEvent(_event('STORAGE_TRANSFER_UPDATE', _transferJson(moved: 3)));
      routes[('POST', '/api/users/@me/storage/transfers/t-1/cancel')] = (_) => http.Response('', 204);
      routes[('GET', '/api/users/@me/storage/transfers/t-1')] = (_) => _transferJson(status: 4, moved: 4);

      await repository.cancelTransfer(repository.transfers.value['t-1']!);
      expect(repository.transfers.value['t-1']?.status, TransferStatus.cancelled);

      repository.handleEvent(_event('STORAGE_TRANSFER_UPDATE', {..._transferJson(moved: 1), 'id': 't-3'}));
      routes[('POST', '/api/users/@me/storage/transfers/t-3/cancel')] = (_) =>
          _json({'error': 'the transfer has ended'}, 409);
      routes[('GET', '/api/users/@me/storage/transfers/t-3')] = (_) => {
        ..._transferJson(status: 2, moved: 10),
        'id': 't-3',
      };
      await repository.cancelTransfer(repository.transfers.value['t-3']!);
      expect(repository.transfers.value['t-3']?.status, TransferStatus.done);
    });

    test('only transfers under way that went quiet are read again', () async {
      await signIn();
      final start = DateTime(2026, 12, 1, 12);
      withClock(Clock.fixed(start), () {
        repository.handleEvent(_event('STORAGE_TRANSFER_UPDATE', _transferJson(moved: 3)));
        repository.handleEvent(_event('STORAGE_TRANSFER_UPDATE', {..._transferJson(status: 2), 'id': 't-2'}));
      });
      routes[('GET', '/api/users/@me/storage/transfers/t-1')] = (_) => _transferJson(moved: 5);
      await withClock(Clock.fixed(start.add(const Duration(seconds: 2))), repository.refreshTransfers);
      expect(requests.where((r) => r.url.path.startsWith('/api/users/@me/storage/transfers/')), isEmpty);
      await withClock(Clock.fixed(start.add(const Duration(seconds: 5))), repository.refreshTransfers);
      expect([for (final r in requests) r.url.path].where((p) => p.contains('/storage/transfers/')), [
        '/api/users/@me/storage/transfers/t-1',
      ]);
      expect(repository.transfers.value['t-1']?.movedFiles, 5);
    });

    test('the files that didn\'t move, a page at a time', () async {
      await signIn();
      repository.handleEvent(_event('STORAGE_TRANSFER_UPDATE', _transferJson(status: 2, moved: 9, failed: 1)));
      routes[('GET', '/api/users/@me/storage/transfers/t-1/files')] = (_) => [
        {
          'attachment_id': 'a-9',
          'filename': 'big.ogg',
          'size_bytes': 70 * _mb,
          'status': 4,
          'error': 'too large for the target',
        },
      ];
      final page = await repository.failedTransferFiles(repository.transfers.value['t-1']!, after: 'a-1');
      expect(requests.last.url.queryParameters, {'status': '4', 'after': 'a-1', 'limit': '$failedFilesPage'});
      expect(page, [(id: 'a-9', name: 'big.ogg', size: 70 * _mb, error: 'too large for the target')]);
    });
  });
}
