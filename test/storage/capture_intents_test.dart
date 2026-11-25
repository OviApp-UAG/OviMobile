import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/storage/capture_intent_coordinator.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';

import '../support/storage_fakes.dart';

const account = 'account-intents';
const ranch = 'rancho-ficticio-1';
const kind = 'WEIGHT_CREATE';
const originalPayload = {
  'weight': 42,
  'nested': {
    'b': [1, 2],
    'a': true,
  },
};

void main() {
  late FakePhone phone;
  late LocalStore store;

  Future<LocalStore> open({
    String accountId = account,
    String ranchId = ranch,
    String device = 'dispositivo-ficticio-1',
    bool Function(OfflinePermission)? permits,
  }) async {
    final result = await phone.factory().open(accountId);
    result.bindAccess(
      (
        identity: (accountId: accountId, deviceId: device),
        authorizationId: 'autorizacion-ficticia-1',
        permission: (
          ranchId: ranchId,
          section: 'weights',
          capability: OfflineCapability.consult,
        ),
        generation: 1,
        lockGeneration: 1,
      ),
      () => true,
      permits ?? (_) => true,
      queueMaintenance: (_, _, _) => true,
    );
    addTearDown(result.close);
    return result;
  }

  setUp(() async {
    phone = await FakePhone.create();
    addTearDown(phone.dispose);
    store = await open();
  });

  test(
    'coordinator resumes a durable draft and recovers the original UUID',
    () async {
      final coordinator = CaptureIntentCoordinator(store);
      await store.drafts.save(
        const Draft(
          draftId: 'durable',
          ranchId: ranch,
          kind: kind,
          payload: originalPayload,
        ),
      );
      final reference = await coordinator.registerDraft(
        ranchId: ranch,
        kind: kind,
        draftId: 'durable',
      );
      expect(
        (await coordinator.recover(reference)).status,
        CaptureConfirmationStatus.pending,
      );
      final capture = fakeOperation(payload: originalPayload);
      final confirmation = await coordinator.confirm(reference, capture);
      expect(confirmation.status, CaptureConfirmationStatus.confirmed);
      expect(confirmation.operationId, isNotNull);
      await store.close();
      expect(
        (await coordinator.recover(reference)).status,
        CaptureConfirmationStatus.denied,
      );

      final reopened = await open();
      final restored = CaptureIntentCoordinator(reopened);
      expect(
        await restored.registerDraft(
          ranchId: ranch,
          kind: kind,
          draftId: 'durable',
        ),
        reference,
      );
      final recovered = await restored.recover(reference);
      expect(recovered.status, CaptureConfirmationStatus.confirmed);
      expect(recovered.operationId, confirmation.operationId);
      final changed = await restored.confirm(
        reference,
        fakeOperation(payload: {'weight': 43}),
      );
      expect(changed.status, CaptureConfirmationStatus.conflict);
      expect(changed.operationId, isNull);
      final absent = await restored.recover((
        ranchId: ranch,
        kind: kind,
        intentId: 'missing',
      ));
      expect(absent.status, CaptureConfirmationStatus.absent);
      expect(absent.operationId, isNull);
      expect(await reopened.queue.pendingCount(ranch), 1);
    },
  );

  test('coordinators on one opening do not confirm concurrently', () async {
    final intent = await store.queue.registerIntent(ranch, kind);
    final reference = (ranchId: ranch, kind: kind, intentId: intent);
    final first = CaptureIntentCoordinator(store);
    final second = CaptureIntentCoordinator(store);
    final capture = fakeOperation();
    final pending = first.confirm(reference, capture);
    final duplicate = await second.confirm(reference, capture);
    expect(duplicate.status, CaptureConfirmationStatus.inProgress);
    expect(duplicate.operationId, isNull);
    final confirmed = await pending;
    expect(confirmed.status, CaptureConfirmationStatus.confirmed);
    expect(
      (await second.confirm(reference, capture)).operationId,
      confirmed.operationId,
    );
    expect(await store.queue.pendingCount(ranch), 1);
  });

  test('pending and promoted intents reopen with the original UUID', () async {
    await store.drafts.save(
      const Draft(
        draftId: 'draft-a',
        ranchId: ranch,
        kind: kind,
        payload: originalPayload,
      ),
    );
    final intent = await store.queue.registerIntent(
      ranch,
      kind,
      draftId: 'draft-a',
    );
    await store.close();
    final reopened = await open();
    expect(
      (await reopened.queue.findIntent(ranch, kind, intent))?.isPromoted,
      isFalse,
    );
    expect(
      await reopened.queue.registerIntent(ranch, kind, draftId: 'draft-a'),
      intent,
    );
    final capture = fakeOperation(payload: originalPayload);
    final uuid = await reopened.queue.promoteIntent(intent, capture);
    await reopened.close();

    final restored = await open();
    final recovered = await restored.queue.findIntent(ranch, kind, intent);
    expect(recovered?.operationId, uuid);
    expect((await restored.queue.find(ranch, uuid))?.payload, originalPayload);
    final reordered = fakeOperation(
      payload: {
        'nested': {
          'a': true,
          'b': [1, 2],
        },
        'weight': 42,
      },
    );
    expect(await restored.queue.promoteIntent(intent, reordered), uuid);
    expect(await restored.queue.pendingCount(ranch), 1);
    await expectLater(
      restored.queue.promoteIntent(
        intent,
        fakeOperation(payload: {'weight': 43}),
      ),
      throwsA(isA<CaptureIntentConflict>()),
    );
    await expectLater(
      restored.queue.promoteIntent(
        intent,
        fakeOperation(
          payload: {
            ...originalPayload,
            'nested': {
              'a': true,
              'b': [2, 1],
            },
          },
        ),
      ),
      throwsA(isA<CaptureIntentConflict>()),
    );
    expect(await restored.queue.pendingCount(ranch), 1);
    expect((await restored.queue.find(ranch, uuid))?.payload, originalPayload);
  });

  test('same capture converges to one UUID even across connections', () async {
    final secondary = await open();
    final intent = await store.queue.registerIntent(ranch, kind);
    final capture = fakeOperation();
    final ids = await Future.wait([
      store.queue.promoteIntent(intent, capture),
      secondary.queue.promoteIntent(intent, capture),
    ]);
    expect(ids.toSet(), hasLength(1));
    expect(await store.queue.pendingCount(ranch), 1);
  });

  test('concurrent different content preserves the winning capture', () async {
    final secondary = await open();
    final intent = await store.queue.registerIntent(ranch, kind);
    final results = await Future.wait([
      for (final (queue, weight) in [(store.queue, 41), (secondary.queue, 42)])
        queue
            .promoteIntent(intent, fakeOperation(payload: {'weight': weight}))
            .then<Object>((uuid) => uuid, onError: (Object error) => error),
    ]);
    expect(results.whereType<String>(), hasLength(1));
    expect(results.whereType<CaptureIntentConflict>(), hasLength(1));
    expect(await store.queue.pendingCount(ranch), 1);
  });

  test('does not bind a changed draft payload', () async {
    await store.drafts.save(
      const Draft(
        draftId: 'edited',
        ranchId: ranch,
        kind: kind,
        payload: {'weight': 41},
      ),
    );
    final id = await store.queue.registerIntent(ranch, kind, draftId: 'edited');
    await store.drafts.save(
      const Draft(
        draftId: 'edited',
        ranchId: ranch,
        kind: kind,
        payload: {'weight': 42},
      ),
    );
    await expectLater(
      store.queue.promoteIntent(id, fakeOperation(payload: {'weight': 41})),
      throwsA(isA<CaptureIntentConflict>()),
    );
    expect(
      (await store.queue.findIntent(ranch, kind, id))?.isPromoted,
      isFalse,
    );
    expect(await store.queue.pendingCount(ranch), 0);
  });

  test(
    'foreign IDs are hidden and revoked references cannot recover them',
    () async {
      final intent = await store.queue.registerIntent(ranch, kind);
      final uuid = await store.queue.promoteIntent(intent, fakeOperation());
      final otherAccount = await open(accountId: 'other-account');
      final otherDevice = await open(device: 'other-device');
      final otherRanch = await open(ranchId: 'other-ranch');
      final otherSection = await open(
        permits: (permission) => permission.section == 'reproduction',
      );
      final consultOnly = await open(
        permits: (permission) =>
            permission.capability == OfflineCapability.consult,
      );
      final denied = throwsA(isA<LocalAccessDenied>());
      expect(await otherAccount.queue.findIntent(ranch, kind, intent), isNull);
      expect(await otherDevice.queue.findIntent(ranch, kind, intent), isNull);
      expect(
        await otherRanch.queue.findIntent('other-ranch', kind, intent),
        isNull,
      );
      expect(
        await otherSection.queue.findIntent(ranch, 'BIRTH_CREATE', intent),
        isNull,
      );
      await expectLater(
        otherSection.queue.findIntent(ranch, kind, intent),
        denied,
      );
      await expectLater(
        otherAccount.queue.promoteIntent(intent, fakeOperation()),
        throwsA(isA<LocalRecordNotFound>()),
      );
      await expectLater(
        otherDevice.queue.promoteIntent(intent, fakeOperation()),
        denied,
      );
      await expectLater(
        consultOnly.queue.promoteIntent(intent, fakeOperation()),
        denied,
      );
      expect(
        (await consultOnly.queue.findIntent(ranch, kind, intent))?.operationId,
        uuid,
      );
      await store.close();
      await expectLater(store.queue.findIntent(ranch, kind, intent), denied);
      expect(
        (await consultOnly.queue.findIntent(ranch, kind, intent))?.operationId,
        uuid,
      );
    },
  );

  test('collision rejects the write and leaves the intent pending', () async {
    final intent = await store.queue.registerIntent(ranch, kind);
    final previous = await enqueueTestOperation(store.queue, fakeOperation());
    final raw = await phone.rawOpen(phone.pathOf(account));
    addTearDown(raw.close);
    // Force the generated UUID to collide inside the real SQLite transaction.
    await raw.execute('''
CREATE TRIGGER test_collision BEFORE INSERT ON operations
BEGIN
  INSERT INTO operations (operation_id, ranch_id, device_id, kind,
    payload, state, created_at, updated_at)
  VALUES (NEW.operation_id, NEW.ranch_id, NEW.device_id, NEW.kind,
    '{}', 'ON_DEVICE', NEW.created_at, NEW.updated_at);
END''');
    await expectLater(
      store.queue.promoteIntent(intent, fakeOperation()),
      throwsA(isA<LocalAccessDenied>()),
    );
    expect(
      (await store.queue.findIntent(ranch, kind, intent))?.isPromoted,
      isFalse,
    );
    expect(
      (await store.queue.pending(ranch))
          .map((operation) => operation.operationId),
      [previous],
    );
  });

  test('revocation before commit rolls back both writes', () async {
    var checks = 0;
    var armed = false;
    final restricted = await open(permits: (_) => !armed || ++checks < 4);
    final intent = await restricted.queue.registerIntent(ranch, kind);
    armed = true;
    await expectLater(
      restricted.queue.promoteIntent(intent, fakeOperation()),
      throwsA(isA<LocalAccessDenied>()),
    );
    expect(checks, greaterThanOrEqualTo(4));
    expect(
      (await store.queue.findIntent(ranch, kind, intent))?.isPromoted,
      isFalse,
    );
    expect(await store.queue.pendingCount(ranch), 0);
  });

  test(
    'purging a confirmed row cannot promote the same intent again',
    () async {
      final intent = await store.queue.registerIntent(ranch, kind);
      final capture = fakeOperation();
      final uuid = await store.queue.promoteIntent(intent, capture);
      await store.queue.recordReceipt(
        ranch,
        OperationReceipt(
          operationId: uuid,
          status: ReceiptStatus.confirmed,
          receivedAt: DateTime.utc(2026),
        ),
      );
      expect(await store.queue.purgeConfirmed(ranch), 1);
      await store.close();
      final reopened = await open();
      expect(
        (await reopened.queue.findIntent(ranch, kind, intent))?.operationId,
        uuid,
      );
      expect(await reopened.queue.find(ranch, uuid), isNull);
      expect(await reopened.queue.promoteIntent(intent, capture), uuid);
      expect(await reopened.queue.pendingCount(ranch), 0);
    },
  );
}
