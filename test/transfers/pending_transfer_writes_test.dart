// Escrituras de transferencias sin resultado (MOB-037, ADR-005): se
// guardan antes de enviar, una en duda consulta su acuse antes de
// reenviarse, y nunca se cruzan cuentas ni ranchos. Datos ficticios.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/transfers/pending_transfer_writes.dart';
import 'package:ovimobile/features/transfers/transfer_models.dart';
import 'package:ovimobile/features/transfers/transfer_service.dart';

import '../support/pending_intent_fakes.dart';
import '../support/transfer_fakes.dart';

const _account = 'cuenta-1';

TransferAcceptance _accept() => TransferAcceptance(
  id: transferIdOne,
  baseVersion: 2,
  folios: const [TransferFolio(animalId: animalIdOne, folio: 'DEST-1')],
  deliveryDate: const CalendarDate(2026, 11, 20),
  acknowledged: const [],
  versions: const [TransferAnimalVersion(animalId: animalIdOne, version: 3)],
);

void main() {
  test(
    'se guarda en duda antes de enviar y se retira al registrarse',
    () async {
      final store = MemoryPendingIntentStore();
      final service = FakeTransferService();
      final writes = PendingTransferWrites(store: store);
      addTearDown(writes.dispose);
      await writes.restore(_account, destinationRanchId);

      final result = await writes.start(
        service,
        accountId: _account,
        ranchId: destinationRanchId,
        write: _accept(),
      );
      expect(result, isA<TransferWriteDone>());
      // Lo primero que se escribió fue la intención en duda, con su
      // identificador, antes de que el servicio recibiera nada.
      final saved = jsonDecode(store.writes.single) as Map<String, Object?>;
      expect(saved['in_doubt'], isTrue);
      expect(saved['operation_id'], service.sendCalls.single.operationId);
      expect(store.entries, isEmpty);
      expect(writes.pendingFor(_account, destinationRanchId), isNull);
    },
  );

  test('si no se puede guardar, no se envía nada', () async {
    final store = MemoryPendingIntentStore()..failWrites = true;
    final service = FakeTransferService();
    final writes = PendingTransferWrites(store: store);
    addTearDown(writes.dispose);
    await writes.restore(_account, destinationRanchId);
    final result = await writes.start(
      service,
      accountId: _account,
      ranchId: destinationRanchId,
      write: _accept(),
    );
    expect((result as TransferWriteFailed).kind, TransferFailureKind.notSent);
    expect(service.sendCalls, isEmpty);
    expect(writes.canStart(_account, destinationRanchId), isTrue);
  });

  test('respuesta perdida: consulta el acuse y no vuelve a aceptar', () async {
    final store = MemoryPendingIntentStore();
    final service = FakeTransferService()..loseNextResponse = true;
    final writes = PendingTransferWrites(store: store);
    addTearDown(writes.dispose);
    await writes.restore(_account, destinationRanchId);

    final first = await writes.start(
      service,
      accountId: _account,
      ranchId: destinationRanchId,
      write: _accept(),
    );
    expect(
      (first as TransferWriteFailed).kind,
      TransferFailureKind.outcomeUnknown,
    );
    final pending = writes.pendingFor(_account, destinationRanchId)!;
    expect(pending.inDoubt, isTrue);
    // Mientras exista, no se puede empezar otra en ese rancho.
    expect(writes.canStart(_account, destinationRanchId), isFalse);
    expect(
      () => writes.start(
        service,
        accountId: _account,
        ranchId: destinationRanchId,
        write: _accept(),
      ),
      throwsStateError,
    );

    final second = await writes.retry(
      service,
      accountId: _account,
      ranchId: destinationRanchId,
    );
    expect(second, isA<TransferWriteDone>());
    expect(service.order, ['send', 'lookup']);
    expect(service.sendCalls, hasLength(1));
    expect(store.entries, isEmpty);
  });

  test(
    'sin acuse (404) reenvía la misma operación con el mismo contenido',
    () async {
      final service = FakeTransferService()
        ..sendResults.add(
          const TransferWriteFailed(
            message: UserMessage(title: 't', action: 'a'),
            kind: TransferFailureKind.outcomeUnknown,
          ),
        );
      final writes = PendingTransferWrites(store: MemoryPendingIntentStore());
      addTearDown(writes.dispose);
      await writes.restore(_account, destinationRanchId);
      await writes.start(
        service,
        accountId: _account,
        ranchId: destinationRanchId,
        write: _accept(),
      );
      final result = await writes.retry(
        service,
        accountId: _account,
        ranchId: destinationRanchId,
      );
      expect(result, isA<TransferWriteDone>());
      expect(service.order, ['send', 'lookup', 'send']);
      expect(
        service.sendCalls[0].operationId,
        service.sendCalls[1].operationId,
      );
      expect(
        service.sendCalls[1].write.toJson(operationId: 'x'),
        service.sendCalls[0].write.toJson(operationId: 'x'),
      );
    },
  );

  test('si la consulta del acuse falla, se conserva sin reenviar', () async {
    final service = FakeTransferService()..loseNextResponse = true;
    final writes = PendingTransferWrites(store: MemoryPendingIntentStore());
    addTearDown(writes.dispose);
    await writes.restore(_account, destinationRanchId);
    await writes.start(
      service,
      accountId: _account,
      ranchId: destinationRanchId,
      write: _accept(),
    );
    service.lookupResults.add(
      const ReceiptLookupFailed(
        problem: ReceiptLookupProblem.unavailable,
        message: UserMessage(title: 'Sin conexión.', action: 'Intenta luego.'),
      ),
    );
    final result = await writes.retry(
      service,
      accountId: _account,
      ranchId: destinationRanchId,
    );
    expect(
      (result as TransferWriteFailed).kind,
      TransferFailureKind.resultUnavailable,
    );
    expect(service.sendCalls, hasLength(1));
    expect(writes.pendingFor(_account, destinationRanchId), isNotNull);
  });

  test('429 sin dudas previas: reenvía la misma sin consultar', () async {
    final service = FakeTransferService()
      ..sendResults.add(
        const TransferWriteFailed(
          message: UserMessage(title: 't', action: 'a'),
          kind: TransferFailureKind.retryLater,
        ),
      );
    final writes = PendingTransferWrites(store: MemoryPendingIntentStore());
    addTearDown(writes.dispose);
    await writes.restore(_account, destinationRanchId);
    await writes.start(
      service,
      accountId: _account,
      ranchId: destinationRanchId,
      write: _accept(),
    );
    expect(writes.pendingFor(_account, destinationRanchId)!.inDoubt, isFalse);
    await writes.retry(
      service,
      accountId: _account,
      ranchId: destinationRanchId,
    );
    expect(service.order, ['send', 'send']);
    expect(service.sendCalls[0].operationId, service.sendCalls[1].operationId);
  });

  test('un 409 sin acuse sobre una escritura en duda se conserva', () async {
    final service = FakeTransferService()
      ..sendResults.addAll(const [
        TransferWriteFailed(
          message: UserMessage(title: 't', action: 'a'),
          kind: TransferFailureKind.outcomeUnknown,
        ),
        TransferWriteConflict(
          kind: TransferConflictKind.state,
          message: UserMessage(title: 't', action: 'a'),
        ),
      ]);
    final writes = PendingTransferWrites(store: MemoryPendingIntentStore());
    addTearDown(writes.dispose);
    await writes.restore(_account, destinationRanchId);
    await writes.start(
      service,
      accountId: _account,
      ranchId: destinationRanchId,
      write: _accept(),
    );
    await writes.retry(
      service,
      accountId: _account,
      ranchId: destinationRanchId,
    );
    // El primer envío pudo haberse registrado: no se retira.
    expect(writes.pendingFor(_account, destinationRanchId), isNotNull);
  });

  test(
    'el folio ocupado del acuse termina la escritura con la posición',
    () async {
      final service = FakeTransferService()..loseNextResponse = true;
      final writes = PendingTransferWrites(store: MemoryPendingIntentStore());
      addTearDown(writes.dispose);
      await writes.restore(_account, destinationRanchId);
      await writes.start(
        service,
        accountId: _account,
        ranchId: destinationRanchId,
        write: _accept(),
      );
      final op = service.sendCalls.single.operationId;
      service.lookupResults.add(
        ReceiptFound(
          receipt: ApiReceipt(
            operationId: op,
            status: ApiReceiptStatus.conflict,
            receivedAt: DateTime.utc(2026, 11, 20, 18),
            resourceId: null,
            resourceVersion: null,
          ),
          error: const ReceiptError(
            code: 'ANIMAL_FOLIO_CONFLICT',
            message: 'Ocupado.',
            details: [
              ApiErrorDetail(
                field: 'folios_destino[0].folio',
                code: 'ALREADY_EXISTS',
                message: 'Ocupado.',
              ),
            ],
          ),
        ),
      );
      final result = await writes.retry(
        service,
        accountId: _account,
        ranchId: destinationRanchId,
      );
      expect(result, isA<TransferWriteConflict>());
      expect((result as TransferWriteConflict).folioAnimalIndexes, {0});
      expect(writes.canStart(_account, destinationRanchId), isTrue);
      expect(service.sendCalls, hasLength(1));
    },
  );

  test('la corrección de un conflicto se enlaza y el enlace viaja en el '
      'reintento y tras un cierre', () async {
    final store = MemoryPendingIntentStore();
    final service = FakeTransferService()
      ..sendResults.add(
        const TransferWriteConflict(
          kind: TransferConflictKind.folio,
          message: UserMessage(title: 't', action: 'a'),
          durable: true,
        ),
      );
    final writes = PendingTransferWrites(store: store);
    await writes.restore(_account, destinationRanchId);
    await writes.start(
      service,
      accountId: _account,
      ranchId: destinationRanchId,
      write: _accept(),
    );
    final failed = service.sendCalls.single.operationId;
    expect(writes.unappliedFor(_account, destinationRanchId), failed);
    expect(writes.unappliedFor('otra-cuenta', destinationRanchId), isNull);

    service.loseNextResponse = true;
    await writes.start(
      service,
      accountId: _account,
      ranchId: destinationRanchId,
      write: _accept(),
      supersedes: failed,
    );
    expect(service.sendCalls.last.supersedes, failed);
    writes.dispose();

    final again = PendingTransferWrites(store: store);
    addTearDown(again.dispose);
    await again.restore(_account, destinationRanchId);
    expect(again.pendingFor(_account, destinationRanchId)!.supersedes, failed);
    service.lookupResults.add(const ReceiptAbsent());
    await again.retry(
      service,
      accountId: _account,
      ranchId: destinationRanchId,
    );
    expect(service.sendCalls.last.supersedes, failed);
    expect(
      service.sendCalls.last.operationId,
      service.sendCalls[1].operationId,
    );
  });

  test(
    'tras un cierre se recupera en duda y solo con su cuenta y rancho',
    () async {
      final store = MemoryPendingIntentStore();
      final service = FakeTransferService()..loseNextResponse = true;
      final first = PendingTransferWrites(store: store);
      await first.restore(_account, destinationRanchId);
      await first.start(
        service,
        accountId: _account,
        ranchId: destinationRanchId,
        write: _accept(),
      );
      first.dispose();

      final again = PendingTransferWrites(store: store);
      addTearDown(again.dispose);
      await again.restore(_account, destinationRanchId);
      await again.restore('otra-cuenta', destinationRanchId);
      await again.restore(_account, originRanchId);
      final restored = again.pendingFor(_account, destinationRanchId)!;
      expect(restored.inDoubt, isTrue);
      expect(restored.operationId, service.sendCalls.single.operationId);
      expect(again.pendingFor('otra-cuenta', destinationRanchId), isNull);
      expect(again.pendingFor(_account, originRanchId), isNull);
      expect(again.canStart('otra-cuenta', destinationRanchId), isTrue);
    },
  );

  test('una entrada ilegible no se ignora: bloquea empezar otra', () async {
    final store = MemoryPendingIntentStore();
    store.entries[transferIntentEntry(_account, destinationRanchId)] = '{roto';
    final writes = PendingTransferWrites(store: store);
    addTearDown(writes.dispose);
    await writes.restore(_account, destinationRanchId);
    expect(
      writes.restoreStateFor(_account, destinationRanchId),
      TransferRestoreState.failed,
    );
    expect(writes.canStart(_account, destinationRanchId), isFalse);
    expect(store.entries, isNotEmpty);
  });

  test('la entrada no contiene la cuenta ni el rancho tal cual', () {
    final entry = transferIntentEntry(_account, destinationRanchId);
    expect(entry, isNot(contains(_account)));
    expect(entry, isNot(contains(destinationRanchId)));
    expect(
      entry,
      isNot(transferIntentEntry('otra-cuenta', destinationRanchId)),
    );
  });
}
