// Cierre y cambio voluntario de sesión (MOB-022) sobre la sesión, la
// protección local y el almacenamiento reales (SQLite sin cifrado, como el
// resto de las pruebas del equipo). Reglas de negocio 2.5 y 4.3, ADR-004 y
// escenario A-22.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/session/session_navigation_coordinator.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/session_exit/local_pending_work.dart';
import 'package:ovimobile/session_exit/session_exit_controller.dart';
import 'package:ovimobile/session_exit/session_exit_ports.dart';
import 'package:ovimobile/session_exit/session_exit_records.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/draft_sections.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/storage/storage_admission.dart';
import 'package:sqflite_sqlcipher/sqlite_api.dart';

import '../support/download_storage_fixture.dart' as fixture;
import '../support/fixtures.dart';
import '../support/session_exit_fakes.dart';
import '../support/storage_fakes.dart';

const accountA = Account(id: 'cuenta-ficticia-a', name: 'Persona Ficticia A');
const accountB = Account(id: 'cuenta-ficticia-b', name: 'Persona Ficticia B');
const tokenA = 'renovacion-ficticia-a';
const tokenB = 'renovacion-ficticia-b';
const _device = 'dispositivo-ficticio-1';
const _grantId = 'autorizacion-ficticia-1';

/// Autorización offline ficticia: consulta y captura en todas las secciones
/// de la cola, en cada rancho de la cuenta.
OfflineAuthorizationMetadata _grant(
  OfflineIdentity identity,
  Iterable<String> ranchIds, {
  Set<String>? sections,
}) {
  sections ??= draftSections.values.toSet();
  final reference = DateTime.utc(2026, 12, 1);
  return OfflineAuthorizationMetadata(
    authorization: OfflineAuthorization(
      id: _grantId,
      identity: identity,
      serverReferenceAt: reference,
      expiresAt: reference.add(const Duration(days: 7)),
      permissions: {
        for (final ranchId in ranchIds)
          for (final section in sections)
            for (final capability in OfflineCapability.values)
              (ranchId: ranchId, section: section, capability: capability),
      },
    ),
    referenceReading: const MonotonicReading(Duration.zero, 'prueba'),
  );
}

final class _Clock implements MonotonicClock {
  const _Clock();

  @override
  MonotonicReading read() => const MonotonicReading(Duration.zero, 'prueba');
}

final class _Unlock implements LocalUnlockProvider {
  const _Unlock();

  @override
  bool get isAvailable => true;

  @override
  Future<LocalUnlockResult> unlock() async => LocalUnlockResult.unlocked;
}

/// El teléfono de prueba con todo lo que interviene en un cierre.
final class _Phone {
  _Phone(this.phone, this.exitStore, {this.sections, this.open});

  final FakePhone phone;
  final MemoryExitStore exitStore;
  final Set<String>? sections;
  final LocalStoreOpenFn? open;

  final session = SessionController();
  final credentials = FakeCredentials({
    accountA.id: tokenA,
    accountB.id: tokenB,
  });
  final revoker = FakeRevoker();
  final participant = FakeParticipant();
  var tracesCleared = 0;
  DateTime now = DateTime.utc(2026, 12, 1, 12);

  late final SessionNavigationCoordinator navigation =
      SessionNavigationCoordinator(
        session,
        SessionNavigationDependencies(
          deviceId: _device,
          clock: const _Clock(),
          unlockProvider: const _Unlock(),
          membershipAllows: (_, _) => true,
          readAuthorization: (identity) async {
            final state = session.state;
            if (state is! ActiveSession) return null;
            return _grant(
              identity,
              state.memberships.map((membership) => membership.ranch.id),
              sections: sections,
            );
          },
        ),
      );

  late final LocalStoreController localStore = LocalStoreController(
    access: navigation,
    openStore: open ?? phone.factory().open,
  );

  late final SessionExitController exit = SessionExitController(
    session: session,
    navigation: navigation,
    localStore: localStore,
    dependencies: SessionExitDependencies(
      credentials: credentials,
      revoker: revoker,
      store: exitStore,
      participants: [participant],
      clearTraces: () => tracesCleared++,
      clock: () => now,
    ),
  );

  /// Inicia sesión, desbloquea y espera a que abra la base de la cuenta.
  Future<LocalStore> signIn(
    Account account, {
    List<Ranch> ranches = const [ranchOne],
  }) async {
    // El controlador de cierre escucha desde antes del primer inicio.
    exit;
    localStore;
    session.establish(
      account: account,
      memberships: [for (final ranch in ranches) membership(ranch)],
      activeRanchId: ranches.first.id,
    );
    await pumpEventQueue();
    await navigation.protection.unlock();
    await localStore.idle;
    return localStore.requireStore();
  }

  Future<void> dispose() async {
    exit.dispose();
    localStore.dispose();
    await localStore.idle;
    navigation.dispose();
    session.dispose();
  }
}

/// Espera una condición que depende de E/S real de SQLite.
Future<void> until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('La condición no se cumplió.');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

OperationCapture _capture({String? ranchId, Map<String, Object?>? payload}) =>
    fakeOperation(
      ranchId: ranchId ?? ranchOne.id,
      deviceId: _device,
      authorizationRef: _grantId,
      payload: payload,
    );

Draft _draft(String id) => Draft(
  draftId: id,
  ranchId: ranchOne.id,
  kind: 'BIRTH_CREATE',
  payload: const {'nota': 'dato ficticio'},
);

/// Abre bases cuyo cierre el adaptador no puede confirmar.
final class _UncertainCloseOpener implements LocalDatabaseOpener {
  _UncertainCloseOpener(this._delegate);

  final LocalDatabaseOpener _delegate;

  @override
  Future<String> databaseDirectory() => _delegate.databaseDirectory();

  @override
  Future<bool> exists(String path) => _delegate.exists(path);

  @override
  Future<Database> open(String path, String key) async =>
      _UncertainCloseDatabase(await _delegate.open(path, key));
}

