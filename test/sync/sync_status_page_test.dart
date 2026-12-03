// Pruebas de la pantalla «Sincronización» (MOB-020) con una cola en memoria
// y un servidor ficticio. Todos los datos son ficticios.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/sync/queue_sync_engine.dart';
import 'package:ovimobile/sync/sync_http.dart';
import 'package:ovimobile/sync/sync_models.dart';
import 'package:ovimobile/sync/sync_status_page.dart';

import '../support/pending_intent_fakes.dart';
import '../support/sync_fakes.dart';

final now = DateTime.utc(2026, 12, 1, 12);

void main() {
  late MemorySyncQueue queue;
  late FakeSyncServer server;
  late ManualTimers timers;

  setUp(() {
    queue = MemorySyncQueue();
    server = FakeSyncServer();
    timers = ManualTimers();
  });

  Future<QueueSyncEngine> pumpPage(
    WidgetTester tester, {
    bool configured = true,
    bool settle = true,
  }) async {
    final SyncTransport? transport = configured ? server : null;
    final engine = QueueSyncEngine(
      queue: queue,
      transport: transport,
      attempts: MemoryPendingIntentStore(),
      accessChanges: queue,
      now: () => now,
      timers: timers.call,
    );
    addTearDown(engine.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: oviLocale,
        supportedLocales: const [oviLocale],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildOviTheme(),
        home: Scaffold(
          body: QueueSyncScope(engine: engine, child: const SyncStatusPage()),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump();
    }
    return engine;
  }

  Finder tileOf(String operationId) => find.byKey(ValueKey(operationId));

  Finder inTile(String operationId, String text) =>
      find.descendant(of: tileOf(operationId), matching: find.text(text));

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    final scrollable = find.byType(Scrollable).first;
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pump();
    await tester.scrollUntilVisible(finder, 200, scrollable: scrollable);
    await tester.pumpAndSettle();
  }

  testWidgets('muestra cada registro con su estado del SRS, motivo y '
      'siguiente paso', (tester) async {
    final sent = fakeOperationId(1);
    final review = fakeOperationId(2);
    final evidence = fakeOperationId(3);
    final conflict = fakeOperationId(4);
    final rejected = fakeOperationId(5);
    final held = fakeOperationId(6);
    queue
      ..add(sent, kind: 'WEIGHT_CREATE')
      ..add(review, kind: 'BIRTH_CREATE', state: OperationState.underReview)
      ..add(
        evidence,
        kind: 'ANIMAL_CREATE',
        state: OperationState.evidencePending,
      )
      ..add(
        conflict,
        kind: 'CORRAL_ASSIGNMENT',
        state: OperationState.conflict,
        errorCode: 'VERSION_CONFLICT',
        errorMessage: 'La versión cambió.',
      )
      ..add(
        rejected,
        kind: 'DEATH_CREATE',
        state: OperationState.rejected,
        errorCode: 'VALIDATION_ERROR',
        errorMessage: 'La fecha no es válida para este animal.',
      )
      ..add(held, kind: 'WEANING_CREATE', effectiveDate: null);
    final engine = await pumpPage(tester);

    expect(server.posts, [sent]);
    final labels = {
      for (final record in engine.snapshot.records)
        record.operationId: syncStatusLabel(record.status),
    };
    expect(labels, {
      review: 'En revisión',
      evidence: 'Pendiente de evidencia',
      conflict: 'Conflicto',
      rejected: 'Rechazado',
      held: 'En dispositivo',
      sent: 'Confirmado',
    });

    for (final entry in labels.entries) {
      await scrollTo(tester, tileOf(entry.key));
      expect(inTile(entry.key, 'Estado: ${entry.value}'), findsOneWidget);
    }
    await scrollTo(tester, tileOf(rejected));
    expect(inTile(rejected, 'Muerte del 18/11/2026'), findsOneWidget);
    expect(
      inTile(rejected, 'Motivo: Algún dato no cumple una regla del servidor.'),
      findsOneWidget,
    );
    expect(
      inTile(
        rejected,
        'El servidor indicó: La fecha no es válida para este animal.',
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: tileOf(rejected),
        matching: find.textContaining('hay que capturar un registro nuevo'),
      ),
      findsOneWidget,
    );
    // Un rechazo no se reintenta igual.
    expect(inTile(rejected, syncRetryLabel), findsNothing);
    await scrollTo(tester, tileOf(conflict));
    expect(inTile(conflict, syncRetryLabel), findsNothing);
    // Una captura sin fecha no muestra una fecha inventada.
    await scrollTo(tester, tileOf(held));
    expect(inTile(held, 'Destete'), findsOneWidget);

    // Nada técnico en pantalla: ni identificadores ni códigos.
    expect(find.textContaining('0000-4000'), findsNothing);
    expect(find.textContaining('VALIDATION_ERROR'), findsNothing);
    expect(find.textContaining('WEIGHT_CREATE'), findsNothing);
  });

  testWidgets('los totales del rancho activo salen por estado', (tester) async {
    queue
      ..add(fakeOperationId(1), state: OperationState.underReview)
      ..add(fakeOperationId(2), state: OperationState.rejected)
      ..add(fakeOperationId(3), state: OperationState.rejected)
      ..add(fakeOperationId(4), effectiveDate: null);
    await pumpPage(tester);

    expect(find.text('Totales del rancho activo'), findsOneWidget);
    expect(find.text('En dispositivo: 1'), findsOneWidget);
    expect(find.text('En revisión: 1'), findsOneWidget);
    expect(find.text('Rechazado: 2'), findsOneWidget);
    expect(find.textContaining('Confirmado:'), findsNothing);
    expect(find.text(syncMissingTitle(1)), findsOneWidget);
  });

  testWidgets('«Enviando» se ve mientras la solicitud está en curso', (
    tester,
  ) async {
    final id = fakeOperationId(1);
    queue.add(id);
    server.gate = Completer<void>();
    await pumpPage(tester, settle: false);

    expect(find.text('Sincronizando con el servidor'), findsOneWidget);
    expect(inTile(id, 'Estado: Enviando'), findsOneWidget);
    // Mientras sincroniza no se ofrece otra sincronización.
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, syncNowLabel),
    );
    expect(button.onPressed, isNull);

    server.gate!.complete();
    await tester.pumpAndSettle();
    expect(inTile(id, 'Estado: Confirmado'), findsOneWidget);
    expect(find.text(syncNothingMissingTitle), findsOneWidget);
    // El total de confirmados dice que solo cuenta esta sesión.
    expect(find.text('$syncConfirmedTotalLabel: 1'), findsOneWidget);
  });

  testWidgets('sin respuesta avisa que sigue guardado y cuándo reintenta; '
      '«Sincronizar ahora» lo entrega', (tester) async {
    final id = fakeOperationId(1);
    queue.add(id);
    server.deliveries[id] = [FakeDelivery.lose];
    final engine = await pumpPage(tester);

    expect(find.text('Sin respuesta del servidor ficticio.'), findsOneWidget);
    expect(
      find.textContaining('Los registros siguen guardados en este teléfono.'),
      findsOneWidget,
    );
    expect(find.textContaining('Se intentará de nuevo cerca de las'), findsOne);
    expect(find.text(syncForegroundNote), findsOneWidget);
    expect(engine.snapshot.phase, SyncPhase.waiting);
    await scrollTo(tester, tileOf(id));
    expect(inTile(id, 'Estado: En dispositivo'), findsOneWidget);
    expect(
      find.descendant(
        of: tileOf(id),
        matching: find.textContaining('se consultará si el servidor ya lo'),
      ),
      findsOneWidget,
    );

    await scrollTo(tester, find.text(syncNowLabel));
    await tester.tap(find.text(syncNowLabel));
    await tester.pumpAndSettle();

    // Consulta antes y reenvía la misma operación.
    expect(server.log, ['GET $id', 'POST $id', 'GET $id', 'POST $id']);
    expect(find.text(syncNothingMissingTitle), findsOneWidget);
  });

  testWidgets('«Reintentar» solo aparece en lo que se puede reintentar y '
      'envía la misma operación', (tester) async {
    final refused = fakeOperationId(1);
    final rejected = fakeOperationId(2);
    queue
      ..add(refused)
      ..add(rejected, state: OperationState.rejected);
    server.deliveries[refused] = [FakeDelivery.refuseOperation];
    await pumpPage(tester);

    await scrollTo(tester, tileOf(refused));
    expect(inTile(refused, 'Estado: En dispositivo'), findsOneWidget);
    expect(
      inTile(refused, 'El servidor indicó: Motivo ficticio del servidor.'),
      findsOneWidget,
    );
    expect(find.text(syncRetryLabel), findsOneWidget);
    expect(inTile(refused, syncRetryLabel), findsOneWidget);

    await scrollTo(tester, inTile(refused, syncRetryLabel));
    await tester.tap(inTile(refused, syncRetryLabel));
    await tester.pumpAndSettle();

    expect(server.log, [
      'GET $refused',
      'POST $refused',
      'GET $refused',
      'POST $refused',
    ]);
    expect(server.bodies[refused]![1], server.bodies[refused]![0]);
    expect(server.posts.contains(rejected), isFalse);
    expect(find.text(syncRetryLabel), findsNothing);
  });

  testWidgets('con revisiones pendientes no dice que ya no falta nada', (
    tester,
  ) async {
    queue.add(fakeOperationId(1), state: OperationState.underReview);
    await pumpPage(tester);

    expect(find.text(syncNothingMissingTitle), findsNothing);
    expect(find.text(syncAttentionTitle(1)), findsOneWidget);
  });

  testWidgets('sin registros lo dice sin afirmar que todo está sincronizado', (
    tester,
  ) async {
    await pumpPage(tester);

    expect(find.text(syncEmptyTitle), findsOneWidget);
    expect(find.text(syncNothingMissingTitle), findsNothing);
    expect(find.text('Registros'), findsNothing);
  });

  testWidgets('si la app no puede guardar acuses lo dice y no envía', (
    tester,
  ) async {
    final id = fakeOperationId(1);
    queue
      ..recordsReceipts = false
      ..add(id);
    await pumpPage(tester);

    expect(find.text(syncReceiptsNotStorableTitle), findsOneWidget);
    expect(find.textContaining('No se envió ninguno'), findsOneWidget);
    await scrollTo(tester, tileOf(id));
    expect(inTile(id, 'Estado: En dispositivo'), findsOneWidget);
    expect(server.log, isEmpty);
  });

  testWidgets('sin servidor configurado muestra la cola y no ofrece enviar', (
    tester,
  ) async {
    final id = fakeOperationId(1);
    queue.add(id);
    await pumpPage(tester, configured: false);

    expect(
      find.text('Esta versión no tiene configurado el servidor de OviApp.'),
      findsOneWidget,
    );
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, syncNowLabel),
    );
    expect(button.onPressed, isNull);
    await scrollTo(tester, tileOf(id));
    expect(inTile(id, 'Estado: En dispositivo'), findsOneWidget);
  });

  testWidgets('un acceso vencido pide iniciar sesión y conserva la cola', (
    tester,
  ) async {
    final id = fakeOperationId(1);
    queue.add(id);
    server.deliveries[id] = [FakeDelivery.accessRequired];
    await pumpPage(tester);

    expect(
      find.textContaining('Vuelve a iniciar sesión para enviarlos'),
      findsOneWidget,
    );
    expect(timers.active, isEmpty);
    await scrollTo(tester, tileOf(id));
    expect(inTile(id, 'Estado: En dispositivo'), findsOneWidget);
  });

  testWidgets('sin acceso no muestra registros, y al cambiar de rancho o de '
      'cuenta no muestra los anteriores', (tester) async {
    final mine = fakeOperationId(1);
    queue.add(mine, state: OperationState.rejected);
    await pumpPage(tester);
    expect(tileOf(mine), findsOneWidget);

    queue.close();
    await tester.pumpAndSettle();
    expect(find.text('No hay registros que mostrar.'), findsOneWidget);
    expect(tileOf(mine), findsNothing);
    expect(find.text(syncNowLabel), findsNothing);

    // Otro ámbito: su cola es otra.
    final theirs = fakeOperationId(2);
    queue.operations.clear();
    queue.receipts.clear();
    queue.reopen(
      as: (accountId: 'cuenta-ficticia-2', ranchId: 'rancho-ficticio-2'),
    );
    queue.add(theirs, state: OperationState.underReview);
    await tester.pumpAndSettle();
    await tester.tap(find.text(syncNowLabel));
    await tester.pumpAndSettle();

    expect(tileOf(mine), findsNothing);
    expect(tileOf(theirs), findsOneWidget);
  });

  testWidgets('sin motor de sincronización lo dice sin fallar', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildOviTheme(),
        home: const Scaffold(body: SyncStatusPage()),
      ),
    );
    expect(
      find.text('La sincronización no está disponible en esta versión.'),
      findsOneWidget,
    );
  });

  testWidgets('cabe en 360 px con el texto al doble y los botones miden al '
      'menos 48 px', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final refused = fakeOperationId(1);
    queue
      ..add(refused, kind: 'TREATMENT_BATCH_CREATE')
      ..add(
        fakeOperationId(2),
        kind: 'MISSING_REPORT_CREATE',
        state: OperationState.conflict,
        errorCode: 'STATE_CONFLICT',
        errorMessage:
            'Mensaje ficticio del servidor deliberadamente largo para '
            'comprobar que el texto envuelve sin salirse de la pantalla.',
      )
      ..add(fakeOperationId(3), state: OperationState.evidencePending);
    server.deliveries[refused] = [FakeDelivery.refuseOperation];
    await pumpPage(tester);
    expect(tester.takeException(), isNull);

    await scrollTo(tester, find.text(syncNowLabel));
    expect(
      tester.getSize(find.widgetWithText(FilledButton, syncNowLabel)).height,
      greaterThanOrEqualTo(48),
    );
    await scrollTo(tester, inTile(refused, syncRetryLabel));
    expect(
      tester
          .getSize(find.widgetWithText(OutlinedButton, syncRetryLabel))
          .height,
      greaterThanOrEqualTo(48),
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -4000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('el estado se anuncia con texto, no solo con color o icono', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final id = fakeOperationId(1);
    queue.add(id, state: OperationState.conflict);
    await pumpPage(tester);
    await scrollTo(tester, tileOf(id));

    expect(find.bySemanticsLabel('Estado: Conflicto'), findsOneWidget);
    expect(find.bySemanticsLabel('Conflicto: 1'), findsOneWidget);
    handle.dispose();
  });
}
