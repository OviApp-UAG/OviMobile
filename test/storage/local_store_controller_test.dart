// Enlace del almacenamiento local con la sesión.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/capture_intent_coordinator.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/storage/storage_admission.dart';
import 'package:sqflite_sqlcipher/sqlite_api.dart';

import '../support/fixtures.dart';
import '../support/storage_fakes.dart';
import '../support/download_storage_fixture.dart' as fixture;

const accountA = Account(id: 'cuenta-ficticia-a', name: 'Persona Ficticia A');
const accountB = Account(id: 'cuenta-ficticia-b', name: 'Persona Ficticia B');

void establish(SessionController session, Account account) => session.establish(
  account: account,
  memberships: [membership(ranchOne), membership(ranchTwo)],
  activeRanchId: ranchOne.id,
);

/// Envuelve la fábrica para registrar aperturas y, si se pide, retenerlas.
final class OpenSpy {
  OpenSpy(this.factory);

  final LocalStoreFactory factory;
  final List<String> opened = [];
  final List<LocalStore> stores = [];
  final Map<String, Completer<void>> gates = {};

  Future<LocalStore> open(String accountId) async {
    opened.add(accountId);
    final gate = gates[accountId];
    if (gate != null) {
      await gate.future;
    }
    final store = await factory.open(accountId);
    stores.add(store);
    return store;
  }
}

