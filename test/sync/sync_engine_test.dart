import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/sync/sync_engine.dart';
import 'package:ovimobile/sync/sync_page.dart';
import 'package:ovimobile/sync/sync_transport.dart';

import '../support/storage_fakes.dart';

const ranch = 'rancho-ficticio-1';

QueuedOperation op(String id) => QueuedOperation(
  operationId: id,
  ranchId: ranch,
  deviceId: 'dispositivo-ficticio-1',
  kind: 'WEIGHT_CREATE',
  resourceId: 'animal-ficticio-1',
  effectiveDate: '2026-11-18',
  payload: {'peso_kg': 41.5},
);

OperationReceipt receipt(String id, ReceiptStatus status) => OperationReceipt(
  operationId: id,
  status: status,
  receivedAt: DateTime.utc(2026, 11, 19, 12),
);

/// Servidor ficticio con respuestas programadas por operación.
final class FakeTransport implements SyncTransport {
  final Map<String, ReceiptStatus> serverHas = {};
  final Map<String, DeliveryResult> sendResponses = {};
  final List<String> calls = [];
  bool offline = false;

  @override
  Future<DeliveryResult> send(QueuedOperation operation) async {
    calls.add('send:${operation.operationId}');
    if (offline) return const DeliveryTransportFailure();
    final programmed = sendResponses.remove(operation.operationId);
    if (programmed != null) return programmed;
    serverHas[operation.operationId] = ReceiptStatus.confirmed;
    return DeliveryReceipt(
      receipt(operation.operationId, ReceiptStatus.confirmed),
    );
  }

  @override
  Future<DeliveryResult> lookup(String operationId) async {
    calls.add('lookup:$operationId');
    if (offline) return const DeliveryTransportFailure();
    final status = serverHas[operationId];
    return status == null
        ? const DeliveryUnknown()
        : DeliveryReceipt(receipt(operationId, status));
  }
}

