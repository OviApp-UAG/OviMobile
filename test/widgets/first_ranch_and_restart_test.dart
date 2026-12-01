// Comprobaciones de la revisión de MOB-007 recorridas desde la aplicación
// completa (RF-02 y ADR-005):
//
// 1. Desde el arranque normal, una cuenta nueva (sin vínculos) llega a
//    «Crear rancho» y crea su primer rancho independiente; una sesión sin
//    autorización no obtiene acceso a expedientes.
// 2. Creación exitosa con respuesta perdida y reinicio del proceso: al
//    volver se aplica el acuse si existe y solo se reenvía el mismo
//    identificador y contenido si se confirma su ausencia.
//
// «Arranque normal» es `OviApp` con su pantalla de acceso. El inicio de
// sesión real aún no está integrado (API-006), así que la sesión se
// establece en el `SessionController` después de montar la aplicación.
// «Reinicio del proceso» es desmontar la aplicación y montarla de nuevo con
// otro `SessionController`; lo único que se conserva es el almacén de
// intenciones, que hace de teléfono.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/navigation/account_only_shell.dart';
import 'package:ovimobile/pages/account_ranch_page.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/ranches/create_ranch_page.dart';
import 'package:ovimobile/ranches/ranch_change_notices.dart';
import 'package:ovimobile/ranches/ranch_service.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/session/session_navigation_coordinator.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';

import '../support/fixtures.dart';
import '../support/pending_intent_fakes.dart';
import '../support/ranch_fakes.dart';
import 'account_ranch_creation_test.dart'
    show
        createRanchButton,
        createRanchFromAccount,
        createdTitle,
        openAccountTab,
        startCreationAndLeave,
        unknownOutcome;

const _newAccount = Account(id: 'cuenta-nueva', name: 'Persona Nueva Ficticia');

/// Confirmación del alta en «Acceso offline no disponible».
final String _createdWithoutAccess = ranchCreatedWithoutAccessTitle(
  newRanchName,
);

/// Monta la aplicación como arranca en el teléfono: en la pantalla de acceso.
Future<void> pumpFromStart(
  WidgetTester tester, {
  required SessionController session,
  required RanchService service,
  MemoryPendingIntentStore? phone,
  SessionNavigationDependencies? navigation,
  LocalStoreOpenFn? openLocalStore,
}) async {
  await tester.pumpWidget(
    OviApp(
      apiConfig: testConfig,
      httpClient: healthyClient(),
      sessionController: session,
      openLocalStore: openLocalStore ?? neverOpensLocalStore,
      ranchService: service,
      pendingIntentStore: phone ?? MemoryPendingIntentStore(),
      sessionNavigation: navigation,
    ),
  );
  await tester.pumpAndSettle();
  expect(find.text('Inicio de sesión'), findsOneWidget);
}

/// La cuenta nueva inicia sesión: activa y sin ningún vínculo.
Future<void> signInNewAccount(
  WidgetTester tester,
  SessionController session,
) async {
  session.establish(account: _newAccount, memberships: const []);
  await tester.pumpAndSettle();
}

/// Termina el «proceso»: desmonta la aplicación.
Future<void> stopProcess(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
}

void expectAccountArea() {
  expect(find.byType(AccountOnlyShell), findsOneWidget);
  expect(find.text('Cuenta: ${_newAccount.name}'), findsOneWidget);
  expect(find.text('Sin rancho activo'), findsOneWidget);
  expect(find.text('Acceso offline no disponible'), findsNothing);
  expect(find.text('Sesión bloqueada'), findsNothing);
  // No es el área operativa: sin «Inicio» ni navegación entre destinos.
  expect(find.byType(NavigationBar), findsNothing);
  expect(find.text('Inicio'), findsNothing);
}

