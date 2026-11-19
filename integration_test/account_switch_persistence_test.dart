// Prueba en dispositivo (emulador o teléfono Android) de persistencia y
// cambio de cuenta con las implementaciones REALES: SQLCipher, el almacén
// seguro del sistema, SessionController y LocalStoreController
// (MOB-003, REGLAS_DE_NEGOCIO §4, escenario A-22).
//
//   flutter test integration_test -d <dispositivo>
//
// Usa cuentas y ranchos ficticios con un sufijo único y, al terminar, borra
// sus archivos y claves. No toca datos de otras cuentas.

import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/storage/device_storage.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;

const ranchOne = Ranch(
  id: 'rancho-ficticio-cambio-cuenta-1',
  name: 'Rancho Ficticio Uno',
);
const ranchTwo = Ranch(
  id: 'rancho-ficticio-cambio-cuenta-2',
  name: 'Rancho Ficticio Dos',
);

QueuedOperation operation(String id, String ranchId, String note) =>
    QueuedOperation(
      operationId: id,
      ranchId: ranchId,
      deviceId: 'dispositivo-ficticio-integracion',
      kind: 'PESO_PRUEBA',
      payload: {'peso_kg': 40.5, 'nota': note},
    );

Draft draft(String id, String ranchId, String note) => Draft(
  draftId: id,
  ranchId: ranchId,
  kind: 'PARTO_PRUEBA',
  payload: {'nota': note},
);

/// Fotografía comparable de lo que una cuenta tiene en sus dos ranchos.
Future<Map<String, Object?>> snapshot(LocalStore store) async {
  Future<List<Object?>> queueOf(String ranchId) async => [
    for (final op in await store.queue.pending(ranchId))
      [op.operationId, op.state.code, op.payload, op.createdAt],
  ];
  Future<List<Object?>> draftsOf(String ranchId) async => [
    for (final d in await store.drafts.list(ranchId))
      [d.draftId, d.kind, d.payload, d.updatedAt],
  ];
  return {
    'cola1': await queueOf(ranchOne.id),
    'cola2': await queueOf(ranchTwo.id),
    'borradores1': await draftsOf(ranchOne.id),
    'borradores2': await draftsOf(ranchTwo.id),
    'conteos': await store.queue.pendingCountsByRanch(),
  };
}

