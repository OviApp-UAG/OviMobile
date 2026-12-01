// Permisos individuales y retiro de acceso de las personas del rancho
// (MOB-008, RF-04, A-03; REGLAS_DE_NEGOCIO 2.2 y 2.3; ADR-005).

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/people/invite_person_page.dart'
    show keptPermissionMessage;
import 'package:ovimobile/people/member_page.dart';
import 'package:ovimobile/people/people_grants.dart';
import 'package:ovimobile/people/people_models.dart';
import 'package:ovimobile/people/people_service.dart';
import 'package:ovimobile/people/people_widgets.dart';
import 'package:ovimobile/session/session_models.dart';

import '../support/people_fakes.dart';

const thirdOwnerId = '55555555-5555-4555-8555-555555555555';
const validReason = 'Cambió de puesto en el rancho';

Finder permissionBox(String code) => find.byKey(ValueKey('facultad-$code'));

bool isChecked(WidgetTester tester, String code) =>
    tester.widget<CheckboxListTile>(permissionBox(code)).value ?? false;

/// Abre la persona cuyo título en la lista es [title].
Future<void> openMember(WidgetTester tester, String title) async {
  await tapPeople(tester, find.text(title));
  expect(find.byType(MemberPage), findsOneWidget);
}

RanchMember ownerMember() => fakeMember(
  userId: ownerAccount.id,
  profile: 'OWNER',
  permissions: ownerPermissions,
);

