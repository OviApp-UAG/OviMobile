import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/features/births/birth_capture_page.dart';
import 'package:ovimobile/features/births/birth_draft.dart';
import 'package:ovimobile/features/births/birth_recovery.dart';
import 'package:ovimobile/main_dev.dart' as app_entry;
import 'package:ovimobile/session/ranch_day.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/storage/draft_repository.dart';

import 'package:ovimobile/features/births/birth_reservation.dart';

import 'birth_draft_test.dart' show mother, pregnancy, scope;
import 'birth_reservation_test.dart' as reservation_fixture;

class _MemoryBirthStorage implements BirthDraftStorage {
  final rows = <String, Draft>{};

  @override
  String get accountId => scope.accountId;

  @override
  Future<List<Draft>> list(String ranchId) async =>
      rows.values.where((row) => row.ranchId == ranchId).toList();

  @override
  Future<void> save(Draft draft) async => rows[draft.draftId] = draft;

  @override
  Future<void> discard(String ranchId, String draftId) async {
    if (rows[draftId]?.ranchId == ranchId) rows.remove(draftId);
  }
}

RanchMembership membership(String id) => RanchMembership(
  ranch: Ranch(id: id, name: id),
  profile: 'OWNER',
  permissions: const {'reproduction.capture'},
  status: MembershipStatus.active,
);

Future<SessionController> openPreview(
  WidgetTester tester, {
  BirthPregnancy origin = pregnancy,
  BirthDraftStorage? storage,
  bool viaRoute = false,
  RanchToday? ranchToday = _testRanchToday,
}) async {
  await tester.binding.setSurfaceSize(const Size(800, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final session = SessionController()
    ..establish(
      account: const Account(id: 'account', name: 'Cuenta'),
      memberships: [membership('ranch'), membership('other')],
      activeRanchId: 'ranch',
    );
  addTearDown(session.dispose);
  final form = BirthCapturePage(
    storage: storage,
    scope: scope,
    ranchToday: ranchToday,
    mothers: [mother, (scope: scope, id: 'mother-b', label: 'Madre 002')],
    pregnancies: [origin],
    breeds: {'PELIBUEY': 'Pelibuey'},
    colors: {'BLANCO': 'Blanco'},
  );
  await tester.pumpWidget(
    SessionScope(
      controller: session,
      child: MaterialApp(
        home: viaRoute
            ? Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => Navigator.of(
                      context,
                    ).push<void>(MaterialPageRoute<void>(builder: (_) => form)),
                    child: const Text('Abrir formulario de prueba'),
                  ),
                ),
              )
            : form,
      ),
    ),
  );
  return session;
}

String _testRanchToday(String _) => '2026-11-21';

