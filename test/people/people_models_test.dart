import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/people/people_models.dart';
import 'package:ovimobile/session/session_models.dart';

const _invitationId = 'b7c6d5e4-f3a2-4b1c-9d8e-7f6a5b4c3d2e';
const _ranchId = '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f';
const _memberId = 'c1d2e3f4-a5b6-4c7d-8e9f-0a1b2c3d4e5f';
const _userId = 'd0000000-0000-4000-8000-000000000001';
const _phone = '+5200000000001';

Map<String, Object?> invitationJson({
  Map<String, Object?> extra = const {},
  Set<String> without = const {},
}) => {
  'id': _invitationId,
  'version': 3,
  'telefono': _phone,
  'profile': 'WORKER',
  'permissions': ['weights.capture', 'animals.view'],
  'status': 'PENDING',
  'expires_at': '2026-12-08T18:00:00Z',
  'ranch_id': _ranchId,
  ...extra,
}..removeWhere((key, _) => without.contains(key));

Map<String, Object?> memberJson({
  Map<String, Object?> extra = const {},
  Set<String> without = const {},
}) => {
  'id': _memberId,
  'version': 2,
  'user_id': _userId,
  'profile': 'WORKER',
  'permissions': ['animals.view'],
  'status': 'ACTIVE',
  'valid_from': '2026-11-20T18:00:00Z',
  'valid_until': null,
  ...extra,
}..removeWhere((key, _) => without.contains(key));

Map<String, Object?> profileJson(
  String code,
  String version,
  List<String> permissions, {
  bool accreditation = false,
}) => {
  'code': code,
  'version': version,
  'permissions': permissions,
  'requires_professional_accreditation': accreditation,
};

