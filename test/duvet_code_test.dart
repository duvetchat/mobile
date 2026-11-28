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

    // The pixel look: a dot to a dark module, each a square with a gap round it, none joined to the next.
    test('draws_every_dark_module_of_its_data_as_a_square_dot_of_its_own,_and_nothing_else', () {
      expect(DuvetCode.dot, lessThan(1));
      expect(DuvetCode.dot, greaterThanOrEqualTo(0.8));
      const q = DuvetCode.quiet;
      for (final id in _ids) {
        final layout = DuvetCodeLayout.of(id);
        _every((row, col) {
          final data = layout.isDark(row, col) && !DuvetCode.inFinder(row, col) && !DuvetCode.inClearing(row, col);
          expect(layout.drawn(row, col), data);
          expect(layout.dots.contains(Offset(col + q + 0.5, row + q + 0.5)), data);
          // The gap round a dot: nothing is drawn at a module's edges.
          expect(layout.dots.contains(Offset(col + q + 0.03, row + q + 0.5)), isFalse);
          expect(layout.dots.contains(Offset(col + q + 0.5, row + q + 0.97)), isFalse);
        });
      }
    });

    test('draws_its_finder_patterns_as_eyes:_square_rings_with_soft_corners_round_a_pupil', () {
      final eyes = DuvetCodeLayout.of(_id).eyes;
      const q = DuvetCode.quiet * 1.0;
      const far = DuvetCode.modules - DuvetCode.finder + q;
      for (final (x, y) in const [(q, q), (far, q), (q, far)]) {
        // The ring, its hole and the pupil, along the eye's middle row.
        expect(eyes.contains(Offset(x + 0.5, y + 3.5)), isTrue);
        expect(eyes.contains(Offset(x + 1.5, y + 3.5)), isFalse);
        expect(eyes.contains(Offset(x + 3.5, y + 3.5)), isTrue);
        // Soft corners: the corner of the eye's square is cut away, and the middle of its side isn't.
        expect(eyes.contains(Offset(x + 0.1, y + 0.1)), isFalse);
        expect(eyes.contains(Offset(x + 3.5, y + 0.1)), isTrue);
      }
      expect(eyes.getBounds(), const Rect.fromLTRB(q, q, q + DuvetCode.modules, q + DuvetCode.modules));
    });

    // The clearing takes modules a scanner can do without at H, never the ones it finds the code by.
    test('clears_the_centre_nine_modules_by_nine_for_the_avatar,_clear_of_the_timing_and_alignment_patterns', () {
      var cleared = 0;
      _every((row, col) {
        if (!DuvetCode.inClearing(row, col)) return;
        cleared++;
        expect(row >= 12 && row <= 20 && col >= 12 && col <= 20, isTrue);
        expect(row == 6 || col == 6, isFalse);
        expect(row >= 24 && row <= 28 && col >= 24 && col <= 28, isFalse);
        expect(DuvetCode.inFinder(row, col), isFalse);
      });
      // Under a tenth of the code's 1,089 modules: H corrects up to 30% of its words.
      expect(cleared, DuvetCode.clearing * DuvetCode.clearing);
      expect(cleared, lessThan(math.pow(DuvetCode.modules, 2) * 0.1));
      // The avatar leaves at least half a module between itself and the nearest dot round it.
      expect(DuvetCode.clearing / 2 - DuvetCode.avatar, greaterThanOrEqualTo(0.5));
    });

    test('has_ink_dots_and_violet_eyes,_each_one_flat_colour_dark_enough_on_white_for_a_scanner', () {
      expect(DuvetCode.ink, const Color(0xFF15172B));
      expect(DuvetCode.eyeInk, const Color(0xFF5048B0));
      double onWhite(Color color) => 1.05 / (color.computeLuminance() + 0.05);
      // A scanner finds the code by its eyes: 7 to 1 on white, where 4.5 would do.
      expect(onWhite(DuvetCode.eyeInk), greaterThan(7));
      expect(onWhite(DuvetCode.ink), greaterThan(onWhite(DuvetCode.eyeInk)));
    });

    test('fits_its_tile_to_a_whole_number_of_pixels_to_a_module,_so_every_dot_is_drawn_alike', () {
      expect(DuvetCode.fitted(288), 7.0 * DuvetCode.side);
      expect(DuvetCode.fitted(256), 6.0 * DuvetCode.side);
      expect(DuvetCode.fitted(20), 1.0 * DuvetCode.side);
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
      // On a phone 390 wide the tile has 288 to fill, and takes seven pixels to each of its modules.
      expect(tile.size, 7.0 * DuvetCode.side);
      expect(
        find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is DuvetCodePainter),
        paints
          ..path(color: DuvetCode.ink)
          ..path(color: DuvetCode.eyeInk),
      );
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
