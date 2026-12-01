import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:duvet_client/duvet.dart' show maxBioLength, maxStatusTextLength;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:forui/forui.dart';
import 'package:image_picker/image_picker.dart';

import 'data/appearance.dart';
import 'data/images.dart';
import 'data/launcher_icon.dart';
import 'data/links.dart';
import 'data/models.dart';
import 'data/repository.dart' show ChatRepository;
import 'data/scope.dart';
import 'developer.dart' show DeveloperPage, TeamPage;
import 'encryption/devices.dart' show DevicesPage, signOut;
import 'login.dart';
import 'people.dart';
import 'sounds_settings.dart';
import 'space_admin.dart'
    show
        AdminPage,
        AdminPanel,
        BucketFormPage,
        SpaceSettingsPage,
        adminToast,
        adminTry,
        avatarSide,
        confirmDestructive,
        saveBannerImage,
        saveSquareImage;
import 'storage.dart';
import 'tabs.dart' show LiveIndicator;
import 'shell.dart';
import 'theme.dart';
import 'widgets/avatar.dart';
import 'widgets/chrome.dart';
import 'widgets/code_highlight.dart';
import 'widgets/custom_status.dart';
import 'widgets/depth.dart' show FocusTarget;
import 'widgets/emoji_picker.dart';
import 'widgets/ghost_art.dart';
import 'widgets/glass.dart';
import 'widgets/picture_edit.dart';
import 'widgets/rows.dart';
import 'widgets/sheets.dart' show LoadingSkeleton, placeholderNames;
import 'widgets/unsaved_changes.dart';
import 'l10n/l10n.dart';

void _toast(BuildContext context, String text) {
  if (context.mounted) showFToast(context: context, title: Text(text), duration: const Duration(seconds: 3));
}

/// A form screen: a back chevron (or none), the large title and its line,
/// the fields, then its one Primary action at the bottom.
class _FormPage extends StatelessWidget {
  final String title;
  final String? lead;
  final List<Widget> children;
  final Widget? action;
  final List<Widget> after;
  const _FormPage({required this.title, required this.children, this.lead, this.action, this.after = const []});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: colors.background,
      body: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              padding: EdgeInsets.fromLTRB(24, padding.top + DuvetTokens.sizeTopBar, 24, padding.bottom + 24),
              children: [
                Semantics(
                  header: true,
                  child: Text(title, style: DuvetType.largeTitle.copyWith(color: colors.foreground)),
                ),
                if (lead != null) ...[
                  const SizedBox(height: 8),
                  Text(lead!, style: DuvetType.snippet.copyWith(color: colors.mutedForeground)),
                ],
                const SizedBox(height: 32),
                ...children,
                if (action != null) ...[const SizedBox(height: 32), action!],
                ...after,
              ],
            ),
          ),
          Positioned(
            top: padding.top + 6,
            left: 8,
            child: IconAction(
              icon: FLucideIcons.chevronLeft,
              label: context.l10n.commonBack,
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    ).readable;
  }
}

String? _error(Object e) => e.toString().contains('409')
    ? deviceL10n.authTaken
    : e.toString().contains('400')
    ? deviceL10n.authCheckTyped
    : deviceL10n.errorCantReachDuvet;

// -----------------------------------------------------------------------------
// Sign up
// -----------------------------------------------------------------------------

/// What a password field says of a password over the API's 72 bytes, the most bcrypt reads.
String get _passwordTooLong => deviceL10n.authPasswordTooLong;

/// How strong a password is, 0 to 4, and what would make it stronger.
({int score, String hint}) passwordStrength(String p) {
  if (p.isEmpty) return (score: 0, hint: deviceL10n.authPasswordAtLeast8);
  var score = 0;
  if (p.length >= 8) score++;
  if (p.length >= 12) score++;
  if (RegExp(r'[a-z]').hasMatch(p) && RegExp(r'[A-Z]').hasMatch(p) || RegExp(r'\d').hasMatch(p)) score++;
  if (RegExp(r'[^A-Za-z0-9]').hasMatch(p)) score++;
  score = math.min(score, 4);
  final hint = switch (score) {
    _ when p.length < 8 => deviceL10n.authPasswordTooShort,
    4 => deviceL10n.authPasswordStrong,
    3 => deviceL10n.authPasswordGood,
    _ => deviceL10n.authPasswordFair,
  };
  return (score: score, hint: hint);
}

class SignUpScreen extends StatefulWidget {
  const SignUpScreen({super.key});

  @override
  State<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  final _alias = TextEditingController();
  final _username = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _show = false;
  bool _terms = false;
  bool _busy = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    for (final c in [_alias, _username, _email, _password, _confirm]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_alias, _username, _email, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  // The API's rules: a username trimmed, not empty, of 32 characters at most
  // (code points, as its column counts them), as the display name; a
  // password of 8 to 72 bytes, as bcrypt takes it.
  String get _name => _username.text.trim();
  int get _nameLength => _name.runes.length;
  int get _aliasLength => _alias.text.trim().runes.length;
  int get _passwordBytes => utf8.encode(_password.text).length;
  bool get _validEmail => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_email.text.trim());
  bool get _matches => _confirm.text == _password.text;

