import 'dart:async';
import 'dart:math' as math;

import 'package:duvet_client/duvet.dart' as duvet;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart' show QrCode, QrErrorCorrectLevel, QrImage;

import 'data/links.dart' show isDuvetId;
import 'data/models.dart';
import 'data/scope.dart';
import 'e2e/tls_web.dart' if (dart.library.io) 'e2e/tls.dart' show tlsFailed;
import 'encryption/qr.dart' show QrScanner;
import 'l10n/l10n.dart';
import 'theme.dart';
import 'widgets/avatar.dart';
import 'widgets/prism.dart' show prismShadow;
import 'widgets/rows.dart' show ButtonVariant, DuvetButton;

// A person's Duvet code: the QR a friend scans with Duvet on their phone to find them. It holds the person's user ID
// and nothing else, drawn as the desktop draws it (`src/lib/duvet-code.ts`), which shows it but has no camera to scan.
//
// The ID goes in upper case: QR's alphanumeric mode takes digits, A to Z and the hyphen, which makes the code version 4
// at error correction H (33 modules a side) where the ID's lower case would take version 5. H leaves room for the
// avatar drawn over the centre. A scan reads it back in lower case, as Duvet writes its IDs.
//
// How it's drawn: each dark module is a square dot a little smaller than its module, so the code reads as pixels. The
// finder patterns are eyes, squares with soft corners, in Duvet's violet where the dots are ink. The centre nine
// modules by nine are cleared for the avatar, the one circle in it. Every length is in modules, with a quiet zone of
// three round the code.

String get yourCodeTitle => deviceL10n.peopleCodeTitle;
String get codeImageLabel => deviceL10n.peopleCodeImage;
String get scanCodeTitle => deviceL10n.peopleScanCodeTitle;
String get codeLine => deviceL10n.peopleCodeLine;
String get scanCodeLine => deviceL10n.peopleScanCodeLine;
String get scanACode => deviceL10n.peopleScanACode;
String get scanCodeAgain => deviceL10n.peopleScanAgain;
String get showYourCode => deviceL10n.peopleShowYourCode;
String get copyYourId => deviceL10n.peopleCopyYourId;
String get notADuvetCode => deviceL10n.peopleNotADuvetCode;
String get yourOwnCode => deviceL10n.peopleYourOwnCode;
String get codeLookupFailed => deviceL10n.peopleCodeLookupFailed;
String get codeLookupOffline => deviceL10n.peopleCodeLookupOffline;
String get codeCameraUnavailable => deviceL10n.peopleCodeCameraUnavailable;

/// What a scanned code's lookup that failed says: the repository's own words; Duvet unreached, when no answer came
/// (as the encrypted backup tells one, `e2e/backup.dart`) or the server couldn't answer; or else no one found.
String lookupFailure(Object error) => switch (error) {
  ActionFailed(:final message) => message,
  http.ClientException() || TimeoutException() => codeLookupOffline,
  duvet.DuvetApiException(:final statusCode) when statusCode >= 500 => codeLookupOffline,
  _ when tlsFailed(error) => codeLookupOffline,
  _ => codeLookupFailed,
};

abstract final class DuvetCode {
  /// The code's version, and its side in modules.
  static const version = 4;
  static const modules = 17 + 4 * version;

  /// The quiet zone round the code, and the side of what's drawn, both in modules.
  static const quiet = 3;
  static const side = modules + 2 * quiet;

  /// A dot's side: its module, less the gap that sets it apart from the next.
  static const dot = 0.84;

  /// The side of the square cleared at the code's centre for the avatar.
  static const clearing = 9;

  /// The avatar's radius, which leaves most of a module between it and the dots round the clearing.
  static const avatar = 3.63;

  /// The radius of the white tile's corners: an eye's.
  static const tileRadius = 1.32;

  /// The finder patterns' side, and the radii of their eyes: the ring's outside, then its inside and the pupil.
  static const finder = 7;
  static const eye = 1.32;
  static const eyeInside = 0.66;

  /// The dots' ink, near black, and the eyes' violet: a cool one, dark enough on the white tile for a scanner.
  static const ink = Color(0xFF15172B);
  static const eyeInk = Color(0xFF5048B0);

