import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

import '../support/fixtures.dart';

void main() {
  group('SessionController', () {
    test('inicia sin sesión', () {
      expect(SessionController().state, isA<NoSession>());
    });

    test('sin sesión → con sesión, sin rancho activo si hay varios', () {
      final controller = SessionController();
      var notifications = 0;
      controller.addListener(() => notifications++);

      controller.establish(
        account: fakeAccount,
        memberships: [membership(ranchOne), membership(ranchTwo)],
      );

      final state = controller.state as ActiveSession;
      expect(state.account.name, 'Persona Ficticia');
      expect(state.memberships, hasLength(2));
      expect(state.activeRanch, isNull);
      expect(state.effectivePermissions, isEmpty);
      expect(notifications, 1);
    });

    test('un único vínculo activo queda como rancho activo', () {
      final controller = SessionController()
        ..establish(account: fakeAccount, memberships: [membership(ranchOne)]);
      expect((controller.state as ActiveSession).activeRanch, ranchOne);
    });

    test('descarta vínculos revocados', () {
      final controller = SessionController()
        ..establish(
          account: fakeAccount,
          memberships: [
            membership(ranchOne, status: MembershipStatus.revoked),
            membership(ranchTwo),
          ],
          activeRanchId: ranchOne.id,
        );
      final state = controller.state as ActiveSession;
      expect(state.memberships.map((m) => m.ranch), [ranchTwo]);
      expect(state.activeRanch, isNull);
    });

    test('estado desconocido del contrato no concede acceso', () {
      expect(MembershipStatus.fromCode('ACTIVE'), MembershipStatus.active);
      expect(MembershipStatus.fromCode('REVOKED'), MembershipStatus.revoked);
      expect(MembershipStatus.fromCode('FUTURO'), MembershipStatus.revoked);
    });

    test(
      'cambiar de rancho recalcula permisos sin arrastrar los anteriores',
      () {
        final controller = SessionController()
          ..establish(
            account: fakeAccount,
            memberships: [
              membership(ranchOne, permissions: {'PERMISO_A', 'PERMISO_COMUN'}),
              membership(ranchTwo, permissions: {'PERMISO_COMUN'}),
            ],
            activeRanchId: ranchOne.id,
          );
        expect((controller.state as ActiveSession).effectivePermissions, {
          'PERMISO_A',
          'PERMISO_COMUN',
        });

        expect(controller.selectRanch(ranchTwo.id), isTrue);
        final state = controller.state as ActiveSession;
        expect(state.activeRanch, ranchTwo);
        expect(state.effectivePermissions, {'PERMISO_COMUN'});
        expect(state.effectivePermissions, isNot(contains('PERMISO_A')));
      },
    );

    test('rancho con permisos vacíos queda sin concesiones', () {
      final controller = SessionController()
        ..establish(
          account: fakeAccount,
          memberships: [
            membership(ranchOne, permissions: {'PERMISO_A'}),
            membership(ranchTwo, permissions: const {}),
          ],
          activeRanchId: ranchOne.id,
        );
      controller.selectRanch(ranchTwo.id);
      expect((controller.state as ActiveSession).effectivePermissions, isEmpty);
    });

    test('seleccionar un rancho ajeno no cambia el contexto', () {
      final controller = twoRanchSession()..selectRanch(ranchOne.id);
      final before = controller.state;
      var notifications = 0;
      controller.addListener(() => notifications++);

      expect(controller.selectRanch(foreignRanch.id), isFalse);
      expect(identical(controller.state, before), isTrue);
      expect((controller.state as ActiveSession).activeRanch, ranchOne);
      expect(notifications, 0);
    });

    test('seleccionar rancho sin sesión no hace nada', () {
      final controller = SessionController();
      expect(controller.selectRanch(ranchOne.id), isFalse);
      expect(controller.state, isA<NoSession>());
    });

    test('cerrar contexto vuelve a sin sesión', () {
      final controller = twoRanchSession()..selectRanch(ranchOne.id);
      controller.clear();
      expect(controller.state, isA<NoSession>());
    });

    group('addMembership', () {
      const newRanch = Ranch(
        id: 'rancho-ficticio-nuevo',
        name: 'Rancho Ficticio Nuevo',
      );

      test('sin sesión devuelve false y no cambia nada', () {
        final controller = SessionController();
        var notifications = 0;
        controller.addListener(() => notifications++);
        expect(
          controller.addMembership(
            membership(newRanch),
            accountId: fakeAccount.id,
            activate: true,
          ),
          isFalse,
        );
        expect(controller.state, isA<NoSession>());
        expect(notifications, 0);
      });

      test('agrega sin activar: el rancho activo y permisos no cambian', () {
        final controller = SessionController()
          ..establish(
            account: fakeAccount,
            memberships: [
              membership(ranchOne, permissions: {'PERMISO_A'}),
            ],
          );
        final before = controller.state as ActiveSession;
        var notifications = 0;
        controller.addListener(() => notifications++);

        expect(
          controller.addMembership(
            membership(newRanch, permissions: {'PERMISO_NUEVO'}),
            accountId: fakeAccount.id,
          ),
          isTrue,
        );
        final state = controller.state as ActiveSession;
        expect(state.account, before.account);
        expect(state.memberships.map((m) => m.ranch), [ranchOne, newRanch]);
        expect(state.activeRanch, ranchOne);
        expect(state.effectivePermissions, {'PERMISO_A'});
        expect(notifications, 1);
      });

      test('al activar el rancho nuevo no queda ningún permiso del '
          'anterior', () {
        final controller = SessionController()
          ..establish(
            account: fakeAccount,
            memberships: [
              membership(ranchOne, permissions: {'PERMISO_A', 'PERMISO_COMUN'}),
            ],
          );
        var notifications = 0;
        controller.addListener(() => notifications++);

        expect(
          controller.addMembership(
            membership(newRanch, permissions: {'PERMISO_COMUN', 'PERMISO_N'}),
            accountId: fakeAccount.id,
            activate: true,
          ),
          isTrue,
        );
        final state = controller.state as ActiveSession;
        expect(state.activeRanch, newRanch);
        expect(state.effectivePermissions, {'PERMISO_COMUN', 'PERMISO_N'});
        expect(state.effectivePermissions, isNot(contains('PERMISO_A')));
        expect(notifications, 1);

        // Volver al rancho anterior recupera solo sus propios permisos.
        controller.selectRanch(ranchOne.id);
        expect((controller.state as ActiveSession).effectivePermissions, {
          'PERMISO_A',
          'PERMISO_COMUN',
        });
      });

      test('vínculo nuevo sin concesiones deja el rancho activo sin '
          'permisos', () {
        final controller = SessionController()
          ..establish(
            account: fakeAccount,
            memberships: [
              membership(ranchOne, permissions: {'PERMISO_A'}),
            ],
          );
        controller.addMembership(
          membership(newRanch, permissions: const {}),
          accountId: fakeAccount.id,
          activate: true,
        );
        expect(
          (controller.state as ActiveSession).effectivePermissions,
          isEmpty,
        );
      });

      test('activa aunque antes no hubiera rancho activo', () {
        final controller = twoRanchSession();
        expect(
          controller.addMembership(
            membership(newRanch),
            accountId: fakeAccount.id,
            activate: true,
          ),
          isTrue,
        );
        final state = controller.state as ActiveSession;
        expect(state.activeRanch, newRanch);
        expect(state.memberships, hasLength(3));
      });

      test('un vínculo revocado no se incorpora', () {
        final controller = twoRanchSession()..selectRanch(ranchOne.id);
        final before = controller.state;
        var notifications = 0;
        controller.addListener(() => notifications++);
        expect(
          controller.addMembership(
            membership(newRanch, status: MembershipStatus.revoked),
            accountId: fakeAccount.id,
            activate: true,
          ),
          isFalse,
        );
        expect(identical(controller.state, before), isTrue);
        expect(notifications, 0);
      });

      test('un rancho ya vinculado no se duplica ni se sustituye', () {
        final controller = twoRanchSession()..selectRanch(ranchTwo.id);
        final before = controller.state as ActiveSession;
        var notifications = 0;
        controller.addListener(() => notifications++);
        expect(
          controller.addMembership(
            membership(
              ranchOne,
              profile: 'OWNER',
              permissions: {'PERMISO_AMPLIADO'},
            ),
            accountId: fakeAccount.id,
            activate: true,
          ),
          isFalse,
        );
        final state = controller.state as ActiveSession;
        expect(identical(state, before), isTrue);
        expect(state.activeRanch, ranchTwo);
        expect(state.memberships, hasLength(2));
        expect(
          state.memberships
              .firstWhere((m) => m.ranch.id == ranchOne.id)
              .permissions,
          {'PERMISO_PRUEBA_A'},
        );
        expect(notifications, 0);
      });

      test('si la cuenta en sesión no es la que creó el rancho, no cambia '
          'nada', () {
        // La sesión cambió de cuenta mientras se creaba el rancho.
        final controller = twoRanchSession(account: longAccount)
          ..selectRanch(ranchOne.id);
        final before = controller.state;
        var notifications = 0;
        controller.addListener(() => notifications++);
        expect(
          controller.addMembership(
            membership(newRanch),
            accountId: fakeAccount.id,
            activate: true,
          ),
          isFalse,
        );
        expect(identical(controller.state, before), isTrue);
        expect(notifications, 0);
      });

      test('la lista resultante sigue sin poder modificarse', () {
        final controller = twoRanchSession()
          ..addMembership(membership(newRanch), accountId: fakeAccount.id);
        final state = controller.state as ActiveSession;
        expect(
          () => state.memberships.add(membership(foreignRanch)),
          throwsUnsupportedError,
        );
      });
    });

    test('las listas expuestas no se pueden modificar', () {
      final state = twoRanchSession().state as ActiveSession;
      expect(
        () => state.memberships.add(membership(foreignRanch)),
        throwsUnsupportedError,
      );
      expect(
        () => state.memberships.first.permissions.add('OTRO'),
        throwsUnsupportedError,
      );
    });
  });
}