  Future<void> _create() async {
    final navigator = Navigator.of(context);
    final alias = _alias.text.trim();
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await context.repository.signUp(
        username: _name,
        email: _email.text.trim(),
        password: _password.text,
        alias: alias.isEmpty ? null : alias,
      );
      // Signed in: the app shows; the verify screen goes over it.
      navigator.popUntil((r) => r.isFirst);
      unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => VerifyEmailPage(email: _email.text.trim()))));
    } catch (e) {
      if (mounted) setState(() => _failure = e is ActionFailed ? e.message : _error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // As the desktop's.
  void _showTerms() => showGlassDialogSheet<void>(
    context,
    label: context.l10n.authTermsTitle,
    builder: (context) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.l10n.authTermsTitle, style: DuvetType.title.copyWith(color: context.theme.colors.foreground)),
          const SizedBox(height: 12),
          Text(
            context.l10n.authTermsText,
            style: DuvetType.snippet.copyWith(color: context.theme.colors.mutedForeground),
          ),
          const SizedBox(height: 24),
          DuvetButton(label: context.l10n.commonClose, expand: true, onPressed: () => Navigator.of(context).pop()),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final strength = passwordStrength(_password.text);
    final ready =
        _name.isNotEmpty &&
        _nameLength <= maxUsernameLength &&
        _aliasLength <= maxDisplayNameLength &&
        _validEmail &&
        _password.text.length >= 8 &&
        _passwordBytes <= 72 &&
        _matches &&
        _terms;
    void toggleTerms() => setState(() => _terms = !_terms);
    return _FormPage(
      title: context.l10n.authSignUpTitle,
      lead: context.l10n.authSignUpLead,
      action: DuvetButton(
        label: context.l10n.authCreateAccount,
        variant: ButtonVariant.primary,
        expand: true,
        busy: _busy,
        onPressed: ready ? _create : null,
      ),
      after: [
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(context.l10n.authSignUpHaveAccount, style: DuvetType.snippet.copyWith(color: colors.mutedForeground)),
            TextAction(
              label: context.l10n.authSignIn,
              onPressed: () =>
                  Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => const LoginScreen())),
            ),
          ],
        ),
      ],
      children: [
        DuvetTextField(
          label: context.l10n.authDisplayNameLabel,
          controller: _alias,
          autofocus: true,
          autofillHints: const [AutofillHints.name],
          textInputAction: TextInputAction.next,
          error: _aliasLength > maxDisplayNameLength
              ? context.l10n.commonTooLong(_aliasLength, maxDisplayNameLength)
              : null,
        ),
        const SizedBox(height: 16),
        DuvetTextField(
          label: context.l10n.authUsernameLabel,
          controller: _username,
          autofillHints: const [AutofillHints.newUsername],
          textInputAction: TextInputAction.next,
          helper: context.l10n.authUsernameHelper,
          error: _nameLength > maxUsernameLength ? context.l10n.commonTooLong(_nameLength, maxUsernameLength) : null,
        ),
        const SizedBox(height: 16),
        DuvetTextField(
          label: context.l10n.authEmailLabel,
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          textInputAction: TextInputAction.next,
          error: _email.text.isNotEmpty && !_validEmail ? context.l10n.authNotAnEmail : null,
        ),
        const SizedBox(height: 16),
        DuvetTextField(
          label: context.l10n.authPasswordLabel,
          controller: _password,
          obscure: !_show,
          autofillHints: const [AutofillHints.newPassword],
          textInputAction: TextInputAction.next,
          error: _passwordBytes > 72 ? _passwordTooLong : null,
          trailing: IconAction(
            icon: _show ? FLucideIcons.eyeOff : FLucideIcons.eye,
            label: _show ? context.l10n.authPasswordHide : context.l10n.authPasswordShow,
            color: colors.mutedForeground,
            onPressed: () => setState(() => _show = !_show),
          ),
        ),
        const SizedBox(height: 8),
        // Strength in four segments, `ink` filled: never red or green.
        Semantics(
          label: context.l10n.authPasswordStrength(strength.score),
          excludeSemantics: true,
          child: Row(
            children: [
              for (var i = 0; i < 4; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                Expanded(
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: i < strength.score ? colors.foreground : colors.secondary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(strength.hint, style: DuvetType.caption.copyWith(color: colors.mutedForeground)),
        const SizedBox(height: 16),
        DuvetTextField(
          label: context.l10n.authConfirmPasswordLabel,
          controller: _confirm,
          obscure: !_show,
          autofillHints: const [AutofillHints.newPassword],
          error: _confirm.text.isNotEmpty && !_matches ? context.l10n.authPasswordsDontMatch : null,
        ),
        const SizedBox(height: 16),
        // Wraps on a narrow screen or at a large text size: the link goes under the box.
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              container: true,
              checked: _terms,
              label: context.l10n.authAgreeToTerms,
              excludeSemantics: true,
              onTap: toggleTerms,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: toggleTerms,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SquareCheck(checked: _terms),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          context.l10n.authAgreeToThe,
                          style: DuvetType.body.copyWith(color: colors.foreground),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            TextAction(label: context.l10n.authTermsTitle, onPressed: _showTerms),
          ],
        ),
        if (_failure != null) ...[
          const SizedBox(height: 16),
          Semantics(
            liveRegion: true,
            child: Text(_failure!, style: DuvetType.caption.copyWith(color: colors.destructive)),
          ),
        ],
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Verify email
// -----------------------------------------------------------------------------

/// Verifies with a link's token: from a tapped link, or pasted.
Future<void> verifyFromLink(BuildContext context, String token) async {
  try {
    await context.repository.verifyEmail(token);
    if (context.mounted) _toast(context, context.l10n.authEmailVerified);
  } catch (_) {
    if (context.mounted) _toast(context, context.l10n.authLinkExpired);
  }
}

/// Check your email: the link goes to [email]; resend it after a minute, or
/// paste the link here.
class VerifyEmailPage extends StatefulWidget {
  final String? email;
  const VerifyEmailPage({this.email, super.key});

  @override
  State<VerifyEmailPage> createState() => _VerifyEmailPageState();
}

class _VerifyEmailPageState extends State<VerifyEmailPage> {
  static const _wait = 60;
  final _link = TextEditingController();
  Timer? _timer;
  int _left = _wait;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _tick();
  }

  void _tick() {
    _timer?.cancel();
    _left = _wait;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _left--);
      if (_left <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _link.dispose();
    super.dispose();
  }

  Future<void> _resend() async {
    try {
      await context.repository.sendVerificationEmail();
      setState(_tick);
      if (mounted) _toast(context, context.l10n.authSentAgain);
    } catch (_) {
      if (mounted) _toast(context, context.l10n.authSendFailed);
    }
  }

  Future<void> _verify() async {
    final token = switch (parseDeepLink(_link.text.trim())) {
      OpenVerify(:final token) => token,
      _ => _link.text.trim().contains('/') ? null : _link.text.trim(),
    };
    if (token == null || token.isEmpty) {
      setState(() => _failure = context.l10n.authNotAVerificationLink);
      return;
    }
    final navigator = Navigator.of(context);
    try {
      await context.repository.verifyEmail(token);
      navigator.pop();
    } catch (_) {
      if (mounted) setState(() => _failure = context.l10n.authLinkExpired);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    return ValueListenableBuilder(
      valueListenable: context.repository.profile,
      builder: (context, profile, _) {
        if (profile?.emailVerified == true) {
          return _FormPage(
            title: context.l10n.authVerifyDoneTitle,
            lead: context.l10n.authAllSet,
            action: DuvetButton(
              label: context.l10n.commonDone,
              variant: ButtonVariant.primary,
              expand: true,
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            children: const [],
          );
        }
        return _FormPage(
          title: context.l10n.authCheckEmail,
          lead: widget.email == null ? context.l10n.authSentLink : context.l10n.authSentLinkTo(widget.email!),
          action: DuvetButton(
            label: _left > 0
                ? context.l10n.authResendIn('0:${_left.toString().padLeft(2, '0')}')
                : context.l10n.authResend,
            expand: true,
            onPressed: _left > 0 ? null : _resend,
          ),
          after: [
            const SizedBox(height: 8),
            Center(
              child: TextAction(
                label: context.l10n.e2eRecoveryLater,
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
          ],
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(DuvetTokens.radiusButton),
                boxShadow: tokens.shadowRaised,
              ),
              child: Icon(FLucideIcons.mail, size: 28, color: colors.foreground),
            ),
            const SizedBox(height: 24),
            DuvetTextField(
              label: context.l10n.authOrPasteLink,
              controller: _link,
              keyboardType: TextInputType.url,
              error: _failure,
              onSubmitted: (_) => _verify(),
              trailing: TextAction(label: context.l10n.authVerify, onPressed: _verify),
            ),
          ],
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// Passwords and email
// -----------------------------------------------------------------------------

/// Reset your password: an email gets a link.
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _email = TextEditingController();
  bool _busy = false;
  String? _sent;
  String? _failure;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final email = _email.text.trim();
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await context.repository.forgotPassword(email);
      if (mounted) setState(() => _sent = email);
    } catch (_) {
      if (mounted) setState(() => _failure = context.l10n.authLinkSendFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    return _FormPage(
      title: context.l10n.authResetTitle,
      lead: context.l10n.authResetLead,
      action: _sent != null
          ? null
          : DuvetButton(
              label: context.l10n.authSendResetLink,
              variant: ButtonVariant.primary,
              expand: true,
              busy: _busy,
              onPressed: _send,
            ),
      children: [
        DuvetTextField(
          label: context.l10n.authEmailLabel,
          controller: _email,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          error: _failure,
          onSubmitted: (_) => _send(),
        ),
        if (_sent case final email?) ...[
          const SizedBox(height: 32),
          Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(DuvetTokens.radiusCard),
                boxShadow: tokens.shadowRest,
              ),
              child: Row(
                children: [
                  Icon(FLucideIcons.mailCheck, color: colors.foreground),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(context.l10n.authLinkSent, style: DuvetType.rowTitle.copyWith(color: colors.foreground)),
                        Text(
                          context.l10n.authCheckInbox(email),
                          style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// A new password, from the emailed link.
class ResetPasswordPage extends StatefulWidget {
  final String token;
  const ResetPasswordPage({required this.token, super.key});

  @override
  State<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends State<ResetPasswordPage> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _password.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  // As sign-up: 8 to 72 bytes, as the API takes a password.
  int get _passwordBytes => utf8.encode(_password.text).length;

  Future<void> _save() async {
    final navigator = Navigator.of(context);
    setState(() {
      _busy = true;
      _failure = null;
    });
    final l10n = context.l10n;
    try {
      await context.repository.resetPassword(widget.token, _password.text);
      if (mounted) _toast(context, l10n.authPasswordChanged);
      navigator.pop();
    } catch (e) {
      // A password the API refuses (one of the most common, say) says why, and the link takes another.
      final failure = e is ActionFailed ? e.message : l10n.authLinkExpired;
      if (mounted) setState(() => _failure = failure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strength = passwordStrength(_password.text);
    return _FormPage(
      title: context.l10n.authChooseNewPassword,
      action: DuvetButton(
        label: context.l10n.authSavePassword,
        variant: ButtonVariant.primary,
        expand: true,
        busy: _busy,
        onPressed: _password.text.length >= 8 && _passwordBytes <= 72 ? _save : null,
      ),
      children: [
        DuvetTextField(
          label: context.l10n.authNewPasswordLabel,
          controller: _password,
          obscure: true,
          autofocus: true,
          autofillHints: const [AutofillHints.newPassword],
          helper: strength.hint,
          error: _passwordBytes > 72 ? _passwordTooLong : _failure,
          onChanged: (_) {
            if (_failure != null) setState(() => _failure = null);
          },
        ),
      ],
    );
  }
}

/// Moves the account to the address in the emailed link.
Future<void> changeEmailFromLink(BuildContext context, String token, String email) async {
  try {
    await context.repository.changeEmail(token, email);
    if (context.mounted) _toast(context, context.l10n.authEmailNow(email));
  } catch (_) {
    if (context.mounted) _toast(context, context.l10n.authLinkExpired);
  }
}

class ChangeEmailPage extends StatefulWidget {
  const ChangeEmailPage({super.key});

  @override
  State<ChangeEmailPage> createState() => _ChangeEmailPageState();
}

class _ChangeEmailPageState extends State<ChangeEmailPage> {
  final _email = TextEditingController();
  bool _busy = false;
  String? _sent;
  String? _failure;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      await context.repository.sendChangeEmail(_email.text.trim());
      if (mounted) setState(() => _sent = _email.text.trim());
    } catch (_) {
      if (mounted) setState(() => _failure = context.l10n.authLinkSendFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _FormPage(
    title: context.l10n.authChangeEmail,
    lead: _sent == null ? context.l10n.authChangeEmailLead : context.l10n.authChangeEmailSent(_sent!),
    action: _sent != null
        ? null
        : DuvetButton(
            label: context.l10n.authSendLink,
            variant: ButtonVariant.primary,
            expand: true,
            busy: _busy,
            onPressed: _send,
          ),
    children: [
      if (_sent == null)
        DuvetTextField(
          label: context.l10n.authNewEmail,
          controller: _email,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          error: _failure,
        ),
    ],
  );
}

// -----------------------------------------------------------------------------
// Edit profile
// -----------------------------------------------------------------------------

/// Picks a picture for the profile as it is: recompressed, Android's picker
/// would make a GIF a still image. Tests swap in their own.
Future<String?> Function() pickProfilePicture = () async =>
    (await ImagePicker().pickImage(source: ImageSource.gallery))?.path;

/// My account, as the desktop's section: the profile as others see it, then
/// its fields.
class EditProfilePage extends StatefulWidget {
  const EditProfilePage({super.key});

  @override
  State<EditProfilePage> createState() => _EditProfilePageState();
}

/// The longest display name the API takes, in characters.
const maxDisplayNameLength = 32;

/// The longest username the API takes, counted the same way.
const maxUsernameLength = 32;

class _EditProfilePageState extends State<EditProfilePage> {
  late final TextEditingController _alias;
  late final TextEditingController _bio;
  late final TextEditingController _username;
  bool _fieldsMade = false;
  bool _saving = false;

  // The pictures picked and cropped, in files: they go up on Save, and
  // Cancel drops them. Or [_removeAvatar] and [_removeBanner] to take the
  // ones there away.
  String? _avatar;
  String? _banner;
  bool _removeAvatar = false, _removeBanner = false;
  final _upload = ValueNotifier<double?>(null);

  /// The bio's length as the API counts it: code points, so an emoji is one.
  int get _bioLength => _bio.text.trim().runes.length;
  bool get _bioTooLong => _bioLength > maxBioLength;

  /// The display name's, counted the same way.
  int get _aliasLength => _alias.text.trim().runes.length;
  bool get _aliasTooLong => _aliasLength > maxDisplayNameLength;

  /// The username as the API takes it: trimmed; empty keeps the one there.
  String get _name => _username.text.trim();
  int get _nameLength => _name.runes.length;
  bool get _nameTooLong => _nameLength > maxUsernameLength;
  bool _renamed(Profile profile) => _name.isNotEmpty && _name != profile.username;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Once: this runs again whenever the padding the page reads changes, as
    // when the keyboard opens.
    if (_fieldsMade) return;
    _fieldsMade = true;
    final profile = context.repository.profile.value;
    _alias = TextEditingController(text: profile?.alias ?? '')..addListener(() => setState(() {}));
    _bio = TextEditingController(text: profile?.bio ?? '')..addListener(() => setState(() {}));
    _username = TextEditingController(text: profile?.username ?? '')..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _alias.dispose();
    _bio.dispose();
    _username.dispose();
    _upload.dispose();
    super.dispose();
  }

  // Left mid-upload, the page is gone, and its note with it.
  void _progress(double p) {
    if (mounted) _upload.value = p;
  }

  /// The photo's or the banner's sheet: a new one, or none.
  Future<void> _edit(ProfileImage kind, {required bool has}) async {
    final avatar = kind == ProfileImage.avatar;
    final choice = await showPictureSheet(
      context,
      title: avatar ? context.l10n.settingsProfilePhoto : context.l10n.spaceOverviewBanner,
      remove: has ? (avatar ? context.l10n.settingsRemoveProfilePhoto : context.l10n.devRemoveBanner) : null,
    );
    if (choice == null || !mounted) return;
    if (choice != PictureChoice.remove) return _change(kind, camera: choice == PictureChoice.take);
    final profile = context.repository.profile.value;
    setState(() {
      if (avatar) {
        _avatar = null;
        _removeAvatar = profile?.avatarUrl != null;
      } else {
        _banner = null;
        _removeBanner = profile?.bannerUrl != null;
      }
    });
  }

  Future<void> _change(ProfileImage kind, {bool camera = false}) async {
    final path = await (camera ? takePhoto() : pickProfilePicture());
    if (path == null || !mounted) return;
    final crop = await Navigator.of(context).push<CropRect>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CropPage(path: path, aspect: kind == ProfileImage.avatar ? 1 : bannerAspect),
      ),
    );
    if (crop == null || !mounted) return;
    // Cropped here: the API stores what it's sent, whole.
    final String cropped;
    try {
      cropped = kind == ProfileImage.avatar
          ? await saveSquareImage(path, crop, avatarSide)
          : await saveBannerImage(path, crop);
    } catch (e) {
      debugPrint('profile picture: $e');
      if (mounted) _toast(context, context.l10n.mediaPictureReadFailed);
      return;
    }
    if (!mounted) return;
    setState(() {
      if (kind == ProfileImage.avatar) {
        _avatar = cropped;
        _removeAvatar = false;
      } else {
        _banner = cropped;
        _removeBanner = false;
      }
    });
  }

  Future<void> _save() async {
    final navigator = Navigator.of(context);
    final repository = context.repository;
    // The bio goes only when it changed: left out, it stays.
    final bio = _bio.text.trim();
    final changed = bio != (repository.profile.value?.bio ?? '').trim();
    final renamed = _renamed(repository.profile.value!);
    setState(() => _saving = true);
    final l10n = context.l10n;
    var failure = l10n.settingsProfileSaveFailed;
    try {
      // The pictures first, removals then uploads. Each one done is done
      // with, should what follows fail and Save be pressed again.
      if (_removeAvatar) {
        failure = l10n.settingsPhotoRemoveFailed;
        await repository.removeProfileImage(ProfileImage.avatar);
        _removeAvatar = false;
      }
      if (_removeBanner) {
        failure = l10n.settingsBannerRemoveFailed;
        await repository.removeProfileImage(ProfileImage.banner);
        _removeBanner = false;
      }
      if (_avatar case final path?) {
        failure = l10n.settingsPhotoChangeFailed;
        await repository.uploadProfileImage(ProfileImage.avatar, path, onProgress: _progress);
        _avatar = null;
      }
      if (_banner case final path?) {
        failure = l10n.settingsBannerChangeFailed;
        await repository.uploadProfileImage(ProfileImage.banner, path, onProgress: _progress);
        _banner = null;
      }
      failure = l10n.settingsProfileSaveFailed;
      await repository.updateProfile(alias: _alias.text, bio: changed ? bio : null, username: renamed ? _name : null);
      // Cancelled meanwhile: the page is gone, and the route under it stays.
      if (mounted) navigator.pop();
    } catch (e) {
      if (mounted) _toast(context, e is ActionFailed ? e.message : failure);
    } finally {
      if (mounted) {
        _upload.value = null;
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = context.repository.profile.value;
    final colors = context.theme.colors;
    final tokens = context.duvet;
    final padding = MediaQuery.paddingOf(context);
    if (profile == null) return const SizedBox.shrink();
    // The design's 120: a 5:2 banner shows by its middle.
    const bannerHeight = 120.0;
    // What the pictures will be once saved: the new ones, none, or as they are.
    final avatarNow = _removeAvatar ? null : profile.avatarUrl;
    final bannerNow = _removeBanner ? null : profile.bannerUrl;
    final banner = _banner ?? bannerNow;
    final hasAvatar = _avatar != null || avatarNow != null;
    final alias = _alias.text.trim();
    final username = _name.isEmpty ? profile.username : _name;
    final dirty =
        _renamed(profile) ||
        _avatar != null ||
        _banner != null ||
        _removeAvatar ||
        _removeBanner ||
        alias != (profile.alias ?? '').trim() ||
        _bio.text.trim() != (profile.bio ?? '').trim();
    return UnsavedChanges(
      dirty: dirty,
      child: Scaffold(
        backgroundColor: colors.background,
        body: Stack(
          children: [
            Positioned.fill(
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, GlassTopBar.heightOf(context) + 8, 16, padding.bottom + 24),
                children: [
                  // The profile as it will show: banner, photo and names.
                  Container(
                    height: bannerHeight + 64,
                    decoration: BoxDecoration(
                      color: colors.card,
                      borderRadius: BorderRadius.circular(DuvetTokens.radiusCard),
                      boxShadow: tokens.shadowRest,
                    ),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: bannerHeight,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.secondary,
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(DuvetTokens.radiusCard)),
                              image: switch (banner) {
                                final b? => DecorationImage(
                                  image: b.startsWith('http') ? cachedImage(b) : FileImage(File(b)),
                                  fit: BoxFit.cover,
                                ),
                                null => null,
                              },
                            ),
                          ),
                        ),
                        Positioned(
                          right: 12,
                          top: bannerHeight - 12 - 48,
                          child: Semantics(
                            container: true,
                            button: true,
                            label: context.l10n.peopleProfileChangeBanner,
                            excludeSemantics: true,
                            onTap: () => _edit(ProfileImage.banner, has: banner != null),
                            child: FocusTarget(
                              onPressed: () => _edit(ProfileImage.banner, has: banner != null),
                              child: GestureDetector(
                                onTap: () => _edit(ProfileImage.banner, has: banner != null),
                                child: GlassSurface(
                                  borderRadius: BorderRadius.circular(DuvetTokens.radiusButton),
                                  // A whole touch target, taller with large text.
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(minHeight: 48),
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(12, 0, 16, 0),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(FLucideIcons.image, size: 24, color: colors.foreground),
                                          const SizedBox(width: 8),
                                          Text(
                                            context.l10n.spaceOverviewBanner,
                                            style: DuvetType.label.copyWith(color: colors.foreground),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 16,
                          top: bannerHeight - 48,
                          child: Semantics(
                            container: true,
                            button: true,
                            label: context.l10n.settingsChangeProfilePhoto,
                            excludeSemantics: true,
                            onTap: () => _edit(ProfileImage.avatar, has: hasAvatar),
                            child: FocusTarget(
                              onPressed: () => _edit(ProfileImage.avatar, has: hasAvatar),
                              child: GestureDetector(
                                onTap: () => _edit(ProfileImage.avatar, has: hasAvatar),
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    DecoratedBox(
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(color: colors.card, width: 4),
                                      ),
                                      child: _avatar != null
                                          ? ClipOval(
                                              child: Image.file(
                                                File(_avatar!),
                                                width: 88,
                                                height: 88,
                                                fit: BoxFit.cover,
                                              ),
                                            )
                                          : UserAvatar(name: profile.displayName, url: avatarNow, size: 88),
                                    ),
                                    Positioned(
                                      right: -8,
                                      bottom: -8,
                                      child: Container(
                                        width: 40,
                                        height: 40,
                                        decoration: BoxDecoration(
                                          color: colors.card,
                                          borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
                                          boxShadow: tokens.shadowControl,
                                        ),
                                        child: Icon(FLucideIcons.camera, size: 24, color: colors.foreground),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 128,
                          right: 16,
                          top: bannerHeight + 8,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                alias.isEmpty ? username : alias,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: DuvetType.label.copyWith(color: colors.foreground),
                              ),
                              Text(
                                '@$username',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Text(
                      context.l10n.settingsPhotoBannerNote,
                      style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                    ),
                  ),
                  UploadNote(_upload),
                  // The desktop's group, under the card.
                  Overline(context.l10n.settingsProfile),
                  // At most 32 characters, as the API takes; empty, the username shows.
                  DuvetTextField(
                    label: context.l10n.settingsDisplayName,
                    controller: _alias,
                    hint: username,
                    error: _aliasTooLong ? context.l10n.commonTooLong(_aliasLength, maxDisplayNameLength) : null,
                  ),
                  const SizedBox(height: 16),
                  // As the desktop's About Me: up to 190 characters, an emoji
                  // counting as one; empty clears it.
                  DuvetTextField(
                    label: context.l10n.settingsBioLabel,
                    controller: _bio,
                    hint: context.l10n.settingsBioPlaceholder,
                    maxLines: 4,
                    helper: context.l10n.commonCharsOf(_bioLength, maxBioLength),
                    error: _bioTooLong ? context.l10n.commonTooLong(_bioLength, maxBioLength) : null,
                  ),
                  const SizedBox(height: 16),
                  // As the API takes it, and only that: 32 characters at most,
                  // trimmed; empty keeps the one there.
                  DuvetTextField(
                    label: context.l10n.authUsernameLabel,
                    controller: _username,
                    hint: profile.username,
                    autofillHints: const [AutofillHints.newUsername],
                    helper: context.l10n.authUsernameHelper,
                    error: _nameTooLong ? context.l10n.commonTooLong(_nameLength, maxUsernameLength) : null,
                  ),
                  // Apart, at the foot of the account, as the desktop's (#291).
                  const SizedBox(height: 32),
                  AdminPanel(
                    children: [
                      GlassRow(
                        icon: FLucideIcons.trash2,
                        label: context.l10n.settingsDeleteAccount,
                        destructive: true,
                        onPressed: () => showGlassDialogSheet<void>(
                          context,
                          label: context.l10n.settingsDeleteAccountQuestion,
                          builder: (_) => const _DeleteAccountSheet(),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                title: Text(context.l10n.settingsSectionAccount),
                leading: TextAction(
                  label: context.l10n.commonCancel,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                actions: [
                  TextAction(
                    label: context.l10n.commonSave,
                    onPressed: _saving || !dirty || _bioTooLong || _aliasTooLong || _nameTooLong ? null : _save,
                  ),
                ],
              ),
            ),
          ],
        ),
      ).readable,
    );
  }
}

/// Delete account (#291): what goes and what stays, then the password. The Spaces and teams the account still owns
/// show, each opening where it's handed on or deleted; once it's deleted, the welcome screen, nothing of the account
/// left over it.
class _DeleteAccountSheet extends StatefulWidget {
  const _DeleteAccountSheet();

  @override
  State<_DeleteAccountSheet> createState() => _DeleteAccountSheetState();
}

class _DeleteAccountSheetState extends State<_DeleteAccountSheet> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _failure;
  AccountOwnsPlaces? _owned;

  @override
  void initState() {
    super.initState();
    _password.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  // As sign-up and a reset take a password: 72 bytes at most.
  bool get _tooLong => utf8.encode(_password.text).length > 72;

  Future<void> _delete() async {
    final navigator = Navigator.of(context);
    setState(() {
      _busy = true;
      _failure = null;
    });
    final l10n = context.l10n;
    try {
      await context.repository.deleteAccount(_password.text);
      navigator.popUntil((route) => route.isFirst);
    } on AccountOwnsPlaces catch (owned) {
      if (mounted) setState(() => _owned = owned);
    } catch (e) {
      final failure = e is ActionFailed ? e.message : l10n.settingsDeleteAccountFailed;
      if (mounted) setState(() => _failure = failure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _open(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final me = context.repository.profile.value?.id ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.l10n.settingsDeleteAccountQuestion, style: DuvetType.title.copyWith(color: colors.foreground)),
          const SizedBox(height: 12),
          Text(
            context.l10n.settingsDeleteAccountBody,
            style: DuvetType.snippet.copyWith(color: colors.mutedForeground),
          ),
          if (_owned case final owned?) ...[
            const SizedBox(height: 16),
            Text(context.l10n.settingsHandOnFirst, style: DuvetType.label.copyWith(color: colors.foreground)),
            const SizedBox(height: 8),
            AdminPanel(
              children: [
                for (final s in owned.spaces)
                  GlassRow(
                    icon: FLucideIcons.layoutGrid,
                    label: s.name,
                    detail: context.l10n.shellSpaceFallback,
                    onPressed: () => _open(SpaceSettingsPage(spaceId: s.id)),
                  ),
                for (final t in owned.teams)
                  GlassRow(
                    icon: FLucideIcons.users,
                    label: t.name,
                    detail: context.l10n.settingsTeam,
                    onPressed: () => _open(
                      TeamPage(
                        team: DevTeam(id: t.id, name: t.name, ownerId: me),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          DuvetTextField(
            label: context.l10n.authPasswordLabel,
            controller: _password,
            obscure: true,
            autofillHints: const [AutofillHints.password],
            error: _tooLong ? _passwordTooLong : _failure,
            onChanged: (_) {
              if (_failure != null) setState(() => _failure = null);
            },
          ),
          const SizedBox(height: 24),
          DuvetButton(
            label: context.l10n.settingsDeleteAccount,
            variant: ButtonVariant.destructive,
            expand: true,
            busy: _busy,
            onPressed: _password.text.isEmpty || _tooLong || _busy ? null : _delete,
          ),
          const SizedBox(height: 12),
          DuvetButton(
            label: context.l10n.commonCancel,
            expand: true,
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}

/// Cropping, before an upload: pan and pinch the picture inside the frame;
/// the caller makes the frame's part into the picture that goes up.
class CropPage extends StatefulWidget {
  final String path;

  /// Width over height: 1 for an avatar, [bannerAspect] for a banner.
  final double aspect;

  /// A square frame drawn round, as an avatar shows; an emoji's isn't.
  final bool round;

  /// Said under the frame while the picture is cropped.
  final String? note;
  const CropPage({required this.path, required this.aspect, this.round = true, this.note, super.key});

  @override
  State<CropPage> createState() => _CropPageState();
}

class _CropPageState extends State<CropPage> {
  final _transform = TransformationController();
  Size? _image;
  bool _centered = false;

  @override
  void initState() {
    super.initState();
    // Its size from its header: decoding a frame isn't needed, and a moving
    // GIF's first frame sometimes never came in tests.
    File(widget.path)
        .readAsBytes()
        .then(ui.ImmutableBuffer.fromUint8List)
        .then((buffer) async {
          try {
            final descriptor = await ui.ImageDescriptor.encoded(buffer);
            final size = Size(descriptor.width.toDouble(), descriptor.height.toDouble());
            descriptor.dispose();
            return size;
          } finally {
            buffer.dispose();
          }
        })
        .then(
          (size) {
            if (mounted) setState(() => _image = size);
          },
          onError: (Object e) {
            if (mounted) Navigator.of(context).pop();
          },
        );
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  /// The frame, in the picture's pixels.
  CropRect _crop(Size frame, double scale) {
    final inverse = Matrix4.inverted(_transform.value);
    final topLeft = MatrixUtils.transformPoint(inverse, Offset.zero) / scale;
    final bottomRight = MatrixUtils.transformPoint(inverse, Offset(frame.width, frame.height)) / scale;
    final image = _image!;
    final x = topLeft.dx.clamp(0.0, image.width);
    final y = topLeft.dy.clamp(0.0, image.height);
    return (
      x: x,
      y: y,
      w: (bottomRight.dx.clamp(0.0, image.width) - x),
      h: (bottomRight.dy.clamp(0.0, image.height) - y),
    );
  }

  @override
  Widget build(BuildContext context) {
    const ink = DuvetTokens.mediaInk;
    final padding = MediaQuery.paddingOf(context);
    final image = _image;
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0B),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth - 32;
          final frame = Size(width, width / widget.aspect);
          // The picture covers the frame at scale 1.
          final scale = image == null ? 1.0 : math.max(frame.width / image.width, frame.height / image.height);
          if (image != null && !_centered) {
            // From its middle, as the desktop's editor starts: set before the
            // viewer that reads it is first built.
            _centered = true;
            _transform.value = Matrix4.translationValues(
              -(image.width * scale - frame.width) / 2,
              -(image.height * scale - frame.height) / 2,
              0,
            );
          }
          return Stack(
            children: [
              Center(
                child: SizedBox.fromSize(
                  size: frame,
                  child: image == null
                      ? const Center(child: CircularProgressIndicator(color: ink))
                      : Semantics(
                          image: true,
                          label: context.l10n.mediaCropLabel,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              widget.aspect == 1 && widget.round ? frame.width / 2 : DuvetTokens.radiusCard,
                            ),
                            child: InteractiveViewer(
                              transformationController: _transform,
                              constrained: false,
                              minScale: 1,
                              maxScale: 6,
                              child: Image.file(
                                File(widget.path),
                                width: image.width * scale,
                                height: image.height * scale,
                                fit: BoxFit.fill,
                              ),
                            ),
                          ),
                        ),
                ),
              ),
              Positioned(
                left: 8,
                right: 8,
                top: padding.top + 6,
                child: Row(
                  children: [
                    TextAction(
                      label: context.l10n.commonCancel,
                      color: ink,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const Spacer(),
                    TextAction(
                      label: context.l10n.mediaCropUse,
                      color: ink,
                      onPressed: image == null ? null : () => Navigator.of(context).pop(_crop(frame, scale)),
                    ),
                  ],
                ),
              ),
              if (widget.note case final note?)
                Positioned(
                  left: 24,
                  right: 24,
                  bottom: padding.bottom + 32,
                  child: Text(
                    note,
                    textAlign: TextAlign.center,
                    style: DuvetType.snippet.copyWith(color: ink),
                  ),
                ),
            ],
          );
        },
      ),
    ).readable;
  }
}

// -----------------------------------------------------------------------------
// My files
// -----------------------------------------------------------------------------

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}

enum _FileFilter { all, largest, images, voice }

/// Attachments, as the desktop's Attachments and S3 buckets sections: the storage used, by kind; the user's own
/// buckets, to add, change, turn on or off and delete; and their files, everywhere or in one storage, to delete or to
/// move to another storage.
class MyFilesPage extends StatefulWidget {
  const MyFilesPage({super.key});

  @override
  State<MyFilesPage> createState() => _MyFilesPageState();
}

class _MyFilesPageState extends State<MyFilesPage> {
  List<MyFile>? _files;
  StorageInfo? _storage;
  _FileFilter _filter = _FileFilter.all;

  /// The storage whose files the list shows: [defaultStorage] or a bucket's ID; every storage's when null.
  String? _location;

  /// The files of [_location]'s picked to move.
  final _picked = <String>{};

  /// The user's transfer that ended while the page was open, until it's dismissed.
  StorageTransfer? _ended;
  StreamSubscription<StorageTransfer>? _ends;
  Timer? _quiet;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ends != null) return;
    final repository = context.repository;
    _load();
    unawaited(repository.loadTransfers());
    // Only who started a transfer gets its updates: one started on another device is read again while it's quiet.
    _quiet = Timer.periodic(const Duration(seconds: 5), (_) => repository.refreshTransfers());
    _ends = repository.transferEnded.listen((t) {
      if (!mounted || t.spaceId != null) return;
      setState(() => _ended = t);
      _load();
    });
  }

  @override
  void dispose() {
    _quiet?.cancel();
    _ends?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final repository = context.repository;
    final location = _location;
    try {
      final (files, storage) = await (repository.myFiles(bucket: location), repository.storage()).wait;
      if (!mounted || location != _location) return;
      setState(() {
        _files = files;
        _storage = storage;
        _picked.retainAll({for (final f in files) f.id});
      });
    } catch (_) {
      if (mounted && location == _location) setState(() => _files = const []);
    }
  }

  void _locate(String? location) {
    setState(() {
      _location = location;
      _files = null;
      _picked.clear();
    });
    _load();
  }

  List<StorageChoice> get _choices => [
    if (_storage case final s?) ...[defaultStorageChoice(s), for (final b in s.buckets) bucketChoice(b)],
  ];

  String? _bucketName(String id) => _storage?.buckets.where((b) => b.id == id).firstOrNull?.name;

  /// The user's transfer under way, if any: there's one at most.
  StorageTransfer? _under(Map<String, StorageTransfer> transfers) =>
      transfers.values.where((t) => t.spaceId == null && t.active).firstOrNull;

  Future<void> _delete(MyFile f) async {
    final sure = await confirmFileDelete(context, context.l10n.spaceDeleteNamed(f.name));
    if (!sure || !mounted) return;
    try {
      await context.repository.deleteMyFile(f.id);
      await _load();
    } catch (_) {
      if (mounted) _toast(context, context.l10n.storageFileDeleteFailed);
    }
  }

  Future<void> _deleteAll(int count) async {
    final l10n = context.l10n;
    final sure = await confirmFileDelete(
      context,
      l10n.storageDeleteAllTitle,
      body: l10n.storageDeleteAllMineBody(count),
      action: l10n.storageDeleteAll,
    );
    if (!sure || !mounted) return;
    if (await adminTry(context, l10n.storageFilesDeleteFailed, context.repository.deleteAllMyFiles) && mounted) {
      await _load();
    }
  }

  Future<void> _editBucket(Bucket? b) async {
    final repository = context.repository;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => BucketFormPage(
          bucket: b,
          onSave: (draft) => b == null ? repository.createMyBucket(draft) : repository.updateMyBucket(b.id, draft),
        ),
      ),
    );
    if (saved == true && mounted) await _load();
  }

  Future<void> _bucketOptions(BuildContext anchor, Bucket b) async {
    final l10n = context.l10n;
    final picked = await showGlassMenu<String>(
      anchor,
      label: b.name,
      items: [
        GlassMenuItem(icon: FLucideIcons.pencil, label: l10n.commonEdit, value: 'edit'),
        b.active
            ? GlassMenuItem(
                icon: FLucideIcons.pause,
                label: l10n.settingsBucketDeactivate,
                value: 'off',
                hint: l10n.bucketDeactivateHint,
              )
            : GlassMenuItem(
                icon: FLucideIcons.play,
                label: l10n.settingsBucketActivate,
                value: 'on',
                hint: l10n.bucketActivateHintMine,
              ),
        GlassMenuItem(icon: FLucideIcons.arrowRightLeft, label: l10n.storageMoveFiles, value: 'move'),
        GlassMenuItem(icon: FLucideIcons.trash2, label: l10n.commonDelete, value: 'delete', destructive: true),
      ],
    );
    if (picked == null || !mounted) return;
    switch (picked) {
      case 'edit':
        return _editBucket(b);
      case 'move':
        return _moveBucket(b);
      case 'delete':
        return _deleteBucket(b);
    }
    final repository = context.repository;
    await adminTry(context, l10n.bucketChangeFailed, () => repository.setMyBucketActive(b.id, picked == 'on'));
    if (mounted) await _load();
  }

  /// Moves every file of [b], with fresh numbers for the room left in each storage.
  Future<void> _moveBucket(Bucket b) async {
    final repository = context.repository;
    final l10n = context.l10n;
    if (_under(repository.transfers.value) != null) return adminToast(context, l10n.storageWaitTransfer);
    final (List<MyFile>, StorageInfo) fresh;
    try {
      fresh = await (repository.myFiles(bucket: b.id), repository.storage()).wait;
    } catch (_) {
      if (mounted) adminToast(context, l10n.storageBucketFilesLoadFailed);
      return;
    }
    if (!mounted) return;
    final (files, storage) = fresh;
    setState(() => _storage = storage);
    if (files.isEmpty) return adminToast(context, l10n.storageBucketNoFiles(b.name));
    if (await showMoveSheet(context, choices: _choices, source: b.id, files: files, pick: (ids: null, kinds: null)) &&
        mounted) {
      await _load();
    }
  }

  Future<void> _deleteBucket(Bucket b) async {
    final l10n = context.l10n;
    final repository = context.repository;
    final sure = await confirmDestructive(
      context,
      title: l10n.spaceDeleteNamed(b.name),
      body: l10n.bucketDeleteBody,
      action: l10n.bucketDelete,
    );
    if (!sure || !mounted) return;
    try {
      await repository.deleteMyBucket(b.id);
    } on BucketHasFiles catch (e) {
      // Its files would break: moved first, or deleted with it.
      if (!mounted) return;
      final choice = await showBucketFilesSheet(
        context,
        bucket: b.name,
        files: e.files,
        deleteWithFiles: () => repository.deleteMyBucket(b.id, deleteFiles: true),
      );
      if (!mounted || choice == null) return;
      if (choice == BucketFilesChoice.move) return _moveBucket(b);
    } catch (e) {
      if (mounted) adminToast(context, e is ActionFailed ? e.message : l10n.bucketDeleteFailed);
      return;
    }
    if (!mounted) return;
    _location == b.id ? _locate(null) : await _load();
  }

  /// The files the kind filters show, in their order.
  List<MyFile> _shown() {
    final files = _files ?? const <MyFile>[];
    return switch (_filter) {
      _FileFilter.all => [...files]..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      _FileFilter.largest => [...files]..sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes)),
      _FileFilter.images => [...files.where((f) => f.isImage)],
      _FileFilter.voice => [...files.where((f) => f.isAudio)],
    };
  }

  void _filterBy(_FileFilter filter) => setState(() {
    _filter = filter;
    // A file a filter hides isn't picked.
    _picked.retainAll({for (final f in _shown()) f.id});
  });

  void _pick(String id) => setState(() => _picked.contains(id) ? _picked.remove(id) : _picked.add(id));

  Future<void> _movePicked() async {
    final files = _files;
    final location = _location;
    final pick = files == null ? null : transferPick(files, _picked);
    if (files == null || location == null || pick == null) return;
    final moving = [
      for (final f in files)
        if (_picked.contains(f.id)) f,
    ];
    if (await showMoveSheet(context, choices: _choices, source: location, files: moving, pick: pick) && mounted) {
      setState(_picked.clear);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: context.repository.transfers,
    builder: (context, transfers, _) => _page(context, _under(transfers)),
  );

  Widget _page(BuildContext context, StorageTransfer? transfer) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    final l10n = context.l10n;
    final padding = MediaQuery.paddingOf(context);
    final files = _files;
    final storage = _storage;
    final location = _location;
    int sum(bool Function(MyFile f) test) => (files ?? const <MyFile>[]).where(test).fold(0, (a, f) => a + f.sizeBytes);
    final images = sum((f) => f.isImage);
    final voice = sum((f) => f.isAudio);
    final other = sum((f) => !f.isImage && !f.isAudio);
    final shown = _shown();
    // Picked from one storage's list: a transfer moves files out of one storage.
    final picking = location != null && files != null;
    final picked = [
      for (final f in files ?? const <MyFile>[])
        if (_picked.contains(f.id)) f,
    ];
    final allPicked = shown.isNotEmpty && shown.every((f) => _picked.contains(f.id));
    final tooMany = files != null && picked.isNotEmpty && transferPick(files, _picked) == null;
    void pickAll() => setState(() {
      if (allPicked) {
        _picked.removeAll({for (final f in shown) f.id});
      } else {
        _picked.addAll({for (final f in shown) f.id});
      }
    });
    return Scaffold(
      backgroundColor: colors.background,
      body: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              padding: EdgeInsets.only(
                top: GlassTopBar.heightOf(context) + 8,
                // Clear of the picked files' bar.
                bottom: padding.bottom + 24 + (picked.isEmpty ? 0 : 160),
              ),
              children: [
                if (transfer != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: TransferCard(transfer: transfer, bucketName: _bucketName),
                  ),
                if (_ended case final ended?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: TransferEndCard(
                      transfer: ended,
                      bucketName: _bucketName,
                      onDismiss: () => setState(() => _ended = null),
                    ),
                  ),
                if (files == null && storage == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: LoadingSkeleton(
                      label: l10n.storageLoading,
                      children: [
                        StorageMeter(
                          storage: const StorageInfo(used: 0, max: 1),
                          images: 0,
                          files: 0,
                          voice: 0,
                          big: true,
                        ),
                      ],
                    ),
                  ),
                if (storage != null) ...[
                  // As the desktop: the active bucket first, which keeps the uploads, then the default
                  // storage and every bucket. With buckets the files listed may be anywhere, so the default
                  // storage's meter shows what it holds, not its kinds.
                  if (storage.activeBucket case final active?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: BucketMeter(bucket: active.usage, big: true),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: storage.buckets.isEmpty
                        ? StorageMeter(storage: storage, images: images, files: other, voice: voice, big: true)
                        : StorageMeter(
                            storage: storage,
                            images: 0,
                            files: storage.used,
                            voice: 0,
                            big: storage.activeBucket == null,
                            title: l10n.settingsStorageDefault,
                          ),
                  ),
                  Overline(l10n.storageYourBuckets),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                    child: Text(
                      l10n.storageMyBucketsNote,
                      style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                    ),
                  ),
                  for (final b in storage.buckets)
                    // The menu opens under the row it's for.
                    Builder(
                      builder: (anchor) => ListRow(
                        title: b.name,
                        snippet: [
                          b.max == null
                              ? l10n.storageUsed(formatBytes(b.used))
                              : l10n.storageUsedOf(formatBytes(b.used), formatBytes(b.max!)),
                          b.active ? l10n.settingsBucketActive : l10n.storageBucketOff,
                        ].join(' · '),
                        onTap: () => _bucketOptions(anchor, b),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: DuvetButton(
                        label: l10n.bucketAdd,
                        icon: FLucideIcons.plus,
                        onPressed: () => _editBucket(null),
                      ),
                    ),
                  ),
                  Overline(l10n.storageFiles),
                  // Where each file is: one storage's files at a time.
                  if (storage.buckets.isNotEmpty)
                    StorageLocations(choices: _choices, selected: location, onSelected: _locate),
                ],
                // Edge to edge: the filters scroll to the screen's edge, 16 in at rest.
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        for (final (f, label) in [
                          (_FileFilter.all, l10n.searchAll),
                          (_FileFilter.largest, l10n.storageLargest),
                          (_FileFilter.images, l10n.storageKindImages),
                          (_FileFilter.voice, l10n.storageVoice),
                        ]) ...[
                          if (f != _FileFilter.all) const SizedBox(width: 24),
                          Semantics(
                            button: true,
                            selected: _filter == f,
                            label: label,
                            excludeSemantics: true,
                            onTap: () => _filterBy(f),
                            child: FocusTarget(
                              onPressed: () => _filterBy(f),
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _filterBy(f),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  child: Text(
                                    label,
                                    style: DuvetType.label.copyWith(
                                      color: _filter == f ? tokens.accentText : colors.mutedForeground,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (picking && shown.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Semantics(
                      container: true,
                      checked: allPicked,
                      label: l10n.storageSelectAll,
                      excludeSemantics: true,
                      onTap: pickAll,
                      child: FocusTarget(
                        onPressed: pickAll,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: pickAll,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Row(
                              children: [
                                SquareCheck(checked: allPicked),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        l10n.storageSelectAll,
                                        style: DuvetType.label.copyWith(color: colors.foreground),
                                      ),
                                      // What this storage holds.
                                      Text(
                                        '${l10n.chatFileCount(files.length)} · ${formatBytes(files.fold(0, (a, f) => a + f.sizeBytes))}',
                                        style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (files == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: LoadingSkeleton(
                      label: l10n.storageFilesLoading,
                      children: [for (final f in placeholderFiles) FileRow(file: f)],
                    ),
                  )
                else if (shown.isEmpty)
                  ListNote(l10n.storageNoFiles)
                else
                  for (final f in shown)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: FileRow(
                        file: f,
                        onDelete: () => _delete(f),
                        picked: picking ? _picked.contains(f.id) : null,
                        onPick: () => _pick(f.id),
                      ),
                    ),
                // Every file, wherever it is, as the desktop offers it on its whole list.
                if (location == null && files != null && files.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                    child: DuvetButton(
                      label: l10n.storageDeleteAll,
                      variant: ButtonVariant.destructive,
                      expand: true,
                      onPressed: () => _deleteAll(files.length),
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: GlassTopBar(
              title: Text(l10n.settingsSectionAttachments),
              onBack: () => Navigator.of(context).maybePop(),
            ),
          ),
          if (picked.isNotEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: padding.bottom + 16,
              child: PickBar(
                count: picked.length,
                bytes: picked.fold(0, (a, f) => a + f.sizeBytes),
                onClear: () => setState(_picked.clear),
                note: transfer != null
                    ? l10n.storageWaitTransfer
                    : tooMany
                    ? l10n.storagePickMax(maxPickedFiles)
                    : null,
                onMove: transfer != null || tooMany ? null : _movePicked,
              ),
            ),
        ],
      ),
    ).readable;
  }
}

/// Asks before deleting files for good: one of the user's, by default.
Future<bool> confirmFileDelete(BuildContext context, String title, {String? body, String? action}) async =>
    await showGlassDialogSheet<bool>(
      context,
      label: title,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: DuvetType.titleSans.copyWith(color: context.theme.colors.foreground)),
            const SizedBox(height: 12),
            Text(
              body ?? context.l10n.storageDeleteFileBody,
              style: DuvetType.snippet.copyWith(color: context.theme.colors.mutedForeground),
            ),
            const SizedBox(height: 24),
            DuvetButton(
              label: action ?? context.l10n.storageDeleteFile,
              variant: ButtonVariant.destructive,
              expand: true,
              onPressed: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: 12),
            DuvetButton(
              label: context.l10n.commonCancel,
              expand: true,
              onPressed: () => Navigator.of(context).pop(false),
            ),
          ],
        ),
      ),
    ) ==
    true;

/// Files for [FileRow]s while a list of them loads.
final placeholderFiles = [
  for (final (i, name) in placeholderNames.indexed)
    MyFile(id: 'placeholder-$i', name: name, contentType: '', sizeBytes: 0, createdAt: DateTime(2026), url: ''),
];

/// An uploaded file: its picture or kind, name, size and date, and a trash
/// button when it can be deleted alone.
class FileRow extends StatelessWidget {
  final MyFile file;
  final VoidCallback? onDelete;

  /// After the size and date, e.g. why it can't be deleted alone.
  final String? note;

  /// Picked to move: its box before it, and a tap on the row picks it or not. Null for a row without one.
  final bool? picked;
  final VoidCallback? onPick;
  const FileRow({required this.file, this.onDelete, this.note, this.picked, this.onPick, super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final f = file;
    final details = [formatBytes(f.sizeBytes), shortTime(f.createdAt), ?note].join(' · ');
    final body = Row(
      children: [
        if (picked case final picked?) ...[SquareCheck(checked: picked), const SizedBox(width: 12)],
        ClipRRect(
          borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
          child: Container(
            width: 48,
            height: 48,
            color: colors.secondary,
            child: f.isImage
                ? Image(
                    image: cachedImage(f.url, cacheWidth: (48 * MediaQuery.devicePixelRatioOf(context)).round()),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Icon(FLucideIcons.image, color: colors.foreground),
                  )
                : Icon(f.isAudio ? FLucideIcons.mic : FLucideIcons.fileText, color: colors.foreground),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                f.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DuvetType.rowTitle.copyWith(fontSize: 15, color: colors.foreground),
              ),
              Text(details, style: DuvetType.caption.copyWith(color: colors.mutedForeground)),
            ],
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: picked == null
                ? body
                : Semantics(
                    container: true,
                    checked: picked,
                    label: '${f.name}, $details',
                    excludeSemantics: true,
                    onTap: onPick,
                    child: FocusTarget(
                      onPressed: onPick,
                      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onPick, child: body),
                    ),
                  ),
          ),
          if (onDelete != null)
            IconAction(
              icon: FLucideIcons.trash2,
              label: context.l10n.storageDeleteNamed(f.name),
              color: colors.mutedForeground,
              onPressed: onDelete,
            ),
        ],
      ),
    );
  }
}

/// Storage used: a meter in three shades of `ink`, never hues to tell apart.
class StorageMeter extends StatelessWidget {
  final StorageInfo storage;
  final int images;
  final int files;
  final int voice;
  final bool big;

  /// Above it: which storage it is, when there are others.
  final String? title;
  const StorageMeter({
    required this.storage,
    required this.images,
    required this.files,
    required this.voice,
    this.big = false,
    this.title,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    final max = storage.max <= 0 ? 1 : storage.max;
    final parts = [
      (images, colors.foreground, context.l10n.storageKindImages),
      (files, colors.mutedForeground, context.l10n.storageFiles),
      (voice, tokens.grabber, context.l10n.storageVoice),
    ];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(DuvetTokens.radiusCard),
        boxShadow: big ? tokens.shadowRaised : tokens.shadowRest,
      ),
      child: Semantics(
        container: true,
        label:
            '${title == null ? '' : '$title: '}${context.l10n.storageMeterLabel(formatBytes(storage.used), formatBytes(storage.max), formatBytes(images), formatBytes(files), formatBytes(voice))}',
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title case final title?) ...[
              Text(title, style: DuvetType.caption.copyWith(color: colors.mutedForeground)),
              const SizedBox(height: 4),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  formatBytes(storage.used),
                  style: (big ? DuvetType.titleSans : DuvetType.rowTitle).copyWith(color: colors.foreground),
                ),
                const SizedBox(width: 8),
                // Wraps when large text leaves no room beside the size, as the bucket's meter's does.
                Flexible(
                  child: Text(
                    context.l10n.storageOfUsed(formatBytes(storage.max)),
                    style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              height: 8,
              decoration: BoxDecoration(
                color: colors.secondary,
                borderRadius: BorderRadius.circular(DuvetTokens.radiusChip),
              ),
              clipBehavior: Clip.antiAlias,
              child: Row(
                children: [
                  for (final (bytes, color, _) in parts)
                    Flexible(
                      flex: math.max(0, (bytes / max * 1000).round()),
                      child: Container(color: color),
                    ),
                  Flexible(
                    flex: math.max(1, ((max - images - files - voice) / max * 1000).round()),
                    child: const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 16,
              children: [
                for (final (bytes, color, label) in parts)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '$label ${formatBytes(bytes)}',
                        style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A bucket of the user's own: what it holds, against its own limit when it
/// has one, else no quota, as the desktop shows the active one.
class BucketMeter extends StatelessWidget {
  final BucketUsage bucket;
  final bool big;

  /// Before the bucket's name: whose storage it is.
  final String? title;
  const BucketMeter({required this.bucket, this.big = false, this.title, super.key});

  @override
  Widget build(BuildContext context) {
    final title = this.title ?? context.l10n.storageYourOwn;
    final colors = context.theme.colors;
    final tokens = context.duvet;
    final max = bucket.max;
    final of = max == null ? context.l10n.storageUsedNoQuota : context.l10n.storageOfUsed(formatBytes(max));
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(DuvetTokens.radiusCard),
        boxShadow: big ? tokens.shadowRaised : tokens.shadowRest,
      ),
      child: Semantics(
        container: true,
        label: '$title, ${bucket.name}: ${formatBytes(bucket.used)} $of',
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$title · ${bucket.name}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DuvetType.caption.copyWith(color: colors.mutedForeground),
            ),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  formatBytes(bucket.used),
                  style: (big ? DuvetType.titleSans : DuvetType.rowTitle).copyWith(color: colors.foreground),
                ),
                const SizedBox(width: 8),
                // "used · no quota" is longer than a quota's line: it wraps when the space runs out.
                Flexible(
                  child: Text(of, style: DuvetType.caption.copyWith(color: colors.mutedForeground)),
                ),
              ],
            ),
            if (max != null && max > 0) ...[
              const SizedBox(height: 10),
              Container(
                height: 8,
                decoration: BoxDecoration(
                  color: colors.secondary,
                  borderRadius: BorderRadius.circular(DuvetTokens.radiusChip),
                ),
                clipBehavior: Clip.antiAlias,
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: (bucket.used / max).clamp(0.0, 1.0),
                  child: Container(color: colors.foreground),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// You
// -----------------------------------------------------------------------------

/// You: the profile card (Edit), friends and status, then the settings in
/// the desktop's sections (#284, SettingsScreen.svelte), each a page of its
/// own: My account, Attachments, Security, Devices, Audio, Appearance, then
/// Developer and Licenses (#401) apart, and Sign out. The desktop's Activity
/// privacy (its app's alone) has nothing here to hold, and its S3 buckets are
/// on Attachments, with the files they keep.
class YouTab extends StatefulWidget {
  const YouTab({super.key});

  @override
  State<YouTab> createState() => _YouTabState();
}

/// What shows beside the user's name (mobile#435): an emoji from the picker, a line of text, Save and Clear.
class _CustomStatusSheet extends StatefulWidget {
  final ChatRepository repository;
  final CustomStatus? initial;
  const _CustomStatusSheet({required this.repository, this.initial});

  @override
  State<_CustomStatusSheet> createState() => _CustomStatusSheetState();
}

class _CustomStatusSheetState extends State<_CustomStatusSheet> {
  late final _text = TextEditingController(text: widget.initial?.text);
  late String? _emoji = widget.initial?.emoji;
  var _saving = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  // The Unicode emojis, then the user's Spaces' own.
  Future<void> _pickEmoji() async {
    final repository = widget.repository;
    final choice = await showEmojiPicker(
      context,
      customEmojis: repository.customEmojis(),
      stickers: Future.value(const []),
      spaces: repository.spaces.value,
    );
    if (!mounted) return;
    switch (choice) {
      case PickedEmoji(:final emoji):
        setState(() => _emoji = emoji);
      case PickedCustomEmoji(:final emoji):
        setState(() => _emoji = emoji.id);
      case PickedSticker() || PickedGif() || null:
    }
  }

  // Saves [status], or clears it (null); a refusal says the API's words.
  Future<void> _save(CustomStatus? status) async {
    setState(() => _saving = true);
    try {
      await widget.repository.setCustomStatus(status);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      _toast(context, e is ActionFailed ? e.message : context.l10n.statusSetFailed);
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final status = CustomStatus.of(_text.text, _emoji);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.l10n.statusCustomTitle, style: DuvetType.title.copyWith(color: colors.foreground)),
          const SizedBox(height: 16),
          DuvetTextField(
            label: context.l10n.statusCustomTextLabel,
            hint: context.l10n.statusHint,
            controller: _text,
            helper: context.l10n.commonCharsOf(_text.text.runes.length, maxStatusTextLength),
            inputFormatters: [CodePointLimit(maxStatusTextLength)],
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() {}),
            trailing: Semantics(
              button: true,
              label: _emoji == null ? context.l10n.statusCustomEmojiPick : context.l10n.statusChangeEmoji,
              excludeSemantics: true,
              onTap: _pickEmoji,
              child: FocusTarget(
                onPressed: _pickEmoji,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _pickEmoji,
                  child: SizedBox.square(
                    dimension: 48,
                    child: Center(
                      child: switch (_emoji) {
                        final emoji? => Text.rich(
                          TextSpan(
                            children: statusSpans(context, CustomStatus(emoji: emoji), const TextStyle(), size: 22),
                          ),
                        ),
                        null => Icon(FLucideIcons.smilePlus, size: 22, color: colors.mutedForeground),
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          DuvetButton(
            label: context.l10n.commonSave,
            variant: ButtonVariant.primary,
            expand: true,
            busy: _saving,
            onPressed: status == null ? null : () => _save(status),
          ),
          const SizedBox(height: 12),
          DuvetButton(
            label: context.l10n.commonClear,
            expand: true,
            onPressed: _saving || widget.initial == null ? null : () => _save(null),
          ),
        ],
      ),
    );
  }
}

class _YouTabState extends State<YouTab> {
  // The status chosen while the server takes it: shown meanwhile.
  Presence? _choosing;

  void _push(Widget page) =>
      Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => page));

  /// Online or do not disturb; one change at a time.
  Future<void> _setStatus(Presence status) async {
    final repository = context.repository;
    if (_choosing != null || status == repository.profile.value?.status) return;
    setState(() => _choosing = status);
    try {
      await repository.setStatus(status);
    } catch (e) {
      if (mounted) _toast(context, e is ActionFailed ? e.message : context.l10n.statusChangeFailed);
    } finally {
      if (mounted) setState(() => _choosing = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final repository = context.repository;
    // Null where the app doesn't hand them down (a test's bare app): no Audio section without either.
    final voicePrefs = VoicePrefsScope.maybeOf(context);
    final sounds = SoundsScope.maybeOf(context);
    final colors = context.theme.colors;
    final tokens = context.duvet;
    return ListenableBuilder(
      listenable: Listenable.merge([repository.profile, repository.friends, repository.teamInvites]),
      builder: (context, _) {
        final profile = repository.profile.value;
        if (profile == null) return const SizedBox.shrink();
        Widget panel(List<Widget> rows) => Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(DuvetTokens.radiusCard),
            boxShadow: tokens.shadowRest,
          ),
          child: Column(children: rows),
        );
        // A section, its icon on its colour as the desktop lists them.
        Widget section(String label, IconData icon, Color tile, Widget page, {String? detail}) => GlassRow(
          label: label,
          detail: detail,
          leading: _SectionTile(icon: icon, color: tile),
          onPressed: () => _push(page),
        );
        return LargeTitlePage(
          title: context.l10n.shellYou,
          titleLeading: const AppIcon(size: 32),
          titleTrailing: const LiveIndicator(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              // Built whole, not lazily: a short page, and every row (Sign
              // out last) exists for finders and screen readers alike.
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colors.card,
                        borderRadius: BorderRadius.circular(DuvetTokens.radiusCard),
                        boxShadow: tokens.shadowRaised,
                      ),
                      child: Row(
                        children: [
                          ExcludeSemantics(
                            child: UserAvatar(name: profile.displayName, url: profile.avatarUrl, size: 56),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  profile.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: DuvetType.rowTitleUnread.copyWith(fontSize: 17, color: colors.foreground),
                                ),
                                Text(
                                  '@${profile.username}',
                                  style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                                ),
                                if (profile.customStatus case final status?)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text.rich(
                                      TextSpan(
                                        children: statusSpans(
                                          context,
                                          status,
                                          DuvetType.caption.copyWith(color: colors.foreground),
                                          size: 15,
                                        ),
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          // My account, as the desktop's head opens it.
                          DuvetButton(label: context.l10n.commonEdit, onPressed: () => _push(const EditProfilePage())),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    panel([
                      GlassRow(
                        label: context.l10n.peopleFriends,
                        detail: repository.friends.value.incoming.isEmpty
                            ? null
                            : context.l10n.peopleWaitingCount(repository.friends.value.incoming.length),
                        onPressed: () => _push(const FriendsPage()),
                      ),
                    ]),
                    // What others see while you're connected.
                    Overline(context.l10n.statusCustomTextLabel),
                    Segmented<Presence>(
                      label: context.l10n.statusCustomTextLabel,
                      value: _choosing ?? profile.status,
                      options: {
                        Presence.online: context.l10n.peoplePresenceOnline,
                        Presence.doNotDisturb: context.l10n.peoplePresenceDnd,
                      },
                      onChanged: _setStatus,
                    ),
                    // What shows beside the user's name (mobile#435).
                    const SizedBox(height: 12),
                    panel([
                      GlassRow(
                        icon: FLucideIcons.smilePlus,
                        label: context.l10n.statusCustomTitle,
                        onPressed: () => showGlassDialogSheet<void>(
                          context,
                          label: context.l10n.statusCustomTitle,
                          builder: (_) => _CustomStatusSheet(repository: repository, initial: profile.customStatus),
                        ),
                      ),
                    ]),
                    Overline(context.l10n.shellSettings),
                    panel([
                      section(
                        context.l10n.settingsSectionAccount,
                        FLucideIcons.user,
                        const Color(0xFF5E6380),
                        const EditProfilePage(),
                      ),
                      section(
                        context.l10n.settingsSectionAttachments,
                        FLucideIcons.paperclip,
                        const Color(0xFF0B6FE8),
                        const MyFilesPage(),
                      ),
                      section(
                        context.l10n.settingsSectionSecurity,
                        FLucideIcons.shield,
                        const Color(0xFF2F9E62),
                        const SecurityPage(),
                        detail: profile.emailVerified ? null : context.l10n.settingsEmailUnverified,
                      ),
                      // The account's devices, after its security (Task 25).
                      section(
                        context.l10n.e2eDevices,
                        FLucideIcons.monitorSmartphone,
                        const Color(0xFF7A5AF8),
                        const DevicesPage(),
                      ),
                      if (sounds != null || voicePrefs != null)
                        section(
                          context.l10n.settingsSectionAudio,
                          FLucideIcons.volume2,
                          const Color(0xFFF97316),
                          AudioPage(sounds: sounds, prefs: voicePrefs),
                        ),
                      section(
                        context.l10n.settingsSectionAppearance,
                        FLucideIcons.palette,
                        const Color(0xFF2F4CFF),
                        const AppearancePage(),
                      ),
                    ]),
                    // Apart, as the desktop's.
                    const SizedBox(height: 16),
                    panel([
                      section(
                        context.l10n.settingsGroupDeveloper,
                        FLucideIcons.code,
                        const Color(0xFF5F45B5),
                        const DeveloperPage(),
                        detail: switch (repository.teamInvites.value.length) {
                          0 => null,
                          1 => context.l10n.devInviteCount(1),
                          final n => context.l10n.devInviteCount(n),
                        },
                      ),
                      // Flutter's page of what the app ships under others' licences, with the notices its build
                      // leaves out (lib/licenses.dart, #401).
                      GlassRow(
                        label: context.l10n.authLicenses,
                        leading: const _SectionTile(icon: FLucideIcons.scale, color: Color(0xFF6B7280)),
                        onPressed: () => showLicensePage(
                          context: context,
                          applicationName: 'Duvet',
                          applicationVersion: appBuildName,
                          applicationIcon: const AppIcon(size: 48),
                          useRootNavigator: true,
                        ),
                      ),
                    ]),
                    const SizedBox(height: 16),
                    // Asks first: signing out keeps this device's data, which deleting is beside it (decision 13).
                    panel([
                      GlassRow(
                        label: context.l10n.settingsSignOut,
                        destructive: true,
                        onPressed: () => signOut(context),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A section's icon on its colour, white, as the desktop's settings list has
/// them.
class _SectionTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  const _SectionTile({required this.icon, required this.color});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(9)),
      child: Icon(icon, size: 18, color: const Color(0xFFFFFFFF)),
    ),
  );
}

/// Security, as the desktop's section: whether the email is verified, then
/// signing in: the password, and the email.
class SecurityPage extends StatefulWidget {
  const SecurityPage({super.key});

  @override
  State<SecurityPage> createState() => _SecurityPageState();
}

class _SecurityPageState extends State<SecurityPage> {
  // A reset link on its way: a second tap doesn't send another.
  bool _sendingReset = false;

  void _push(Widget page) =>
      Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => page));

  // The emailed link opens the reset page, as Forgot password's does.
  Future<void> _sendResetPassword() async {
    if (_sendingReset) return;
    final sure = await confirmDestructive(
      context,
      title: context.l10n.authResetQuestion,
      body: context.l10n.authResetQuestionBody,
      action: context.l10n.authSendLink,
      destructive: false,
    );
    if (!sure || !mounted) return;
    setState(() => _sendingReset = true);
    try {
      await context.repository.sendResetPasswordEmail();
      if (mounted) _toast(context, context.l10n.authResetEmailed);
    } catch (e) {
      if (mounted) _toast(context, e is ActionFailed ? e.message : context.l10n.authSendLinkFailed);
    } finally {
      if (mounted) setState(() => _sendingReset = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return ValueListenableBuilder(
      valueListenable: context.repository.profile,
      builder: (context, profile, _) => AdminPage(
        title: context.l10n.settingsSectionSecurity,
        children: [
          AdminPanel(
            children: [
              if (profile?.emailVerified ?? true)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                  child: Row(
                    children: [
                      ExcludeSemantics(child: Icon(FLucideIcons.mailCheck, size: 24, color: context.duvet.live)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          context.l10n.authVerifyDoneTitle,
                          style: DuvetType.label.copyWith(color: colors.foreground),
                        ),
                      ),
                    ],
                  ),
                )
              else
                GlassRow(
                  icon: FLucideIcons.mail,
                  label: context.l10n.authVerifyYourEmail,
                  detail: context.l10n.authNotVerifiedYet,
                  onPressed: () => _push(const VerifyEmailPage()),
                ),
            ],
          ),
          Overline(context.l10n.settingsSignInTitle),
          AdminPanel(
            children: [
              GlassRow(
                icon: FLucideIcons.keyRound,
                label: context.l10n.authResetSubmit,
                detail: _sendingReset ? context.l10n.commonSending : null,
                onPressed: _sendResetPassword,
              ),
              GlassRow(
                icon: FLucideIcons.mail,
                label: context.l10n.authChangeEmail,
                onPressed: () => _push(const ChangeEmailPage()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Appearance, as the desktop's section: the theme, how messages show, then
/// what the desktop has no need of (the gesture that replies, the app's icon)
/// beside code blocks and faces in voice.
class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});

  @override
  Widget build(BuildContext context) {
    final appearance = AppearanceScope.of(context);
    // Null where the app doesn't hand them down (a test's bare app): no Voice group.
    final voicePrefs = VoicePrefsScope.maybeOf(context);
    final colors = context.theme.colors;
    return AdminPage(
      title: context.l10n.settingsSectionAppearance,
      children: [
        Overline(context.l10n.settingsThemeTitle),
        Segmented<ThemeMode>(
          label: context.l10n.settingsThemeTitle,
          value: appearance.value,
          options: {
            ThemeMode.system: context.l10n.settingsThemeSystem,
            ThemeMode.light: context.l10n.settingsThemeLight,
            ThemeMode.dark: context.l10n.settingsThemeDark,
          },
          onChanged: appearance.set,
        ),
        // The desktop's Messages: bubbles, or its flat rows.
        Overline(context.l10n.searchMessages),
        Segmented<MessageLayout>(
          label: context.l10n.settingsMessageLayout,
          value: appearance.messageLayout,
          options: {
            MessageLayout.bubbles: context.l10n.settingsMessagesBubbles,
            MessageLayout.flat: context.l10n.settingsMessagesFlat,
          },
          onChanged: appearance.setMessageLayout,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            context.l10n.settingsMessagesNote,
            style: DuvetType.caption.copyWith(color: colors.mutedForeground),
          ),
        ),
        Overline(context.l10n.settingsReplyGesture),
        _ReplyGesturePicker(value: appearance.replyGesture, onChanged: appearance.setReplyGesture),
        Overline(context.l10n.settingsCodeTitle),
        AdminPanel(
          children: [
            GlassRow(
              label: context.l10n.settingsCodeTheme,
              detail: appearance.codeTheme == null ? 'GitHub' : context.l10n.settingsCodeThemeCustom,
              onPressed: () => showGlassDialogSheet<void>(
                context,
                label: context.l10n.settingsCodeTheme,
                builder: (_) => const _CodeThemeSheet(),
              ),
            ),
          ],
        ),
        const _LauncherIconPicker(),
        if (voicePrefs != null) ...[
          Overline(context.l10n.settingsVoiceTitle),
          ListenableBuilder(
            listenable: voicePrefs,
            builder: (context, _) => AdminPanel(
              children: [
                SettingToggle(
                  label: context.l10n.settingsVoiceFaces,
                  detail: context.l10n.settingsVoiceFacesDetail,
                  value: voicePrefs.facesInVoice,
                  onChanged: voicePrefs.setFacesInVoice,
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// A VS Code theme for code blocks, by its URL: fetched once, on Apply, and
/// previewed on the surface it's used on, so applying a dark one in light
/// mode still shows.
class _CodeThemeSheet extends StatefulWidget {
  const _CodeThemeSheet();

  @override
  State<_CodeThemeSheet> createState() => _CodeThemeSheetState();
}

class _CodeThemeSheetState extends State<_CodeThemeSheet> {
  late final _url = TextEditingController(text: AppearanceScope.of(context).codeTheme?.url);
  String? _error;
  bool _busy = false;

  static const _sample =
      'package main\n\n// Greet says hello.\nfunc Greet(name string) string {\n\treturn fmt.Sprintf("Hi, %s", name) + strconv.Itoa(42)\n}';

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final appearance = AppearanceScope.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await appearance.applyCodeTheme(_url.text);
    } catch (e) {
      debugPrint('code theme: $e');
      if (mounted) setState(() => _error = context.l10n.settingsCodeThemeReadFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final appearance = AppearanceScope.of(context);
    final theme = appearance.codeTheme;
    final dark = theme?.dark ?? Theme.of(context).brightness == Brightness.dark;
    final surface = dark ? Duvet.dark : Duvet.light;
    final style = DuvetType.code.copyWith(fontSize: 13, height: 1.5, color: surface.foreground);
    final where = theme == null
        ? context.l10n.settingsCodeThemeGithub
        : [
            context.l10n.settingsCodeThemeUsedIn(dark ? 'dark' : 'light'),
            if (ownBubble.onDark == dark) context.l10n.settingsCodeThemeOnBubbles,
          ].join(' ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(context.l10n.settingsCodeTheme, style: DuvetType.title.copyWith(color: colors.foreground)),
          ),
          const SizedBox(height: 4),
          Text(context.l10n.settingsCodeThemeLead, style: DuvetType.snippet.copyWith(color: colors.mutedForeground)),
          const SizedBox(height: 16),
          DuvetTextField(
            label: context.l10n.settingsCodeThemeLink,
            controller: _url,
            hint: 'https://…/theme.json',
            error: _error,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _apply(),
          ),
          const SizedBox(height: 16),
          // The theme's own surface, not the app's: its colors are made for it.
          Semantics(
            label: context.l10n.settingsCodeThemePreview(where),
            excludeSemantics: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: surface.card,
                borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
                border: Border.all(color: colors.border),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Text.rich(highlightCode(_sample, 'go', base: style, dark: dark, custom: theme)!),
              ),
            ),
          ),
          const SizedBox(height: 6),
          ExcludeSemantics(
            child: Text(where, style: DuvetType.caption.copyWith(color: colors.mutedForeground)),
          ),
          const SizedBox(height: 16),
          DuvetButton(
            label: context.l10n.commonApply,
            variant: ButtonVariant.primary,
            expand: true,
            busy: _busy,
            onPressed: _apply,
          ),
          if (theme != null) ...[
            const SizedBox(height: 8),
            Center(
              child: TextAction(
                label: context.l10n.settingsUseDefault,
                onPressed: () {
                  _url.clear();
                  setState(() => _error = null);
                  appearance.resetCodeTheme();
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A segmented control: the chosen option raised out of a recess.
/// The gesture that replies to a message, each option acted out on a tiny
/// bubble: the one picked plays twice, then all hold mid-gesture.
class _ReplyGesturePicker extends StatefulWidget {
  final ReplyGesture value;
  final ValueChanged<ReplyGesture> onChanged;
  const _ReplyGesturePicker({required this.value, required this.onChanged});

  @override
  State<_ReplyGesturePicker> createState() => _ReplyGesturePickerState();
}

class _ReplyGesturePickerState extends State<_ReplyGesturePicker> with SingleTickerProviderStateMixin {
  static Map<ReplyGesture, String> get _options => {
    ReplyGesture.swipeLeft: deviceL10n.settingsSwipeLeft,
    ReplyGesture.swipeRight: deviceL10n.settingsSwipeRight,
    ReplyGesture.doubleTap: deviceL10n.settingsDoubleTap,
  };

  // A moment of each gesture that reads at a glance, for those held still.
  static const _pose = 0.3;

  late final _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800), value: _pose);
  bool _played = false;

  // Twice through, then on to the pose: the loop's start and end are both at rest.
  void _play() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _loop.value = _pose;
      return;
    }
    _loop.repeat(count: 2).whenComplete(() {
      if (mounted) {
        _loop
          ..value = 0
          ..animateTo(_pose);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_played) return;
    _played = true;
    _play();
  }

  @override
  void didUpdateWidget(_ReplyGesturePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) _play();
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final tokens = context.duvet;
    final still = MediaQuery.disableAnimationsOf(context);
    const radius = BorderRadius.all(Radius.circular(DuvetTokens.radiusButton));
    return Semantics(
      label: context.l10n.settingsReplyGesture,
      explicitChildNodes: true,
      child: Row(
        children: [
          for (final (i, MapEntry(key: gesture, value: text)) in _options.entries.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                container: true,
                button: true,
                inMutuallyExclusiveGroup: true,
                checked: gesture == widget.value,
                label: text,
                excludeSemantics: true,
                onTap: () => widget.onChanged(gesture),
                child: FocusTarget(
                  onPressed: () => widget.onChanged(gesture),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      widget.onChanged(gesture);
                    },
                    child: AnimatedContainer(
                      duration: still ? Duration.zero : DuvetTokens.pressOut,
                      height: 104,
                      padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
                      decoration: BoxDecoration(
                        color: gesture == widget.value ? tokens.selectedFill : colors.secondary,
                        borderRadius: radius,
                        boxShadow: gesture == widget.value ? tokens.shadowControl : null,
                      ),
                      child: Column(
                        children: [
                          Expanded(
                            child: gesture == widget.value
                                ? AnimatedBuilder(
                                    animation: _loop,
                                    builder: (context, _) =>
                                        _ReplyGestureDemo(gesture: gesture, t: _loop.value, picked: true),
                                  )
                                : _ReplyGestureDemo(gesture: gesture, t: _pose, picked: false),
                          ),
                          const SizedBox(height: 8),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              text,
                              maxLines: 1,
                              style: DuvetType.label.copyWith(
                                fontSize: 14,
                                color: gesture == widget.value ? colors.foreground : colors.mutedForeground,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The app's icon on the home screen, each one a tile to pick it by, under its
/// own heading. Nothing where it can't be changed (anywhere but Android).
class _LauncherIconPicker extends StatefulWidget {
  const _LauncherIconPicker();

  @override
  State<_LauncherIconPicker> createState() => _LauncherIconPickerState();
}

class _LauncherIconPickerState extends State<_LauncherIconPicker> {
  LauncherIcon? _picked;

  @override
  void initState() {
    super.initState();
    LauncherIcon.picked().then((icon) {
      if (mounted && icon != null) setState(() => _picked = icon);
    });
  }

  Future<void> _pick(LauncherIcon icon) async {
    if (icon == _picked) return;
    final before = _picked;
    HapticFeedback.selectionClick();
    setState(() => _picked = icon);
    try {
      await icon.pick();
    } catch (e) {
      debugPrint('launcher icon: $e');
      if (mounted) setState(() => _picked = before);
    }
  }

  @override
  Widget build(BuildContext context) {
    final picked = _picked;
    if (picked == null) return const SizedBox.shrink();
    final colors = context.theme.colors;
    final tokens = context.duvet;
    final still = MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Overline(context.l10n.settingsAppIcon),
        Semantics(
          label: context.l10n.settingsAppIcon,
          explicitChildNodes: true,
          child: Row(
            children: [
              for (final (i, icon) in LauncherIcon.values.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    container: true,
                    button: true,
                    inMutuallyExclusiveGroup: true,
                    checked: icon == picked,
                    label: icon.label,
                    excludeSemantics: true,
                    onTap: () => _pick(icon),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _pick(icon),
                      child: AnimatedContainer(
                        duration: still ? Duration.zero : DuvetTokens.pressOut,
                        height: 104,
                        padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
                        decoration: BoxDecoration(
                          color: icon == picked ? tokens.selectedFill : colors.secondary,
                          borderRadius: const BorderRadius.all(Radius.circular(DuvetTokens.radiusButton)),
                          boxShadow: icon == picked ? tokens.shadowControl : null,
                        ),
                        child: Column(
                          children: [
                            Expanded(child: SvgPicture.asset(icon.asset, excludeFromSemantics: true)),
                            const SizedBox(height: 8),
                            Text(
                              icon.label,
                              maxLines: 1,
                              style: DuvetType.label.copyWith(
                                fontSize: 14,
                                color: icon == picked ? colors.foreground : colors.mutedForeground,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            context.l10n.settingsAppIconNote,
            style: DuvetType.caption.copyWith(color: colors.mutedForeground),
          ),
        ),
      ],
    );
  }
}

/// One reply gesture on a tiny bubble at [t] through its loop: slid off its
/// reply icon and back, or tapped twice with a ring for each tap.
class _ReplyGestureDemo extends StatelessWidget {
  final ReplyGesture gesture;
  final double t;
  final bool picked;
  const _ReplyGestureDemo({required this.gesture, required this.t, required this.picked});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final ink = picked ? context.duvet.accentText : colors.mutedForeground;
    final bubble = Container(
      width: 44,
      height: 22,
      decoration: BoxDecoration(
        color: picked ? ownBubble.fill : colors.mutedForeground.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(11),
      ),
    );
    if (gesture == ReplyGesture.doubleTap) {
      // Two taps in the loop's first half, then a rest.
      final tap = t < 0.5 ? (t % 0.25) / 0.25 : null;
      return Stack(
        alignment: Alignment.center,
        children: [
          bubble,
          if (tap != null)
            Transform.scale(
              scale: 0.6 + tap * 0.9,
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: ink.withValues(alpha: 1 - tap), width: 2),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(12, 14 - (tap == null ? 0 : 3 * (1 - tap))),
            child: Icon(FLucideIcons.pointer, size: 18, color: ink),
          ),
        ],
      );
    }
    final left = gesture == ReplyGesture.swipeLeft;
    // Out to the reply icon, held, then home.
    final out = t < 0.4
        ? Curves.easeOut.transform(t / 0.4)
        : t < 0.6
        ? 1.0
        : 1 - Curves.easeInOut.transform((t - 0.6) / 0.4);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          width: 84,
          height: 22,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Align(
                alignment: left ? Alignment.centerRight : Alignment.centerLeft,
                child: Opacity(
                  opacity: out,
                  child: Icon(FLucideIcons.reply, size: 16, color: ink),
                ),
              ),
              Transform.translate(offset: Offset((left ? -18 : 18) * out, 0), child: bubble),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Icon(left ? FLucideIcons.arrowLeft : FLucideIcons.arrowRight, size: 14, color: ink),
      ],
    );
  }
}
