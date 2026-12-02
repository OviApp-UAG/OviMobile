// Protocolo de escrituras en duda de MOB-033 (ADR-005): guardar antes de
// enviar, mismo identificador y contenido, consultar el acuse antes de
// reenviar y aislar por cuenta y rancho. Datos ficticios.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/diets/diet_service.dart';
import 'package:ovimobile/features/diets/pending_diet_writes.dart';

import '../../support/diet_fakes.dart';
import '../../support/pending_intent_fakes.dart';

const ranchId = 'rancho-ficticio-1';
const target = 'assignment:$animalIdOne';

void main() {
  late MemoryPendingIntentStore store;
  late FakeDietService service;
  late PendingDietWrites writes;
  late List<String> ids;

  PendingDietWrites build() => PendingDietWrites(
    store: store,
    clock: () => DateTime.utc(2026, 12, 1, 16),
    newId: () => ids.removeAt(0),
  );

  setUp(() async {
    store = MemoryPendingIntentStore();
    service = FakeDietService();
    ids = [dietOperationOne, dietOperationTwo, dietOperationThree];
    writes = build();
    await writes.load(dietAccount.id);
  });

  Future<DietWriteOutcome> submit() => writes.submit(
    service: service,
    accountId: dietAccount.id,
    ranchId: ranchId,
    kind: DietWriteKind.assignment,
    target: target,
    label: 'Asignación ficticia',
    path: 'ranches/$ranchId/animals/$animalIdOne/diet-assignments/',
    content: const {
      'formula_id': formulaIdAb,
      'formula_version': 1,
      'cantidad_diaria_kg': 1.2,
      'fecha_inicio': '2026-12-01',
      'motivo': 'Motivo ficticio suficiente',
    },
  );

  test('aceptada: se envía con operation_id y no queda pendiente', () async {
    final outcome = await submit();
    expect(outcome, isA<DietWriteApplied>());
    expect(service.sendCalls.single.body['operation_id'], dietOperationOne);
    expect(writes.pendingFor(dietAccount.id, ranchId), isEmpty);
    expect(store.entries, isEmpty);
  });

  test('se guarda antes de enviar; si no se puede, no se envía', () async {
    store.failWrites = true;
    final outcome = await submit();
    expect(outcome, isA<DietWriteNotSaved>());
    expect(service.sendCalls, isEmpty);
    expect(writes.pendingFor(dietAccount.id, ranchId), isEmpty);
  });

  test('en duda: se conserva y el reintento consulta el acuse primero; con '
      '404 reenvía el mismo identificador y contenido', () async {
    service.sendResults.add(unknownSend);
    final first = await submit();
    expect(first, isA<DietWriteKept>());
    final kept = writes.pendingFor(dietAccount.id, ranchId).single;
    expect(kept.state, DietWriteState.inDoubt);
    expect(store.entries, isNotEmpty);

    final outcome = await writes.retry(service, kept);
    expect(outcome, isA<DietWriteApplied>());
    expect(service.order, ['send', 'lookup', 'send']);
    expect(service.sendCalls[1].operationId, dietOperationOne);
    expect(service.sendCalls[1].body, service.sendCalls[0].body);
    expect(ids, hasLength(2), reason: 'no se generó otro identificador');
  });

  test('con acuse confirmado no se reenvía', () async {
    service.sendResults.add(unknownSend);
    await submit();
    service.lookupResults.add(
      ReceiptFound(
        receipt: ApiReceipt(
          operationId: dietOperationOne,
          status: ApiReceiptStatus.confirmed,
          receivedAt: DateTime.utc(2026, 12, 1),
          resourceId: assignmentIdOne,
          resourceVersion: 1,
        ),
      ),
    );
    final outcome = await writes.retry(
      service,
      writes.pendingFor(dietAccount.id, ranchId).single,
    );
    expect(outcome, isA<DietWriteApplied>());
    expect((outcome as DietWriteApplied).data, isNull);
    expect(service.sendCalls, hasLength(1));
    expect(writes.pendingFor(dietAccount.id, ranchId), isEmpty);
  });

  test('acuse rechazado: termina con el error del acuse', () async {
    service.sendResults.add(unknownSend);
    await submit();
    service.lookupResults.add(
      ReceiptFound(
        receipt: ApiReceipt(
          operationId: dietOperationOne,
          status: ApiReceiptStatus.rejected,
          receivedAt: DateTime.utc(2026, 12, 1),
          resourceId: null,
          resourceVersion: null,
        ),
        error: const ReceiptError(
          code: 'PERMISSION_DENIED',
          message: 'Mensaje ficticio.',
          details: [],
        ),
      ),
    );
    final outcome = await writes.retry(
      service,
      writes.pendingFor(dietAccount.id, ranchId).single,
    );
    expect(outcome, isA<DietWriteRefused>());
    expect(service.sendCalls, hasLength(1));
  });

  test('si la consulta del acuse falla, se conserva y no se envía', () async {
    service.sendResults.add(unknownSend);
    await submit();
    service.lookupResults.add(
      const ReceiptLookupFailed(
        problem: ReceiptLookupProblem.unavailable,
        message: UserMessage(title: 'Sin conexión.', action: 'Intenta.'),
      ),
    );
    final outcome = await writes.retry(
      service,
      writes.pendingFor(dietAccount.id, ranchId).single,
    );
    expect(outcome, isA<DietWriteKept>());
    expect(service.sendCalls, hasLength(1));
    expect(writes.pendingFor(dietAccount.id, ranchId), hasLength(1));
  });

  test('un 4xx sobre una escritura en duda no la da por rechazada', () async {
    service.sendResults
      ..add(unknownSend)
      ..add(
        const DietSendRejected(
          message: UserMessage(title: 'Denegado.', action: 'Pide permiso.'),
        ),
      );
    await submit();
    final outcome = await writes.retry(
      service,
      writes.pendingFor(dietAccount.id, ranchId).single,
    );
    expect(outcome, isA<DietWriteKept>());
    expect(
      writes.pendingFor(dietAccount.id, ranchId).single.state,
      DietWriteState.inDoubt,
    );
  });

  test('un 4xx en el primer envío es rechazo conocido', () async {
    service.sendResults.add(
      const DietSendRejected(
        message: UserMessage(title: 'Datos inválidos.', action: 'Corrige.'),
      ),
    );
    expect(await submit(), isA<DietWriteRefused>());
    expect(writes.pendingFor(dietAccount.id, ranchId), isEmpty);
  });

  test('401/429 sin duda previa: se reenvía sin consultar acuse', () async {
    service.sendResults.add(
      const DietSendNotProcessed(
        message: UserMessage(title: 'Demasiadas.', action: 'Espera.'),
      ),
    );
    await submit();
    final kept = writes.pendingFor(dietAccount.id, ranchId).single;
    expect(kept.state, DietWriteState.notProcessed);
    await writes.retry(service, kept);
    expect(service.order, ['send', 'send']);
    expect(service.sendCalls[1].operationId, dietOperationOne);
  });

  test(
    'dos envíos simultáneos no se pisan en memoria ni en el teléfono',
    () async {
      final first = Completer<DietSendResult>();
      service.pendingSend = first;
      final pendingFirst = submit();
      await Future<void>.delayed(Duration.zero);
      final second = writes.submit(
        service: service,
        accountId: dietAccount.id,
        ranchId: ranchId,
        kind: DietWriteKind.evaluation,
        target: 'evaluation:otra',
        label: 'Evaluación ficticia',
        path: 'ranches/$ranchId/formula-evaluations/',
        content: const {'formula_id': formulaIdAb, 'formula_version': 1},
      );
      expect(await second, isA<DietWriteApplied>());
      first.complete(unknownSend);
      expect(await pendingFirst, isA<DietWriteKept>());
      final kept = writes.pendingFor(dietAccount.id, ranchId);
      expect(kept.single.operationId, dietOperationOne);
      final reopened = build();
      await reopened.load(dietAccount.id);
      expect(
        reopened.pendingFor(dietAccount.id, ranchId).single.operationId,
        dietOperationOne,
      );
    },
  );

  test(
    'IDEMPOTENCY_CONFLICT al reenviar una acción en duda la conserva',
    () async {
      service.sendResults
        ..add(unknownSend)
        ..add(
          const DietSendIdempotencyConflict(
            message: UserMessage(title: 'Ya enviada.', action: 'Revisa.'),
          ),
        );
      await submit();
      final outcome = await writes.retry(
        service,
        writes.pendingFor(dietAccount.id, ranchId).single,
      );
      expect(outcome, isA<DietWriteKept>());
      expect(writes.pendingFor(dietAccount.id, ranchId), hasLength(1));
    },
  );

  test('una sola escritura conservada por destino', () async {
    service.sendResults.add(unknownSend);
    await submit();
    expect(submit, throwsStateError);
  });

  test('sobrevive al reinicio; enviando al morir queda en duda', () async {
    final entry = store.entries.keys;
    service.pendingSend = null;
    service.sendResults.add(unknownSend);
    await submit();
    // Simula que la aplicación terminó a medio envío.
    final key = entry.single;
    final saved = jsonDecode(store.entries[key]!) as List;
    (saved.single as Map)['state'] = 'SENDING';
    (saved.single as Map)['ever_in_doubt'] = false;
    store.entries[key] = jsonEncode(saved);

    final reopened = build();
    await reopened.load(dietAccount.id);
    final restored = reopened.pendingFor(dietAccount.id, ranchId).single;
    expect(restored.state, DietWriteState.inDoubt);
    expect(restored.everInDoubt, isTrue);
    expect(restored.operationId, dietOperationOne);
    await reopened.retry(service, restored);
    expect(service.order.last, 'send');
    expect(service.order[service.order.length - 2], 'lookup');
  });

  test('no se ve con otra cuenta ni con otro rancho', () async {
    service.sendResults.add(unknownSend);
    await submit();
    expect(writes.pendingFor(dietAccount.id, 'rancho-ficticio-2'), isEmpty);
    await writes.load(otherDietAccount.id);
    expect(writes.pendingFor(otherDietAccount.id, ranchId), isEmpty);
    final reopened = build();
    await reopened.load(otherDietAccount.id);
    expect(reopened.pendingFor(otherDietAccount.id, ranchId), isEmpty);
  });

  test('sin poder leer lo guardado no se marca como cargada', () async {
    final failing = MemoryPendingIntentStore()..failReads = true;
    final other = PendingDietWrites(store: failing);
    await other.load(dietAccount.id);
    expect(other.isLoaded(dietAccount.id), isFalse);
    expect(other.loadFailed(dietAccount.id), isTrue);
  });

  test('IDEMPOTENCY_CONFLICT termina sin reenviar', () async {
    service.sendResults.add(
      const DietSendIdempotencyConflict(
        message: UserMessage(title: 'Ya enviada.', action: 'Revisa.'),
      ),
    );
    expect(await submit(), isA<DietWriteRefused>());
    expect(writes.pendingFor(dietAccount.id, ranchId), isEmpty);
  });

  test('DietSendAccepted es la única aplicación directa', () {
    expect(const DietSendAccepted(data: {}), isA<DietSendResult>());
  });
}
