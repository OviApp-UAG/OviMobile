// Prueba Android de MOB-003 con SQLCipher y almacén seguro reales.
// Las cuentas y ranchos son sintéticos. Solo se limpian sus archivos y claves.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/device_storage.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/storage/storage_admission.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;

const ranchOne = Ranch(
  id: 'rancho-ficticio-cambio-cuenta-1',
  name: 'Rancho Ficticio Uno',
);
const ranchTwo = Ranch(
  id: 'rancho-ficticio-cambio-cuenta-2',
  name: 'Rancho Ficticio Dos',
);
const _deviceId = 'dispositivo-ficticio-integracion';
const _permission = 'PERMISO_PRUEBA_A';

LocalStoreAccessContext _context(
  String account,
  String ranch,
  int generation,
) => (
  identity: (accountId: account, deviceId: _deviceId),
  authorizationId: 'autorizacion-ficticia-$account',
  permission: (
    ranchId: ranch,
    section: 'weights',
    capability: OfflineCapability.consult,
  ),
  generation: generation,
  lockGeneration: generation,
);

bool _allows(LocalStoreAccessContext context, OfflinePermission permission) =>
    permission.ranchId == context.permission.ranchId &&
    (permission.section == 'weights' || permission.section == 'reproduction');

/// Proyecta únicamente el ámbito activo de las sesiones sintéticas del ensayo.
final class _SessionAccess extends ChangeNotifier
    implements LocalStoreAccessSource {
  _SessionAccess(this.session) {
    session.addListener(_changed);
  }

  final SessionController session;
  int _generation = 0;

  void _changed() {
    _generation++;
    notifyListeners();
  }

  @override
  Listenable get localStoreAccessChanges => this;

  @override
  LocalStoreAccessDecision? get localStoreAccess {
    final active = session.state;
    if (active is! ActiveSession ||
        active.activeRanch == null ||
        !active.effectivePermissions.contains(_permission)) {
      return null;
    }
    return (
      context: _context(active.account.id, active.activeRanch!.id, _generation),
      remaining: const Duration(minutes: 5),
    );
  }

  @override
  bool allowsStorage(
    LocalStoreAccessContext context,
    OfflinePermission permission,
  ) => localStoreAccess?.context == context && _allows(context, permission);

  @override
  void dispose() {
    session.removeListener(_changed);
    super.dispose();
  }
}

Future<String> _enqueue(LocalStore store, String ranchId, String note) async {
  final prepared = await store.queue.prepare(
    OperationCapture(
      ranchId: ranchId,
      deviceId: _deviceId,
      kind: 'WEIGHT_CREATE',
      authorizationRef: _context(store.accountId, ranchId, 1).authorizationId,
      payload: {'peso_kg': 40.5, 'nota': note},
    ),
  );
  await store.queue.enqueue(prepared);
  return prepared.operationId;
}

Draft draft(String id, String ranchId, String note) => Draft(
  draftId: id,
  ranchId: ranchId,
  kind: 'BIRTH_CREATE',
  payload: {'nota': note},
);

Future<Map<String, Object?>> snapshot(LocalStore store, String ranchId) async =>
    {
      'cola': [
        for (final op in await store.queue.pending(ranchId))
          [op.operationId, op.state.code, op.payload, op.createdAt],
      ],
      'borradores': [
        for (final item in await store.drafts.list(ranchId))
          [item.draftId, item.kind, item.payload, item.updatedAt],
      ],
      'conteos': await store.queue.pendingCountsByRanch(),
    };

