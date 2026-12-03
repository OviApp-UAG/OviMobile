// «Invitaciones para ti»: ver, aceptar y rechazar una invitación dentro de
// OviApp, sin acceso antes de aceptar (MOB-008, RF-04, A-01;
// REGLAS_DE_NEGOCIO 2.1; ADR-005).

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/auth/membership_refresh_scope.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/people/people_models.dart';
import 'package:ovimobile/people/people_page.dart';
import 'package:ovimobile/people/people_service.dart';
import 'package:ovimobile/people/people_widgets.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

import '../support/fixtures.dart';
import '../support/people_fakes.dart';
import '../support/pending_intent_fakes.dart';
import 'layout_accessibility_test.dart'
    show expectAccessibilityGuidelines, setPhoneSurface;

const acceptInDoubtTitle =
    'No sabemos si se aplicó la aceptación de una invitación como '
    'trabajador.';

/// Invitación pendiente al segundo rancho ficticio.
RanchInvitation pendingInvitation({String? ranchId, int version = 1}) =>
    fakeInvitation(
      phone: fakePhone,
      permissions: const ['animals.view', 'weights.capture'],
      ranchId: ranchId ?? otherPeopleRanch.id,
      version: version,
    );

Finder cardButton(String label) => find.descendant(
  of: find.byType(PeoplePage),
  matching: find.widgetWithText(
    label == acceptInvitationLabel ? FilledButton : OutlinedButton,
    label,
  ),
);

Future<void> tapCard(WidgetTester tester, String label) =>
    tapPeople(tester, cardButton(label));

ActiveSession active(SessionController session) =>
    session.state as ActiveSession;

