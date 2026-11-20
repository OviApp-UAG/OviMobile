// Aviso visible cuando el almacenamiento local no se puede abrir: 360 px,
// escalado de texto y accesibilidad (RNF-01, RNF-09).

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/ui/local_store_notice.dart';

import '../support/fixtures.dart';
import 'layout_accessibility_test.dart'
    show
        expectAccessibilityGuidelines,
        offlineClient,
        setPhoneSurface,
        textScales;

final List<LocalStoreFailure> allFailures = [
  MigrationFailed(fromVersion: 1, toVersion: 2),
  const SchemaNewerThanApp(found: 3, supported: 1),
  const AccountMismatch(),
  const KeyUnavailable(),
  const OpenFailed(),
  CloseUncertain(StateError('detalle privado de prueba')),
];

/// Scrollable del aviso (el primero del cuerpo cuando hay fallo).
Finder noticeScrollable() => find
    .descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.byType(Scrollable),
    )
    .first;

void main() {
  test('cada mensaje dice que no se borró nada y qué hacer, sin datos '
      'técnicos', () {
    for (final failure in allFailures) {
      final message = localStoreFailureMessage(failure);
      expect(message, contains(localStoreNothingDeletedText));
      expect(message, contains('No desinstales OviApp'));
      expect(
        message,
        anyOf(contains('Actualiza OviApp'), contains('soporte de OviApp')),
      );
      for (final technical in [
        'detalle privado',
        'SQL',
        'SQLite',
        'base de datos',
        'migración',
        'Exception',
        'cuenta-ficticia',
        'borrar datos',
      ]) {
        expect(message, isNot(contains(technical)), reason: '$failure');
      }
    }
  });

  testWidgets('sin sesión o mientras abre no hay aviso', (tester) async {
    final session = twoRanchSession();
    addTearDown(session.dispose);
    await pumpOviApp(tester, session: session);
    expect(find.text(localStoreFailureTitle), findsNothing);
  });

  testWidgets('el aviso persiste al cambiar de destino y se anuncia', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    await pumpOviApp(
      tester,
      session: session,
      openLocalStore: failingLocalStore(const KeyUnavailable()),
    );

    expect(find.text(localStoreFailureTitle), findsOneWidget);
    // Texto e icono con etiqueta, no solo color.
    final icon = find.descendant(
      of: find.byType(LocalStoreNotice),
      matching: find.byIcon(Icons.error_outline),
    );
    expect(icon, findsOneWidget);
    expect(tester.widget<Icon>(icon).semanticLabel, 'Error');
    final titleNode = tester.getSemantics(find.text(localStoreFailureTitle));
    expect(titleNode, isSemantics(isHeader: true));
    expect(titleNode.label, contains(localStoreFailureTitle));
    final panel = find.ancestor(
      of: find.text(localStoreFailureTitle),
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.liveRegion == true,
      ),
    );
    expect(panel, findsWidgets);
    // No ofrece ninguna acción que borre o reintente borrando.
    expect(
      find.descendant(
        of: find.byType(LocalStoreNotice),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
      findsNothing,
    );

    await tester.tap(find.text('Cuenta y rancho'));
    await tester.pumpAndSettle();
    expect(find.text(localStoreFailureTitle), findsOneWidget);

    // Al cerrar sesión el aviso desaparece.
    session.clear();
    await tester.pumpAndSettle();
    expect(find.text(localStoreFailureTitle), findsNothing);
    handle.dispose();
  });

  for (final scale in textScales) {
    group('360×640 con escala de texto $scale', () {
      for (final failure in [
        const SchemaNewerThanApp(found: 3, supported: 1),
        MigrationFailed(fromVersion: 1, toVersion: 2),
      ]) {
        testWidgets('aviso ${failure.runtimeType} sin desbordes y legible', (
          tester,
        ) async {
          setPhoneSurface(tester, scale);
          final session = longNamesSession();
          addTearDown(session.dispose);
          await pumpOviApp(
            tester,
            client: offlineClient(),
            session: session,
            openLocalStore: failingLocalStore(failure),
          );

          expect(tester.takeException(), isNull);
          expect(find.text(localStoreFailureTitle), findsOneWidget);

          // El mensaje completo se puede leer desplazando el aviso.
          final scrollable = noticeScrollable();
          final position = tester.state<ScrollableState>(scrollable).position;
          position.jumpTo(position.maxScrollExtent);
          await tester.pumpAndSettle();
          final viewport = tester.getRect(scrollable);
          final message = tester.getRect(
            find.text(localStoreFailureMessage(failure)),
          );
          expect(message.bottom, lessThanOrEqualTo(viewport.bottom + 0.5));

          // La navegación y el contenido siguen alcanzables.
          expect(find.text('Inicio').hitTestable(), findsOneWidget);
          await tester.tap(find.text('Cuenta y rancho'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text(localStoreFailureTitle), findsOneWidget);
          expect(find.text('Inicio').hitTestable(), findsOneWidget);
        });
      }

      testWidgets('guías de accesibilidad con el aviso visible', (
        tester,
      ) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        final session = longNamesSession();
        addTearDown(session.dispose);
        await pumpOviApp(
          tester,
          client: offlineClient(),
          session: session,
          openLocalStore: failingLocalStore(const AccountMismatch()),
        );
        expect(find.text(localStoreFailureTitle), findsOneWidget);
        await expectAccessibilityGuidelines(tester);

        await tester.tap(find.text('Cuenta y rancho'));
        await tester.pumpAndSettle();
        await expectAccessibilityGuidelines(tester);
        handle.dispose();
      });
    });
  }
}
