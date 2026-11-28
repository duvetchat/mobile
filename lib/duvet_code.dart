import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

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
// How it's drawn: the dark modules of each row join into runs, and a run's corner is round where nothing is drawn
// above or below it, so the modules flow into one another; a light module held in a corner by three dark ones gets a
// fillet. The finder patterns are drawn as rounded eyes, and the centre is cleared in a circle for the avatar. Every
// length is in modules, with the standard's quiet zone of four modules around the code.

const yourCodeTitle = 'Your Duvet code';
const codeImageLabel = 'A QR code of your user ID';
const scanCodeTitle = 'Scan a Duvet code';
const codeLine = 'Friends scan it with Duvet on their phone to add you.';
const scanCodeLine = 'Point the camera at a friend’s Duvet code.';
const scanACode = 'Scan a code';
const scanCodeAgain = 'Scan again';
const showYourCode = 'Show your code';
const copyYourId = 'Copy your ID';
const notADuvetCode = 'That isn’t a Duvet code.';
const yourOwnCode = 'That’s your own code.';
const codeLookupFailed = 'Couldn’t find who this code belongs to.';
const codeLookupOffline = 'Couldn’t reach Duvet. Check your connection and scan again.';
const codeCameraUnavailable = 'Duvet can’t use the camera here. Add your friend by their user ID instead.';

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
  static const quiet = 4;
  static const side = modules + 2 * quiet;

  /// A module is left out when its centre is nearer than this to the code's centre: the avatar's clearing.
  static const clearing = 5.0;

  /// The avatar's radius, which leaves a module of space round it in the clearing.
  static const avatar = 3.9;

  /// The radius of the white tile's corners.
  static const tileRadius = 3.5;

  /// The radius of a run's round corners, and of the fillets in its inner corners.
  static const round = 0.5;
  static const fillet = 0.5;

  /// The finder patterns' side, and the radii of their eyes: the ring's outside and inside, and the pupil.
  static const finder = 7;
  static const ringOut = 2.4;
  static const ringIn = 1.6;
  static const pupil = 1.1;

  /// The gradient the code is filled with, from its top left to its bottom right: Duvet's violet, cobalt and azure.
  static const gradient = [Color(0xFF6A58D6), Color(0xFF2F4CFF), Color(0xFF0B6FE8)];
  static const stops = [0.0, 0.55, 1.0];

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
    const centre = modules / 2;
    final dx = col + 0.5 - centre;
    final dy = row + 0.5 - centre;
    return math.sqrt(dx * dx + dy * dy) < clearing;
  }
}

enum CodeCorner { topLeft, topRight, bottomRight, bottomLeft }

/// A row's run of dark modules: its row, its first and last column, and which of its corners are round.
typedef CodeRun = ({int row, int from, int to, Set<CodeCorner> round});

/// A fillet: the light module it sits in, and the corner of it, where three dark modules meet.
typedef CodeFillet = ({int row, int col, CodeCorner corner});