Future<void> tapText(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  final scrollable = find.byType(Scrollable).first;
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, 180, scrollable: scrollable);
  }
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> enter(WidgetTester tester, String label, String value) async {
  final input = find.byKey(ValueKey(label));
  await tester.ensureVisible(input);
  await tester.enterText(input, value);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'recupera mediante elección explícita, reserva de nuevo y permite descartar',
    (tester) async {
      final storage = _MemoryBirthStorage();
      await openPreview(tester, storage: storage);
      await tester.pumpAndSettle();
      expect(find.text('Borradores de parto'), findsOneWidget);
      expect(find.text('Generar fichas'), findsNothing);
      await tapText(tester, 'Nuevo borrador');
      await tapText(tester, 'Madre');
      await tapText(tester, 'Madre 001');
      await enter(tester, 'Fecha efectiva (AAAA-MM-DD)', '2026-11-22');
      await enter(tester, 'Cantidad para generar fichas', '1');
      await tapText(tester, 'Generar fichas');
      await tapText(tester, 'Editar ficha 1');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Folio de manejo'),
        '001',
      );
      await tester.pumpAndSettle();
      final saved = storage.rows.values.single;
      final ref = (saved.payload['issued'] as List).single;

      // Simulate reopening the flow after its widget is destroyed.
      await tester.pumpWidget(const SizedBox());
      final otherEditor = LocalBirthLock.tryAcquire(scope.ranchId, mother.id)!;
      addTearDown(otherEditor.release);
      await openPreview(tester, storage: storage);
      await tester.pumpAndSettle();
      expect(find.text('Continuar borrador'), findsOneWidget);
      expect(find.text('Ficha 1 · 001'), findsNothing);
      await tapText(tester, 'Continuar borrador');
      expect(find.textContaining('Ya hay una captura abierta'), findsOneWidget);
      otherEditor.release();
      await tapText(tester, 'Continuar borrador');
      expect(find.text('Ficha 1 · 001'), findsOneWidget);
      expect(find.textContaining('Bloqueo local de madre'), findsOneWidget);
      expect(
        (storage.rows.values.single.payload['issued'] as List).single,
        ref,
      );
      await tapText(tester, 'Revisar borrador');
      expect(
        find.text('La fecha de un parto ocurrido no puede ser futura.'),
        findsOneWidget,
      );
      expect(find.text('Sin errores de validación local'), findsNothing);
      await tapText(tester, 'Volver a editar');
      await enter(tester, 'Fecha efectiva (AAAA-MM-DD)', '2026-11-21');
      expect(find.text('Ficha 1 · 001'), findsOneWidget);
      expect(
        (storage.rows.values.single.payload['issued'] as List).single,
        ref,
      );
      expect(storage.rows.values.single.payload['date'], '2026-11-21');

      await tester.pumpWidget(const SizedBox());
      await openPreview(tester, storage: storage);
      await tester.pumpAndSettle();
      await tapText(tester, 'Descartar');
      await tapText(tester, 'Confirmar');
      expect(storage.rows, isEmpty);
      expect(find.text('Continuar borrador'), findsNothing);
    },
  );

  testWidgets(
    'sin día del rancho se conserva la captura y se bloquea la revisión',
    (tester) async {
      await openPreview(tester, ranchToday: null);
      await enter(tester, 'Fecha efectiva (AAAA-MM-DD)', '2026-11-21');
      await tapText(tester, 'Revisar borrador');
      expect(find.text(missingRanchDayMessage), findsOneWidget);
      expect(find.text('Vista previa'), findsNothing);
      expect(find.text('2026-11-21'), findsOneWidget);
    },
  );

  testWidgets(
    'cambiar entre madres sin gestación limpia los motivos visibles',
    (tester) async {
      await openPreview(tester);
      await tapText(tester, 'Madre');
      await tapText(tester, 'Madre 001');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Motivo del registro histórico'),
        'Registro histórico de A',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Motivo de ausencia de gestación'),
        'No hay gestación de A',
      );
      await tapText(tester, 'Madre 001');
      await tapText(tester, 'Madre 002');
      expect(
        find.textContaining('justificaciones históricas anteriores'),
        findsOneWidget,
      );
      await tapText(tester, 'Confirmar');
      expect(find.text('Registro histórico de A'), findsNothing);
      expect(find.text('No hay gestación de A'), findsNothing);
      await tapText(tester, 'Revisar borrador');
      expect(find.text('Madre: Madre 002'), findsOneWidget);
      expect(
        find.text('Indica el motivo del registro histórico.'),
        findsOneWidget,
      );
      expect(find.text('Justifica la ausencia de gestación.'), findsOneWidget);
    },
  );

  testWidgets('revisión distingue errores de faltantes permitidos', (
    tester,
  ) async {
    await openPreview(tester);
    await tapText(tester, 'Revisar borrador');
    expect(find.text('Agrega al menos una ficha.'), findsOneWidget);
    expect(find.text('Sin errores de validación local'), findsNothing);
    await tapText(tester, 'Volver a editar');
    await tapText(tester, 'Madre');
    await tapText(tester, 'Madre 001');
    await tapText(tester, 'Sin gestación documentada');
    await tapText(tester, 'Gestación 001');
    await enter(tester, 'Fecha efectiva (AAAA-MM-DD)', '2026-11-22');
    await enter(tester, 'Cantidad para generar fichas', '1');
    await tapText(tester, 'Generar fichas');
    await tapText(tester, 'Editar ficha 1');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Folio de manejo'),
      '001',
    );
    await tapText(tester, 'Condición al nacimiento');
    await tapText(tester, 'Viva');
    await tapText(tester, 'Sexo');
    await tapText(tester, 'Hembra');
    await tapText(tester, 'Raza');
    await tapText(tester, 'Pelibuey');
    await tapText(tester, 'Color');
    await tapText(tester, 'Blanco');
    await enter(tester, 'missing-weight-reason', 'Sin báscula disponible');
    await tapText(tester, 'Volver al parto');
    await tapText(tester, 'Revisar borrador');
    expect(
      find.text('La fecha de un parto ocurrido no puede ser futura.'),
      findsOneWidget,
    );
    expect(find.text('Sin errores de validación local'), findsNothing);
    final reference = tester
        .widget<Card>(
          find.ancestor(
            of: find.text('Ficha 1 · 001'),
            matching: find.byType(Card),
          ),
        )
        .key;
    await tapText(tester, 'Volver a editar');
    await enter(tester, 'Fecha efectiva (AAAA-MM-DD)', '2026-11-21');
    await tapText(tester, 'Revisar borrador');
    expect(
      find.text('La fecha de un parto ocurrido no puede ser futura.'),
      findsNothing,
    );
    expect(
      tester
          .widget<Card>(
            find.ancestor(
              of: find.text('Ficha 1 · 001'),
              matching: find.byType(Card),
            ),
          )
          .key,
      reference,
    );
    expect(find.text('Sin errores de validación local'), findsOneWidget);
    expect(
      find.text('Faltantes: Peso al nacimiento, Evidencia del parto'),
      findsOneWidget,
    );
    expect(find.text('Parto registrado'), findsNothing);
  });

  testWidgets('revocar permiso cierra diálogo pendiente e invalida captura', (
    tester,
  ) async {
    final session = await openPreview(tester);
    await enter(tester, 'Cantidad para generar fichas', '1');
    await tapText(tester, 'Generar fichas');
    await tapText(tester, 'Cancelar ficha 1');
    expect(find.byType(AlertDialog), findsOneWidget);
    session.establish(
      account: const Account(id: 'account', name: 'Cuenta'),
      memberships: [
        RanchMembership(
          ranch: const Ranch(id: 'ranch', name: 'Rancho'),
          profile: 'WORKER',
          permissions: const [],
          status: MembershipStatus.active,
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.text('El contexto cambió. Abre un borrador nuevo.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reemplazar sesión y propiedades oculta folio centinela', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final first = SessionController()
      ..establish(
        account: const Account(id: 'account', name: 'Cuenta A'),
        memberships: [membership('ranch')],
      );
    final second = SessionController()
      ..establish(
        account: const Account(id: 'other', name: 'Cuenta B'),
        memberships: [membership('other')],
      );
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    Widget tree(SessionController controller, BirthScope activeScope) =>
        SessionScope(
          controller: controller,
          child: MaterialApp(
            home: BirthCapturePage(
              key: const ValueKey('same-page'),
              scope: activeScope,
              mothers: const [],
              pregnancies: const [],
              breeds: const {},
              colors: const {},
            ),
          ),
        );
    await tester.pumpWidget(tree(first, scope));
    await enter(tester, 'Cantidad para generar fichas', '1');
    await tapText(tester, 'Generar fichas');
    await tapText(tester, 'Editar ficha 1');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Folio de manejo'),
      'CENTINELA-A',
    );
    await tapText(tester, 'Volver al parto');
    await tapText(tester, 'Revisar borrador');
    expect(find.text('Ficha 1 · CENTINELA-A'), findsOneWidget);
    await tester.pumpWidget(
      tree(second, (accountId: 'other', ranchId: 'other')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('CENTINELA-A'), findsNothing);
    expect(find.text('Vista previa'), findsNothing);
    expect(
      find.text('El contexto cambió. Abre un borrador nuevo.'),
      findsOneWidget,
    );
  });

  testWidgets('filiación presunta y desconocida no heredan certeza genética', (
    tester,
  ) async {
    const origin = (
      scope: scope,
      id: 'verified',
      motherId: 'mother',
      label: 'Gestación 001',
      fatherId: 'sire-a',
      fatherLabel: 'Semental A',
      certainty: PaternityCertainty.geneticallyVerified,
    );
    await openPreview(tester, origin: origin);
    await tapText(tester, 'Madre');
    await tapText(tester, 'Madre 001');
    await tapText(tester, 'Sin gestación documentada');
    await tapText(tester, 'Gestación 001');
    expect(
      find.textContaining(
        'Certeza de la sugerencia de origen: Verificada genéticamente',
      ),
      findsOneWidget,
    );
    await enter(tester, 'Cantidad para generar fichas', '1');
    await tapText(tester, 'Generar fichas');
    await tapText(tester, 'Editar ficha 1');
    await tapText(tester, 'Padre de la gestación');
    await tapText(tester, 'Presunta');
    expect(find.text('Padre presunto: Semental A'), findsOneWidget);
    expect(find.textContaining('Verificada genéticamente'), findsNothing);
    await tapText(tester, 'Presunta');
    await tapText(tester, 'Desconocida');
    expect(find.textContaining('Semental A'), findsNothing);
    expect(find.text('Motivo de filiación desconocida'), findsOneWidget);
    await tapText(tester, 'Desconocida');
    await tapText(tester, 'Padre de la gestación');
    expect(find.text('Padre de la gestación: Semental A'), findsOneWidget);
  });

  testWidgets('Atrás vuelve al parto y exige confirmar para descartar', (
    tester,
  ) async {
    await openPreview(tester, viaRoute: true);
    await tapText(tester, 'Abrir formulario de prueba');
    await enter(tester, 'Cantidad para generar fichas', '1');
    await tapText(tester, 'Generar fichas');
    await tapText(tester, 'Editar ficha 1');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Folio de manejo'),
      '001',
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Ficha 1 · 001'), findsOneWidget);
    await tapText(tester, 'Editar ficha 1');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Ficha 1 · 001'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Descartar borrador'), findsOneWidget);
    await tapText(tester, 'Volver');
    expect(find.text('Ficha 1 · 001'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tapText(tester, 'Confirmar');
    expect(find.text('Abrir formulario de prueba'), findsOneWidget);
  });

  testWidgets(
    'la entrada delegada exige inicio de sesión y no expone el modo demo',
    (tester) async {
      app_entry.main();
      await tester.pumpAndSettle();
      expect(find.text('Inicio de sesión'), findsOneWidget);
      expect(find.textContaining('Demostrar'), findsNothing);
      expect(find.byType(BirthCapturePage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('genera, edita, cancela y revisa sin registrar animales', (
    tester,
  ) async {
    await openPreview(tester);
    expect(find.text('Borrador local'), findsOneWidget);
    await tapText(tester, 'Madre');
    await tapText(tester, 'Madre 001');
    await tapText(tester, 'Sin gestación documentada');
    await tapText(tester, 'Gestación 001');
    expect(
      find.text(
        'Padre sugerido: Semental A · Certeza de la sugerencia de origen: Documentada',
      ),
      findsOneWidget,
    );
    await enter(tester, 'Cantidad para generar fichas', '3');
    await tapText(tester, 'Generar fichas');
    expect(find.text('Total: 3 · Vivas: 0 · Mortinatas: 0'), findsOneWidget);
    await tapText(tester, 'Editar ficha 3');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Folio de manejo'),
      '003',
    );
    await tapText(tester, 'Volver al parto');
    await tapText(tester, 'Cancelar ficha 2');
    await tapText(tester, 'Confirmar');
    expect(find.text('Ficha 2 · 003'), findsOneWidget);
    expect(find.text('Total: 2 · Vivas: 0 · Mortinatas: 0'), findsOneWidget);
    await tapText(tester, 'Editar ficha 2');
    expect(find.text('003'), findsOneWidget);
    await tapText(tester, 'Volver al parto');
    await tapText(tester, 'Revisar borrador');
    expect(find.text('Vista previa'), findsOneWidget);
    expect(find.text('Gestación: Gestación 001'), findsOneWidget);
    expect(
      find.text('Selecciona la condición al nacimiento.'),
      findsNWidgets(2),
    );
    expect(find.text('Parto registrado'), findsNothing);
    expect(find.text('Crías guardadas'), findsNothing);
    expect(find.text('Confirmar'), findsNothing);
  });

  testWidgets(
    'cambiar origen pide confirmación y conserva la selección al volver',
    (tester) async {
      await openPreview(tester);
      await tapText(tester, 'Madre');
      await tapText(tester, 'Madre 001');
      await tapText(tester, 'Sin gestación documentada');
      await tapText(tester, 'Gestación 001');
      await enter(tester, 'Cantidad para generar fichas', '1');
      await tapText(tester, 'Generar fichas');
      await tapText(tester, 'Madre 001');
      await tapText(tester, 'Madre 002');
      expect(find.text('Cambiar origen del parto'), findsOneWidget);
      await tapText(tester, 'Volver');
      expect(
        find.text(
          'Padre sugerido: Semental A · Certeza de la sugerencia de origen: Documentada',
        ),
        findsOneWidget,
      );
      expect(find.text('Madre 002'), findsNothing);
    },
  );

  for (final changeAccount in [false, true]) {
    testWidgets(
      'invalida el borrador al cambiar ${changeAccount ? 'cuenta' : 'rancho'}',
      (tester) async {
        final session = await openPreview(tester);
        await enter(tester, 'Cantidad para generar fichas', '3');
        await tapText(tester, 'Generar fichas');
        await tapText(tester, 'Editar ficha 1');
        if (changeAccount) {
          session.establish(
            account: const Account(id: 'other', name: 'Otra cuenta'),
            memberships: [membership('ranch')],
          );
        } else {
          session.selectRanch('other');
          session.selectRanch('ranch');
        }
        await tester.pumpAndSettle();
        expect(
          find.text('El contexto cambió. Abre un borrador nuevo.'),
          findsOneWidget,
        );
        expect(find.text('Ficha 1'), findsNothing);
      },
    );
  }
  for (final exit in [
    'normal',
    'dispose',
    'account changed',
    'ranch changed',
    'access lost',
  ]) {
    testWidgets('editor handles late reservation after $exit', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const editorScope = (
        accountId: 'account',
        ranchId: reservation_fixture.ranch,
      );
      final session = SessionController()
        ..establish(
          account: const Account(id: 'account', name: 'Cuenta'),
          memberships: [membership(editorScope.ranchId), membership('other')],
          activeRanchId: editorScope.ranchId,
        );
      final access = ValueNotifier(true);
      addTearDown(session.dispose);
      addTearDown(access.dispose);
      final acquire = Completer<http.Response>();
      final now = DateTime.utc(2026, 11, 25);
      final calls = <String>[];
      final reservation = MotherReservation(
        reservation_fixture.client((request) {
          calls.add(request.method);
          return request.method == 'POST'
              ? acquire.future
              : Future.value(http.Response('', 204));
        }),
        now: () => now,
      );
      addTearDown(reservation.dispose);
      await tester.pumpWidget(
        SessionScope(
          controller: session,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => BirthCapturePage(
                        scope: editorScope,
                        mothers: const [
                          (
                            scope: editorScope,
                            id: reservation_fixture.mother,
                            label: 'Madre QA',
                          ),
                        ],
                        pregnancies: const [],
                        breeds: const {},
                        colors: const {},
                        storage: _MemoryBirthStorage(),
                        ranchToday: _testRanchToday,
                        reservation: reservation,
                        reservationAccess: access,
                      ),
                    ),
                  ),
                  child: const Text('Abrir editor QA'),
                ),
              ),
            ),
          ),
        ),
      );
      await tapText(tester, 'Abrir editor QA');
      await tapText(tester, 'Nuevo borrador');
      await tapText(tester, 'Madre');
      await tapText(tester, 'Madre QA');
      expect(calls, ['POST']);
      if (exit == 'dispose') {
        await tester.pumpWidget(const SizedBox.shrink());
      } else {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Abrir editor QA'), findsOneWidget);
      }
      switch (exit) {
        case 'account changed':
          session.establish(
            account: const Account(id: 'another', name: 'Otra cuenta'),
            memberships: [membership(editorScope.ranchId)],
          );
        case 'ranch changed':
          session.selectRanch('other');
        case 'access lost':
          access.value = false;
      }
      acquire.complete(reservation_fixture.response(201, now));
      await tester.pump();
      await tester.pump(const Duration(seconds: 40));
      expect(calls, [
        'POST',
        if (exit == 'normal' || exit == 'dispose') 'DELETE',
      ]);
      expect(reservation.status, MotherReservationStatus.idle);
      expect(tester.takeException(), isNull);
    });
  }
}
