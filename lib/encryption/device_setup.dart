import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';

import '../data/repository.dart';
import '../data/scope.dart';
import '../e2e/conventions.dart' show qrFingerprint;
import '../e2e/engine.dart';
import '../e2e/host.dart' show CoreError;
import '../e2e/notices.dart';
import '../l10n/l10n.dart';
import '../space_admin.dart' show confirmDestructive;
import '../theme.dart';
import '../widgets/rows.dart';
import 'qr.dart';

// The words of a new device's setup, as the desktop's say them (its en.json), but the QR's line: a phone shows it here.
String get setupTitle => deviceL10n.e2eSetupTitle;
String get keyHeading => deviceL10n.e2eSetupKeyHeading;
String get recoveryKeyLabel => deviceL10n.e2eRecoveryKey;
String get useRecoveryKey => deviceL10n.e2eRecoveryKeyUse;
String get keyMistyped => deviceL10n.e2eRecoveryKeyMistyped;
String get keyWrong => deviceL10n.e2eRecoveryKeyWrong;
String get setupFailed => deviceL10n.e2eSetupFailed;
String get setupAgain => deviceL10n.e2eSetupAgain;
String get approveHeading => deviceL10n.e2eSetupApproveHeading;
String get approveBegin => deviceL10n.e2eSetupApproveBegin;
String get qrLine => deviceL10n.e2eSetupQrLineMobile;
String get fingerprintLine => deviceL10n.e2eCodeFingerprintLine;
String get codeWaiting => deviceL10n.e2eCodeWaiting;
String get codeLabel => deviceL10n.e2eCodeLabel;
String get codeAccept => deviceL10n.e2eCodeAccept;
String get noApprover => deviceL10n.e2eNoApprover;
String get approvalOver => deviceL10n.e2eApprovalOver;
String get startOverHeading => deviceL10n.e2eSetupStartOverHeading;
String get startOverLine => deviceL10n.e2eStartOverLine;
String get startOverAction => deviceL10n.e2eStartOver;
String get finishSetupText => deviceL10n.e2eNewDeviceFinish;
String get resetFinishText => deviceL10n.e2eResetFinish;

/// What a first list that leaves out devices a new password took off says, by the start of their IDs.
String leavesOut(List<String> devices) => deviceL10n.e2eFirstListLeavesOut(
  devices.length < 2
      ? devices.join()
      : deviceL10n.commonListAnd(devices.take(devices.length - 1).join(', '), devices.last),
);

String fingerprintOf(String fingerprint) => deviceL10n.e2eCodeFingerprint(fingerprint);

/// What a recovery that failed says, by what failed. The user's devices changing meanwhile is the state's word
/// ([EngineState.listChanged]): the device starts again as a new one.
String recoveryProblem(Object error) => switch (error) {
  CoreError(code: 'bad_command', field: 'recovery_key') => keyMistyped,
  CoreError(code: 'decrypt_failed') => keyWrong,
  _ => setupFailed,
};

/// What an approval's step that failed says, by what failed.
String codeProblem(Object error) => switch (error) {
  CoreError(code: 'rule_violation', rule: 'code_mismatch') => Notice.codeMismatch.said,
  CoreError(code: 'not_found', what: 'approver') => noApprover,
  CoreError(code: 'not_found') => approvalOver,
  _ => setupFailed,
};

/// Opens a new device's setup over the app, from the banner's Set up.
Future<void> openDeviceSetup(BuildContext context) => Navigator.of(
  context,
  rootNavigator: true,
).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => DeviceSetupPage(context.repository)));

/// A new device's setup (PLAN-E2E-CLIENTES.md, Task 27; decisions 22, 24 and 47): with the recovery key, with another
/// device of the person's (its QR, which a phone of theirs scans, or a code), or, with neither, by starting over, which
/// says what's lost and asks before anything runs. Its approval's attempt begins as the page opens, and ends as it
/// closes; it goes once the device is set up, or once what's left is starting over's key or its Finish, which the
/// banner and the key's page carry.
class DeviceSetupPage extends StatefulWidget {
  const DeviceSetupPage(this.repository, {super.key});

  final ChatRepository repository;

  @override
  State<DeviceSetupPage> createState() => _DeviceSetupPageState();
}

