// Cola, acuses, borradores y descargas: invariantes y separación por rancho
// (RF-14, RNF-02, RNF-07).

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/storage/download_repository.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';

import '../support/storage_fakes.dart';

const account = 'cuenta-ficticia-a';
const ranch1 = 'rancho-ficticio-1';
const ranch2 = 'rancho-ficticio-2';

OperationReceipt receiptFor(
  String operationId,
  ReceiptStatus status, {
  String? errorCode,
}) => OperationReceipt(
  operationId: operationId,
  status: status,
  receivedAt: DateTime.utc(2026, 11, 19, 18),
  resourceId: 'recurso-ficticio-1',
  resourceVersion: 4,
  errorCode: errorCode,
  errorMessage: errorCode == null ? null : 'Mensaje ficticio.',
);

DownloadPackage packageFor(String downloadId, String ranchId) =>
    DownloadPackage(
      downloadId: downloadId,
      ranchId: ranchId,
      schemaVersion: 1,
      asOf: DateTime.utc(2026, 11, 19, 10),
      offlineExpiresAt: DateTime.utc(2026, 11, 26, 10),
      manifest: {'download_id': downloadId, 'parts': 1},
    );

List<DownloadRecord> recordsNamed(List<String> ids) => [
  for (final id in ids)
    DownloadRecord(
      section: 'animals',
      resourceId: id,
      resourceVersion: 1,
      payload: {'arete': 'FICTICIO-$id'},
    ),
];

