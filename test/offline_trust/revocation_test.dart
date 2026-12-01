// Retiro de sesión, de dispositivo y de permiso con capturas pendientes
// (reglas 4.3, ADR-004 y ADR-005; escenarios A-22 y A-23).
//
// Usa la sesión, el coordinador y el almacenamiento local reales (SQLite sin
// cifrado). El reloj de pared y el contador monotónico son dobles.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/offline_trust/offline_trust_controller.dart';
import 'package:ovimobile/offline_trust/revocation_records.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/session/session_navigation_coordinator.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';

import '../support/fixtures.dart';
import '../support/storage_fakes.dart';
import 'support.dart';

const _accountB = Account(id: 'cuenta-ficticia-b', name: 'Persona Ficticia B');
final _revokedAt = DateTime.utc(2026, 11, 18, 12);

OfflineIdentity _identityOf(Account account) =>
    (accountId: account.id, deviceId: testDeviceId);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakePhone phone;
  late LocalStoreFactory factory;
  late SessionController session;
  late FakeBootClock clock;
  late FakeWallClock wall;
  late MemoryRevocationStore records;
  late _Provider provider;
  late Map<OfflineIdentity, OfflineAuthorizationMetadata> stored;
  FakeRestrictedDelivery? delivery;
  late OfflineTrustController trust;
  late SessionNavigationCoordinator coordinator;
  var running = false;

  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await Future<void>.delayed(Duration.zero);
      await trust.idle;
    }
  }

  /// Abre la aplicación (o la vuelve a abrir tras cerrarla) con lo que quedó
  /// guardado en el teléfono.
  Future<void> start({bool active = true}) async {
    trust = OfflineTrustController(
      session: session,
      openStore: factory.open,
      dependencies: active
          ? OfflineTrustDependencies(
              records: records,
              delivery: delivery,
              wallClock: wall.call,
            )
          : null,
    );
    coordinator = SessionNavigationCoordinator(
      session,
      trust.guard(
        SessionNavigationDependencies(
          deviceId: testDeviceId,
          clock: clock,
          unlockProvider: _Unlock(),
          readAuthorization: (identity) async => stored[identity],
          membershipAllows: (_, _) => true,
          authorizationProvider: provider,
        ),
      ),
    );
    trust.attach(coordinator);
    running = true;
    await settle();
  }

  Future<void> stop() async {
    if (!running) return;
    running = false;
    await trust.idle;
    trust.dispose();
    coordinator.dispose();
  }

  void establish({
    Account account = fakeAccount,
    List<Ranch> ranches = const [ranchOne, ranchTwo],
  }) => session.establish(
    account: account,
    memberships: [for (final ranch in ranches) membership(ranch)],
    activeRanchId: ranches.first.id,
  );

  void store(
    Account account,
    List<Ranch> ranches, {
    String id = 'autorizacion-ficticia-1',
  }) {
    final identity = _identityOf(account);
    stored[identity] = grantFor(
      identity,
      clock,
      id: id,
      ranchIds: [for (final ranch in ranches) ranch.id],
    );
  }

  bool canConsult(Ranch ranch) => coordinator.canAccess(
    permissionFor(ranch.id),
    generation: coordinator.generation,
    lockGeneration: coordinator.protection.lockGeneration,
  );

  /// Capturas confirmadas en el teléfono antes del retiro.
  Future<List<String>> capture(Account account, Ranch ranch, int count) async {
    final opened = await factory.open(account.id);
    bindDraftAccess(opened, ranch.id);
    final ids = <String>[];
    for (var i = 0; i < count; i++) {
      ids.add(
        await enqueueTestOperation(
          opened.queue,
          fakeOperation(ranchId: ranch.id, payload: {'peso_kg': 30.0 + i}),
        ),
      );
    }
    await opened.close();
    return ids;
  }

  /// Estado de cada operación en la base de la cuenta, leído directamente.
  Future<Map<String, String>> operations(Account account, Ranch ranch) async {
    final db = await phone.rawOpen(phone.pathOf(account.id));
    try {
      final rows = await db.query(
        'operations',
        columns: ['operation_id', 'state'],
        where: 'ranch_id = ?',
        whereArgs: [ranch.id],
      );
      return {
        for (final row in rows)
          row['operation_id']! as String: row['state']! as String,
      };
    } finally {
      await db.close();
    }
  }

  RevocationLedger saved(Account account) =>
      RevocationLedger.decode(records.entries[account.id]);

  RevocationLedger? saved0(Account account) =>
      records.entries.containsKey(account.id) ? saved(account) : null;

  setUp(() async {
    phone = await FakePhone.create();
    factory = phone.factory();
    session = SessionController();
    clock = FakeBootClock();
    wall = FakeWallClock(serverReference);
    records = MemoryRevocationStore();
    provider = _Provider();
    stored = {};
    delivery = null;
    running = false;
  });

  tearDown(() async {
    await stop();
    session.dispose();
    await phone.dispose();
  });

  group('retiro de permiso en un rancho', () {
    test('oculta el rancho, cierra el almacenamiento y conserva las capturas '
        'sin acuse', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      final ids = await capture(fakeAccount, ranchOne, 3);
      await start();
      final local = LocalStoreController(
        access: coordinator,
        openStore: factory.open,
      );
      addTearDown(() async {
        local.dispose();
        await local.idle;
      });
      await coordinator.protection.unlock();
      await local.idle;
      expect(canConsult(ranchOne), isTrue);
      expect(local.store, isNotNull);

      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.permission,
          accountId: fakeAccount.id,
          ranchIds: {ranchOne.id},
          revokedAt: _revokedAt,
        ),
      );
      await local.idle;

      // Oculto: sin autorización, sin acceso y sin almacenamiento expuesto.
      expect(coordinator.metadata, isNull);
      expect(canConsult(ranchOne), isFalse);
      expect(coordinator.localStoreAccess, isNull);
      expect(local.store, isNull);
      expect(local.requireStore, throwsA(isA<LocalAccessDenied>()));

      // Conservado: las tres capturas siguen en la base, sin tocar.
      expect(await operations(fakeAccount, ranchOne), {
        for (final id in ids) id: 'ON_DEVICE',
      });

      // Registrado de forma durable, sin datos del rancho.
      final record = saved(fakeAccount).records[ranchOne.id]!;
      expect(record.stage, RevocationStage.pendingDelivery);
      expect(record.awaitingReceipt, 3);
      expect(record.revokedAt, _revokedAt);
      expect(records.entries[fakeAccount.id], isNot(contains('peso_kg')));
      expect(records.entries[fakeAccount.id], isNot(contains(ranchOne.name)));
      // Sin entrega (MOB-020) no hay nada que ofrecer ni que purgar.
      expect(trust.canDeliver, isFalse);
      expect(trust.records.single.ranchId, ranchOne.id);
    });

    test('A-23: entrega la cola anterior y purga solo tras acuse durable; '
        'lo que quedó en revisión o rechazado no se borra', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      final ids = await capture(fakeAccount, ranchOne, 3);
      final other = await capture(fakeAccount, ranchTwo, 1);
      final answers = {
        ids[0]: ReceiptStatus.confirmed,
        ids[1]: ReceiptStatus.underReview,
        ids[2]: ReceiptStatus.rejected,
      };
      delivery = FakeRestrictedDelivery((op) => answers[op.operationId]);
      await start();

      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.permission,
          accountId: fakeAccount.id,
          ranchIds: {ranchOne.id},
          revokedAt: _revokedAt,
        ),
      );

      expect(delivery!.delivered, [
        (accountId: fakeAccount.id, ranchId: ranchOne.id, operations: 3),
      ]);
      // La confirmada salió con su acuse; las otras dos conservan su fila.
      expect(await operations(fakeAccount, ranchOne), {
        ids[1]: 'UNDER_REVIEW',
        ids[2]: 'REJECTED',
      });
      // El rancho que no fue retirado no se toca.
      expect(await operations(fakeAccount, ranchTwo), {other[0]: 'ON_DEVICE'});

      final record = saved(fakeAccount).records[ranchOne.id]!;
      expect(record.stage, RevocationStage.purged);
      expect(record.awaitingReceipt, 0);
      expect(record.retainedOperations, 2);
      // Sin adaptador de descargas (ADR-007) la copia de consulta no se
      // puede retirar por la interfaz del almacenamiento.
      expect(record.copiesRemoved, isFalse);
    });

    test('A-25: con ocho acuses de diez no se purga nada; solo se reintentan '
        'las dos que faltan', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      final ids = await capture(fakeAccount, ranchOne, 10);
      final acknowledged = ids.take(8).toSet();
      final sent = <String>[];
      var online = false;
      delivery = FakeRestrictedDelivery((op) {
        sent.add(op.operationId);
        return online || acknowledged.contains(op.operationId)
            ? ReceiptStatus.confirmed
            : null;
      });
      await start();

      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.permission,
          accountId: fakeAccount.id,
          ranchIds: {ranchOne.id},
        ),
      );

      var state = await operations(fakeAccount, ranchOne);
      expect(state, hasLength(10));
      expect(state.values.where((s) => s == 'CONFIRMED'), hasLength(8));
      expect(state.values.where((s) => s == 'ON_DEVICE'), hasLength(2));
      var record = saved(fakeAccount).records[ranchOne.id]!;
      expect(record.stage, RevocationStage.pendingDelivery);
      expect(record.awaitingReceipt, 2);
      expect(trust.canDeliver, isTrue);

      sent.clear();
      online = true;
      await trust.deliverPending();

      expect(sent.toSet(), ids.skip(8).toSet());
      state = await operations(fakeAccount, ranchOne);
      expect(state, isEmpty);
      record = saved(fakeAccount).records[ranchOne.id]!;
      expect(record.stage, RevocationStage.purged);
      expect(record.retainedOperations, 0);
      expect(trust.canDeliver, isFalse);
    });

    test(
      '«pendiente de evidencia» todavía no es una recepción completa',
      () async {
        establish();
        store(fakeAccount, [ranchOne]);
        final ids = await capture(fakeAccount, ranchOne, 1);
        delivery = FakeRestrictedDelivery((_) => ReceiptStatus.evidencePending);
        await start();

        await trust.reportRevocation(
          AccessRevocation(
            kind: RevocationKind.permission,
            accountId: fakeAccount.id,
            ranchIds: {ranchOne.id},
          ),
        );

        expect(await operations(fakeAccount, ranchOne), {
          ids[0]: 'EVIDENCE_PENDING',
        });
        final record = saved(fakeAccount).records[ranchOne.id]!;
        expect(record.stage, RevocationStage.pendingDelivery);
        expect(record.awaitingReceipt, 1);
      },
    );

    test(
      'si la entrega falla, la cola se conserva y se puede reintentar',
      () async {
        establish();
        store(fakeAccount, [ranchOne]);
        final ids = await capture(fakeAccount, ranchOne, 2);
        delivery = FakeRestrictedDelivery((_) => ReceiptStatus.confirmed)
          ..failure = Exception('sin conexión');
        await start();

        await trust.reportRevocation(
          AccessRevocation(
            kind: RevocationKind.permission,
            accountId: fakeAccount.id,
            ranchIds: {ranchOne.id},
          ),
        );
        expect(await operations(fakeAccount, ranchOne), {
          for (final id in ids) id: 'ON_DEVICE',
        });
        expect(saved(fakeAccount).records[ranchOne.id]!.awaitingReceipt, 2);

        delivery!.failure = null;
        await trust.deliverPending();
        expect(await operations(fakeAccount, ranchOne), isEmpty);
        expect(
          saved(fakeAccount).records[ranchOne.id]!.stage,
          RevocationStage.purged,
        );
      },
    );

    test('un rancho que el servidor deja de entregar entre dos cargas de '
        'vínculos se trata como retiro de permiso', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      final ids = await capture(fakeAccount, ranchTwo, 2);
      delivery = FakeRestrictedDelivery((_) => ReceiptStatus.underReview);
      await start();
      expect(saved(fakeAccount).isEmpty, isTrue);

      // La cuenta sigue en sesión y el servidor ya no entrega el rancho dos.
      establish(ranches: [ranchOne]);
      await settle();

      expect(delivery!.delivered.single.ranchId, ranchTwo.id);
      expect(await operations(fakeAccount, ranchTwo), {
        for (final id in ids) id: 'UNDER_REVIEW',
      });
      final ledger = saved(fakeAccount);
      expect(ledger.records.keys, [ranchTwo.id]);
      expect(ledger.records[ranchTwo.id]!.retainedOperations, 2);
      // El rancho que sigue concedido conserva su acceso.
      expect(ledger.hold, isNull);
      await coordinator.protection.unlock();
      expect(canConsult(ranchOne), isTrue);
      expect(canConsult(ranchTwo), isFalse);
    });

    test('tras reiniciar, la autorización guardada ya no muestra el rancho '
        'retirado', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      await capture(fakeAccount, ranchTwo, 1);
      await start();
      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.permission,
          accountId: fakeAccount.id,
          ranchIds: {ranchTwo.id},
        ),
      );
      await stop();

      // Se cierra y se vuelve a abrir la aplicación, sin conexión: la copia
      // guardada de la autorización todavía incluye el rancho dos.
      await start();
      await coordinator.protection.unlock();

      expect(
        coordinator.metadata!.authorization.permissions.map((p) => p.ranchId),
        everyElement(ranchOne.id),
      );
      expect(canConsult(ranchOne), isTrue);
      session.selectRanch(ranchTwo.id);
      await settle();
      await coordinator.protection.unlock();
      expect(canConsult(ranchTwo), isFalse);
      expect(trust.records.single.ranchId, ranchTwo.id);
    });

    test(
      'ver el aviso de entrega terminada no vuelve a mostrar el rancho',
      () async {
        establish();
        store(fakeAccount, [ranchOne, ranchTwo]);
        delivery = FakeRestrictedDelivery((_) => ReceiptStatus.confirmed);
        await start();
        await trust.reportRevocation(
          AccessRevocation(
            kind: RevocationKind.permission,
            accountId: fakeAccount.id,
            ranchIds: {ranchTwo.id},
          ),
        );
        expect(trust.records.single.stage, RevocationStage.purged);

        await trust.acknowledge(ranchTwo.id);
        expect(saved(fakeAccount).records[ranchTwo.id]!.acknowledged, isTrue);
        await stop();
        await start();
        await coordinator.protection.unlock();
        session.selectRanch(ranchTwo.id);
        await settle();
        await coordinator.protection.unlock();
        expect(canConsult(ranchTwo), isFalse);
      },
    );
  });

  group('sesión revocada', () {
    test(
      'oculta todo, conserva la cola cifrada y no purga ni entrega',
      () async {
        establish();
        store(fakeAccount, [ranchOne, ranchTwo]);
        final ids = await capture(fakeAccount, ranchOne, 2);
        delivery = FakeRestrictedDelivery((_) => ReceiptStatus.confirmed);
        await start();
        await coordinator.protection.unlock();
        expect(canConsult(ranchOne), isTrue);

        await trust.reportRevocation(
          AccessRevocation(
            kind: RevocationKind.session,
            accountId: fakeAccount.id,
            revokedAt: _revokedAt,
          ),
        );

        expect(coordinator.metadata, isNull);
        expect(canConsult(ranchOne), isFalse);
        expect(coordinator.localStoreAccess, isNull);
        // ADR-004: revocar la sesión no borra pendientes.
        expect(delivery!.delivered, isEmpty);
        expect(await operations(fakeAccount, ranchOne), {
          for (final id in ids) id: 'ON_DEVICE',
        });
        final ledger = saved(fakeAccount);
        expect(ledger.hold!.kind, RevocationKind.session);
        expect(ledger.hold!.ranchIds, {ranchOne.id, ranchTwo.id});
        expect(ledger.records, isEmpty);
        expect(trust.hold!.kind, RevocationKind.session);
      },
    );

    test('reiniciar la aplicación no devuelve el acceso con la autorización '
        'guardada', () async {
      establish();
      store(fakeAccount, [ranchOne]);
      await start();
      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.session,
          accountId: fakeAccount.id,
        ),
      );
      await stop();

      await start();
      await coordinator.protection.unlock();
      expect(coordinator.metadata, isNull);
      expect(canConsult(ranchOne), isFalse);
      expect(coordinator.localStoreAccess, isNull);
      expect(trust.hold, isNotNull);
    });

    test(
      'A-22: otra cuenta en el mismo teléfono no ve ni entrega esa cola',
      () async {
        establish();
        store(fakeAccount, [ranchOne]);
        store(_accountB, [ranchOne], id: 'autorizacion-ficticia-b');
        final ids = await capture(fakeAccount, ranchOne, 2);
        // La entrega de la cola de A falla: sigue pendiente.
        delivery = FakeRestrictedDelivery((_) => ReceiptStatus.confirmed)
          ..failure = Exception('sin conexión');
        await start();
        await trust.reportRevocation(
          AccessRevocation(
            kind: RevocationKind.permission,
            accountId: fakeAccount.id,
            ranchIds: {ranchOne.id},
          ),
        );
        expect(delivery!.delivered, hasLength(1));
        delivery!
          ..failure = null
          ..delivered.clear();

        // Entra otra cuenta: su acceso es el suyo y la cola de A no se abre.
        establish(account: _accountB, ranches: [ranchOne]);
        await settle();
        await trust.deliverPending();
        await coordinator.protection.unlock();

        expect(delivery!.delivered, isEmpty);
        expect(trust.records, isEmpty);
        expect(trust.hold, isNull);
        expect(canConsult(ranchOne), isTrue);
        expect(
          coordinator.metadata!.authorization.identity.accountId,
          _accountB.id,
        );
        expect(await operations(fakeAccount, ranchOne), {
          for (final id in ids) id: 'ON_DEVICE',
        });
        expect(
          saved(fakeAccount).records[ranchOne.id]!.stage,
          RevocationStage.pendingDelivery,
        );
      },
    );

    test('al volver la misma cuenta con autorización nueva termina el '
        'bloqueo sin purgar lo que sigue concedido', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      final ids = await capture(fakeAccount, ranchOne, 2);
      delivery = FakeRestrictedDelivery((_) => ReceiptStatus.confirmed);
      await start();
      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.session,
          accountId: fakeAccount.id,
        ),
      );

      // Nuevo inicio de sesión de la misma cuenta y autorización del servidor.
      session.clear();
      establish();
      await settle();
      final refresh = coordinator.refreshAuthorization();
      provider.last.complete(
        OfflineAuthorizationVerified(
          grantFor(
            _identityOf(fakeAccount),
            clock,
            id: 'autorizacion-nueva',
            ranchIds: [ranchOne.id, ranchTwo.id],
          ),
        ),
      );
      await refresh;
      await settle();
      await coordinator.protection.unlock();

      expect(coordinator.metadata!.authorization.id, 'autorizacion-nueva');
      expect(canConsult(ranchOne), isTrue);
      final ledger = saved(fakeAccount);
      expect(ledger.hold, isNull);
      expect(ledger.records, isEmpty);
      expect(ledger.allowsStoredAuthorization('autorizacion-nueva'), isTrue);
      expect(
        ledger.allowsStoredAuthorization('autorizacion-ficticia-1'),
        isFalse,
      );
      // La cola queda para la sincronización normal; aquí no se purga.
      expect(delivery!.delivered, isEmpty);
      expect(await operations(fakeAccount, ranchOne), {
        for (final id in ids) id: 'ON_DEVICE',
      });
    });
  });

  test(
    'una autorización que la sesión descarta no termina el bloqueo',
    () async {
      establish();
      store(fakeAccount, [ranchOne]);
      await start();
      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.session,
          accountId: fakeAccount.id,
        ),
      );

      final refresh = coordinator.refreshAuthorization();
      provider.last.complete(
        OfflineAuthorizationVerified(
          grantFor(
            _identityOf(fakeAccount),
            clock,
            id: 'autorizacion-sin-vigencia',
            ranchIds: [ranchOne.id],
            validity: Duration.zero,
          ),
        ),
      );
      await refresh;
      await settle();

      expect(coordinator.metadata, isNull);
      final ledger = saved(fakeAccount);
      expect(ledger.hold, isNotNull);
      expect(
        ledger.allowsStoredAuthorization('autorizacion-sin-vigencia'),
        isFalse,
      );
    },
  );

  group('dispositivo retirado', () {
    test('el servidor retira la autorización del dispositivo: se bloquea '
        'todo y la cola se conserva', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      final ids = await capture(fakeAccount, ranchTwo, 2);
      delivery = FakeRestrictedDelivery((_) => ReceiptStatus.confirmed);
      await start();
      await coordinator.protection.unlock();

      final refresh = coordinator.refreshAuthorization();
      provider.last.complete(const OfflineAuthorizationWithdrawn());
      await refresh;
      await settle();

      expect(coordinator.metadata, isNull);
      expect(canConsult(ranchOne), isFalse);
      final ledger = saved(fakeAccount);
      expect(ledger.hold!.kind, RevocationKind.device);
      expect(
        ledger.allowsStoredAuthorization('autorizacion-ficticia-1'),
        isFalse,
      );
      expect(delivery!.delivered, isEmpty);
      expect(await operations(fakeAccount, ranchTwo), {
        for (final id in ids) id: 'ON_DEVICE',
      });

      // Reiniciar la aplicación tampoco devuelve el acceso.
      await stop();
      await start();
      await coordinator.protection.unlock();
      expect(canConsult(ranchOne), isFalse);
    });

    test('al volver a iniciar sesión el servidor ya no entrega un rancho: su '
        'cola se entrega restringida y se purga tras el acuse', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      final kept = await capture(fakeAccount, ranchOne, 1);
      final ids = await capture(fakeAccount, ranchTwo, 2);
      delivery = FakeRestrictedDelivery((_) => ReceiptStatus.confirmed);
      await start();
      final withdrawn = coordinator.refreshAuthorization();
      provider.last.complete(const OfflineAuthorizationWithdrawn());
      await withdrawn;
      await settle();
      expect(await operations(fakeAccount, ranchTwo), hasLength(ids.length));
      expect(delivery!.delivered, isEmpty);

      // La persona cierra sesión y vuelve a entrar con la misma cuenta: los
      // vínculos que entrega el servidor ya no incluyen el rancho dos.
      session.clear();
      establish(ranches: [ranchOne]);
      await settle();

      expect(delivery!.delivered, [
        (accountId: fakeAccount.id, ranchId: ranchTwo.id, operations: 2),
      ]);
      expect(await operations(fakeAccount, ranchTwo), isEmpty);
      expect(await operations(fakeAccount, ranchOne), {kept[0]: 'ON_DEVICE'});
      var ledger = saved(fakeAccount);
      expect(ledger.records.keys, [ranchTwo.id]);
      expect(ledger.records[ranchTwo.id]!.stage, RevocationStage.purged);
      // El bloqueo de la cuenta sigue hasta que el servidor autorice.
      expect(ledger.hold!.kind, RevocationKind.device);
      expect(ledger.hold!.ranchIds, {ranchOne.id});

      final granted = coordinator.refreshAuthorization();
      provider.last.complete(
        OfflineAuthorizationVerified(
          grantFor(
            _identityOf(fakeAccount),
            clock,
            id: 'autorizacion-nueva',
            ranchIds: [ranchOne.id],
          ),
        ),
      );
      await granted;
      await settle();
      ledger = saved(fakeAccount);
      expect(ledger.hold, isNull);
      expect(ledger.records.keys, [ranchTwo.id]);
    });

    test('una autorización nueva que no incluye un rancho no lo da por '
        'retirado: pudo no haberse pedido', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      final ids = await capture(fakeAccount, ranchTwo, 2);
      delivery = FakeRestrictedDelivery((_) => ReceiptStatus.confirmed);
      await start();

      // Con y sin bloqueo previo de la cuenta.
      for (final blocked in [false, true]) {
        if (blocked) {
          await trust.reportRevocation(
            AccessRevocation(
              kind: RevocationKind.session,
              accountId: fakeAccount.id,
            ),
          );
        }
        final refresh = coordinator.refreshAuthorization();
        provider.last.complete(
          OfflineAuthorizationVerified(
            grantFor(
              _identityOf(fakeAccount),
              clock,
              id: 'autorizacion-parcial-$blocked',
              ranchIds: [ranchOne.id],
            ),
          ),
        );
        await refresh;
        await settle();

        expect(saved0(fakeAccount)?.records ?? const {}, isEmpty);
        expect(trust.records, isEmpty);
        expect(trust.hold, isNull);
        expect(delivery!.delivered, isEmpty);
        expect(await operations(fakeAccount, ranchTwo), {
          for (final id in ids) id: 'ON_DEVICE',
        });
        // Sin permiso en la autorización vigente, el rancho no se muestra.
        await coordinator.protection.unlock();
        expect(canConsult(ranchOne), isTrue);
        session.selectRanch(ranchTwo.id);
        await settle();
        await coordinator.protection.unlock();
        expect(canConsult(ranchTwo), isFalse);
        session.selectRanch(ranchOne.id);
        await settle();
      }
    });

    test('un rancho que el servidor vuelve a conceder deja de estar '
        'retirado', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      await start();
      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.permission,
          accountId: fakeAccount.id,
          ranchIds: {ranchTwo.id},
        ),
      );
      expect(saved(fakeAccount).records.keys, [ranchTwo.id]);

      final refresh = coordinator.refreshAuthorization();
      provider.last.complete(
        OfflineAuthorizationVerified(
          grantFor(
            _identityOf(fakeAccount),
            clock,
            id: 'autorizacion-nueva',
            ranchIds: [ranchOne.id, ranchTwo.id],
          ),
        ),
      );
      await refresh;
      await settle();
      expect(saved(fakeAccount).records, isEmpty);
    });
  });

  group('suspensión global', () {
    test('la entrega restringida espera a soporte', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      final ids = await capture(fakeAccount, ranchTwo, 1);
      delivery = FakeRestrictedDelivery((_) => ReceiptStatus.underReview);
      await start();

      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.accountSuspended,
          accountId: fakeAccount.id,
        ),
      );
      // Además, el servidor deja de entregar el rancho dos.
      establish(ranches: [ranchOne]);
      await settle();
      await trust.deliverPending();

      expect(trust.hold!.heldForSupport, isTrue);
      expect(trust.canDeliver, isFalse);
      expect(delivery!.delivered, isEmpty);
      expect(await operations(fakeAccount, ranchTwo), {ids[0]: 'ON_DEVICE'});

      // Un retiro de sesión posterior no rebaja la suspensión.
      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.session,
          accountId: fakeAccount.id,
        ),
      );
      expect(saved(fakeAccount).hold!.kind, RevocationKind.accountSuspended);

      // Soporte levanta la suspensión: el servidor vuelve a autorizar.
      final refresh = coordinator.refreshAuthorization();
      provider.last.complete(
        OfflineAuthorizationVerified(
          grantFor(
            _identityOf(fakeAccount),
            clock,
            id: 'autorizacion-nueva',
            ranchIds: [ranchOne.id],
          ),
        ),
      );
      await refresh;
      await settle();
      expect(trust.hold, isNull);
      expect(delivery!.delivered.single.ranchId, ranchTwo.id);
      expect(await operations(fakeAccount, ranchTwo), {ids[0]: 'UNDER_REVIEW'});
    });
  });

  group('registro de retiros', () {
    test('un registro que no se puede leer no se sobrescribe: la suspensión '
        'y los ranchos retirados guardados se conservan', () async {
      final guarded = RevocationLedger(
        records: [
          RevocationRecord(
            ranchId: ranchTwo.id,
            detectedAt: DateTime.utc(2026, 11, 16),
            awaitingReceipt: 2,
          ),
        ],
        distrustStored: true,
        hold: AccessHold(
          kind: RevocationKind.accountSuspended,
          detectedAt: DateTime.utc(2026, 11, 16),
          ranchIds: [ranchOne.id, ranchTwo.id],
        ),
      ).encode();
      records.entries[fakeAccount.id] = guarded;
      records.failReads = true;
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      final ids = await capture(fakeAccount, ranchTwo, 2);
      delivery = FakeRestrictedDelivery((_) => ReceiptStatus.confirmed);
      await start();

      // Con el almacén seguro ilegible llegan una autorización del servidor
      // y un retiro nuevo.
      final refresh = coordinator.refreshAuthorization();
      provider.last.complete(
        OfflineAuthorizationVerified(
          grantFor(
            _identityOf(fakeAccount),
            clock,
            id: 'autorizacion-nueva',
            ranchIds: [ranchOne.id],
          ),
        ),
      );
      await refresh;
      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.permission,
          accountId: fakeAccount.id,
          ranchIds: {ranchOne.id},
        ),
      );
      await trust.deliverPending();

      // Nada se escribió encima y nada se entregó sin saber de la suspensión.
      expect(records.entries[fakeAccount.id], guarded);
      expect(records.writes, 0);
      expect(trust.hasUnsavedRecords, isTrue);
      expect(delivery!.delivered, isEmpty);
      expect(await operations(fakeAccount, ranchTwo), {
        for (final id in ids) id: 'ON_DEVICE',
      });
      // Lo detectado sigue a la vista mientras tanto.
      expect(trust.records.single.ranchId, ranchOne.id);

      // El almacén vuelve a leerse: lo guardado se conserva y se le suma lo
      // detectado.
      records.failReads = false;
      await trust.deliverPending();
      final ledger = saved(fakeAccount);
      expect(ledger.hold!.kind, RevocationKind.accountSuspended);
      expect(ledger.records.keys.toSet(), {ranchOne.id, ranchTwo.id});
      expect(ledger.records[ranchTwo.id]!.awaitingReceipt, 2);
      expect(trust.hasUnsavedRecords, isFalse);
      // La suspensión guardada sigue deteniendo la entrega.
      expect(delivery!.delivered, isEmpty);
    });

    test('al volver a abrir la aplicación se intenta la entrega que quedó '
        'pendiente', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      final ids = await capture(fakeAccount, ranchTwo, 2);
      await start();
      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.permission,
          accountId: fakeAccount.id,
          ranchIds: {ranchTwo.id},
        ),
      );
      expect(await operations(fakeAccount, ranchTwo), hasLength(ids.length));
      await stop();

      // En la ejecución siguiente ya hay entrega disponible.
      delivery = FakeRestrictedDelivery((_) => ReceiptStatus.confirmed);
      await start();

      expect(delivery!.delivered, [
        (accountId: fakeAccount.id, ranchId: ranchTwo.id, operations: 2),
      ]);
      expect(await operations(fakeAccount, ranchTwo), isEmpty);
      expect(
        saved(fakeAccount).records[ranchTwo.id]!.stage,
        RevocationStage.purged,
      );
    });

    test(
      'un fallo inesperado del adaptador de entrega conserva la cola',
      () async {
        establish();
        store(fakeAccount, [ranchOne]);
        final ids = await capture(fakeAccount, ranchOne, 1);
        delivery = FakeRestrictedDelivery((_) => ReceiptStatus.confirmed)
          ..failure = StateError('respuesta mal interpretada');
        await start();
        await trust.reportRevocation(
          AccessRevocation(
            kind: RevocationKind.permission,
            accountId: fakeAccount.id,
            ranchIds: {ranchOne.id},
          ),
        );
        expect(await operations(fakeAccount, ranchOne), {ids[0]: 'ON_DEVICE'});
        expect(saved(fakeAccount).records[ranchOne.id]!.awaitingReceipt, 1);
      },
    );

    test('sin sesión no se informa de los ranchos retirados de la cuenta '
        'anterior', () async {
      establish();
      store(fakeAccount, [ranchOne, ranchTwo]);
      await capture(fakeAccount, ranchTwo, 3);
      await start();
      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.permission,
          accountId: fakeAccount.id,
          ranchIds: {ranchTwo.id},
        ),
      );
      expect(trust.records.single.awaitingReceipt, 3);

      session.clear();
      await settle();
      expect(trust.records, isEmpty);
      expect(trust.canDeliver, isFalse);

      establish(account: _accountB, ranches: [ranchOne]);
      await settle();
      expect(trust.records, isEmpty);
      expect(trust.hold, isNull);
    });

    test('si no se puede leer, no se concede acceso', () async {
      establish();
      store(fakeAccount, [ranchOne]);
      records.entries[fakeAccount.id] = 'esto no es un registro';
      await start();
      await coordinator.protection.unlock();
      expect(coordinator.metadata, isNull);
      expect(canConsult(ranchOne), isFalse);
      await stop();

      records.entries.clear();
      records.failReads = true;
      await start();
      await coordinator.protection.unlock();
      expect(coordinator.metadata, isNull);
      await stop();

      records.failReads = false;
      await start();
      await coordinator.protection.unlock();
      expect(canConsult(ranchOne), isTrue);
    });

    test('si no se puede guardar, sigue oculto y se reintenta', () async {
      establish();
      store(fakeAccount, [ranchOne]);
      await capture(fakeAccount, ranchOne, 1);
      await start();
      records.failWrites = true;

      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.permission,
          accountId: fakeAccount.id,
          ranchIds: {ranchOne.id},
        ),
      );
      expect(trust.hasUnsavedRecords, isTrue);
      expect(coordinator.metadata, isNull);
      expect(trust.records.single.ranchId, ranchOne.id);
      expect(records.entries, isEmpty);

      records.failWrites = false;
      await trust.deliverPending();
      expect(trust.hasUnsavedRecords, isFalse);
      expect(saved(fakeAccount).records.keys, [ranchOne.id]);
    });

    test('se guarda y se lee sin perder nada', () {
      final ledger = RevocationLedger(
        records: [
          RevocationRecord(
            ranchId: ranchOne.id,
            detectedAt: DateTime.utc(2026, 11, 18, 13),
            revokedAt: _revokedAt,
            stage: RevocationStage.purged,
            awaitingReceipt: 0,
            retainedOperations: 2,
            copiesRemoved: true,
            acknowledged: true,
          ),
        ],
        revokedAuthorizationIds: ['a'],
        trustedAuthorizationIds: ['b'],
        distrustStored: true,
        hold: AccessHold(
          kind: RevocationKind.device,
          detectedAt: DateTime.utc(2026, 11, 18, 14),
          ranchIds: [ranchTwo.id],
        ),
      );
      final read = RevocationLedger.decode(ledger.encode());
      expect(read.encode(), ledger.encode());
      expect(read.records[ranchOne.id]!.retainedOperations, 2);
      expect(read.records[ranchOne.id]!.acknowledged, isTrue);
      expect(read.hold!.kind, RevocationKind.device);
      expect(read.allowsStoredAuthorization('b'), isFalse);
      expect(
        read.copyWith(clearHold: true).allowsStoredAuthorization('b'),
        isTrue,
      );
      expect(
        read.copyWith(clearHold: true).allowsStoredAuthorization('a'),
        isFalse,
      );
      expect(RevocationLedger.decode(null).isEmpty, isTrue);
    });

    test('un registro que no se reconoce no se interpreta como «sin '
        'retiros»', () {
      for (final text in [
        '',
        '[]',
        '{"version":2}',
        '{"version":1,"records":[{}],"revoked_authorization_ids":[],'
            '"trusted_authorization_ids":[],"distrust_stored":false}',
        '{"version":1,"records":[],"revoked_authorization_ids":[],'
            '"trusted_authorization_ids":[],"distrust_stored":false,'
            '"hold":{"kind":"PERMISSION"}}',
      ]) {
        expect(
          () => RevocationLedger.decode(text),
          throwsFormatException,
          reason: text,
        );
      }
    });
  });

  group('módulo sin activar', () {
    test('no cambia las dependencias de la sesión ni guarda nada, pero un '
        'retiro informado sí oculta', () async {
      establish();
      store(fakeAccount, [ranchOne]);
      await start(active: false);
      await coordinator.protection.unlock();
      expect(trust.isActive, isFalse);
      expect(canConsult(ranchOne), isTrue);

      await trust.reportRevocation(
        AccessRevocation(
          kind: RevocationKind.session,
          accountId: fakeAccount.id,
        ),
      );
      expect(coordinator.metadata, isNull);
      expect(canConsult(ranchOne), isFalse);
      expect(records.entries, isEmpty);
      expect(trust.hold, isNull);
      expect(trust.clockCheck, isNull);
    });
  });

  group('aviso de reloj', () {
    test(
      'contrasta el reloj con la autorización vigente y sella capturas',
      () async {
        establish();
        store(fakeAccount, [ranchOne]);
        await start();
        await coordinator.protection.unlock();
        expect(trust.clockCheck!.clockWarning, isFalse);

        // Pasa una hora y la persona adelanta el reloj diez minutos.
        clock.advance(const Duration(hours: 1));
        wall.advance(const Duration(hours: 1, minutes: 10));
        final altered = trust.stampCapture();
        expect(altered.clockWarning, isTrue);
        expect(trust.clockCheck!.clockWarning, isTrue);
        expect(altered.toContract(), {
          'declared_at': '2026-11-17T16:10:00.000Z',
          'server_reference_at': '2026-11-17T15:00:00.000Z',
          'monotonic_elapsed_ms': 3600000,
          'boot_context_id': clock.bootContext,
          'time_confidence': 'UNCERTAIN',
        });

        wall.advance(const Duration(minutes: -10));
        expect(trust.stampCapture().clockWarning, isFalse);
        expect(trust.clockCheck!.clockWarning, isFalse);
      },
    );

    test('sin autorización no hay contraste ni aviso', () async {
      establish();
      await start();
      expect(trust.clockCheck, isNull);
      final context = trust.stampCapture();
      expect(context.toContract()['time_confidence'], 'UNCERTAIN');
      expect(context.toContract()['server_reference_at'], isNull);
    });
  });
}

final class _Unlock implements LocalUnlockProvider {
  @override
  bool get isAvailable => true;

  @override
  Future<LocalUnlockResult> unlock() async => LocalUnlockResult.unlocked;
}

final class _Provider implements OfflineAuthorizationProvider {
  late Completer<OfflineAuthorizationUpdate> last;

  @override
  Future<OfflineAuthorizationUpdate> requestAuthorization(
    OfflineIdentity identity,
  ) {
    last = Completer<OfflineAuthorizationUpdate>();
    return last.future;
  }
}
