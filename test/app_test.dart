import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/navigation/context_bar.dart';

void main() {
  testWidgets('La aplicación inicia en la pantalla de bienvenida', (
    tester,
  ) async {
    await tester.pumpWidget(const OviApp());
    await tester.pumpAndSettle();

    expect(find.text('OviApp'), findsOneWidget);
    expect(
      find.text('El trabajo de tu rancho, en un solo lugar.'),
      findsOneWidget,
    );
    // Sin --dart-define ni inicio de sesión, arranca sin sesión y sin API.
    expect(find.text(noSessionText), findsOneWidget);
    expect(find.text(noActiveRanchText), findsOneWidget);
    expect(
      find.text('Esta versión no tiene configurado el servidor de OviApp.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Las etiquetas de Material salen en español de México', (
    tester,
  ) async {
    await tester.pumpWidget(const OviApp());
    await tester.pumpAndSettle();

    final context = tester.element(find.byType(NavigationBar));
    expect(Localizations.localeOf(context), oviLocale);
    expect(
      MaterialLocalizations.of(context).tabLabel(tabIndex: 1, tabCount: 2),
      'Pestaña 1 de 2',
    );
  });
}