void main() {
  late FakePhone phone;
  late LocalStore store;

  setUp(() async {
    phone = await FakePhone.create();
    store = await phone.factory().open(account);
    bindDraftAccess(store, ranch1);
  });

  tearDown(() async {
    await store.close();
    await phone.dispose();
  });

  /// Ejecuta SQL de prueba directamente sobre el archivo de la cuenta.
  Future<void> rawExecute(String sql) async {
    final db = await phone.rawOpen(phone.pathOf(account));
    await db.execute(sql);
    await db.close();
  }

  group('Cola de operaciones', () {
    test('enqueue guarda la operación completa en ON_DEVICE', () async {
      await store.queue.enqueue(fakeOperation('op-1'));
      final op = await store.queue.find(ranch1, 'op-1');
      expect(op, isNotNull);
      op!;
      expect(op.state, OperationState.onDevice);
      expect(op.deviceId, 'dispositivo-ficticio-1');
      expect(op.kind, 'PESO_PRUEBA');
      expect(op.resourceId, 'animal-ficticio-1');
      expect(op.baseVersion, 3);
      expect(op.effectiveDate, '2026-11-18');
      expect(op.authorizationRef, 'autorizacion-ficticia-1');
      expect(op.captureContext, {'declared_at': '2026-11-18T15:00:00Z'});
      expect(op.payload, {'peso_kg': 41.5, 'nota': 'dato ficticio'});
      expect(op.createdAt!.isUtc, isTrue);
    });

    test('un operation_id repetido se rechaza sin sobrescribir', () async {
      await store.queue.enqueue(fakeOperation('op-1'));
      await expectLater(
        store.queue.enqueue(
          fakeOperation('op-1', payload: {'peso_kg': 99, 'nota': 'otro'}),
        ),
        throwsA(isA<DuplicateOperation>()),
      );
      // Tampoco desde otro rancho.
      await expectLater(
        store.queue.enqueue(fakeOperation('op-1', ranchId: ranch2)),
        throwsA(isA<DuplicateOperation>()),
      );
      final op = await store.queue.find(ranch1, 'op-1');
      expect(op!.payload, {'peso_kg': 41.5, 'nota': 'dato ficticio'});
      expect(await store.queue.find(ranch2, 'op-1'), isNull);
    });

    test(
      'enqueue es atómico: un dato inválido no deja nada guardado',
      () async {
        await expectLater(
          store.queue.enqueue(
            QueuedOperation(
              operationId: 'op-invalida',
              ranchId: ranch1,
              deviceId: 'dispositivo-ficticio-1',
              kind: 'PESO_PRUEBA',
              baseVersion: 0, // viola CHECK (base_version > 0)
              payload: const {},
            ),
          ),
          throwsA(anything),
        );
        expect(await store.queue.find(ranch1, 'op-invalida'), isNull);
        expect(await store.queue.pendingCount(ranch1), 0);
      },
    );

    test('pendientes y conteos se separan por rancho', () async {
      await store.queue.enqueue(fakeOperation('op-1'));
      await store.queue.enqueue(fakeOperation('op-2'));
      await store.queue.enqueue(fakeOperation('op-3', ranchId: ranch2));

      expect((await store.queue.pending(ranch1)).map((o) => o.operationId), [
        'op-1',
        'op-2',
      ]);
      expect((await store.queue.pending(ranch2)).map((o) => o.operationId), [
        'op-3',
      ]);
      expect(await store.queue.pendingCount(ranch1), 2);
      expect(await store.queue.pendingCount(ranch2), 1);
      expect(await store.queue.pendingCount('rancho-sin-datos'), 0);
      expect(await store.queue.pendingCountsByRanch(), {ranch1: 2, ranch2: 1});
    });

    test('un id de otro rancho no se lee ni se modifica', () async {
      await store.queue.enqueue(fakeOperation('op-ajena', ranchId: ranch2));

      expect(await store.queue.find(ranch1, 'op-ajena'), isNull);
      await expectLater(
        store.queue.recordReceipt(
          ranch1,
          receiptFor('op-ajena', ReceiptStatus.confirmed),
        ),
        throwsA(isA<LocalRecordNotFound>()),
      );
      expect(await store.queue.receipt(ranch2, 'op-ajena'), isNull);
      expect(
        (await store.queue.find(ranch2, 'op-ajena'))!.state,
        OperationState.onDevice,
      );
      expect(await store.queue.purgeConfirmed(ranch1), 0);
      expect(await store.queue.pendingCount(ranch2), 1);
    });

    test('recordReceipt guarda acuse y estado juntos', () async {
      await store.queue.enqueue(fakeOperation('op-1'));
      await store.queue.recordReceipt(
        ranch1,
        receiptFor(
          'op-1',
          ReceiptStatus.conflict,
          errorCode: 'VERSION_CONFLICT',
        ),
      );

      final op = await store.queue.find(ranch1, 'op-1');
      expect(op!.state, OperationState.conflict);
      final receipt = await store.queue.receipt(ranch1, 'op-1');
      expect(receipt!.status, ReceiptStatus.conflict);
      expect(receipt.errorCode, 'VERSION_CONFLICT');
      expect(receipt.resourceVersion, 4);
      expect(receipt.receivedAt, DateTime.utc(2026, 11, 19, 18));
      // Un conflicto sigue pendiente: no se pierde de vista.
      expect(await store.queue.pendingCount(ranch1), 1);
    });

    test('si falla guardar el acuse, el estado no cambia', () async {
      await store.queue.enqueue(fakeOperation('op-1'));
      await rawExecute('''
CREATE TRIGGER prueba_falla_acuse BEFORE INSERT ON receipts
BEGIN SELECT RAISE(ABORT, 'falla de prueba'); END''');

      await expectLater(
        store.queue.recordReceipt(
          ranch1,
          receiptFor('op-1', ReceiptStatus.confirmed),
        ),
        throwsA(anything),
      );
      expect(
        (await store.queue.find(ranch1, 'op-1'))!.state,
        OperationState.onDevice,
      );
      expect(await store.queue.receipt(ranch1, 'op-1'), isNull);
    });

    test('no hay forma de borrar pendientes, rechazos ni conflictos', () async {
      await store.queue.enqueue(fakeOperation('op-pendiente'));
      await store.queue.enqueue(fakeOperation('op-rechazada'));
      await store.queue.enqueue(fakeOperation('op-conflicto'));
      await store.queue.recordReceipt(
        ranch1,
        receiptFor('op-rechazada', ReceiptStatus.rejected, errorCode: 'X'),
      );
      await store.queue.recordReceipt(
        ranch1,
        receiptFor('op-conflicto', ReceiptStatus.conflict, errorCode: 'Y'),
      );

      expect(await store.queue.purgeConfirmed(ranch1), 0);
      expect(await store.queue.pendingCount(ranch1), 3);

      // Ni siquiera con SQL directo: la base lo impide.
      final db = await phone.rawOpen(phone.pathOf(account));
      addTearDown(db.close);
      await expectLater(
        db.delete(
          'operations',
          where: 'operation_id = ?',
          whereArgs: ['op-pendiente'],
        ),
        throwsA(anything),
      );
      await expectLater(db.delete('operations'), throwsA(anything));
      expect(await store.queue.pendingCount(ranch1), 3);
    });

    test('la purga solo retira confirmadas con acuse confirmado', () async {
      await store.queue.enqueue(fakeOperation('op-confirmada'));
      await store.queue.enqueue(fakeOperation('op-revision'));
      await store.queue.enqueue(fakeOperation('op-pendiente'));
      await store.queue.enqueue(
        fakeOperation('op-confirmada-2', ranchId: ranch2),
      );
      for (final (ranch, id, status) in [
        (ranch1, 'op-confirmada', ReceiptStatus.confirmed),
        (ranch1, 'op-revision', ReceiptStatus.underReview),
        (ranch2, 'op-confirmada-2', ReceiptStatus.confirmed),
      ]) {
        await store.queue.recordReceipt(ranch, receiptFor(id, status));
      }

      expect(await store.queue.purgeConfirmed(ranch1), 1);
      expect(await store.queue.find(ranch1, 'op-confirmada'), isNull);
      expect(await store.queue.receipt(ranch1, 'op-confirmada'), isNull);
      expect(await store.queue.find(ranch1, 'op-revision'), isNotNull);
      expect(await store.queue.find(ranch1, 'op-pendiente'), isNotNull);
      // El otro rancho no se tocó.
      expect(await store.queue.find(ranch2, 'op-confirmada-2'), isNotNull);
    });
  });

  group('Borradores', () {
    Draft draft(String id, String ranchId, {String nota = 'uno'}) => Draft(
      draftId: id,
      ranchId: ranchId,
      kind: 'BIRTH_CREATE',
      payload: {'nota': nota},
    );

    test('guardar, leer, listar y eliminar dentro del rancho', () async {
      await store.drafts.save(draft('b-1', ranch1));
      await store.drafts.save(draft('b-2', ranch1));
      await store.drafts.save(draft('b-1', ranch1, nota: 'editado'));

      expect((await store.drafts.find(ranch1, 'b-1'))!.payload, {
        'nota': 'editado',
      });
      expect(
        (await store.drafts.list(ranch1)).map((d) => d.draftId),
        unorderedEquals(['b-1', 'b-2']),
      );
      expect(await store.drafts.delete(ranch1, 'b-1'), isTrue);
      expect(await store.drafts.find(ranch1, 'b-1'), isNull);
    });

    test('no ve ni modifica borradores de otro rancho', () async {
      final other = await phone.factory().open(account);
      bindDraftAccess(other, ranch2);
      await other.drafts.save(draft('b-ajeno', ranch2));

      expect(await store.drafts.find(ranch1, 'b-ajeno'), isNull);
      expect(await store.drafts.list(ranch1), isEmpty);
      expect(await store.drafts.delete(ranch1, 'b-ajeno'), isFalse);
      await expectLater(
        store.drafts.save(draft('b-ajeno', ranch1, nota: 'intrusa')),
        throwsA(isA<LocalAccessDenied>()),
      );
      expect((await other.drafts.find(ranch2, 'b-ajeno'))!.payload, {
        'nota': 'uno',
      });
      await other.close();
    });

    test('eliminar borradores no toca la cola', () async {
      await store.queue.enqueue(fakeOperation('op-1'));
      await store.drafts.save(draft('b-1', ranch1));
      await store.drafts.delete(ranch1, 'b-1');
      expect(await store.queue.pendingCount(ranch1), 1);
    });
  });

  group('Descargas', () {
    test('solo se leen registros del paquete activo', () async {
      await store.downloads.saveStaging(
        packageFor('d-1', ranch1),
        recordsNamed(['a1', 'a2']),
      );
      expect(await store.downloads.activePackage(ranch1), isNull);
      expect(await store.downloads.activeRecords(ranch1), isEmpty);

      await store.downloads.activate(ranch1, 'd-1');
      final active = await store.downloads.activePackage(ranch1);
      expect(active!.status, DownloadStatus.active);
      expect(active.activatedAt, isNotNull);
      expect(
        (await store.downloads.activeRecords(ranch1)).map((r) => r.resourceId),
        ['a1', 'a2'],
      );
      expect(
        await store.downloads.activeRecords(ranch1, section: 'otra'),
        isEmpty,
      );
    });

    test('activar reemplaza de forma atómica la copia anterior', () async {
      await store.downloads.saveStaging(
        packageFor('d-1', ranch1),
        recordsNamed(['a1']),
      );
      await store.downloads.activate(ranch1, 'd-1');
      await store.downloads.saveStaging(
        packageFor('d-2', ranch1),
        recordsNamed(['b1', 'b2']),
      );
      // Mientras d-2 está en preparación se sigue viendo d-1.
      expect(
        (await store.downloads.activeRecords(ranch1)).map((r) => r.resourceId),
        ['a1'],
      );

      await store.downloads.activate(ranch1, 'd-2');
      expect((await store.downloads.activePackage(ranch1))!.downloadId, 'd-2');
      expect(
        (await store.downloads.activeRecords(ranch1)).map((r) => r.resourceId),
        ['b1', 'b2'],
      );
    });

    test('si la activación falla se conserva la copia anterior', () async {
      await store.downloads.saveStaging(
        packageFor('d-1', ranch1),
        recordsNamed(['a1']),
      );
      await store.downloads.activate(ranch1, 'd-1');
      await store.downloads.saveStaging(
        packageFor('d-2', ranch1),
        recordsNamed(['b1']),
      );
      await rawExecute('''
CREATE TRIGGER prueba_falla_activar BEFORE UPDATE ON download_packages
BEGIN SELECT RAISE(ABORT, 'falla de prueba'); END''');

      await expectLater(
        store.downloads.activate(ranch1, 'd-2'),
        throwsA(anything),
      );
      expect((await store.downloads.activePackage(ranch1))!.downloadId, 'd-1');
      expect(
        (await store.downloads.activeRecords(ranch1)).map((r) => r.resourceId),
        ['a1'],
      );
    });

    test('un paquete con registros inválidos no se guarda a medias', () async {
      await expectLater(
        store.downloads.saveStaging(
          packageFor('d-1', ranch1),
          recordsNamed(['a1', 'a1']), // llave primaria repetida
        ),
        throwsA(anything),
      );
      await expectLater(
        store.downloads.activate(ranch1, 'd-1'),
        throwsA(isA<LocalRecordNotFound>()),
      );
    });

    test('no ve, activa ni retira copias de otro rancho', () async {
      await store.downloads.saveStaging(
        packageFor('d-ajeno', ranch2),
        recordsNamed(['x1']),
      );
      await expectLater(
        store.downloads.activate(ranch1, 'd-ajeno'),
        throwsA(isA<LocalRecordNotFound>()),
      );
      await store.downloads.activate(ranch2, 'd-ajeno');

      expect(await store.downloads.activePackage(ranch1), isNull);
      expect(await store.downloads.activeRecords(ranch1), isEmpty);
      expect(await store.downloads.removeDownloads(ranch1), 0);
      expect(
        (await store.downloads.activeRecords(ranch2)).map((r) => r.resourceId),
        ['x1'],
      );
    });

    test('removeDownloads no toca cola, acuses ni borradores', () async {
      await store.queue.enqueue(fakeOperation('op-1'));
      await store.queue.enqueue(fakeOperation('op-2'));
      await store.queue.recordReceipt(
        ranch1,
        receiptFor('op-2', ReceiptStatus.underReview),
      );
      await store.drafts.save(
        const Draft(
          draftId: 'b-1',
          ranchId: ranch1,
          kind: 'BIRTH_CREATE',
          payload: {'nota': 'uno'},
        ),
      );
      await store.downloads.saveStaging(
        packageFor('d-1', ranch1),
        recordsNamed(['a1']),
      );
      await store.downloads.activate(ranch1, 'd-1');
      await store.downloads.saveStaging(
        packageFor('d-2', ranch1),
        recordsNamed(['b1']),
      );

      expect(await store.downloads.removeDownloads(ranch1), 2);
      expect(await store.downloads.activePackage(ranch1), isNull);
      expect(await store.downloads.activeRecords(ranch1), isEmpty);

      expect(await store.queue.pendingCount(ranch1), 2);
      expect(await store.queue.receipt(ranch1, 'op-2'), isNotNull);
      expect(await store.drafts.find(ranch1, 'b-1'), isNotNull);

      // Los registros se fueron con sus paquetes (llaves foráneas activas).
      final db = await phone.rawOpen(phone.pathOf(account));
      addTearDown(db.close);
      expect(await db.query('download_records'), isEmpty);
    });
  });
}
