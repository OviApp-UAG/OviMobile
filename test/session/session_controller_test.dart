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
