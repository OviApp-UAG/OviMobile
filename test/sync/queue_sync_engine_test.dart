// Pruebas del motor de sincronización (MOB-020) con la cola real en SQLite
// y un servidor ficticio. Todos los datos son ficticios.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/sync/queue_sync_engine.dart';
import 'package:ovimobile/sync/sync_http.dart';
import 'package:ovimobile/sync/sync_ledger.dart';
import 'package:ovimobile/sync/sync_models.dart';
import 'package:ovimobile/sync/sync_queue_port.dart';
import 'package:ovimobile/storage/pending_intent_store.dart';

import '../support/pending_intent_fakes.dart';
import '../support/storage_fakes.dart';
import '../support/sync_fakes.dart';

const account = 'cuenta-ficticia-1';
const otherAccount = 'cuenta-ficticia-2';
const ranch = 'rancho-ficticio-1';
const otherRanch = 'rancho-ficticio-2';

final now = DateTime.utc(2026, 12, 1, 12);

/// `Random` que siempre devuelve el mismo valor.
final class _FixedRandom implements Random {
  _FixedRandom(this.value);

  final double value;

  @override
  double nextDouble() => value;

  @override
  bool nextBool() => false;

  @override
  int nextInt(int max) => 0;
}

void main() {
  late SyncPhone phone;
  late MemoryPendingIntentStore intents;
  late FakeSyncServer server;
  late ManualTimers timers;
  late StoreHolder holder;
  late DateTime clock;
  final engines = <QueueSyncEngine>[];

  setUp(() async {
    phone = await SyncPhone.create();
    intents = MemoryPendingIntentStore();
    server = FakeSyncServer();
    timers = ManualTimers();
    holder = StoreHolder();
    clock = now;
  });

  tearDown(() async {
    for (final engine in engines) {
      engine.dispose();
    }
    engines.clear();
    final store = holder.store;
    if (store != null && !store.isClosed) await store.close();
    await phone.dispose();
  });

  QueueSyncEngine engine({
    SyncTransport? Function()? transport,
    SyncAntecedents? antecedentsOf,
    Future<bool> Function()? renewAccess,
    Listenable? serverChecks,
    bool Function()? serverReachable,
    StoreHolder? stores,
    PendingIntentStore? attempts,
  }) {
    final created = QueueSyncEngine(
      queue: LocalStoreSyncQueue(() => (stores ?? holder).store),
      transport: transport == null ? server : transport(),
      attempts: attempts ?? intents,
      accessChanges: stores ?? holder,
      serverChecks: serverChecks,
      serverReachable: serverReachable,
      antecedentsOf: antecedentsOf,
      renewAccess: renewAccess,
      now: () => clock,
      random: _FixedRandom(0.5),
      timers: timers.call,
    );
    engines.add(created);
    return created;
  }

  /// «Cierra la app» para ese motor: deja de escuchar y de publicar.
  void shutDown(QueueSyncEngine engine) {
    engines.remove(engine);
    engine.dispose();
  }

  Future<String> capture(
    LocalStore store, {
    String ranchId = ranch,
    String kind = 'WEIGHT_CREATE',
    String? effectiveDate = '2026-11-18',
    String? supersedes,
    Map<String, Object?> payload = const {'peso_kg': 41.5},
  }) => enqueueTestOperation(
    store.queue,
    OperationCapture(
      ranchId: ranchId,
      deviceId: 'dispositivo-ficticio-1',
      kind: kind,
      resourceId: 'animal-ficticio-1',
      effectiveDate: effectiveDate,
      authorizationRef: 'autorizacion-ficticia-1',
      supersedesOperationId: supersedes,
      captureContext: const {'declared_at': '2026-11-18T15:00:00Z'},
      payload: payload,
    ),
  );

  Future<OperationState?> stateOf(
    LocalStore store,
    String id, {
    String ranchId = ranch,
  }) async => (await store.queue.find(ranchId, id))?.state;

  SyncRecord recordOf(QueueSyncEngine engine, String id) =>
      engine.snapshot.records.singleWhere((r) => r.operationId == id);

  /// Abre el rancho, lo deja como acceso vigente y espera a que el motor
  /// termine lo que ese cambio dispara.
  Future<LocalStore> activate(
    QueueSyncEngine engine, {
    String accountId = account,
    String ranchId = ranch,
    bool canRecordReceipts = true,
  }) async {
    final previous = holder.store;
    if (previous != null && !previous.isClosed) {
      holder.store = null;
      await previous.close();
    }
    final store = await phone.open(
      accountId,
      ranchId,
      canRecordReceipts: canRecordReceipts,
    );
    holder.store = store;
    await engine.whenIdle;
    return store;
  }

  group('cada estado del acuse', () {
    const cases = [
      (
        ApiReceiptStatus.confirmed,
        OperationState.confirmed,
        SyncRecordStatus.confirmed,
      ),
      (
        ApiReceiptStatus.evidencePending,
        OperationState.evidencePending,
        SyncRecordStatus.evidencePending,
      ),
      (
        ApiReceiptStatus.underReview,
        OperationState.underReview,
        SyncRecordStatus.underReview,
      ),
      (
        ApiReceiptStatus.conflict,
        OperationState.conflict,
        SyncRecordStatus.conflict,
      ),
      (
        ApiReceiptStatus.rejected,
        OperationState.rejected,
        SyncRecordStatus.rejected,
      ),
    ];

    for (final (status, state, visible) in cases) {
      test('${status.code}: guarda acuse y estado, y no reenvía', () async {
        final store = await phone.open(account, ranch);
        final id = await capture(store);
        server.outcomes[id] = status;
        final failed =
            status == ApiReceiptStatus.conflict ||
            status == ApiReceiptStatus.rejected;
        if (failed) {
          server.errors[id] = SyncServerError(
            code: status == ApiReceiptStatus.conflict
                ? 'VERSION_CONFLICT'
                : 'VALIDATION_ERROR',
            message: 'Motivo ficticio conservado.',
          );
        }
        holder.store = store;
        final sync = engine();
        await sync.whenIdle;

        expect(await stateOf(store, id), state);
        final receipt = await store.queue.receipt(ranch, id);
        expect(receipt!.status.code, status.code);
        expect(receipt.receivedAt, DateTime.utc(2026, 12, 1, 18));
        expect(receipt.errorCode, failed ? isNotNull : isNull);
        // El primer envío del proceso se consulta antes; con 404, sale.
        expect(server.log, ['GET $id', 'POST $id']);

        final record = recordOf(sync, id);
        expect(record.status, visible);
        expect(record.canRetry, isFalse);
        if (failed) {
          expect(record.serverMessage, 'Motivo ficticio conservado.');
        }
        // La bitácora de envíos queda vacía: ya hay acuse guardado.
        expect(intents.entries, isEmpty);

        // Ni la sincronización automática ni la manual vuelven a enviarla.
        await sync.refresh();
        await sync.syncNow();
        expect(server.posts, [id]);
        expect(server.applied[id], 1);
        // Y sigue en el teléfono, con su contenido.
        final kept = await store.queue.find(ranch, id);
        expect(kept!.payload, {'peso_kg': 41.5});
      });
    }

    test(
      '«Enviando» solo existe mientras la solicitud está en curso',
      () async {
        final store = await phone.open(account, ranch);
        final id = await capture(store);
        server.gate = Completer<void>();
        final started = Completer<String>();
        server.onDeliveryStarted = started.complete;
        holder.store = store;
        final sync = engine();

        expect(await started.future, id);
        expect(sync.snapshot.phase, SyncPhase.running);
        expect(recordOf(sync, id).status, SyncRecordStatus.sending);
        // En la base sigue «En dispositivo»: no hay acuse todavía.
        expect(await stateOf(store, id), OperationState.onDevice);

        server.gate!.complete();
        await sync.whenIdle;
        expect(recordOf(sync, id).status, SyncRecordStatus.confirmed);
        expect(sync.snapshot.phase, SyncPhase.idle);
      },
    );
  });

  group('orden de entrega', () {
    test('una a la vez y en orden de captura', () async {
      final store = await phone.open(account, ranch);
      final ids = [
        await capture(store),
        await capture(store, kind: 'BIRTH_CREATE', payload: const {'n': 2}),
        await capture(store),
      ];
      var inFlight = 0;
      var maxInFlight = 0;
      final transport = _CountingTransport(server, () {
        inFlight++;
        maxInFlight = max(maxInFlight, inFlight);
      }, () => inFlight--);
      holder.store = store;
      final sync = engine(transport: () => transport);
      await sync.whenIdle;

      expect(server.posts, ids);
      expect(maxInFlight, 1);
      expect(sync.snapshot.count(SyncRecordStatus.confirmed), 3);
      expect(sync.snapshot.nothingMissing, isTrue);
    });

    test(
      'el sobre lleva los campos del contrato y la misma identidad',
      () async {
        final store = await phone.open(account, ranch);
        final id = await capture(store);
        holder.store = store;
        await engine().whenIdle;

        final body =
            jsonDecode(server.bodies[id]!.single) as Map<String, Object?>;
        expect(body['operation_id'], id);
        expect(body['ranch_id'], ranch);
        expect(body['kind'], 'WEIGHT_CREATE');
        expect(body['fecha_efectiva'], '2026-11-18');
        expect(body['authorization_id'], 'autorizacion-ficticia-1');
        expect(body['payload'], {'peso_kg': 41.5});
        expect(body.containsKey('supersedes_operation_id'), isFalse);
      },
    );
  });

  group('resultado en duda (ADR-005)', () {
    test('la consulta responde: se aplica el acuse sin reenviar', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      server.deliveries[id] = [FakeDelivery.applyAndLoseAnswer];
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      // El servidor la guardó, pero el teléfono no lo sabe.
      expect(server.applied[id], 1);
      expect(await stateOf(store, id), OperationState.onDevice);
      expect(sync.snapshot.phase, SyncPhase.waiting);
      expect(sync.snapshot.pause, SyncPause.unavailable);
      expect(recordOf(sync, id).status, SyncRecordStatus.onDevice);
      expect(recordOf(sync, id).hold, SyncHold.awaitingResult);
      expect(recordOf(sync, id).canRetry, isTrue);
      expect(timers.single.delay, const Duration(seconds: 5));
      // Quedó anotado en el teléfono que ya salió.
      expect(intents.entries, hasLength(1));

      timers.single.fire();
      await sync.whenIdle;

      expect(server.log, ['GET $id', 'POST $id', 'GET $id']);
      expect(await stateOf(store, id), OperationState.confirmed);
      expect(server.applied[id], 1);
      expect(intents.entries, isEmpty);
      expect(sync.snapshot.phase, SyncPhase.idle);
      expect(sync.snapshot.pause, SyncPause.none);
    });

    test('la consulta responde 404: reenvía la misma operación', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      server.deliveries[id] = [FakeDelivery.lose];
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;
      expect(server.applied[id], isNull);

      timers.single.fire();
      await sync.whenIdle;

      expect(server.log, ['GET $id', 'POST $id', 'GET $id', 'POST $id']);
      // Mismo identificador y mismo contenido, byte por byte.
      expect(server.bodies[id]![1], server.bodies[id]![0]);
      expect(server.applied[id], 1);
      expect(await stateOf(store, id), OperationState.confirmed);
    });

    test('la consulta falla: conserva el pendiente, no reenvía y espera 5, '
        '15 y 60 s y luego 5 min', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      final later = await capture(store);
      server.deliveries[id] = [FakeDelivery.applyAndLoseAnswer];
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;
      expect(timers.single.delay, const Duration(seconds: 5));

      server.lookups.addAll(List.filled(4, FakeLookup.unavailable));
      final delays = <Duration>[];
      for (var i = 0; i < 4; i++) {
        timers.single.fire();
        await sync.whenIdle;
        delays.add(timers.single.delay);
        // Nada se reenvía y nada detrás de la operación en duda sale.
        expect(server.posts, [id]);
        expect(await stateOf(store, id), OperationState.onDevice);
        expect(await stateOf(store, later), OperationState.onDevice);
        expect(sync.snapshot.pause, SyncPause.unavailable);
      }
      expect(delays, const [
        Duration(seconds: 15),
        Duration(seconds: 60),
        Duration(minutes: 5),
        Duration(minutes: 5),
      ]);
      expect(sync.snapshot.nextRetryAt, now.add(const Duration(minutes: 5)));

      // Vuelve el servicio: se aplica el acuse y sigue con la siguiente.
      timers.single.fire();
      await sync.whenIdle;
      expect(server.posts, [id, later]);
      expect(server.applied[id], 1);
      expect(await stateOf(store, id), OperationState.confirmed);
      expect(await stateOf(store, later), OperationState.confirmed);
      // Recuperado el servicio, la espera vuelve a empezar.
      expect(timers.single.delay, syncIdleCheck);
    });

    test('una consulta que no se puede interpretar no autoriza a reenviar ni '
        'se repite sola', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      server.deliveries[id] = [FakeDelivery.applyAndLoseAnswer];
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;
      server.lookups.add(FakeLookup.unexpected);
      timers.single.fire();
      await sync.whenIdle;

      expect(sync.snapshot.pause, SyncPause.unexpected);
      expect(sync.snapshot.phase, SyncPhase.idle);
      expect(timers.active, isEmpty);
      expect(server.posts, [id]);
      await sync.refresh();
      expect(server.gets, [id, id]);

      // A mano sí: consulta otra vez y aplica el acuse.
      await sync.syncNow();
      expect(server.posts, [id]);
      expect(await stateOf(store, id), OperationState.confirmed);
    });

    test(
      'una operación marcada SENDING en la cola se consulta antes',
      () async {
        final store = await phone.open(account, ranch);
        final id = await capture(store);
        final raw = await phone.phone.rawOpen(phone.phone.pathOf(account));
        await raw.update(
          'operations',
          {'state': 'SENDING'},
          where: 'operation_id = ?',
          whereArgs: [id],
        );
        await raw.close();
        holder.store = store;
        final sync = engine();
        await sync.whenIdle;

        expect(server.log, ['GET $id', 'POST $id']);
        expect(await stateOf(store, id), OperationState.confirmed);
      },
    );

    test(
      '20 reintentos por pérdida de acuse no duplican (A-06, RNF-07)',
      () async {
        final store = await phone.open(account, ranch);
        final id = await capture(
          store,
          kind: 'BIRTH_CREATE',
          payload: const {
            'crias': [
              {'client_ref': 'cria-ficticia-1'},
              {'client_ref': 'cria-ficticia-2'},
            ],
          },
        );
        // El servidor guarda el parto en el primer envío y pierde la respuesta;
        // después, 20 consultas seguidas fallan.
        server.deliveries[id] = [FakeDelivery.applyAndLoseAnswer];
        holder.store = store;
        final sync = engine();
        await sync.whenIdle;
        server.lookups.addAll(List.filled(20, FakeLookup.unavailable));
        for (var i = 0; i < 20; i++) {
          await sync.retryRecord(id);
          expect(await stateOf(store, id), OperationState.onDevice);
        }
        expect(server.posts, [id]);
        await sync.retryRecord(id);

        expect(server.applied[id], 1);
        expect(server.posts, [id]);
        expect(server.gets, hasLength(22));
        expect(await stateOf(store, id), OperationState.confirmed);
      },
    );

    test('20 envíos que nunca llegan salen con la misma identidad y el mismo '
        'contenido', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      server.deliveries[id] = List.filled(
        20,
        FakeDelivery.lose,
        growable: true,
      );
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;
      for (var i = 0; i < 20; i++) {
        await sync.syncNow();
      }

      expect(server.posts, List.filled(21, id));
      expect(server.bodies[id]!.toSet(), hasLength(1));
      expect(server.applied[id], 1);
      expect(await stateOf(store, id), OperationState.confirmed);
      // Cada reenvío fue precedido por su consulta.
      for (var i = 1; i < server.log.length; i++) {
        if (server.log[i] == 'POST $id') {
          expect(server.log[i - 1], 'GET $id');
        }
      }
    });
  });

  group('esperas y Retry-After', () {
    test('un 429 espera lo que pide el servidor si es más que la espera '
        'propia', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      server.deliveries[id] = [FakeDelivery.rateLimited];
      server.retryAfter = const Duration(seconds: 120);
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      expect(sync.snapshot.phase, SyncPhase.waiting);
      expect(timers.single.delay, const Duration(seconds: 120));
      expect(await stateOf(store, id), OperationState.onDevice);
    });

    test('un 503 con Retry-After menor conserva la espera propia', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      server.deliveries[id] = [FakeDelivery.serverError];
      server.retryAfter = const Duration(seconds: 2);
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      expect(timers.single.delay, const Duration(seconds: 5));
      // Tras un 5xx también se consulta antes de reenviar.
      clock = clock.add(const Duration(seconds: 5));
      timers.single.fire();
      await sync.whenIdle;
      expect(server.log, ['GET $id', 'POST $id', 'GET $id', 'POST $id']);
    });

    test('guardar un acuse reinicia la serie de esperas', () async {
      final store = await phone.open(account, ranch);
      final first = await capture(store);
      final second = await capture(store);
      server.deliveries[first] = [FakeDelivery.lose, FakeDelivery.lose];
      server.deliveries[second] = [FakeDelivery.lose];
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;
      expect(timers.single.delay, const Duration(seconds: 5));
      timers.single.fire();
      await sync.whenIdle;
      expect(timers.single.delay, const Duration(seconds: 15));

      // Ahora la primera se confirma y la segunda falla: la espera vuelve a 5.
      timers.single.fire();
      await sync.whenIdle;
      expect(await stateOf(store, first), OperationState.confirmed);
      expect(await stateOf(store, second), OperationState.onDevice);
      expect(timers.single.delay, const Duration(seconds: 5));
    });

    test(
      'al recuperar la conexión sincroniza sin esperar al reintento',
      () async {
        final store = await phone.open(account, ranch);
        final id = await capture(store);
        server.deliveries[id] = [FakeDelivery.lose];
        final checks = _Checks();
        var reachable = false;
        holder.store = store;
        final sync = engine(
          serverChecks: checks,
          serverReachable: () => reachable,
        );
        await sync.whenIdle;
        expect(sync.snapshot.phase, SyncPhase.waiting);

        reachable = true;
        checks.announce();
        await sync.whenIdle;

        expect(await stateOf(store, id), OperationState.confirmed);
        // Una segunda comprobación exitosa no dispara nada nuevo.
        final requests = server.log.length;
        checks.announce();
        await sync.whenIdle;
        expect(server.log, hasLength(requests));
        checks.dispose();
      },
    );

    test(
      'en reposo vuelve a leer la cola y envía lo capturado después',
      () async {
        final store = await phone.open(account, ranch);
        holder.store = store;
        final sync = engine();
        await sync.whenIdle;
        expect(server.log, isEmpty);
        expect(timers.single.delay, syncIdleCheck);

        final id = await capture(store);
        timers.single.fire();
        await sync.whenIdle;
        expect(server.posts, [id]);
        expect(await stateOf(store, id), OperationState.confirmed);
      },
    );
  });

  group('lo que no se reintenta en automático', () {
    test(
      'un 401 detiene todo, conserva la cola y no programa reintento',
      () async {
        final store = await phone.open(account, ranch);
        final first = await capture(store);
        final second = await capture(store);
        server.deliveries[first] = [FakeDelivery.accessRequired];
        holder.store = store;
        final sync = engine();
        await sync.whenIdle;

        expect(sync.snapshot.pause, SyncPause.accessRequired);
        expect(sync.snapshot.phase, SyncPhase.idle);
        expect(timers.active, isEmpty);
        expect(server.posts, [first]);
        expect(await stateOf(store, first), OperationState.onDevice);
        expect(await stateOf(store, second), OperationState.onDevice);
        await sync.refresh();
        expect(server.log, ['GET $first', 'POST $first']);

        // Con un acceso nuevo de la misma cuenta y rancho se reanuda, y lo que
        // ya había salido se consulta antes.
        final reopened = await activate(sync);
        expect(server.log, [
          'GET $first',
          'POST $first',
          'GET $first',
          'POST $first',
          'POST $second',
        ]);
        expect(await stateOf(reopened, first), OperationState.confirmed);
        expect(await stateOf(reopened, second), OperationState.confirmed);
      },
    );

    test(
      'con renovación de acceso: una renovación y un solo reenvío',
      () async {
        final store = await phone.open(account, ranch);
        final id = await capture(store);
        server.deliveries[id] = [FakeDelivery.accessRequired];
        var renewals = 0;
        holder.store = store;
        final sync = engine(
          renewAccess: () async {
            renewals++;
            return true;
          },
        );
        await sync.whenIdle;

        expect(renewals, 1);
        expect(server.posts, [id, id]);
        expect(server.bodies[id]![1], server.bodies[id]![0]);
        expect(await stateOf(store, id), OperationState.confirmed);
      },
    );

    test('si la renovación no devuelve acceso, no se reenvía', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      server.deliveries[id] = [
        FakeDelivery.accessRequired,
        FakeDelivery.accessRequired,
      ];
      holder.store = store;
      final sync = engine(renewAccess: () async => false);
      await sync.whenIdle;

      expect(server.posts, [id]);
      expect(sync.snapshot.pause, SyncPause.accessRequired);
    });

    test('una denegación del canal (403) no se repite sola, ni con otro '
        'desbloqueo', () async {
      final store = await phone.open(account, ranch);
      final first = await capture(store);
      final second = await capture(store);
      server.deliveries[first] = [FakeDelivery.refuseChannel];
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      expect(sync.snapshot.pause, SyncPause.refusedByServer);
      expect(timers.active, isEmpty);
      expect(server.posts, [first]);
      await sync.refresh();
      final reopened = await activate(sync);
      expect(server.log, ['GET $first', 'POST $first']);
      expect(sync.snapshot.pause, SyncPause.refusedByServer);

      // A mano sí, consultando antes lo que ya había salido.
      await sync.syncNow();
      expect(server.log, [
        'GET $first',
        'POST $first',
        'GET $first',
        'POST $first',
        'POST $second',
      ]);
      expect(await stateOf(reopened, second), OperationState.confirmed);
    });

    test('un error sin acuse (400) deja el registro en el teléfono, sigue con '
        'los demás y solo se reintenta a mano, consultando antes', () async {
      final store = await phone.open(account, ranch);
      final refused = await capture(store);
      final other = await capture(store);
      server.deliveries[refused] = [FakeDelivery.refuseOperation];
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      expect(server.posts, [refused, other]);
      expect(await stateOf(store, refused), OperationState.onDevice);
      expect(await store.queue.receipt(ranch, refused), isNull);
      expect(await stateOf(store, other), OperationState.confirmed);
      final record = recordOf(sync, refused);
      expect(record.status, SyncRecordStatus.onDevice);
      expect(record.hold, SyncHold.refused);
      expect(record.errorCode, 'VALIDATION_ERROR');
      expect(record.serverMessage, 'Motivo ficticio del servidor.');
      expect(record.canRetry, isTrue);
      expect(sync.snapshot.pause, SyncPause.none);
      expect(sync.snapshot.nothingMissing, isFalse);

      // Ni el reintento automático ni «Sincronizar ahora» lo reenvían.
      timers.single.fire();
      await sync.whenIdle;
      await sync.syncNow();
      expect(server.posts, [refused, other]);
      expect(recordOf(sync, refused).hold, SyncHold.refused);

      // «Reintentar» del registro: la misma operación, consultada antes.
      await sync.retryRecord(refused);
      expect(server.log.sublist(3), ['GET $refused', 'POST $refused']);
      expect(server.bodies[refused]![1], server.bodies[refused]![0]);
      expect(await stateOf(store, refused), OperationState.confirmed);
      expect(intents.entries, isEmpty);
    });

    test('el error sin acuse sobrevive al cierre de la app', () async {
      final store = await phone.open(account, ranch);
      final refused = await capture(store);
      server.deliveries[refused] = [FakeDelivery.refuseOperation];
      holder.store = store;
      final first = engine();
      await first.whenIdle;
      shutDown(first);
      holder.store = null;
      await store.close();

      final stores = StoreHolder();
      final reopened = await phone.open(account, ranch);
      stores.store = reopened;
      final second = engine(stores: stores);
      await second.whenIdle;

      expect(server.posts, [refused]);
      expect(recordOf(second, refused).hold, SyncHold.refused);
      expect(recordOf(second, refused).errorCode, 'VALIDATION_ERROR');
      await reopened.close();
    });

    test('un conflicto de idempotencia conserva el registro para revisión: '
        'ni se reenvía ni adopta el acuse del otro contenido', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      final transport = _ScriptedTransport(server, {
        id: const SyncDeliveryRefused(
          scope: SyncRefusalScope.operation,
          statusCode: 409,
          code: 'IDEMPOTENCY_CONFLICT',
          message: 'Esta operación ya fue recibida con otro contenido.',
        ),
      });
      holder.store = store;
      final sync = engine(transport: () => transport);
      await sync.whenIdle;

      expect(server.log, ['GET $id']);
      expect(await stateOf(store, id), OperationState.onDevice);
      expect(recordOf(sync, id).hold, SyncHold.refused);
      expect(recordOf(sync, id).errorCode, 'IDEMPOTENCY_CONFLICT');
      expect(recordOf(sync, id).canRetry, isFalse);

      // El servidor conserva su primer resultado, de otro contenido. Ni
      // «Sincronizar ahora» ni un reintento lo consultan o lo adoptan.
      await server.deliver(id, const {'contenido': 'anterior'});
      server.log.clear();
      await sync.syncNow();
      await sync.retryRecord(id);
      expect(server.log, isEmpty);
      expect(await stateOf(store, id), OperationState.onDevice);
      expect(await store.queue.receipt(ranch, id), isNull);
    });
  });

  group('cierre de la app a media entrega', () {
    test(
      'el servidor la guardó: al volver se consulta y no se reenvía',
      () async {
        final store = await phone.open(account, ranch);
        final id = await capture(store);
        final later = await capture(store);
        server.gate = Completer<void>();
        final started = Completer<String>();
        server.onDeliveryStarted = started.complete;
        holder.store = store;
        final first = engine();
        await started.future;
        expect(server.applied[id], 1);

        // La app se cierra: la respuesta nunca llega a este proceso.
        shutDown(first);
        holder.store = null;
        await store.close();
        server
          ..gate = null
          ..onDeliveryStarted = null;

        // Proceso nuevo: mismo teléfono (base y almacén seguro), motor nuevo.
        final stores = StoreHolder();
        final reopened = await phone.open(account, ranch);
        expect(await stateOf(reopened, id), OperationState.onDevice);
        stores.store = reopened;
        final second = engine(stores: stores);
        await second.whenIdle;

        expect(server.log, [
          'GET $id',
          'POST $id',
          'GET $id',
          'GET $later',
          'POST $later',
        ]);
        expect(server.applied[id], 1);
        expect(await stateOf(reopened, id), OperationState.confirmed);
        expect(await stateOf(reopened, later), OperationState.confirmed);
        await reopened.close();
      },
    );

    test('el servidor no la recibió: al volver consulta, recibe 404 y reenvía '
        'la misma', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      server.deliveries[id] = [FakeDelivery.lose];
      server.gate = Completer<void>();
      final started = Completer<String>();
      server.onDeliveryStarted = started.complete;
      holder.store = store;
      final first = engine();
      await started.future;
      shutDown(first);
      holder.store = null;
      await store.close();
      server
        ..gate = null
        ..onDeliveryStarted = null;

      final stores = StoreHolder();
      final reopened = await phone.open(account, ranch);
      stores.store = reopened;
      final second = engine(stores: stores);
      await second.whenIdle;

      expect(server.log, ['GET $id', 'POST $id', 'GET $id', 'POST $id']);
      expect(server.bodies[id]![1], server.bodies[id]![0]);
      expect(server.applied[id], 1);
      expect(await stateOf(reopened, id), OperationState.confirmed);
      await reopened.close();
    });

    test('la app se bloquea con la respuesta en camino: el acuse no se pierde '
        'ni se reenvía', () async {
      var unlocked = true;
      final store = await phone.open(account, ranch, current: () => unlocked);
      final id = await capture(store);
      server.gate = Completer<void>();
      final started = Completer<String>();
      server.onDeliveryStarted = started.complete;
      holder.store = store;
      final sync = engine();
      await started.future;

      // El almacenamiento deja de admitir escrituras antes de la respuesta.
      unlocked = false;
      server.gate!.complete();
      await sync.whenIdle;
      server.gate = null;
      expect(intents.entries, hasLength(1));

      final reopened = await activate(sync);
      expect(server.log, ['GET $id', 'POST $id', 'GET $id']);
      expect(server.applied[id], 1);
      expect(await stateOf(reopened, id), OperationState.confirmed);
    });
  });

  group('cambio de cuenta o de rancho con pendientes', () {
    test(
      'sin acceso (bloqueo o sin sesión) no se expone ningún registro',
      () async {
        final store = await phone.open(account, ranch);
        final id = await capture(store);
        server.outcomes[id] = ApiReceiptStatus.rejected;
        holder.store = store;
        final sync = engine();
        await sync.whenIdle;
        expect(sync.snapshot.records, hasLength(1));

        holder.store = null;
        expect(sync.snapshot.phase, SyncPhase.closed);
        expect(sync.snapshot.records, isEmpty);
        expect(sync.snapshot.scope, isNull);
        await store.close();
      },
    );

    test('lo pendiente de un rancho no se muestra ni se envía con otro '
        'rancho activo', () async {
      final first = await phone.open(account, ranch);
      final inFirst = await capture(first);
      await first.close();
      final sync = engine();
      server.defaultDelivery = FakeDelivery.lose;

      final second = await activate(sync, ranchId: otherRanch);
      final inSecond = await capture(second, ranchId: otherRanch);
      await sync.syncNow();

      expect(sync.snapshot.scope, (accountId: account, ranchId: otherRanch));
      expect(sync.snapshot.records.map((r) => r.operationId), [inSecond]);
      expect(server.log.where((entry) => entry.contains(inFirst)), isEmpty);
      // La cola tampoco entrega la del otro rancho.
      expect(await second.queue.find(otherRanch, inFirst), isNull);

      // De vuelta en el primer rancho: solo lo suyo, y nada del segundo.
      server.defaultDelivery = FakeDelivery.answer;
      final back = await activate(sync);
      expect(sync.snapshot.scope, (accountId: account, ranchId: ranch));
      expect(sync.snapshot.records.map((r) => r.operationId), [inFirst]);
      expect(await stateOf(back, inFirst), OperationState.confirmed);
      expect(server.log.where((entry) => entry.contains(inSecond)), [
        'GET $inSecond',
        'POST $inSecond',
      ]);
    });

    test('una respuesta que llega después de cambiar de rancho no se aplica '
        'y al volver se consulta antes', () async {
      final first = await phone.open(account, ranch);
      final inFirst = await capture(first);
      server.gate = Completer<void>();
      final started = Completer<String>();
      server.onDeliveryStarted = started.complete;
      holder.store = first;
      final sync = engine();
      await started.future;
      server.onDeliveryStarted = null;

      // Cambio de rancho con el envío en curso.
      holder.store = null;
      await first.close();
      final second = await phone.open(account, otherRanch);
      holder.store = second;
      server.gate!.complete();
      server.gate = null;
      await sync.whenIdle;

      expect(sync.snapshot.scope, (accountId: account, ranchId: otherRanch));
      expect(sync.snapshot.records, isEmpty);
      expect(server.applied[inFirst], 1);

      final back = await activate(sync);
      expect(server.log, ['GET $inFirst', 'POST $inFirst', 'GET $inFirst']);
      expect(await stateOf(back, inFirst), OperationState.confirmed);
    });

    test('lo pendiente de una cuenta no se muestra, se consulta ni se envía '
        'con otra cuenta', () async {
      final mine = await phone.open(account, ranch);
      final inMine = await capture(mine);
      server.deliveries[inMine] = [FakeDelivery.applyAndLoseAnswer];
      holder.store = mine;
      final sync = engine();
      await sync.whenIdle;
      expect(server.log, ['GET $inMine', 'POST $inMine']);
      final mineEntry = pendingIntentEntry(
        kind: syncLedgerKind,
        accountId: account,
      );
      final mineLedger = intents.entries[mineEntry];
      expect(mineLedger, isNotNull);

      // Otra cuenta inicia sesión en el mismo teléfono y el mismo rancho.
      final theirs = await activate(sync, accountId: otherAccount);
      final inTheirs = await capture(theirs);
      await sync.syncNow();

      expect(sync.snapshot.scope, (accountId: otherAccount, ranchId: ranch));
      expect(sync.snapshot.records.map((r) => r.operationId), [inTheirs]);
      expect(server.log, [
        'GET $inMine',
        'POST $inMine',
        'GET $inTheirs',
        'POST $inTheirs',
      ]);
      expect(await theirs.queue.find(ranch, inMine), isNull);
      // La bitácora de la primera cuenta quedó intacta.
      expect(intents.entries[mineEntry], mineLedger);

      // Vuelve la primera cuenta: su pendiente sigue ahí y se consulta antes.
      final back = await activate(sync);
      expect(sync.snapshot.records.map((r) => r.operationId), [inMine]);
      expect(server.log.sublist(4), ['GET $inMine']);
      expect(await stateOf(back, inMine), OperationState.confirmed);
      expect(server.applied[inMine], 1);
    });
  });

  group('lote con resultados mixtos', () {
    test(
      'de diez con ocho acuses solo se retoman los dos faltantes (A-25)',
      () async {
        final store = await phone.open(account, ranch);
        final ids = [for (var i = 0; i < 10; i++) await capture(store)];
        server.deliveries[ids[8]] = [FakeDelivery.applyAndLoseAnswer];
        holder.store = store;
        final sync = engine();
        await sync.whenIdle;

        expect(sync.snapshot.count(SyncRecordStatus.confirmed), 8);
        expect(sync.snapshot.withoutReceipt, 2);
        expect(sync.snapshot.nothingMissing, isFalse);
        expect(server.posts, ids.sublist(0, 9));

        server.log.clear();
        timers.single.fire();
        await sync.whenIdle;

        // Solo las dos pendientes: una se consulta y la otra se envía.
        expect(server.log, ['GET ${ids[8]}', 'POST ${ids[9]}']);
        expect(sync.snapshot.count(SyncRecordStatus.confirmed), 10);
        expect(sync.snapshot.nothingMissing, isTrue);
        for (final id in ids) {
          expect(server.applied[id], 1);
          // Ninguna se borró del teléfono.
          expect(await stateOf(store, id), OperationState.confirmed);
        }
      },
    );

    test(
      'cada resultado queda en su estado y los independientes continúan',
      () async {
        final store = await phone.open(account, ranch);
        final confirmed = await capture(store);
        final rejected = await capture(store);
        final conflict = await capture(store);
        final review = await capture(store, kind: 'BIRTH_CREATE');
        final evidence = await capture(store);
        final refused = await capture(store);
        final lost = await capture(store);
        final behind = await capture(store);
        server.outcomes[rejected] = ApiReceiptStatus.rejected;
        server.outcomes[conflict] = ApiReceiptStatus.conflict;
        server.outcomes[review] = ApiReceiptStatus.underReview;
        server.outcomes[evidence] = ApiReceiptStatus.evidencePending;
        server.deliveries[refused] = [FakeDelivery.refuseOperation];
        server.deliveries[lost] = [FakeDelivery.lose];
        holder.store = store;
        final sync = engine();
        await sync.whenIdle;

        expect(await stateOf(store, confirmed), OperationState.confirmed);
        expect(await stateOf(store, rejected), OperationState.rejected);
        expect(await stateOf(store, conflict), OperationState.conflict);
        expect(await stateOf(store, review), OperationState.underReview);
        expect(await stateOf(store, evidence), OperationState.evidencePending);
        expect(await stateOf(store, refused), OperationState.onDevice);
        expect(await stateOf(store, lost), OperationState.onDevice);
        expect(await stateOf(store, behind), OperationState.onDevice);
        // Nada se envió detrás de la operación en duda.
        expect(server.posts, [
          confirmed,
          rejected,
          conflict,
          review,
          evidence,
          refused,
          lost,
        ]);

        final snapshot = sync.snapshot;
        expect(snapshot.count(SyncRecordStatus.confirmed), 1);
        expect(snapshot.count(SyncRecordStatus.rejected), 1);
        expect(snapshot.count(SyncRecordStatus.conflict), 1);
        expect(snapshot.count(SyncRecordStatus.underReview), 1);
        expect(snapshot.count(SyncRecordStatus.evidencePending), 1);
        expect(snapshot.count(SyncRecordStatus.onDevice), 3);
        expect(snapshot.withoutReceipt, 3);
        expect(snapshot.needingAttention, 4);
        expect(snapshot.nothingMissing, isFalse);
        expect(recordOf(sync, refused).hold, SyncHold.refused);
        expect(recordOf(sync, lost).hold, SyncHold.awaitingResult);
        expect(recordOf(sync, behind).hold, SyncHold.none);
      },
    );

    test('con revisiones o evidencias pendientes nunca se anuncia que no '
        'falta nada', () async {
      final store = await phone.open(account, ranch);
      final review = await capture(store);
      server.outcomes[review] = ApiReceiptStatus.underReview;
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      expect(sync.snapshot.withoutReceipt, 0);
      expect(sync.snapshot.nothingMissing, isFalse);
    });
  });

  group('dependencias entre operaciones', () {
    test('una corrección espera a que la operación que sustituye tenga '
        'resultado', () async {
      final store = await phone.open(account, ranch);
      final original = await capture(store);
      final correction = await capture(
        store,
        supersedes: original,
        payload: const {'peso_kg': 42.0},
      );
      server.deliveries[original] = [FakeDelivery.refuseOperation];
      server.outcomes[original] = ApiReceiptStatus.rejected;
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      // La original no tiene acuse: la corrección no sale.
      expect(server.posts, [original]);
      expect(recordOf(sync, correction).hold, SyncHold.waitingAntecedent);
      expect(await stateOf(store, correction), OperationState.onDevice);

      // Con el rechazo registrado, la corrección sale enlazada a ella y la
      // rechazada se conserva sin reenviarse.
      await sync.retryRecord(original);
      expect(await stateOf(store, original), OperationState.rejected);
      expect(await stateOf(store, correction), OperationState.confirmed);
      final body =
          jsonDecode(server.bodies[correction]!.single) as Map<String, Object?>;
      expect(body['supersedes_operation_id'], original);
      expect(body['operation_id'], correction);
      await sync.syncNow();
      expect(server.posts, [original, original, correction]);
    });

    test('no envía una dependiente de una operación rechazada', () async {
      final store = await phone.open(account, ranch);
      final parent = await capture(store, kind: 'BIRTH_CREATE');
      final child = await capture(store);
      final independent = await capture(store);
      server.outcomes[parent] = ApiReceiptStatus.rejected;
      holder.store = store;
      final sync = engine(
        antecedentsOf: (op) => op.operationId == child ? [parent] : const [],
      );
      await sync.whenIdle;

      expect(server.posts, [parent, independent]);
      expect(await stateOf(store, child), OperationState.onDevice);
      expect(recordOf(sync, child).hold, SyncHold.antecedentNotApplied);
      expect(recordOf(sync, child).canRetry, isFalse);
      expect(await stateOf(store, independent), OperationState.confirmed);
      await sync.syncNow();
      expect(server.posts, [parent, independent]);
    });

    test(
      'una dependiente espera mientras su antecedente está en revisión',
      () async {
        final store = await phone.open(account, ranch);
        final parent = await capture(store, kind: 'BIRTH_CREATE');
        final child = await capture(store);
        server.outcomes[parent] = ApiReceiptStatus.underReview;
        holder.store = store;
        final sync = engine(
          antecedentsOf: (op) => op.operationId == child ? [parent] : const [],
        );
        await sync.whenIdle;
        expect(server.posts, [parent]);
        expect(recordOf(sync, child).hold, SyncHold.waitingAntecedent);

        // La revisión termina a favor: «Sincronizar ahora» lo consulta y la
        // siguiente pasada envía la dependiente.
        server.resolve(parent, ApiReceiptStatus.confirmed);
        await sync.syncNow();
        expect(await stateOf(store, parent), OperationState.confirmed);
        await sync.syncNow();
        expect(server.posts, [parent, child]);
        expect(await stateOf(store, child), OperationState.confirmed);
      },
    );

    test('no envía nada detrás de una operación en duda', () async {
      final store = await phone.open(account, ranch);
      final parent = await capture(store, kind: 'BIRTH_CREATE');
      final child = await capture(store);
      server.deliveries[parent] = [FakeDelivery.applyAndLoseAnswer];
      server.lookups.add(FakeLookup.unavailable);
      holder.store = store;
      final sync = engine(
        antecedentsOf: (op) => op.operationId == child ? [parent] : const [],
      );
      await sync.whenIdle;
      timers.single.fire();
      await sync.whenIdle;

      expect(server.posts, [parent]);
      expect(await stateOf(store, child), OperationState.onDevice);
    });
  });

  group('estados del acuse que cambian', () {
    test('«Sincronizar ahora» consulta revisiones y evidencias; la '
        'sincronización automática no', () async {
      final store = await phone.open(account, ranch);
      final review = await capture(store);
      final evidence = await capture(store);
      server.outcomes[review] = ApiReceiptStatus.underReview;
      server.outcomes[evidence] = ApiReceiptStatus.evidencePending;
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;
      server.log.clear();
      server.resolve(review, ApiReceiptStatus.rejected);
      server.errors[review] = const SyncServerError(
        code: 'VALIDATION_ERROR',
        message: 'No admitida en revisión.',
      );
      server.resolve(evidence, ApiReceiptStatus.confirmed);

      await sync.refresh();
      expect(server.gets, isEmpty);

      await sync.syncNow();
      expect(server.gets, [review, evidence]);
      expect(server.posts, isEmpty);
      expect(await stateOf(store, review), OperationState.rejected);
      expect(await stateOf(store, evidence), OperationState.confirmed);
      expect(recordOf(sync, review).serverMessage, 'No admitida en revisión.');
      expect(recordOf(sync, evidence).status, SyncRecordStatus.confirmed);
    });
  });

  group('límites del teléfono', () {
    test('si la apertura no puede guardar acuses, no envía nada', () async {
      final store = await phone.open(account, ranch, canRecordReceipts: false);
      final id = await capture(store);
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      expect(server.log, isEmpty);
      expect(sync.snapshot.pause, SyncPause.receiptsNotStorable);
      expect(recordOf(sync, id).status, SyncRecordStatus.onDevice);
      await sync.syncNow();
      expect(server.log, isEmpty);
      expect(await stateOf(store, id), OperationState.onDevice);
      expect(intents.entries, isEmpty);
    });

    test('sin servidor configurado muestra la cola y no envía', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      holder.store = store;
      final sync = engine(transport: () => null);
      await sync.whenIdle;

      expect(sync.canSync, isFalse);
      expect(sync.snapshot.pause, SyncPause.notConfigured);
      expect(recordOf(sync, id).status, SyncRecordStatus.onDevice);
    });

    test('si no se puede leer la bitácora de envíos, no envía', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      intents.failReads = true;
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      expect(server.log, isEmpty);
      expect(sync.snapshot.pause, SyncPause.localStorage);
      expect(await stateOf(store, id), OperationState.onDevice);

      intents.failReads = false;
      await sync.syncNow();
      expect(await stateOf(store, id), OperationState.confirmed);
    });

    test('si no se puede anotar el envío, no envía', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      intents.failWrites = true;
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      // Se consulta, pero sin anotación durable no sale ningún envío.
      expect(server.posts, isEmpty);
      expect(sync.snapshot.pause, SyncPause.localStorage);
      expect(await stateOf(store, id), OperationState.onDevice);
    });

    test('con la bitácora ilegible, toda operación anterior se consulta '
        'antes de enviarse', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      intents.entries[pendingIntentEntry(
            kind: syncLedgerKind,
            accountId: account,
          )] =
          'esto no es una bitácora';
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      expect(server.log, ['GET $id', 'POST $id']);
      expect(await stateOf(store, id), OperationState.confirmed);
    });

    test('una captura sin fecha efectiva no se envía incompleta ni detiene a '
        'las demás', () async {
      final store = await phone.open(account, ranch);
      final incomplete = await capture(store, effectiveDate: null);
      final complete = await capture(store);
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      expect(server.posts, [complete]);
      expect(recordOf(sync, incomplete).hold, SyncHold.incomplete);
      expect(recordOf(sync, incomplete).canRetry, isFalse);
      expect(await stateOf(store, incomplete), OperationState.onDevice);
    });

    test('un acceso sin secciones de captura no ve la cola', () async {
      final store = await phone.phone.factory().open(account);
      bindDraftAccess(
        store,
        ranch,
        allows: (_) => false,
        queueMaintenance: syncQueueMaintenance,
      );
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;

      expect(sync.snapshot.pause, SyncPause.queueNotVisible);
      expect(sync.snapshot.records, isEmpty);
      expect(server.log, isEmpty);
    });

    test('la autorización del adaptador solo admite guardar acuses', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      holder.store = store;
      await engine().whenIdle;
      expect(await stateOf(store, id), OperationState.confirmed);

      // La purga de confirmadas sigue negada: esta entrega no borra nada.
      await expectLater(
        store.queue.purgeConfirmed(ranch),
        throwsA(isA<Exception>()),
      );
      expect(await stateOf(store, id), OperationState.confirmed);
    });
  });

  group('protecciones que pidió la revisión independiente', () {
    test('una operación en duda oculta por un permiso retirado conserva su '
        'anotación y se consulta cuando el permiso vuelve', () async {
      final store = await phone.open(account, ranch);
      final birth = await capture(
        store,
        kind: 'BIRTH_CREATE',
        payload: const {'crias': 1},
      );
      server.deliveries[birth] = [FakeDelivery.applyAndLoseAnswer];
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;
      expect(intents.entries.values.single, contains(birth));

      // Acceso nuevo sin la sección de partos, pero con pesos: la cola ya
      // no entrega el parto.
      holder.store = null;
      await store.close();
      final partial = await phone.open(
        account,
        ranch,
        allows: (permission) => permission.section == 'weights',
      );
      final weight = await capture(partial);
      holder.store = partial;
      await sync.whenIdle;
      expect(sync.snapshot.records.map((r) => r.operationId), [weight]);
      expect(server.log.where((entry) => entry.contains(birth)), [
        'GET $birth',
        'POST $birth',
      ]);
      // La anotación del parto sigue en el teléfono.
      expect(intents.entries.values.single, contains(birth));

      // Vuelve el permiso: se consulta su acuse y no se reenvía.
      final full = await activate(sync);
      expect(server.log.where((entry) => entry.contains(birth)), [
        'GET $birth',
        'POST $birth',
        'GET $birth',
      ]);
      expect(await stateOf(full, birth), OperationState.confirmed);
      expect(server.applied[birth], 1);
    });

    test('si la anotación del envío no llegó a guardarse antes del cierre, '
        'el primer envío del proceso nuevo se consulta igual', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      server.gate = Completer<void>();
      final started = Completer<String>();
      server.onDeliveryStarted = started.complete;
      holder.store = store;
      final first = engine();
      await started.future;
      shutDown(first);
      holder.store = null;
      await store.close();
      server
        ..gate = null
        ..onDeliveryStarted = null;
      // El proceso murió antes de que el almacén seguro volcara a disco.
      intents.entries.clear();

      final stores = StoreHolder();
      final reopened = await phone.open(account, ranch);
      stores.store = reopened;
      final second = engine(stores: stores);
      await second.whenIdle;

      expect(server.log, ['GET $id', 'POST $id', 'GET $id']);
      expect(server.applied[id], 1);
      expect(await stateOf(reopened, id), OperationState.confirmed);
      await reopened.close();
    });

    test('solo el primer envío de cada proceso lleva consulta previa; los '
        'siguientes salen directo', () async {
      final store = await phone.open(account, ranch);
      final ids = [for (var i = 0; i < 3; i++) await capture(store)];
      holder.store = store;
      await engine().whenIdle;

      expect(server.log, [
        'GET ${ids[0]}',
        'POST ${ids[0]}',
        'POST ${ids[1]}',
        'POST ${ids[2]}',
      ]);
    });

    test('reintentar a mano otro registro no deja salir sin consulta al que '
        'iba en vuelo cuando la app se cerró', () async {
      final store = await phone.open(account, ranch);
      final refused = await capture(store);
      final flying = await capture(store);
      server.deliveries[refused] = [
        FakeDelivery.refuseOperation,
        FakeDelivery.refuseOperation,
      ];
      server.deliveries[flying] = [FakeDelivery.applyAndLoseAnswer];
      holder.store = store;
      final first = engine();
      await first.whenIdle;
      expect(server.applied[flying], 1);
      shutDown(first);
      holder.store = null;
      await store.close();

      // La anotación del que iba en vuelo no llegó al disco; la del
      // rechazado sí.
      final entry = pendingIntentEntry(
        kind: syncLedgerKind,
        accountId: account,
      );
      final saved = jsonDecode(intents.entries[entry]!) as Map<String, Object?>;
      (saved['ops']! as Map<String, Object?>).remove(flying);
      intents.entries[entry] = jsonEncode(saved);

      // El proceso nuevo arranca sin red.
      final stores = StoreHolder();
      final reopened = await phone.open(account, ranch);
      server.lookups.add(FakeLookup.unavailable);
      stores.store = reopened;
      final second = engine(stores: stores);
      await second.whenIdle;
      expect(server.log.last, 'GET $flying');
      server.log.clear();

      // Vuelve la red y la persona reintenta el rechazado.
      await second.retryRecord(refused);

      // El que iba en vuelo se consulta de todos modos y no se reenvía.
      expect(server.log, ['GET $refused', 'POST $refused', 'GET $flying']);
      expect(await stateOf(reopened, flying), OperationState.confirmed);
      expect(server.applied[flying], 1);
      await reopened.close();
    });

    test('si el acuse encontrado no se pudo guardar, la siguiente pasada '
        'vuelve a consultar antes de enviar', () async {
      var unlocked = true;
      final store = await phone.open(account, ranch, current: () => unlocked);
      final id = await capture(store);
      // El servidor ya tenía la operación (envío de un proceso anterior
      // cuya anotación se perdió).
      await server.deliver(id, const {'contenido': 'del proceso anterior'});
      server.log.clear();
      final transport = _HookTransport(
        server,
        afterLookup: () => unlocked = false,
      );
      holder.store = store;
      final sync = engine(transport: () => transport);
      await sync.whenIdle;

      // Se consultó, había acuse, y guardarlo falló.
      expect(server.log, ['GET $id']);
      expect(sync.snapshot.pause, SyncPause.localStorage);

      transport.afterLookup = null;
      final reopened = await activate(sync);
      expect(server.log, ['GET $id', 'GET $id']);
      expect(await stateOf(reopened, id), OperationState.confirmed);
    });

    test(
      'un «Reintentar» que la pasada no alcanzó a atender sigue pedido',
      () async {
        final store = await phone.open(account, ranch);
        final refused = await capture(store);
        server.deliveries[refused] = [FakeDelivery.refuseOperation];
        holder.store = store;
        final sync = engine();
        await sync.whenIdle;
        server.log.clear();

        // La pasada manual no llega al registro: la bitácora no se pudo leer.
        intents.failReads = true;
        await sync.retryRecord(refused);
        expect(server.log, isEmpty);

        // La siguiente pasada manual lo atiende sin volver a pedirlo.
        intents.failReads = false;
        await sync.syncNow();
        expect(server.log, ['GET $refused', 'POST $refused']);
        expect(await stateOf(store, refused), OperationState.confirmed);
      },
    );

    test(
      'un 401 al consultar el acuse también usa la renovación única',
      () async {
        final store = await phone.open(account, ranch);
        final id = await capture(store);
        server.deliveries[id] = [FakeDelivery.applyAndLoseAnswer];
        var renewals = 0;
        holder.store = store;
        final sync = engine(
          renewAccess: () async {
            renewals++;
            return true;
          },
        );
        await sync.whenIdle;
        server.lookups.add(FakeLookup.accessRequired);
        clock = clock.add(const Duration(seconds: 5));
        timers.single.fire();
        await sync.whenIdle;

        expect(renewals, 1);
        expect(server.posts, [id]);
        expect(server.gets, [id, id, id]);
        expect(await stateOf(store, id), OperationState.confirmed);
      },
    );

    test(
      'un 401 al consultar sin renovación detiene todo y no reenvía',
      () async {
        final store = await phone.open(account, ranch);
        final id = await capture(store);
        server.deliveries[id] = [FakeDelivery.applyAndLoseAnswer];
        holder.store = store;
        final sync = engine();
        await sync.whenIdle;
        server.lookups.add(FakeLookup.accessRequired);
        timers.single.fire();
        await sync.whenIdle;

        expect(sync.snapshot.pause, SyncPause.accessRequired);
        expect(timers.active, isEmpty);
        expect(server.posts, [id]);
        expect(await stateOf(store, id), OperationState.onDevice);
      },
    );

    test('lo confirmado justo cuando cambia el rancho no aparece en el '
        'rancho nuevo', () async {
      final gated = _GatedIntents(intents);
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      holder.store = store;
      final sync = engine(attempts: gated);
      // El acuse ya se guardó y falta retirar la anotación.
      await gated.deleteStarted.future;

      holder.store = null;
      await store.close();
      final other = await phone.open(account, otherRanch);
      holder.store = other;
      gated.deleteGate.complete();
      await sync.whenIdle;

      expect(sync.snapshot.scope, (accountId: account, ranchId: otherRanch));
      expect(sync.snapshot.records, isEmpty);
      expect(server.applied[id], 1);
    });

    test('la espera que pide el servidor se respeta aunque la app se '
        'desbloquee; «Sincronizar ahora» sí lo intenta', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      server.deliveries[id] = [FakeDelivery.rateLimited];
      server.retryAfter = const Duration(seconds: 120);
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;
      expect(server.log, ['GET $id', 'POST $id']);

      // Bloqueo y desbloqueo a los 60 segundos: no se usa la red.
      clock = clock.add(const Duration(seconds: 60));
      final reopened = await activate(sync);
      expect(server.log, ['GET $id', 'POST $id']);
      expect(sync.snapshot.phase, SyncPhase.waiting);
      expect(sync.snapshot.pause, SyncPause.unavailable);
      expect(timers.single.delay, const Duration(seconds: 60));
      expect(sync.snapshot.nextRetryAt, now.add(const Duration(seconds: 120)));

      // A mano la persona puede intentarlo.
      await sync.syncNow();
      expect(server.log, ['GET $id', 'POST $id', 'GET $id', 'POST $id']);
      expect(await stateOf(reopened, id), OperationState.confirmed);
    });

    test('la espera que pide el servidor tampoco se pierde al cambiar de '
        'rancho', () async {
      final first = await phone.open(account, ranch);
      final inFirst = await capture(first);
      await first.close();
      final second = await phone.open(account, otherRanch);
      final inSecond = await capture(second, ranchId: otherRanch);
      await second.close();
      server.deliveries[inFirst] = [FakeDelivery.rateLimited];
      server.retryAfter = const Duration(seconds: 120);
      final sync = engine();
      await activate(sync);
      expect(server.log, ['GET $inFirst', 'POST $inFirst']);

      final other = await activate(sync, ranchId: otherRanch);
      expect(server.log, ['GET $inFirst', 'POST $inFirst']);
      expect(sync.snapshot.phase, SyncPhase.waiting);
      expect(sync.snapshot.records.map((r) => r.operationId), [inSecond]);
      expect(
        await stateOf(other, inSecond, ranchId: otherRanch),
        OperationState.onDevice,
      );

      clock = clock.add(const Duration(seconds: 120));
      timers.single.fire();
      await sync.whenIdle;
      expect(
        await stateOf(other, inSecond, ranchId: otherRanch),
        OperationState.confirmed,
      );
    });

    test(
      'cumplida la espera del servidor, el reintento automático sigue',
      () async {
        final store = await phone.open(account, ranch);
        final id = await capture(store);
        server.deliveries[id] = [FakeDelivery.rateLimited];
        server.retryAfter = const Duration(seconds: 120);
        holder.store = store;
        final sync = engine();
        await sync.whenIdle;

        clock = clock.add(const Duration(seconds: 120));
        timers.single.fire();
        await sync.whenIdle;
        expect(await stateOf(store, id), OperationState.confirmed);
      },
    );

    test('un conflicto conserva su acuse: «Sincronizar ahora» no lo vuelve '
        'a consultar', () async {
      final store = await phone.open(account, ranch);
      final id = await capture(store);
      server.outcomes[id] = ApiReceiptStatus.conflict;
      holder.store = store;
      final sync = engine();
      await sync.whenIdle;
      server.log.clear();
      server.resolve(id, ApiReceiptStatus.confirmed);

      await sync.syncNow();
      expect(server.log, isEmpty);
      expect(await stateOf(store, id), OperationState.conflict);
    });

    test(
      'al reconsultar solo se aplican cambios del diagrama de estados',
      () async {
        final store = await phone.open(account, ranch);
        final id = await capture(store);
        server.outcomes[id] = ApiReceiptStatus.evidencePending;
        holder.store = store;
        final sync = engine();
        await sync.whenIdle;
        // Una evidencia pendiente solo puede confirmarse.
        server.resolve(id, ApiReceiptStatus.underReview);

        await sync.syncNow();
        expect(await stateOf(store, id), OperationState.evidencePending);
        expect(recordOf(sync, id).status, SyncRecordStatus.evidencePending);
      },
    );

    test('lo que ya salió se consulta antes de decidir si espera a otra '
        'operación', () async {
      final store = await phone.open(account, ranch);
      final parent = await capture(store, kind: 'BIRTH_CREATE');
      final child = await capture(store);
      server.outcomes[parent] = ApiReceiptStatus.underReview;
      server.deliveries[child] = [FakeDelivery.applyAndLoseAnswer];
      var dependent = false;
      holder.store = store;
      final sync = engine(
        antecedentsOf: (op) =>
            dependent && op.operationId == child ? [parent] : const [],
      );
      await sync.whenIdle;
      expect(await stateOf(store, child), OperationState.onDevice);

      // Ahora la operación en duda depende de una que sigue en revisión.
      dependent = true;
      clock = clock.add(const Duration(seconds: 5));
      timers.single.fire();
      await sync.whenIdle;

      expect(server.log.last, 'GET $child');
      expect(await stateOf(store, child), OperationState.confirmed);
    });
  });
}