void main() {
  group('Sin acceso antes de aceptar', () {
    testWidgets('una cuenta sin ranchos ve su invitación pendiente dentro de '
        'OviApp y sigue sin ningún acceso', (tester) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(own: [pendingInvitation()]);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);

      expect(find.text('Invitación como trabajador'), findsOneWidget);
      expect(
        find.text('No tienes acceso a ese rancho hasta que la aceptes.'),
        findsOneWidget,
      );
      expect(find.text('• Capturar pesos'), findsOneWidget);
      // Ver la invitación no la acepta ni da acceso.
      expect(server.received, isEmpty);
      expect(active(session).memberships, isEmpty);
      expect(server.reads, ['own']);
      // Ningún identificador interno a la vista.
      expect(find.textContaining(otherPeopleRanch.id), findsNothing);
    });

    testWidgets('las que ya no están pendientes no ofrecen aceptar ni '
        'rechazar', (tester) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        own: [
          fakeInvitation(status: InvitationStatus.expired),
          fakeInvitation(status: InvitationStatus.cancelled),
          fakeInvitation(status: InvitationStatus.unknown),
        ],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      expect(find.text('Estado: Caducada'), findsOneWidget);
      expect(find.text('Estado: Cancelada'), findsOneWidget);
      expect(find.text(acceptInvitationLabel), findsNothing);
      expect(find.text(rejectInvitationLabel), findsNothing);
    });

    testWidgets('sin invitaciones lo dice', (tester) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      await pumpPeopleApp(tester, session: session, server: FakePeopleServer());
      await openPeople(tester);
      expect(find.text('No tienes invitaciones.'), findsOneWidget);
    });
  });

  group('Aceptar', () {
    testWidgets('pide confirmar; volver no envía nada ni da acceso', (
      tester,
    ) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(own: [pendingInvitation()]);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);

      await tapCard(tester, acceptInvitationLabel);
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('participarás en el rancho como'),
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
      // Compatible con respuestas anteriores que omiten el nombre del rancho.
      expect(
        find.descendant(
          of: dialog,
          matching: find.text(ownInvitationRanchUnknown),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Volver'));
      await tester.pumpAndSettle();

      expect(server.received, isEmpty);
      expect(active(session).memberships, isEmpty);
    });

    testWidgets(
      'la confirmación sobrevive a revalidar los permisos y entrar al rancho',
      (tester) async {
        final session = accountOnlySession();
        addTearDown(session.dispose);
        final server = FakePeopleServer(own: [pendingInvitation()])
          ..accountId = guestAccount.id;
        await tester.pumpWidget(
          MembershipRefreshScope(
            refresh: (account, ranch) async {
              expect(account, guestAccount.id);
              expect(ranch, otherPeopleRanch.id);
              session.establish(
                account: guestAccount,
                memberships: [
                  RanchMembership(
                    ranch: otherPeopleRanch,
                    profile: 'WORKER',
                    permissions: ['animals.view'],
                    status: MembershipStatus.active,
                  ),
                ],
              );
              return true;
            },
            child: OviApp(
              apiConfig: testConfig,
              httpClient: healthyClient(),
              sessionController: session,
              openLocalStore: neverOpensLocalStore,
              peopleService: server,
              pendingIntentStore: MemoryPendingIntentStore(),
              sessionNavigation: testSessionNavigation(session),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await openPeople(tester);
        await tapCard(tester, acceptInvitationLabel);
        await tapDialog(tester, acceptInvitationLabel);
        await unlockTestSession(tester);
        expect(find.text(acceptedWithoutRanchTitle), findsOneWidget);
        expect(active(session).effectivePermissions, {'animals.view'});
      },
    );

    testWidgets('al confirmar se envía una sola operación y solo entonces '
        'la cuenta gana el rancho, con los permisos de ese vínculo', (
      tester,
    ) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      final invitation = pendingInvitation(version: 2);
      final server = FakePeopleServer(own: [invitation]);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);

      await tapCard(tester, acceptInvitationLabel);
      await tapDialog(tester, acceptInvitationLabel);

      final operation = server.received.single;
      expect(operation.kind, PeopleOperationKind.acceptInvitation);
      expect(operation.resourceId, invitation.id);
      expect(operation.toRequestBody(), {
        'operation_id': operation.operationId,
        'base_version': 2,
      });
      final state = active(session);
      expect(state.memberships.single.ranch.id, otherPeopleRanch.id);
      expect(state.activeRanch?.name, otherPeopleRanch.name);
      expect(state.activeMembership?.profile, 'WORKER');
      expect(state.effectivePermissions, {'animals.view', 'weights.capture'});

      // Ganar un vínculo cambia la sesión: se bloquea (MOB-006) y la
      // confirmación espera al desbloqueo.
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      await unlockTestSession(tester);
      expect(
        find.text(invitationAcceptedTitle(otherPeopleRanch.name)),
        findsOneWidget,
      );
    });

    testWidgets('sin autorización offline para el rancho nuevo la '
        'aplicación confirma la aceptación sin afirmar que ya se trabaja '
        'en él', (tester) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(own: [pendingInvitation()])
        ..accountId = guestAccount.id;
      await pumpOviApp(
        tester,
        session: session,
        peopleService: server,
        sessionNavigation: testSessionNavigation(
          session,
          membershipAllows: (_, _) => false,
        ),
      );
      await openPeople(tester);
      await tapCard(tester, acceptInvitationLabel);
      await tapDialog(tester, acceptInvitationLabel);

      expect(find.text('Acceso offline no disponible'), findsOneWidget);
      expect(
        find.text('Aceptaste la invitación a ${otherPeopleRanch.name}.'),
        findsOneWidget,
      );
      expect(find.textContaining('Ahora trabajas'), findsNothing);
    });

    testWidgets('con un rancho activo, aceptar cambia al rancho nuevo sin '
        'arrastrar permisos del anterior', (tester) async {
      final session = peopleSession(account: guestAccount);
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        own: [
          fakeInvitation(
            permissions: const ['animals.view'],
            ranchId: otherPeopleRanch.id,
          ),
        ],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await tapCard(tester, acceptInvitationLabel);
      await tapDialog(tester, acceptInvitationLabel);

      final state = active(session);
      expect(state.memberships, hasLength(2));
      expect(state.activeRanch?.id, otherPeopleRanch.id);
      expect(state.effectivePermissions, {'animals.view'});
      expect(state.effectivePermissions.contains('members.manage'), isFalse);
    });

    testWidgets('si el servidor ya no la admite (403) lo dice y no hay '
        'acceso', (tester) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(own: [pendingInvitation()])
        ..results.add(
          const PeopleWriteFailed(
            message: UserMessage(
              title: 'No se pudo aceptar la invitación.',
              action: 'Pide que te inviten de nuevo.',
            ),
            kind: PeopleFailureKind.denied,
          ),
        );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await tapCard(tester, acceptInvitationLabel);
      await tapDialog(tester, acceptInvitationLabel);

      expect(find.text('No se pudo aceptar la invitación.'), findsOneWidget);
      expect(active(session).memberships, isEmpty);
      expect(find.text(resolvePendingLabel), findsNothing);
    });

    testWidgets('si después de aceptar no se puede consultar el rancho, '
        'confirma la aceptación y no inventa un acceso en la sesión', (
      tester,
    ) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(own: [pendingInvitation()])
        ..ranches.remove(otherPeopleRanch.id);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await tapCard(tester, acceptInvitationLabel);
      await tapDialog(tester, acceptInvitationLabel);

      expect(server.received.single.kind, PeopleOperationKind.acceptInvitation);
      expect(find.text(acceptedWithoutRanchTitle), findsOneWidget);
      expect(find.text(acceptedWithoutRanchMessage), findsOneWidget);
      expect(active(session).memberships, isEmpty);
    });

    testWidgets('si la respuesta no informa el rancho, confirma la '
        'aceptación y no inventa un acceso en la sesión', (tester) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        own: [
          RanchInvitation(
            id: fakeId(),
            version: 1,
            profile: 'WORKER',
            permissions: const ['animals.view'],
            status: InvitationStatus.pending,
            expiresAt: DateTime.utc(2026, 12, 8, 18),
          ),
        ],
      )..omitRanchIdOnAccept = true;
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await tapCard(tester, acceptInvitationLabel);
      await tapDialog(tester, acceptInvitationLabel);

      expect(find.text(acceptedWithoutRanchTitle), findsOneWidget);
      expect(find.text(acceptedWithoutRanchMessage), findsOneWidget);
      expect(active(session).memberships, isEmpty);
      expect(find.text('Estado: Aceptada'), findsOneWidget);
    });
  });

  group('Aceptación con resultado desconocido (ADR-005)', () {
    testWidgets('queda en duda, sin acceso, y no se puede aceptar ni '
        'rechazar otra vez', (tester) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(own: [pendingInvitation()])
        ..results.add(unknownPeopleOutcome);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await tapCard(tester, acceptInvitationLabel);
      await tapDialog(tester, acceptInvitationLabel);

      expect(find.text(acceptInDoubtTitle), findsOneWidget);
      expect(active(session).memberships, isEmpty);
      await scrollPeopleTo(tester, cardButton(acceptInvitationLabel));
      expect(
        tester
            .widget<FilledButton>(cardButton(acceptInvitationLabel))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(cardButton(rejectInvitationLabel))
            .onPressed,
        isNull,
      );

      // Sin acuse (404): se reenvía la misma aceptación.
      await tapPeople(tester, find.text(resolvePendingLabel));
      expect(server.order, ['send', 'lookup', 'send']);
      expect(server.received[1].operationId, server.received[0].operationId);
      expect(
        server.received[1].toRequestBody(),
        server.received[0].toRequestBody(),
      );
      expect(active(session).activeRanch?.id, otherPeopleRanch.id);
    });

    testWidgets('si el acuse confirma que ya se había aceptado, no se '
        'reenvía y se dice cómo aparecerá el rancho', (tester) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(own: [pendingInvitation()])
        ..loseNextResponse = true;
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await tapCard(tester, acceptInvitationLabel);
      await tapDialog(tester, acceptInvitationLabel);
      expect(find.text(acceptInDoubtTitle), findsOneWidget);

      await tapPeople(tester, find.text(resolvePendingLabel));

      expect(server.order, ['send', 'lookup']);
      expect(find.text(acceptInDoubtTitle), findsNothing);
      expect(find.text(acceptedWithoutRanchTitle), findsOneWidget);
      expect(find.textContaining(acceptedWithoutRanchMessage), findsOneWidget);
      // El acuse no trae el vínculo: no se inventa uno en la sesión.
      expect(active(session).memberships, isEmpty);
    });
  });

  group('Rechazar', () {
    testWidgets('el motivo es opcional; al confirmar se envía y no hay '
        'acceso', (tester) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(own: [pendingInvitation(version: 5)]);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);

      await tapCard(tester, rejectInvitationLabel);
      expect(find.text('Motivo (opcional)'), findsOneWidget);
      await enterReason(tester, 'corto');
      await tapDialog(tester, rejectInvitationLabel);
      expect(find.text('Escribe al menos 10 caracteres.'), findsOneWidget);
      expect(server.received, isEmpty);
      await enterReason(tester, '');
      await tapDialog(tester, rejectInvitationLabel);

      final operation = server.received.single;
      expect(operation.kind, PeopleOperationKind.rejectInvitation);
      expect(operation.toRequestBody(), {
        'operation_id': operation.operationId,
        'base_version': 5,
      });
      expect(find.text('Rechazaste la invitación.'), findsOneWidget);
      expect(active(session).memberships, isEmpty);
      expect(find.text('Estado: Rechazada'), findsOneWidget);
    });

    testWidgets('con motivo, se envía recortado', (tester) async {
      final session = accountOnlySession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(own: [pendingInvitation()]);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await tapCard(tester, rejectInvitationLabel);
      await enterReason(tester, '  No conozco ese rancho  ');
      await tapDialog(tester, rejectInvitationLabel);
      expect(
        server.received.single.toRequestBody()['motivo'],
        'No conozco ese rancho',
      );
    });
  });

  group('360×640 con escala de texto 2.0', () {
    testWidgets('«Personas», el formulario de invitación y la persona se '
        'usan sin desbordes y con las guías de accesibilidad', (tester) async {
      setPhoneSurface(tester, 2.0);
      final handle = tester.ensureSemantics();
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
          fakeInvitation(),
          fakeInvitation(
            phone: otherFakePhone,
            status: InvitationStatus.expired,
          ),
        ],
        own: [pendingInvitation()],
      )..results.add(unknownPeopleOutcome);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      expect(tester.takeException(), isNull);
      await expectAccessibilityGuidelines(tester);

      // Con un aviso de acción en duda a la vista.
      await tapCard(tester, rejectInvitationLabel);
      expect(tester.takeException(), isNull);
      await tapDialog(tester, rejectInvitationLabel);
      expect(tester.takeException(), isNull);
      await expectAccessibilityGuidelines(tester);

      await tapPeople(tester, find.text(invitePersonLabel));
      expect(tester.takeException(), isNull);
      await tapPeople(tester, find.text('Revisar invitación'));
      expect(tester.takeException(), isNull);
      await expectAccessibilityGuidelines(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      await tapPeople(tester, find.text('Trabajador'));
      expect(tester.takeException(), isNull);
      await scrollPeopleTo(tester, find.text('Retirar acceso'));
      expect(tester.takeException(), isNull);
      await expectAccessibilityGuidelines(tester);
      handle.dispose();
    });
  });
}