void main() {
  group('Ajustar permisos individuales', () {
    testWidgets('solo aparecen las facultades que el perfil admite; el '
        'cambio se confirma con motivo y envía la lista explícita', (
      tester,
    ) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final worker = fakeMember(userId: workerAccount.id, version: 4);
      final server = FakePeopleServer(
        officialOwnerId: ownerAccount.id,
        members: [ownerMember(), worker],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Trabajador');

      // Lo que ya tiene viene marcado; lo demás del perfil, sin marcar.
      await scrollPeopleTo(tester, permissionBox('weights.capture'));
      expect(isChecked(tester, 'animals.view'), isTrue);
      expect(isChecked(tester, 'weights.capture'), isTrue);
      expect(isChecked(tester, 'animals.create'), isFalse);
      // Fuera del perfil trabajador no se ofrece nada.
      expect(permissionBox('members.manage'), findsNothing);
      expect(permissionBox('finance.view'), findsNothing);
      // Dentro del perfil, pero quien concede no la tiene.
      await scrollPeopleTo(tester, permissionBox('health.capture'));
      expect(
        tester
            .widget<CheckboxListTile>(permissionBox('health.capture'))
            .onChanged,
        isNull,
      );

      await tapPeople(tester, permissionBox('weights.capture'));
      await tapPeople(tester, permissionBox('animals.create'));
      await tapPeople(tester, find.text(reviewPermissionsLabel));

      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.text('Se concede:')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.text('• Registrar animales'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Se retira:')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('• Capturar pesos')),
        findsOneWidget,
      );
      // Sin motivo no se envía.
      await tapDialog(tester, confirmPermissionsLabel);
      expect(find.text('Escribe el motivo.'), findsOneWidget);
      expect(server.received, isEmpty);

      await enterReason(tester, validReason);
      await tapDialog(tester, confirmPermissionsLabel);

      final operation = server.received.single;
      expect(operation.kind, PeopleOperationKind.changePermissions);
      expect(operation.resourceId, worker.id);
      expect(operation.toRequestBody(), {
        'operation_id': operation.operationId,
        'base_version': 4,
        'permissions': ['animals.view', 'animals.create'],
        'motivo': validReason,
      });
      expect(find.byType(MemberPage), findsNothing);
      expect(
        find.text('Se guardaron los permisos de la persona.'),
        findsOneWidget,
      );
    });

    testWidgets('sin cambios no se pide confirmar ni se envía nada', (
      tester,
    ) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        members: [fakeMember(userId: workerAccount.id)],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Trabajador');
      await tapPeople(tester, find.text(reviewPermissionsLabel));
      expect(find.byType(AlertDialog), findsNothing);
      await scrollPeopleTo(tester, find.text('No cambiaste ningún permiso.'));
      expect(server.received, isEmpty);
    });

    testWidgets('nadie cambia sus propios permisos ni se retira a sí mismo', (
      tester,
    ) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        officialOwnerId: ownerAccount.id,
        members: [ownerMember()],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Dueño (tú)');

      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.text(reviewPermissionsLabel), findsNothing);
      await scrollPeopleTo(
        tester,
        find.text(
          memberActionExplanation(MemberAction.ownLink, revoke: false)!,
        ),
      );
      await scrollPeopleTo(
        tester,
        find.text(memberActionExplanation(MemberAction.ownLink, revoke: true)!),
      );
      expect(find.text(revokeAccessLabel), findsNothing);
    });

    testWidgets('una facultad que su perfil ya no admite no se conserva al '
        'guardar', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        members: [
          fakeMember(
            userId: workerAccount.id,
            // `finance.view` ya no está en los límites del trabajador.
            permissions: const ['animals.view', 'finance.view'],
          ),
        ],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Trabajador');

      await scrollPeopleTo(
        tester,
        find.text('Tiene 1 facultad que su perfil ya no admite.'),
      );
      expect(permissionBox('finance.view'), findsNothing);
      await tapPeople(tester, find.text(reviewPermissionsLabel));
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('• Consultar finanzas'),
        ),
        findsOneWidget,
      );
      await enterReason(tester, validReason);
      await tapDialog(tester, confirmPermissionsLabel);
      expect(server.received.single.permissions, ['animals.view']);
    });

    testWidgets('sin los límites de los perfiles no se cambian permisos', (
      tester,
    ) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        members: [fakeMember(userId: workerAccount.id)],
      )..profiles = null;
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Trabajador');
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.text(reviewPermissionsLabel), findsNothing);
      expect(
        find.textContaining('El servidor no informó qué facultades admite'),
        findsOneWidget,
      );
    });

    testWidgets('si el servidor rechaza el cambio lo dice y no afirma que se '
        'guardó', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server =
          FakePeopleServer(members: [fakeMember(userId: workerAccount.id)])
            ..results.add(
              const PeopleWriteFailed(
                message: UserMessage(
                  title: 'Alguien cambió estos datos antes que tú.',
                  action: 'No se aplicó tu cambio.',
                ),
                kind: PeopleFailureKind.versionConflict,
              ),
            );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Trabajador');
      await tapPeople(tester, permissionBox('animals.create'));
      await tapPeople(tester, find.text(reviewPermissionsLabel));
      await enterReason(tester, validReason);
      await tapDialog(tester, confirmPermissionsLabel);

      expect(find.byType(MemberPage), findsOneWidget);
      await scrollPeopleTo(
        tester,
        find.text('Alguien cambió estos datos antes que tú.'),
      );
      expect(
        find.textContaining('No se cambiaron los permisos'),
        findsOneWidget,
      );
    });

    testWidgets('con 401 el cambio no se aplica ni se guarda para después: '
        'se dice y se puede intentar de nuevo', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server =
          FakePeopleServer(members: [fakeMember(userId: workerAccount.id)])
            ..results.add(
              const PeopleWriteFailed(
                message: UserMessage(
                  title: 'Tu acceso ya no es válido.',
                  action: 'Vuelve a iniciar sesión para continuar.',
                ),
                kind: PeopleFailureKind.notProcessed,
              ),
            );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Trabajador');
      await tapPeople(tester, permissionBox('animals.create'));
      await tapPeople(tester, find.text(reviewPermissionsLabel));
      await enterReason(tester, validReason);
      await tapDialog(tester, confirmPermissionsLabel);

      expect(find.byType(MemberPage), findsOneWidget);
      await scrollPeopleTo(tester, find.text('Tu acceso ya no es válido.'));
      expect(
        find.textContaining('No se cambiaron los permisos'),
        findsOneWidget,
      );
      // Nada queda guardado para enviarse después (reglas 4.1).
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text(resolvePendingLabel), findsNothing);
      expect(find.textContaining('No sabemos'), findsNothing);
      expect(server.order, ['send']);
    });

    testWidgets('lo que la persona ya tiene dentro de su perfil se conserva '
        'aunque quien edita no lo tenga o esta versión no lo reconozca', (
      tester,
    ) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server =
          FakePeopleServer(
              members: [
                fakeMember(
                  userId: workerAccount.id,
                  permissions: const [
                    'animals.view',
                    // La dueña ficticia no tiene esta facultad.
                    'health.capture',
                    // Código de un catálogo más nuevo que esta versión.
                    'catalogo.nuevo',
                  ],
                ),
              ],
            )
            ..profiles = PermissionProfiles([
              PermissionProfile(
                code: 'WORKER',
                version: '1.0',
                permissions: {
                  'animals.view',
                  'animals.create',
                  'health.capture',
                  'catalogo.nuevo',
                },
              ),
            ]);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Trabajador');

      await scrollPeopleTo(tester, permissionBox('health.capture'));
      final kept = tester.widget<CheckboxListTile>(
        permissionBox('health.capture'),
      );
      expect(kept.value, isTrue);
      expect(kept.onChanged, isNull);
      expect(find.text(keptPermissionMessage), findsOneWidget);
      await scrollPeopleTo(
        tester,
        find.textContaining('1 facultad que esta versión no reconoce'),
      );
      expect(find.textContaining('su perfil ya no admite'), findsNothing);

      await tapPeople(tester, permissionBox('animals.create'));
      await tapPeople(tester, find.text(reviewPermissionsLabel));
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.text('Se retira:')),
        findsNothing,
      );
      await enterReason(tester, validReason);
      await tapDialog(tester, confirmPermissionsLabel);

      expect(server.received.single.permissions, [
        'animals.view',
        'animals.create',
        'health.capture',
        'catalogo.nuevo',
      ]);
    });

    testWidgets('si el servidor no informó los límites de ese perfil, no se '
        'cambian sus permisos', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        members: [fakeMember(userId: workerAccount.id, profile: 'PRIVATE_VET')],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Perfil no reconocido');

      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.text(reviewPermissionsLabel), findsNothing);
      expect(
        find.textContaining('El servidor no informó qué facultades admite'),
        findsOneWidget,
      );
      expect(server.received, isEmpty);
    });
  });

  group('Retirar acceso', () {
    testWidgets('retirar a un trabajador exige motivo, explica el efecto y '
        'envía una sola operación', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final worker = fakeMember(userId: workerAccount.id, version: 2);
      final server = FakePeopleServer(
        officialOwnerId: ownerAccount.id,
        members: [ownerMember(), worker],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Trabajador');

      await tapPeople(tester, find.text(revokeAccessLabel));
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining(
            'dejará de tener acceso a ${peopleRanch.name}',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('No se borran sus registros'),
        ),
        findsOneWidget,
      );
      // Volver no retira nada.
      await tester.tap(find.text('Volver'));
      await tester.pumpAndSettle();
      expect(server.received, isEmpty);

      await tapPeople(tester, find.text(revokeAccessLabel));
      await enterReason(tester, 'corto');
      await tapDialog(tester, revokeAccessLabel);
      expect(find.text('Escribe al menos 10 caracteres.'), findsOneWidget);
      expect(server.received, isEmpty);
      await enterReason(tester, 'Dejó de trabajar en el rancho');
      await tapDialog(tester, revokeAccessLabel);

      final operation = server.received.single;
      expect(operation.kind, PeopleOperationKind.revokeMember);
      expect(operation.toRequestBody(), {
        'operation_id': operation.operationId,
        'base_version': 2,
        'motivo': 'Dejó de trabajar en el rancho',
      });
      expect(find.text('Se retiró el acceso de la persona.'), findsOneWidget);
      await scrollPeopleTo(tester, find.textContaining('Acceso retirado'));
      expect(server.members[1].status, MembershipStatus.revoked);
    });

    testWidgets('el dueño oficial puede retirar a un codueño', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        officialOwnerId: ownerAccount.id,
        members: [
          ownerMember(),
          fakeMember(userId: coOwnerAccount.id, profile: 'OWNER'),
        ],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Dueño');
      // El oficial también puede ajustar los permisos de un codueño.
      expect(find.byType(CheckboxListTile), findsWidgets);

      await tapPeople(tester, find.text(revokeAccessLabel));
      await enterReason(tester, 'Ya no participa en el rancho');
      await tapDialog(tester, revokeAccessLabel);
      expect(server.received.single.kind, PeopleOperationKind.revokeMember);
    });

    testWidgets('un codueño no puede retirar a otro dueño ni al oficial, '
        'pero sí a un trabajador', (tester) async {
      final session = peopleSession(account: coOwnerAccount);
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        officialOwnerId: ownerAccount.id,
        members: [
          fakeMember(userId: thirdOwnerId, profile: 'OWNER'),
          fakeMember(userId: workerAccount.id),
        ],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);

      await openMember(tester, 'Dueño');
      // Tampoco le cambia los permisos: quitárselos sería retirarlo.
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.text(reviewPermissionsLabel), findsNothing);
      expect(
        find.text(
          memberActionExplanation(
            MemberAction.onlyOfficialOwner,
            revoke: false,
          )!,
        ),
        findsOneWidget,
      );
      await scrollPeopleTo(
        tester,
        find.text(
          memberActionExplanation(
            MemberAction.onlyOfficialOwner,
            revoke: true,
          )!,
        ),
      );
      expect(find.text(revokeAccessLabel), findsNothing);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      await openMember(tester, 'Trabajador');
      await scrollPeopleTo(tester, find.text(revokeAccessLabel));
      expect(find.text(revokeAccessLabel), findsOneWidget);
      expect(server.received, isEmpty);
    });

    testWidgets('nadie retira al dueño oficial', (tester) async {
      final session = peopleSession(account: coOwnerAccount);
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        officialOwnerId: ownerAccount.id,
        members: [ownerMember()],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Dueño');

      expect(find.textContaining('Dueño oficial del rancho'), findsOneWidget);
      // Ni retirarlo ni cambiarle los permisos.
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(
        find.text(
          memberActionExplanation(MemberAction.officialOwner, revoke: false)!,
        ),
        findsOneWidget,
      );
      await scrollPeopleTo(
        tester,
        find.text(
          memberActionExplanation(MemberAction.officialOwner, revoke: true)!,
        ),
      );
      expect(find.text(revokeAccessLabel), findsNothing);
    });

    testWidgets('si no se puede confirmar quién es el dueño oficial, no se '
        'ofrece retirar a un dueño', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      // El servidor no informa `official_owner_id`.
      final server = FakePeopleServer(
        members: [fakeMember(userId: coOwnerAccount.id, profile: 'OWNER')],
      );
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Dueño');
      expect(
        find.text(
          memberActionExplanation(
            MemberAction.officialOwnerUnknown,
            revoke: false,
          )!,
        ),
        findsOneWidget,
      );
      expect(find.byType(CheckboxListTile), findsNothing);
      await scrollPeopleTo(
        tester,
        find.text(
          memberActionExplanation(
            MemberAction.officialOwnerUnknown,
            revoke: true,
          )!,
        ),
      );
      expect(find.text(revokeAccessLabel), findsNothing);
    });

    testWidgets('un retiro en duda se conserva y al retomarlo se consulta '
        'el acuse antes de reenviar', (tester) async {
      final session = peopleSession();
      addTearDown(session.dispose);
      final server = FakePeopleServer(
        officialOwnerId: ownerAccount.id,
        members: [fakeMember(userId: workerAccount.id)],
      )..results.add(unknownPeopleOutcome);
      await pumpPeopleApp(tester, session: session, server: server);
      await openPeople(tester);
      await openMember(tester, 'Trabajador');
      await tapPeople(tester, find.text(revokeAccessLabel));
      await enterReason(tester, 'Dejó de trabajar en el rancho');
      await tapDialog(tester, revokeAccessLabel);

      expect(find.byType(MemberPage), findsNothing);
      const title =
          'No sabemos si se aplicó el retiro de acceso de una persona como '
          'trabajador.';
      await scrollPeopleTo(tester, find.text(title));
      expect(find.textContaining('No se retiró'), findsNothing);

      // Mientras siga en duda no se inicia otra acción sobre esa persona.
      await openMember(tester, 'Trabajador');
      await tapPeople(tester, find.text(revokeAccessLabel));
      expect(find.byType(AlertDialog), findsNothing);
      await scrollPeopleTo(
        tester,
        find.text('Hay una acción sin resultado sobre esta persona.'),
      );
      expect(server.received, hasLength(1));
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      await tapPeople(tester, find.text(resolvePendingLabel));
      // Sin acuse (404): se reenvía la misma operación.
      expect(server.order, ['send', 'lookup', 'send']);
      expect(server.received[1].operationId, server.received[0].operationId);
      expect(
        server.received[1].toRequestBody(),
        server.received[0].toRequestBody(),
      );
      expect(find.text(title), findsNothing);
      expect(find.text('Se retiró el acceso de la persona.'), findsOneWidget);
    });
  });
}