Future<void> expectEmpty(LocalStore store, String ranchId) async {
  expect(await store.queue.pending(ranchId), isEmpty);
  expect(await store.queue.pendingCount(ranchId), 0);
  expect(await store.drafts.list(ranchId), isEmpty);
  expect(await store.queue.pendingCountsByRanch(), isEmpty);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final suffix = DateTime.now().microsecondsSinceEpoch;
  final accounts = [
    for (final letter in ['a', 'b', 'c', 'd'])
      'cuenta-ficticia-cambio-cuenta-$letter-$suffix',
  ];
  const secure = FlutterSecureStorage(aOptions: localKeyAndroidOptions);
  final factory = deviceLocalStoreFactory();
  final opened = <LocalStore>[];

  Future<LocalStore> open(String account) async {
    final store = await factory.open(account);
    opened.add(store);
    return store;
  }

  Future<void> inRanch(
    String account,
    Ranch ranch,
    Future<void> Function(LocalStore) work,
  ) async {
    final store = await open(account);
    final context = _context(account, ranch.id, 1);
    store.bindAccess(
      context,
      () => !store.isClosed,
      (permission) => _allows(context, permission),
      queueMaintenance: (action, scope, section) =>
          action == QueueMaintenanceAction.recordReceipt &&
          scope == context &&
          section == 'weights',
    );
    try {
      await work(store);
    } finally {
      await store.close();
    }
  }

  tearDownAll(() async {
    for (final store in opened) {
      await store.close();
    }
    for (final account in accounts) {
      final path = await factory.pathFor(account);
      final entry = AccountStorageNames.forAccount(account).keyEntry;
      await cipher.deleteDatabase(path);
      await secure.delete(key: entry);
      expect(File(path).existsSync(), isFalse);
      expect(await secure.read(key: entry), isNull);
    }
  });

  testWidgets('A en dos ranchos, B no hereda nada y A recupera todo intacto', (
    _,
  ) async {
    final a = accounts[0];
    final b = accounts[1];
    late String aOnly;
    late String rejected;
    late String aSecond;
    late String bOnly;
    final beforeA = <String, Object?>{};
    final beforeB = <String, Object?>{};

    await inRanch(a, ranchOne, (store) async {
      aOnly = await _enqueue(store, ranchOne.id, 'A uno');
      rejected = await _enqueue(store, ranchOne.id, 'A dos');
      await store.queue.recordReceipt(
        ranchOne.id,
        OperationReceipt(
          operationId: rejected,
          status: ReceiptStatus.rejected,
          receivedAt: DateTime.utc(2026, 11, 19, 18),
          errorCode: 'ERROR_FICTICIO',
          errorMessage: 'Mensaje ficticio.',
        ),
      );
      await store.drafts.save(draft('borrador-a-1', ranchOne.id, 'A uno'));
      expect(await store.queue.pendingCount(ranchOne.id), 2);
      await expectLater(
        store.queue.pending(ranchTwo.id),
        throwsA(isA<LocalAccessDenied>()),
      );
      beforeA[ranchOne.id] = await snapshot(store, ranchOne.id);
    });
    await inRanch(a, ranchTwo, (store) async {
      await _enqueue(store, ranchTwo.id, 'A tres');
      aSecond = await _enqueue(store, ranchTwo.id, 'de A');
      await store.drafts.save(draft('borrador-a-2', ranchTwo.id, 'A dos'));
      expect(await store.queue.pendingCount(ranchTwo.id), 2);
      beforeA[ranchTwo.id] = await snapshot(store, ranchTwo.id);
    });

    await inRanch(b, ranchOne, (store) async {
      await expectEmpty(store, ranchOne.id);
      expect(await store.queue.find(ranchOne.id, aOnly), isNull);
      expect(await store.drafts.find(ranchOne.id, 'borrador-a-1'), isNull);
      expect(await store.queue.receipt(ranchOne.id, rejected), isNull);
      bOnly = await _enqueue(store, ranchOne.id, 'B uno');
      await store.drafts.save(draft('borrador-b-1', ranchOne.id, 'B uno'));
      beforeB[ranchOne.id] = await snapshot(store, ranchOne.id);
    });
    await inRanch(b, ranchTwo, (store) async {
      await expectEmpty(store, ranchTwo.id);
      expect(await store.queue.find(ranchTwo.id, aSecond), isNull);
      await _enqueue(store, ranchTwo.id, 'de B');
      beforeB[ranchTwo.id] = await snapshot(store, ranchTwo.id);
    });

    await inRanch(a, ranchOne, (store) async {
      expect(await snapshot(store, ranchOne.id), beforeA[ranchOne.id]);
      expect(
        (await store.queue.find(ranchOne.id, rejected))!.state,
        OperationState.rejected,
      );
      expect(
        (await store.queue.receipt(ranchOne.id, rejected))!.errorCode,
        'ERROR_FICTICIO',
      );
      expect(await store.queue.find(ranchOne.id, bOnly), isNull);
      expect(await store.drafts.find(ranchOne.id, 'borrador-b-1'), isNull);
    });
    await inRanch(a, ranchTwo, (store) async {
      expect(await snapshot(store, ranchTwo.id), beforeA[ranchTwo.id]);
      expect(
        (await store.queue.find(ranchTwo.id, aSecond))!.payload['nota'],
        'de A',
      );
    });

    await inRanch(b, ranchOne, (store) async {
      expect(await snapshot(store, ranchOne.id), beforeB[ranchOne.id]);
      await expectLater(
        store.queue.recordReceipt(
          ranchOne.id,
          OperationReceipt(
            operationId: aOnly,
            status: ReceiptStatus.confirmed,
            receivedAt: DateTime.utc(2026, 11, 19, 19),
          ),
        ),
        throwsA(isA<LocalRecordNotFound>()),
      );
    });
    await inRanch(b, ranchTwo, (store) async {
      expect(await snapshot(store, ranchTwo.id), beforeB[ranchTwo.id]);
    });
    await inRanch(a, ranchOne, (store) async {
      expect(await snapshot(store, ranchOne.id), beforeA[ranchOne.id]);
      expect(await store.queue.receipt(ranchOne.id, aOnly), isNull);
    });
  });

  testWidgets('el mismo flujo con SessionController y LocalStoreController', (
    _,
  ) async {
    final a = Account(id: accounts[2], name: 'Persona Ficticia C');
    final b = Account(id: accounts[3], name: 'Persona Ficticia D');
    final session = SessionController();
    final access = _SessionAccess(session);
    final openedFor = <String>[];
    final controller = LocalStoreController(
      access: access,
      openStore: (id) async {
        openedFor.add(id);
        return open(id);
      },
    );
    addTearDown(() async {
      controller.dispose();
      await controller.idle;
      access.dispose();
      session.dispose();
    });

    void establish(Account account) => session.establish(
      account: account,
      memberships: [
        for (final ranch in [ranchOne, ranchTwo])
          RanchMembership(
            ranch: ranch,
            profile: 'OWNER',
            permissions: const {_permission},
            status: MembershipStatus.active,
          ),
      ],
      activeRanchId: ranchOne.id,
    );

    Future<LocalStore> select(Ranch ranch) async {
      expect(session.selectRanch(ranch.id), isTrue);
      await controller.idle;
      return controller.store!;
    }

    expect(controller.state, isA<LocalStoreClosed>());
    establish(a);
    expect(controller.state, isA<LocalStoreOpening>());
    await controller.idle;
    final storeA = controller.store!;
    expect(storeA.accountId, a.id);
    await _enqueue(storeA, ranchOne.id, 'C rancho uno');
    await storeA.drafts.save(draft('borrador-c-1', ranchOne.id, 'C uno'));
    final beforeAOne = await snapshot(storeA, ranchOne.id);

    // Cada cambio de ámbito invalida la apertura anterior, sin perder datos.
    final aTwo = await select(ranchTwo);
    expect(aTwo, isNot(same(storeA)));
    expect(storeA.isClosed, isTrue);
    await expectLater(
      storeA.queue.pending(ranchOne.id),
      throwsA(isA<LocalAccessDenied>()),
    );
    await _enqueue(aTwo, ranchTwo.id, 'C rancho dos');
    await aTwo.drafts.save(draft('borrador-c-2', ranchTwo.id, 'C dos'));
    final beforeATwo = await snapshot(aTwo, ranchTwo.id);
    expect(beforeATwo['conteos'], {ranchTwo.id: 1});
    final aOne = await select(ranchOne);
    expect(aTwo.isClosed, isTrue);
    expect(await snapshot(aOne, ranchOne.id), beforeAOne);
    expect(beforeAOne['conteos'], {ranchOne.id: 1});

    session.clear();
    expect(controller.state, isA<LocalStoreClosed>());
    expect(controller.store, isNull);
    await controller.idle;
    expect(aOne.isClosed, isTrue);

    establish(b);
    await controller.idle;
    final bOne = controller.store!;
    expect(bOne.accountId, b.id);
    await expectEmpty(bOne, ranchOne.id);
    final bOnly = await _enqueue(bOne, ranchOne.id, 'D uno');
    final beforeBOne = await snapshot(bOne, ranchOne.id);
    final bTwo = await select(ranchTwo);
    await expectEmpty(bTwo, ranchTwo.id);
    await bTwo.drafts.save(draft('borrador-d-1', ranchTwo.id, 'D dos'));
    final beforeBTwo = await snapshot(bTwo, ranchTwo.id);

    establish(a);
    expect(controller.state, isA<LocalStoreOpening>());
    expect(controller.store, isNull);
    await controller.idle;
    expect(bTwo.isClosed, isTrue);
    final backA = controller.store!;
    expect(backA.accountId, a.id);
    expect(await snapshot(backA, ranchOne.id), beforeAOne);
    expect(await backA.queue.find(ranchOne.id, bOnly), isNull);
    expect(await snapshot(await select(ranchTwo), ranchTwo.id), beforeATwo);

    establish(b);
    await controller.idle;
    expect(await snapshot(controller.store!, ranchOne.id), beforeBOne);
    expect(await snapshot(await select(ranchTwo), ranchTwo.id), beforeBTwo);
    expect(openedFor, [a.id, a.id, a.id, b.id, b.id, a.id, a.id, b.id, b.id]);
    expect(controller.state, isA<LocalStoreReady>());
  });
}
