// «Cuenta y rancho»: crear ranchos y cambiar de contexto autorizado
// (RF-02, RF-04, A-02, A-03; REGLAS_DE_NEGOCIO 2.1 y 2.4).

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/pages/account_ranch_page.dart';
import 'package:ovimobile/ranches/create_ranch_page.dart';
import 'package:ovimobile/ranches/ranch_models.dart';
import 'package:ovimobile/ranches/ranch_service.dart';
import 'package:ovimobile/session/session_controller.dart';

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

const unknownOutcome = RanchCreationFailed(
  message: UserMessage(
    title: 'El servidor de OviApp tardó demasiado en responder.',
    action: 'Intenta de nuevo en unos minutos.',
  ),
  outcomeUnknown: true,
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
    expect(createRanchButton(), findsOneWidget);
  });

  testWidgets('con la API configurada se ofrece crear rancho', (tester) async {
    final session = twoRanchSession();
    addTearDown(session.dispose);
    await pumpOviApp(tester, session: session);
    await openAccountTab(tester);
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
    await pumpOviApp(tester, session: session, ranchService: service);
    await openAccountTab(tester);

    await createRanchFromAccount(tester);

    expect(service.calls, hasLength(1));
    expect(find.text('Rancho activo: $newRanchName'), findsOneWidget);
    expect(
      find.text('Rancho creado. Ahora trabajas en $newRanchName.'),
      findsOneWidget,
    );
    final state = session.state as ActiveSession;
    expect(state.activeRanch?.name, newRanchName);
    expect(state.activeMembership?.profile, 'OWNER');
    expect(state.effectivePermissions, isEmpty);
    expect(state.memberships, hasLength(3));
    await scrollTo(tester, find.text('Perfil: Dueño · Rancho activo'));
    expect(find.text('Perfil: Dueño · Rancho activo'), findsOneWidget);
    expect(find.text(coincidenceTitle), findsNothing);
    expect(find.textContaining('rancho-ficticio-nuevo'), findsNothing);
  });

  testWidgets('cuenta sin ranchos puede crear el primero', (tester) async {
    final session = SessionController()
      ..establish(account: fakeAccount, memberships: const []);
    addTearDown(session.dispose);
    await pumpOviApp(
      tester,
      session: session,
      ranchService: FakeRanchService(),
    );
    await openAccountTab(tester);
    expect(
      find.textContaining('Puedes crear tu propio rancho'),
      findsOneWidget,
    );

    await createRanchFromAccount(tester);
    expect(find.text('Rancho activo: $newRanchName'), findsOneWidget);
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
    await pumpOviApp(tester, session: session, ranchService: service);
    await openAccountTab(tester);
    await scrollTo(tester, createRanchButton());
    await tester.tap(createRanchButton());
    await tester.pumpAndSettle();
    await fillRequired(tester);
    await enterRanchField(tester, 'UPP (opcional)', _sharedUpp);
    await tapSubmit(tester);

    // El servicio sí comparó con el rancho ajeno.
    expect(service.coincidences, 1);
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

    await tester.tap(find.text('Entendido'));
    await tester.pumpAndSettle();
    expect(find.text(coincidenceTitle), findsNothing);
  });

  testWidgets('un alta sin resultado conocido deja un aviso en «Cuenta y '
      'rancho» que lleva a reintentarla', (tester) async {
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    final service = FakeRanchService()..results.add(unknownOutcome);
    await pumpOviApp(tester, session: session, ranchService: service);
    await openAccountTab(tester);
    expect(find.text(pendingCreationTitle), findsNothing);

    await startCreationAndLeave(tester);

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
    expect(find.text(pendingCreationTitle), findsNothing);
    expect(
      find.text('Rancho creado. Ahora trabajas en $newRanchName.'),
      findsOneWidget,
    );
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
      await pumpOviApp(tester, session: session, ranchService: service);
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
    );
    await openAccountTab(tester);
    await createRanchFromAccount(tester);
    expect(find.text(coincidenceTitle), findsNothing);
  });

  testWidgets('cambiar de rancho anuncia el cambio', (tester) async {
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    await pumpOviApp(tester, session: session);
    await openAccountTab(tester);

    await tester.tap(find.text('Rancho Ficticio Dos'));
    await tester.pump();
    expect(find.text('Ahora trabajas en Rancho Ficticio Dos.'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Ahora trabajas en Rancho Ficticio Dos.')),
      isNotNull,
    );
    await tester.pumpAndSettle();
    expect(find.text('Rancho activo: Rancho Ficticio Dos'), findsOneWidget);
    expect((session.state as ActiveSession).effectivePermissions, {
      'PERMISO_PRUEBA_B',
    });

    // Tocar el rancho que ya está activo no anuncia nada nuevo.
    ScaffoldMessenger.of(tester.element(find.byType(AccountRanchPage)))
        .removeCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rancho Ficticio Dos'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Ahora trabajas en'), findsNothing);
  });
}
