import 'dart:async';
import 'dart:math' as math;

import 'package:duvet/data/emoji_catalog.dart';
import 'package:duvet/data/models.dart';
import 'package:duvet/data/scope.dart';
import 'package:duvet/duvet_code.dart';
import 'package:duvet/main.dart';
import 'package:duvet/theme.dart';
import 'package:duvet_client/duvet.dart' as duvet;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart' show InputTooLongException, QrCode, QrErrorCorrectLevel, QrImage;

import 'support/fake_repository.dart';

// A person's Duvet code (lib/duvet_code.dart): their user ID as a QR, which Friends shows and a friend's phone scans to
// find them. The desktop draws the same code (src/lib/duvet-code.ts), and its tests ask the same of it.

const _id = '01a1568a-f979-7cfb-b09c-1087b3443a99';
const _ids = [
  _id,
  '0194f6c2-8b1e-7d3a-9c4f-5e6a7b8c9d0e',
  'ffffffff-ffff-7fff-bfff-ffffffffffff',
  '00000000-0000-7000-8000-000000000000',
];
const _maya = FakeRepository.maya;

/// The modules of [_id]'s code, a row each, in hex: the same in the desktop's tests, as both apps draw one code.
const _rows =
    '1fccd587f,104184b41,1746ff75d,174b6cd5d,17577d75d,10435ee41,1fd55557f,1b8e500,67222fd0,1a343adeb,126c08312,'
    '161ca10f3,d6f1fbc2,12b57c609,efd1f0fa,24a0925,1a77b0bc1,1f64022,b41b62d7,1d94a2028,11637ef49,10bf4d131,6da3c739,'
    'fadb9416,10d02c9f1,136fb15,1fde4195b,104db011b,1746af7fd,175d27c5c,1758dce30,10404ceb4,1fc7561d2';

void _every(void Function(int row, int col) visit) {
  for (var row = 0; row < DuvetCode.modules; row++) {
    for (var col = 0; col < DuvetCode.modules; col++) {
      visit(row, col);
    }
  }
}

/// [child] in the app's theme, with its toaster over the navigator, as DuvetApp has them.
Widget _app(Widget child, FakeRepository repository) => RepositoryScope(
  repository: repository,
  child: MaterialApp(
    theme: Duvet.material(Brightness.light),
    builder: (context, page) => FTheme(
      data: Duvet.theme(Brightness.light),
      child: FToaster(child: page!),
    ),
    home: child,
  ),
);

/// The code page opened over a page of the test's, [scan] on its camera, whose reads go to the function [onCamera]
/// hands back (or, with [platformCamera], to mobile_scanner's platform, as on a phone); what the page answers goes to
/// [answered].
Future<void> _open(
  WidgetTester tester,
  FakeRepository repository, {
  bool scan = false,
  bool platformCamera = false,
  void Function(ValueChanged<String> read)? onCamera,
  void Function(Member? person)? answered,
}) async {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    _app(
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () async {
              final person = await Navigator.of(context).push<Member>(
                MaterialPageRoute(
                  builder: (_) => DuvetCodePage(
                    scan: scan,
                    camera: platformCamera
                        ? null
                        : (read) {
                            onCamera?.call(read);
                            return const SizedBox();
                          },
                  ),
                ),
              );
              answered?.call(person);
            },
            child: const Text('Open'),
          ),
        ),
      ),
      repository,
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

/// The phone's camera as mobile_scanner's platform sees it, reading what the test hands it; or, [refused], one the
/// person didn't let Duvet use.
class _Camera extends MobileScannerPlatform {
  _Camera({this.refused = false});

  final bool refused;
  final read = StreamController<BarcodeCapture?>.broadcast();

