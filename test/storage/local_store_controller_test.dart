// Enlace del almacenamiento local con la sesión.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';
import 'package:ovimobile/storage/local_store_failure.dart';

import '../support/fixtures.dart';
import '../support/storage_fakes.dart';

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

  setUp(() async {
    phone = await FakePhone.create();
    session = SessionController();
    spy = OpenSpy(phone.factory());
    controller = LocalStoreController(session: session, openStore: spy.open);
  });

  tearDown(() async {
    controller.dispose();
    await controller.idle;
    session.dispose();
    await phone.dispose();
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

  test('cambiar de rancho en la misma cuenta no reabre', () async {
    establish(session, accountA);
    await controller.idle;
    final store = controller.store;

    session.selectRanch(ranchTwo.id);
    establish(session, accountA); // mismos datos de cuenta otra vez
    await controller.idle;
    expect(controller.store, same(store));
    expect(spy.opened, [accountA.id]);
  });

  test('cerrar sesión deja de exponer y cierra el almacenamiento', () async {
    establish(session, accountA);
    await controller.idle;
    final storeA = controller.store!;
    await storeA.queue.enqueue(fakeOperation('op-a-1'));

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
    await controller.store!.queue.enqueue(fakeOperation('op-a-1'));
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
      session: session,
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
      session: session,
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
      session: session,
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
    final own = LocalStoreController(session: ownSession, openStore: spy.open);
    establish(ownSession, accountA);
    await own.idle;
    final store = own.store!;
    own.dispose();
    await own.idle;
    expect(store.isClosed, isTrue);
  });
}