void main() {
  late FakePhone phone;
  late LocalStore store;
  late FakeTransport transport;
  late SyncEngine engine;

  setUp(() async {
    phone = await FakePhone.create();
    store = await phone.factory().open('cuenta-ficticia-1');
    transport = FakeTransport();
    engine = SyncEngine(
      queue: store.queue,
      transport: transport,
      random: Random(1),
    );
  });

  tearDown(() async {
    await store.close();
    await phone.dispose();
  });

  Future<OperationState> stateOf(String id) async =>
      (await store.queue.find(ranch, id))!.state;

  test('entrega en orden y guarda cada acuse', () async {
    for (final id in ['a', 'b', 'c']) {
      await store.queue.enqueue(op(id));
    }
    final summary = await engine.syncNow(ranch);
    expect(transport.calls, ['send:a', 'send:b', 'send:c']);
    expect(summary.confirmed, 3);
    expect(summary.complete, isTrue);
    expect(await stateOf('b'), OperationState.confirmed);
    expect(
      (await store.queue.receipt(ranch, 'b'))!.status,
      ReceiptStatus.confirmed,
    );
  });

  test('si 8 de 10 ya tienen acuse, solo se envían las otras 2', () async {
    for (var i = 0; i < 10; i++) {
      await store.queue.enqueue(op('op$i'));
    }
    for (var i = 0; i < 8; i++) {
      await store.queue.recordReceipt(
        ranch,
        receipt('op$i', ReceiptStatus.confirmed),
      );
    }
    await engine.syncNow(ranch);
    expect(transport.calls, ['send:op8', 'send:op9']);
  });

  test('respuesta perdida: consulta el acuse antes de reenviar', () async {
    await store.queue.enqueue(op('a'));
    transport.offline = true;
    final cut = await engine.syncNow(ranch);
    expect(cut.stop, SyncStop.noConnection);
    expect(await stateOf('a'), OperationState.sending);

    // El servidor sí lo guardó; solo se perdió la respuesta.
    transport.offline = false;
    transport.serverHas['a'] = ReceiptStatus.confirmed;
    transport.calls.clear();
    await engine.syncNow(ranch);
    expect(transport.calls, ['lookup:a']);
    expect(await stateOf('a'), OperationState.confirmed);
  });

  test('si el servidor no la conoce, reenvía la misma operación', () async {
    await store.queue.enqueue(op('a'));
    transport.offline = true;
    await engine.syncNow(ranch);
    transport.offline = false;
    transport.calls.clear();
    await engine.syncNow(ranch);
    expect(transport.calls, ['lookup:a', 'send:a']);
  });

  test('sin red se detiene y conserva todo con espera de 5 s', () async {
    await store.queue.enqueue(op('a'));
    await store.queue.enqueue(op('b'));
    transport.offline = true;
    final summary = await engine.syncNow(ranch);
    expect(transport.calls, ['send:a']);
    expect(summary.retryIn, const Duration(seconds: 5));
    expect(summary.stillPending, 2);
    expect(summary.complete, isFalse);
    expect(await stateOf('b'), OperationState.onDevice);
  });

  test(
    'conflicto y rechazo quedan visibles y no se reintentan solos',
    () async {
      await store.queue.enqueue(op('a'));
      await store.queue.enqueue(op('b'));
      transport.sendResponses['a'] = DeliveryReceipt(
        receipt('a', ReceiptStatus.conflict),
      );
      transport.sendResponses['b'] = DeliveryReceipt(
        receipt('b', ReceiptStatus.rejected),
      );
      final first = await engine.syncNow(ranch);
      expect(first.needsAttention, 2);
      expect(first.complete, isFalse);
      transport.calls.clear();
      await engine.syncNow(ranch);
      expect(transport.calls, isEmpty);
      expect(await stateOf('a'), OperationState.conflict);
    },
  );

  test('sesión vencida conserva la cola', () async {
    await store.queue.enqueue(op('a'));
    transport.sendResponses['a'] = const DeliveryAuthRequired();
    final summary = await engine.syncNow(ranch);
    expect(summary.stop, SyncStop.authRequired);
    expect(await store.queue.pendingCount(ranch), 1);
  });

  test('setDeliveryState no toca estados con acuse', () async {
    await store.queue.enqueue(op('a'));
    await store.queue.recordReceipt(
      ranch,
      receipt('a', ReceiptStatus.conflict),
    );
    expect(
      await store.queue.setDeliveryState(ranch, 'a', OperationState.sending),
      isFalse,
    );
    expect(
      () => store.queue.setDeliveryState(ranch, 'a', OperationState.confirmed),
      throwsArgumentError,
    );
  });

  group('nextRetryDelay', () {
    test('5, 15, 60 s y luego cerca de 5 min', () {
      final random = Random(3);
      expect(nextRetryDelay(0), const Duration(seconds: 5));
      expect(nextRetryDelay(1), const Duration(seconds: 15));
      expect(nextRetryDelay(2), const Duration(seconds: 60));
      final later = nextRetryDelay(7, random: random);
      expect(later.inSeconds, inInclusiveRange(240, 360));
    });

    test('respeta Retry-After si pide más', () {
      expect(
        nextRetryDelay(0, retryAfter: const Duration(seconds: 30)),
        const Duration(seconds: 30),
      );
      expect(
        nextRetryDelay(2, retryAfter: const Duration(seconds: 30)),
        const Duration(seconds: 60),
      );
    });
  });

  testWidgets('la pantalla muestra estados y Sincronizar ahora', (
    tester,
  ) async {
    var pending = [op('a'), op('b')];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildOviTheme(),
        home: SyncPage(
          loadPending: () async => pending,
          syncNow: () async {
            pending = [
              QueuedOperation(
                operationId: 'b',
                ranchId: ranch,
                deviceId: 'dispositivo-ficticio-1',
                kind: 'WEIGHT_CREATE',
                effectiveDate: '2026-11-18',
                payload: const {},
                state: OperationState.conflict,
              ),
            ];
            return const SyncSummary(
              stop: SyncStop.finished,
              confirmed: 1,
              needsAttention: 1,
              stillPending: 0,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pendientes (2)'), findsOneWidget);
    expect(find.textContaining('En dispositivo'), findsNWidgets(2));

    await tester.tap(find.text('Sincronizar ahora'));
    await tester.pumpAndSettle();
    expect(
      find.text('Sincronización terminada con pendientes.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('1 confirmadas · 1 por atender'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Conflicto. Revisa el valor actual'),
      findsOneWidget,
    );
  });

  testWidgets('sin conexión ofrece Reintentar y dice que nada se borró', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildOviTheme(),
        home: SyncPage(
          loadPending: () async => [op('a')],
          syncNow: () async => const SyncSummary(
            stop: SyncStop.noConnection,
            confirmed: 0,
            needsAttention: 0,
            stillPending: 1,
            retryIn: Duration(seconds: 5),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sincronizar ahora'));
    await tester.pumpAndSettle();
    expect(find.text('Reintentar'), findsOneWidget);
    expect(
      find.textContaining('sigue guardado en el teléfono'),
      findsOneWidget,
    );
  });
}
