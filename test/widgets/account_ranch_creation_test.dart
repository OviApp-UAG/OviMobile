// «Cuenta y rancho»: crear ranchos y cambiar de contexto autorizado
// (RF-02, RF-04, A-02, A-03; REGLAS_DE_NEGOCIO 2.1 y 2.4).
//
// Todo cambio de sesión (elegir rancho, agregar el vínculo del rancho
// creado, cambiar de cuenta) bloquea la aplicación y reinicia la navegación
// (MOB-006): la confirmación de MOB-007 se muestra en el inicio después de
// desbloquear.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/pages/account_ranch_page.dart';
import 'package:ovimobile/ranches/create_ranch_page.dart';
import 'package:ovimobile/ranches/pending_ranch_creations.dart';
import 'package:ovimobile/ranches/ranch_change_notices.dart';
import 'package:ovimobile/ranches/ranch_models.dart';
import 'package:ovimobile/ranches/ranch_service.dart';
import 'package:ovimobile/ranches/ranch_service_scope.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_protection_ports.dart';

import '../support/fixtures.dart';
import '../support/ranch_fakes.dart';

/// Botón «Crear rancho» de la página de cuenta.
Finder createRanchButton() => find.ancestor(
  of: find.text('Crear rancho'),
  matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
);

Future<void> openAccountTab(WidgetTester tester) async {
  await tester.tap(find.text('Cuenta y rancho'));
  await tester.pumpAndSettle();
}

/// Abre el formulario, captura los obligatorios y lo envía.
Future<void> createRanchFromAccount(WidgetTester tester) async {
  await scrollTo(tester, createRanchButton());
  await tester.tap(createRanchButton());
  await tester.pumpAndSettle();
  expect(find.byType(CreateRanchPage), findsOneWidget);
  await fillRequired(tester);
  await tapSubmit(tester);
  expect(find.byType(CreateRanchPage), findsNothing);
}

/// Título de la confirmación de un alta.
String createdTitle(String name) => 'Rancho creado. Ahora trabajas en $name.';

const unknownOutcome = RanchCreationFailed(
  message: UserMessage(
    title: 'El servidor de OviApp tardó demasiado en responder.',
    action: 'Intenta de nuevo en unos minutos.',
  ),
  kind: RanchCreationFailureKind.outcomeUnknown,
);

/// Abre el formulario, envía con resultado desconocido y sale confirmando.
Future<void> startCreationAndLeave(WidgetTester tester) async {
  await scrollTo(tester, createRanchButton());
  await tester.tap(createRanchButton());
  await tester.pumpAndSettle();
  await fillRequired(tester);
  await tapSubmit(tester);
  expect(find.text(outcomeUnknownTitle), findsOneWidget);
  await tester.tap(find.byType(BackButton));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Salir'));
  await tester.pumpAndSettle();
  expect(find.byType(CreateRanchPage), findsNothing);
  await scrollAccountToTop(tester);
}

/// «Cuenta y rancho» conserva el desplazamiento hasta «Crear rancho», que
/// con las secciones integradas en testing ya no cabe sin desplazarse; el
/// aviso del inicio queda arriba, fuera de la vista. Arrastra la lista hasta
/// el inicio, como haría la persona al volver.
Future<void> scrollAccountToTop(WidgetTester tester) async {
  final list = find.byType(Scrollable).first;
  final position = tester.state<ScrollableState>(list).position;
  for (var i = 0; i < 5 && position.pixels > position.minScrollExtent; i++) {
    await tester.drag(list, const Offset(0, 300));
    await tester.pumpAndSettle();
  }
}

const String _sharedUpp = 'UPP-FICTICIA-0001';
const String _registryNewId = 'rancho-ficticio-registrado';

/// Servicio falso con ranchos ya registrados: marca la coincidencia cuando
/// la UPP capturada es la de uno de ellos, como lo describe la regla 2.4.
final class _RegistryRanchService implements RanchService {
  _RegistryRanchService({required this.existing});

  final List<RanchRecord> existing;
  int coincidences = 0;

  @override
  Future<ReceiptLookupResult> lookupCreation(String operationId) async =>
      const ReceiptAbsent();