final class _UncertainCloseDatabase implements Database {
  _UncertainCloseDatabase(this.database);

  @override
  final Database database;

  @override
  bool get isOpen => database.isOpen;

  @override
  Future<void> close() async {
    await database.close();
    throw StateError('detalle privado del adaptador');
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
  }) => database.query(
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

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) => database.transaction(action, exclusive: exclusive);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakePhone storage;
  late MemoryExitStore exitStore;
  late _Phone phone;

  /// Otra ejecución de la aplicación en el mismo teléfono.
  Future<_Phone> restart({Set<String>? sections}) async {
    await phone.dispose();
    return phone = _Phone(storage, exitStore, sections: sections);
  }

  /// Lee la base de [account] sin pasar por la sesión.
  Future<List<Map<String, Object?>>> rawRows(
    Account account,
    String table,
  ) async {
    final db = await storage.rawOpen(storage.pathOf(account.id));
    try {
      return await db.query(table);
    } finally {
      await db.close();
    }
  }

  setUp(() async {
    storage = await FakePhone.create();
    exitStore = MemoryExitStore();
    phone = _Phone(storage, exitStore);
  });

  tearDown(() async {
    await phone.dispose();
    await storage.dispose();
  });

  group('cerrar sesión', () {
    test(
      'sin pendientes: cierra, revoca y no deja constancia de trabajo',
      () async {
        final store = await phone.signIn(accountA);

        final review = await phone.exit.review();
        expect(review!.work.total, 0);
        expect(review.work.isCertainlyEmpty, isTrue);
        expect(review.consultCopyAvailable, isFalse);

        await phone.exit.signOut();

        expect(phone.session.state, isA<NoSession>());
        expect(phone.localStore.store, isNull);
        expect(store.isClosed, isTrue);
        final outcome = phone.exit.outcome!;
        expect(outcome.work.isCertainlyEmpty, isTrue);
        expect(outcome.remote, RemoteExit.confirmed);
        expect(outcome.storageClosed, isTrue);
        expect(phone.revoker.revoked, [tokenA]);
        expect(phone.credentials.tokens.containsKey(accountA.id), isFalse);
        expect(exitStore.entries, isEmpty);
        expect(phone.exit.deviceWork, isNull);
        expect(phone.exit.pendingRemoteClosures, 0);
        expect(phone.exit.isClosing, isFalse);
      },
    );

    test('con pendientes: los cuenta, no borra nada y la constancia no '
        'tiene contenido', () async {
      // Una captura que el servidor ya recibió y quedó en conflicto.
      final seed = await storage.factory().open(accountA.id);
      bindDraftAccess(seed, ranchOne.id, queueMaintenance: (_, _, _) => true);
      final conflictId = await enqueueTestOperation(
        seed.queue,
        fakeOperation(),
      );
      await seed.queue.recordReceipt(
        ranchOne.id,
        OperationReceipt(
          operationId: conflictId,
          status: ReceiptStatus.conflict,
          receivedAt: DateTime.utc(2026, 11, 30),
          errorCode: 'VERSION_CONFLICT',
          errorMessage: 'Mensaje ficticio.',
        ),
      );
      await seed.close();

      final store = await phone.signIn(accountA);
      final first = await enqueueTestOperation(store.queue, _capture());
      final second = await enqueueTestOperation(store.queue, _capture());
      await store.drafts.save(_draft('borrador-a'));
      final keyEntry = AccountStorageNames.forAccount(accountA.id).keyEntry;
      final key = storage.keys.entries[keyEntry];

      final review = await phone.exit.review();
      expect(review!.work.unsent, 2);
      expect(review.work.open, 1);
      expect(review.work.drafts, 1);
      expect(review.work.complete, isTrue);

      await phone.exit.signOut();

      // Tener pendientes no impide cerrar.
      expect(phone.session.state, isA<NoSession>());
      expect(phone.exit.outcome!.work.total, 4);
      expect(phone.exit.outcome!.remote, RemoteExit.confirmed);

      // Nada se borró: operaciones, acuse, borrador y clave siguen ahí.
      final operations = await rawRows(accountA, 'operations');
      expect(
        operations.map((row) => row['operation_id']),
        unorderedEquals([conflictId, first, second]),
      );
      expect(await rawRows(accountA, 'receipts'), hasLength(1));
      expect(await rawRows(accountA, 'drafts'), hasLength(1));
      expect(storage.keys.entries[keyEntry], key);

      // La constancia dice que hay trabajo, y nada más.
      expect(phone.exit.deviceWork, RetainedWork.some);
      final entry = SessionExitRecords.workEntry(accountA.id);
      expect(exitStore.entries.keys, [entry]);
      final stored = '$entry ${exitStore.entries[entry]}';
      for (final secret in [
        accountA.id,
        accountA.name,
        ranchOne.id,
        ranchOne.name,
        first,
        second,
        conflictId,
        tokenA,
      ]) {
        expect(stored, isNot(contains(secret)));
      }
      expect(
        (jsonDecode(exitStore.entries[entry]!) as Map<String, Object?>).keys,
        unorderedEquals(['v', 'state', 'at']),
      );
    });

    test('con varios ranchos solo cuenta el activo y lo dice', () async {
      final store = await phone.signIn(accountA, ranches: [ranchOne, ranchTwo]);
      await enqueueTestOperation(store.queue, _capture());

      final review = await phone.exit.review();
      expect(review!.work.unsent, 1);
      expect(review.work.complete, isFalse);

      await phone.exit.signOut();
      expect(phone.exit.outcome!.work.isCertainlyEmpty, isFalse);
      expect(phone.exit.deviceWork, RetainedWork.some);
    });

    test('si el acceso no deja consultar una sección, el conteo queda '
        'incompleto y la constancia no se retira', () async {
      phone = await restart(sections: {'weights'});
      await phone.signIn(accountA);

      final review = await phone.exit.review();
      expect(review!.work.total, 0);
      expect(review.work.complete, isFalse);

      await phone.exit.signOut();
      expect(phone.exit.deviceWork, RetainedWork.possible);
    });

    test('suma lo que cuentan otros módulos y tolera al que falla', () async {
      final store = await phone.signIn(accountA);
      await enqueueTestOperation(store.queue, _capture());
      phone.participant.work = const PendingWork(unsent: 2, drafts: 1);

      var review = await phone.exit.review();
      expect(review!.work.unsent, 3);
      expect(review.work.drafts, 1);
      expect(review.work.complete, isTrue);
      expect(phone.participant.counted.last, (
        accountId: accountA.id,
        activeRanchId: ranchOne.id,
        ranchCount: 1,
      ));

      phone.participant.fail = true;
      review = await phone.exit.review();
      expect(review!.work.unsent, 1);
      expect(review.work.complete, isFalse);
    });

    test('sin sesión no hay nada que revisar ni que cerrar', () async {
      phone.exit;
      expect(await phone.exit.review(), isNull);
      await phone.exit.signOut();
      expect(phone.exit.outcome, isNull);
      expect(phone.revoker.revoked, isEmpty);
      expect(phone.credentials.surrendered, isEmpty);
    });

    test('dos toques seguidos cierran una sola vez', () async {
      await phone.signIn(accountA);
      final first = phone.exit.signOut();
      final second = phone.exit.signOut();
      await Future.wait([first, second]);
      expect(phone.revoker.revoked, [tokenA]);
      expect(phone.credentials.surrendered, [accountA.id]);
    });
  });

  group('cambio de cuenta en el mismo teléfono (A-22)', () {
    test('A → B → A: B no ve ni encuentra nada de A y A recupera lo suyo '
        'intacto', () async {
      final storeA = await phone.signIn(accountA);
      final a1 = await enqueueTestOperation(storeA.queue, _capture());
      final a2 = await enqueueTestOperation(
        storeA.queue,
        _capture(payload: const {'peso_kg': 38.0, 'nota': 'de A'}),
      );
      await storeA.drafts.save(_draft('borrador-a'));
      await phone.exit.signOut();
      expect(phone.revoker.revoked, [tokenA]);

      // B entra en el mismo teléfono y en el mismo rancho.
      final storeB = await phone.signIn(accountB);
      expect(storeB.accountId, accountB.id);
      expect(await storeB.queue.pending(ranchOne.id), isEmpty);
      expect(await storeB.queue.pendingCountsByRanch(), isEmpty);
      expect(await storeB.queue.find(ranchOne.id, a1), isNull);
      expect(await storeB.queue.receipt(ranchOne.id, a1), isNull);
      expect(await storeB.drafts.list(ranchOne.id), isEmpty);
      expect(await storeB.drafts.find(ranchOne.id, 'borrador-a'), isNull);
      // Lo que B ve antes de cerrar es solo lo suyo.
      expect((await phone.exit.review())!.work.total, 0);
      // La apertura de A que alguien hubiera conservado ya no responde.
      expect(storeA.isClosed, isTrue);
      await expectLater(
        storeA.queue.pending(ranchOne.id),
        throwsA(isA<LocalAccessDenied>()),
      );
      await expectLater(
        storeA.queue.recordReceipt(
          ranchOne.id,
          OperationReceipt(
            operationId: a1,
            status: ReceiptStatus.confirmed,
            receivedAt: DateTime.utc(2026, 12, 1),
          ),
        ),
        throwsA(isA<LocalAccessDenied>()),
      );
      // Mientras B está en sesión no se anuncia nada de la cuenta anterior.
      expect(phone.exit.outcome, isNull);

      final b1 = await enqueueTestOperation(storeB.queue, _capture());
      expect((await phone.exit.review())!.work.unsent, 1);
      await phone.exit.signOut();
      // Cada cierre revocó la sesión de su propia cuenta y nada más.
      expect(phone.revoker.revoked, [tokenA, tokenB]);
      expect(phone.credentials.surrendered, [accountA.id, accountB.id]);

      // A vuelve: lo suyo está intacto y lo de B no aparece.
      final again = await phone.signIn(accountA);
      final pending = await again.queue.pending(ranchOne.id);
      expect(pending.map((operation) => operation.operationId), [a1, a2]);
      expect(pending.every((o) => o.state == OperationState.onDevice), isTrue);
      expect(pending.last.payload, {'peso_kg': 38.0, 'nota': 'de A'});
      expect(await again.queue.find(ranchOne.id, b1), isNull);
      expect((await again.drafts.find(ranchOne.id, 'borrador-a'))!.payload, {
        'nota': 'dato ficticio',
      });
      final review = await phone.exit.review();
      expect(review!.work.unsent, 2);
      expect(review.work.drafts, 1);
    });

    test('no queda estado de A en memoria tras el cambio', () async {
      final storeA = await phone.signIn(accountA);
      await enqueueTestOperation(storeA.queue, _capture());
      await phone.exit.review();
      await phone.exit.signOut();

      // Los módulos soltaron lo de A y se limpiaron los rastros.
      expect(phone.participant.released, [accountA.id]);
      expect(phone.tracesCleared, 1);
      expect(phone.localStore.store, isNull);
      expect(phone.localStore.state, isA<LocalStoreClosed>());
      expect(storeA.isClosed, isTrue);
      expect(await phone.exit.review(), isNull);

      // B entra, se bloquea y cierra sin poder contar: no hereda el conteo
      // que A vio antes de salir.
      await phone.signIn(accountB);
      expect(phone.exit.outcome, isNull);
      phone.navigation.protection.lock();
      await phone.localStore.idle;
      await phone.exit.signOut();
      expect(phone.exit.outcome!.work.total, 0);
      expect(phone.participant.released, [accountA.id, accountB.id]);
      expect(phone.tracesCleared, 2);
    });

    test('una entrada directa de otra cuenta también limpia y deja '
        'constancia', () async {
      final storeA = await phone.signIn(accountA);
      await enqueueTestOperation(storeA.queue, _capture());

      // Otra cuenta entra sin pasar por «Cerrar sesión».
      final storeB = await phone.signIn(accountB);
      await pumpEventQueue();

      expect(phone.participant.released, [accountA.id]);
      expect(phone.tracesCleared, 1);
      expect(storeA.isClosed, isTrue);
      expect(await storeB.queue.pending(ranchOne.id), isEmpty);
      // No hubo ocasión de contar: «pudo dejar algo».
      expect(exitStore.entries.keys, [
        SessionExitRecords.workEntry(accountA.id),
      ]);
      expect(phone.exit.deviceWork, RetainedWork.possible);
      // ADR-004: las credenciales de A tampoco se quedan en el cliente y su
      // sesión se revoca; las de B no se tocan.
      expect(phone.credentials.surrendered, [accountA.id]);
      expect(phone.credentials.tokens, {accountB.id: tokenB});
      expect(phone.revoker.revoked, [tokenA]);
      expect(phone.session.state, isA<ActiveSession>());
    });

    test('si otro módulo retira la sesión sin que entre otra cuenta, las '
        'credenciales no se tocan', () async {
      await phone.signIn(accountA);
      phone.session.clear();
      await pumpEventQueue();
      await phone.localStore.idle;

      expect(phone.participant.released, [accountA.id]);
      expect(phone.exit.deviceWork, RetainedWork.possible);
      expect(phone.credentials.surrendered, isEmpty);
      expect(phone.revoker.revoked, isEmpty);
      expect(exitStore.named('creds_'), isEmpty);
    });

    test(
      'una salida sin conteo no rebaja la constancia que ya había',
      () async {
        final store = await phone.signIn(accountA);
        await enqueueTestOperation(store.queue, _capture());
        await phone.exit.signOut();
        expect(phone.exit.deviceWork, RetainedWork.some);

        await phone.signIn(accountA);
        phone.session.clear();
        await pumpEventQueue();
        await phone.localStore.idle;
        expect(phone.exit.deviceWork, RetainedWork.some);
      },
    );

    test('cambiar de rancho no es salir de la cuenta', () async {
      await phone.signIn(accountA, ranches: [ranchOne, ranchTwo]);
      expect(phone.session.selectRanch(ranchTwo.id), isTrue);
      await pumpEventQueue();
      expect(phone.participant.released, isEmpty);
      expect(phone.tracesCleared, 0);
      expect(exitStore.entries, isEmpty);
    });

    test(
      'cuando la cuenta vuelve y sale sin nada, la constancia se retira',
      () async {
        var store = await phone.signIn(accountA);
        await enqueueTestOperation(store.queue, _capture());
        await phone.exit.signOut();
        expect(phone.exit.deviceWork, RetainedWork.some);

        // Otra ejecución: la constancia sobrevive al cierre de la aplicación.
        phone = await restart();
        phone.exit;
        await pumpEventQueue();
        expect(phone.exit.outcome, isNull);
        expect(phone.exit.deviceWork, RetainedWork.some);

        // La sincronización (otro issue) confirma y purga; aquí se simula.
        final sync = await storage.factory().open(accountA.id);
        bindDraftAccess(sync, ranchOne.id, queueMaintenance: (_, _, _) => true);
        final operation = (await sync.queue.pending(ranchOne.id)).single;
        await sync.queue.recordReceipt(
          ranchOne.id,
          OperationReceipt(
            operationId: operation.operationId,
            status: ReceiptStatus.confirmed,
            receivedAt: DateTime.utc(2026, 12, 1),
          ),
        );
        await sync.close();

        store = await phone.signIn(accountA);
        expect((await phone.exit.review())!.work.isCertainlyEmpty, isTrue);
        await phone.exit.signOut();
        expect(phone.exit.deviceWork, isNull);
        expect(exitStore.named('work_'), isEmpty);
      },
    );
  });

  group('cierre a media escritura o a media entrega', () {
    test('el cierre local no espera, pero la base no se cierra a media '
        'escritura', () async {
      final store = await phone.signIn(accountA);
      final kept = await enqueueTestOperation(store.queue, _capture());
      // Trabajo ya admitido por el almacenamiento cuando se cierra sesión.
      final gate = Completer<void>();
      final working = store.runWithAccess(() => gate.future);
      unawaited(working.then((_) {}, onError: (Object _) {}));

      final closing = phone.exit.signOut();
      await until(() => phone.session.state is NoSession);
      // Nadie ve ya la base de A…
      expect(phone.localStore.store, isNull);
      await expectLater(
        store.queue.pending(ranchOne.id),
        throwsA(isA<LocalAccessDenied>()),
      );
      // …pero sigue abierta hasta que termina lo admitido.
      expect(store.isClosed, isFalse);

      gate.complete();
      await closing;
      expect(store.isClosed, isTrue);
      expect(phone.exit.outcome!.storageClosed, isTrue);

      final again = await phone.signIn(accountA);
      expect((await again.queue.pending(ranchOne.id)).single.operationId, kept);
    });

    test('una captura que se guarda mientras se cierra queda completa o no '
        'queda, nunca a medias', () async {
      final store = await phone.signIn(accountA);
      final prepared = await store.queue.prepare(_capture());
      Object? writeError;
      final writing = store.queue
          .enqueue(prepared)
          .then<void>((_) {}, onError: (Object error) => writeError = error);

      await phone.exit.signOut();
      await writing;
      expect(store.isClosed, isTrue);
      // O se guardó (quizá avisando que el acceso cambió al terminar), o el
      // almacenamiento la negó antes de escribir.
      expect(
        writeError,
        anyOf(
          isNull,
          isA<LocalWriteCommittedButAccessRevoked>(),
          isA<LocalAccessDenied>(),
        ),
      );

      final again = await phone.signIn(accountA);
      final found = await again.queue.find(ranchOne.id, prepared.operationId);
      if (writeError is LocalAccessDenied) {
        expect(found, isNull);
        expect(await again.queue.pending(ranchOne.id), isEmpty);
      } else {
        expect(found!.state, OperationState.onDevice);
        expect(found.payload, fakeOperation().payload);
        expect(await again.queue.pendingCount(ranchOne.id), 1);
      }
    });

    test('un acuse que llega después del cierre no se aplica; la operación '
        'conserva su identidad para consultarla al volver', () async {
      final storeA = await phone.signIn(accountA);
      final sent = await enqueueTestOperation(storeA.queue, _capture());

      // La entrega salió hacia el servidor; la respuesta aún no llega.
      final response = Completer<OperationReceipt>();
      Object? deliveryError;
      final delivery = response.future
          .then((receipt) => storeA.queue.recordReceipt(ranchOne.id, receipt))
          .then<void>((_) {}, onError: (Object error) => deliveryError = error);

      await phone.exit.signOut();
      expect(phone.participant.released, [accountA.id]);

      // B ya está en sesión cuando llega la respuesta de la entrega de A.
      final storeB = await phone.signIn(accountB);
      response.complete(
        OperationReceipt(
          operationId: sent,
          status: ReceiptStatus.confirmed,
          receivedAt: DateTime.utc(2026, 12, 1),
          resourceId: 'recurso-ficticio-1',
          resourceVersion: 1,
        ),
      );
      await delivery;
      expect(deliveryError, isA<LocalAccessDenied>());
      // B no puede ver, enviar ni resolver la operación de A.
      expect(await storeB.queue.find(ranchOne.id, sent), isNull);
      expect(await storeB.queue.receipt(ranchOne.id, sent), isNull);
      expect(await storeB.queue.pending(ranchOne.id), isEmpty);
      await expectLater(
        storeB.queue.recordReceipt(
          ranchOne.id,
          OperationReceipt(
            operationId: sent,
            status: ReceiptStatus.confirmed,
            receivedAt: DateTime.utc(2026, 12, 1),
          ),
        ),
        throwsA(anyOf(isA<LocalAccessDenied>(), isA<LocalRecordNotFound>())),
      );
      await phone.exit.signOut();

      // A vuelve: la operación sigue en duda con el mismo identificador, sin
      // acuse y sin duplicarse. Quien sincroniza consulta su acuse antes de
      // reenviar (ADR-005).
      final again = await phone.signIn(accountA);
      final pending = await again.queue.pending(ranchOne.id);
      expect(pending.single.operationId, sent);
      expect(pending.single.state, OperationState.onDevice);
      expect(await again.queue.receipt(ranchOne.id, sent), isNull);
    });
  });

  test('la entrega real de la cola deja de escribir al cerrar sesión, no usa '
      'la sesión de otra cuenta y al volver consulta el acuse antes de '
      'reenviar (ADR-005)', () async {
    const accessA = 'acceso-ficticio-a';
    const accessB = 'acceso-ficticio-b';
    final storeA = await phone.signIn(accountA);
    final sent = await enqueueTestOperation(storeA.queue, _capture());

    String? accountInSession() => switch (phone.session.state) {
      ActiveSession(:final account) => account.id,
      NoSession() => null,
    };
    final posted = Completer<void>();
    final respond = Completer<void>();
    final requests = <({String method, String path, String? authorization})>[];
    var posts = 0;
    var lookups = 0;
    http.Response reply(Object? data, int status, [Object? receipt]) =>
        http.Response(
          jsonEncode({
            'success': true,
            'data': data,
            'meta': {'request_id': 'req-prueba', 'receipt': ?receipt},
          }),
          status,
          headers: {'x-request-id': 'req-prueba'},
        );
    final confirmed = {
      'operation_id': sent,
      'status': 'CONFIRMED',
      'received_at': '2026-12-01T18:00:00Z',
      'resource_id': '019b0c00-0000-4000-8000-000000000001',
      'resource_version': 1,
    };
    final api = ApiClient(
      config: testConfig,
      // El anfitrión entrega el acceso de la cuenta en sesión.
      accessTokenProvider: () => switch (accountInSession()) {
        final id? when id == accountA.id => accessA,
        final id? when id == accountB.id => accessB,
        _ => null,
      },
      httpClient: MockClient((request) async {
        final authorization = request.headers['authorization'];
        requests.add((
          method: request.method,
          path: request.url.path,
          authorization: authorization,
        ));
        if (request.url.path.endsWith('auth/me/')) {
          return reply({
            'id': authorization == 'Bearer $accessA'
                ? accountA.id
                : accountB.id,
            'device_id': _device,
          }, 200);
        }
        if (request.method == 'POST') {
          posts++;
          expect((jsonDecode(request.body) as Map)['operation_id'], sent);
          posted.complete();
          // El servidor guarda la captura; la respuesta tarda en llegar.
          await respond.future;
          return reply(null, 201, confirmed);
        }
        lookups++;
        expect(request.url.path, endsWith('sync/operations/$sent/'));
        return reply(null, 200, confirmed);
      }),
    );
    // Como en la aplicación: una apertura aparte, vigente solo mientras la
    // cuenta que la pidió siga en sesión.
    Future<void> deliver(Account account) async {
      final opening = await storage.factory().open(account.id);
      try {
        await opening.deliver(
          api,
          (accountId: account.id, deviceId: _device),
          () => accountInSession() == account.id,
          (_, _) {},
        );
      } finally {
        await opening.close();
      }
    }

    final interrupted = deliver(accountA);
    await posted.future;

    // A cierra sesión con la entrega en curso; el cierre no la espera.
    await phone.exit.signOut();
    expect(phone.session.state, isA<NoSession>());

    // B entra y sincroniza: no encuentra ni envía nada de A.
    final storeB = await phone.signIn(accountB);
    await deliver(accountB);
    expect(posts, 1);
    expect(await storeB.queue.pending(ranchOne.id), isEmpty);

    // Llega la respuesta de la entrega de A: ya no se guarda nada.
    respond.complete();
    await interrupted;
    final afterExit = (await rawRows(accountA, 'operations')).single;
    expect(afterExit['operation_id'], sent);
    expect(afterExit['state'], 'SENDING');
    expect(await rawRows(accountA, 'receipts'), isEmpty);
    await phone.exit.signOut();

    // A vuelve: la captura sigue en duda con su identidad y, antes de
    // reenviarla, se consulta su acuse.
    final again = await phone.signIn(accountA);
    final pending = (await again.queue.pending(ranchOne.id)).single;
    expect(pending.operationId, sent);
    expect(pending.state, OperationState.sending);
    await deliver(accountA);
    expect(lookups, 1);
    expect(posts, 1);
    expect(await again.queue.pendingCount(ranchOne.id), 0);
    expect(
      (await again.queue.receipt(ranchOne.id, sent))!.status,
      ReceiptStatus.confirmed,
    );

    // La captura de A solo viajó con el acceso de A.
    for (final request in requests) {
      if (request.path.contains('sync/operations')) {
        expect(request.authorization, 'Bearer $accessA');
      }
    }
    expect(
      requests
          .where((request) => request.authorization == 'Bearer $accessB')
          .map((request) => request.path),
      everyElement(endsWith('auth/me/')),
    );
  });

  group('cierre sin red (ADR-004)', () {
    test(
      'el cierre local ocurre, se informa y se completa al reconectar',
      () async {
        final store = await phone.signIn(accountA);
        await enqueueTestOperation(store.queue, _capture());
        phone.revoker.result = RemoteRevocation.unreachable;

        await phone.exit.signOut();

        expect(phone.session.state, isA<NoSession>());
        expect(store.isClosed, isTrue);
        expect(phone.exit.outcome!.remote, RemoteExit.deferred);
        expect(phone.exit.pendingRemoteClosures, 1);
        // Las credenciales ordinarias ya no están en el cliente…
        expect(phone.credentials.tokens.containsKey(accountA.id), isFalse);
        // …y lo retenido solo sirve para revocar.
        final retained = exitStore.named('logout_').single;
        expect(exitStore.entries[retained], contains(tokenA));
        expect(retained, isNot(contains(accountA.id)));
        expect(exitStore.entries[retained], isNot(contains(accountA.id)));
        // La cola sigue en su base.
        expect(await rawRows(accountA, 'operations'), hasLength(1));

        // Sigue sin red: no se pierde.
        await phone.exit.flushPendingClosures();
        expect(exitStore.named('logout_'), hasLength(1));

        // Vuelve la red.
        phone.revoker.result = RemoteRevocation.confirmed;
        await phone.exit.flushPendingClosures();
        expect(exitStore.named('logout_'), isEmpty);
        expect(phone.exit.pendingRemoteClosures, 0);
        expect(phone.revoker.revoked, [tokenA, tokenA, tokenA]);
      },
    );

    test('lo retenido de A nunca habilita ni toca a B', () async {
      await phone.signIn(accountA);
      phone.revoker.result = RemoteRevocation.unreachable;
      await phone.exit.signOut();

      // B inicia sesión (hay red): se completa el cierre de A.
      phone.revoker.result = RemoteRevocation.confirmed;
      await phone.signIn(accountB);
      await phone.exit.flushPendingClosures();

      expect(phone.revoker.revoked, [tokenA, tokenA]);
      expect(exitStore.named('logout_'), isEmpty);
      // Las credenciales de B siguen donde estaban.
      expect(phone.credentials.tokens, {accountB.id: tokenB});
      expect(phone.credentials.surrendered, [accountA.id]);
      expect(phone.session.state, isA<ActiveSession>());
    });

    test('si la aplicación muere antes de la respuesta, otra ejecución '
        'completa la revocación', () async {
      await phone.signIn(accountA);
      phone.revoker.pending = Completer<void>();
      final closing = phone.exit.signOut();
      await until(() => phone.revoker.revoked.isNotEmpty);
      // Ya se retuvo antes de hablar con el servidor.
      expect(phone.session.state, isA<NoSession>());
      expect(exitStore.named('logout_'), hasLength(1));
      expect(phone.exit.outcome!.remote, RemoteExit.inProgress);
      expect(phone.exit.isClosing, isTrue);
      phone.revoker.pending!.complete();
      phone.revoker.result = RemoteRevocation.unreachable;
      await closing;

      phone = await restart();
      await phone.exit.flushPendingClosures();
      expect(phone.revoker.revoked, [tokenA]);
      expect(exitStore.named('logout_'), isEmpty);
    });

    test('una revocación que ya no puede hacer falta se descarta sin '
        'llamar al servidor', () async {
      await phone.signIn(accountA);
      phone.revoker.result = RemoteRevocation.unreachable;
      await phone.exit.signOut();
      phone.revoker.revoked.clear();

      phone.now = phone.now.add(SessionExitRecords.logoutRetention);
      await phone.exit.flushPendingClosures();
      expect(phone.revoker.revoked, isEmpty);
      expect(exitStore.named('logout_'), isEmpty);
    });

    test('401 y rechazo son definitivos: no se reintentan', () async {
      await phone.signIn(accountA);
      phone.revoker.result = RemoteRevocation.notRecognized;
      await phone.exit.signOut();
      expect(phone.exit.outcome!.remote, RemoteExit.notRecognized);
      expect(exitStore.named('logout_'), isEmpty);

      await phone.signIn(accountB);
      phone.revoker.result = RemoteRevocation.refused;
      await phone.exit.signOut();
      expect(phone.exit.outcome!.remote, RemoteExit.refused);
      expect(exitStore.named('logout_'), isEmpty);
      expect(phone.exit.pendingRemoteClosures, 0);
    });

    test('sin credenciales del servidor el cierre es solo local', () async {
      await phone.dispose();
      final session = SessionController();
      final navigation = SessionNavigationCoordinator(session, null);
      final localStore = LocalStoreController(
        access: navigation,
        openStore: storage.factory().open,
      );
      final exit = SessionExitController(
        session: session,
        navigation: navigation,
        localStore: localStore,
        defaultRevoker: phone.revoker,
        dependencies: SessionExitDependencies(store: exitStore),
      );
      addTearDown(() async {
        exit.dispose();
        localStore.dispose();
        await localStore.idle;
        navigation.dispose();
        session.dispose();
      });
      session.establish(
        account: accountA,
        memberships: [membership(ranchOne)],
        activeRanchId: ranchOne.id,
      );

      await exit.signOut();
      expect(session.state, isA<NoSession>());
      expect(exit.outcome!.remote, RemoteExit.notNeeded);
      expect(phone.revoker.revoked, isEmpty);
      expect(exitStore.named('creds_'), isEmpty);
      expect(exitStore.named('logout_'), isEmpty);
      // Sin autorización offline no se pudo contar.
      expect(exit.deviceWork, RetainedWork.possible);
      phone = _Phone(storage, exitStore);
    });
  });

  group('cierre con la aplicación bloqueada', () {
    test('cierra, no puede contar y deja constancia de que puede haber '
        'trabajo', () async {
      final store = await phone.signIn(accountA);
      final kept = await enqueueTestOperation(store.queue, _capture());
      phone.navigation.protection.lock();
      await phone.localStore.idle;
      expect(phone.localStore.store, isNull);

      final review = await phone.exit.review();
      expect(review!.work.total, 0);
      expect(review.work.complete, isFalse);

      await phone.exit.signOut();
      expect(phone.session.state, isA<NoSession>());
      expect(phone.exit.outcome!.work.complete, isFalse);
      expect(phone.exit.outcome!.remote, RemoteExit.confirmed);
      expect(phone.exit.deviceWork, RetainedWork.possible);

      final again = await phone.signIn(accountA);
      expect((await again.queue.pending(ranchOne.id)).single.operationId, kept);
    });

    test('si se bloquea después de ver el conteo, ese conteo se conserva '
        'como mínimo', () async {
      final store = await phone.signIn(accountA);
      await enqueueTestOperation(store.queue, _capture());
      expect((await phone.exit.review())!.work.unsent, 1);
      phone.navigation.protection.lock();
      await phone.localStore.idle;

      await phone.exit.signOut();
      expect(phone.exit.outcome!.work.unsent, 1);
      expect(phone.exit.outcome!.work.complete, isFalse);
      expect(phone.exit.deviceWork, RetainedWork.some);
    });
  });

  group('fallos del teléfono', () {
    test('si no se pueden retirar las credenciales, el cierre local ocurre '
        'y se reintenta', () async {
      await phone.signIn(accountA);
      phone.credentials.fail = true;

      await phone.exit.signOut();
      expect(phone.session.state, isA<NoSession>());
      expect(phone.exit.outcome!.remote, RemoteExit.credentialsRetained);
      expect(phone.revoker.revoked, isEmpty);
      expect(exitStore.named('creds_'), hasLength(1));
      expect(phone.exit.pendingRemoteClosures, 1);

      phone.credentials.fail = false;
      await phone.exit.flushPendingClosures();
      expect(phone.credentials.surrendered, [accountA.id]);
      expect(phone.credentials.tokens.containsKey(accountA.id), isFalse);
      expect(phone.revoker.revoked, [tokenA]);
      expect(exitStore.named('creds_'), isEmpty);
      expect(exitStore.named('logout_'), isEmpty);
      expect(phone.exit.pendingRemoteClosures, 0);
    });

    test('si la misma cuenta vuelve a entrar, sus credenciales nuevas no '
        'se retiran', () async {
      await phone.signIn(accountA);
      phone.credentials.fail = true;
      await phone.exit.signOut();
      expect(exitStore.named('creds_'), hasLength(1));

      phone.credentials.fail = false;
      await phone.signIn(accountA);
      await pumpEventQueue();
      await phone.exit.flushPendingClosures();
      expect(exitStore.named('creds_'), isEmpty);
      expect(phone.credentials.surrendered, isEmpty);
      expect(phone.credentials.tokens[accountA.id], tokenA);
      expect(phone.revoker.revoked, isEmpty);
    });

    test('el inicio de sesión puede retirar antes las credenciales que '
        'quedaron de un cierre anterior', () async {
      await phone.signIn(accountA);
      phone.credentials.fail = true;
      await phone.exit.signOut();
      expect(exitStore.named('creds_'), hasLength(1));

      // Antes de guardar las credenciales nuevas de A.
      phone.credentials.fail = false;
      await phone.exit.retireStaleCredentials(accountA.id);
      expect(phone.credentials.surrendered, [accountA.id]);
      expect(phone.revoker.revoked, [tokenA]);
      expect(exitStore.named('creds_'), isEmpty);
      expect(exitStore.named('logout_'), isEmpty);
      expect(phone.exit.pendingRemoteClosures, 0);

      // Sin nada pendiente no hace nada.
      await phone.exit.retireStaleCredentials(accountB.id);
      expect(phone.credentials.surrendered, [accountA.id]);
      expect(phone.credentials.tokens, {accountB.id: tokenB});
    });

    test('un reintento simultáneo no revoca dos veces la misma '
        'renovación', () async {
      await phone.signIn(accountA);
      exitStore.failWrites = true;
      phone.revoker.pending = Completer<void>();

      final closing = phone.exit.signOut();
      await until(() => phone.revoker.revoked.isNotEmpty);
      // Vuelve la conexión mientras el cierre espera al servidor.
      final retry = phone.exit.flushPendingClosures();
      await pumpEventQueue();
      expect(phone.revoker.revoked, [tokenA]);

      phone.revoker.pending!.complete();
      await Future.wait([closing, retry]);
      expect(phone.revoker.revoked, [tokenA]);
      expect(phone.exit.outcome!.remote, RemoteExit.confirmed);
      expect(phone.exit.pendingRemoteClosures, 0);
    });

    test(
      'un almacén protegido que falla no impide cerrar ni revocar',
      () async {
        final store = await phone.signIn(accountA);
        await enqueueTestOperation(store.queue, _capture());
        exitStore
          ..failReads = true
          ..failWrites = true;
        phone.revoker.result = RemoteRevocation.unreachable;

        await phone.exit.signOut();
        expect(phone.session.state, isA<NoSession>());
        expect(store.isClosed, isTrue);
        expect(phone.revoker.revoked, [tokenA]);
        expect(phone.exit.outcome!.remote, RemoteExit.deferred);
        // Sin registro durable, lo sabido se conserva en esta ejecución.
        expect(exitStore.entries, isEmpty);
        expect(phone.exit.deviceWork, RetainedWork.some);
        expect(phone.exit.pendingRemoteClosures, 1);

        phone.revoker.result = RemoteRevocation.confirmed;
        await phone.exit.flushPendingClosures();
        expect(phone.revoker.revoked, [tokenA, tokenA]);
        expect(phone.exit.pendingRemoteClosures, 0);
        expect(await rawRows(accountA, 'operations'), hasLength(1));
      },
    );

    test('si no se puede confirmar el cierre de la base, se informa', () async {
      await phone.dispose();
      final factory = LocalStoreFactory(
        opener: _UncertainCloseOpener(storage.opener),
        keys: storage.keys,
        clock: fixedClock(),
      );
      phone = _Phone(storage, exitStore, open: factory.open);
      await phone.signIn(accountA);

      await phone.exit.signOut();
      expect(phone.session.state, isA<NoSession>());
      expect(phone.localStore.store, isNull);
      expect(phone.localStore.closeFailure, isNotNull);
      expect(phone.exit.outcome!.storageClosed, isFalse);
      // El cierre en el servidor no depende de eso.
      expect(phone.exit.outcome!.remote, RemoteExit.confirmed);
    });
  });

  group('copias de consulta (reglas 4.2)', () {
    test('hoy el almacenamiento no deja retirarlas: no se ofrece y no se '
        'quita nada', () async {
      final store = await phone.signIn(accountA);
      await enqueueTestOperation(store.queue, _capture());
      await store.drafts.save(_draft('borrador-a'));

      expect((await phone.exit.review())!.consultCopyAvailable, isFalse);
      expect(await phone.exit.removeConsultCopy(), isNull);
      expect(await store.queue.pendingCount(ranchOne.id), 1);
      expect(await store.drafts.list(ranchOne.id), hasLength(1));
    });

    test(
      'retirar una copia de consulta no toca la cola ni los borradores',
      () async {
        // Con el verificador de ADR-007 (que todavía no existe en la
        // aplicación) el repositorio de descargas sí deja retirar.
        final bootstrap = await storage.factory().open(accountA.id);
        await bootstrap.close();
        final store = await fixture.openDownloadFixture(
          await storage.rawOpen(storage.pathOf(accountA.id)),
          accountA.id,
          (_, _, _, {previous, records}) => {'animals'},
        );
        addTearDown(store.close);
        store.bindAccess(
          (
            identity: (accountId: accountA.id, deviceId: _device),
            authorizationId: _grantId,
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
        final prepared = await store.queue.prepare(_capture());
        await store.queue.enqueue(prepared);
        await store.drafts.save(_draft('borrador-a'));
        await store.downloads.saveStaging(
          fixture.DownloadPackage(
            downloadId: 'descarga-ficticia-1',
            ranchId: ranchOne.id,
            schemaVersion: 1,
            asOf: DateTime.utc(2026, 11, 30),
            offlineExpiresAt: DateTime.utc(2026, 12, 7),
            manifest: const {'download_id': 'descarga-ficticia-1', 'parts': 1},
          ),
          [
            fixture.DownloadRecord(
              section: 'animals',
              resourceId: 'animal-ficticio-1',
              resourceVersion: 1,
              payload: const {'arete': 'FICTICIO-1'},
            ),
          ],
        );
        await store.downloads.activate(ranchOne.id, 'descarga-ficticia-1');

        expect(
          await consultCopyAvailable(
            () => store.downloads.activePackage(ranchOne.id),
          ),
          isTrue,
        );
        expect(
          await removeConsultCopies(
            () => store.downloads.removeDownloads(ranchOne.id),
          ),
          1,
        );
        expect(await store.downloads.activePackage(ranchOne.id), isNull);
        expect(
          await consultCopyAvailable(
            () => store.downloads.activePackage(ranchOne.id),
          ),
          isFalse,
        );
        // Lo que falta por enviar y el borrador siguen intactos.
        final pending = await store.queue.pending(ranchOne.id);
        expect(pending.single.operationId, prepared.operationId);
        expect(await store.drafts.list(ranchOne.id), hasLength(1));
      },
    );

    test(
      'si el repositorio niega o falla, no se informa una retirada',
      () async {
        expect(
          await consultCopyAvailable(
            () async => throw const LocalAccessDenied(),
          ),
          isFalse,
        );
        expect(
          await removeConsultCopies(
            () async => throw const LocalAccessDenied(),
          ),
          isNull,
        );
        expect(
          await removeConsultCopies(
            () async => throw const LocalWriteConfirmationUnknown(),
          ),
          isNull,
        );
      },
    );
  });

  test(
    'el aviso del último cierre se puede descartar y no borra nada',
    () async {
      final store = await phone.signIn(accountA);
      await enqueueTestOperation(store.queue, _capture());
      await phone.exit.signOut();
      expect(phone.exit.outcome, isNotNull);

      phone.exit.acknowledgeOutcome();
      expect(phone.exit.outcome, isNull);
      // La advertencia de no desinstalar sigue.
      expect(phone.exit.deviceWork, RetainedWork.some);
      expect(await rawRows(accountA, 'operations'), hasLength(1));
    },
  );
}
