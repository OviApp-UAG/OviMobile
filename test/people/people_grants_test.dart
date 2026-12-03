import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/people/people_grants.dart';
import 'package:ovimobile/people/people_models.dart';
import 'package:ovimobile/session/session_models.dart';

const _ranch = Ranch(
  id: '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f',
  name: 'Rancho Ficticio',
);

/// Cuenta que usa la aplicación.
const _me = 'd0000000-0000-4000-8000-000000000001';

/// Dueño oficial del rancho (otra cuenta).
const _official = 'd0000000-0000-4000-8000-000000000002';

/// Otra persona del rancho.
const _other = 'd0000000-0000-4000-8000-000000000003';

RanchMembership grantor({
  String profile = 'OWNER',
  Set<String> permissions = const {'members.manage', 'animals.view'},
  MembershipStatus status = MembershipStatus.active,
}) => RanchMembership(
  ranch: _ranch,
  profile: profile,
  permissions: permissions,
  status: status,
);

RanchMember member({
  String userId = _other,
  String profile = 'WORKER',
  MembershipStatus status = MembershipStatus.active,
}) => RanchMember(
  id: 'c1d2e3f4-a5b6-4c7d-8e9f-0a1b2c3d4e5f',
  version: 1,
  userId: userId,
  profile: profile,
  permissions: const ['animals.view'],
  status: status,
  validFrom: DateTime.utc(2026, 11, 20, 18),
);

PermissionProfiles profiles() => PermissionProfiles([
  PermissionProfile(
    code: 'OWNER',
    version: '1.0',
    permissions: const {'animals.view', 'finance.view', 'members.manage'},
  ),
  PermissionProfile(
    code: 'WORKER',
    version: '1.0',
    permissions: const {
      'weights.capture',
      'animals.view',
      'codigo.futuro',
      'finance.view',
    },
  ),
  PermissionProfile(
    code: 'PRIVATE_VETERINARIAN',
    version: '1.0',
    permissions: const {'health.capture', 'animals.view'},
  ),
  PermissionProfile(
    code: 'ASSOCIATION_VETERINARIAN',
    version: '1.0',
    permissions: const {'health.edit'},
  ),
]);

