// «Personas» para quien administra el rancho: invitar por teléfono y
// gestionar invitaciones pendientes, aceptadas y caducadas (MOB-008, RF-04,
// A-01 y A-03; REGLAS_DE_NEGOCIO 2.1 a 2.3; ADR-004 y ADR-005).

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/people/invite_person_page.dart';
import 'package:ovimobile/people/people_entry.dart';
import 'package:ovimobile/people/people_models.dart';
import 'package:ovimobile/people/people_page.dart';
import 'package:ovimobile/people/people_service.dart';
import 'package:ovimobile/people/people_widgets.dart';

import '../support/fixtures.dart';
import '../support/pending_intent_fakes.dart';
import '../support/people_fakes.dart';

/// Título del aviso de una invitación en duda a [fakePhone].
const inviteInDoubtTitle =
    'No sabemos si se aplicó la invitación a $fakePhone como trabajador.';

Future<void> chooseProfile(WidgetTester tester, String label) async {
  await scrollPeopleTo(tester, find.byKey(const ValueKey('perfil-invitado')));
  await tester.tap(find.byKey(const ValueKey('perfil-invitado')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Finder permissionBox(String code) => find.byKey(ValueKey('facultad-$code'));

/// Abre el formulario, captura teléfono, perfil trabajador y una facultad,
/// y confirma.
Future<void> inviteWorker(WidgetTester tester) async {
  await tapPeople(tester, find.text(invitePersonLabel));
  expect(find.byType(InvitePersonPage), findsOneWidget);
  await tester.enterText(
    find.widgetWithText(TextField, 'Teléfono de la persona'),
    '+52 00 0000 00001',
  );
  await chooseProfile(tester, 'Trabajador');
  await tapPeople(tester, permissionBox('animals.view'));
  await tapPeople(tester, find.text(reviewInvitationLabel));
  await tapDialog(tester, confirmInvitationLabel);
}

void main() {
  group('Entrada a «Personas»', () {
    testWidgets('sin sesión no se ofrece', (tester) async {
      await pumpOviApp(tester, peopleService: FakePeopleServer());
      await tester.tap(find.text('Cuenta y rancho'));
      await tester.pumpAndSettle();
      expect(find.text(peopleEntryLabel), findsNothing);
    });

    testWidgets('sin servidor configurado no se ofrece', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      await pumpOviApp(tester, session: session, config: ApiConfig.parse(''));
      await tester.tap(find.text('Cuenta y rancho'));
      await tester.pumpAndSettle();
      expect(find.text(peopleEntryLabel), findsNothing);
    });

    testWidgets('es el mismo menú para quien administra y para quien no', (
      tester,
    ) async {
      for (final permissions in [
        ownerPermissions,
        const {'animals.view'},
      ]) {
        final session = peopleSession(permissions: permissions);
        await pumpPeopleApp(
          tester,
          session: session,
          server: FakePeopleServer(),
        );
        await openPeople(tester);
        expect(find.text('Invitaciones para ti'), findsOneWidget);
        expect(find.text(peopleOnlineOnlyMessage), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        session.dispose();
      }
    });
  });

  group('Se habilita por concesión, no por perfil (A-03)', () {
    testWidgets('un trabajador sin la concesión solo ve su propio acceso y '
        'la aplicación no consulta personas del rancho', (tester) async {
      final session = peopleSession(
        account: workerAccount,
        profile: 'WORKER',
        permissions: const {'animals.view', 'weights.capture'},
      );
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        members: [fakeMember(userId: ownerAccount.id, profile: 'OWNER')],
        sent: [fakeInvitation()],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);

      expect(find.text('Tu acceso en ${peopleRanch.name}'), findsOneWidget);
      expect(find.text('Perfil: Trabajador'), findsOneWidget);
      expect(find.text('• Capturar pesos'), findsOneWidget);
      expect(
        find.text('No administras personas en este rancho.'),
        findsOneWidget,
      );
      expect(find.text(invitePersonLabel), findsNothing);
      expect(find.text('Personas de ${peopleRanch.name}'), findsNothing);
      expect(find.text(fakePhone), findsNothing);
      // Ni siquiera se piden: no hay datos ajenos que filtrar.
      expect(server.reads, ['own']);
      expect(server.received, isEmpty);
    });

    testWidgets('un dueño sin la concesión tampoco administra', (tester) async {
      final session = peopleSession(permissions: const {'animals.view'});
      addTearDown(session.dispose);
      final server = FakePeopleServer();
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      expect(find.text('Perfil: Dueño'), findsOneWidget);
      expect(find.text(invitePersonLabel), findsNothing);
      expect(server.reads, ['own']);
    });

    testWidgets('con la concesión se administra aunque el perfil no sea '
        'dueño, pero invitar a otro dueño es solo de un dueño', (tester) async {
      final session = peopleSession(
        account: workerAccount,
        profile: 'WORKER',
        permissions: const {'members.manage', 'animals.view'},
      );
      addTearDown(session.dispose);
      final server = FakePeopleServer();
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      expect(find.text('Personas de ${peopleRanch.name}'), findsOneWidget);

      await tapPeople(tester, find.text(invitePersonLabel));
      await tester.tap(find.byKey(const ValueKey('perfil-invitado')));
      await tester.pumpAndSettle();
      expect(find.text('Trabajador'), findsWidgets);
      expect(find.text('Veterinario particular'), findsWidgets);
      expect(find.text('Dueño'), findsNothing);
    });

    testWidgets('lo consultado en un rancho no aparece al cambiar a otro', (
      tester,
    ) async {
      final session = peopleSession(secondRanch: true);
      addTearDown(session.dispose);
      final server = FakePeopleServer(sent: [fakeInvitation()]);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await scrollPeopleTo(tester, find.text(fakePhone));
      expect(find.text(fakePhone), findsOneWidget);

      // Cambiar de rancho bloquea y reinicia la navegación (MOB-006).
      session.selectRanch(otherPeopleRanch.id);
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      server.reads.clear();
      await openPeople(tester);

      expect(
        find.text('Tu acceso en ${otherPeopleRanch.name}'),
        findsOneWidget,
      );
      expect(find.text(fakePhone), findsNothing);
      expect(find.text(invitePersonLabel), findsNothing);
      // Los permisos no se arrastran: en el otro rancho no administra.
      expect(server.reads, ['own']);
    });
  });

  group('Personas e invitaciones del rancho', () {
    testWidgets('una invitación pendiente no aparece entre las personas con '
        'acceso; las enviadas se agrupan por estado', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        officialOwnerId: ownerAccount.id,
        members: [
          fakeMember(
            userId: ownerAccount.id,
            profile: 'OWNER',
            permissions: ownerPermissions,
          ),
          fakeMember(userId: workerAccount.id),
        ],
        sent: [
          fakeInvitation(phone: fakePhone),
          fakeInvitation(
            phone: otherFakePhone,
            status: InvitationStatus.accepted,
          ),
          fakeInvitation(
            phone: '+5200000000003',
            status: InvitationStatus.expired,
          ),
          fakeInvitation(phone: null, status: InvitationStatus.cancelled),
        ],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);

      expect(find.text('Dueño (tú)'), findsOneWidget);
      expect(find.text('Trabajador'), findsOneWidget);
      expect(find.textContaining('Dueño oficial'), findsOneWidget);

      await scrollPeopleTo(tester, find.text('Pendientes (1)'));
      expect(
        find.textContaining('Sin acceso hasta que acepte'),
        findsOneWidget,
      );
      await scrollPeopleTo(tester, find.text('Aceptadas (1)'));
      await scrollPeopleTo(tester, find.text('Caducadas (1)'));
      expect(find.textContaining('No dio acceso'), findsWidgets);
      await scrollPeopleTo(tester, find.text('Canceladas (1)'));
      // El servidor no entregó ese teléfono: no se inventa.
      expect(find.text('teléfono no disponible'), findsOneWidget);
      // Ningún identificador interno a la vista.
      expect(find.textContaining(workerAccount.id), findsNothing);
    });

    testWidgets('si las consultas fallan no se ofrece ninguna acción y se '
        'puede reintentar', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(sent: [fakeInvitation()])
        ..readsUnavailable = true;
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);

      expect(
        find.text('No fue posible comunicarse con el servidor de OviApp.'),
        findsWidgets,
      );
      expect(find.text(invitePersonLabel), findsNothing);
      expect(find.text(fakePhone), findsNothing);
      expect(find.text(resendInvitationLabel), findsNothing);

      server.readsUnavailable = false;
      // Reintentar vuelve a consultar todo, también los límites de los
      // perfiles, sin los que no se ofrece invitar.
      await tapPeople(tester, find.text('Reintentar').first);
      await scrollPeopleTo(tester, find.text(invitePersonLabel));
      expect(find.text(invitePersonLabel), findsOneWidget);
      expect(server.received, isEmpty);
    });

    testWidgets('sin los límites de los perfiles no se puede invitar', (
      tester,
    ) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer()..profiles = null;
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await scrollPeopleTo(tester, find.text('Por ahora no se puede invitar.'));
      expect(find.text(invitePersonLabel), findsNothing);
    });
  });

  group('Invitar por teléfono', () {
    testWidgets('nada viene preseleccionado y se validan teléfono y perfil', (
      tester,
    ) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer();
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await tapPeople(tester, find.text(invitePersonLabel));

      expect(find.text('Elige un perfil'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNothing);
      await tapPeople(tester, find.text(reviewInvitationLabel));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Elige un perfil.'), findsOneWidget);
      expect(find.textContaining('con + y código de país, hasta'), findsOne);

      // Sin «+» no se supone un país.
      await tester.enterText(
        find.widgetWithText(TextField, 'Teléfono de la persona'),
        '3300000001',
      );
      await chooseProfile(tester, 'Trabajador');
      await tapPeople(tester, find.text(reviewInvitationLabel));
      expect(find.byType(AlertDialog), findsNothing);
      expect(server.received, isEmpty);
    });

    testWidgets('solo se ofrecen las facultades que el perfil admite y que '
        'quien invita puede conceder', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      await pumpPeopleApp(tester, session: session, server: FakePeopleServer());
      await openPeople(tester);
      await tapPeople(tester, find.text(invitePersonLabel));
      await chooseProfile(tester, 'Trabajador');

      // Dentro del perfil trabajador y concedidas a quien invita.
      await scrollPeopleTo(tester, permissionBox('weights.capture'));
      for (final code in [
        'animals.view',
        'animals.create',
        'weights.capture',
      ]) {
        final box = tester.widget<CheckboxListTile>(permissionBox(code));
        expect(box.value, isFalse, reason: 'nada preseleccionado');
        expect(box.onChanged, isNotNull);
      }
      // Dentro del perfil, pero quien invita no la tiene.
      await scrollPeopleTo(tester, permissionBox('health.capture'));
      expect(
        tester
            .widget<CheckboxListTile>(permissionBox('health.capture'))
            .onChanged,
        isNull,
      );
      expect(find.text(notHeldByGrantorMessage), findsOneWidget);
      // Fuera del perfil trabajador: ni administrar personas ni finanzas.
      expect(permissionBox('members.manage'), findsNothing);
      expect(permissionBox('finance.view'), findsNothing);

      // Las facultades profesionales del veterinario son de su perfil.
      await chooseProfile(tester, 'Veterinario particular');
      await scrollPeopleTo(tester, permissionBox('health.edit'));
      expect(
        tester.widget<CheckboxListTile>(permissionBox('health.edit')).onChanged,
        isNotNull,
      );
      // Cambiar de perfil no arrastra la selección anterior.
      await chooseProfile(tester, 'Trabajador');
      await tapPeople(tester, permissionBox('animals.view'));
      await chooseProfile(tester, 'Dueño');
      await scrollPeopleTo(tester, permissionBox('animals.view'));
      expect(
        tester.widget<CheckboxListTile>(permissionBox('animals.view')).value,
        isFalse,
      );
    });

    testWidgets('la confirmación dice qué va a pasar; al confirmar se envía '
        'una sola operación y la invitación queda pendiente, sin acceso', (
      tester,
    ) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        members: [fakeMember(userId: ownerAccount.id, profile: 'OWNER')],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await tapPeople(tester, find.text(invitePersonLabel));
      await tester.enterText(
        find.widgetWithText(TextField, 'Teléfono de la persona'),
        '+52 00 0000 00001',
      );
      await chooseProfile(tester, 'Trabajador');
      await tapPeople(tester, permissionBox('animals.view'));
      await tapPeople(tester, find.text(reviewInvitationLabel));

      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.text(
            'Vas a invitar a $fakePhone a ${peopleRanch.name} como '
            'trabajador.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.text('• Consultar animales e inventario'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('vence en 7 días'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('no envía SMS, WhatsApp ni correo'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('hasta que la acepte'),
        ),
        findsOneWidget,
      );
      // Todavía no salió nada del teléfono.
      expect(server.received, isEmpty);

      // Volver no envía nada.
      await tester.tap(find.text('Volver'));
      await tester.pumpAndSettle();
      expect(server.received, isEmpty);
      expect(find.byType(InvitePersonPage), findsOneWidget);

      await tapPeople(tester, find.text(reviewInvitationLabel));
      await tapDialog(tester, confirmInvitationLabel);

      expect(find.byType(InvitePersonPage), findsNothing);
      final operation = server.received.single;
      expect(operation.kind, PeopleOperationKind.invite);
      expect(operation.toRequestBody(), {
        'operation_id': operation.operationId,
        'telefono': fakePhone,
        'profile': 'WORKER',
        'permissions': ['animals.view'],
      });
      expect(
        find.text('Invitación registrada para $fakePhone.'),
        findsOneWidget,
      );
      await scrollPeopleTo(tester, find.text('Pendientes (1)'));
      expect(find.text(fakePhone), findsOneWidget);
      // Sin acceso antes de aceptar: no hay una persona nueva en el rancho.
      expect(server.members, hasLength(1));
      expect(find.text('Trabajador'), findsNothing);
    });

    testWidgets('un rechazo del servidor se muestra junto al campo y deja '
        'corregir', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer()
        ..results.add(
          const PeopleWriteRejected(
            fieldMessages: {'telefono': 'El teléfono es inválido.'},
          ),
        );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await inviteWorker(tester);

      expect(find.byType(InvitePersonPage), findsOneWidget);
      expect(find.text('El teléfono es inválido.'), findsOneWidget);
      // Rechazo conocido: no queda nada pendiente y se puede corregir.
      await tapPeople(tester, find.text(reviewInvitationLabel));
      await tapDialog(tester, confirmInvitationLabel);
      expect(find.byType(InvitePersonPage), findsNothing);
      expect(server.received, hasLength(2));
      expect(
        server.received[1].operationId,
        isNot(server.received[0].operationId),
      );
    });

    testWidgets('si ya hay una pendiente para ese teléfono lo dice y no crea '
        'otra', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer()
        ..results.add(
          const PeopleWriteFailed(
            message: UserMessage(
              title: 'Ya hay una invitación pendiente para ese teléfono.',
              action: 'No se creó otra.',
            ),
            kind: PeopleFailureKind.stateConflict,
          ),
        );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await inviteWorker(tester);
      expect(
        find.text('Ya hay una invitación pendiente para ese teléfono.'),
        findsOneWidget,
      );
      expect(find.textContaining('No se registró la invitación'), findsOne);
    });
  });

  group('Límites de los perfiles', () {
    testWidgets('con un perfil cuyos límites el servidor no informó no se '
        'puede invitar', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer()
        ..profiles = PermissionProfiles([
          PermissionProfile(
            code: 'WORKER',
            version: '1.0',
            permissions: {'animals.view'},
          ),
        ]);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await tapPeople(tester, find.text(invitePersonLabel));
      await tester.enterText(
        find.widgetWithText(TextField, 'Teléfono de la persona'),
        fakePhone,
      );
      await chooseProfile(tester, 'Veterinario particular');

      await scrollPeopleTo(tester, find.text(profileWithoutLimitsMessage));
      await tapPeople(tester, find.text(reviewInvitationLabel));
      expect(find.byType(AlertDialog), findsNothing);
      expect(server.received, isEmpty);
    });

    testWidgets('con 429 la invitación no se registra ni se guarda para '
        'después', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer()
        ..results.add(
          const PeopleWriteFailed(
            message: UserMessage(
              title: 'Se hicieron demasiadas solicitudes en poco tiempo.',
              action: 'Espera unos minutos antes de intentar de nuevo.',
            ),
            kind: PeopleFailureKind.notProcessed,
          ),
        );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await inviteWorker(tester);

      expect(find.byType(InvitePersonPage), findsOneWidget);
      expect(find.textContaining('No se registró la invitación'), findsOne);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text(resolvePendingLabel), findsNothing);
      expect(find.textContaining('No sabemos'), findsNothing);
    });
  });

  group('Resultado desconocido (ADR-005)', () {
    testWidgets('la invitación queda en duda fuera del formulario y no se '
        'puede repetir para ese teléfono', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer()..loseNextResponse = true;
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await inviteWorker(tester);

      // De vuelta en «Personas», con la acción conservada.
      expect(find.byType(InvitePersonPage), findsNothing);
      expect(find.text(inviteInDoubtTitle), findsOneWidget);
      expect(find.text(resolvePendingLabel), findsOneWidget);
      expect(find.textContaining('no se registró'), findsNothing);
      expect(server.order, ['send']);

      // Capturar lo mismo otra vez no envía una operación nueva.
      await tapPeople(tester, find.text(invitePersonLabel));
      await tester.enterText(
        find.widgetWithText(TextField, 'Teléfono de la persona'),
        fakePhone,
      );
      await chooseProfile(tester, 'Trabajador');
      await tapPeople(tester, find.text(reviewInvitationLabel));
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text('Ya hay una acción sin resultado para ese teléfono.'),
        findsOneWidget,
      );
      expect(server.received, hasLength(1));
    });

    testWidgets('al retomarla se consulta primero el acuse; si confirma, no '
        'se reenvía', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer()..loseNextResponse = true;
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await inviteWorker(tester);

      await tapPeople(tester, find.text(resolvePendingLabel));

      expect(server.order, ['send', 'lookup']);
      expect(server.lookups.single, server.received.single.operationId);
      expect(server.sent, hasLength(1));
      expect(find.text(inviteInDoubtTitle), findsNothing);
      expect(
        find.text('Invitación registrada para $fakePhone.'),
        findsOneWidget,
      );
      expect(find.textContaining('ya se había aplicado'), findsOneWidget);
    });

    testWidgets('solo si el servidor no tiene acuse (404) se reenvía la '
        'misma operación, con el mismo identificador y contenido', (
      tester,
    ) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      // Llegó al servidor, pero no se aplicó ni hubo respuesta utilizable.
      final server = FakePeopleServer()..results.add(unknownPeopleOutcome);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await inviteWorker(tester);
      expect(find.text(inviteInDoubtTitle), findsOneWidget);

      await tapPeople(tester, find.text(resolvePendingLabel));

      expect(server.order, ['send', 'lookup', 'send']);
      expect(server.received, hasLength(2));
      expect(server.received[1].operationId, server.received[0].operationId);
      expect(
        server.received[1].toRequestBody(),
        server.received[0].toRequestBody(),
      );
      expect(server.sent, hasLength(1));
      expect(find.text(inviteInDoubtTitle), findsNothing);
    });

    testWidgets('si la consulta del acuse falla, la acción se conserva y no '
        'se envía nada', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer()
        ..loseNextResponse = true
        ..lookupUnavailable = true;
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await inviteWorker(tester);

      await tapPeople(tester, find.text(resolvePendingLabel));

      expect(server.order, ['send', 'lookup']);
      await scrollPeopleTo(tester, find.text(inviteInDoubtTitle));
      expect(find.text(inviteInDoubtTitle), findsOneWidget);
      expect(find.text(resolvePendingLabel), findsOneWidget);
    });

    testWidgets('la acción en duda sobrevive al cierre de la aplicación y, '
        'al volver, su acuse se consulta solo, sin reenviar', (tester) async {
      final store = MemoryPendingIntentStore();
      final server = FakePeopleServer()..loseNextResponse = true;
      final first = peopleSession();
      await pumpPeopleApp(tester, session: first, server: server, store: store);
      await openPeople(tester);
      await inviteWorker(tester);
      expect(find.text(inviteInDoubtTitle), findsOneWidget);
      expect(store.entries, hasLength(1));

      // «Reinicio del proceso»: otra instancia sobre el mismo teléfono.
      await tester.pumpWidget(const SizedBox());
      first.dispose();
      final second = peopleSession();
      addTearDown(second.dispose);
      await pumpPeopleApp(
        tester,
        session: second,
        server: server,
        store: store,
      );
      await openPeople(tester);

      expect(server.order, ['send', 'lookup']);
      expect(find.text(inviteInDoubtTitle), findsNothing);
      expect(
        find.textContaining('El servidor confirmó la invitación a $fakePhone'),
        findsOneWidget,
      );
      expect(store.entries, isEmpty);
      expect(server.sent, hasLength(1));
    });

    testWidgets('lo que quedó en duda en un rancho no se consulta ni se '
        'muestra con otro rancho activo ni en el área de cuenta: solo se '
        'cuenta (RNF-02)', (tester) async {
      final store = MemoryPendingIntentStore();
      final server = FakePeopleServer()..loseNextResponse = true;
      final first = peopleSession(secondRanch: true);
      await pumpPeopleApp(tester, session: first, server: server, store: store);
      await openPeople(tester);
      await inviteWorker(tester);
      expect(find.text(inviteInDoubtTitle), findsOneWidget);

      // Otro proceso, con el otro rancho activo.
      await tester.pumpWidget(const SizedBox());
      first.dispose();
      final second = peopleSession(secondRanch: true)
        ..selectRanch(otherPeopleRanch.id);
      await pumpPeopleApp(
        tester,
        session: second,
        server: server,
        store: store,
      );
      await openPeople(tester);

      expect(
        find.text('Hay 1 acción sin resultado en otro rancho.'),
        findsOneWidget,
      );
      expect(find.textContaining(fakePhone), findsNothing);
      expect(find.text(resolvePendingLabel), findsNothing);
      expect(server.lookups, isEmpty);

      // La misma cuenta, ya sin ningún vínculo (área de cuenta).
      await tester.pumpWidget(const SizedBox());
      second.dispose();
      final third = accountOnlySession(account: ownerAccount);
      addTearDown(third.dispose);
      await pumpPeopleApp(tester, session: third, server: server, store: store);
      await openPeople(tester);

      expect(
        find.text('Hay 1 acción sin resultado en otro rancho.'),
        findsOneWidget,
      );
      expect(find.textContaining(fakePhone), findsNothing);
      expect(server.lookups, isEmpty);
      expect(store.entries, hasLength(1));
    });

    testWidgets('lo que quedó en duda con una cuenta no se muestra ni se '
        'consulta con otra', (tester) async {
      final store = MemoryPendingIntentStore();
      final server = FakePeopleServer()..loseNextResponse = true;
      final first = peopleSession();
      await pumpPeopleApp(tester, session: first, server: server, store: store);
      await openPeople(tester);
      await inviteWorker(tester);

      await tester.pumpWidget(const SizedBox());
      first.dispose();
      final other = peopleSession(account: coOwnerAccount);
      addTearDown(other.dispose);
      await pumpPeopleApp(tester, session: other, server: server, store: store);
      await openPeople(tester);

      expect(find.text(inviteInDoubtTitle), findsNothing);
      expect(find.text(resolvePendingLabel), findsNothing);
      expect(server.lookups, isEmpty);
      expect(store.entries, hasLength(1));
    });
  });

  group('Gestionar invitaciones enviadas', () {
    testWidgets('cancelar una pendiente exige motivo y confirma antes de '
        'enviar', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final invitation = fakeInvitation(version: 3);
      final server = FakePeopleServer(sent: [invitation]);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);

      await tapPeople(tester, find.text(cancelInvitationLabel));
      expect(find.textContaining('ya no podrá aceptarse'), findsOneWidget);
      await tapDialog(tester, cancelInvitationLabel);
      expect(find.text('Escribe el motivo.'), findsOneWidget);
      await enterReason(tester, 'corto');
      await tapDialog(tester, cancelInvitationLabel);
      expect(find.text('Escribe al menos 10 caracteres.'), findsOneWidget);
      expect(server.received, isEmpty);

      await enterReason(tester, '  Se capturó un teléfono equivocado  ');
      await tapDialog(tester, cancelInvitationLabel);

      final operation = server.received.single;
      expect(operation.kind, PeopleOperationKind.cancelInvitation);
      expect(operation.toRequestBody(), {
        'operation_id': operation.operationId,
        'base_version': 3,
        'motivo': 'Se capturó un teléfono equivocado',
      });
      expect(find.text('Se canceló la invitación a $fakePhone.'), findsOne);
      await scrollPeopleTo(tester, find.text('Canceladas (1)'));
      expect(find.text('Pendientes (1)'), findsNothing);
      // Una cancelada ya no ofrece acciones.
      expect(find.text(resendInvitationLabel), findsNothing);
      expect(find.text(cancelInvitationLabel), findsNothing);
    });

    testWidgets('reenviar una caducada le da nueva vigencia y avisa que no '
        'sale ningún mensaje', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        sent: [fakeInvitation(status: InvitationStatus.expired, version: 2)],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);

      // Una caducada se reenvía, pero no se cancela.
      await scrollPeopleTo(tester, find.text('Caducadas (1)'));
      expect(find.text(cancelInvitationLabel), findsNothing);
      await tapPeople(tester, find.text(resendInvitationLabel));
      expect(find.textContaining('vigencia nueva de 7 días'), findsOneWidget);
      expect(
        find.textContaining('no envía SMS, WhatsApp ni correo'),
        findsOneWidget,
      );
      await tapDialog(tester, resendInvitationLabel);

      final operation = server.received.single;
      expect(operation.kind, PeopleOperationKind.resendInvitation);
      expect(operation.toRequestBody(), {
        'operation_id': operation.operationId,
        'base_version': 2,
      });
      expect(
        find.text('La invitación a $fakePhone tiene nueva vigencia.'),
        findsOneWidget,
      );
      await scrollPeopleTo(tester, find.text('Pendientes (1)'));
      expect(find.text('Caducadas (1)'), findsNothing);
    });

    testWidgets('las aceptadas, rechazadas y canceladas no ofrecen acciones', (
      tester,
    ) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        sent: [
          fakeInvitation(status: InvitationStatus.accepted),
          fakeInvitation(status: InvitationStatus.rejected),
          fakeInvitation(status: InvitationStatus.cancelled),
          fakeInvitation(status: InvitationStatus.unknown),
        ],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await scrollPeopleTo(tester, find.text('Con estado no reconocido (1)'));
      expect(find.text(resendInvitationLabel), findsNothing);
      expect(find.text(cancelInvitationLabel), findsNothing);
    });

    testWidgets('una cancelación en duda bloquea otras acciones sobre esa '
        'invitación, no sobre las demás', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        sent: [
          fakeInvitation(phone: fakePhone),
          fakeInvitation(phone: otherFakePhone),
        ],
      )..loseNextResponse = true;
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);

      await scrollPeopleTo(tester, find.text(fakePhone));
      final cancel = find.text(cancelInvitationLabel).first;
      await tester.ensureVisible(cancel);
      await tester.pumpAndSettle();
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      await enterReason(tester, 'Se capturó un teléfono equivocado');
      await tapDialog(tester, cancelInvitationLabel);
      expect(
        find.text(
          'No sabemos si se aplicó la cancelación de la invitación a '
          '$fakePhone.',
        ),
        findsOneWidget,
      );

      // El servidor ya la muestra cancelada; la otra sigue disponible.
      await scrollPeopleTo(tester, find.text('Pendientes (1)'));
      final resend = find.widgetWithText(OutlinedButton, resendInvitationLabel);
      expect(tester.widget<OutlinedButton>(resend).onPressed, isNotNull);
      expect(server.received, hasLength(1));
    });

    testWidgets('si el servidor niega la acción lo dice y no cambia nada', (
      tester,
    ) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(sent: [fakeInvitation()])
        ..results.add(
          const PeopleWriteFailed(
            message: UserMessage(
              title: 'El servidor no permitió esta acción.',
              action: 'No se cambió nada.',
            ),
            kind: PeopleFailureKind.denied,
          ),
        );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await tapPeople(tester, find.text(resendInvitationLabel));
      await tapDialog(tester, resendInvitationLabel);

      expect(find.text('El servidor no permitió esta acción.'), findsOne);
      // Rechazo conocido de un envío que nunca estuvo en duda: no queda
      // nada pendiente.
      expect(find.text(resolvePendingLabel), findsNothing);
      await scrollPeopleTo(tester, find.text('Pendientes (1)'));
    });
  });
}
