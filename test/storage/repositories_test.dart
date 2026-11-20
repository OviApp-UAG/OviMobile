// Cola, acuses, borradores y descargas: invariantes y separación por rancho
// (RF-14, RNF-02, RNF-07).

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store.dart' as production;
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/storage/storage_admission.dart';

import '../support/download_storage_fixture.dart';

import 'package:sqflite_sqlcipher/sqlite_api.dart';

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

  Set<String> animalCoverage(
    LocalStoreAccessContext context,
    DownloadAccessAction action,
    DownloadPackage package, {
    DownloadPackage? previous,
    List<DownloadRecord>? records,
  }) => {'animals'};

  Future<LocalStore> openFixture(
    String id, {
    TestDownloadVerifier? verifier,
  }) async {
    final bootstrap = await phone.factory().open(id);
    await bootstrap.close();
    return openDownloadFixture(
      await phone.rawOpen(phone.pathOf(id)),
      id,
      verifier,
    );
  }

  void bindFixture(
    LocalStore store,
    String ranch, {
    bool Function(OfflinePermission)? allows,
    QueueMaintenanceAuthorizer? queueMaintenance,
  }) {
    store.bindAccess(
      (
        identity: (
          accountId: store.accountId,
          deviceId: 'dispositivo-ficticio-1',
        ),
        authorizationId: 'autorizacion-ficticia-1',
        permission: (
          ranchId: ranch,
          section: 'animals',
          capability: OfflineCapability.consult,
        ),
        generation: 1,
        lockGeneration: 1,
      ),
      () => true,
      allows ?? (_) => true,
      queueMaintenance: queueMaintenance,
    );
  }

  setUp(() async {
    phone = await FakePhone.create();
    store = await openFixture(account, verifier: animalCoverage);
    bindFixture(store, ranch1, queueMaintenance: (_, _, _) => true);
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
    Future<LocalStore> openOtherRanch() async {
      final other = await openFixture(account);
      addTearDown(other.close);
      bindFixture(other, ranch2, queueMaintenance: (_, _, _) => true);
      return other;
    }

    test('enqueue guarda la operación completa en ON_DEVICE', () async {
      final id = await enqueueTestOperation(store.queue, fakeOperation());
      final op = await store.queue.find(ranch1, id);
      expect(op, isNotNull);
      op!;
      expect(
        op.operationId,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
      expect(op.state, OperationState.onDevice);
      expect(op.deviceId, 'dispositivo-ficticio-1');
      expect(op.kind, 'WEIGHT_CREATE');
      expect(op.resourceId, 'animal-ficticio-1');
      expect(op.baseVersion, 3);
      expect(op.effectiveDate, '2026-11-18');
      expect(op.authorizationRef, 'autorizacion-ficticia-1');
      expect(op.captureContext, {'declared_at': '2026-11-18T15:00:00Z'});
      expect(op.payload, {'peso_kg': 41.5, 'nota': 'dato ficticio'});
      expect(op.createdAt!.isUtc, isTrue);
    });

    test(
      'una captura preparada es de un solo uso y pertenece a su rancho',
      () async {
        final prepared = await store.queue.prepare(fakeOperation());
        await store.queue.enqueue(prepared);
        final denied = throwsA(isA<LocalAccessDenied>());
        await expectLater(store.queue.enqueue(prepared), denied);
        final other = await openOtherRanch();
        await expectLater(other.queue.enqueue(prepared), denied);
        await expectLater(other.queue.reconcile(prepared), denied);
        final op = await store.queue.reconcile(prepared);
        expect(op!.payload, {'peso_kg': 41.5, 'nota': 'dato ficticio'});
        expect(await other.queue.find(ranch2, prepared.operationId), isNull);
        expect(await store.queue.pendingCount(ranch1), 1);
      },
    );

    test(
      'enqueue revierte ante la restricción CHECK de base_version',
      () async {
        final prepared = await store.queue.prepare(
          const OperationCapture(
            ranchId: ranch1,
            deviceId: 'dispositivo-ficticio-1',
            kind: 'WEIGHT_CREATE',
            authorizationRef: 'autorizacion-ficticia-1',
            baseVersion: 0,
            payload: {},
          ),
        );
        await expectLater(
          store.queue.enqueue(prepared),
          throwsA(
            isA<DatabaseException>().having(
              (error) => error.toString(),
              'restricción',
              contains(
                'CHECK constraint failed: base_version IS NULL OR base_version > 0',
              ),
            ),
          ),
        );
        expect(await store.queue.find(ranch1, prepared.operationId), isNull);
        expect(await store.queue.pendingCount(ranch1), 0);
      },
    );

    test('pendientes y conteos se separan por rancho', () async {
      final first = await enqueueTestOperation(store.queue, fakeOperation());
      final second = await enqueueTestOperation(store.queue, fakeOperation());
      final other = await openOtherRanch();
      final third = await enqueueTestOperation(
        other.queue,
        fakeOperation(ranchId: ranch2),
      );

      expect((await store.queue.pending(ranch1)).map((o) => o.operationId), [
        first,
        second,
      ]);
      expect((await other.queue.pending(ranch2)).map((o) => o.operationId), [
        third,
      ]);
      expect(await store.queue.pendingCount(ranch1), 2);
      expect(await other.queue.pendingCount(ranch2), 1);
      await expectLater(
        store.queue.pendingCount(ranch2),
        throwsA(isA<LocalAccessDenied>()),
      );
      expect(await store.queue.pendingCountsByRanch(), {ranch1: 2});
      expect(await other.queue.pendingCountsByRanch(), {ranch2: 1});
    });

    test('un id de otro rancho no se lee ni se modifica', () async {
      final other = await openOtherRanch();
      final id = await enqueueTestOperation(
        other.queue,
        fakeOperation(ranchId: ranch2),
      );

      expect(await store.queue.find(ranch1, id), isNull);
      await expectLater(
        store.queue.recordReceipt(
          ranch1,
          receiptFor(id, ReceiptStatus.confirmed),
        ),
        throwsA(isA<LocalRecordNotFound>()),
      );
      expect(await other.queue.receipt(ranch2, id), isNull);
      expect(
        (await other.queue.find(ranch2, id))!.state,
        OperationState.onDevice,
      );
      expect(await store.queue.purgeConfirmed(ranch1), 0);
      expect(await other.queue.pendingCount(ranch2), 1);
    });

    test('recordReceipt guarda acuse y estado juntos', () async {
      final id = await enqueueTestOperation(store.queue, fakeOperation());
      await store.queue.recordReceipt(
        ranch1,
        receiptFor(id, ReceiptStatus.conflict, errorCode: 'VERSION_CONFLICT'),
      );

      final op = await store.queue.find(ranch1, id);
      expect(op!.state, OperationState.conflict);
      final receipt = await store.queue.receipt(ranch1, id);
      expect(receipt!.status, ReceiptStatus.conflict);
      expect(receipt.errorCode, 'VERSION_CONFLICT');
      expect(receipt.resourceVersion, 4);
      expect(receipt.receivedAt, DateTime.utc(2026, 11, 19, 18));
      // Un conflicto sigue pendiente: no se pierde de vista.
      expect(await store.queue.pendingCount(ranch1), 1);
    });

    test('si falla guardar el acuse, el estado no cambia', () async {
      final id = await enqueueTestOperation(store.queue, fakeOperation());
      await rawExecute('''
CREATE TRIGGER prueba_falla_acuse BEFORE INSERT ON receipts
BEGIN SELECT RAISE(ABORT, 'falla de prueba'); END''');

      await expectLater(
        store.queue.recordReceipt(
          ranch1,
          receiptFor(id, ReceiptStatus.confirmed),
        ),
        throwsA(anything),
      );
      expect(
        (await store.queue.find(ranch1, id))!.state,
        OperationState.onDevice,
      );
      expect(await store.queue.receipt(ranch1, id), isNull);
    });

    test('no hay forma de borrar pendientes, rechazos ni conflictos', () async {
      final pendingId = await enqueueTestOperation(
        store.queue,
        fakeOperation(),
      );
      final rejectedId = await enqueueTestOperation(
        store.queue,
        fakeOperation(),
      );
      final conflictId = await enqueueTestOperation(
        store.queue,
        fakeOperation(),
      );
      await store.queue.recordReceipt(
        ranch1,
        receiptFor(rejectedId, ReceiptStatus.rejected, errorCode: 'X'),
      );
      await store.queue.recordReceipt(
        ranch1,
        receiptFor(conflictId, ReceiptStatus.conflict, errorCode: 'Y'),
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
          whereArgs: [pendingId],
        ),
        throwsA(anything),
      );
      await expectLater(db.delete('operations'), throwsA(anything));
      expect(await store.queue.pendingCount(ranch1), 3);
    });

    test('la purga solo retira confirmadas con acuse confirmado', () async {
      final confirmed = await enqueueTestOperation(
        store.queue,
        fakeOperation(),
      );
      final review = await enqueueTestOperation(store.queue, fakeOperation());
      final pending = await enqueueTestOperation(store.queue, fakeOperation());
      final other = await openOtherRanch();
      final otherConfirmed = await enqueueTestOperation(
        other.queue,
        fakeOperation(ranchId: ranch2),
      );
      for (final (ranch, id, status) in [
        (ranch1, confirmed, ReceiptStatus.confirmed),
        (ranch1, review, ReceiptStatus.underReview),
        (ranch2, otherConfirmed, ReceiptStatus.confirmed),
      ]) {
        await (ranch == ranch1 ? store : other).queue.recordReceipt(
          ranch,
          receiptFor(id, status),
        );
      }

      expect(await store.queue.purgeConfirmed(ranch1), 1);
      expect(await store.queue.find(ranch1, confirmed), isNull);
      expect(await store.queue.receipt(ranch1, confirmed), isNull);
      expect(await store.queue.find(ranch1, review), isNotNull);
      expect(await store.queue.find(ranch1, pending), isNotNull);
      // El otro rancho no se tocó.
      expect(await other.queue.find(ranch2, otherConfirmed), isNotNull);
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
      final other = await openFixture(account);
      bindFixture(other, ranch2);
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
      await enqueueTestOperation(store.queue, fakeOperation());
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
        await store.downloads.activeRecords(ranch1, section: 'weights'),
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
      final other = await openFixture(account, verifier: animalCoverage);
      addTearDown(other.close);
      bindFixture(other, ranch2);
      await other.downloads.saveStaging(
        packageFor('d-ajeno', ranch2),
        recordsNamed(['x1']),
      );
      await expectLater(
        store.downloads.activate(ranch1, 'd-ajeno'),
        throwsA(isA<LocalRecordNotFound>()),
      );
      await other.downloads.activate(ranch2, 'd-ajeno');

      expect(await store.downloads.activePackage(ranch1), isNull);
      expect(await store.downloads.activeRecords(ranch1), isEmpty);
      expect(await store.downloads.removeDownloads(ranch1), 0);
      await expectLater(
        store.downloads.activeRecords(ranch2),
        throwsA(isA<LocalAccessDenied>()),
      );
      expect(
        (await other.downloads.activeRecords(ranch2)).map((r) => r.resourceId),
        ['x1'],
      );
    });

    test(
      'filtra registros y deniega manifiestos de cobertura parcial',
      () async {
        var limited = false;
        var replacementAllowed = true;
        final copy = await openFixture(
          account,
          verifier: (_, action, package, {previous, records}) {
            if (action == DownloadAccessAction.activate &&
                !replacementAllowed) {
              return null;
            }
            return switch (package.downloadId) {
              'full' || 'same-sections' => {'animals', 'weights'},
              'partial' => {'animals'},
              _ => null,
            };
          },
        );
        addTearDown(copy.close);
        bindFixture(
          copy,
          ranch1,
          allows: (permission) =>
              permission.capability == OfflineCapability.consult &&
              (!limited || permission.section == 'animals'),
        );
        final denied = throwsA(isA<LocalAccessDenied>());
        final records = [
          ...recordsNamed(['a1']),
          const DownloadRecord(
            section: 'weights',
            resourceId: 'w1',
            payload: {},
          ),
        ];
        await expectLater(
          copy.downloads.saveStaging(packageFor('unknown', ranch1), records),
          denied,
        );
        await expectLater(
          copy.downloads.saveStaging(packageFor('partial', ranch1), records),
          denied,
        );
        await copy.downloads.saveStaging(packageFor('full', ranch1), records);
        await copy.downloads.activate(ranch1, 'full');
        expect(
          (await copy.downloads.activePackage(ranch1))?.downloadId,
          'full',
        );
        limited = true;
        expect(
          (await copy.downloads.activeRecords(ranch1)).map((r) => r.resourceId),
          ['a1'],
        );
        await expectLater(
          copy.downloads.activeRecords(ranch1, section: 'weights'),
          denied,
        );
        await expectLater(
          copy.downloads.activeRecords(ranch1, section: 'unknown'),
          denied,
        );
        await expectLater(copy.downloads.activePackage(ranch1), denied);
        await expectLater(copy.downloads.removeDownloads(ranch1), denied);
        await copy.downloads.saveStaging(
          packageFor('partial', ranch1),
          recordsNamed(['a2']),
        );
        await expectLater(copy.downloads.activate(ranch1, 'partial'), denied);
        limited = false;
        await expectLater(copy.downloads.activate(ranch1, 'partial'), denied);
        await copy.downloads.saveStaging(
          packageFor('same-sections', ranch1),
          recordsNamed(['a2']),
        );
        replacementAllowed = false;
        await expectLater(
          copy.downloads.activate(ranch1, 'same-sections'),
          denied,
        );
        expect(
          (await copy.downloads.activePackage(ranch1))?.downloadId,
          'full',
        );
        expect(
          (await copy.downloads.activeRecords(ranch1)).map((r) => r.resourceId),
          ['a1', 'w1'],
        );
      },
    );

    test('descarta lecturas tardías y omite secciones desconocidas', () async {
      await store.downloads.saveStaging(
        packageFor('d-1', ranch1),
        recordsNamed(['a1']),
      );
      await store.downloads.activate(ranch1, 'd-1');
      await rawExecute("""
INSERT INTO download_records (download_id, section, resource_id, ranch_id, payload)
VALUES ('d-1', 'unknown', 'hidden', '$ranch1', '{}')
""");
      expect(
        (await store.downloads.activeRecords(ranch1)).single.resourceId,
        'a1',
      );
      await expectLater(
        store.downloads.activePackage(ranch1),
        throwsA(isA<LocalAccessDenied>()),
      );

      final copy = await openFixture(account);
      addTearDown(copy.close);
      var checks = 0;
      Future<void>? closing;
      bindFixture(
        copy,
        ranch1,
        allows: (permission) {
          if (permission.section != 'animals') return false;
          if (++checks == 2) {
            closing = copy.close();
            expect(copy.isClosed, isFalse);
            return false;
          }
          return true;
        },
      );
      await expectLater(
        copy.downloads.activeRecords(ranch1),
        throwsA(isA<LocalAccessDenied>()),
      );
      await closing!;
      expect(copy.isClosed, isTrue);
    });

    test(
      'la reapertura restaura la copia solo de la cuenta original',
      () async {
        await store.downloads.saveStaging(
          packageFor('d-1', ranch1),
          recordsNamed(['a1']),
        );
        await store.downloads.activate(ranch1, 'd-1');
        await store.downloads.saveStaging(
          packageFor('staged', ranch1),
          recordsNamed(['s1']),
        );
        final old = store.downloads;
        await store.close();
        final other = await phone.factory().open('other-account');
        addTearDown(other.close);
        bindDraftAccess(other, ranch1);
        expect(await other.downloads.activeRecords(ranch1), isEmpty);
        await expectLater(
          other.downloads.saveStaging(
            production.DownloadPackage(
              downloadId: 'd-1',
              ranchId: ranch1,
              schemaVersion: 1,
              asOf: DateTime.utc(2026),
              manifest: const {},
            ),
            [],
          ),
          throwsA(isA<LocalAccessDenied>()),
        );
        final reopened = await phone.factory().open(account);
        addTearDown(reopened.close);
        bindDraftAccess(reopened, ranch1);
        expect(
          (await reopened.downloads.activeRecords(ranch1)).single.resourceId,
          'a1',
        );
        final denied = throwsA(isA<LocalAccessDenied>());
        await expectLater(old.activeRecords(ranch1), denied);
        await expectLater(reopened.downloads.activePackage(ranch1), denied);
        await expectLater(
          reopened.downloads.activate(ranch1, 'staged'),
          denied,
        );
        await expectLater(reopened.downloads.removeDownloads(ranch1), denied);
        final raw = await phone.rawOpen(phone.pathOf(account));
        addTearDown(raw.close);
        final rows = await raw.query(
          'download_packages',
          orderBy: 'download_id',
        );
        expect(rows.map((r) => (r['download_id'], r['status'])), [
          ('d-1', 'ACTIVE'),
          ('staged', 'STAGING'),
        ]);
      },
    );

    test('removeDownloads no toca cola, acuses ni borradores', () async {
      await enqueueTestOperation(store.queue, fakeOperation());
      final id = await enqueueTestOperation(store.queue, fakeOperation());
      await store.queue.recordReceipt(
        ranch1,
        receiptFor(id, ReceiptStatus.underReview),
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
      expect(await store.queue.receipt(ranch1, id), isNotNull);
      expect(await store.drafts.find(ranch1, 'b-1'), isNotNull);

      // Los registros se fueron con sus paquetes (llaves foráneas activas).
      final db = await phone.rawOpen(phone.pathOf(account));
      addTearDown(db.close);
      expect(await db.query('download_records'), isEmpty);
    });
  });
}