/// Transporte que avisa después de cada consulta de acuse.
final class _HookTransport implements SyncTransport {
  _HookTransport(this._inner, {this.afterLookup});

  final SyncTransport _inner;
  void Function()? afterLookup;

  @override
  Future<SyncDeliveryResult> deliver(
    String operationId,
    Map<String, Object?> envelope,
  ) => _inner.deliver(operationId, envelope);

  @override
  Future<SyncLookup> lookup(String operationId) async {
    final result = await _inner.lookup(operationId);
    afterLookup?.call();
    return result;
  }
}

/// Almacén de intenciones que detiene el primer borrado hasta que la prueba
/// lo suelta.
final class _GatedIntents implements PendingIntentStore {
  _GatedIntents(this._inner);

  final PendingIntentStore _inner;
  final Completer<void> deleteStarted = Completer<void>();
  final Completer<void> deleteGate = Completer<void>();

  @override
  Future<String?> read(String entry) => _inner.read(entry);

  @override
  Future<void> write(String entry, String value) => _inner.write(entry, value);

  @override
  Future<void> delete(String entry) async {
    if (!deleteStarted.isCompleted) deleteStarted.complete();
    await deleteGate.future;
    await _inner.delete(entry);
  }
}

/// Aviso de una comprobación de conexión.
final class _Checks extends ChangeNotifier {
  void announce() => notifyListeners();
}

/// Transporte que cuenta cuántos envíos hay en curso a la vez.
final class _CountingTransport implements SyncTransport {
  _CountingTransport(this._inner, this._onStart, this._onEnd);

  final SyncTransport _inner;
  final void Function() _onStart;
  final void Function() _onEnd;

  @override
  Future<SyncDeliveryResult> deliver(
    String operationId,
    Map<String, Object?> envelope,
  ) async {
    _onStart();
    try {
      await Future<void>.delayed(Duration.zero);
      return await _inner.deliver(operationId, envelope);
    } finally {
      _onEnd();
    }
  }

  @override
  Future<SyncLookup> lookup(String operationId) => _inner.lookup(operationId);
}

/// Transporte que responde un resultado fijo a ciertos envíos.
final class _ScriptedTransport implements SyncTransport {
  _ScriptedTransport(this._inner, this._results);

  final FakeSyncServer _inner;
  final Map<String, SyncDeliveryResult> _results;

  @override
  Future<SyncDeliveryResult> deliver(
    String operationId,
    Map<String, Object?> envelope,
  ) async =>
      _results[operationId] ?? await _inner.deliver(operationId, envelope);

  @override
  Future<SyncLookup> lookup(String operationId) => _inner.lookup(operationId);
}