class _DeviceSetupPageState extends State<DeviceSetupPage> {
  late final ValueListenable<EngineState> _state = widget.repository.encryption;
  DeviceSetupActions get _setup => widget.repository.deviceSetup;

  // An act of the page's that failed, said under its button (review 27's M7).
  var _beginFailed = false;
  var _resetFailed = false;

  @override
  void initState() {
    super.initState();
    _state.addListener(_follow);
    unawaited(_setup.beginApproval().catchError(_failed));
  }

  @override
  void dispose() {
    _state.removeListener(_follow);
    unawaited(_setup.endApproval().catchError(_failed));
    super.dispose();
  }

  void _failed(Object error) => debugPrint("e2e: the setup's attempt: ${error.runtimeType}");

  // Set up, or past what this page does: it goes.
  void _follow() {
    final state = _state.value;
    final way = state.setup?.way;
    if (!mounted || (state.stage == EngineStage.newDevice && way != SetupWay.reset && way != SetupWay.finishing)) {
      return;
    }
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
  }

  Future<void> _begin() async {
    setState(() => _beginFailed = false);
    try {
      await _setup.beginApproval();
    } catch (error) {
      _failed(error);
      if (mounted) setState(() => _beginFailed = true);
    }
  }

  Future<void> _startOver() async {
    final sure = await confirmDestructive(
      context,
      title: startOverAction,
      body: Notice.startOverWarning.said,
      action: startOverAction,
    );
    if (!sure || !mounted) return;
    setState(() => _resetFailed = false);
    try {
      await _setup.resetIdentity();
    } catch (error) {
      debugPrint('e2e: starting over: ${error.runtimeType}');
      if (mounted) setState(() => _resetFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    Widget heading(String text) => Semantics(
      header: true,
      child: Text(text, style: DuvetType.title.copyWith(color: colors.foreground)),
    );
    Widget failed(bool shown) => shown
        ? Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(setupFailed, style: DuvetType.caption.copyWith(color: colors.error)),
            ),
          )
        : const SizedBox.shrink();
    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(
        backgroundColor: colors.background,
        foregroundColor: colors.foreground,
        title: Text(setupTitle, style: DuvetType.title.copyWith(color: colors.foreground)),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Started again as a new device, the user's devices changed while it was being set up (M3).
                  ValueListenableBuilder(
                    valueListenable: _state,
                    builder: (context, state, _) => state.listChanged
                        ? Padding(
                            padding: const EdgeInsets.only(bottom: 24),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(setupAgain, style: DuvetType.body.copyWith(color: colors.foreground)),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  heading(keyHeading),
                  const SizedBox(height: 12),
                  RecoveryKeyField(onRecover: _setup.recover),
                  const SizedBox(height: 32),
                  heading(approveHeading),
                  const SizedBox(height: 12),
                  ValueListenableBuilder(
                    valueListenable: _state,
                    builder: (context, state, _) => switch (state.setup) {
                      final setup? when setup.way == SetupWay.qr || setup.way == SetupWay.code => KeyedSubtree(
                        // Each attempt anew, its code's field empty.
                        key: ValueKey(setup.fingerprint ?? setup.qr),
                        child: ApprovalNew(setup: setup, actions: _setup),
                      ),
                      _ => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          DuvetButton(label: approveBegin, onPressed: () => unawaited(_begin())),
                          failed(_beginFailed),
                        ],
                      ),
                    },
                  ),
                  const SizedBox(height: 32),
                  heading(startOverHeading),
                  const SizedBox(height: 8),
                  Text(startOverLine, style: DuvetType.caption.copyWith(color: colors.mutedForeground)),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: DuvetButton(
                      label: startOverAction,
                      variant: ButtonVariant.destructive,
                      onPressed: () => unawaited(_startOver()),
                    ),
                  ),
                  failed(_resetFailed),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The recovery key's field on a new device (decision 22): what the person types or pastes goes as it is, spaces and
/// dashes too, which the core reads aside, and a mistyped key is the core's word, said here at once. The keyboard
/// keeps nothing of it (no suggestions, corrections, learning or autofill), and it's kept nowhere but here until the
/// engine's recover takes it.
class RecoveryKeyField extends StatefulWidget {
  const RecoveryKeyField({required this.onRecover, super.key});

  final Future<void> Function(String recoveryKey) onRecover;

  @override
  State<RecoveryKeyField> createState() => _RecoveryKeyFieldState();
}

class _RecoveryKeyFieldState extends State<RecoveryKeyField> {
  final _key = TextEditingController();
  var _busy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _key.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _recover() async {
    if (_busy || _key.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await widget.onRecover(_key.text);
    } catch (error) {
      if (mounted) setState(() => _problem = recoveryProblem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      DuvetTextField(
        label: recoveryKeyLabel,
        controller: _key,
        kept: false,
        // What Android's keyboards treat as a password: none learns it.
        keyboardType: TextInputType.visiblePassword,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => unawaited(_recover()),
        error: _problem,
      ),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerRight,
        child: DuvetButton(
          label: useRecoveryKey,
          variant: ButtonVariant.primary,
          busy: _busy,
          onPressed: _key.text.trim().isEmpty ? null : () => unawaited(_recover()),
        ),
      ),
    ],
  );
}

/// A new device approved by another device of the person's (decision 24): its QR, which a phone of theirs scans, or,
/// with «Use a code instead», the fingerprint of what it asks, which the approving device shows too, then, once that
/// device offered, an empty field for the six digits it shows: the person types them, and the core compares them with
/// its own, which nothing shows. Mounted anew for each attempt.
class ApprovalNew extends StatefulWidget {
  const ApprovalNew({required this.setup, required this.actions, super.key});

  final DeviceSetup setup;
  final DeviceSetupActions actions;

  @override
  State<ApprovalNew> createState() => _ApprovalNewState();
}

final _sixDigits = RegExp(r'^\d{6}$');

class _ApprovalNewState extends State<ApprovalNew> {
  final _code = TextEditingController();
  var _busy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _code.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await work();
    } catch (error) {
      if (mounted) setState(() => _problem = codeProblem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final setup = widget.setup;
    final line = DuvetType.caption.copyWith(color: colors.mutedForeground);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (setup.qr case final qr?) ...[
          Center(child: ApprovalQr(qr)),
          const SizedBox(height: 12),
          Text(qrLine, textAlign: TextAlign.center, style: line),
          // What a phone that scans it shows, for the person to compare (mobile#363).
          if (qrFingerprint(qr) case final fingerprint?) ...[
            const SizedBox(height: 12),
            Text(
              fingerprintOf(fingerprint),
              textAlign: TextAlign.center,
              style: DuvetType.code.copyWith(fontSize: 16, letterSpacing: 1, color: colors.foreground),
            ),
            const SizedBox(height: 4),
            Text(fingerprintLine, textAlign: TextAlign.center, style: line),
          ],
          const SizedBox(height: 8),
          Center(
            child: TextAction(
              label: Notice.useCode.said,
              onPressed: _busy ? null : () => unawaited(_run(widget.actions.useCode)),
            ),
          ),
        ] else ...[
          Text(
            fingerprintOf(setup.fingerprint ?? ''),
            textAlign: TextAlign.center,
            style: DuvetType.code.copyWith(fontSize: 16, letterSpacing: 1, color: colors.foreground),
          ),
          const SizedBox(height: 4),
          Text(fingerprintLine, textAlign: TextAlign.center, style: line),
          const SizedBox(height: 16),
          if (setup.accepted)
            Semantics(
              liveRegion: true,
              child: Text(Notice.codeAccepted.said, style: DuvetType.body.copyWith(color: colors.foreground)),
            )
          else if (setup.offered) ...[
            DuvetTextField(
              label: codeLabel,
              controller: _code,
              kept: false,
              keyboardType: TextInputType.number,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              helper: Notice.approvalCodeHint.said,
              onSubmitted: (code) =>
                  _sixDigits.hasMatch(code) ? unawaited(_run(() => widget.actions.acceptCode(code))) : null,
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: DuvetButton(
                label: codeAccept,
                variant: ButtonVariant.primary,
                busy: _busy,
                onPressed: _sixDigits.hasMatch(_code.text)
                    ? () => unawaited(_run(() => widget.actions.acceptCode(_code.text)))
                    : null,
              ),
            ),
          ] else
            Semantics(
              liveRegion: true,
              child: Text(codeWaiting, textAlign: TextAlign.center, style: line),
            ),
        ],
        if (_problem case final problem?) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              problem,
              textAlign: TextAlign.center,
              style: DuvetType.caption.copyWith(color: colors.error),
            ),
          ),
        ],
      ],
    );
  }
}
