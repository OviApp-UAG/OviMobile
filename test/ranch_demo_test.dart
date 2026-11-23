// Demostración de cuenta y ranchos: solo existe en lib/main_dev.dart.

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/main.dart' as app;
import 'package:ovimobile/main_dev.dart' as dev;
import 'package:ovimobile/ranches/create_ranch_page.dart';

import 'support/ranch_fakes.dart';

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await scrollTo(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('la entrada normal no expone la demostración de ranchos', (
    tester,
  ) async {
    app.main();
    await tester.pumpAndSettle();
    expect(find.text('Demostrar cuenta y ranchos'), findsNothing);
    expect(find.textContaining('Demostración de cuenta'), findsNothing);
    await tester.tap(find.text('Cuenta y rancho'));
    await tester.pumpAndSettle();
    expect(find.text('Todavía no hay una sesión iniciada.'), findsOneWidget);
    expect(find.text('Crear rancho'), findsNothing);
  });

  testWidgets('la demostración abre una sesión de ejemplo y crea un rancho', (
    tester,
  ) async {
    dev.main();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Los ranchos que crees no se guardan'),
      findsOneWidget,
    );

    await tapVisible(tester, find.text('Demostrar cuenta y ranchos'));
    expect(find.text('Cuenta: Persona de ejemplo'), findsOneWidget);
    expect(find.text('Sin rancho activo'), findsOneWidget);

    await tester.tap(find.text('Cuenta y rancho'));
    await tester.pumpAndSettle();
    expect(find.text('Rancho de ejemplo Uno'), findsOneWidget);
    expect(find.text('Perfil: Dueño'), findsOneWidget);
    expect(find.text('Perfil: Trabajador'), findsOneWidget);

    await tapVisible(tester, find.text('Rancho de ejemplo Dos'));
    expect(find.text('Rancho activo: Rancho de ejemplo Dos'), findsOneWidget);
    // Deja que el aviso del cambio termine para que no tape los botones.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('Crear rancho'));
    expect(find.byType(CreateRanchPage), findsOneWidget);
    await fillRequired(tester);
    await tapSubmit(tester);
    expect(find.byType(CreateRanchPage), findsNothing);
    expect(find.text('Rancho activo: $newRanchName'), findsOneWidget);

    // Mismo nombre otra vez: la demostración muestra la advertencia.
    await tapVisible(tester, find.text('Crear rancho'));
    await fillRequired(tester, name: '  rancho ficticio   NUEVO ');
    await tapSubmit(tester);
    await scrollTo(tester, find.text('Hay otro rancho con datos parecidos'));
    expect(find.text('Hay otro rancho con datos parecidos'), findsOneWidget);

    await tester.tap(find.text('Inicio'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Cerrar la demostración de cuenta'));
    expect(find.text('Sin sesión iniciada'), findsOneWidget);
    expect(find.text('Demostrar cuenta y ranchos'), findsOneWidget);
  });
}