  /// The side of the largest tile that fits in [room] with a whole number of pixels to a module, which draws every
  /// dot alike.
  static double fitted(double room) => side * math.max(1, (room / side).floorToDouble());

  /// The text of the user [id]'s code: the ID in upper case.
  static String text(String id) => id.toUpperCase();

  /// The user ID a scanned [text] names, in lower case; null for a text that isn't a Duvet code.
  static String? scannedId(String text) {
    final id = text.trim();
    return isDuvetId(id) ? id.toLowerCase() : null;
  }

  /// Whether a module is in one of the three finder patterns, which are drawn as eyes.
  static bool inFinder(int row, int col) {
    const far = modules - finder;
    return (row < finder && col < finder) || (row < finder && col >= far) || (row >= far && col < finder);
  }

  /// Whether a module is in the avatar's clearing.
  static bool inClearing(int row, int col) {
    const centre = (modules - 1) ~/ 2;
    const reach = (clearing - 1) ~/ 2;
    return (row - centre).abs() <= reach && (col - centre).abs() <= reach;
  }
}

/// What a code is drawn from: its modules, and the dots and eyes they're drawn as.
class DuvetCodeLayout {
  DuvetCodeLayout._(this._image);

  /// The layout of the user [id]'s code; the last few made are kept, as a page draws the same code each frame.
  factory DuvetCodeLayout.of(String id) {
    if (_made[id] case final made?) return made;
    if (_made.length >= 8) _made.remove(_made.keys.first);
    final code = QrCode(DuvetCode.version, QrErrorCorrectLevel.H)..addAlphaNumeric(DuvetCode.text(id));
    return _made[id] = DuvetCodeLayout._(QrImage(code));
  }

  static final _made = <String, DuvetCodeLayout>{};

  final QrImage _image;

  bool isDark(int row, int col) =>
      row >= 0 && col >= 0 && row < DuvetCode.modules && col < DuvetCode.modules && _image.isDark(row, col);

  /// Whether a module is drawn as data: dark, and in neither an eye nor the clearing.
  bool drawn(int row, int col) => isDark(row, col) && !DuvetCode.inFinder(row, col) && !DuvetCode.inClearing(row, col);

  /// The data's dots, a square each, in a square of [DuvetCode.side] modules.
  late final Path dots = _dots();

  /// The three eyes: each a square ring and its pupil, filled even-odd.
  late final Path eyes = _eyes();

  Path _dots() {
    const inset = DuvetCode.quiet + (1 - DuvetCode.dot) / 2;
    final path = Path();
    for (var row = 0; row < DuvetCode.modules; row++) {
      for (var col = 0; col < DuvetCode.modules; col++) {
        if (drawn(row, col)) path.addRect(Rect.fromLTWH(col + inset, row + inset, DuvetCode.dot, DuvetCode.dot));
      }
    }
    return path;
  }

  Path _eyes() {
    const q = DuvetCode.quiet * 1.0;
    const f = DuvetCode.finder * 1.0;
    const inside = Radius.circular(DuvetCode.eyeInside);
    final path = Path()..fillType = PathFillType.evenOdd;
    for (final (row, col) in const [
      (0, 0),
      (0, DuvetCode.modules - DuvetCode.finder),
      (DuvetCode.modules - DuvetCode.finder, 0),
    ]) {
      final (x, y) = (col + q, row + q);
      path
        ..addRRect(RRect.fromLTRBR(x, y, x + f, y + f, const Radius.circular(DuvetCode.eye)))
        ..addRRect(RRect.fromLTRBR(x + 1, y + 1, x + f - 1, y + f - 1, inside))
        ..addRRect(RRect.fromLTRBR(x + 2, y + 2, x + f - 2, y + f - 2, inside));
    }
    return path;
  }
}

/// Paints a code's dots in ink and its eyes in violet, scaled to the size it's given.
class DuvetCodePainter extends CustomPainter {
  DuvetCodePainter(this.layout);

  final DuvetCodeLayout layout;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / DuvetCode.side)
      ..drawPath(layout.dots, Paint()..color = DuvetCode.ink)
      ..drawPath(layout.eyes, Paint()..color = DuvetCode.eyeInk)
      ..restore();
  }

  @override
  bool shouldRepaint(DuvetCodePainter oldDelegate) => !identical(oldDelegate.layout, layout);
}

