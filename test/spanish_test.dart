import 'package:duvet/data/call_notices.dart';
import 'package:duvet/l10n/l10n.dart';
import 'package:duvet/main.dart';
import 'package:duvet/widgets/chrome.dart';
import 'package:duvet/widgets/rows.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_repository.dart';

/// The app in Spanish (mobile#55): a phone set to any Spanish gets the app's words, the framework's and its days in
/// Spanish, as no setting in the app chooses another language.
void main() {
  Future<void> pumpIn(WidgetTester tester, List<Locale> locales) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.localesTestValue = locales;
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(DuvetApp(repository: FakeRepository()));
    await tester.pumpAndSettle();
  }

  Future<void> tab(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(of: find.byType(DuvetTabBar), matching: find.text(label)));
    await tester.pumpAndSettle();
  }

  testWidgets('a phone in Mexican Spanish gets the app in Spanish: its tabs, Spaces and settings', (tester) async {
    await pumpIn(tester, const [Locale('es', 'MX')]);
    expect(Localizations.localeOf(tester.element(find.byType(DuvetTabBar))), const Locale('es'));
    for (final label in ['Chats', 'Espacios', 'Llamadas', 'Tú']) {
      expect(
        find.descendant(of: find.byType(DuvetTabBar), matching: find.text(label)),
        findsOneWidget,
        reason: label,
      );
    }
    expect(find.text('Spaces'), findsNothing);

    await tab(tester, 'Espacios');
    expect(find.text('Espacios'), findsWidgets);
    expect(find.bySemanticsLabel('Únete o crea un Espacio'), findsOneWidget);

    await tab(tester, 'Tú');
    for (final row in ['Mi cuenta', 'Adjuntos', 'Apariencia', 'Cerrar sesión']) {
      await tester.scrollUntilVisible(find.text(row), 200, scrollable: find.byType(Scrollable).last);
      expect(find.text(row), findsOneWidget, reason: row);
    }
    await tester.tap(find.text('Apariencia'));
    await tester.pumpAndSettle();
    // Overlines are upper case.
    expect(find.text('TEMA'), findsOneWidget);
    expect(find.text('Sistema'), findsOneWidget);
    expect(find.text('Burbujas'), findsOneWidget);
  });

  testWidgets('a Spanish phone gets its days and its call notices in Spanish', (tester) async {
    await pumpIn(tester, const [Locale('es', 'ES')]);
    final now = DateTime(2026, 10, 25, 12);
    expect(dayLabel(DateTime(2026, 10, 25), now), 'Hoy');
    expect(dayLabel(DateTime(2026, 10, 24), now), 'Ayer');
    expect(dayLabel(DateTime(2026, 10, 20), now), 'martes, 20 de octubre');
    expect(dayLabel(DateTime(2025, 3, 5), now), '5 de marzo de 2025');
    expect(fullDate(DateTime(2026, 12, 1)), '1 de diciembre de 2026');
    expect(callDuration(const Duration(minutes: 1)), '1 minuto');
    expect(callDuration(const Duration(hours: 2, minutes: 5)), '2 horas 5 minutos');
    expect(deviceL10n.chatTypingTwo('Ana', 'Bo'), 'Ana y Bo están escribiendo…');
  });

  testWidgets('a phone in any other language keeps the app in English, as it was', (tester) async {
    await pumpIn(tester, const [Locale('fr', 'FR')]);
    for (final label in ['Chats', 'Spaces', 'Calls', 'You']) {
      expect(
        find.descendant(of: find.byType(DuvetTabBar), matching: find.text(label)),
        findsOneWidget,
        reason: label,
      );
    }
    final now = DateTime(2026, 10, 25, 12);
    expect(dayLabel(DateTime(2026, 10, 20), now), 'Tuesday, 20 October');
    expect(dayLabel(DateTime(2025, 3, 5), now), '5 March 2025');
    expect(callDuration(const Duration(hours: 2, minutes: 5)), '2 hours 5 minutes');
  });
}
