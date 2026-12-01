import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:duvet/account.dart';
import 'package:duvet/data/appearance.dart';
import 'package:duvet/data/emoji_catalog.dart';
import 'package:duvet/data/models.dart';
import 'package:duvet/deep_links.dart';
import 'package:duvet/main.dart';
import 'package:duvet/space_admin.dart' show framedGif, saveBannerImage, saveSquareImage;
import 'package:duvet/widgets/chrome.dart';
import 'package:duvet/widgets/color_picker.dart' show ColorPick;
import 'package:duvet/widgets/rows.dart' show DuvetButton, DuvetTextField;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;

import 'support/fake_repository.dart';
import 'support/pubspec.dart';

// A dark VS Code theme, comments and trailing commas and all.
const _codeTheme = '''{
  // Cut down.
  "type": "dark",
  "colors": {"editor.foreground": "#ABB2BF"},
  "tokenColors": [
    {"scope": "keyword", "settings": {"foreground": "#C678DD"}},
  ],
}''';

class _Links implements DeepLinkSource {
  final controller = StreamController<Uri>.broadcast();
  @override
  Stream<Uri> get links => controller.stream;
}

/// M7 · Account.
void main() {
  late SemanticsHandle semantics;
  late _Links links;
  late Appearance appearance;
  late MemoryAppearanceStore store;
  // The app's own, before the tests swap in theirs.
  final cropSquare = saveSquareImage;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    EmojiCatalog.debugUse(await EmojiCatalog.load());
  });

  setUp(() {
    links = _Links();
    DeepLinkSource.instance = links;
    store = MemoryAppearanceStore();
    appearance = Appearance(store);
  });

  Future<FakeRepository> pumpApp(
    WidgetTester tester, {
    bool signedIn = true,
    void Function(FakeRepository r)? setUp,
  }) async {
    semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repository = FakeRepository(signedIn: signedIn);
    setUp?.call(repository);
    await tester.pumpWidget(DuvetApp(repository: repository, appearance: appearance));
    await tester.pumpAndSettle();
    return repository;
  }

  Future<void> tapLabel(WidgetTester tester, Pattern label) async {
    await tester.tap(find.bySemanticsLabel(label).hitTestable().last);
    await tester.pumpAndSettle();
  }

  Future<void> openYou(WidgetTester tester) async {
    await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text('You')));
    await tester.pumpAndSettle();
  }

  // A section's row on the You tab, then its page (#284).
  Future<void> openSection(WidgetTester tester, String section) async {
    await tester.ensureVisible(find.text(section));
    await tester.pumpAndSettle();
    await tester.tap(find.text(section));
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Back').last);
    await tester.pumpAndSettle();
  }

  // The profile's page, My account, open: its title in its bar, not the tab's row of that name.
  Finder editor() => find.descendant(of: find.byType(GlassTopBar), matching: find.text('My account'));

  test('password strength grows with length and kinds of characters', () {
    expect(passwordStrength('abc').score, lessThan(2));
    expect(passwordStrength('abc').hint, startsWith('Too short'));
    expect(passwordStrength('correct horse battery 9!').score, 4);
  });

  test('a moving GIF banner is cropped frame by frame and keeps moving', () {
    final gif = img.Image(width: 100, height: 100)..frameDuration = 100;
    gif.addFrame(img.Image(width: 100, height: 100)..frameDuration = 100);
    final banner = img.decodeGif(framedGif(img.encodeGif(gif), (x: 0, y: 30, w: 100, h: 40), 600, 240))!;
    expect(banner.numFrames, 2);
    expect((banner.width, banner.height), (600, 240));
  });

  testWidgets('a moving GIF cropped square keeps moving, as a GIF', (tester) async {
    final temp = Directory.systemTemp.createTempSync('duvet_temp');
    addTearDown(() => temp.deleteSync(recursive: true));
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(pathProvider, (_) async => temp.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(pathProvider, null));
    final gif = img.Image(width: 100, height: 60)..frameDuration = 100;
    gif.addFrame(img.Image(width: 100, height: 60)..frameDuration = 100);
    final path = '${temp.path}${Platform.pathSeparator}dance.gif';
    final square = await tester.runAsync(() async {
      await File(path).writeAsBytes(img.encodeGif(gif));
      final saved = await cropSquare(path, (x: 20, y: 0, w: 60, h: 60), 256);
      expect(saved, endsWith('dance.gif'));
      return img.decodeGif(await File(saved).readAsBytes())!;
    });
    expect((square!.numFrames, square.width, square.height), (2, 256, 256));
  });

  test('a moving GIF banner keeps each frame’s colours and time', () {
    // Three frames of one colour each, from a palette of its own, each shown
    // for a time of its own, as GIF makers write them.
    img.Image frame(int r, int g, int b, int ms) => img.Image(width: 100, height: 100, withPalette: true)
      ..palette!.setRgb(0, r, g, b)
      ..frameDuration = ms;
    final gif = frame(220, 30, 30, 100)
      ..addFrame(frame(30, 200, 60, 400))
      ..addFrame(frame(40, 80, 230, 700));
    final banner = img.decodeGif(framedGif(img.encodeGif(gif), (x: 0, y: 30, w: 100, h: 40), 600, 240))!;
    expect(
      [for (final f in banner.frames) (f.getPixel(300, 120).r, f.getPixel(300, 120).g, f.getPixel(300, 120).b)],
      [(220, 30, 30), (30, 200, 60), (40, 80, 230)],
    );
    expect([for (final f in banner.frames) f.frameDuration], [100, 400, 700]);
  });

  testWidgets('sign up: fields check themselves; the account verifies by its emailed link', (tester) async {
    final repository = await pumpApp(tester, signedIn: false);
    await tapLabel(tester, 'Create account');
    expect(find.text('Create your account'), findsOneWidget);
    final create = find.bySemanticsLabel('Create account');
    bool createEnabled() =>
        tester.getSemantics(create).getSemanticsData().flagsCollection.isEnabled.toString().contains('isTrue');
    // The button is past the screen's end: built, and in the semantics tree, once scrolled to.
    await tester.scrollUntilVisible(create, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(createEnabled(), isFalse);

    // Display name, username, email, password, and the password again.
    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(0), 'Alex');
    await tester.enterText(fields.at(1), 'alex.moreno');
    await tester.enterText(fields.at(2), 'alex@example.com');
    await tester.enterText(fields.at(3), 'short');
    await tester.pump();
    expect(find.text('Too short: at least 8 characters'), findsOneWidget);
    await tester.enterText(fields.at(3), 'a much longer one 9!');
    await tester.enterText(fields.at(4), 'a much longer one 8!');
    await tester.pump();
    expect(find.text('Passwords don’t match'), findsOneWidget);
    await tester.enterText(fields.at(4), 'a much longer one 9!');
    await tester.pump();
    expect(find.text('Passwords don’t match'), findsNothing);
    // Not until the terms are accepted, which say what they are.
    expect(createEnabled(), isFalse);
    await tester.ensureVisible(find.bySemanticsLabel('Terms of use'));
    await tester.pumpAndSettle();
    await tapLabel(tester, 'Terms of use');
    expect(find.textContaining('use Duvet respectfully'), findsOneWidget);
    await tapLabel(tester, 'Close');
    await tapLabel(tester, 'I agree to the Terms of use');
    expect(createEnabled(), isTrue);

    await tester.ensureVisible(create);
    await tester.pumpAndSettle();
    await tapLabel(tester, 'Create account');
    expect(repository.account.first, 'signup alex.moreno alex@example.com Alex');
    expect(find.text('Check your email'), findsOneWidget);
    expect(find.textContaining('alex@example.com'), findsOneWidget);

    await tester.enterText(find.byType(EditableText).last, 'https://duvet.chat/verify?token=abc123');
    await tapLabel(tester, 'Verify');
    expect(repository.account.last, 'verify abc123');
    expect(find.text('Check your email'), findsNothing);
    await tester.pump(const Duration(seconds: 61));
    semantics.dispose();
  });

  testWidgets('sign up takes any username the API takes: 32 characters at most; its refusal says why', (tester) async {
    final repository = await pumpApp(tester, signedIn: false, setUp: (r) => r.signUpRefused = 'That username is taken');
    await tapLabel(tester, 'Create account');
    final create = find.bySemanticsLabel('Create account');
    bool createEnabled() =>
        tester.getSemantics(create).getSemanticsData().flagsCollection.isEnabled.toString().contains('isTrue');
    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(1), 'a' * 33);
    await tester.enterText(fields.at(2), 'alex@example.com');
    await tester.enterText(fields.at(3), 'a much longer one 9!');
    await tester.enterText(fields.at(4), 'a much longer one 9!');
    await tester.pump();
    await tester.ensureVisible(find.bySemanticsLabel('I agree to the Terms of use'));
    await tester.pumpAndSettle();
    await tapLabel(tester, 'I agree to the Terms of use');
    expect(find.text('Too long: 33 of 32 characters'), findsOneWidget);
    expect(createEnabled(), isFalse);

    // Spaces, a hyphen and an accent: the app's old rule refused them, the API doesn't. Trimmed, as the API trims it.
    await tester.enterText(fields.at(1), '  Álex-M 😀  ');
    await tester.pump();
    expect(find.textContaining('Too long'), findsNothing);
    expect(createEnabled(), isTrue);
    await tester.ensureVisible(create);
    await tester.pumpAndSettle();
    await tapLabel(tester, 'Create account');
    expect(find.text('That username is taken'), findsOneWidget);

    repository.signUpRefused = null;
    await tester.ensureVisible(create);
    await tester.pumpAndSettle();
    await tapLabel(tester, 'Create account');
    expect(repository.account.first, 'signup Álex-M 😀 alex@example.com');
    await tester.pump(const Duration(seconds: 61));
    semantics.dispose();
  });

  testWidgets('forgot password sends a link; the link opens the new-password screen', (tester) async {
    final repository = await pumpApp(tester, signedIn: false);
    await tapLabel(tester, 'Sign in');
    await tapLabel(tester, 'Forgot password?');
    await tester.enterText(find.byType(EditableText), 'alex@example.com');
    await tapLabel(tester, 'Send reset link');
    expect(find.text('Link sent'), findsOneWidget);
    expect(repository.account, ['forgot alex@example.com']);

    links.controller.add(Uri.parse('https://duvet.chat/reset-password?token=t0k'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a new password'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, 'a new password 7');
    await tester.pump();
    await tapLabel(tester, 'Save password');
    expect(repository.account.last, 'reset t0k');
    await tester.pump(const Duration(seconds: 4));
    semantics.dispose();
  });

  testWidgets('a new password the server refuses says why, and the link takes another; over 72 bytes it can\'t go', (
    tester,
  ) async {
    final repository = await pumpApp(
      tester,
      signedIn: false,
      setUp: (r) => r.newPasswordRefused = 'This password is too common',
    );
    links.controller.add(Uri.parse('https://duvet.chat/reset-password?token=t0k'));
    await tester.pumpAndSettle();
    final field = find.byType(EditableText).last;
    final save = find.bySemanticsLabel('Save password');
    bool saveEnabled() =>
        tester.getSemantics(save).getSemanticsData().flagsCollection.isEnabled.toString().contains('isTrue');

    // 40 characters, 80 bytes: as sign-up, the API's 72 bytes are said before anything goes.
    await tester.enterText(field, 'é' * 40);
    await tester.pump();
    expect(find.text('Too long: 72 characters at most, fewer with accents or emoji'), findsOneWidget);
    expect(saveEnabled(), isFalse);

    await tester.enterText(field, 'Password123');
    await tester.pump();
    expect(saveEnabled(), isTrue);
    await tapLabel(tester, 'Save password');
    expect(find.text('This password is too common'), findsOneWidget);
    expect(find.text('Choose a new password'), findsOneWidget);
    expect(repository.account, isEmpty);

    // Typing another takes the refusal away, and the same link sets it.
    repository.newPasswordRefused = null;
    await tester.enterText(field, 'a new password 7');
    await tester.pump();
    expect(find.text('This password is too common'), findsNothing);
    await tapLabel(tester, 'Save password');
    expect(repository.account.last, 'reset t0k');
    await tester.pump(const Duration(seconds: 4));
    semantics.dispose();
  });

  testWidgets('verify and change-email links work while signed in', (tester) async {
    final repository = await pumpApp(tester);
    links.controller.add(Uri.parse('https://duvet.chat/verify?token=v1'));
    await tester.pumpAndSettle();
    links.controller.add(Uri.parse('https://duvet.chat/change-email?token=c1&email=new%40example.com'));
    await tester.pumpAndSettle();
    expect(repository.account, ['verify v1', 'change c1 new@example.com']);
    await tester.pump(const Duration(seconds: 4));
    semantics.dispose();
  });

  testWidgets('You: edit the display name, change email, appearance, sign out', (tester) async {
    final repository = await pumpApp(tester);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    expect(find.text('@gaby'), findsWidgets);
    await tester.enterText(find.byType(EditableText).first, 'Gabriela');
    await tester.pump();
    await tapLabel(tester, 'Save');
    // The bio wasn't touched: it isn't sent.
    expect(repository.account, ['alias Gabriela']);
    expect(find.text('Gabriela'), findsWidgets);

    await openSection(tester, 'Appearance');
    await tapLabel(tester, 'Dark');
    expect(appearance.value, ThemeMode.dark);
    expect(store.mode, 'dark');
    expect(Theme.of(tester.element(find.byType(AppearancePage))).brightness, Brightness.dark);

    expect(appearance.replyGesture, ReplyGesture.swipeLeft);
    await tester.ensureVisible(find.text('Swipe right'));
    await tapLabel(tester, 'Swipe right');
    expect(appearance.replyGesture, ReplyGesture.swipeRight);
    expect(store.replyGesture, 'swipeRight');
    await back(tester);

    await openSection(tester, 'Security');
    await tapLabel(tester, 'Change email');
    await tester.enterText(find.byType(EditableText), 'new@example.com');
    await tapLabel(tester, 'Send link');
    expect(repository.account.last, 'change-send new@example.com');
    expect(find.textContaining('Check new@example.com'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('You: a code theme from a link, applied once, then back to the default', (tester) async {
    final asked = <Uri>[];
    appearance = Appearance(
      store,
      () => MockClient((request) async {
        asked.add(request.url);
        return http.Response(request.url.path == '/theme.json' ? _codeTheme : '<html></html>', 200);
      }),
    );
    await pumpApp(tester);
    await openYou(tester);
    await openSection(tester, 'Appearance');
    // Centered: aligned to the top, the row would sit under the bar.
    await Scrollable.ensureVisible(tester.element(find.text('Code theme')), alignment: 0.5);
    await tester.pumpAndSettle();
    await tapLabel(tester, 'Code theme, GitHub');

    // Not a theme: said inline, and nothing changes.
    await tester.enterText(find.byType(EditableText).last, 'https://example.com/page');
    await tapLabel(tester, 'Apply');
    expect(find.text('Couldn’t read a VS Code theme there'), findsOneWidget);
    expect(appearance.codeTheme, isNull);
    expect(store.codeTheme, isNull);

    await tester.enterText(find.byType(EditableText).last, 'https://example.com/theme.json');
    await tapLabel(tester, 'Apply');
    expect(find.text('Couldn’t read a VS Code theme there'), findsNothing);
    expect(appearance.codeTheme?.dark, isTrue);
    expect(appearance.codeTheme?.styles['keyword']?.color, const Color(0xFFC678DD));
    expect(store.codeTheme?.url, 'https://example.com/theme.json');
    expect(store.codeTheme?.json, _codeTheme);
    // Azure bubbles are dark too.
    expect(find.text('Used in dark mode and on your bubbles'), findsOneWidget);
    expect(asked, hasLength(2));

    await tapLabel(tester, 'Use the default');
    expect(appearance.codeTheme, isNull);
    expect(store.codeTheme, isNull);
    expect(asked, hasLength(2), reason: 'the default needs no fetch');
    semantics.dispose();
  });

  testWidgets('You: reset password emails a link, and says why when refused', (tester) async {
    final repository = await pumpApp(tester);
    await openYou(tester);
    await openSection(tester, 'Security');
    // It asks first: Cancel sends nothing.
    await tapLabel(tester, 'Reset password');
    expect(find.text('Reset your password?'), findsOneWidget);
    await tapLabel(tester, 'Cancel');
    expect(repository.account, isEmpty);

    await tapLabel(tester, 'Reset password');
    await tapLabel(tester, 'Send link');
    expect(repository.account, ['send reset password']);
    expect(find.text('We emailed you a link to set a new password'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    repository.resetPasswordRefused = 'Too many emails, try again later';
    await tapLabel(tester, 'Reset password');
    await tapLabel(tester, 'Send link');
    expect(repository.account, ['send reset password'], reason: 'nothing sent');
    expect(find.text('Too many emails, try again later'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    semantics.dispose();
  });

  // #293: bubbles are azure, as on the desktop, which has no such setting.
  testWidgets('You: no colour to pick for your bubbles', (tester) async {
    await pumpApp(tester);
    await openYou(tester);
    await openSection(tester, 'Appearance');
    expect(find.text('YOUR BUBBLES'), findsNothing);
    expect(find.text('Looks good to me'), findsNothing);
    expect(find.byType(ColorPick), findsNothing);
    semantics.dispose();
  });

  // #401: Licenses, a section apart, opens Flutter's licence page, under the app's name and version.
  testWidgets('You: Licenses opens the licence page', (tester) async {
    // With no notice in its registry, as a test's binding leaves it: test/licenses_test.dart reads them.
    await pumpApp(tester);
    await openYou(tester);
    await openSection(tester, 'Licenses');
    expect(find.byType(LicensePage), findsOneWidget);
    expect(find.descendant(of: find.byType(LicensePage), matching: find.text('Duvet')), findsOneWidget);
    expect(find.descendant(of: find.byType(LicensePage), matching: find.text(pubspecVersion())), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('edit profile: the bio counts an emoji as one, stops at 190, and saves', (tester) async {
    final repository = await pumpApp(tester);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    final bio = find.byType(EditableText).at(1);
    expect(find.text('0 of 190 characters'), findsOneWidget);

    // Trimmed, and by code points: 😀 is one, where its UTF-16 is two.
    await tester.enterText(bio, '  Night runner 😀 ');
    await tester.pump();
    expect(find.text('14 of 190 characters'), findsOneWidget);

    bool saveEnabled() =>
        tester.getSemantics(find.bySemanticsLabel('Save').last).flagsCollection.isEnabled.toString().contains('isTrue');
    await tester.enterText(bio, '😀' * 191);
    await tester.pump();
    expect(find.text('Too long: 191 of 190 characters'), findsOneWidget);
    expect(saveEnabled(), isFalse);
    await tester.enterText(bio, '😀' * 190);
    await tester.pump();
    expect(find.text('190 of 190 characters'), findsOneWidget);
    expect(saveEnabled(), isTrue);

    await tester.enterText(bio, '  Night runner 😀 ');
    await tapLabel(tester, 'Save');
    expect(repository.account, ['alias Gaby', 'bio Night runner 😀']);
    expect(repository.profile.value!.bio, 'Night runner 😀');

    // Cleared: an empty bio goes, as the API clears it.
    await tapLabel(tester, 'Edit');
    expect(find.text('Night runner 😀'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).at(1), ' ');
    await tester.pump();
    await tapLabel(tester, 'Save');
    expect(repository.account.last, 'bio ');
    expect(repository.profile.value!.bio, isNull);
    semantics.dispose();
  });

  testWidgets('You: the status switch chooses do not disturb, and says when it can\'t', (tester) async {
    final repository = await pumpApp(tester);
    await openYou(tester);
    bool checked(String label) =>
        tester.getSemantics(find.bySemanticsLabel(label).last).flagsCollection.isChecked.toString().contains('isTrue');
    expect(checked('Online'), isTrue);

    // Shown at once, while the server takes it.
    final hold = repository.holdStatus = Completer<void>();
    await tester.tap(find.bySemanticsLabel('Do not disturb').last);
    await tester.pump();
    expect(checked('Do not disturb'), isTrue);
    hold.complete();
    await tester.pumpAndSettle();
    expect(repository.account, ['status doNotDisturb']);
    expect(repository.profile.value!.status, Presence.doNotDisturb);
    expect(checked('Do not disturb'), isTrue);

    // Refused: back to what it was, saying why.
    repository.statusRefused = 'This server can’t set a status yet: it needs the latest API';
    await tapLabel(tester, 'Online');
    expect(repository.account.last, 'status online');
    expect(checked('Do not disturb'), isTrue);
    expect(find.text('This server can’t set a status yet: it needs the latest API'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    semantics.dispose();
  });

  testWidgets('edit profile keeps working when the keyboard changes the screen\'s padding', (tester) async {
    await pumpApp(tester);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    await tester.enterText(find.byType(EditableText).first, 'Gabriela');
    // The keyboard opens over the gesture bar: the bottom padding goes.
    tester.view.padding = const FakeViewPadding(bottom: 34 * 3);
    await tester.pump();
    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // The field, and the card above it showing the name as typed.
    expect(find.text('Gabriela'), findsNWidgets(2));
    semantics.dispose();
  });

  // The frames cropped, each with the size of the picture made of it.
  final crops = <String>[];

  // A 400 × 200 picture, which the picker hands over; what's cropped of it is
  // saved beside it as avatar.png or banner.png.
  Future<String> pickable(WidgetTester tester) async {
    crops.clear();
    saveSquareImage = (path, crop, side) async {
      crops.add('${crop.w.round()}x${crop.h.round()} as ${side}x$side');
      return File(path).copySync(path.replaceFirst('me.png', 'avatar.png')).path;
    };
    saveBannerImage = (path, crop) async {
      crops.add('${crop.w.round()}x${crop.h.round()} as 600x240');
      return File(path).copySync(path.replaceFirst('me.png', 'banner.png')).path;
    };
    final dir = Directory.systemTemp.createTempSync('duvet_crop');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/me.png';
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 400, 200), Paint()..color = const Color(0xFF2F5FE0));
      final image = await recorder.endRecording().toImage(400, 200);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(path).writeAsBytesSync(png!.buffer.asUint8List());
    });
    pickProfilePicture = () async => path;
    return path;
  }

  // Picks the picture for [label] (Change profile photo, Change banner) from
  // its sheet and crops it as it opens.
  Future<void> cropPicture(WidgetTester tester, String label) async {
    await tapLabel(tester, label);
    await tester.tap(find.bySemanticsLabel('Choose photo'));
    // The picture decodes on the real clock.
    for (var i = 0; i < 20 && find.byType(InteractiveViewer).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 500));
    await tapLabel(tester, 'Use');
  }

  testWidgets('a new avatar and banner, cropped to their frames, go up on Save', (tester) async {
    final repository = await pumpApp(tester);
    final path = await pickable(tester);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    await cropPicture(tester, 'Change profile photo');
    await cropPicture(tester, 'Change banner');
    // A square from the 400 × 200 picture, its full height, made 256 square;
    // a banner 5 to 2, its full width, made 600 × 240, as the desktop's.
    expect(crops, ['200x200 as 256x256', '400x160 as 600x240']);
    expect(repository.account, isEmpty);

    // The cropped pictures go up, then the rest.
    await tapLabel(tester, 'Save');
    final dir = File(path).parent.path;
    expect(repository.account, ['avatar $dir/avatar.png', 'banner $dir/banner.png', 'alias Gaby']);
    expect(editor(), findsNothing);
    semantics.dispose();
  });

  testWidgets('Cancel asks first, then drops the pictures picked: nothing goes up', (tester) async {
    final repository = await pumpApp(tester);
    await pickable(tester);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    await cropPicture(tester, 'Change profile photo');
    await tapLabel(tester, 'Cancel');
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tapLabel(tester, 'Discard');
    expect(editor(), findsNothing);
    expect(repository.account, isEmpty);
    semantics.dispose();
  });

  // Signed in with an avatar of their own: after the sign-in, which sets the
  // profile.
  Future<FakeRepository> pumpWithAvatar(WidgetTester tester) async {
    final repository = await pumpApp(tester);
    repository.profile.value = Profile(
      id: FakeRepository.me.id,
      username: 'gaby',
      alias: 'Gaby',
      avatarUrl: 'https://example.invalid/me.png',
    );
    await tester.pumpAndSettle();
    return repository;
  }

  testWidgets('a removed avatar goes on Save, before the rest', (tester) async {
    final repository = await pumpWithAvatar(tester);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    // No banner: its sheet has none to remove.
    await tapLabel(tester, 'Change banner');
    expect(find.bySemanticsLabel('Remove banner'), findsNothing);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await tapLabel(tester, 'Change profile photo');
    await tapLabel(tester, 'Remove profile photo');
    await tapLabel(tester, 'Change profile photo');
    expect(find.bySemanticsLabel('Remove profile photo'), findsNothing);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(repository.account, isEmpty);

    await tapLabel(tester, 'Save');
    expect(repository.account, ['remove avatar', 'alias Gaby']);
    expect(repository.profile.value!.avatarUrl, isNull);
    expect(editor(), findsNothing);
    semantics.dispose();
  });

  testWidgets('a removal Cancel discards takes nothing away', (tester) async {
    final repository = await pumpWithAvatar(tester);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    await tapLabel(tester, 'Change profile photo');
    await tapLabel(tester, 'Remove profile photo');
    await tapLabel(tester, 'Cancel');
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tapLabel(tester, 'Discard');
    expect(editor(), findsNothing);
    expect(repository.account, isEmpty);
    expect(repository.profile.value!.avatarUrl, isNotNull);
    semantics.dispose();
  });

  testWidgets('leaving an edited profile asks first; Keep editing keeps the edit, unedited leaves at once', (
    tester,
  ) async {
    final repository = await pumpApp(tester);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    await tapLabel(tester, 'Cancel');
    expect(find.text('Unsaved changes'), findsNothing);
    expect(editor(), findsNothing);

    await tapLabel(tester, 'Edit');
    await tester.enterText(find.byType(EditableText).first, 'Gabriela');
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tapLabel(tester, 'Keep editing');
    expect(editor(), findsOneWidget);
    // The field, and the card above it showing the name as typed.
    expect(find.text('Gabriela'), findsNWidgets(2));
    await tapLabel(tester, 'Save');
    expect(repository.account, ['alias Gabriela']);
    expect(editor(), findsNothing);
    semantics.dispose();
  });

  testWidgets('a picture the server refuses says why, and stays to try again', (tester) async {
    final repository = await pumpApp(tester);
    final path = await pickable(tester);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    await cropPicture(tester, 'Change profile photo');
    repository.pictureRefused = 'File is too large';
    await tapLabel(tester, 'Save');
    expect(find.text('File is too large'), findsOneWidget);
    expect(editor(), findsOneWidget);
    expect(repository.account, isEmpty);

    repository.pictureRefused = null;
    await tester.pump(const Duration(seconds: 4));
    await tapLabel(tester, 'Save');
    expect(repository.account, ['avatar ${File(path).parent.path}/avatar.png', 'alias Gaby']);
    semantics.dispose();
  });

  testWidgets('a picture going up shows how far it is', (tester) async {
    final repository = await pumpApp(tester);
    await pickable(tester);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    await cropPicture(tester, 'Change profile photo');
    repository.holdUploads = Completer();
    await tapLabel(tester, 'Save');
    expect(find.text('Uploading · 0%'), findsOneWidget);
    repository.lastUpload!(0.42);
    await tester.pump();
    expect(find.text('Uploading · 42%'), findsOneWidget);
    repository.holdUploads!.complete();
    await tester.pumpAndSettle();
    expect(editor(), findsNothing);
    semantics.dispose();
  });

  testWidgets('a photo cropped again shows its new crop, not the last one', (tester) async {
    await pumpApp(tester);
    final blue = await pickable(tester);
    // The pictures' paths as the platform writes them: the app takes a
    // picture's name from its path.
    final sep = Platform.pathSeparator;
    pickProfilePicture = () async => '${File(blue).parent.path}${sep}me.png';
    // Cropped and saved by the app, in a temporary folder of the test's.
    final temp = Directory.systemTemp.createTempSync('duvet_temp');
    addTearDown(() => temp.deleteSync(recursive: true));
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(pathProvider, (_) async => temp.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(pathProvider, null));
    final saved = <String>[];
    saveSquareImage = (path, crop, side) async {
      final square = await cropSquare(path, crop, side);
      saved.add(square);
      return square;
    };
    // Another photo of the same name, as the picker names a copy of one
    // photo picked twice: red where the first is blue.
    final red = '${Directory.systemTemp.createTempSync('duvet_crop').path}${sep}me.png';
    addTearDown(() => File(red).parent.deleteSync(recursive: true));
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 400, 200), Paint()..color = const Color(0xFFE02F2F));
      final image = await recorder.endRecording().toImage(400, 200);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(red).writeAsBytesSync(png!.buffer.asUint8List());
    });

    // The page's photo of the crop saved last: its picture, once read on the
    // real clock, and its middle pixel's colour.
    ui.Image? shown() {
      final raw = find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is Image && w.image is FileImage && (w.image as FileImage).file.path == saved.last,
        ),
        matching: find.byType(RawImage),
      );
      return raw.evaluate().isEmpty ? null : tester.widget<RawImage>(raw).image;
    }

    Future<void> realClockUntil(bool Function() done) async {
      for (var i = 0; i < 60 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
    }

    Future<(int, int, int)> middle() async {
      await realClockUntil(() => shown() != null);
      final image = shown()!;
      final pixels = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
      final at = 4 * (image.width * (image.height ~/ 2) + image.width ~/ 2);
      return (pixels.getUint8(at), pixels.getUint8(at + 1), pixels.getUint8(at + 2));
    }

    await openYou(tester);
    await tapLabel(tester, 'Edit');
    await cropPicture(tester, 'Change profile photo');
    await realClockUntil(() => saved.length == 1);
    expect(await middle(), (0x2F, 0x5F, 0xE0));

    pickProfilePicture = () async => red;
    await cropPicture(tester, 'Change profile photo');
    await realClockUntil(() => saved.length == 2);
    expect(await middle(), (0xE0, 0x2F, 0x2F));
    semantics.dispose();
  });

  testWidgets('edit profile changes the username: 32 characters at most, as the API takes it; a taken one says so', (
    tester,
  ) async {
    final repository = await pumpApp(tester);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    bool saveEnabled() =>
        tester.getSemantics(find.bySemanticsLabel('Save').last).flagsCollection.isEnabled.toString().contains('isTrue');
    // Display name, about me, username.
    final name = find.byType(EditableText).at(2);
    await tester.ensureVisible(name);
    await tester.pumpAndSettle();

    await tester.enterText(name, 'g' * 33);
    await tester.pump();
    expect(find.text('Too long: 33 of 32 characters'), findsOneWidget);
    expect(saveEnabled(), isFalse);
    // Empty keeps the one there: nothing to save.
    await tester.enterText(name, '  ');
    await tester.pump();
    expect(saveEnabled(), isFalse);

    // Any the API takes, trimmed; the preview shows it before Save.
    await tester.enterText(name, '  Gaby R.  ');
    await tester.pump();
    expect(find.text('@Gaby R.'), findsOneWidget);
    repository.profileRefused = 'That username is taken';
    await tapLabel(tester, 'Save');
    expect(find.text('That username is taken'), findsOneWidget);
    repository.profileRefused = null;
    // The toast gone, Save is there to tap again.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tapLabel(tester, 'Save');
    expect(repository.account, ['alias Gaby', 'username Gaby R.']);
    expect(repository.profile.value!.username, 'Gaby R.');
    semantics.dispose();
  });

  testWidgets('the display name takes 32 characters at most, as the API does', (tester) async {
    final repository = await pumpApp(tester);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    bool saveEnabled() =>
        tester.getSemantics(find.bySemanticsLabel('Save').last).flagsCollection.isEnabled.toString().contains('isTrue');
    final name = find.byType(EditableText).first;

    await tester.enterText(name, 'a' * 33);
    await tester.pump();
    expect(find.text('Too long: 33 of 32 characters'), findsOneWidget);
    expect(saveEnabled(), isFalse);
    // Trimmed, and by code points: 😀 is one.
    await tester.enterText(name, '  ${'😀' * 32}  ');
    await tester.pump();
    expect(find.textContaining('Too long'), findsNothing);
    expect(saveEnabled(), isTrue);

    // The API's own reason, should it refuse anyway.
    repository.profileRefused = 'Display name must be at most 32 characters';
    await tapLabel(tester, 'Save');
    expect(find.text('Display name must be at most 32 characters'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    semantics.dispose();
  });

  // #291: Delete account, at the foot of My account, open.
  Future<FakeRepository> openDeletion(WidgetTester tester, {void Function(FakeRepository r)? setUp}) async {
    final repository = await pumpApp(tester, setUp: setUp);
    await openYou(tester);
    await tapLabel(tester, 'Edit');
    await tester.ensureVisible(find.text('Delete account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();
    return repository;
  }

  Finder deleteButton() => find.widgetWithText(DuvetButton, 'Delete account');

  Future<void> deleteWith(WidgetTester tester, String password) async {
    await tester.enterText(find.byType(EditableText).last, password);
    await tester.pump();
    await tester.tap(deleteButton());
    await tester.pumpAndSettle();
  }

  testWidgets('Delete account says what goes, takes the password, then signs out', (tester) async {
    final repository = await openDeletion(tester);
    expect(find.text('Delete your account?'), findsOneWidget);
    expect(find.textContaining('can’t be undone'), findsOneWidget);
    expect(find.textContaining('“Deleted user”'), findsOneWidget);
    expect(find.textContaining('you leave your groups'), findsOneWidget);
    expect(find.textContaining('must be handed on or deleted first'), findsOneWidget);
    expect(tester.widget<DuvetButton>(deleteButton()).onPressed, isNull, reason: 'not without the password');

    await deleteWith(tester, 'hunter22');
    expect(repository.account, ['delete-account hunter22']);
    // Gone: the welcome screen, with no page of the account left over it.
    expect(repository.profile.value, isNull);
    expect(find.text('Talk with your people.'), findsOneWidget);
    expect(find.text('Delete your account?'), findsNothing);
    expect(editor(), findsNothing);
    semantics.dispose();
  });

  testWidgets('a deletion the server refuses says why, and the account stays', (tester) async {
    final repository = await openDeletion(
      tester,
      setUp: (r) => r.deletionRefusals.add(const ActionFailed('Invalid password')),
    );
    await deleteWith(tester, 'wrong');
    expect(find.text('Invalid password'), findsOneWidget);
    expect(repository.profile.value, isNotNull);
    expect(find.text('Delete your account?'), findsOneWidget, reason: 'it stays open, to try again');
    semantics.dispose();
  });

  testWidgets('an account that owns places lists them, each opening where it\'s handed on, and stays', (tester) async {
    final repository = await openDeletion(
      tester,
      setUp: (r) {
        r.deletionRefusals.add(
          const AccountOwnsPlaces(
            spaces: [(id: 's-guild', name: 'Design Guild')],
            teams: [(id: 't-acme', name: 'Acme')],
          ),
        );
        r.teamList = [DevTeam(id: 't-acme', name: 'Acme', ownerId: FakeRepository.me.id)];
      },
    );
    await deleteWith(tester, 'hunter22');
    expect(repository.account, ['delete-account hunter22']);
    expect(repository.profile.value, isNotNull);
    expect(find.text('Hand these on or delete them first'), findsOneWidget);

    await tapLabel(tester, 'Design Guild, Space');
    expect(find.descendant(of: find.byType(GlassTopBar), matching: find.text('Space settings')), findsOneWidget);
    await back(tester);
    await tapLabel(tester, 'Acme, Team');
    expect(find.descendant(of: find.byType(GlassTopBar), matching: find.text('Acme')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('with a bucket of their own active, storage shows it, then the default storage and every bucket', (
    tester,
  ) async {
    // Before the app starts: the Attachments page reads the storage as it opens.
    await pumpApp(
      tester,
      setUp: (r) => r.usage = const StorageInfo(
        used: 0,
        max: 5 * 1024 * 1024 * 1024,
        buckets: [
          Bucket(id: 'b-1', name: 'Backblaze', used: 3 * 1024 * 1024, active: true),
          Bucket(id: 'b-2', name: 'Old R2', used: 1024 * 1024, max: 10 * 1024 * 1024),
        ],
      ),
    );
    await openYou(tester);
    await openSection(tester, 'Attachments');
    // The active bucket first: it keeps the uploads.
    final active = find.bySemanticsLabel('Your own storage, Backblaze: 3.0 MB used · no quota');
    final standard = find.bySemanticsLabel(RegExp(r'^Default storage: 0 B of 5\.0 GB used'));
    expect(active, findsOneWidget);
    expect(standard, findsOneWidget);
    expect(tester.getTopLeft(active).dy, lessThan(tester.getTopLeft(standard).dy));
    expect(find.text('YOUR BUCKETS'), findsOneWidget);
    expect(find.text('3.0 MB used · Active'), findsOneWidget);
    expect(find.text('1.0 MB of 10.0 MB · Off'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('my files: storage by kind, filters, delete', (tester) async {
    final repository = await pumpApp(tester);
    repository.files = [
      MyFile(
        id: 'f1',
        name: 'room.jpg',
        contentType: 'image/jpeg',
        sizeBytes: 3 * 1024 * 1024,
        createdAt: DateTime(2026, 10, 1),
        url: 'https://x/room.jpg',
      ),
      MyFile(
        id: 'f2',
        name: 'voice-note.ogg',
        contentType: 'audio/ogg',
        sizeBytes: 200 * 1024,
        createdAt: DateTime(2026, 10, 2),
        url: 'https://x/v.ogg',
      ),
    ];
    repository.usage = const StorageInfo(used: 3 * 1024 * 1024 + 200 * 1024, max: 5 * 1024 * 1024 * 1024);
    await openYou(tester);
    await openSection(tester, 'Attachments');
    expect(find.bySemanticsLabel(RegExp(r'^3\.2 MB of 5\.0 GB used: images 3\.0 MB')), findsOneWidget);
    await tester.ensureVisible(find.text('Voice'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voice'));
    await tester.pumpAndSettle();
    expect(find.text('room.jpg'), findsNothing);
    await tester.ensureVisible(find.text('All'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await tapLabel(tester, 'Delete room.jpg');
    await tapLabel(tester, 'Delete file');
    expect(repository.account, ['delete f1']);
    expect(find.text('room.jpg'), findsNothing);
    semantics.dispose();
  });

  // mobile#24: the user's own buckets, their files by storage, and moving them from one storage to another.
  group('storage', () {
    const mb = 1024 * 1024;
    MyFile file(String id, String name, String type, {int size = mb}) => MyFile(
      id: id,
      name: name,
      contentType: type,
      sizeBytes: size,
      createdAt: DateTime(2026, 11, 20),
      url: 'https://x/$name',
    );
    final me = FakeRepository.me.id;

    Future<FakeRepository> pumpStorage(WidgetTester tester, {void Function(FakeRepository r)? setUp}) async {
      final repository = await pumpApp(
        tester,
        setUp: (r) {
          r.files = [
            file('f1', 'poster.png', 'image/png', size: 3 * mb),
            file('f2', 'note.ogg', 'audio/ogg'),
            file('f3', 'report.pdf', 'application/pdf', size: 2 * mb),
          ];
          r.fileStorage['f1'] = 'b-bb';
          r.usage = const StorageInfo(
            used: 3 * mb,
            max: 5 * 1024 * mb,
            uploadLimit: 25 * mb,
            buckets: [
              Bucket(
                id: 'b-bb',
                name: 'Backblaze',
                region: 'auto',
                endpoint: 'https://s3.example.com',
                bucketName: 'bb',
                accessKey: 'key',
                used: 3 * mb,
                active: true,
              ),
              Bucket(id: 'b-r2', name: 'Old R2', max: 10 * 1024 * mb),
            ],
          );
          setUp?.call(r);
        },
      );
      await openYou(tester);
      await openSection(tester, 'Attachments');
      return repository;
    }

    // Scrolled to on the page first, from its top: its list builds what's in view.
    Future<void> tapOn(WidgetTester tester, Pattern label) async {
      final page = find.byType(Scrollable).first;
      final found = find.bySemanticsLabel(label);
      await tester.drag(page, const Offset(0, 10000));
      await tester.pumpAndSettle();
      for (var i = 0; i < 30 && found.evaluate().isEmpty; i++) {
        await tester.drag(page, const Offset(0, -200));
        await tester.pumpAndSettle();
      }
      await Scrollable.ensureVisible(tester.element(found.first), alignment: 0.5);
      await tester.pumpAndSettle();
      await tapLabel(tester, label);
    }

    // A form field by its label, scrolled into the form's list.
    Future<void> fill(WidgetTester tester, String label, String text) async {
      final field = find.widgetWithText(DuvetTextField, label);
      await tester.scrollUntilVisible(
        field,
        200,
        scrollable: find.descendant(of: find.byType(ListView).last, matching: find.byType(Scrollable)).first,
      );
      await tester.enterText(find.descendant(of: field, matching: find.byType(EditableText)), text);
      await tester.pump();
    }

    // The sheet's button, under its title of the same words.
    Future<void> move(WidgetTester tester, String label) async {
      await tester.tap(find.bySemanticsLabel(label).hitTestable().last);
      await tester.pumpAndSettle();
    }

    testWidgets('their buckets are added, edited, and turned on and off from the page', (tester) async {
      final repository = await pumpStorage(tester);
      await tapOn(tester, RegExp(r'^Old R2, '));
      await tapLabel(tester, 'Activate');
      expect(repository.account.last, 'bucket on b-r2');
      // Read again: Old R2 keeps the uploads now, and Backblaze doesn't.
      expect(find.text('0 B of 10.0 GB · Active'), findsOneWidget);
      expect(find.text('3.0 MB used · Off'), findsOneWidget);

      await tapOn(tester, RegExp(r'^Backblaze, '));
      await tapLabel(tester, 'Edit');
      expect(find.text('Leave it empty to keep the current one'), findsOneWidget);
      await fill(tester, 'Name', 'Backblaze B2');
      await tapLabel(tester, 'Save');
      expect(repository.account.last, 'bucket* b-bb Backblaze B2 region=auto path=false max=null limit=null secret=');

      await tapOn(tester, 'Add a bucket');
      await fill(tester, 'Name', 'MinIO');
      await fill(tester, 'Endpoint', 'https://minio.example.com');
      await fill(tester, 'Bucket name', 'files');
      await fill(tester, 'Access key ID', 'minio');
      await fill(tester, 'Secret access key', 's3cret');
      await tapLabel(tester, 'Save');
      await tapLabel(tester, 'Yes, add bucket');
      expect(repository.account.last, 'bucket+ MinIO region= path=false max=null limit=null secret=s3cret');
      expect(find.bySemanticsLabel(RegExp(r'^MinIO, ')), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a bucket that holds files is emptied first: its files moved, or deleted with it', (tester) async {
      final repository = await pumpStorage(tester);
      await tapOn(tester, RegExp(r'^Backblaze, '));
      await tapLabel(tester, 'Delete');
      await tapLabel(tester, 'Delete bucket');
      expect(repository.account.last, 'bucket- b-bb');
      expect(find.text('This bucket has 1 file'), findsOneWidget);
      // Moved: every one of its files, from it.
      await tapLabel(tester, 'Move them to…');
      expect(find.text('From Backblaze · 3.0 MB'), findsOneWidget);
      await tapLabel(tester, 'Cancel');

      await tapOn(tester, RegExp(r'^Backblaze, '));
      await tapLabel(tester, 'Delete');
      await tapLabel(tester, 'Delete bucket');
      await tapLabel(tester, 'Delete them');
      expect(repository.account.last, 'bucket- b-bb with files');
      expect(find.bySemanticsLabel(RegExp(r'^Backblaze, ')), findsNothing);
      expect(find.text('poster.png'), findsNothing);
      semantics.dispose();
    });

    testWidgets('one storage\'s files are picked and moved, and the transfer shows how far it is and how it ended', (
      tester,
    ) async {
      final repository = await pumpStorage(tester);
      expect(repository.transferCalls, ['load mine']);
      await tapOn(tester, 'Default storage');
      expect(find.text('poster.png'), findsNothing, reason: 'in Backblaze');
      await tapOn(tester, RegExp(r'^note\.ogg, '));
      expect(find.text('1 file selected · 1.0 MB'), findsOneWidget);

      await tapLabel(tester, 'Move to…');
      // Where the uploads go first: Backblaze.
      expect(find.text('1.0 MB to move · no size limit'), findsOneWidget);
      await tapLabel(tester, 'Old R2');
      expect(find.text('1.0 MB to move · 10.0 GB free'), findsOneWidget);
      await move(tester, 'Move 1 file');
      expect(repository.transferCalls.last, 'start mine default>b-r2 ids=f2 kinds=null');
      // Some files only: the uploads still go where they went.
      expect(repository.account, isNot(contains('bucket on b-r2')));
      expect(find.text('1 file selected · 1.0 MB'), findsNothing);
      expect(find.bySemanticsLabel(RegExp(r'^Waiting to move to Old R2, 0 of 1 file · 0%')), findsOneWidget);

      StorageTransfer state(TransferStatus status, {int movedBytes = 0}) => StorageTransfer(
        id: 't-2',
        ownerId: me,
        startedBy: me,
        targetBucketId: 'b-r2',
        status: status,
        totalFiles: 1,
        totalBytes: mb,
        movedBytes: movedBytes,
      );
      repository.transferUpdate(state(TransferStatus.moving, movedBytes: mb ~/ 2));
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Moving to Old R2, 0 of 1 file · 50%. From Default storage · 512.0 KB of 1.0 MB moved'),
        findsOneWidget,
      );
      await tapOn(tester, 'Cancel');
      expect(repository.transferCalls.last, 'cancel t-2');
      expect(find.text('Cancelling…'), findsOneWidget);

      repository.transferUpdate(state(TransferStatus.cancelled, movedBytes: mb ~/ 2));
      await tester.pumpAndSettle();
      expect(find.text('Moving files to Old R2 was cancelled. 0 of 1 file moved.'), findsOneWidget);
      await tapOn(tester, 'Dismiss');
      expect(find.textContaining('was cancelled'), findsNothing);
      semantics.dispose();
    });

    testWidgets('all of a storage\'s files move as the whole storage, and the target can keep the uploads', (
      tester,
    ) async {
      final repository = await pumpStorage(tester);
      await tapOn(tester, 'Default storage');
      await tapOn(tester, 'Select all');
      expect(find.text('2 files selected · 3.0 MB'), findsOneWidget);
      await tapLabel(tester, 'Move to…');
      await tapLabel(tester, 'Old R2');
      // Every file of the storage: making the target active is on.
      await move(tester, 'Move 2 files');
      expect(repository.transferCalls.last, 'start mine default>b-r2 ids=null kinds=null');
      expect(repository.account.last, 'bucket on b-r2');
      semantics.dispose();
    });

    testWidgets('a move that doesn\'t fit says how much more it needs, and starts nothing', (tester) async {
      final repository = await pumpStorage(
        tester,
        setUp: (r) => r.noRoom = const NotEnoughRoom('Not enough room in the target', 9 * mb),
      );
      await tapOn(tester, 'Default storage');
      await tapOn(tester, RegExp(r'^note\.ogg, '));
      await tapLabel(tester, 'Move to…');
      await move(tester, 'Move 1 file');
      expect(find.text('Not enough room in the target: 9.0 MB more needed'), findsOneWidget);
      expect(repository.transfers.value, isEmpty);
      semantics.dispose();
    });

    testWidgets('while one of their transfers runs, no other starts', (tester) async {
      final repository = await pumpStorage(tester);
      repository.transferUpdate(
        StorageTransfer(id: 't-9', ownerId: me, startedBy: me, status: TransferStatus.moving, totalFiles: 4),
        live: false,
      );
      await tester.pumpAndSettle();
      await tapOn(tester, 'Default storage');
      await tapOn(tester, RegExp(r'^note\.ogg, '));
      expect(find.text('Wait for the transfer under way to end.'), findsOneWidget);
      expect(tester.widget<DuvetButton>(find.widgetWithText(DuvetButton, 'Move to…')).onPressed, isNull);

      await tapOn(tester, RegExp(r'^Old R2, '));
      await tapLabel(tester, 'Move files…');
      expect(find.text('Wait for the transfer under way to end.'), findsWidgets);
      expect(repository.transferCalls, isNot(contains(startsWith('start'))));
      await tester.pump(const Duration(seconds: 4));
      semantics.dispose();
    });

    testWidgets('a transfer that left files behind says which, and why', (tester) async {
      final repository = await pumpStorage(tester);
      repository.failedFiles['t-5'] = [(id: 'a-9', name: 'big.ogg', size: 70 * mb, error: 'too large for the target')];
      StorageTransfer state(TransferStatus status) => StorageTransfer(
        id: 't-5',
        ownerId: me,
        startedBy: me,
        targetBucketId: 'b-bb',
        status: status,
        totalFiles: 3,
        movedFiles: status == TransferStatus.done ? 2 : 0,
        failedFiles: status == TransferStatus.done ? 1 : 0,
      );
      repository.transferUpdate(state(TransferStatus.moving), live: false);
      repository.transferUpdate(state(TransferStatus.done));
      await tester.pumpAndSettle();
      expect(find.text('Moved 2 of 3 files to Backblaze.\n1 failed'), findsOneWidget);
      await tapLabel(tester, 'Show files');
      expect(find.text('1 file stays where it was.'), findsOneWidget);
      expect(find.text('big.ogg'), findsOneWidget);
      expect(find.text('70.0 MB · too large for the target'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('all their files are deleted, wherever they are', (tester) async {
      final repository = await pumpStorage(tester);
      await tapOn(tester, 'Delete all files');
      expect(
        find.text('Delete all 3 of your files? They go from every message they’re in. This can’t be undone.'),
        findsOneWidget,
      );
      await tapLabel(tester, 'Delete all files');
      expect(repository.account.last, 'delete all');
      expect(find.text('No files'), findsOneWidget);
      semantics.dispose();
    });
  });
}
