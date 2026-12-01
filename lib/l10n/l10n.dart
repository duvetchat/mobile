import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';

import 'app_localizations.dart';

export 'app_localizations.dart';

/// The app's words in the system's language where no widget asks for them: a notification shown from the background,
/// a notice the repository words. MaterialApp picks the language the same way: Spanish for any Spanish, English
/// otherwise, as no setting in the app chooses another.
AppLocalizations get deviceL10n => lookupAppLocalizations(deviceLocale);

/// The system's language, as the app speaks it.
Locale get deviceLocale => basicLocaleListResolution(_systemLocales, AppLocalizations.supportedLocales);

/// The binding's languages, which a test sets, where there is a binding; the platform's in an isolate without one.
List<Locale> get _systemLocales {
  try {
    return WidgetsBinding.instance.platformDispatcher.locales;
  } catch (_) {
    return PlatformDispatcher.instance.locales;
  }
}

extension AppWords on BuildContext {
  /// The app's words in the language MaterialApp picked; the system's for a widget that isn't under it.
  AppLocalizations get l10n => Localizations.of<AppLocalizations>(this, AppLocalizations) ?? deviceL10n;
}