/// A person's Duvet code, drawn: ink dots and violet eyes on a white tile, their avatar in its centre. White in either
/// theme: a scanner reads dark on light, and not every one reads the reverse.
class DuvetCodeTile extends StatelessWidget {
  const DuvetCodeTile({
    required this.id,
    required this.name,
    required this.size,
    required this.label,
    this.avatarUrl,
    super.key,
  });

  /// The person's user ID, which the code holds.
  final String id;

  /// Their name, for their avatar's stand-in when they have no picture.
  final String name;
  final String? avatarUrl;

  /// The tile's side.
  final double size;

  /// What a screen reader says the code is.
  final String label;

  @override
  Widget build(BuildContext context) {
    final module = size / DuvetCode.side;
    return Semantics(
      image: true,
      label: label,
      child: ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.all(Radius.circular(DuvetCode.tileRadius * module)),
            boxShadow: [prismShadow(context.duvet.prism)],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(child: CustomPaint(painter: DuvetCodePainter(DuvetCodeLayout.of(id)))),
              UserAvatar(name: name, url: avatarUrl, size: 2 * DuvetCode.avatar * module),
            ],
          ),
        ),
      ),
    );
  }
}

/// The user's Duvet code, and the camera that scans a friend's ([scan] opens on it). It answers the person a scanned
/// code names, whom the caller shows; nothing when it's closed without one. The camera opens only on the person's tap,
/// or as the page opens on it, when Android asks for its permission; every text it reads stops it, and a text that
/// isn't someone else's code, or a person not found, is said, with Scan again.
class DuvetCodePage extends StatefulWidget {
  const DuvetCodePage({this.scan = false, this.camera, super.key});

  final bool scan;

  /// The camera's view, a test's in place of the scanner: what it reads goes to its argument.
  @visibleForTesting
  final Widget Function(ValueChanged<String> onRead)? camera;

  @override
  State<DuvetCodePage> createState() => _DuvetCodePageState();
}

class _DuvetCodePageState extends State<DuvetCodePage> {
  late var _scanning = widget.scan;
  var _busy = false;

  /// What the last scan came to, when it found no one.
  String? _said;
  MobileScannerController? _controller;

  @override
  void initState() {
    super.initState();
    if (_scanning) _camera();
  }

  @override
  void dispose() {
    unawaited(_controller?.dispose());
    super.dispose();
  }

  // The scanner's widget, built anew for each scan, starts the camera as it comes.
  void _camera() {
    if (widget.camera == null) _controller ??= MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  }

  void _scan() {
    _camera();
    setState(() {
      _scanning = true;
      _said = null;
    });
  }

  void _show() {
    unawaited(_controller?.stop());
    setState(() => _scanning = false);
  }

  // A text read: once, the camera stopped. Someone else's code is looked up, and the page answers them.
  Future<void> _read(String text) async {
    if (!_scanning || _busy) return;
    final repository = context.repository;
    unawaited(_controller?.stop());
    final id = DuvetCode.scannedId(text);
    if (id == null || id == repository.profile.value?.id) {
      setState(() {
        _scanning = false;
        _said = id == null ? notADuvetCode : yourOwnCode;
      });
      return;
    }
    setState(() => _busy = true);
    unawaited(HapticFeedback.selectionClick());
    try {
      final person = await repository.user(id);
      if (mounted) Navigator.of(context).pop(person);
    } catch (error) {
      debugPrint("duvet code: a scanned code's person wasn't looked up: ${error.runtimeType}");
      if (!mounted) return;
      setState(() {
        _busy = false;
        _scanning = false;
        _said = lookupFailure(error);
      });
    }
  }

