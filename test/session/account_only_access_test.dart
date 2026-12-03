// Una cuenta activa sin vínculos puede usar el área de cuenta en línea
// (RF-02), pero eso no le concede ningún permiso sobre datos de ranchos.

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/session/session_navigation_coordinator.dart';
import 'package:ovimobile/session/session_protection_ports.dart';

import '../support/fixtures.dart';

const _consult = (
  ranchId: 'rancho-ficticio-1',
  section: 'test',
  capability: OfflineCapability.consult,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SessionController session;
  late SessionNavigationCoordinator coordinator;

  setUp(() {
    session = SessionController();
    // El teléfono entrega una autorización offline para el rancho uno a
    // quien la pida y cualquier vínculo la admitiría.
    coordinator = SessionNavigationCoordinator(
      session,
      SessionNavigationDependencies(
        deviceId: 'test-device',
        clock: const _ZeroClock(),
        membershipAllows: (_, _) => true,
        readAuthorization: (identity) async {
          final reference = DateTime.utc(2026, 11, 19);
          return OfflineAuthorizationMetadata(
            authorization: OfflineAuthorization(
              id: 'fixture-grant',
              identity: identity,
              serverReferenceAt: reference,
              expiresAt: reference.add(const Duration(days: 7)),
              permissions: {_consult},
            ),
            referenceReading: const _ZeroClock().read(),
          );
        },
      ),
    );
  });

  tearDown(() {
    coordinator.dispose();
    session.dispose();
  });

  bool allows(OfflinePermission permission) => coordinator.canAccess(
    permission,
    generation: coordinator.generation,
    lockGeneration: coordinator.protection.lockGeneration,
  );

  test('sin sesión no hay área de cuenta', () {
    expect(coordinator.isAccountOnly, isFalse);
  });

  test(
    'los permisos exclusivos en línea nunca abren datos del dispositivo',
    () async {
      var reads = 0;
      final online = SessionNavigationCoordinator(
        session,
        SessionNavigationDependencies(
          deviceId: 'device',
          clock: const _ZeroClock(),
          membershipAllows: (_, _) => true,
          readAuthorization: (_) async {
            reads++;
            return null;
          },
        ),
        verifyOnlineProfile: (_) async => true,
      );
      addTearDown(online.dispose);
      session.establish(
        account: fakeAccount,
        memberships: [
          membership(
            ranchOne,
            profile: 'PRIVATE_VETERINARIAN',
            permissions: {'health.read'},
          ),
        ],
      );
      expect(online.onlineOnlySession, same(session.state));
      expect(online.shellPermission, isNull);
      expect(online.localStoreAccess, isNull);
      expect(
        online.canAccess(
          _consult,
          generation: online.generation,
          lockGeneration: online.protection.lockGeneration,
        ),
        isFalse,
      );
      expect(reads, 0);
      session.establish(
        account: fakeAccount,
        memberships: [
          membership(ranchOne, permissions: {'health.read', 'animal.read'}),
        ],
      );
      expect(online.onlineOnlySession, isNull);
      expect(reads, 1);
      session.establish(
        account: fakeAccount,
        memberships: [membership(ranchOne, permissions: {})],
      );
      expect(online.onlineOnlySession, isNull);
    },
  );

  test('cuenta sin vínculos: área de cuenta, sin permiso de entrada, sin '
      'almacenamiento y sin acceso a ningún rancho', () async {
    session.establish(account: fakeAccount, memberships: const []);
    await pumpEventQueue();

    expect(coordinator.isAccountOnly, isTrue);
    expect(coordinator.metadata, isNotNull);
    expect(coordinator.shellPermission, isNull);
    expect(coordinator.localStoreAccess, isNull);
    expect(allows(_consult), isFalse);
  });

  test('vínculos revocados no cuentan: sigue siendo solo cuenta', () async {
    session.establish(
      account: fakeAccount,
      memberships: [membership(ranchOne, status: MembershipStatus.revoked)],
    );
    await pumpEventQueue();

    expect(coordinator.isAccountOnly, isTrue);
    expect(coordinator.shellPermission, isNull);
    expect(allows(_consult), isFalse);
  });

  test('con un vínculo activo deja de ser solo cuenta y aplica la puerta de '
      'siempre', () async {
    session.establish(account: fakeAccount, memberships: const []);
    await pumpEventQueue();
    expect(coordinator.isAccountOnly, isTrue);

    session.addMembership(
      membership(ranchOne),
      accountId: fakeAccount.id,
      activate: true,
    );
    await pumpEventQueue();

    expect(coordinator.isAccountOnly, isFalse);
    expect(coordinator.shellPermission, _consult);
    // Bloqueada hasta el desbloqueo local, como cualquier cambio de sesión.
    expect(coordinator.protection.isLocked, isTrue);
    expect(allows(_consult), isFalse);
  });
}

class _ZeroClock implements MonotonicClock {
  const _ZeroClock();

  @override
  MonotonicReading read() => const MonotonicReading(Duration.zero, 'fixture');
}