/// What a code is drawn from: its modules, and the runs and fillets of its data.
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

  late final List<CodeRun> runs = [
    for (var row = 0; row < DuvetCode.modules; row++)
      for (var col = 0; col < DuvetCode.modules; col++)
        if (drawn(row, col) && !drawn(row, col - 1)) _run(row, col),
  ];

  CodeRun _run(int row, int from) {
    var to = from;
    while (drawn(row, to + 1)) {
      to++;
    }
    return (
      row: row,
      from: from,
      to: to,
      round: {
        if (!drawn(row - 1, from)) CodeCorner.topLeft,
        if (!drawn(row - 1, to)) CodeCorner.topRight,
        if (!drawn(row + 1, to)) CodeCorner.bottomRight,
        if (!drawn(row + 1, from)) CodeCorner.bottomLeft,
      },
    );
  }

  /// A fillet goes in a light module of the data, never in the clearing or an eye's, where nothing else is drawn.
  late final List<CodeFillet> fillets = [
    for (var row = 0; row < DuvetCode.modules; row++)
      for (var col = 0; col < DuvetCode.modules; col++)
        if (!isDark(row, col) && !DuvetCode.inFinder(row, col) && !DuvetCode.inClearing(row, col))
          for (final (corner, dRow, dCol) in const [
            (CodeCorner.topLeft, -1, -1),
            (CodeCorner.topRight, -1, 1),
            (CodeCorner.bottomRight, 1, 1),
            (CodeCorner.bottomLeft, 1, -1),
          ])
            if (drawn(row + dRow, col) && drawn(row, col + dCol) && drawn(row + dRow, col + dCol))
              (row: row, col: col, corner: corner),
  ];

  /// The data's runs and fillets, in a square of [DuvetCode.side] modules.
  late final Path modules = _modules();

  /// The three eyes: each a ring and its pupil, filled even-odd.
  late final Path eyes = _eyes();

  Path _modules() {
    const q = DuvetCode.quiet * 1.0;
    const r = Radius.circular(DuvetCode.round);
    final path = Path();
    for (final (:row, :from, :to, :round) in runs) {
      Radius at(CodeCorner corner) => round.contains(corner) ? r : Radius.zero;
      path.addRRect(
        RRect.fromLTRBAndCorners(
          from + q,
          row + q,
          to + 1 + q,
          row + 1 + q,
          topLeft: at(CodeCorner.topLeft),
          topRight: at(CodeCorner.topRight),
          bottomRight: at(CodeCorner.bottomRight),
          bottomLeft: at(CodeCorner.bottomLeft),
        ),
      );
    }
    const f = DuvetCode.fillet;
    const arc = Radius.circular(f);
    for (final (:row, :col, :corner) in fillets) {
      final (x, y) = (col + q, row + q);
      final (start, side, end) = switch (corner) {
        CodeCorner.topLeft => (Offset(x, y), Offset(x + f, y), Offset(x, y + f)),
        CodeCorner.topRight => (Offset(x + 1, y), Offset(x + 1, y + f), Offset(x + 1 - f, y)),
        CodeCorner.bottomRight => (Offset(x + 1, y + 1), Offset(x + 1 - f, y + 1), Offset(x + 1, y + 1 - f)),
        CodeCorner.bottomLeft => (Offset(x, y + 1), Offset(x, y + 1 - f), Offset(x + f, y + 1)),
      };
      path
        ..moveTo(start.dx, start.dy)
        ..lineTo(side.dx, side.dy)
        ..arcToPoint(end, radius: arc, clockwise: false)
        ..close();
    }
    return path;
  }

  Path _eyes() {
    const q = DuvetCode.quiet * 1.0;
    const f = DuvetCode.finder * 1.0;
    final path = Path()..fillType = PathFillType.evenOdd;
    for (final (row, col) in const [
      (0, 0),
      (0, DuvetCode.modules - DuvetCode.finder),
      (DuvetCode.modules - DuvetCode.finder, 0),
    ]) {
      final (x, y) = (col + q, row + q);
      path
        ..addRRect(RRect.fromLTRBR(x, y, x + f, y + f, const Radius.circular(DuvetCode.ringOut)))
        ..addRRect(RRect.fromLTRBR(x + 1, y + 1, x + f - 1, y + f - 1, const Radius.circular(DuvetCode.ringIn)))
        ..addRRect(RRect.fromLTRBR(x + 2, y + 2, x + f - 2, y + f - 2, const Radius.circular(DuvetCode.pupil)));
    }
    return path;
  }
}

/// Paints a code's modules and eyes in its gradient, scaled to the size it's given.
class DuvetCodePainter extends CustomPainter {
  DuvetCodePainter(this.layout);

  final DuvetCodeLayout layout;

  @override
  void paint(Canvas canvas, Size size) {
    const q = DuvetCode.quiet * 1.0;
    const end = q + DuvetCode.modules;
    final paint = Paint()
      ..isAntiAlias = true
      ..shader = ui.Gradient.linear(const Offset(q, q), const Offset(end, end), DuvetCode.gradient, DuvetCode.stops);
    canvas
      ..save()
      ..scale(size.width / DuvetCode.side)
      ..drawPath(layout.modules, paint)
      ..drawPath(layout.eyes, paint)
      ..restore();
  }

  @override
  bool shouldRepaint(DuvetCodePainter oldDelegate) => !identical(oldDelegate.layout, layout);
}

/// A person's Duvet code, drawn: the code in Duvet's gradient on a white tile, their avatar in its centre. White in
/// either theme: a scanner reads dark on light, and not every one reads the reverse.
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
    showFToast(context: context, title: const Text('ID copied'), duration: const Duration(seconds: 3));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final repository = context.repository;
    final side = math.min(MediaQuery.sizeOf(context).width - 64, 288.0);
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
