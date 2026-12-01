import 'package:duvet_client/duvet.dart' show DuvetApiException, DuvetAuthException;
import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import 'account.dart';
import 'data/scope.dart';
import 'theme.dart';
import 'widgets/chrome.dart';
import 'widgets/duvet_mascot.dart';
import 'widgets/rows.dart';
import 'l10n/l10n.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = context.l10n;
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = l10n.authEnterEmailAndPassword);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    try {
      await context.repository.logIn(email, password);
      // Signed in: the app replaces Welcome underneath; this form goes too.
      navigator.popUntil((r) => r.isFirst);
    } on DuvetAuthException {
      _fail(l10n.authSignInMismatch);
    } on DuvetApiException catch (e) {
      _fail(e.statusCode == 429 ? l10n.authSignInTooManyTries : l10n.authSignInFailedStatus(e.statusCode));
    } on Exception {
      _fail(l10n.errorCantReachDuvet);
    }
  }

  void _fail(String message) {
    if (mounted) {
      setState(() {
        _busy = false;
        _error = message;
      });
    }
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  // The two forms take each other's place, so Back always lands on Welcome.
  void _swap(Widget page) => Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Scaffold(
      backgroundColor: colors.background,
      body: Stack(
        children: [
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Center(child: DuvetMascot(MascotState.hello, size: 120, excludeFromSemantics: true)),
                        const SizedBox(height: 16),
                        Semantics(
                          header: true,
                          child: Text(
                            context.l10n.authSignInToDuvet,
                            textAlign: TextAlign.center,
                            style: DuvetType.largeTitle.copyWith(color: colors.foreground),
                          ),
                        ),
                        const SizedBox(height: 32),
                        DuvetTextField(
                          label: context.l10n.authEmailLabel,
                          controller: _email,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.email],
                        ),
                        const SizedBox(height: 16),
                        DuvetTextField(
                          label: context.l10n.authPasswordLabel,
                          controller: _password,
                          obscure: true,
                          textInputAction: TextInputAction.done,
                          autofillHints: const [AutofillHints.password],
                          onSubmitted: (_) => _submit(),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextAction(
                            label: context.l10n.authForgotLink,
                            onPressed: () => _push(const ForgotPasswordScreen()),
                          ),
                        ),
                        if (_error case final error?) ...[
                          const SizedBox(height: 8),
                          Semantics(
                            liveRegion: true,
                            child: Text(error, style: DuvetType.caption.copyWith(color: colors.error)),
                          ),
                        ],
                        const SizedBox(height: 16),
                        DuvetButton(
                          label: context.l10n.authSignIn,
                          variant: ButtonVariant.primary,
                          expand: true,
                          busy: _busy,
                          onPressed: _submit,
                        ),
                        const SizedBox(height: 16),
                        Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              context.l10n.authSignInNew,
                              style: DuvetType.snippet.copyWith(color: colors.mutedForeground),
                            ),
                            TextAction(
                              label: context.l10n.authSignInCreateAccount,
                              onPressed: () => _swap(const SignUpScreen()),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Opened from Welcome: the way back to it.
          if (Navigator.of(context).canPop())
            Positioned(
              top: MediaQuery.paddingOf(context).top + 6,
              left: 8,
              child: IconAction(
                icon: FLucideIcons.chevronLeft,
                label: context.l10n.commonBack,
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
        ],
      ),
    );
  }
}