  void _copy(String id) {
    unawaited(Clipboard.setData(ClipboardData(text: id)));
    showFToast(context: context, title: Text(context.l10n.peopleIdCopied), duration: const Duration(seconds: 3));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final repository = context.repository;
    final side = DuvetCode.fitted(math.min(MediaQuery.sizeOf(context).width - 64, 288));
    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(
        backgroundColor: colors.background,
        foregroundColor: colors.foreground,
        title: Text(
          _scanning ? scanCodeTitle : yourCodeTitle,
          style: DuvetType.title.copyWith(color: colors.foreground),
        ),
      ),
      body: SafeArea(
        child: ValueListenableBuilder(
          valueListenable: repository.profile,
          builder: (context, me, _) => ListView(
            padding: const EdgeInsets.fromLTRB(32, 24, 32, 32),
            children: [
              Center(
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
                  child: _scanning
                      ? _cameraView(side)
                      : me == null
                      ? SizedBox.square(dimension: side)
                      : DuvetCodeTile(
                          id: me.id,
                          name: me.displayName,
                          avatarUrl: me.avatarUrl,
                          size: side,
                          label: codeImageLabel,
                        ),
                ),
              ),
              const SizedBox(height: 24),
              if (!_scanning && me != null) ...[
                Text(
                  me.displayName,
                  textAlign: TextAlign.center,
                  style: DuvetType.title.copyWith(color: colors.foreground),
                ),
                Text(
                  '@${me.username}',
                  textAlign: TextAlign.center,
                  style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                ),
                const SizedBox(height: 12),
              ],
              Text(
                _scanning ? scanCodeLine : codeLine,
                textAlign: TextAlign.center,
                style: DuvetType.snippet.copyWith(color: colors.mutedForeground),
              ),
              if (_said case final said?) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    said,
                    textAlign: TextAlign.center,
                    style: DuvetType.body.copyWith(color: colors.foreground),
                  ),
                ),
              ],
              const SizedBox(height: 28),
              if (_scanning)
                DuvetButton(label: showYourCode, icon: FLucideIcons.qrCode, expand: true, busy: _busy, onPressed: _show)
              else ...[
                DuvetButton(
                  label: _said == null ? scanACode : scanCodeAgain,
                  icon: FLucideIcons.scanQrCode,
                  variant: ButtonVariant.primary,
                  expand: true,
                  onPressed: _scan,
                ),
                const SizedBox(height: 12),
                DuvetButton(
                  label: copyYourId,
                  icon: FLucideIcons.copy,
                  expand: true,
                  onPressed: me == null ? null : () => _copy(me.id),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // The camera, in the code's place and at its size, with corners to aim the code into.
  Widget _cameraView(double side) => SizedBox.square(
    key: const ValueKey('camera'),
    dimension: side,
    child: ClipRRect(
      borderRadius: BorderRadius.all(Radius.circular(DuvetCode.tileRadius * side / DuvetCode.side)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          widget.camera?.call((text) => unawaited(_read(text))) ??
              QrScanner(
                controller: _controller!,
                onRead: (text) => unawaited(_read(text)),
                onUnavailable: (context) => Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      codeCameraUnavailable,
                      textAlign: TextAlign.center,
                      style: DuvetType.body.copyWith(color: Colors.white),
                    ),
                  ),
                ),
              ),
          // The corners only while the camera can be used: over the words saying it can't, they'd cross them.
          if (_controller case final controller?)
            ValueListenableBuilder(
              valueListenable: controller,
              builder: (context, state, _) => state.error == null ? const _Corners() : const SizedBox.shrink(),
            )
          else
            const _Corners(),
          if (_busy) const Center(child: CircularProgressIndicator(color: Colors.white)),
        ],
      ),
    ),
  );
}

/// The key of the corners a code is aimed into, for tests.
const viewfinderKey = ValueKey('viewfinder');

class _Corners extends StatelessWidget {
  const _Corners();

  @override
  Widget build(BuildContext context) => const IgnorePointer(
    key: viewfinderKey,
    child: CustomPaint(painter: _Viewfinder()),
  );
}

/// The four corners a code is aimed into, in white.
class _Viewfinder extends CustomPainter {
  const _Viewfinder();

  @override
  void paint(Canvas canvas, Size size) {
    final inset = size.width * 0.14;
    final arm = size.width * 0.12;
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final (left, top, right, bottom) = (inset, inset, size.width - inset, size.height - inset);
    for (final (x, y, dx, dy) in [
      (left, top, 1, 1),
      (right, top, -1, 1),
      (right, bottom, -1, -1),
      (left, bottom, 1, -1),
    ]) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y + dy * arm)
          ..lineTo(x, y)
          ..lineTo(x + dx * arm, y),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Viewfinder oldDelegate) => false;
}
