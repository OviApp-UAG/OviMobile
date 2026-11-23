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

/// Toca «Desbloquear» en la página de bloqueo de la demostración.
Future<void> unlock(WidgetTester tester) async {
  expect(find.text('Sesión bloqueada'), findsOneWidget);
  await tester.tap(find.text('Desbloquear'));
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
    // Abrir la sesión la bloquea (MOB-006); la demostración simula el
    // desbloqueo y la autorización offline.
    await unlock(tester);
    expect(find.text('Cuenta: Persona de ejemplo'), findsOneWidget);
    expect(find.text('Sin rancho activo'), findsOneWidget);

    await tester.tap(find.text('Cuenta y rancho'));
    await tester.pumpAndSettle();
    expect(find.text('Rancho de ejemplo Uno'), findsOneWidget);
    expect(find.text('Perfil: Dueño'), findsOneWidget);
    expect(find.text('Perfil: Trabajador'), findsOneWidget);

    await tapVisible(tester, find.text('Rancho de ejemplo Dos'));
    await unlock(tester);
    expect(find.text('Rancho activo: Rancho de ejemplo Dos'), findsOneWidget);
    expect(
      find.text('Ahora trabajas en Rancho de ejemplo Dos.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Cuenta y rancho'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Crear rancho'));
    expect(find.byType(CreateRanchPage), findsOneWidget);
    await fillRequired(tester);
    await tapSubmit(tester);
    expect(find.byType(CreateRanchPage), findsNothing);
    await unlock(tester);
    expect(find.text('Rancho activo: $newRanchName'), findsOneWidget);
    expect(
      find.text('Rancho creado. Ahora trabajas en $newRanchName.'),
      findsOneWidget,
    );

    // Mismo nombre otra vez: la demostración muestra la advertencia junto
    // con la confirmación, al desbloquear.
    await tester.tap(find.text('Cuenta y rancho'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Crear rancho'));
    await fillRequired(tester, name: '  rancho ficticio   NUEVO ');
    await tapSubmit(tester);
    await unlock(tester);
    await scrollTo(tester, find.text('Hay otro rancho con datos parecidos'));
    expect(find.text('Hay otro rancho con datos parecidos'), findsOneWidget);
    await tapVisible(tester, find.text('Entendido'));
    expect(find.text('Hay otro rancho con datos parecidos'), findsNothing);

    await tapVisible(tester, find.text('Cerrar la demostración de cuenta'));
    expect(find.text('Sin sesión iniciada'), findsOneWidget);
    expect(find.text('Demostrar cuenta y ranchos'), findsOneWidget);
  });
}