void main() {
  late FakePhone phone;
  late SessionController session;
  late OpenSpy spy;
  late LocalStoreController controller;
  late _TestAccess access;

  setUp(() async {
    phone = await FakePhone.create();
    session = SessionController();
    spy = OpenSpy(phone.factory());
    access = _TestAccess(session);
    controller = LocalStoreController(access: access, openStore: spy.open);
  });

  tearDown(() async {
    controller.dispose();
    await controller.idle;
    access.dispose();
    session.dispose();
    await phone.dispose();
  });

  _closeTests(() => phone);

  test('una fábrica nueva conserva datos sin restaurar el acceso', () async {
    final ranch = ranchOne.id;
    final denied = throwsA(isA<LocalAccessDenied>());
    const draftId = 'borrador-original';
    const payload = {'peso_kg': 41.5};
    final path = phone.pathOf(accountA.id);
    final keyEntry = AccountStorageNames.forAccount(accountA.id).keyEntry;
    establish(session, accountA);
    await controller.idle;
    final original = controller.requireStore();
    final key = await phone.keys.read(keyEntry);
    expect(key, isNotNull);
    await original.drafts.save(
      Draft(
        draftId: draftId,
        ranchId: ranch,
        kind: 'WEIGHT_CREATE',
        payload: payload,
      ),
    );
    await original.drafts.save(
      Draft(
        draftId: 'oculto',
        ranchId: ranch,
        kind: 'BIRTH_CREATE',
        payload: const {},
      ),
    );
    final pendingId = await enqueueTestOperation(
      original.queue,
      fakeOperation(),
    );
    final receiptId = await enqueueTestOperation(
      original.queue,
      fakeOperation(),
    );
    session.clear();
    await controller.idle;
    expect(original.isClosed, isTrue);

    final raw = await phone.rawOpen(path);
    final seed = await fixture.openDownloadFixture(
      raw,
      accountA.id,
      (_, _, _, {previous, records}) => {'animals', 'reproduction'},
    );
    try {
      seed.bindAccess(
        (
          identity: (
            accountId: accountA.id,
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
        (_) => true,
        queueMaintenance: (_, _, _) => true,
      );
      await seed.queue.recordReceipt(
        ranch,
        OperationReceipt(
          operationId: receiptId,
          status: ReceiptStatus.confirmed,
          receivedAt: DateTime.utc(2026, 11, 20),
        ),
      );
      for (final id in ['active', 'staged']) {
        await seed.downloads.saveStaging(
          fixture.DownloadPackage(
            downloadId: id,
            ranchId: ranch,
            schemaVersion: 1,
            asOf: DateTime.utc(2026, 11, 20),
            manifest: {'id': id},
          ),
          const [
            fixture.DownloadRecord(
              section: 'animals',
              resourceId: 'visible',
              payload: {},
            ),
            fixture.DownloadRecord(
              section: 'reproduction',
              resourceId: 'hidden',
              payload: {},
            ),
          ],
        );
      }
      await seed.downloads.activate(ranch, 'active');
      await raw.update(
        'drafts',
        {'kind': 'HISTORICAL_UNKNOWN'},
        where: 'draft_id = ?',
        whereArgs: ['oculto'],
      );
      await raw.insert('download_records', {
        'download_id': 'active',
        'ranch_id': ranch,
        'section': 'unknown',
        'resource_id': 'historical',
        'payload': '{}',
      });
      await raw.execute("""
CREATE TRIGGER rollback_reopen_draft AFTER UPDATE ON drafts
WHEN NEW.draft_id = 'borrador-original'
BEGIN SELECT RAISE(ABORT, 'rollback-reopen'); END
""");
    } finally {
      await seed.close();
    }

    Future<Map<String, List<Map<String, Object?>>>> snapshot() async {
      final database = await phone.rawOpen(path);
      try {
        return {
          for (final table in [
            'drafts',
            'operations',
            'receipts',
            'download_packages',
            'download_records',
          ])
            table: await database.query(table, orderBy: 'rowid'),
        };
      } finally {
        await database.close();
      }
    }

    final before = await snapshot();
    expect(
      before['download_packages']!.map((r) => (r['download_id'], r['status'])),
      [('active', 'ACTIVE'), ('staged', 'STAGING')],
    );
    controller.dispose();
    await controller.idle;
    // Keep the suite's shared teardown valid after destroying this controller.
    final restartedSession = SessionController();
    final restartedAccess = _TestAccess(
      restartedSession,
      sections: {'animals', 'weights'},
    );
    final restartedSpy = OpenSpy(phone.factory());
    final restarted = LocalStoreController(
      access: restartedAccess,
      openStore: restartedSpy.open,
    );
    controller = restarted;
    access.dispose();
    session.dispose();
    access = restartedAccess;
    session = restartedSession;

    expect(restarted.state, isA<LocalStoreClosed>());
    restartedAccess.setAllowed(false);
    establish(restartedSession, accountA);
    await restarted.idle;
    expect(restarted.store, isNull);
    expect(restartedSpy.opened, isEmpty);
    expect(before, await snapshot());

    await expectLater(original.drafts.find(ranch, draftId), denied);
    await expectLater(original.queue.find(ranch, pendingId), denied);
    await expectLater(original.downloads.activeRecords(ranch), denied);

    restartedAccess.setAllowed(true);
    await restarted.idle;
    final reopenedA = restarted.requireStore();
    expect(await reopenedA.drafts.find(ranch, 'oculto'), isNull);
    expect(
      (await reopenedA.downloads.activeRecords(ranch)).map((r) => r.resourceId),
      ['visible'],
    );
    await expectLater(reopenedA.downloads.activePackage(ranch), denied);
    await expectLater(reopenedA.downloads.activate(ranch, 'staged'), denied);
    await expectLater(reopenedA.downloads.removeDownloads(ranch), denied);
    await expectLater(reopenedA.queue.purgeConfirmed(ranch), denied);
    await expectLater(
      reopenedA.drafts.save(
        Draft(
          draftId: draftId,
          ranchId: ranch,
          kind: 'WEIGHT_CREATE',
          payload: const {'peso_kg': 99},
        ),
      ),
      throwsA(
        isA<DatabaseException>().having(
          (error) => error.toString(),
          'SQLite trigger',
          contains('rollback-reopen'),
        ),
      ),
    );

    establish(restartedSession, accountB);
    await restarted.idle;
    final storeB = restarted.requireStore();
    expect(phone.pathOf(accountB.id), isNot(path));
    expect(await storeB.drafts.find(ranch, draftId), isNull);
    expect(await storeB.queue.find(ranch, pendingId), isNull);
    expect(await storeB.queue.receipt(ranch, receiptId), isNull);
    expect(await storeB.downloads.activeRecords(ranch), isEmpty);

    establish(restartedSession, accountA);
    await restarted.idle;
    final backA = restarted.requireStore();
    expect(restartedSpy.opened, [accountA.id, accountB.id, accountA.id]);
    expect((await backA.drafts.find(ranch, draftId))?.payload, payload);
    expect((await backA.queue.pending(ranch)).map((op) => op.operationId), [
      pendingId,
    ]);
    expect(
      (await backA.queue.receipt(ranch, receiptId))?.status,
      ReceiptStatus.confirmed,
    );
    expect(
      (await backA.queue.find(ranch, receiptId))?.state,
      OperationState.confirmed,
    );
    await expectLater(reopenedA.downloads.activeRecords(ranch), denied);
    await expectLater(storeB.queue.find(ranch, pendingId), denied);
    restartedAccess.setAllowed(false);
    await restarted.idle;
    expect(restarted.store, isNull);
    expect(await snapshot(), before);
    expect(await phone.keys.read(keyEntry), key);
  });

  test('sin sesión está cerrado y no abre nada', () async {
    await controller.idle;
    expect(controller.state, isA<LocalStoreClosed>());
    expect(controller.store, isNull);
    expect(spy.opened, isEmpty);
  });

  test('con sesión abre el almacenamiento de esa cuenta', () async {
    establish(session, accountA);
    expect(controller.state, isA<LocalStoreOpening>());
    await controller.idle;
    expect(controller.state, isA<LocalStoreReady>());
    expect(controller.store!.accountId, accountA.id);
  });

  test('cambiar de rancho invalida la apertura anterior', () async {
    establish(session, accountA);
    await controller.idle;
    final store = controller.store!;

    session.selectRanch(ranchTwo.id);
    expect(controller.store, isNull);
    await controller.idle;
    expect(store.isClosed, isTrue);
    await expectLater(
      store.drafts.list(ranchOne.id),
      throwsA(isA<LocalAccessDenied>()),
    );
    expect(
      controller.requireStore().accessContext!.permission.ranchId,
      ranchTwo.id,
    );
    expect(spy.opened, [accountA.id, accountA.id]);
    await expectLater(
      store.runWithAccess(() async => 1),
      throwsA(isA<LocalAccessDenied>()),
    );
    access.setAllowed(false);
    expect(controller.store, isNull);
  });

  test('cerrar sesión deja de exponer y cierra el almacenamiento', () async {
    establish(session, accountA);
    await controller.idle;
    final storeA = controller.store!;
    await enqueueTestOperation(storeA.queue, fakeOperation());

    session.clear();
    // De inmediato, sin esperar al cierre.
    expect(controller.state, isA<LocalStoreClosed>());
    expect(controller.store, isNull);
    await controller.idle;
    expect(storeA.isClosed, isTrue);
  });

  test('A → B → A: no se mezclan y A recupera sus pendientes', () async {
    establish(session, accountA);
    await controller.idle;
    await enqueueTestOperation(controller.store!.queue, fakeOperation());
    final storeA = controller.store!;

    establish(session, accountB);
    expect(controller.state, isA<LocalStoreOpening>());
    await controller.idle;
    expect(storeA.isClosed, isTrue);
    final storeB = controller.store!;
    expect(storeB.accountId, accountB.id);
    expect(await storeB.queue.pendingCountsByRanch(), isEmpty);

    session.clear();
    establish(session, accountA);
    await controller.idle;
    expect(storeB.isClosed, isTrue);
    expect(controller.store!.accountId, accountA.id);
    expect(await controller.store!.queue.pendingCount(ranchOne.id), 1);
    await expectLater(
      storeA.queue.pendingCount(ranchOne.id),
      throwsA(isA<LocalAccessDenied>()),
    );
    await expectLater(
      storeB.queue.pendingCount(ranchOne.id),
      throwsA(isA<LocalAccessDenied>()),
    );
  });

  test(
    'un cambio de cuenta durante la apertura no deja abierto el almacenamiento '
    'equivocado',
    () async {
      final gateA = spy.gates[accountA.id] = Completer<void>();
      establish(session, accountA);
      await pumpEventQueue();
      expect(spy.opened, [accountA.id]);

      // Mientras A sigue abriéndose, la sesión pasa a B.
      establish(session, accountB);
      expect(controller.state, isA<LocalStoreOpening>());
      expect((controller.state as LocalStoreOpening).accountId, accountB.id);

      gateA.complete();
      await controller.idle;

      expect(controller.state, isA<LocalStoreReady>());
      expect(controller.store!.accountId, accountB.id);
      // El de A se abrió y se cerró sin exponerse nunca.
      final storeA = spy.stores.firstWhere((s) => s.accountId == accountA.id);
      expect(storeA.isClosed, isTrue);
    },
  );

  test('cerrar sesión durante la apertura no deja nada abierto', () async {
    final gateA = spy.gates[accountA.id] = Completer<void>();
    final states = <LocalStoreState>[];
    controller.addListener(() => states.add(controller.state));

    establish(session, accountA);
    await pumpEventQueue();
    session.clear();
    gateA.complete();
    await controller.idle;

    expect(controller.state, isA<LocalStoreClosed>());
    expect(spy.stores.single.isClosed, isTrue);
    expect(states.whereType<LocalStoreReady>(), isEmpty);
  });

  test('un fallo tipado queda en el estado sin borrar nada', () async {
    final failing = LocalStoreController(
      access: access,
      openStore: (_) async =>
          throw const SchemaNewerThanApp(found: 9, supported: 1),
    );
    addTearDown(failing.dispose);

    establish(session, accountA);
    await failing.idle;
    final state = failing.state;
    expect(state, isA<LocalStoreFailed>());
    state as LocalStoreFailed;
    expect(state.accountId, accountA.id);
    expect(state.failure, isA<SchemaNewerThanApp>());
    expect(failing.store, isNull);
  });

  test('un error no tipado se informa como fallo de apertura', () async {
    final failing = LocalStoreController(
      access: access,
      openStore: (_) async => throw StateError('error ficticio'),
    );
    addTearDown(failing.dispose);

    establish(session, accountA);
    await failing.idle;
    expect((failing.state as LocalStoreFailed).failure, isA<OpenFailed>());
  });

  test('tras un fallo, cambiar a otra cuenta abre la nueva', () async {
    var fail = true;
    final flaky = LocalStoreController(
      access: access,
      openStore: (id) async {
        if (fail) {
          throw const KeyUnavailable();
        }
        return phone.factory().open(id);
      },
    );
    addTearDown(() async {
      flaky.dispose();
      await flaky.idle;
    });

    establish(session, accountA);
    await flaky.idle;
    expect(flaky.state, isA<LocalStoreFailed>());

    fail = false;
    establish(session, accountB);
    await flaky.idle;
    expect(flaky.store!.accountId, accountB.id);
  });

  test('dispose cierra el almacenamiento abierto', () async {
    // Sesión propia: un solo controlador abre la cuenta.
    final ownSession = SessionController();
    addTearDown(ownSession.dispose);
    final ownAccess = _TestAccess(ownSession);
    addTearDown(ownAccess.dispose);
    final own = LocalStoreController(access: ownAccess, openStore: spy.open);
    establish(ownSession, accountA);
    await own.idle;
    final store = own.store!;
    own.dispose();
    expect(own.store, isNull);
    await expectLater(
      store.runWithAccess(() async => 1),
      throwsA(isA<LocalAccessDenied>()),
    );
    await own.idle;
    expect(store.isClosed, isTrue);
  });

  test('una sesión sin autorización no abre ni expone el almacén', () async {
    access.setAllowed(false);
    establish(session, accountA);
    await controller.idle;
    expect(spy.opened, isEmpty);
    expect(controller.store, isNull);
    expect(controller.requireStore, throwsA(isA<LocalAccessDenied>()));
  });

  test('bloquear y reabrir conserva la base, la clave y la cola', () async {
    establish(session, accountA);
    await controller.idle;
    final old = controller.requireStore();
    final keyName = AccountStorageNames.forAccount(accountA.id).keyEntry;
    final key = await phone.keys.read(keyName);
    final path = await spy.factory.pathFor(accountA.id);
    expect(key, isNotNull);
    await enqueueTestOperation(old.queue, fakeOperation());
    access.setAllowed(false);
    expect(controller.store, isNull);
    await controller.idle;
    expect(old.isClosed, isTrue);
    expect(await phone.keys.read(keyName), key);
    expect(await phone.opener.exists(path), isTrue);
    access.setAllowed(true);
    await controller.idle;
    final current = controller.requireStore();
    expect(current, isNot(same(old)));
    expect(await current.queue.pendingCount(ranchOne.id), 1);
    await expectLater(
      old.runWithAccess(() async => 1),
      throwsA(isA<LocalAccessDenied>()),
    );
  });

  test(
    'una apertura que termina tras el bloqueo se cierra sin publicarse',
    () async {
      final gate = spy.gates[accountA.id] = Completer<void>();
      final states = <LocalStoreState>[];
      controller.addListener(() => states.add(controller.state));
      establish(session, accountA);
      await pumpEventQueue();
      access.setAllowed(false);
      gate.complete();
      await controller.idle;
      expect(spy.stores.single.isClosed, isTrue);
      expect(states.whereType<LocalStoreReady>(), isEmpty);
    },
  );

  test(
    'el cierre espera trabajo admitido y retiene su resultado tras el bloqueo',
    () async {
      establish(session, accountA);
      await controller.idle;
      final store = controller.requireStore();
      final work = Completer<void>();
      final result = store.runWithAccess(() async {
        await work.future;
        return store.queue.pendingCount(ranchOne.id);
      });
      final denied = expectLater(result, throwsA(isA<LocalAccessDenied>()));
      access.setAllowed(false);
      await pumpEventQueue();
      expect(controller.store, isNull);
      expect(store.isClosed, isFalse);
      await expectLater(
        store.drafts.list(ranchOne.id),
        throwsA(isA<LocalAccessDenied>()),
      );
      await expectLater(
        store.runWithAccess(() async => 1),
        throwsA(isA<LocalAccessDenied>()),
      );
      work.complete();
      await denied;
      await controller.idle;
      expect(store.isClosed, isTrue);
    },
  );
}

void _closeTests(FakePhone Function() getPhone) {
  for (final mode in [
    'lost-reply',
    'failed-read',
    'rollback',
    'before-commit',
    'after-commit',
    'committed-read-failure',
    'committed-inconsistent',
    'post-read-revocation',
    'account-change',
  ]) {
    test(
      'capture coordinator handles $mode without duplicate writes',
      () async {
        final phone = getPhone();
        final session = SessionController();
        final access = _TestAccess(session);
        final probe = _CloseProbe(phone.opener);
        final factory = LocalStoreFactory(opener: probe, keys: phone.keys);
        final controller = LocalStoreController(
          access: access,
          openStore: factory.open,
        );
        addTearDown(() async {
          controller.dispose();
          await controller.idle;
          access.dispose();
          session.dispose();
        });
        establish(session, accountA);
        await controller.idle;
        final original = controller.requireStore();
        final coordinator = CaptureIntentCoordinator(original);
        final ranch = ranchOne.id;
        const kind = 'WEIGHT_CREATE';
        final capture = fakeOperation();
        await original.drafts.save(
          Draft(
            draftId: 'durable-draft',
            ranchId: ranch,
            kind: kind,
            payload: capture.payload,
          ),
        );
        final reference = await coordinator.registerDraft(
          ranchId: ranch,
          kind: kind,
          draftId: 'durable-draft',
        );

        if (mode == 'account-change') {
          final confirmed = await coordinator.confirm(reference, capture);
          expect(confirmed.status, CaptureConfirmationStatus.confirmed);
          final reading = Completer<void>();
          final release = Completer<void>();
          probe.afterIntentRead = () {
            reading.complete();
            return release.future;
          };
          final pending = coordinator.recover(reference);
          try {
            await reading.future;
            establish(session, accountB);
            expect(controller.store, isNull);
          } finally {
            release.complete();
          }
          final result = await pending;
          expect(result.status, CaptureConfirmationStatus.denied);
          expect(result.operationId, isNull);
          await controller.idle;
          expect(original.isClosed, isTrue);
          return;
        }

        switch (mode) {
          case 'before-commit':
            probe.onTransactionStart = () => access.setAllowed(false);
          case 'after-commit':
            probe.onCommitted = () => access.setAllowed(false);
          case 'post-read-revocation':
            probe.onCommitted = () {
              probe.afterIntentRead = () async => access.setAllowed(false);
            };
          case 'committed-read-failure':
            probe.onCommitted = () {
              probe.afterIntentRead = () async =>
                  throw Exception('read failed');
            };
          case 'committed-inconsistent':
            probe.onCommitted = () => probe.reportPendingIntent = true;
          case 'rollback':
            probe.commitBeforeError = false;
          default:
            probe.commitBeforeError = true;
        }
        if (mode == 'failed-read') {
          probe.onCommitError = () {
            probe.afterIntentRead = () async => throw Exception('read failed');
          };
        }
        final before = probe.transactions;
        final result = await coordinator.confirm(reference, capture);
        final expected = switch (mode) {
          'before-commit' => CaptureConfirmationStatus.denied,
          'after-commit' || 'post-read-revocation' =>
            CaptureConfirmationStatus.committedAccessRevoked,
          'committed-read-failure' || 'committed-inconsistent' =>
            CaptureConfirmationStatus.committedVerificationUnavailable,
          'lost-reply' => CaptureConfirmationStatus.confirmed,
          _ => CaptureConfirmationStatus.uncertain,
        };
        expect(result.status, expected);
        if (expected != CaptureConfirmationStatus.confirmed) {
          expect(result.operationId, isNull);
        }
        expect(probe.transactions - before, 1);
        if (expected ==
            CaptureConfirmationStatus.committedVerificationUnavailable) {
          expect((await coordinator.recover(reference)).status, expected);
          expect(
            (await coordinator.confirm(reference, capture)).status,
            expected,
          );
          expect(probe.transactions - before, 1);
        }
        if (mode == 'rollback' || mode == 'failed-read') {
          expect(
            (await coordinator.recover(reference)).status,
            CaptureConfirmationStatus.uncertain,
          );
          expect(
            (await coordinator.confirm(reference, capture)).status,
            CaptureConfirmationStatus.uncertain,
          );
          expect(probe.transactions - before, 1);
        }
        session.clear();
        await controller.idle;
        final reopenProbe = _CloseProbe(phone.opener);
        final reopened = await LocalStoreFactory(
          opener: reopenProbe,
          keys: phone.keys,
        ).open(accountA.id);
        addTearDown(reopened.close);
        bindDraftAccess(reopened, ranch);
        final restored = CaptureIntentCoordinator(reopened);
        if (mode == 'rollback') {
          final writes = reopenProbe.transactions;
          reopenProbe.afterIntentRead = () async =>
              throw Exception('read failed');
          final unavailable = await restored.confirm(reference, capture);
          expect(unavailable.status, CaptureConfirmationStatus.unavailable);
          expect(unavailable.operationId, isNull);
          expect(reopenProbe.transactions, writes);
          reopenProbe.afterIntentRead = null;
        }
        final recovered = await restored.recover(reference);
        if (mode == 'rollback' || mode == 'before-commit') {
          expect(recovered.status, CaptureConfirmationStatus.pending);
          expect(await reopened.queue.pendingCount(ranch), 0);
          expect(
            (await restored.confirm(reference, capture)).status,
            CaptureConfirmationStatus.confirmed,
          );
        } else {
          expect(recovered.status, CaptureConfirmationStatus.confirmed);
          expect(
            (await restored.confirm(reference, capture)).operationId,
            recovered.operationId,
          );
          if (mode == 'lost-reply') {
            expect(recovered.operationId, result.operationId);
          }
        }
        expect(await reopened.queue.pendingCount(ranch), 1);
      },
    );
  }

  for (final mode in [
    'uncertain-committed',
    'uncertain-rollback',
    'revoked',
    'session-switch',
  ]) {
    test('intent promotion preserves the SQLite outcome: $mode', () async {
      final phone = getPhone();
      final session = SessionController();
      final access = _TestAccess(session);
      final probe = _CloseProbe(phone.opener);
      final factory = LocalStoreFactory(opener: probe, keys: phone.keys);
      final controller = LocalStoreController(
        access: access,
        openStore: factory.open,
      );
      addTearDown(() async {
        controller.dispose();
        await controller.idle;
        access.dispose();
        session.dispose();
      });
      establish(session, accountA);
      await controller.idle;
      final original = controller.requireStore();
      final ranch = ranchOne.id;
      const kind = 'WEIGHT_CREATE';
      final intent = await original.queue.registerIntent(ranch, kind);
      final capture = fakeOperation();
      if (mode == 'revoked') {
        probe.onCommitted = session.clear;
      } else if (mode == 'session-switch') {
        probe.onTransactionStart = () {
          probe.onTransactionStart = null;
          establish(session, accountB);
        };
      } else {
        probe.commitBeforeError = mode == 'uncertain-committed';
      }
      final before = probe.transactions;
      await expectLater(
        original.queue.promoteIntent(intent, capture),
        throwsA(switch (mode) {
          'revoked' => isA<LocalWriteCommittedButAccessRevoked>(),
          'session-switch' => isA<LocalAccessDenied>(),
          _ => isA<LocalWriteConfirmationUnknown>(),
        }),
      );
      expect(probe.transactions - before, 1);
      session.clear();
      await controller.idle;
      expect(original.isClosed, isTrue);
      await expectLater(
        original.queue.findIntent(ranch, kind, intent),
        throwsA(isA<LocalAccessDenied>()),
      );
      final reopened = await phone.factory().open(accountA.id);
      addTearDown(reopened.close);
      bindDraftAccess(reopened, ranch);
      final result = await reopened.queue.findIntent(ranch, kind, intent);
      if (mode == 'uncertain-rollback' || mode == 'session-switch') {
        expect(result?.isPromoted, isFalse);
        expect(await reopened.queue.pendingCount(ranch), 0);
      } else {
        final uuid = result?.operationId;
        expect(uuid, isNotNull);
        expect(await reopened.queue.promoteIntent(intent, capture), uuid);
        expect(await reopened.queue.pendingCount(ranch), 1);
      }
    });
  }

  for (final mode in [
    'rollback',
    'committed',
    'uncertain',
    'uncertain-rollback',
  ]) {
    test('download activation outcome: $mode', () async {
      final phone = getPhone();
      final bootstrap = await phone.factory().open(accountA.id);
      await bootstrap.close();
      final probe = _CloseProbe(phone.opener);
      final database = _CloseProbeDatabase(
        await phone.rawOpen(phone.pathOf(accountA.id)),
        probe,
      );
      var activationChecks = 0;
      final store = await fixture.openDownloadFixture(database, accountA.id, (
        _,
        action,
        _, {
        previous,
        records,
      }) {
        if (mode == 'rollback' &&
            action == fixture.DownloadAccessAction.activate &&
            previous != null &&
            ++activationChecks == 3) {
          return null;
        }
        return {'animals'};
      });
      addTearDown(store.close);
      store.bindAccess(
        (
          identity: (accountId: accountA.id, deviceId: 'fixture'),
          authorizationId: 'fixture',
          permission: (
            ranchId: ranchOne.id,
            section: 'animals',
            capability: OfflineCapability.consult,
          ),
          generation: 1,
          lockGeneration: 1,
        ),
        () => true,
        (_) => true,
      );
      for (final id in ['previous', 'candidate']) {
        await store.downloads.saveStaging(
          fixture.DownloadPackage(
            downloadId: id,
            ranchId: ranchOne.id,
            schemaVersion: 1,
            asOf: DateTime.utc(2026),
            manifest: const {},
          ),
          const [],
        );
      }
      await store.downloads.activate(ranchOne.id, 'previous');
      Future<void>? closing;
      if (mode == 'committed') {
        probe.onCommitted = () {
          closing = store.close();
          expect(store.isClosed, isFalse);
        };
      }
      if (mode.startsWith('uncertain')) {
        probe.commitBeforeError = mode == 'uncertain';
      }
      final before = probe.transactions;
      await expectLater(
        store.downloads.activate(ranchOne.id, 'candidate'),
        throwsA(switch (mode) {
          'rollback' => isA<LocalAccessDenied>(),
          'committed' => isA<LocalWriteCommittedButAccessRevoked>(),
          _ => isA<LocalWriteConfirmationUnknown>(),
        }),
      );
      expect(probe.transactions - before, 1);
      await (closing ?? store.close());
      expect(store.isClosed, isTrue);
      final raw = await phone.rawOpen(phone.pathOf(accountA.id));
      addTearDown(raw.close);
      final active = await raw.query(
        'download_packages',
        where: "status = 'ACTIVE'",
      );
      expect(
        active.single['download_id'],
        mode == 'rollback' || mode == 'uncertain-rollback'
            ? 'previous'
            : 'candidate',
      );
    });
  }

  for (final (commits, queue) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    test(
      'lost commit acknowledgement remains unknown (SQLite commits=$commits, queue=$queue)',
      () async {
        final phone = getPhone();
        final probe = _CloseProbe(phone.opener);
        final store = await LocalStoreFactory(
          opener: probe,
          keys: phone.keys,
        ).open(accountA.id);
        var current = true;
        bindDraftAccess(store, ranchOne.id, current: () => current);
        final prepared = queue
            ? await store.queue.prepare(fakeOperation())
            : null;
        probe.commitBeforeError = commits;
        probe.onCommitError = () => current = false;
        final before = probe.transactions;
        try {
          await expectLater(
            queue
                ? store.queue.enqueue(prepared!)
                : store.drafts.save(
                    Draft(
                      draftId: 'uncertain',
                      ranchId: ranchOne.id,
                      kind: 'BIRTH_CREATE',
                      payload: const {},
                    ),
                  ),
            throwsA(isA<LocalWriteConfirmationUnknown>()),
          );
          expect(probe.transactions - before, 1);
        } finally {
          await store.close();
        }
        final raw = await phone.rawOpen(phone.pathOf(accountA.id));
        try {
          expect(
            await raw.query(queue ? 'operations' : 'drafts'),
            hasLength(commits ? 1 : 0),
          );
        } finally {
          await raw.close();
        }
        if (prepared != null) {
          final reopened = await phone.factory().open(accountA.id);
          addTearDown(reopened.close);
          bindDraftAccess(reopened, ranchOne.id);
          final operation = await reopened.queue.reconcile(prepared);
          expect(operation?.operationId, commits ? prepared.operationId : null);
        }
      },
    );
  }
  for (final closesBeforeThrow in [false, true]) {
    test(
      'un cierre incierto exige reinicio aunque isOpen=${!closesBeforeThrow}',
      () async {
        final phone = getPhone();
        final session = SessionController();
        final access = _TestAccess(session);
        final probe = _CloseProbe(
          phone.opener,
          closesBeforeThrow: closesBeforeThrow,
        );
        final factory = LocalStoreFactory(opener: probe, keys: phone.keys);
        final guarded = LocalStoreController(
          access: access,
          openStore: factory.open,
        );
        addTearDown(() async {
          guarded.dispose();
          await guarded.idle;
          access.dispose();
          session.dispose();
          final db = probe.handle?.database;
          if (db != null && db.isOpen) await db.close();
        });
        establish(session, accountA);
        await guarded.idle;
        final store = guarded.requireStore();
        await enqueueTestOperation(store.queue, fakeOperation());
        final keyEntry = AccountStorageNames.forAccount(accountA.id).keyEntry;
        final key = await phone.keys.read(keyEntry);
        final states = <LocalStoreState>[];
        guarded.addListener(() => states.add(guarded.state));

        establish(session, accountB);
        await guarded.idle;
        final failure = guarded.closeFailure!;
        expect(failure.causeType, StateError);
        expect(failure.toString(), isNot(contains('detalle privado')));
        expect(guarded.store, isNull);
        expect(guarded.requireStore, throwsA(same(failure)));
        expect(store.isClosed, isFalse);
        expect(probe.handle!.isOpen, !closesBeforeThrow);
        expect(states.whereType<LocalStoreReady>(), isEmpty);
        await expectLater(
          store.runWithAccess(() async => 1),
          throwsA(isA<LocalAccessDenied>()),
        );

        session.clear();
        expect(guarded.closeFailure, same(failure));
        establish(session, accountA);
        await guarded.idle;
        expect(guarded.store, isNull);
        await expectLater(factory.open(accountA.id), throwsA(same(failure)));
        expect(probe.closeCalls, 1);
        expect(probe.openCalls, 1);
        expect(await phone.keys.read(keyEntry), key);
        expect(await phone.opener.exists(phone.pathOf(accountA.id)), isTrue);

        // Recreate the factory only after terminating the old native handle.
        if (probe.handle!.database.isOpen) await probe.handle!.database.close();
        final restarted = await phone.factory().open(accountA.id);
        bindDraftAccess(restarted, ranchOne.id);
        try {
          expect(await restarted.queue.pendingCount(ranchOne.id), 1);
          expect(await phone.keys.read(keyEntry), key);
        } finally {
          await restarted.close();
        }
      },
    );
  }

  test(
    'el cierre concurrente comparte el Future y llama una vez al motor',
    () async {
      final phone = getPhone();
      final pending = Completer<void>();
      final probe = _CloseProbe(phone.opener, closeGate: pending.future);
      final store = await LocalStoreFactory(
        opener: probe,
        keys: phone.keys,
      ).open(accountA.id);
      final first = store.close();
      final second = store.close();
      expect(second, same(first));
      expect(probe.closeCalls, 1);
      expect(store.isClosed, isFalse);
      pending.complete();
      await Future.wait([first, second]);
      expect(store.isClosed, isTrue);
      expect(probe.closeCalls, 1);
    },
  );
}

final class _CloseProbe implements LocalDatabaseOpener {
  _CloseProbe(this.delegate, {this.closesBeforeThrow, this.closeGate});

  final LocalDatabaseOpener delegate;
  final bool? closesBeforeThrow;
  final Future<void>? closeGate;
  int openCalls = 0;
  int closeCalls = 0;
  int transactions = 0;
  bool? commitBeforeError;
  void Function()? onCommitError;
  void Function()? onCommitted;
  void Function()? onTransactionStart;
  Future<void> Function()? afterIntentRead;
  bool reportPendingIntent = false;
  _CloseProbeDatabase? handle;

  @override
  Future<String> databaseDirectory() => delegate.databaseDirectory();

  @override
  Future<bool> exists(String path) => delegate.exists(path);

  @override
  Future<Database> open(String path, String key) async {
    openCalls++;
    return handle = _CloseProbeDatabase(await delegate.open(path, key), this);
  }
}

final class _CloseProbeDatabase implements Database {
  _CloseProbeDatabase(this.database, this.probe);

  @override
  final Database database;
  final _CloseProbe probe;

  @override
  bool get isOpen => database.isOpen;

  @override
  Future<void> close() async {
    probe.closeCalls++;
    await probe.closeGate;
    if (probe.closesBeforeThrow != false) await database.close();
    if (probe.closesBeforeThrow != null) throw StateError('detalle privado');
  }

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) =>
      database.execute(sql, arguments);

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) => database.rawQuery(sql, arguments);

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    final rows = await database.query(
      table,
      distinct: distinct,
      columns: columns,
      where: where,
      whereArgs: whereArgs,
      groupBy: groupBy,
      having: having,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
    );
    if (table == 'capture_intents') {
      await probe.afterIntentRead?.call();
      if (probe.reportPendingIntent) {
        return [
          for (final row in rows) {...row, 'operation_id': null},
        ];
      }
    }
    return rows;
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    probe.transactions++;
    final mode = probe.commitBeforeError;
    final result = await database.transaction((txn) async {
      probe.onTransactionStart?.call();
      final result = await action(txn);
      if (mode == false) {
        probe.onCommitError?.call();
        throw StateError('Commit failed');
      }
      return result;
    }, exclusive: exclusive);
    if (mode == true) {
      probe.onCommitError?.call();
      throw StateError('Commit acknowledgement lost');
    }
    probe.onCommitted?.call();
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _TestAccess extends ChangeNotifier
    implements LocalStoreAccessSource {
  _TestAccess(this.session, {this.sections}) {
    session.addListener(_changed);
  }

  final SessionController session;
  final Set<String>? sections;
  bool _allowed = true;
  int _generation = 0;

  void setAllowed(bool allowed) {
    _allowed = allowed;
    _changed();
  }

  void _changed() {
    _generation++;
    notifyListeners();
  }

  @override
  Listenable get localStoreAccessChanges => this;

  @override
  bool allowsStorage(
    LocalStoreAccessContext context,
    OfflinePermission permission,
  ) =>
      localStoreAccess?.context == context &&
      permission.ranchId == context.permission.ranchId &&
      (sections?.contains(permission.section) ?? true);

  @override
  LocalStoreAccessDecision? get localStoreAccess {
    final state = session.state;
    if (!_allowed || state is! ActiveSession || state.activeRanch == null) {
      return null;
    }
    return (
      context: (
        identity: (
          accountId: state.account.id,
          deviceId: 'dispositivo-ficticio-1',
        ),
        authorizationId: 'autorizacion-ficticia-1',
        permission: (
          ranchId: state.activeRanch!.id,
          section: 'test',
          capability: OfflineCapability.consult,
        ),
        generation: _generation,
        lockGeneration: _generation,
      ),
      remaining: const Duration(days: 7),
    );
  }

  @override
  void dispose() {
    session.removeListener(_changed);
    super.dispose();
  }
}