void main() {
  group('Primer rancho desde el arranque normal (RF-02)', () {
    testWidgets('una cuenta nueva llega a «Crear rancho» y crea su primer '
        'rancho independiente', (tester) async {
      final session = SessionController();
      addTearDown(session.dispose);
      final service = FakeRanchService();
      await pumpFromStart(
        tester,
        session: session,
        service: service,
        navigation: ownerAuthorizedSessionNavigation(session),
      );

      await signInNewAccount(tester, session);

      expectAccountArea();
      expect(
        find.text('Esta cuenta no tiene ranchos disponibles.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Puedes crear tu propio rancho'),
        findsOneWidget,
      );
      expect(createRanchButton(), findsOneWidget);

      await createRanchFromAccount(tester);

      // El formulario no pide ni ofrece afiliación y envía una sola alta.
      expect(service.calls, hasLength(1));
      final state = session.state as ActiveSession;
      expect(state.memberships.single.ranch.name, newRanchName);
      expect(state.activeRanch?.name, newRanchName);
      expect(state.activeMembership?.profile, 'OWNER');
      expect(state.effectivePermissions, isEmpty);

      // Con un vínculo, la cuenta deja el área de cuenta y entra por la
      // puerta de siempre: bloqueo, desbloqueo y confirmación en el inicio.
      expect(find.byType(AccountOnlyShell), findsNothing);
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      await unlockTestSession(tester);
      expect(find.text(createdTitle(newRanchName)), findsOneWidget);
      expect(find.text('Rancho activo: $newRanchName'), findsOneWidget);
    });

    testWidgets('también sin dependencias de protección de sesión, como '
        'arranca hoy lib/main.dart', (tester) async {
      final session = SessionController();
      addTearDown(session.dispose);
      await pumpFromStart(
        tester,
        session: session,
        service: FakeRanchService(),
      );

      await signInNewAccount(tester, session);
      expectAccountArea();
      await createRanchFromAccount(tester);

      // El rancho queda en la sesión. Sin autorización offline para él
      // (API-028), la puerta no muestra contenido de rancho.
      expect((session.state as ActiveSession).activeRanch?.name, newRanchName);
      expect(find.text('Acceso offline no disponible'), findsOneWidget);
      expect(find.byType(AccountOnlyShell), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);

      // La persona sí se entera de que su rancho se creó: la confirmación
      // se muestra en esa misma pantalla hasta que la descarta, sin decir
      // que ya trabaja en él.
      expect(find.text(_createdWithoutAccess), findsOneWidget);
      expect(find.text(ranchCreatedWithoutAccessMessage), findsOneWidget);
      expect(find.textContaining('Ahora trabajas en'), findsNothing);
      await tester.tap(find.text(ranchChangeNoticeDismissLabel));
      await tester.pumpAndSettle();
      expect(find.text(_createdWithoutAccess), findsNothing);
      expect(find.text('Acceso offline no disponible'), findsOneWidget);
    });

    testWidgets('sin autorización para el rancho nuevo, la advertencia de '
        'coincidencia también se muestra y no revela el otro rancho', (
      tester,
    ) async {
      final session = SessionController();
      addTearDown(session.dispose);
      final service = FakeRanchService()
        ..results.add(
          createdFrom(draftNamed(newRanchName), possibleCoincidence: true),
        );
      await pumpFromStart(tester, session: session, service: service);

      await signInNewAccount(tester, session);
      await createRanchFromAccount(tester);

      expect(find.text('Acceso offline no disponible'), findsOneWidget);
      expect(find.text(_createdWithoutAccess), findsOneWidget);
      expect(find.text(coincidenceTitle), findsOneWidget);
      expect(find.text(coincidenceMessage), findsOneWidget);
      await tester.tap(find.text(ranchChangeNoticeDismissLabel));
      await tester.pumpAndSettle();
      expect(find.text(coincidenceTitle), findsNothing);
      expect(find.text(_createdWithoutAccess), findsNothing);
    });

    testWidgets('una cuenta con vínculos y sin autorización no recibe la '
        'confirmación de otra cuenta', (tester) async {
      final session = SessionController();
      addTearDown(session.dispose);
      await pumpFromStart(
        tester,
        session: session,
        service: FakeRanchService(),
      );
      await signInNewAccount(tester, session);
      await createRanchFromAccount(tester);
      expect(find.text(_createdWithoutAccess), findsOneWidget);

      session.establish(
        account: fakeAccount,
        memberships: [membership(ranchOne)],
        activeRanchId: ranchOne.id,
      );
      await tester.pumpAndSettle();

      expect(find.text('Acceso offline no disponible'), findsOneWidget);
      expect(find.textContaining(newRanchName), findsNothing);
      expect(find.text(ranchChangeNoticeDismissLabel), findsNothing);
    });

    testWidgets('el área de cuenta no da acceso a expedientes: sin '
        'almacenamiento local, sin permisos y sin destinos de rancho', (
      tester,
    ) async {
      final session = SessionController();
      addTearDown(session.dispose);
      var opens = 0;
      await pumpFromStart(
        tester,
        session: session,
        service: FakeRanchService(),
        // El teléfono conserva una autorización offline para ranchos: una
        // cuenta sin vínculos no puede aprovecharla.
        navigation: SessionNavigationDependencies(
          deviceId: 'test-device',
          clock: const _ZeroClock(),
          unlockProvider: const _AlwaysUnlocks(),
          membershipAllows: (_, _) => true,
          readAuthorization: (identity) async =>
              _grantFor(identity, {ranchOne.id, foreignRanch.id}),
        ),
        openLocalStore: (accountId) {
          opens++;
          return neverOpensLocalStore(accountId);
        },
      );

      await signInNewAccount(tester, session);
      expectAccountArea();

      final context = tester.element(find.byType(AccountRanchPage));
      // El almacenamiento local nunca se abrió.
      expect(opens, 0);
      expect(LocalStoreScope.of(context).state, isA<LocalStoreClosed>());
      // El área de cuenta no monta el ámbito de permisos: cualquier
      // destino protegido que llegara a mostrarse respondería que no. Que el
      // coordinador tampoco concede nada a una cuenta sin vínculos se
      // comprueba directamente en `test/session/account_only_access_test.dart`.
      for (final ranchId in [ranchOne.id, foreignRanch.id]) {
        for (final capability in OfflineCapability.values) {
          expect(
            SessionNavigationScope.allows(context, (
              ranchId: ranchId,
              section: 'animals',
              capability: capability,
            )),
            isFalse,
          );
        }
      }
      expect(find.textContaining(ranchOne.name), findsNothing);
      expect(find.textContaining(foreignRanch.name), findsNothing);
    });

    testWidgets('una cuenta con vínculos pero sin autorización sigue '
        'bloqueada: no ve expedientes ni el área de cuenta', (tester) async {
      final session = SessionController();
      addTearDown(session.dispose);
      var opens = 0;
      await pumpFromStart(
        tester,
        session: session,
        service: FakeRanchService(),
        openLocalStore: (accountId) {
          opens++;
          return neverOpensLocalStore(accountId);
        },
      );

      session.establish(
        account: fakeAccount,
        memberships: [membership(ranchOne), membership(ranchTwo)],
        activeRanchId: ranchOne.id,
      );
      await tester.pumpAndSettle();

      expect(find.text('Acceso offline no disponible'), findsOneWidget);
      expect(find.byType(AccountOnlyShell), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('Crear rancho'), findsNothing);
      expect(find.textContaining(ranchOne.name), findsNothing);
      expect(opens, 0);
    });

    testWidgets('una cuenta cuyos vínculos están todos revocados entra al '
        'área de cuenta sin ver esos ranchos', (tester) async {
      final session = SessionController();
      addTearDown(session.dispose);
      await pumpFromStart(
        tester,
        session: session,
        service: FakeRanchService(),
        navigation: testSessionNavigation(session),
      );

      session.establish(
        account: _newAccount,
        memberships: [membership(ranchOne, status: MembershipStatus.revoked)],
      );
      await tester.pumpAndSettle();

      expectAccountArea();
      expect(createRanchButton(), findsOneWidget);
      expect(find.textContaining(ranchOne.name), findsNothing);
    });

    testWidgets('si no se puede leer el alta guardada, no se ofrece crear '
        'hasta poder revisarla', (tester) async {
      final session = SessionController();
      addTearDown(session.dispose);
      final phone = MemoryPendingIntentStore()..failReads = true;
      await pumpFromStart(
        tester,
        session: session,
        service: FakeRanchService(),
        phone: phone,
      );

      await signInNewAccount(tester, session);

      expectAccountArea();
      expect(find.text(pendingUnreadableTitle), findsOneWidget);
      expect(find.text('Crear rancho'), findsNothing);

      phone.failReads = false;
      await tester.tap(find.text(pendingUnreadableAction));
      await tester.pumpAndSettle();
      expect(find.text(pendingUnreadableTitle), findsNothing);
      expect(createRanchButton(), findsOneWidget);
    });
  });

  group('Respuesta perdida y reinicio del proceso (ADR-005)', () {
    /// Cuenta nueva que envía el alta desde el arranque normal. Devuelve
    /// cuando el formulario ya mandó la solicitud.
    Future<void> signInAndSubmit(
      WidgetTester tester, {
      required FakeRanchServer server,
      required MemoryPendingIntentStore phone,
    }) async {
      final session = SessionController();
      addTearDown(session.dispose);
      await pumpFromStart(
        tester,
        session: session,
        service: server,
        phone: phone,
        navigation: ownerAuthorizedSessionNavigation(session),
      );
      await signInNewAccount(tester, session);
      await scrollTo(tester, createRanchButton());
      await tester.tap(createRanchButton());
      await tester.pumpAndSettle();
      await fillRequired(tester);
      await tapSubmit(tester, settle: false);
      await tester.pump();
    }

    /// Envía el alta, no recibe respuesta (tiempo agotado) y sale del
    /// formulario; después el proceso termina.
    Future<void> sendLoseAnswerAndDie(
      WidgetTester tester, {
      required FakeRanchServer server,
      required MemoryPendingIntentStore phone,
    }) async {
      await signInAndSubmit(tester, server: server, phone: phone);
      await tester.pumpAndSettle();
      expect(find.text(outcomeUnknownTitle), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();
      expect(find.text(pendingCreationTitle), findsOneWidget);
      expect(phone.entries, hasLength(1));
      await stopProcess(tester);
    }

    /// Proceso nuevo: la misma cuenta vuelve a iniciar sesión.
    Future<SessionController> restartAndSignIn(
      WidgetTester tester, {
      required FakeRanchServer server,
      required MemoryPendingIntentStore phone,
    }) async {
      final session = SessionController();
      addTearDown(session.dispose);
      await pumpFromStart(
        tester,
        session: session,
        service: server,
        phone: phone,
        navigation: ownerAuthorizedSessionNavigation(session),
      );
      await signInNewAccount(tester, session);
      return session;
    }

    /// Desde el aviso de «Cuenta y rancho», abre el alta conservada.
    Future<void> openKeptCreation(WidgetTester tester) async {
      expectAccountArea();
      expect(find.text(pendingCreationTitle), findsOneWidget);
      expect(
        find.textContaining('No sabemos si el rancho «$newRanchName» se creó.'),
        findsOneWidget,
      );
      // Con un alta en duda no se puede empezar otra: «Crear rancho» lleva
      // a la misma, congelada.
      await tester.tap(find.text(pendingCreationAction));
      await tester.pumpAndSettle();
      expect(find.byType(CreateRanchPage), findsOneWidget);
      expect(find.text(outcomeUnknownTitle), findsOneWidget);
      expect(find.text(retrySubmitLabel), findsOneWidget);
      expectFormLocked(tester);
    }

    void expectCreatedFromReceipt(SessionController session) {
      final state = session.state as ActiveSession;
      expect(state.memberships.single.ranch.id, serverRanchId);
      expect(state.activeRanch?.id, serverRanchId);
      expect(state.activeRanch?.name, newRanchName);
      expect(state.activeMembership?.profile, 'OWNER');
      expect(state.effectivePermissions, isEmpty);
    }

    testWidgets('el rancho sí se creó y el proceso terminó con el envío en '
        'vuelo: al volver se aplica el acuse, sin toques y sin reenviar', (
      tester,
    ) async {
      final phone = MemoryPendingIntentStore();
      final server = FakeRanchServer()
        ..hangNextResponse = Completer<RanchCreationResult>();
      await signInAndSubmit(tester, server: server, phone: phone);
      // El servidor ya creó el rancho; la respuesta nunca llega.
      expect(server.ranchCount, 1);
      expect(find.text('Creando rancho…'), findsOneWidget);
      final operationId = server.posts.single.operationId;
      expect(phone.entries, hasLength(1));
      await stopProcess(tester);

      final session = await restartAndSignIn(
        tester,
        server: server,
        phone: phone,
      );

      // Sin tocar nada: se consultó el acuse de esa operación y se aplicó.
      expect(server.lookups, [operationId]);
      expect(server.posts, hasLength(1));
      expect(server.order, ['create', 'lookup']);
      expect(server.ranchCount, 1);
      expectCreatedFromReceipt(session);
      expect(find.byType(AccountOnlyShell), findsNothing);
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      await unlockTestSession(tester);
      expect(find.text(createdTitle(newRanchName)), findsOneWidget);
      // Y la intención sale del teléfono.
      expect(phone.entries, isEmpty);
    });

    testWidgets('el rancho sí se creó y la respuesta se perdió (tiempo '
        'agotado): al volver se aplica el acuse y no se reenvía', (
      tester,
    ) async {
      final phone = MemoryPendingIntentStore();
      final server = FakeRanchServer()..loseNextResponse = true;
      await sendLoseAnswerAndDie(tester, server: server, phone: phone);
      expect(server.ranchCount, 1);
      final operationId = server.posts.single.operationId;

      final session = await restartAndSignIn(
        tester,
        server: server,
        phone: phone,
      );

      expect(server.lookups, [operationId]);
      expect(server.posts, hasLength(1));
      expect(server.ranchCount, 1);
      expectCreatedFromReceipt(session);
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      await unlockTestSession(tester);
      expect(find.text(createdTitle(newRanchName)), findsOneWidget);
      expect(phone.entries, isEmpty);
    });

    testWidgets('la solicitud nunca llegó: al volver solo se consulta; el '
        'mismo identificador y contenido se reenvían cuando la persona '
        'retoma el alta y el acuse sigue ausente', (tester) async {
      final phone = MemoryPendingIntentStore();
      final server = FakeRanchServer()..loseNextRequest = true;
      await sendLoseAnswerAndDie(tester, server: server, phone: phone);
      expect(server.ranchCount, 0);

      final session = await restartAndSignIn(
        tester,
        server: server,
        phone: phone,
      );

      // Al volver: una consulta (404) y ningún envío.
      expect(server.order, ['create', 'lookup']);
      expect(server.posts, isEmpty);
      expect((session.state as ActiveSession).memberships, isEmpty);
      expect(phone.entries, hasLength(1));

      await openKeptCreation(tester);
      await tapSubmit(tester);

      // Retomar consulta otra vez y, confirmada la ausencia, reenvía.
      expect(server.order, ['create', 'lookup', 'lookup', 'create']);
      final post = server.posts.single;
      expect(server.lookups, [post.operationId, post.operationId]);
      expect(post.draft.sameContentAs(draftNamed(newRanchName)), isTrue);
      expect(server.ranchCount, 1);
      expectCreatedFromReceipt(session);
      expect(phone.entries, isEmpty);
    });

    testWidgets('si la consulta del acuse falla, no se reenvía: el alta se '
        'conserva y se espera', (tester) async {
      final phone = MemoryPendingIntentStore();
      final server = FakeRanchServer()..loseNextResponse = true;
      await sendLoseAnswerAndDie(tester, server: server, phone: phone);

      server.lookupUnavailable = true;
      final session = await restartAndSignIn(
        tester,
        server: server,
        phone: phone,
      );
      // La consulta al volver falló: nada cambia y nada se envía.
      expect(server.lookups, hasLength(1));
      expect(server.posts, hasLength(1));
      expect((session.state as ActiveSession).memberships, isEmpty);

      await openKeptCreation(tester);
      await tapSubmit(tester);

      expect(server.lookups, hasLength(2));
      expect(server.posts, hasLength(1));
      expect(find.byType(CreateRanchPage), findsOneWidget);
      expect(find.text(outcomeUnknownTitle), findsOneWidget);
      expect(
        find.textContaining('No se pudo consultar si el rancho ya se creó.'),
        findsOneWidget,
      );
      expect(find.textContaining('No se envió nada de nuevo'), findsOneWidget);
      expectFormLocked(tester);
      expect((session.state as ActiveSession).memberships, isEmpty);
      expect(phone.entries, hasLength(1));

      // Vuelve la conexión: el mismo botón consulta y aplica el acuse.
      server.lookupUnavailable = false;
      await tapSubmit(tester);
      expect(server.posts, hasLength(1));
      expectCreatedFromReceipt(session);
      expect(phone.entries, isEmpty);
    });

    testWidgets('al volver sin autorización offline para el rancho nuevo, '
        'el acuse se aplica y la confirmación se ve en la pantalla de acceso', (
      tester,
    ) async {
      final phone = MemoryPendingIntentStore();
      final server = FakeRanchServer()..loseNextResponse = true;
      await sendLoseAnswerAndDie(tester, server: server, phone: phone);

      // Proceso nuevo como arranca hoy lib/main.dart: sin protección de
      // sesión ni autorización offline (API-028).
      final session = SessionController();
      addTearDown(session.dispose);
      await pumpFromStart(
        tester,
        session: session,
        service: server,
        phone: phone,
      );
      await signInNewAccount(tester, session);

      expect(server.posts, hasLength(1));
      expectCreatedFromReceipt(session);
      expect(find.text('Acceso offline no disponible'), findsOneWidget);
      expect(find.text(_createdWithoutAccess), findsOneWidget);
      expect(phone.entries, isEmpty);
    });

    testWidgets('si la persona sale de «Cuenta y rancho» mientras se '
        'consulta el acuse, el rancho confirmado entra a la sesión igual', (
      tester,
    ) async {
      final phone = MemoryPendingIntentStore();
      final service = FakeRanchService()..results.add(unknownOutcome);

      // Primer proceso: una cuenta con ranchos deja un alta en duda.
      final first = twoRanchSession();
      addTearDown(first.dispose);
      await pumpOviApp(
        tester,
        session: first,
        ranchService: service,
        pendingIntentStore: phone,
      );
      await openAccountTab(tester);
      await startCreationAndLeave(tester);
      final operationId = service.calls.single.operationId;
      expect(phone.entries, hasLength(1));
      await stopProcess(tester);

      // Proceso nuevo: la consulta del acuse tarda en responder.
      final lookup = Completer<ReceiptLookupResult>();
      service.pendingLookup = lookup;
      final session = twoRanchSession();
      addTearDown(session.dispose);
      await pumpOviApp(
        tester,
        session: session,
        ranchService: service,
        pendingIntentStore: phone,
        sessionNavigation: ownerAuthorizedSessionNavigation(session),
      );
      await openAccountTab(tester);
      expect(service.lookups, [operationId]);

      // La persona se va a «Inicio» antes de que llegue la respuesta.
      await tester.tap(find.text('Inicio'));
      await tester.pumpAndSettle();
      expect(find.byType(AccountRanchPage), findsNothing);

      lookup.complete(confirmedReceipt(operationId));
      await tester.pumpAndSettle();

      // Sin reenviar: el rancho del acuse queda en la sesión y activo.
      expect(service.calls, hasLength(1));
      final state = session.state as ActiveSession;
      expect(state.memberships, hasLength(3));
      expect(state.activeRanch?.id, serverRanchId);
      expect(state.activeRanch?.name, newRanchName);
      expect(state.effectivePermissions, isEmpty);
      expect(phone.entries, isEmpty);
      // Cambio de sesión: bloqueo y confirmación al desbloquear.
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      await unlockTestSession(tester);
      expect(find.text(createdTitle(newRanchName)), findsOneWidget);
    });

    testWidgets('si la aplicación se cierra mientras se consulta el acuse, '
        'el resultado tardío no toca una sesión que ya no existe y la '
        'intención sigue en el teléfono', (tester) async {
      final phone = MemoryPendingIntentStore();
      final service = FakeRanchService()..results.add(unknownOutcome);
      final first = twoRanchSession();
      addTearDown(first.dispose);
      await pumpOviApp(
        tester,
        session: first,
        ranchService: service,
        pendingIntentStore: phone,
      );
      await openAccountTab(tester);
      await startCreationAndLeave(tester);
      final operationId = service.calls.single.operationId;
      await stopProcess(tester);

      final lookup = Completer<ReceiptLookupResult>();
      service.pendingLookup = lookup;
      final session = twoRanchSession();
      addTearDown(session.dispose);
      await pumpOviApp(
        tester,
        session: session,
        ranchService: service,
        pendingIntentStore: phone,
      );
      await openAccountTab(tester);
      expect(service.lookups, [operationId]);
      await stopProcess(tester);

      lookup.complete(confirmedReceipt(operationId));
      await tester.pumpAndSettle();

      expect((session.state as ActiveSession).memberships, hasLength(2));
      expect(service.calls, hasLength(1));
      // Nadie aplicó el acuse: la intención no se retira. Al volver se
      // consulta de nuevo y entonces sí se aplica.
      expect(phone.entries, hasLength(1));

      final later = twoRanchSession();
      addTearDown(later.dispose);
      await pumpOviApp(
        tester,
        session: later,
        ranchService: service,
        pendingIntentStore: phone,
        sessionNavigation: ownerAuthorizedSessionNavigation(later),
      );
      service.receipts.add(confirmedReceipt(operationId));
      await openAccountTab(tester);
      await tester.pumpAndSettle();

      expect(service.lookups, [operationId, operationId]);
      expect(service.calls, hasLength(1));
      expect((later.state as ActiveSession).activeRanch?.id, serverRanchId);
      expect(phone.entries, isEmpty);
    });

    testWidgets('el alta guardada de una cuenta no aparece ni se consulta '
        'con otra', (tester) async {
      final phone = MemoryPendingIntentStore();
      final server = FakeRanchServer()..loseNextResponse = true;
      await sendLoseAnswerAndDie(tester, server: server, phone: phone);

      final session = SessionController();
      addTearDown(session.dispose);
      await pumpFromStart(
        tester,
        session: session,
        service: server,
        phone: phone,
      );
      session.establish(
        account: const Account(id: 'otra-cuenta', name: 'Otra Persona'),
        memberships: const [],
      );
      await tester.pumpAndSettle();

      expect(find.text(pendingCreationTitle), findsNothing);
      expect(find.textContaining(newRanchName), findsNothing);
      expect(createRanchButton(), findsOneWidget);
      expect(server.lookups, isEmpty);
      expect((session.state as ActiveSession).memberships, isEmpty);
      expect(phone.entries, hasLength(1));
    });
  });
}

OfflineAuthorizationMetadata _grantFor(
  OfflineIdentity identity,
  Set<String> ranchIds,
) {
  final reference = DateTime.utc(2026, 11, 19);
  return OfflineAuthorizationMetadata(
    authorization: OfflineAuthorization(
      id: 'fixture-grant',
      identity: identity,
      serverReferenceAt: reference,
      expiresAt: reference.add(const Duration(days: 7)),
      permissions: {
        for (final ranchId in ranchIds)
          for (final capability in OfflineCapability.values)
            (ranchId: ranchId, section: 'animals', capability: capability),
      },
    ),
    referenceReading: const _ZeroClock().read(),
  );
}

class _ZeroClock implements MonotonicClock {
  const _ZeroClock();

  @override
  MonotonicReading read() => const MonotonicReading(Duration.zero, 'fixture');
}

class _AlwaysUnlocks implements LocalUnlockProvider {
  const _AlwaysUnlocks();

  @override
  bool get isAvailable => true;

  @override
  Future<LocalUnlockResult> unlock() async => LocalUnlockResult.unlocked;
}
