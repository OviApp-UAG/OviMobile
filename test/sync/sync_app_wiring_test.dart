// Cómo queda la sincronización (MOB-020) conectada a la aplicación tal como
// la aplicación abre hoy el almacenamiento y arma su navegación. Todos los
// datos son ficticios.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/local_store_controller.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/sync/queue_sync_engine.dart';
import 'package:ovimobile/sync/sync_models.dart';
import 'package:ovimobile/sync/sync_queue_port.dart';
import 'package:ovimobile/sync/sync_status_page.dart';

import '../support/fixtures.dart';
import '../support/pending_intent_fakes.dart';
import '../support/storage_fakes.dart';
import '../support/sync_fakes.dart';

const account = 'cuenta-ficticia-1';
const ranch = 'rancho-ficticio-1';

/// Fuente de acceso que la prueba cambia como lo haría la sesión.
final class _Access extends ChangeNotifier implements LocalStoreAccessSource {
  LocalStoreAccessDecision? _decision;

  void grant() {
    _decision = (
      context: (
        identity: (accountId: account, deviceId: 'dispositivo-ficticio-1'),
        authorizationId: 'autorizacion-ficticia-1',
        permission: (
          ranchId: ranch,
          section: 'weights',
          capability: OfflineCapability.consult,
        ),
        generation: 1,
        lockGeneration: 1,
      ),
      remaining: const Duration(days: 1),
    );
    notifyListeners();
  }

  void withdraw() {
    _decision = null;
    notifyListeners();
  }

  @override
  Listenable get localStoreAccessChanges => this;

  @override
  LocalStoreAccessDecision? get localStoreAccess => _decision;

  @override
  bool allowsStorage(
    LocalStoreAccessContext context,
    OfflinePermission permission,
  ) => _decision?.context == context;
}

void main() {
  group('con el almacenamiento abierto por LocalStoreController', () {
    late SyncPhone phone;
    late _Access access;
    late LocalStoreController controller;
    late FakeSyncServer server;
    late QueueSyncEngine engine;

    setUp(() async {
      phone = await SyncPhone.create();
      access = _Access();
      server = FakeSyncServer();
    });

    tearDown(() async {
      engine.dispose();
      controller.dispose();
      await controller.idle;
      access.dispose();
      await phone.dispose();
    });

    test('lee la cola del rancho activo, pero no envía: esa apertura todavía '
        'no puede guardar acuses', () async {
      // Una captura que ya estaba en el teléfono.
      final seed = await phone.open(account, ranch);
      final id = await enqueueTestOperation(seed.queue, fakeOperation());
      await seed.close();

      controller = LocalStoreController(
        access: access,
        openStore: phone.phone.factory().open,
      );
      access.grant();
      await controller.idle;
      await pumpEventQueue();
      expect(controller.store, isNotNull);
      engine = QueueSyncEngine(
        queue: LocalStoreSyncQueue(() => controller.store),
        transport: server,
        attempts: MemoryPendingIntentStore(),
        accessChanges: controller,
        timers: ManualTimers().call,
      );
      await engine.whenIdle;

      final record = engine.snapshot.records.single;
      expect(record.operationId, id);
      expect(record.status, SyncRecordStatus.onDevice);
      expect(engine.snapshot.scope, (accountId: account, ranchId: ranch));
      expect(engine.snapshot.pause, SyncPause.receiptsNotStorable);
      await engine.syncNow();
      expect(server.log, isEmpty);
      final kept = await controller.store!.queue.find(ranch, id);
      expect(kept!.state, OperationState.onDevice);

      // Al retirarse el acceso (bloqueo, cierre de sesión) no queda nada a
      // la vista.
      access.withdraw();
      await controller.idle;
      await pumpEventQueue();
      expect(engine.snapshot.phase, SyncPhase.closed);
      expect(engine.snapshot.records, isEmpty);
    });
  });

  group('destino «Sincronización» en la aplicación', () {
    testWidgets('está en el área operativa, detrás del bloqueo local', (
      tester,
    ) async {
      final session = twoRanchSession()..selectRanch(ranchOne.id);
      addTearDown(session.dispose);
      await tester.pumpWidget(
        OviApp(
          requireSignIn: false,
          apiConfig: testConfig,
          httpClient: healthyClient(),
          sessionController: session,
          openLocalStore: neverOpensLocalStore,
          pendingIntentStore: MemoryPendingIntentStore(),
          sessionNavigation: testSessionNavigation(session),
        ),
      );
      await tester.pumpAndSettle();

      // Bloqueada: ni el destino ni la pantalla están al alcance.
      expect(find.text('Desbloquear'), findsOneWidget);
      expect(find.text('Sincronización'), findsNothing);
      expect(find.byType(SyncStatusPage), findsNothing);

      await unlockTestSession(tester);
      await tester.tap(find.text('Sincronización'));
      await tester.pumpAndSettle();

      expect(find.byType(SyncStatusPage), findsOneWidget);
      // El almacenamiento de la prueba nunca abre: no hay cola que mostrar
      // y la pantalla no inventa registros.
      expect(find.text('No hay registros que mostrar.'), findsOneWidget);
      expect(find.text(syncNowLabel), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sin sesión no muestra registros', (tester) async {
      await pumpOviApp(tester);
      await tester.tap(find.text('Sincronización'));
      await tester.pumpAndSettle();

      expect(find.text('No hay registros que mostrar.'), findsOneWidget);
    });

    testWidgets('una cuenta sin vínculos no tiene el destino', (tester) async {
      final session = twoRanchSession();
      addTearDown(session.dispose);
      session.establish(account: fakeAccount, memberships: const []);
      await pumpOviApp(tester, session: session);

      expect(find.text('Sincronización'), findsNothing);
    });
  });
}