void main() {
  group('InvitationStatus.fromCode', () {
    for (final (code, status) in [
      ('PENDING', InvitationStatus.pending),
      ('APPROVED', InvitationStatus.accepted),
      ('ACCEPTED', InvitationStatus.accepted),
      ('REJECTED', InvitationStatus.rejected),
      ('CANCELLED', InvitationStatus.cancelled),
      ('EXPIRED', InvitationStatus.expired),
    ]) {
      test('$code → ${status.name}', () {
        expect(InvitationStatus.fromCode(code), status);
      });
    }

    test('APPROVED y ACCEPTED significan lo mismo: aceptada', () {
      expect(
        InvitationStatus.fromCode('APPROVED'),
        InvitationStatus.fromCode('ACCEPTED'),
      );
      expect(InvitationStatus.accepted.label, 'Aceptada');
    });

    for (final code in <Object?>['pending', 'REVOKED', '', null, 3]) {
      test('código desconocido ($code) → unknown', () {
        expect(InvitationStatus.fromCode(code), InvitationStatus.unknown);
      });
    }
  });

  group('RanchInvitation.tryParse', () {
    test('lee una invitación válida', () {
      final invitation = RanchInvitation.tryParse(invitationJson())!;
      expect(invitation.id, _invitationId);
      expect(invitation.version, 3);
      expect(invitation.phone, _phone);
      expect(invitation.profile, 'WORKER');
      expect(invitation.permissions, ['weights.capture', 'animals.view']);
      expect(invitation.status, InvitationStatus.pending);
      expect(invitation.expiresAt, DateTime.utc(2026, 12, 8, 18));
      expect(invitation.ranchId, _ranchId);
    });

    test('normaliza los identificadores a minúsculas', () {
      final invitation = RanchInvitation.tryParse(
        invitationJson(
          extra: {
            'id': _invitationId.toUpperCase(),
            'ranch_id': _ranchId.toUpperCase(),
          },
        ),
      )!;
      expect(invitation.id, _invitationId);
      expect(invitation.ranchId, _ranchId);
    });

    test('acepta expires_at con desfase de zona', () {
      final invitation = RanchInvitation.tryParse(
        invitationJson(extra: {'expires_at': '2026-12-08T12:00:00-06:00'}),
      )!;
      expect(invitation.expiresAt, DateTime.utc(2026, 12, 8, 18));
    });

    test('telefono ausente: se lee sin teléfono', () {
      final invitation = RanchInvitation.tryParse(
        invitationJson(without: {'telefono'}),
      )!;
      expect(invitation.phone, isNull);
    });

    test('telefono null: se lee sin teléfono', () {
      final invitation = RanchInvitation.tryParse(
        invitationJson(extra: {'telefono': null}),
      )!;
      expect(invitation.phone, isNull);
    });

    test('ranch_id ausente: se lee sin rancho', () {
      final invitation = RanchInvitation.tryParse(
        invitationJson(without: {'ranch_id'}),
      )!;
      expect(invitation.ranchId, isNull);
    });

    test('tolera campos nuevos', () {
      final invitation = RanchInvitation.tryParse(
        invitationJson(
          extra: {
            'created_at': '2026-12-01T18:00:00Z',
            'campo_futuro': {'a': 1},
          },
        ),
      );
      expect(invitation, isNotNull);
    });

    test('un estado desconocido se lee como unknown', () {
      final invitation = RanchInvitation.tryParse(
        invitationJson(extra: {'status': 'ESTADO_FUTURO'}),
      )!;
      expect(invitation.status, InvitationStatus.unknown);
      expect(invitation.isPending, isFalse);
      expect(invitation.canResend, isFalse);
    });

    test('la lista de permisos no se puede modificar', () {
      final invitation = RanchInvitation.tryParse(invitationJson())!;
      expect(
        () => invitation.permissions.add('finance.view'),
        throwsUnsupportedError,
      );
    });

    for (final (label, json) in <(String, Object? Function())>[
      ('no es objeto', () => [invitationJson()]),
      ('null', () => null),
      ('id no UUID', () => invitationJson(extra: {'id': 'invitacion-1'})),
      ('sin id', () => invitationJson(without: {'id'})),
      ('versión 0', () => invitationJson(extra: {'version': 0})),
      ('versión negativa', () => invitationJson(extra: {'version': -1})),
      ('versión como texto', () => invitationJson(extra: {'version': '3'})),
      ('versión decimal', () => invitationJson(extra: {'version': 3.5})),
      (
        'versión mayor que un entero de 32 bits',
        () => invitationJson(extra: {'version': 2147483648}),
      ),
      ('sin profile', () => invitationJson(without: {'profile'})),
      ('profile vacío', () => invitationJson(extra: {'profile': ''})),
      (
        'permissions con repetidos',
        () => invitationJson(
          extra: {
            'permissions': ['animals.view', 'animals.view'],
          },
        ),
      ),
      (
        'permissions que no es lista',
        () => invitationJson(extra: {'permissions': 'animals.view'}),
      ),
      (
        'permissions con un código vacío',
        () => invitationJson(
          extra: {
            'permissions': [''],
          },
        ),
      ),
      (
        'permissions con un elemento que no es texto',
        () => invitationJson(
          extra: {
            'permissions': [1],
          },
        ),
      ),
      ('sin permissions', () => invitationJson(without: {'permissions'})),
      (
        'expires_at sin zona',
        () => invitationJson(extra: {'expires_at': '2026-12-08T18:00:00'}),
      ),
      (
        'expires_at solo fecha',
        () => invitationJson(extra: {'expires_at': '2026-12-08'}),
      ),
      ('sin expires_at', () => invitationJson(without: {'expires_at'})),
      ('sin status', () => invitationJson(without: {'status'})),
      ('status no es texto', () => invitationJson(extra: {'status': 1})),
      (
        'teléfono sin +',
        () => invitationJson(extra: {'telefono': '5200000000001'}),
      ),
      (
        'teléfono con espacios',
        () => invitationJson(extra: {'telefono': '+52 00 0000 0001'}),
      ),
      (
        'teléfono de más de 15 dígitos',
        () => invitationJson(extra: {'telefono': '+5200000000000001'}),
      ),
      (
        'teléfono que empieza con 0',
        () => invitationJson(extra: {'telefono': '+0200000000001'}),
      ),
      ('teléfono no es texto', () => invitationJson(extra: {'telefono': 52})),
      (
        'ranch_id no UUID',
        () => invitationJson(extra: {'ranch_id': 'rancho-1'}),
      ),
    ]) {
      test('rechaza: $label', () {
        expect(RanchInvitation.tryParse(json()), isNull);
      });
    }

    group('isPending y canResend', () {
      for (final (code, pending, resend) in [
        ('PENDING', true, true),
        ('EXPIRED', false, true),
        ('ACCEPTED', false, false),
        ('APPROVED', false, false),
        ('REJECTED', false, false),
        ('CANCELLED', false, false),
      ]) {
        test('$code: pendiente=$pending, reenviable=$resend', () {
          final invitation = RanchInvitation.tryParse(
            invitationJson(extra: {'status': code}),
          )!;
          expect(invitation.isPending, pending);
          expect(invitation.canResend, resend);
        });
      }
    });
  });

  group('RanchMember.tryParse', () {
    test('lee un vínculo activo sin fecha de término', () {
      final member = RanchMember.tryParse(memberJson())!;
      expect(member.id, _memberId);
      expect(member.version, 2);
      expect(member.userId, _userId);
      expect(member.profile, 'WORKER');
      expect(member.permissions, ['animals.view']);
      expect(member.status, MembershipStatus.active);
      expect(member.isActive, isTrue);
      expect(member.validFrom, DateTime.utc(2026, 11, 20, 18));
      expect(member.validUntil, isNull);
    });

    test('valid_until ausente equivale a sin fecha de término', () {
      final member = RanchMember.tryParse(memberJson(without: {'valid_until'}));
      expect(member!.validUntil, isNull);
    });

    test('vínculo revocado con fecha de término', () {
      final member = RanchMember.tryParse(
        memberJson(
          extra: {'status': 'REVOKED', 'valid_until': '2026-11-30T18:00:00Z'},
        ),
      )!;
      expect(member.status, MembershipStatus.revoked);
      expect(member.isActive, isFalse);
      expect(member.validUntil, DateTime.utc(2026, 11, 30, 18));
    });

    test('un estado desconocido nunca se lee como activo', () {
      final member = RanchMember.tryParse(
        memberJson(extra: {'status': 'ESTADO_FUTURO'}),
      )!;
      expect(member.isActive, isFalse);
    });

    test('normaliza identificadores a minúsculas y tolera campos nuevos', () {
      final member = RanchMember.tryParse(
        memberJson(
          extra: {
            'id': _memberId.toUpperCase(),
            'user_id': _userId.toUpperCase(),
            'campo_futuro': true,
          },
        ),
      )!;
      expect(member.id, _memberId);
      expect(member.userId, _userId);
    });

    test('permisos vacíos significan sin concesiones', () {
      final member = RanchMember.tryParse(
        memberJson(extra: {'permissions': <String>[]}),
      )!;
      expect(member.permissions, isEmpty);
    });

    for (final (label, json) in <(String, Object? Function())>[
      ('no es objeto', () => 'vínculo'),
      ('id no UUID', () => memberJson(extra: {'id': 'vinculo-1'})),
      ('sin id', () => memberJson(without: {'id'})),
      ('versión 0', () => memberJson(extra: {'version': 0})),
      ('user_id no UUID', () => memberJson(extra: {'user_id': 'cuenta-1'})),
      ('sin user_id', () => memberJson(without: {'user_id'})),
      ('profile vacío', () => memberJson(extra: {'profile': ''})),
      ('sin status', () => memberJson(without: {'status'})),
      (
        'permissions con repetidos',
        () => memberJson(
          extra: {
            'permissions': ['animals.view', 'animals.view'],
          },
        ),
      ),
      (
        'permissions que no es lista',
        () => memberJson(extra: {'permissions': null}),
      ),
      ('sin valid_from', () => memberJson(without: {'valid_from'})),
      (
        'valid_from sin zona',
        () => memberJson(extra: {'valid_from': '2026-11-20T18:00:00'}),
      ),
      (
        'valid_until inválido',
        () => memberJson(extra: {'valid_until': 'mañana'}),
      ),
    ]) {
      test('rechaza: $label', () {
        expect(RanchMember.tryParse(json()), isNull);
      });
    }
  });

  group('PermissionProfiles', () {
    test('lee la forma de OviAPI y entrega los límites por perfil', () {
      final profiles = PermissionProfiles.tryParse([
        profileJson('OWNER', '1.0', ['animals.view', 'members.manage']),
        profileJson('PRIVATE_VETERINARIAN', '1.0', [
          'health.capture',
        ], accreditation: true),
      ])!;
      expect(profiles.limitsFor('OWNER'), {'animals.view', 'members.manage'});
      expect(profiles.limitsFor('PRIVATE_VETERINARIAN'), {'health.capture'});
    });

    test('un perfil que el servidor no describe no tiene límites', () {
      final profiles = PermissionProfiles.tryParse([
        profileJson('OWNER', '1.0', ['animals.view']),
      ])!;
      expect(profiles.limitsFor('WORKER'), isNull);
    });

    test('lista vacía: ningún perfil tiene límites', () {
      final profiles = PermissionProfiles.tryParse(<Object?>[])!;
      expect(profiles.limitsFor('OWNER'), isNull);
    });

    test('varias versiones: vale la más reciente (1.10 > 1.9), sin importar '
        'el orden', () {
      final newer = profileJson('WORKER', '1.10', ['weights.capture']);
      final older = profileJson('WORKER', '1.9', ['animals.view']);
      for (final list in [
        [older, newer],
        [newer, older],
      ]) {
        final profiles = PermissionProfiles.tryParse(list)!;
        expect(profiles.limitsFor('WORKER'), {'weights.capture'});
      }
    });

    test('2 es más reciente que 1.10 y 1.0.1 que 1.0', () {
      final profiles = PermissionProfiles.tryParse([
        profileJson('WORKER', '2', ['finance.view']),
        profileJson('WORKER', '1.10', ['weights.capture']),
        profileJson('OWNER', '1.0', ['animals.view']),
        profileJson('OWNER', '1.0.1', ['animals.edit']),
      ])!;
      expect(profiles.limitsFor('WORKER'), {'finance.view'});
      expect(profiles.limitsFor('OWNER'), {'animals.edit'});
    });

    test('los límites no se pueden modificar', () {
      final profiles = PermissionProfiles.tryParse([
        profileJson('OWNER', '1.0', ['animals.view']),
      ])!;
      expect(
        () => profiles.limitsFor('OWNER')!.add('finance.view'),
        throwsUnsupportedError,
      );
    });

    for (final (label, json) in <(String, Object? Function())>[
      ('no es lista', () => {'OWNER': <String>[]}),
      ('elemento que no es objeto', () => ['OWNER']),
      ('code vacío', () => [profileJson('', '1.0', [])]),
      (
        'sin code',
        () => [
          {'version': '1.0', 'permissions': <String>[]},
        ],
      ),
      (
        'versión numérica en vez de texto',
        () => [
          {'code': 'OWNER', 'version': 1, 'permissions': <String>[]},
        ],
      ),
      ('versión vacía', () => [profileJson('OWNER', '', [])]),
      (
        'permisos repetidos',
        () => [
          profileJson('OWNER', '1.0', ['animals.view', 'animals.view']),
        ],
      ),
      (
        'permissions que no es lista',
        () => [
          {'code': 'OWNER', 'version': '1.0', 'permissions': 'animals.view'},
        ],
      ),
    ]) {
      test('rechaza: $label', () {
        expect(PermissionProfiles.tryParse(json()), isNull);
      });
    }
  });

  group('permissionLabel y sortPermissions', () {
    test('las facultades del contrato tienen etiqueta en español', () {
      expect(
        permissionLabel('members.manage'),
        'Administrar personas y permisos',
      );
      expect(permissionLabel('animals.view'), isNotEmpty);
      for (final code in knownPermissionCodes) {
        expect(permissionLabel(code), isNotNull, reason: code);
      }
    });

    test('un código que esta versión no conoce no tiene etiqueta', () {
      expect(permissionLabel('vinculo.no_documentado'), isNull);
      expect(permissionLabel(''), isNull);
      expect(permissionLabel('ANIMALS.VIEW'), isNull);
    });

    test('el permiso vigente de trabajadores tiene una etiqueta', () {
      expect(
        permissionLabel('vinculo.manage_workers'),
        'Administrar trabajadores',
      );
    });

    test('ordena primero los conocidos en el orden del catálogo y después '
        'los desconocidos por código, sin repetidos', () {
      expect(
        sortPermissions([
          'zeta.desconocido',
          'members.manage',
          'alfa.desconocido',
          'animals.view',
          'zeta.desconocido',
          'weights.capture',
        ]),
        [
          'animals.view',
          'weights.capture',
          'members.manage',
          'alfa.desconocido',
          'zeta.desconocido',
        ],
      );
    });

    test('lista vacía', () {
      expect(sortPermissions(const []), isEmpty);
    });
  });

  group('normalizeInvitationPhone', () {
    for (final (input, expected) in [
      (_phone, _phone),
      ('+52 00 0000 0001', '+520000000001'),
      ('+52-00-0000-0001', '+520000000001'),
      ('+52 (00) 0000-0001', '+520000000001'),
      ('  +5200000000001  ', _phone),
      ('+1 (000) 000-0001', '+10000000001'),
    ]) {
      test('«$input» → $expected', () {
        expect(normalizeInvitationPhone(input), expected);
      });
    }

    for (final input in [
      // Sin `+` no se supone un país.
      '5200000000001',
      '00 0000 0001',
      '0000000001',
      '',
      '+',
      '+0200000000001',
      '+52 00 0000 00001 234',
      '+52.00.0000.0001',
      '+52 00 0000 000a',
      '++5200000000001',
    ]) {
      test('rechaza «$input»', () {
        expect(normalizeInvitationPhone(input), isNull);
      });
    }
  });

  group('reasonProblem', () {
    test('obligatorio vacío o solo espacios: pide el motivo', () {
      expect(reasonProblem(''), 'Escribe el motivo.');
      expect(reasonProblem('    '), 'Escribe el motivo.');
    });

    test('opcional vacío es válido', () {
      expect(reasonProblem('', required: false), isNull);
      expect(reasonProblem('   ', required: false), isNull);
    });

    test('opcional con texto también exige la longitud', () {
      expect(
        reasonProblem('corto', required: false),
        'Escribe al menos 10 caracteres.',
      );
    });

    test('menos de 10 caracteres tras recortar', () {
      expect(
        reasonProblem('   123456789   '),
        'Escribe al menos 10 caracteres.',
      );
    });

    test('exactamente 10 y 1000 caracteres son válidos', () {
      expect(reasonProblem('1234567890'), isNull);
      expect(reasonProblem('  ${'a' * 1000}  '), isNull);
    });

    test('más de 1000 caracteres', () {
      expect(reasonProblem('a' * 1001), 'Escribe como máximo 1000 caracteres.');
    });
  });

  group('isResourceId', () {
    test('acepta UUID en minúsculas o mayúsculas y rechaza otro texto', () {
      expect(isResourceId(_ranchId), isTrue);
      expect(isResourceId(_ranchId.toUpperCase()), isTrue);
      expect(isResourceId('rancho-1'), isFalse);
      expect(isResourceId('$_ranchId/'), isFalse);
      expect(isResourceId(''), isFalse);
    });
  });
}