  @override
  Future<RanchCreationResult> createRanch(
    RanchDraft draft, {
    required String operationId,
  }) async {
    final coincidence =
        draft.upp != null && existing.any((ranch) => ranch.upp == draft.upp);
    if (coincidence) {
      coincidences++;
    }
    return createdFrom(
      draft,
      id: _registryNewId,
      possibleCoincidence: coincidence,
    );
  }
}

/// Reloj de prueba que se puede adelantar.
final class _ManualClock implements MonotonicClock {
  Duration elapsed = Duration.zero;

  @override
  MonotonicReading read() => MonotonicReading(elapsed, 'fixture');
}

void main() {
  testWidgets('sin sesión no se ofrece crear rancho', (tester) async {
    await pumpOviApp(tester, ranchService: FakeRanchService());
    await openAccountTab(tester);
    expect(find.text('Todavía no hay una sesión iniciada.'), findsOneWidget);
    expect(find.text('Crear rancho'), findsNothing);
  });

  testWidgets('con sesión y servicio se ofrece crear rancho', (tester) async {
    final session = twoRanchSession();
    addTearDown(session.dispose);
    await pumpOviApp(
      tester,
      session: session,
      ranchService: FakeRanchService(),
    );
    await openAccountTab(tester);
    await scrollTo(tester, createRanchButton());
    expect(createRanchButton(), findsOneWidget);
  });

  testWidgets('con la API configurada se ofrece crear rancho', (tester) async {
    final session = twoRanchSession();
    addTearDown(session.dispose);
    await pumpOviApp(tester, session: session);
    await openAccountTab(tester);
    await scrollTo(tester, createRanchButton());
    expect(createRanchButton(), findsOneWidget);
  });

  testWidgets('sin servicio ni API configurada no se ofrece', (tester) async {
    final session = twoRanchSession();
    addTearDown(session.dispose);
    await pumpOviApp(
      tester,
      session: session,
      config: const ApiNotConfigured(),
    );
    await openAccountTab(tester);
    expect(find.text('Crear rancho'), findsNothing);
  });

  testWidgets('el rancho creado queda activo y sin permisos heredados', (
    tester,
  ) async {
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    expect((session.state as ActiveSession).effectivePermissions, {
      'PERMISO_PRUEBA_A',
    });
    final service = FakeRanchService();
    await pumpOviApp(
      tester,
      session: session,
      ranchService: service,
      sessionNavigation: ownerAuthorizedSessionNavigation(session),
    );
    await openAccountTab(tester);

    await createRanchFromAccount(tester);

    // Agregar el vínculo cambia la sesión: se bloquea (MOB-006) y la
    // confirmación espera al desbloqueo.
    expect(find.text('Sesión bloqueada'), findsOneWidget);
    expect(find.textContaining('Rancho creado'), findsNothing);
    await unlockTestSession(tester);

    expect(service.calls, hasLength(1));
    expect(find.text('Rancho activo: $newRanchName'), findsOneWidget);
    expect(find.text(createdTitle(newRanchName)), findsOneWidget);
    final state = session.state as ActiveSession;
    expect(state.activeRanch?.name, newRanchName);
    expect(state.activeMembership?.profile, 'OWNER');
    expect(state.effectivePermissions, isEmpty);
    expect(state.memberships, hasLength(3));
    expect(find.text(coincidenceTitle), findsNothing);

    // Al salir del inicio el aviso se descarta y no reaparece.
    await openAccountTab(tester);
    expect(find.text(createdTitle(newRanchName)), findsNothing);
    await scrollTo(tester, find.text('Perfil: Dueño · Rancho activo'));
    expect(find.text('Perfil: Dueño · Rancho activo'), findsOneWidget);
    expect(find.textContaining('rancho-ficticio-nuevo'), findsNothing);
    await tester.tap(find.text('Inicio'));
    await tester.pumpAndSettle();
    expect(find.text(createdTitle(newRanchName)), findsNothing);
  });

  testWidgets('sin autorización offline para el rancho nuevo la aplicación '
      'queda en «Acceso offline no disponible» sin afirmar nada falso', (
    tester,
  ) async {
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    // Dependencia por defecto: el servidor solo autoriza vínculos con
    // permisos. Así queda el rancho nuevo mientras no exista API-028.
    await pumpOviApp(
      tester,
      session: session,
      ranchService: FakeRanchService(),
    );
    await openAccountTab(tester);

    await createRanchFromAccount(tester);

    // El rancho quedó en los vínculos de la sesión y activo, sin permisos.
    final state = session.state as ActiveSession;
    expect(state.memberships.map((m) => m.ranch.id), [
      ranchOne.id,
      ranchTwo.id,
      'rancho-ficticio-nuevo',
    ]);
    expect(state.activeRanch?.name, newRanchName);
    expect(state.activeMembership?.profile, 'OWNER');
    expect(state.activeMembership?.permissions, isEmpty);
    expect(state.effectivePermissions, isEmpty);

    // Toda la aplicación queda en la página de MOB-006: sin desbloqueo y
    // sin contenido del rancho anterior.
    expect(find.text('Acceso offline no disponible'), findsOneWidget);
    expect(find.text('Desbloquear'), findsNothing);
    expect(find.text('Cuenta y rancho'), findsNothing);
    expect(find.textContaining('Rancho activo'), findsNothing);
    expect(find.textContaining(ranchOne.name), findsNothing);
    expect(find.text(coincidenceTitle), findsNothing);

    // La confirmación dice solo lo que sí pasó: el rancho se creó. No dice
    // que la persona ya trabaja en él ni la manda a «Cuenta y rancho».
    expect(
      find.text(ranchCreatedWithoutAccessTitle(newRanchName)),
      findsOneWidget,
    );
    expect(find.text(ranchCreatedWithoutAccessMessage), findsOneWidget);
    expect(find.textContaining('Rancho creado'), findsNothing);
    expect(find.textContaining('Ahora trabajas en'), findsNothing);
    expect(find.textContaining('«Cuenta y rancho»'), findsNothing);
  });

  testWidgets('cambiar a un rancho sin autorización offline no anuncia el '
      'cambio en «Acceso offline no disponible»', (tester) async {
    final session = SessionController()
      ..establish(
        account: fakeAccount,
        memberships: [
          membership(ranchOne, permissions: {'PERMISO_PRUEBA_A'}),
          // Sin permisos: la dependencia de prueba no lo autoriza offline.
          membership(ranchTwo, profile: 'WORKER', permissions: const {}),
        ],
        activeRanchId: ranchOne.id,
      );
    addTearDown(session.dispose);
    await pumpOviApp(tester, session: session);
    await openAccountTab(tester);

    await tester.tap(find.text(ranchTwo.name));
    await tester.pumpAndSettle();

    expect((session.state as ActiveSession).activeRanch?.id, ranchTwo.id);
    expect(find.text('Acceso offline no disponible'), findsOneWidget);
    expect(find.textContaining('Ahora trabajas en'), findsNothing);
    expect(find.text(ranchChangeNoticeDismissLabel), findsNothing);
  });

  testWidgets('cuenta sin ranchos puede crear el primero', (tester) async {
    // El recorrido desde el arranque normal de la aplicación está en
    // `first_ranch_and_restart_test.dart`. Aquí, la página por sí sola.
    final session = SessionController()
      ..establish(account: fakeAccount, memberships: const []);
    addTearDown(session.dispose);
    final notices = RanchChangeNotices(session);
    addTearDown(notices.dispose);
    final creations = PendingRanchCreations();
    addTearDown(creations.dispose);
    await tester.pumpWidget(
      SessionScope(
        controller: session,
        child: RanchServiceScope(
          service: FakeRanchService(),
          child: PendingRanchCreationsScope(
            creations: creations,
            child: RanchChangeNoticesScope(
              notices: notices,
              child: MaterialApp(
                locale: oviLocale,
                supportedLocales: const [oviLocale],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: const Scaffold(body: AccountRanchPage()),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('acepta una invitación o registra tu rancho'),
      findsOneWidget,
    );

    await createRanchFromAccount(tester);
    final state = session.state as ActiveSession;
    expect(state.activeRanch?.name, newRanchName);
    expect(state.activeMembership?.profile, 'OWNER');
    expect(state.effectivePermissions, isEmpty);
    // La confirmación quedó registrada para esta cuenta y este rancho, y se
    // entrega una sola vez.
    final notice = notices.take();
    expect(notice?.accountId, fakeAccount.id);
    expect(notice?.ranchId, 'rancho-ficticio-nuevo');
    expect(notice?.title, createdTitle(newRanchName));
    expect(notices.take(), isNull);
  });

  testWidgets('la advertencia de coincidencia no revela el otro rancho', (
    tester,
  ) async {
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    // El rancho ajeno existe de verdad en el servicio falso y la UPP
    // capturada coincide con la suya.
    final service = _RegistryRanchService(
      existing: [
        RanchRecord(
          id: foreignRanch.id,
          version: 1,
          name: foreignRanch.name,
          country: 'MX',
          state: 'Estado Ajeno Ficticio',
          municipality: 'Municipio Ajeno Ficticio',
          locality: 'Localidad Ajena Ficticia',
          locationDescription: 'Camino ajeno ficticio.',
          timezone: 'America/Mexico_City',
          upp: _sharedUpp,
        ),
      ],
    );
    await pumpOviApp(
      tester,
      session: session,
      ranchService: service,
      sessionNavigation: ownerAuthorizedSessionNavigation(session),
    );
    await openAccountTab(tester);
    await scrollTo(tester, createRanchButton());
    await tester.tap(createRanchButton());
    await tester.pumpAndSettle();
    await fillRequired(tester);
    await enterRanchField(tester, 'UPP (opcional)', _sharedUpp);
    await tapSubmit(tester);

    // La advertencia viaja en el mismo aviso que la confirmación y aparece
    // al desbloquear.
    expect(find.text('Sesión bloqueada'), findsOneWidget);
    expect(find.text(coincidenceTitle), findsNothing);
    await unlockTestSession(tester);

    // El servicio sí comparó con el rancho ajeno.
    expect(service.coincidences, 1);
    expect(find.text(createdTitle(newRanchName)), findsOneWidget);
    expect(find.text(coincidenceTitle), findsOneWidget);
    expect(find.text(coincidenceMessage), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_outlined), findsOneWidget);
    expect(coincidenceMessage, contains('se creó'));
    expect(coincidenceMessage, contains('no se unen'));

    // Lo único que viaja del servicio a la interfaz es el indicador: el
    // aviso es un texto constante y nada del rancho ajeno aparece.
    for (final other in [
      foreignRanch.name,
      foreignRanch.id,
      'Ajeno',
      'Ajena',
    ]) {
      expect(coincidenceTitle, isNot(contains(other)));
      expect(coincidenceMessage, isNot(contains(other)));
      expect(find.textContaining(other), findsNothing);
    }
    // La sesión no gana ningún vínculo con el rancho ajeno: solo el nuevo.
    final state = session.state as ActiveSession;
    expect(state.memberships.map((m) => m.ranch.id), [
      ranchOne.id,
      ranchTwo.id,
      _registryNewId,
    ]);
    // El rancho nuevo se creó y quedó activo aunque haya coincidencia.
    expect(find.text('Rancho activo: $newRanchName'), findsOneWidget);

    await scrollTo(tester, find.text(ranchChangeNoticeDismissLabel));
    await tester.tap(find.text(ranchChangeNoticeDismissLabel));
    await tester.pumpAndSettle();
    expect(find.text(coincidenceTitle), findsNothing);
    expect(find.text(createdTitle(newRanchName)), findsNothing);
  });

  testWidgets('un alta sin resultado conocido deja un aviso en «Cuenta y '
      'rancho» que lleva a reintentarla', (tester) async {
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    final service = FakeRanchService()..results.add(unknownOutcome);
    await pumpOviApp(
      tester,
      session: session,
      ranchService: service,
      sessionNavigation: ownerAuthorizedSessionNavigation(session),
    );
    await openAccountTab(tester);
    expect(find.text(pendingCreationTitle), findsNothing);

    await startCreationAndLeave(tester);

    // Sin resultado conocido la sesión no cambia: no hay bloqueo.
    expect(find.text('Sesión bloqueada'), findsNothing);
    expect(find.text(pendingCreationTitle), findsOneWidget);
    expect(
      find.textContaining('No sabemos si el rancho «$newRanchName» se creó.'),
      findsOneWidget,
    );
    // Icono con etiqueta para lectores de pantalla, además del texto.
    final icon = tester.widget<Icon>(find.byIcon(Icons.warning_amber_outlined));
    expect(icon.semanticLabel, 'Aviso');
    // Nada se agregó a la sesión.
    expect((session.state as ActiveSession).memberships, hasLength(2));

    await tester.tap(find.text(pendingCreationAction));
    await tester.pumpAndSettle();
    expect(find.byType(CreateRanchPage), findsOneWidget);
    expect(find.text(retrySubmitLabel), findsOneWidget);
    expectFormLocked(tester);
    await tapSubmit(tester);

    expect(service.calls, hasLength(2));
    expect(service.calls[1].operationId, service.calls[0].operationId);
    expect(service.calls[1].draft.sameContentAs(service.calls[0].draft), true);
    expect(find.byType(CreateRanchPage), findsNothing);
    expect(find.text('Sesión bloqueada'), findsOneWidget);
    await unlockTestSession(tester);
    expect(find.text(createdTitle(newRanchName)), findsOneWidget);
    await openAccountTab(tester);
    expect(find.text(pendingCreationTitle), findsNothing);
  });

  testWidgets('tiempo agotado y luego 429 al «Reintentar el alta»: el aviso '
      'sigue, el formulario sigue congelado, no dice que no se creó y el '
      'siguiente reintento envía el mismo identificador y cuerpo', (
    tester,
  ) async {
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    final rateLimited = RanchCreationFailed(
      message: describeErrorCode('RATE_LIMITED'),
      kind: RanchCreationFailureKind.retryLater,
    );
    final service = FakeRanchService()
      ..results.addAll([unknownOutcome, rateLimited]);
    await pumpOviApp(
      tester,
      session: session,
      ranchService: service,
      sessionNavigation: ownerAuthorizedSessionNavigation(session),
    );
    await openAccountTab(tester);
    await startCreationAndLeave(tester);

    // Reintento desde el aviso → 429.
    await tester.tap(find.text(pendingCreationAction));
    await tester.pumpAndSettle();
    await tapSubmit(tester);
    expect(service.calls, hasLength(2));
    expect(find.byType(CreateRanchPage), findsOneWidget);
    expect(find.text(outcomeUnknownTitle), findsOneWidget);
    expect(find.textContaining(rateLimited.message.title), findsOneWidget);
    expect(find.textContaining('no se creó'), findsNothing);
    expect(find.text(retrySubmitLabel), findsOneWidget);
    expectFormLocked(tester);

    // Al salir, el aviso de «Cuenta y rancho» sigue diciendo que no se sabe.
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('¿Salir sin saber si el rancho se creó?'), findsOneWidget);
    await tester.tap(find.text('Salir'));
    await tester.pumpAndSettle();
    expect(find.text(pendingCreationTitle), findsOneWidget);
    expect(
      find.textContaining('No sabemos si el rancho «$newRanchName» se creó.'),
      findsOneWidget,
    );
    expect(find.textContaining('no se creó'), findsNothing);
    expect((session.state as ActiveSession).memberships, hasLength(2));

    // El siguiente reintento es la misma operación.
    await tester.tap(find.text(pendingCreationAction));
    await tester.pumpAndSettle();
    await tapSubmit(tester);
    expect(service.calls, hasLength(3));
    for (final call in service.calls.skip(1)) {
      expect(call.operationId, service.calls[0].operationId);
      expect(call.draft.sameContentAs(service.calls[0].draft), true);
    }
    expect(find.text('Sesión bloqueada'), findsOneWidget);
    await unlockTestSession(tester);
    expect(find.text(createdTitle(newRanchName)), findsOneWidget);
  });

  testWidgets('tiempo agotado y luego 403: el alta sigue en duda en «Cuenta y '
      'rancho» y no se puede capturar otra', (tester) async {
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    final denied = describeErrorCode('PERMISSION_DENIED');
    final service = FakeRanchService()
      ..results.addAll([
        unknownOutcome,
        RanchCreationFailed(
          message: denied,
          kind: RanchCreationFailureKind.knownRejection,
        ),
      ]);
    await pumpOviApp(tester, session: session, ranchService: service);
    await openAccountTab(tester);
    await startCreationAndLeave(tester);

    await tester.tap(find.text(pendingCreationAction));
    await tester.pumpAndSettle();
    await tapSubmit(tester);
    expect(find.text(outcomeUnknownTitle), findsOneWidget);
    expect(find.textContaining(denied.title), findsOneWidget);
    expect(
      find.textContaining('sigue sin saberse si el rancho se creó'),
      findsOneWidget,
    );
    expect(find.textContaining('no se creó'), findsNothing);
    expectFormLocked(tester);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salir'));
    await tester.pumpAndSettle();
    expect(find.text(pendingCreationTitle), findsOneWidget);

    // «Crear rancho» vuelve al mismo contenido congelado, no a uno vacío.
    await scrollTo(tester, createRanchButton());
    await tester.tap(createRanchButton());
    await tester.pumpAndSettle();
    expect(find.text(retrySubmitLabel), findsOneWidget);
    expect(find.text(newRanchName), findsOneWidget);
    expectFormLocked(tester);
  });

  testWidgets('429 en el primer envío: el aviso dice que no se procesó y '
      'lleva a reintentar el mismo envío', (tester) async {
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    final service = FakeRanchService()
      ..results.add(
        RanchCreationFailed(
          message: describeErrorCode('RATE_LIMITED'),
          kind: RanchCreationFailureKind.retryLater,
        ),
      );
    await pumpOviApp(
      tester,
      session: session,
      ranchService: service,
      sessionNavigation: ownerAuthorizedSessionNavigation(session),
    );
    await openAccountTab(tester);
    await scrollTo(tester, createRanchButton());
    await tester.tap(createRanchButton());
    await tester.pumpAndSettle();
    await fillRequired(tester);
    await tapSubmit(tester);
    expect(find.text(notProcessedTitle), findsOneWidget);
    expectFormLocked(tester);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salir'));
    await tester.pumpAndSettle();
    await scrollAccountToTop(tester);

    expect(find.text(pendingNotProcessedTitle), findsOneWidget);
    expect(find.text(pendingCreationTitle), findsNothing);
    expect(
      find.textContaining(
        'todavía no procesó el alta del rancho '
        '«$newRanchName»',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('No sabemos'), findsNothing);

    // «Cuenta y rancho» quedó desplazada hasta «Crear rancho»: con la
    // sección «Personas» (MOB-008) el aviso ya no cabe en esa posición.
    await scrollTo(tester, find.text(pendingCreationAction));
    await tester.tap(find.text(pendingCreationAction));
    await tester.pumpAndSettle();
    await tapSubmit(tester);
    expect(service.calls, hasLength(2));
    expect(service.calls[1].operationId, service.calls[0].operationId);
    expect(service.calls[1].draft.sameContentAs(service.calls[0].draft), true);
    expect(find.text('Sesión bloqueada'), findsOneWidget);
  });

  testWidgets('el alta en duda de una cuenta no aparece con otra y reaparece '
      'al volver la primera', (tester) async {
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    final service = FakeRanchService()..results.add(unknownOutcome);
    await pumpOviApp(tester, session: session, ranchService: service);
    await openAccountTab(tester);
    await startCreationAndLeave(tester);
    expect(find.text(pendingCreationTitle), findsOneWidget);

    session.establish(
      account: longAccount,
      memberships: [membership(ranchTwo)],
    );
    await tester.pumpAndSettle();
    expect(find.text('Sesión bloqueada'), findsOneWidget);
    expect(find.textContaining(newRanchName), findsNothing);
    await unlockTestSession(tester);
    await openAccountTab(tester);
    expect(find.text(pendingCreationTitle), findsNothing);
    expect(find.textContaining(newRanchName), findsNothing);

    // La otra cuenta abre un formulario vacío y editable.
    await scrollTo(tester, createRanchButton());
    await tester.tap(createRanchButton());
    await tester.pumpAndSettle();
    expect(find.text(outcomeUnknownTitle), findsNothing);
    expect(find.text(retrySubmitLabel), findsNothing);
    expect(find.text(newRanchName), findsNothing);
    final nameField = tester.widget<TextField>(ranchField('Nombre del rancho'));
    expect(nameField.readOnly, isFalse);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    // Al cerrar sesión se conserva y vuelve solo con la misma cuenta.
    session.clear();
    await tester.pumpAndSettle();
    session.establish(
      account: fakeAccount,
      memberships: [membership(ranchOne), membership(ranchTwo)],
    );
    await tester.pumpAndSettle();
    await unlockTestSession(tester);
    await openAccountTab(tester);
    expect(find.text(pendingCreationTitle), findsOneWidget);
    expect(service.calls, hasLength(1));
  });

  for (final (label, outcome, pendingAfter) in [
    ('creado', null, false),
    ('desconocido', unknownOutcome, true),
  ]) {
    testWidgets('cambio de cuenta con el alta en curso (resultado $label): la '
        'otra cuenta no gana el vínculo ni ve avisos', (tester) async {
      final session = twoRanchSession()..selectRanch(ranchOne.id);
      addTearDown(session.dispose);
      final service = FakeRanchService()
        ..pending = Completer<RanchCreationResult>();
      final waiting = service.pending!;
      await pumpOviApp(
        tester,
        session: session,
        ranchService: service,
        sessionNavigation: ownerAuthorizedSessionNavigation(session),
      );
      await openAccountTab(tester);
      await scrollTo(tester, createRanchButton());
      await tester.tap(createRanchButton());
      await tester.pumpAndSettle();
      await fillRequired(tester);
      await tapSubmit(tester, settle: false);
      expect(service.calls, hasLength(1));

      session.establish(
        account: longAccount,
        memberships: [membership(ranchTwo)],
        activeRanchId: ranchTwo.id,
      );
      await tester.pumpAndSettle();
      // El formulario de la otra cuenta se cerró.
      expect(find.byType(CreateRanchPage), findsNothing);

      waiting.complete(outcome ?? createdFrom(service.calls.single.draft));
      await tester.pumpAndSettle();

      final other = session.state as ActiveSession;
      expect(other.account.id, longAccount.id);
      expect(other.memberships.map((m) => m.ranch.id), [ranchTwo.id]);
      expect(other.activeRanch, ranchTwo);
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      expect(find.textContaining(newRanchName), findsNothing);
      await unlockTestSession(tester);
      // Ni en el inicio ni en «Cuenta y rancho» aparece nada del alta.
      expect(find.textContaining('Rancho creado'), findsNothing);
      expect(find.text(coincidenceTitle), findsNothing);
      expect(find.textContaining(newRanchName), findsNothing);
      await openAccountTab(tester);
      expect(find.textContaining('Rancho creado'), findsNothing);
      expect(find.text(pendingCreationTitle), findsNothing);
      expect(find.text(coincidenceTitle), findsNothing);
      expect(find.textContaining(newRanchName), findsNothing);

      // El alta de la primera cuenta se resolvió según el resultado.
      session.establish(
        account: fakeAccount,
        memberships: [membership(ranchOne), membership(ranchTwo)],
      );
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      expect(find.textContaining('Rancho creado'), findsNothing);
      await openAccountTab(tester);
      expect(
        find.text(pendingCreationTitle),
        pendingAfter ? findsOneWidget : findsNothing,
      );
      expect(service.calls, hasLength(1));
    });
  }

  testWidgets('sin coincidencia no aparece la advertencia', (tester) async {
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    await pumpOviApp(
      tester,
      session: session,
      ranchService: FakeRanchService(),
      sessionNavigation: ownerAuthorizedSessionNavigation(session),
    );
    await openAccountTab(tester);
    await createRanchFromAccount(tester);
    await unlockTestSession(tester);
    expect(find.text(createdTitle(newRanchName)), findsOneWidget);
    expect(find.text(coincidenceTitle), findsNothing);
  });

  testWidgets('cambiar de rancho anuncia el cambio', (tester) async {
    final handle = tester.ensureSemantics();
    final clock = _ManualClock();
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    await pumpOviApp(
      tester,
      session: session,
      sessionNavigation: testSessionNavigation(session, clock: clock),
    );
    await openAccountTab(tester);

    await tester.tap(find.text('Rancho Ficticio Dos'));
    await tester.pumpAndSettle();
    // El cambio bloquea la sesión (MOB-006); el aviso espera al desbloqueo.
    expect(find.text('Sesión bloqueada'), findsOneWidget);
    expect(find.textContaining('Ahora trabajas en'), findsNothing);
    await unlockTestSession(tester);

    const announced = 'Ahora trabajas en Rancho Ficticio Dos.';
    expect(find.text(announced), findsOneWidget);
    // El aviso es una región viva: se anuncia al aparecer.
    final liveRegion = find.ancestor(
      of: find.text(announced),
      matching: find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.liveRegion == true,
      ),
    );
    expect(liveRegion, findsWidgets);
    expect(
      tester.getSemantics(liveRegion.first).flagsCollection.isLiveRegion,
      isTrue,
    );
    expect(find.text('Rancho activo: Rancho Ficticio Dos'), findsOneWidget);
    expect((session.state as ActiveSession).effectivePermissions, {
      'PERMISO_PRUEBA_B',
    });

    // Se descarta y no reaparece en otra reconstrucción.
    final dismiss = find.text(ranchChangeNoticeDismissLabel);
    await tester.ensureVisible(dismiss);
    await tester.pumpAndSettle();
    expect(dismiss.hitTestable(), findsOneWidget);
    await tester.tap(dismiss);
    await tester.pumpAndSettle();
    expect(find.text(announced), findsNothing);
    await openAccountTab(tester);
    await tester.tap(find.text('Inicio'));
    await tester.pumpAndSettle();
    expect(find.text(announced), findsNothing);

    // Tampoco tras un bloqueo posterior sin cambio de sesión.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    clock.elapsed = const Duration(minutes: 5);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Sesión bloqueada'), findsOneWidget);
    await unlockTestSession(tester);
    expect(find.text('Rancho activo: Rancho Ficticio Dos'), findsOneWidget);
    expect(find.textContaining('Ahora trabajas en'), findsNothing);

    // Tocar el rancho que ya está activo no cambia ni anuncia nada.
    await openAccountTab(tester);
    await tester.tap(find.text('Rancho Ficticio Dos'));
    await tester.pumpAndSettle();
    expect(find.text('Sesión bloqueada'), findsNothing);
    expect(find.textContaining('Ahora trabajas en'), findsNothing);
    handle.dispose();
  });

  testWidgets('el aviso de cambio de rancho no se muestra a otra cuenta', (
    tester,
  ) async {
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    await pumpOviApp(tester, session: session);
    await openAccountTab(tester);

    await tester.tap(find.text('Rancho Ficticio Dos'));
    await tester.pumpAndSettle();
    expect(find.text('Sesión bloqueada'), findsOneWidget);

    // Antes de desbloquear, la sesión pasa a otra cuenta con el mismo
    // rancho activo.
    session.establish(
      account: longAccount,
      memberships: [membership(ranchTwo)],
      activeRanchId: ranchTwo.id,
    );
    await tester.pumpAndSettle();
    await unlockTestSession(tester);
    expect(find.text('Rancho activo: Rancho Ficticio Dos'), findsOneWidget);
    expect(find.textContaining('Ahora trabajas en'), findsNothing);

    // Al volver la primera cuenta el aviso tampoco reaparece: se descartó.
    session.establish(
      account: fakeAccount,
      memberships: [membership(ranchOne), membership(ranchTwo)],
      activeRanchId: ranchTwo.id,
    );
    await tester.pumpAndSettle();
    await unlockTestSession(tester);
    expect(find.textContaining('Ahora trabajas en'), findsNothing);
  });
}