Future<void> expectEmpty(LocalStore store) async {
  for (final ranch in [ranchOne, ranchTwo]) {
    expect(await store.queue.pending(ranch.id), isEmpty);
    expect(await store.queue.pendingCount(ranch.id), 0);
    expect(await store.drafts.list(ranch.id), isEmpty);
  }
  expect(await store.queue.pendingCountsByRanch(), isEmpty);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final suffix = DateTime.now().microsecondsSinceEpoch;
  String accountId(String letter) =>
      'cuenta-ficticia-cambio-cuenta-$letter-$suffix';
  final accounts = [
    for (final l in ['a', 'b', 'c', 'd']) accountId(l),
  ];
  const secure = FlutterSecureStorage(aOptions: localKeyAndroidOptions);

  final factory = deviceLocalStoreFactory();
  final opened = <LocalStore>[];

  Future<LocalStore> open(String account) async {
    final store = await factory.open(account);
    opened.add(store);
    return store;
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
    tester,
  ) async {
    final a = accounts[0];
    final b = accounts[1];

    // A captura en dos ranchos, con estados distintos, y cierra sesión.
    final storeA = await open(a);
    await storeA.queue.enqueue(operation('op-a-1', ranchOne.id, 'A uno'));
    await storeA.queue.enqueue(operation('op-a-2', ranchOne.id, 'A dos'));
    await storeA.queue.enqueue(operation('op-a-3', ranchTwo.id, 'A tres'));
    await storeA.queue.enqueue(operation('op-compartida', ranchTwo.id, 'de A'));
    await storeA.queue.recordReceipt(
      ranchOne.id,
      OperationReceipt(
        operationId: 'op-a-2',
        status: ReceiptStatus.rejected,
        receivedAt: DateTime.utc(2026, 11, 19, 18),
        errorCode: 'ERROR_FICTICIO',
        errorMessage: 'Mensaje ficticio.',
      ),
    );
    await storeA.drafts.save(draft('borrador-a-1', ranchOne.id, 'A uno'));
    await storeA.drafts.save(draft('borrador-a-2', ranchTwo.id, 'A dos'));
    final beforeA = await snapshot(storeA);
    expect(beforeA['conteos'], {ranchOne.id: 2, ranchTwo.id: 2});
    await storeA.close();

    // B abre en el mismo teléfono: no ve nada de A.
    final storeB = await open(b);
    await expectEmpty(storeB);
    expect(await storeB.queue.find(ranchOne.id, 'op-a-1'), isNull);
    expect(await storeB.queue.find(ranchTwo.id, 'op-compartida'), isNull);
    expect(await storeB.drafts.find(ranchOne.id, 'borrador-a-1'), isNull);
    expect(await storeB.queue.receipt(ranchOne.id, 'op-a-2'), isNull);

    // Lo que B escribe queda solo en B, aunque reutilice un identificador.
    await storeB.queue.enqueue(operation('op-b-1', ranchOne.id, 'B uno'));
    await storeB.queue.enqueue(operation('op-compartida', ranchTwo.id, 'de B'));
    await storeB.drafts.save(draft('borrador-b-1', ranchOne.id, 'B uno'));
    final beforeB = await snapshot(storeB);
    await storeB.close();

    // A vuelve: todo igual, con los mismos estados; nada de B.
    final againA = await open(a);
    expect(await snapshot(againA), beforeA);
    expect(
      (await againA.queue.find(ranchOne.id, 'op-a-2'))!.state,
      OperationState.rejected,
    );
    expect(
      (await againA.queue.receipt(ranchOne.id, 'op-a-2'))!.errorCode,
      'ERROR_FICTICIO',
    );
    expect(
      (await againA.queue.find(ranchTwo.id, 'op-compartida'))!.payload['nota'],
      'de A',
    );
    expect(await againA.queue.find(ranchOne.id, 'op-b-1'), isNull);
    expect(await againA.drafts.find(ranchOne.id, 'borrador-b-1'), isNull);
    await againA.close();

    // B sigue con lo suyo y no puede tocar una operación que solo existe en
    // A: la respuesta es la misma que para un identificador inexistente.
    final againB = await open(b);
    expect(await snapshot(againB), beforeB);
    await expectLater(
      againB.queue.recordReceipt(
        ranchOne.id,
        OperationReceipt(
          operationId: 'op-a-1',
          status: ReceiptStatus.confirmed,
          receivedAt: DateTime.utc(2026, 11, 19, 19),
        ),
      ),
      throwsA(isA<LocalRecordNotFound>()),
    );
    await againB.close();

    final checkA = await open(a);
    expect(await snapshot(checkA), beforeA);
    expect(await checkA.queue.receipt(ranchOne.id, 'op-a-1'), isNull);
    await checkA.close();
  });

  testWidgets('el mismo flujo con SessionController y LocalStoreController', (
    tester,
  ) async {
    final a = Account(id: accounts[2], name: 'Persona Ficticia C');
    final b = Account(id: accounts[3], name: 'Persona Ficticia D');
    final session = SessionController();
    final openedFor = <String>[];
    final controller = LocalStoreController(
      session: session,
      openStore: (id) async {
        openedFor.add(id);
        return open(id);
      },
    );
    addTearDown(() async {
      controller.dispose();
      await controller.idle;
      session.dispose();
    });

    void establish(Account account) => session.establish(
      account: account,
      memberships: [
        for (final ranch in [ranchOne, ranchTwo])
          RanchMembership(
            ranch: ranch,
            profile: 'OWNER',
            permissions: const {'PERMISO_PRUEBA_A'},
            status: MembershipStatus.active,
          ),
      ],
      activeRanchId: ranchOne.id,
    );

    String activeRanch() => (session.state as ActiveSession).activeRanch!.id;

    expect(controller.state, isA<LocalStoreClosed>());

    // Sesión A → almacenamiento de A.
    establish(a);
    expect(controller.state, isA<LocalStoreOpening>());
    await controller.idle;
    expect(controller.state, isA<LocalStoreReady>());
    final storeA = controller.store!;
    expect(storeA.accountId, a.id);
    await storeA.queue.enqueue(
      operation('op-c-1', activeRanch(), 'C rancho uno'),
    );
    await storeA.drafts.save(draft('borrador-c-1', activeRanch(), 'C uno'));

    // Cambiar de rancho no reabre ni pierde nada.
    expect(session.selectRanch(ranchTwo.id), isTrue);
    await controller.idle;
    expect(controller.store, same(storeA));
    expect(storeA.isClosed, isFalse);
    await storeA.queue.enqueue(
      operation('op-c-2', activeRanch(), 'C rancho dos'),
    );
    await storeA.drafts.save(draft('borrador-c-2', activeRanch(), 'C dos'));
    expect(session.selectRanch(ranchOne.id), isTrue);
    await controller.idle;
    expect(controller.store, same(storeA));
    expect(await storeA.queue.pendingCountsByRanch(), {
      ranchOne.id: 1,
      ranchTwo.id: 1,
    });
    expect(openedFor, [a.id]);
    final beforeA = await snapshot(storeA);

    // Cerrar sesión: deja de exponerse de inmediato y se cierra.
    session.clear();
    expect(controller.state, isA<LocalStoreClosed>());
    expect(controller.store, isNull);
    await controller.idle;
    expect(storeA.isClosed, isTrue);

    // Sesión B → almacenamiento de B, sin nada de A.
    establish(b);
    await controller.idle;
    final storeB = controller.store!;
    expect(storeB.accountId, b.id);
    await expectEmpty(storeB);
    await storeB.queue.enqueue(operation('op-d-1', ranchOne.id, 'D uno'));
    await storeB.drafts.save(draft('borrador-d-1', ranchTwo.id, 'D dos'));
    final beforeB = await snapshot(storeB);

    // De B directamente a A (sin cerrar sesión entre medio).
    establish(a);
    expect(controller.state, isA<LocalStoreOpening>());
    expect(controller.store, isNull);
    await controller.idle;
    expect(storeB.isClosed, isTrue);
    final backA = controller.store!;
    expect(backA.accountId, a.id);
    expect(backA, isNot(same(storeA)));
    expect(await snapshot(backA), beforeA);
    expect(await backA.queue.find(ranchOne.id, 'op-d-1'), isNull);

    // Y de vuelta a B: sigue con lo suyo.
    establish(b);
    await controller.idle;
    expect(await snapshot(controller.store!), beforeB);
    expect(openedFor, [a.id, b.id, a.id, b.id]);
    expect(controller.state, isA<LocalStoreReady>());
  });
}