  @override
  Stream<BarcodeCapture?> get barcodesStream => read.stream;

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Widget buildCameraView() => const SizedBox();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    if (refused) throw const MobileScannerException(errorCode: MobileScannerErrorCode.permissionDenied);
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.unavailable,
      size: Size(640, 480),
    );
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> updateScanWindow(Rect? window) async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    EmojiCatalog.debugUse(await EmojiCatalog.load());
  });

  group('a Duvet code', () {
    test('holds_the_user_s_ID_and_nothing_else,_in_upper_case', () {
      expect(DuvetCode.text(_id), '01A1568A-F979-7CFB-B09C-1087B3443A99');
    });

    // Upper case is QR's alphanumeric mode, which keeps the code at version 4 (33 modules) at error correction H, the
    // level that leaves room for the avatar. The lower case, in byte mode, would take version 5.
    test('is_version_4_at_error_correction_H,_where_the_ID_s_lower_case_would_take_version_5', () {
      final image = QrImage(QrCode(DuvetCode.version, QrErrorCorrectLevel.H)..addAlphaNumeric(DuvetCode.text(_id)));
      expect(image.moduleCount, DuvetCode.modules);
      expect(
        () => QrImage(QrCode(DuvetCode.version, QrErrorCorrectLevel.H)..addData(_id)),
        throwsA(isA<InputTooLongException>()),
      );
      expect(QrCode.fromData(data: _id, errorCorrectLevel: QrErrorCorrectLevel.H).typeNumber, DuvetCode.version + 1);
    });

    test('is_the_code_the_desktop_draws,_module_for_module', () {
      final layout = DuvetCodeLayout.of(_id);
      final rows = [
        for (var row = 0; row < DuvetCode.modules; row++)
          BigInt.parse(
            [for (var col = 0; col < DuvetCode.modules; col++) layout.isDark(row, col) ? '1' : '0'].join(),
            radix: 2,
          ).toRadixString(16),
      ];
      expect(rows.join(','), _rows);
    });

    // Offline, a friend's code isn't said to be no one's: the person is told to check their connection instead.
    test('a_lookup_that_failed_says_whether_Duvet_answered', () {
      expect(lookupFailure(const ActionFailed('Couldn’t find that user')), 'Couldn’t find that user');
      expect(lookupFailure(http.ClientException('Connection failed')), codeLookupOffline);
      expect(lookupFailure(TimeoutException('no answer')), codeLookupOffline);
      expect(lookupFailure(const duvet.DuvetApiException(action: 'get bot user', statusCode: 503)), codeLookupOffline);
      expect(lookupFailure(const duvet.DuvetApiException(action: 'get bot user', statusCode: 404)), codeLookupFailed);
      expect(lookupFailure(const duvet.DuvetApiException(action: 'get bot user', statusCode: 400)), codeLookupFailed);
    });

    test('reads_a_scanned_code_back_as_the_ID,_in_lower_case,_and_nothing_else_as_one', () {
      expect(DuvetCode.scannedId(DuvetCode.text(_id)), _id);
      expect(DuvetCode.scannedId(' ${DuvetCode.text(_id)}\n'), _id);
      expect(DuvetCode.scannedId(_id), _id);
      expect(DuvetCode.scannedId('https://duvet.chat'), isNull);
      expect(DuvetCode.scannedId('${_id}0'), isNull);
      expect(DuvetCode.scannedId(''), isNull);
    });

    test('draws_every_dark_module_of_its_data_in_one_run_of_its_row,_and_nothing_else', () {
      for (final id in _ids) {
        final layout = DuvetCodeLayout.of(id);
        final covered = <(int, int)>{};
        for (final (:row, :from, :to, round: _) in layout.runs) {
          expect(from, lessThanOrEqualTo(to));
          for (var col = from; col <= to; col++) {
            expect(covered.add((row, col)), isTrue);
          }
          // A run is as long as its row's dark modules go.
          expect(layout.drawn(row, from - 1), isFalse);
          expect(layout.drawn(row, to + 1), isFalse);
        }
        _every((row, col) {
          final data = layout.isDark(row, col) && !DuvetCode.inFinder(row, col) && !DuvetCode.inClearing(row, col);
          expect(layout.drawn(row, col), data);
          expect(covered.contains((row, col)), data);
        });
      }
    });

    test('rounds_a_run_s_corner_where_nothing_is_drawn_above_or_below_it,_so_modules_flow_into_one_another', () {
      final layout = DuvetCodeLayout.of(_id);
      for (final (:row, :from, :to, :round) in layout.runs) {
        expect(round.contains(CodeCorner.topLeft), !layout.drawn(row - 1, from));
        expect(round.contains(CodeCorner.topRight), !layout.drawn(row - 1, to));
        expect(round.contains(CodeCorner.bottomRight), !layout.drawn(row + 1, to));
        expect(round.contains(CodeCorner.bottomLeft), !layout.drawn(row + 1, from));
      }
    });

    test('fills_a_light_module_s_corner_only_where_three_drawn_modules_meet_round_it', () {
      final layout = DuvetCodeLayout.of(_id);
      expect(layout.fillets, isNotEmpty);
      for (final (:row, :col, :corner) in layout.fillets) {
        expect(layout.isDark(row, col) || DuvetCode.inFinder(row, col) || DuvetCode.inClearing(row, col), isFalse);
        final (dRow, dCol) = switch (corner) {
          CodeCorner.topLeft => (-1, -1),
          CodeCorner.topRight => (-1, 1),
          CodeCorner.bottomRight => (1, 1),
          CodeCorner.bottomLeft => (1, -1),
        };
        expect(
          [layout.drawn(row + dRow, col), layout.drawn(row, col + dCol), layout.drawn(row + dRow, col + dCol)],
          [true, true, true],
        );
      }
    });

    // The clearing takes modules a scanner can do without at H, never the ones it finds the code by.
    test('clears_a_circle_in_the_centre_for_the_avatar,_clear_of_the_timing_and_alignment_patterns', () {
      var cleared = 0;
      _every((row, col) {
        if (!DuvetCode.inClearing(row, col)) return;
        cleared++;
        expect(row == 6 || col == 6, isFalse);
        expect(row >= 24 && row <= 28 && col >= 24 && col <= 28, isFalse);
        expect(DuvetCode.inFinder(row, col), isFalse);
      });
      // Under a tenth of the code's 1,089 modules: H corrects up to 30% of its words.
      expect(cleared, lessThan(math.pow(DuvetCode.modules, 2) * 0.1));
      // The avatar leaves at least half a module between itself and the nearest module drawn round it.
      expect(DuvetCode.clearing - 0.5 - DuvetCode.avatar, greaterThanOrEqualTo(0.5));
    });

    test('is_filled_from_Duvet_s_violet_to_its_cobalt_and_azure,_each_dark_enough_on_white_for_a_scanner', () {
      expect(DuvetCode.gradient, const [Color(0xFF6A58D6), Color(0xFF2F4CFF), Color(0xFF0B6FE8)]);
      for (final color in DuvetCode.gradient) {
        expect(1.05 / (color.computeLuminance() + 0.05), greaterThan(4.5));
      }
    });
  });

  group('Your Duvet code', () {
    testWidgets('shows_the_user_s_code_with_their_avatar,_name_and_username,_and_copies_their_ID', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      final repository = FakeRepository()..profile.value = FakeRepository.me;
      await _open(tester, repository);

      final tile = tester.widget<DuvetCodeTile>(find.byType(DuvetCodeTile));
      expect(tile.id, FakeRepository.me.id);
      expect(find.text(yourCodeTitle), findsOneWidget);
      expect(find.bySemanticsLabel(codeImageLabel), findsOneWidget);
      expect(find.text('Gaby'), findsOneWidget);
      expect(find.text('@gaby'), findsOneWidget);
      expect(find.text(codeLine), findsOneWidget);

      await tester.tap(find.text(copyYourId));
      await tester.pump();
      expect(copied, FakeRepository.me.id);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a_scanned_code_answers_the_person_it_names,_looked_up_by_their_ID', (tester) async {
      const maya = Member(userId: _maya, username: 'maya', alias: 'Maya');
      final repository = FakeRepository()
        ..profile.value = FakeRepository.me
        ..users[_maya] = maya;
      ValueChanged<String>? read;
      Member? answer;
      await _open(tester, repository, onCamera: (r) => read = r, answered: (person) => answer = person);

      await tester.tap(find.text(scanACode));
      await tester.pumpAndSettle();
      expect(find.text(scanCodeTitle), findsOneWidget);
      expect(find.text(scanCodeLine), findsOneWidget);
      expect(find.byType(DuvetCodeTile), findsNothing);
      // As a phone reads the code: in upper case.
      read!(DuvetCode.text(_maya));
      await tester.pumpAndSettle();
      expect(answer, maya);
      expect(find.byType(DuvetCodePage), findsNothing);
    });

    testWidgets('a_text_that_isn_t_a_Duvet_code,_and_the_user_s_own,_are_said,_with_Scan_again', (tester) async {
      final repository = FakeRepository()..profile.value = FakeRepository.me;
      ValueChanged<String>? read;
      await _open(tester, repository, scan: true, onCamera: (r) => read = r);
      expect(find.text(scanCodeTitle), findsOneWidget);

      read!('https://duvet.chat');
      await tester.pumpAndSettle();
      expect(find.text(notADuvetCode), findsOneWidget);
      expect(find.byType(DuvetCodeTile), findsOneWidget);

      await tester.tap(find.text(scanCodeAgain));
      await tester.pumpAndSettle();
      expect(find.text(notADuvetCode), findsNothing);
      read!(DuvetCode.text(FakeRepository.me.id));
      await tester.pumpAndSettle();
      expect(find.text(yourOwnCode), findsOneWidget);
    });

    testWidgets('a_code_no_one_has_is_said,_and_nothing_is_answered', (tester) async {
      final repository = FakeRepository()..profile.value = FakeRepository.me;
      ValueChanged<String>? read;
      var answered = false;
      await _open(tester, repository, scan: true, onCamera: (r) => read = r, answered: (_) => answered = true);

      read!(DuvetCode.text('0a0a0a0a-0000-4000-8000-0000000000ff'));
      await tester.pumpAndSettle();
      expect(find.text('Couldn’t find that user'), findsOneWidget);
      expect(find.text(scanCodeAgain), findsOneWidget);
      expect(answered, isFalse);
    });

    // A camera the person didn't let Duvet use: its square says so, with no corners drawn across the words, and the
    // page still turns back into the code.
    testWidgets('a_camera_Duvet_can_t_use_says_so,_without_the_aiming_corners', (tester) async {
      final before = MobileScannerPlatform.instance;
      MobileScannerPlatform.instance = _Camera(refused: true);
      addTearDown(() => MobileScannerPlatform.instance = before);
      final repository = FakeRepository()..profile.value = FakeRepository.me;
      await _open(tester, repository, scan: true, platformCamera: true);

      expect(find.text(codeCameraUnavailable), findsOneWidget);
      expect(find.byKey(viewfinderKey), findsNothing);
      await tester.tap(find.text(showYourCode));
      await tester.pumpAndSettle();
      expect(find.byType(DuvetCodeTile), findsOneWidget);
    });

    testWidgets('a_camera_that_runs_has_the_aiming_corners', (tester) async {
      final before = MobileScannerPlatform.instance;
      MobileScannerPlatform.instance = _Camera();
      addTearDown(() => MobileScannerPlatform.instance = before);
      final repository = FakeRepository()..profile.value = FakeRepository.me;
      await _open(tester, repository, scan: true, platformCamera: true);

      expect(find.text(codeCameraUnavailable), findsNothing);
      expect(find.byKey(viewfinderKey), findsOneWidget);
    });

    testWidgets('Show_your_code_turns_the_camera_back_into_the_code', (tester) async {
      final repository = FakeRepository()..profile.value = FakeRepository.me;
      await _open(tester, repository, scan: true);
      expect(find.byType(DuvetCodeTile), findsNothing);
      await tester.tap(find.text(showYourCode));
      await tester.pumpAndSettle();
      expect(find.byType(DuvetCodeTile), findsOneWidget);
      expect(find.text(yourCodeTitle), findsOneWidget);
    });

    // Friends' scan button opens the camera; the code it reads opens the profile of whoever it names, to add them.
    testWidgets('Friends_scans_a_friend_s_code_and_opens_their_profile', (tester) async {
      final camera = _Camera();
      final before = MobileScannerPlatform.instance;
      MobileScannerPlatform.instance = camera;
      addTearDown(() => MobileScannerPlatform.instance = before);
      final semantics = tester.ensureSemantics();
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final repository = FakeRepository();
      await tester.pumpWidget(DuvetApp(repository: repository));
      await tester.pumpAndSettle();
      const stranger = Member(userId: '0a0a0a0a-0000-4000-8000-0000000000ee', username: 'noor', alias: 'Noor');
      repository.users[stranger.userId] = stranger;
      await tester.tap(find.bySemanticsLabel('Friends').hitTestable().first);
      await tester.pumpAndSettle();
      expect(find.text('Your code'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Scan a friend’s code').last);
      // The page comes in a frame offstage, then over the Friends page as the camera starts.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(DuvetCodePage), findsOneWidget);
      expect(find.text(scanCodeTitle), findsOneWidget);
      camera.read.add(BarcodeCapture(barcodes: [Barcode(rawValue: DuvetCode.text(stranger.userId))]));
      await tester.pumpAndSettle();
      expect(find.byType(DuvetCodePage), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Close noor’s profile')), findsOneWidget);
      expect(find.text('@noor'), findsOneWidget);
      semantics.dispose();
    });
  });
}