void main() {
  group('canManagePeople', () {
    test('vínculo activo con members.manage administra', () {
      expect(canManagePeople(grantor()), isTrue);
    });

    test('un trabajador con la concesión administra: el perfil no decide', () {
      expect(
        canManagePeople(
          grantor(profile: 'WORKER', permissions: {'members.manage'}),
        ),
        isTrue,
      );
    });

    test('un dueño SIN la concesión no administra', () {
      expect(
        canManagePeople(
          grantor(permissions: {'animals.view', 'finance.close'}),
        ),
        isFalse,
      );
    });

    test('vínculo revocado con la concesión no administra', () {
      expect(
        canManagePeople(grantor(status: MembershipStatus.revoked)),
        isFalse,
      );
    });

    test('sin vínculo no administra', () {
      expect(canManagePeople(null), isFalse);
    });

    test('el permiso canónico de trabajadores no habilita otros perfiles', () {
      final membership = grantor(permissions: {'vinculo.manage_workers'});
      expect(canManagePeople(membership), isTrue);
      expect(canReadRanchPeople(membership), isFalse);
      expect(invitableProfiles(membership), ['WORKER']);
    });
  });

  group('permissionOffers', () {
    test('trabajador: nada fuera del perfil; lo que quien concede no tiene '
        'sale notHeldByGrantor; código sin etiqueta → unknownCode', () {
      final offers = permissionOffers(
        grantor: grantor(),
        targetProfile: 'WORKER',
        profiles: profiles(),
      );
      expect(offers, {
        'animals.view': PermissionOffer.available,
        'weights.capture': PermissionOffer.notHeldByGrantor,
        'finance.view': PermissionOffer.notHeldByGrantor,
        'codigo.futuro': PermissionOffer.unknownCode,
      });
      // Orden de presentación: catálogo y después desconocidos.
      expect(offers.keys.toList(), [
        'animals.view',
        'weights.capture',
        'finance.view',
        'codigo.futuro',
      ]);
      expect(offers.containsKey('members.manage'), isFalse);
    });

    test('dueño: lo que quien concede no tiene sale notHeldByGrantor', () {
      final offers = permissionOffers(
        grantor: grantor(),
        targetProfile: 'OWNER',
        profiles: profiles(),
      );
      expect(offers, {
        'animals.view': PermissionOffer.available,
        'finance.view': PermissionOffer.notHeldByGrantor,
        'members.manage': PermissionOffer.available,
      });
    });

    for (final profile in [
      'PRIVATE_VETERINARIAN',
      'ASSOCIATION_VETERINARIAN',
    ]) {
      test('$profile: los límites del perfil salen available aunque quien '
          'concede no los tenga', () {
        final offers = permissionOffers(
          grantor: grantor(),
          targetProfile: profile,
          profiles: profiles(),
        );
        expect(offers, isNotEmpty);
        expect(offers.values.toSet(), {PermissionOffer.available});
        expect(offers.keys.toSet(), profiles().limitsFor(profile));
      });
    }

    test('sin límites conocidos para el perfil no se ofrece nada', () {
      expect(
        permissionOffers(
          grantor: grantor(),
          targetProfile: 'EVALUATOR',
          profiles: profiles(),
        ),
        isEmpty,
      );
      expect(
        permissionOffers(
          grantor: grantor(),
          targetProfile: 'WORKER',
          profiles: PermissionProfiles(const []),
        ),
        isEmpty,
      );
    });

    test('quien no administra personas no ofrece nada', () {
      expect(
        permissionOffers(
          grantor: grantor(permissions: {'animals.view'}),
          targetProfile: 'WORKER',
          profiles: profiles(),
        ),
        isEmpty,
      );
    });
  });

  group('invitableProfiles', () {
    test('un vínculo de dueño con la concesión ofrece los cuatro perfiles', () {
      expect(invitableProfiles(grantor()), [
        'WORKER',
        'OWNER',
        'PRIVATE_VETERINARIAN',
        'ASSOCIATION_VETERINARIAN',
      ]);
    });

    test('OWNER solo lo ofrece un vínculo de perfil OWNER', () {
      final profiles = invitableProfiles(
        grantor(profile: 'WORKER', permissions: {'members.manage'}),
      );
      expect(profiles, isNot(contains('OWNER')));
      expect(profiles, [
        'WORKER',
        'PRIVATE_VETERINARIAN',
        'ASSOCIATION_VETERINARIAN',
      ]);
    });

    test('sin concesión, revocado o sin vínculo → vacío', () {
      expect(
        invitableProfiles(grantor(permissions: {'animals.view'})),
        isEmpty,
      );
      expect(
        invitableProfiles(grantor(status: MembershipStatus.revoked)),
        isEmpty,
      );
      expect(invitableProfiles(null), isEmpty);
    });

    test('nunca ofrece perfiles institucionales', () {
      final profiles = invitableProfiles(grantor());
      expect(profiles, isNot(contains('ASSOCIATION_ADMIN')));
      expect(profiles, isNot(contains('EVALUATOR')));
    });
  });

  group('canEditPermissions', () {
    test(
      'editar un codueño exige la concesión de invitación, no de retiro',
      () {
        MemberAction editWith(Set<String> permissions) => canEditPermissions(
          grantor: grantor(permissions: permissions),
          accountId: _official,
          member: member(profile: 'OWNER'),
          officialOwnerId: _official,
        );
        expect(editWith({'vinculo.invite_co_owner'}), MemberAction.allowed);
        expect(editWith({'vinculo.revoke_co_owner'}), MemberAction.notGranted);
      },
    );

    test('quien administra puede ajustar a otra persona activa', () {
      expect(
        canEditPermissions(
          grantor: grantor(),
          accountId: _me,
          member: member(),
          officialOwnerId: _official,
        ),
        MemberAction.allowed,
      );
    });

    test('al dueño oficial nadie le cambia los permisos: quitárselos sería '
        'retirarlo de hecho', () {
      expect(
        canEditPermissions(
          grantor: grantor(),
          accountId: _me,
          member: member(userId: _official, profile: 'OWNER'),
          officialOwnerId: _official,
        ),
        MemberAction.officialOwner,
      );
    });

    test('a un codueño solo el dueño oficial le cambia los permisos', () {
      final coOwner = member(profile: 'OWNER');
      expect(
        canEditPermissions(
          grantor: grantor(),
          accountId: _me,
          member: coOwner,
          officialOwnerId: _official,
        ),
        MemberAction.onlyOfficialOwner,
      );
      expect(
        canEditPermissions(
          grantor: grantor(),
          accountId: _official,
          member: coOwner,
          officialOwnerId: _official,
        ),
        MemberAction.allowed,
      );
    });

    test('sin saber quién es el dueño oficial no se ofrece cambiar los '
        'permisos de un dueño, pero sí los de un trabajador', () {
      expect(
        canEditPermissions(
          grantor: grantor(),
          accountId: _me,
          member: member(profile: 'OWNER'),
          officialOwnerId: null,
        ),
        MemberAction.officialOwnerUnknown,
      );
      expect(
        canEditPermissions(
          grantor: grantor(),
          accountId: _me,
          member: member(),
          officialOwnerId: null,
        ),
        MemberAction.allowed,
      );
    });

    test('sin concesión → notGranted', () {
      expect(
        canEditPermissions(
          grantor: grantor(permissions: {'animals.view'}),
          accountId: _me,
          member: member(),
          officialOwnerId: _official,
        ),
        MemberAction.notGranted,
      );
      expect(
        canEditPermissions(
          grantor: null,
          accountId: _me,
          member: member(),
          officialOwnerId: _official,
        ),
        MemberAction.notGranted,
      );
    });

    test('propio vínculo → ownLink, sin distinguir mayúsculas', () {
      expect(
        canEditPermissions(
          grantor: grantor(),
          accountId: _me.toUpperCase(),
          member: member(userId: _me),
          officialOwnerId: _official,
        ),
        MemberAction.ownLink,
      );
    });

    test('vínculo inactivo → notActive', () {
      expect(
        canEditPermissions(
          grantor: grantor(),
          accountId: _me,
          member: member(status: MembershipStatus.revoked),
          officialOwnerId: _official,
        ),
        MemberAction.notActive,
      );
    });
  });

  group('canRevoke', () {
    MemberAction revoke({
      RanchMembership? by,
      String accountId = _me,
      required RanchMember target,
      String? officialOwnerId = _official,
    }) => canRevoke(
      grantor: by ?? grantor(),
      accountId: accountId,
      member: target,
      officialOwnerId: officialOwnerId,
    );

    test('sin concesión → notGranted', () {
      expect(
        revoke(
          by: grantor(permissions: {'animals.view'}),
          target: member(),
        ),
        MemberAction.notGranted,
      );
    });

    test('propio vínculo → ownLink (también el dueño oficial)', () {
      expect(revoke(target: member(userId: _me)), MemberAction.ownLink);
      expect(
        revoke(
          accountId: _official,
          target: member(userId: _official, profile: 'OWNER'),
        ),
        MemberAction.ownLink,
      );
    });

    test('vínculo inactivo → notActive', () {
      expect(
        revoke(target: member(status: MembershipStatus.revoked)),
        MemberAction.notActive,
      );
    });

    test('el dueño oficial nunca se retira', () {
      expect(
        revoke(
          target: member(userId: _official, profile: 'OWNER'),
        ),
        MemberAction.officialOwner,
      );
      // Aunque su perfil no fuera OWNER.
      expect(
        revoke(target: member(userId: _official)),
        MemberAction.officialOwner,
      );
    });

    test('comparación de cuentas sin distinguir mayúsculas', () {
      expect(
        revoke(
          target: member(userId: _official, profile: 'OWNER'),
          officialOwnerId: _official.toUpperCase(),
        ),
        MemberAction.officialOwner,
      );
      expect(
        revoke(
          accountId: _official.toUpperCase(),
          target: member(profile: 'OWNER'),
        ),
        MemberAction.allowed,
      );
    });

    test('codueño: solo lo retira el dueño oficial', () {
      expect(
        revoke(
          accountId: _official,
          target: member(profile: 'OWNER'),
        ),
        MemberAction.allowed,
      );
      expect(
        revoke(target: member(profile: 'OWNER')),
        MemberAction.onlyOfficialOwner,
      );
    });

    test('dueño oficial desconocido → officialOwnerUnknown para un dueño', () {
      expect(
        revoke(target: member(profile: 'OWNER'), officialOwnerId: null),
        MemberAction.officialOwnerUnknown,
      );
    });

    test('trabajador: lo retira quien administra aunque no sea el oficial', () {
      expect(revoke(target: member()), MemberAction.allowed);
      expect(
        revoke(
          by: grantor(profile: 'WORKER', permissions: {'members.manage'}),
          target: member(profile: 'PRIVATE_VETERINARIAN'),
        ),
        MemberAction.allowed,
      );
      expect(
        revoke(target: member(), officialOwnerId: null),
        MemberAction.allowed,
      );
    });
  });

  test('sameAccount no distingue mayúsculas', () {
    expect(sameAccount(_me, _me.toUpperCase()), isTrue);
    expect(sameAccount(_me, _other), isFalse);
  });
}
