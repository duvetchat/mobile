import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:duvet/e2e/notices.dart';
import 'package:duvet/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';

// The app's words (lib/l10n): app_en.arb the template, app_es.arb Spanish key for key, as gen-l10n reads them.
Map<String, String> _messages(String file) => {
  for (final MapEntry(:key, :value) in (jsonDecode(File('lib/l10n/$file').readAsStringSync()) as Map).entries)
    if (!(key as String).startsWith('@')) key: value as String,
};

/// What a translation must keep of an ICU message: its arguments, and each select's cases (`place=room`), which are
/// the values the code passes. A plural's cases are each language's own, and a Spanish plural may stand where the
/// English needs none.
Set<String> _shape(String message) {
  final shape = <String>{};
  var at = 0;
  late void Function(int depth) text;
  void argument(int depth) {
    final head = RegExp(r'\s*(\w+)\s*(?:,\s*(\w+)\s*,?)?').matchAsPrefix(message, at)!;
    final (name, kind) = (head[1]!, head[2]);
    shape.add(name);
    at = head.end;
    if (kind == 'plural' || kind == 'select') {
      final cases = RegExp(r'\s*(=?\w+)\s*\{');
      for (var c = cases.matchAsPrefix(message, at); c != null; c = cases.matchAsPrefix(message, at)) {
        if (kind == 'select') shape.add('$name=${c[1]}');
        at = c.end;
        text(depth + 1);
      }
      at = RegExp(r'\s*\}').matchAsPrefix(message, at)!.end;
    } else {
      at = message.indexOf('}', at) + 1;
    }
  }

  text = (depth) {
    while (at < message.length) {
      final c = message[at++];
      if (c == '{') {
        argument(depth);
      } else if (c == '}' && depth > 0) {
        return;
      }
    }
  };
  text(0);
  return shape;
}

/// The messages Spanish writes as English does: names, brands, codes and words both languages share.
const _alike = {
  'bucketSection', 'bucketTotalMb', 'chatPickerEmoji', 'chatPickerStickers', 'chatPreviewSticker', //
  'chatSearchResultLabel', 'chatWebhook', 'commonNo', 'devBot', 'e2eApprovalNo', 'mediaAudio', 'mediaGifNamed',
  'mediaKindGif', 'mediaKindVideo', 'mediaSpoiler', 'mediaStickerNamed', 'mediaVideoLabel', 'mediaVideoLabelAction',
  'permVideo', 'roomPermGeneral', 'roomSectionWebhooks', 'settingsSectionAudio', 'settingsTeamAdmin', 'shellChats',
  'spaceOverviewBanner', 'spaceRoleColor', 'spaceRoles', 'spaceSectionEmojis', 'storageBuckets',
};

/// The messages about the API itself, which may call it the server (desktop-electrobun's GLOSSARY.md).
const _aboutTheApi = {
  'peopleInviteMakeFailedStatus', 'peopleInviteRefused', 'settingsBioUnsupported', 'spaceDeleteUnsupported', //
  'statusUnsupported',
};

void main() {
  final english = _messages('app_en.arb');
  final spanish = _messages('app_es.arb');

  test('Spanish has every English key, and no other', () {
    expect(spanish.keys.toSet().difference(english.keys.toSet()), isEmpty);
    expect(english.keys.toSet().difference(spanish.keys.toSet()), isEmpty);
  });

  test('each translation keeps its English arguments and select cases, and plurals have their other', () {
    for (final key in english.keys) {
      expect(_shape(spanish[key]!), _shape(english[key]!), reason: key);
      for (final message in [english[key]!, spanish[key]!]) {
        if (message.contains(RegExp(r',\s*plural\s*,'))) {
          expect(message, contains(RegExp(r'\bother\s*\{')), reason: key);
        }
      }
    }
  });

  test('nothing is left in English, but what both languages write alike', () {
    expect({
      for (final key in english.keys)
        if (spanish[key] == english[key]) key,
    }, _alike);
  });

  test('the Spanish says tú, and Espacio and sala as Duvet does: never usted, servidor or canal', () {
    for (final MapEntry(:key, :value) in spanish.entries) {
      expect(value, isNot(contains(RegExp(r'\bustedes?\b', caseSensitive: false))), reason: key);
      if (!_aboutTheApi.contains(key)) {
        expect(value, isNot(contains(RegExp(r'\b(servidor|canal)(es)?\b', caseSensitive: false))), reason: key);
      }
      expect(value, isNot(contains(RegExp(r'\bespacios?\b'))), reason: '$key: a Space is an Espacio, capitalised');
    }
  });

  test('every end-to-end notice has its Spanish beside its English, with the same names', () {
    final names = RegExp(r'\{(\w+)\}');
    for (final notice in Notice.values) {
      expect(
        {for (final m in names.allMatches(notice.spanish)) m[1]},
        {for (final m in names.allMatches(notice.text)) m[1]},
        reason: notice.key,
      );
      if (notice != Notice.fileNamed) expect(notice.spanish, isNot(notice.text), reason: notice.key);
    }
  });

  group('the language is the system\'s', () {
    final dispatcher = TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher;
    tearDown(dispatcher.clearLocalesTestValue);

    for (final (locales, language) in [
      (const [Locale('es', 'MX')], 'es'),
      (const [Locale('es', 'ES')], 'es'),
      (const [Locale('es')], 'es'),
      (const [Locale('en', 'US')], 'en'),
      (const [Locale('fr', 'FR')], 'en'),
      (const [Locale('fr', 'FR'), Locale('es', 'AR')], 'es'),
      (const [Locale('pt', 'BR'), Locale('en', 'GB')], 'en'),
    ]) {
      test('$locales speak ${language == 'es' ? 'Spanish' : 'English'}', () {
        dispatcher.localesTestValue = locales;
        expect(deviceLocale.languageCode, language);
        expect(deviceL10n.localeName, language);
      });
    }

    test('the notices follow it', () {
      dispatcher.localesTestValue = const [Locale('es', 'CO')];
      expect(Notice.waiting.said, 'Esperando este mensaje');
      expect(Notice.noDevice.fill({'name': 'Ana'}), startsWith('Todavía no se pueden enviar mensajes cifrados a Ana'));
      dispatcher.localesTestValue = const [Locale('en', 'US')];
      expect(Notice.waiting.said, Notice.waiting.text);
      expect(Notice.noDevice.fill({'name': 'Ana'}), Notice.noDevice.text.replaceAll('{name}', 'Ana'));
    });
  });
}
