import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/storage/storage_admission.dart';

import '../support/storage_fakes.dart';

const ranch = 'rancho-ficticio-1';

void main() {
  late FakePhone phone;
  late LocalStore store;
  final denied = throwsA(isA<LocalAccessDenied>());
  setUp(() async {
    phone = await FakePhone.create();
    store = await phone.factory().open('queue-account');
  });
  tearDown(() async {
    await store.close();
    await phone.dispose();
  });

  OperationReceipt receipt(String id) => OperationReceipt(
    operationId: id,
    status: ReceiptStatus.confirmed,
    receivedAt: DateTime.utc(2026, 11, 20),
  );

  test('unbound queue denies all operations', () async {
    await expectLater(
      enqueueTestOperation(store.queue, fakeOperation()),
      denied,
    );
    await expectLater(store.queue.find(ranch, 'op'), denied);
    await expectLater(store.queue.pending(ranch), denied);
    await expectLater(store.queue.pendingCount(ranch), denied);
    await expectLater(store.queue.pendingCountsByRanch(), denied);
    await expectLater(store.queue.receipt(ranch, 'op'), denied);
    await expectLater(store.queue.recordReceipt(ranch, receipt('op')), denied);
    await expectLater(store.queue.purgeConfirmed(ranch), denied);
  });

  test(
    'capture checks kind, device, authorization reference and capability',
    () async {
      bindDraftAccess(
        store,
        ranch,
        allows: (permission) =>
            permission.capability == OfflineCapability.consult ||
            permission.section == 'weights',
      );
      for (final invalid in [
        fakeOperation(kind: 'UNKNOWN'),
        fakeOperation(kind: 'BIRTH_CREATE'),
        fakeOperation(deviceId: 'other'),
        fakeOperation(authorizationRef: 'other'),
        fakeOperation(authorizationRef: null),
      ]) {
        await expectLater(enqueueTestOperation(store.queue, invalid), denied);
      }
      await enqueueTestOperation(store.queue, fakeOperation());
      expect(await store.queue.pendingCount(ranch), 1);
    },
  );

  test(
    'counts and receipts filter sections; business permission cannot maintain',
    () async {
      var limited = false;
      var maintenanceAllowed = true;
      bindDraftAccess(
        store,
        ranch,
        allows: (permission) => !limited || permission.section == 'weights',
        queueMaintenance: (_, _, _) => maintenanceAllowed,
      );
      final weight = await enqueueTestOperation(store.queue, fakeOperation());
      final birth = await enqueueTestOperation(
        store.queue,
        fakeOperation(kind: 'BIRTH_CREATE'),
      );
      final birthReceipt = await enqueueTestOperation(
        store.queue,
        fakeOperation(kind: 'BIRTH_CREATE'),
      );
      await store.queue.recordReceipt(ranch, receipt(birthReceipt));
      limited = true;
      maintenanceAllowed = false;
      expect(await store.queue.find(ranch, birth), isNull);
      expect(await store.queue.receipt(ranch, birthReceipt), isNull);
      expect(await store.queue.pendingCount(ranch), 1);
      expect(await store.queue.pendingCountsByRanch(), {ranch: 1});
      await expectLater(
        store.queue.recordReceipt(ranch, receipt(weight)),
        denied,
      );
      await expectLater(store.queue.purgeConfirmed(ranch), denied);
      limited = false;
      expect(await store.queue.pendingCount(ranch), 2);
      expect(await store.queue.receipt(ranch, birthReceipt), isNotNull);
    },
  );

  test(
    'only a committed or uncertain preparation can reconcile a matching row',
    () async {
      bindDraftAccess(store, ranch);
      final originalId = await enqueueTestOperation(
        store.queue,
        fakeOperation(),
      );
      final prepared = await store.queue.prepare(
        fakeOperation(payload: {'peso_kg': 99}),
      );
      final raw = await phone.rawOpen(phone.pathOf(store.accountId));
      addTearDown(raw.close);
      final before = (await raw.query('operations')).single;
      await raw.insert('operations', {
        ...before,
        'operation_id': prepared.operationId,
      });
      final original = await raw.query(
        'operations',
        where: 'operation_id = ?',
        whereArgs: [prepared.operationId],
      );
      await expectLater(store.queue.reconcile(prepared), denied);
      await expectLater(store.queue.enqueue(prepared), denied);
      await expectLater(store.queue.reconcile(prepared), denied);
      expect(
        await raw.query(
          'operations',
          where: 'operation_id = ?',
          whereArgs: [prepared.operationId],
        ),
        original,
      );
      expect(await store.queue.find(ranch, originalId), isNotNull);
      expect(await store.queue.pendingCount(ranch), 2);
    },
  );

  test('concurrent enqueue consumes the preparation once', () async {
    bindDraftAccess(store, ranch);
    final prepared = await store.queue.prepare(fakeOperation());
    final first = store.queue.enqueue(prepared);
    final second = store.queue.enqueue(prepared);
    await Future.wait([first, expectLater(second, denied)]);
    expect(await store.queue.pendingCount(ranch), 1);
    expect(
      (await store.queue.reconcile(prepared))?.operationId,
      prepared.operationId,
    );
  });

  test(
    'reopen preserves identity and reconciles only with original scope',
    () async {
      bindDraftAccess(store, ranch);
      final prepared = await store.queue.prepare(fakeOperation());
      final captureId = prepared.operationId;
      await store.queue.enqueue(prepared);
      final other = await phone.factory().open('other-account');
      addTearDown(other.close);
      bindDraftAccess(other, ranch);
      await expectLater(other.queue.enqueue(prepared), denied);
      await expectLater(other.queue.reconcile(prepared), denied);
      expect(await other.queue.find(ranch, captureId), isNull);

      await store.close();
      final reopened = await phone.factory().open(store.accountId);
      addTearDown(reopened.close);
      var allowWeights = false;
      bindDraftAccess(
        reopened,
        ranch,
        allows: (permission) => allowWeights || permission.section != 'weights',
      );
      await expectLater(reopened.queue.reconcile(prepared), denied);
      expect(await reopened.queue.find(ranch, captureId), isNull);
      allowWeights = true;
      await expectLater(reopened.queue.enqueue(prepared), denied);
      final recovered = await reopened.queue.reconcile(prepared);
      expect(recovered!.operationId, captureId);
      expect(recovered.payload, {'peso_kg': 41.5, 'nota': 'dato ficticio'});
      expect(await reopened.queue.pendingCount(ranch), 1);
    },
  );

  test(
    'historical unclassified operations remain stored but invisible',
    () async {
      bindDraftAccess(store, ranch);
      final id = await enqueueTestOperation(store.queue, fakeOperation());
      final raw = await phone.rawOpen(phone.pathOf(store.accountId));
      try {
        await raw.update('operations', {'kind': 'UNKNOWN'});
        expect(await store.queue.find(ranch, id), isNull);
        expect(await store.queue.pending(ranch), isEmpty);
        expect(await store.queue.pendingCount(ranch), 0);
        expect((await raw.query('operations')).single['kind'], 'UNKNOWN');
      } finally {
        await raw.close();
      }
    },
  );

  for (final revokeAt in [3, 4]) {
    test(
      'enqueue distinguishes rollback and committed but inaccessible ($revokeAt)',
      () async {
        var checks = 0;
        var writing = false;
        bindDraftAccess(
          store,
          ranch,
          allows: (_) => !writing || ++checks < revokeAt,
        );
        final prepared = await store.queue.prepare(fakeOperation());
        writing = true;
        await expectLater(
          store.queue.enqueue(prepared),
          revokeAt == 3
              ? denied
              : throwsA(isA<LocalWriteCommittedButAccessRevoked>()),
        );
        final raw = await phone.rawOpen(phone.pathOf(store.accountId));
        try {
          expect(
            await raw.query('operations'),
            hasLength(revokeAt == 3 ? 0 : 1),
          );
        } finally {
          await raw.close();
        }
        writing = false;
        if (revokeAt == 3) {
          await expectLater(store.queue.reconcile(prepared), denied);
        } else {
          expect(
            (await store.queue.reconcile(prepared))?.operationId,
            prepared.operationId,
          );
        }
      },
    );
  }

  test('queue read keeps its connection until admission releases it', () async {
    var checks = 0;
    Future<void>? closing;
    bindDraftAccess(
      store,
      ranch,
      allows: (permission) {
        if (permission.capability == OfflineCapability.consult &&
            permission.section == 'weights' &&
            ++checks == 2) {
          closing = store.close();
          expect(store.isClosed, isFalse);
          return false;
        }
        return true;
      },
    );
    final id = await enqueueTestOperation(store.queue, fakeOperation());
    await expectLater(store.queue.find(ranch, id), denied);
    await closing!;
    expect(store.isClosed, isTrue);
  });
}
