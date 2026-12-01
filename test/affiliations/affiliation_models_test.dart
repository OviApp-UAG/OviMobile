import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/affiliations/affiliation_models.dart';

// Identificadores inventados (UUID v4) para las pruebas.
const _affiliationId = 'a1b2c3d4-e5f6-4789-8abc-def012345678';
const _associationId = '7c6b5a49-3827-4d16-a5f4-e3d2c1b0a998';
const _operationId = '2c9d4e1f-7a3b-4c5d-9e8f-0a1b2c3d4e5f';

const _institutionalCodes = [
  'IDENTIFICATION',
  'INVENTORY',
  'BIRTHS',
  'FILIATION',
  'PROCEDURES',
];

/// Afiliación completa y válida según lo que entrega OviAPI.
Map<String, Object?> affiliationJson({Map<String, Object?> extra = const {}}) =>
    {
      'id': _affiliationId,
      'version': 3,
      'association_id': _associationId,
      'status': 'WITHDRAWAL_PENDING',
      'shared_sections': [..._institutionalCodes, 'HEALTH'],
      'terms_version': '2026-11',
      'requested_at': '2026-11-20T18:00:00Z',
      'active_from': '2026-11-21T09:30:00-06:00',
      'withdrawal_requested_at': '2026-11-28T12:00:00.250Z',
      'withdrawal_due_at': '2026-12-05T06:00:00Z',
      'ended_at': null,
      ...extra,
    };

String _reasonOf(int runes, {String unit = 'a'}) => unit * runes;

void main() {
  group('AffiliationStatus', () {
    test('lee los cinco códigos del contrato', () {
      expect(AffiliationStatus.fromCode('PENDING'), AffiliationStatus.pending);
      expect(AffiliationStatus.fromCode('ACTIVE'), AffiliationStatus.active);
      expect(
        AffiliationStatus.fromCode('REJECTED'),
        AffiliationStatus.rejected,
      );
      expect(
        AffiliationStatus.fromCode('WITHDRAWAL_PENDING'),
        AffiliationStatus.withdrawalPending,
      );
      expect(AffiliationStatus.fromCode('ENDED'), AffiliationStatus.ended);
    });

    test('un código desconocido es unrecognized y nunca vigente', () {
      for (final code in ['SUSPENDED', 'active', '', 'ACTIVE ']) {
        final status = AffiliationStatus.fromCode(code);
        expect(status, AffiliationStatus.unrecognized, reason: code);
        expect(status.isLive, isFalse, reason: code);
      }
      expect(AffiliationStatus.unrecognized.code, isNull);
    });

    test('isLive solo para activa y salida en curso', () {
      final live = {
        for (final status in AffiliationStatus.values)
          if (status.isLive) status,
      };
      expect(live, {
        AffiliationStatus.active,
        AffiliationStatus.withdrawalPending,
      });
    });

    test('cada estado tiene etiqueta en español no vacía', () {
      for (final status in AffiliationStatus.values) {
        expect(status.label.trim(), isNotEmpty, reason: status.name);
      }
    });
  });

  group('SharedSection', () {
    test('institucionales y opcionales', () {
      expect(
        SharedSection.institutional.map((section) => section.code),
        _institutionalCodes,
      );
      expect(SharedSection.optionalSections.map((section) => section.code), [
        'HEALTH',
        'FINANCE',
      ]);
      expect(SharedSection.health.optional, isTrue);
      expect(SharedSection.finance.optional, isTrue);
      for (final section in SharedSection.institutional) {
        expect(section.optional, isFalse, reason: section.code);
      }
    });

    test('fromCode reconoce los códigos y devuelve null si no', () {
      for (final section in SharedSection.values) {
        expect(SharedSection.fromCode(section.code), section);
      }
      expect(SharedSection.fromCode('GENETICS'), isNull);
      expect(SharedSection.fromCode('health'), isNull);
    });

    test('sharedSectionLabel de un código conocido usa su etiqueta', () {
      expect(sharedSectionLabel('FINANCE'), SharedSection.finance.label);
    });

    test('sharedSectionLabel de un código desconocido no lanza ni queda '
        'vacío', () {
      for (final code in ['GENETICS', '', 'finance']) {
        final label = sharedSectionLabel(code);
        expect(label.trim(), isNotEmpty, reason: code);
        expect(label, isNot(code));
      }
    });
  });

  group('AffiliationRecord.tryParse', () {
    test('objeto completo válido', () {
      final record = AffiliationRecord.tryParse(affiliationJson())!;
      expect(record.id, _affiliationId);
      expect(record.version, 3);
      expect(record.associationId, _associationId);
      expect(record.status, AffiliationStatus.withdrawalPending);
      expect(record.statusCode, 'WITHDRAWAL_PENDING');
      expect(record.sharedSections, [..._institutionalCodes, 'HEALTH']);
      expect(record.termsVersion, '2026-11');
      expect(record.requestedAt, DateTime.utc(2026, 11, 20, 18));
      expect(record.requestedAt.isUtc, isTrue);
      // Con desplazamiento: se convierte a UTC.
      expect(record.activeFrom, DateTime.utc(2026, 11, 21, 15, 30));
      expect(record.activeFrom!.isUtc, isTrue);
      expect(
        record.withdrawalRequestedAt,
        DateTime.utc(2026, 11, 28, 12, 0, 0, 250),
      );
      expect(record.withdrawalDueAt, DateTime.utc(2026, 12, 5, 6));
      expect(record.endedAt, isNull);
    });

    test('identificadores en mayúsculas se guardan en minúsculas', () {
      final record = AffiliationRecord.tryParse(
        affiliationJson(
          extra: {
            'id': _affiliationId.toUpperCase(),
            'association_id': _associationId.toUpperCase(),
          },
        ),
      )!;
      expect(record.id, _affiliationId);
      expect(record.associationId, _associationId);
    });

    test('las secciones compartidas no se pueden modificar', () {
      final record = AffiliationRecord.tryParse(affiliationJson())!;
      expect(() => record.sharedSections.add('X'), throwsUnsupportedError);
    });

    test('campos opcionales ausentes', () {
      final json = affiliationJson()
        ..remove('terms_version')
        ..remove('active_from')
        ..remove('withdrawal_requested_at')
        ..remove('withdrawal_due_at')
        ..remove('ended_at');
      final record = AffiliationRecord.tryParse(json)!;
      expect(record.termsVersion, isNull);
      expect(record.activeFrom, isNull);
      expect(record.withdrawalRequestedAt, isNull);
      expect(record.withdrawalDueAt, isNull);
      expect(record.endedAt, isNull);
    });

    test('campos opcionales en null', () {
      final record = AffiliationRecord.tryParse(
        affiliationJson(
          extra: {
            'terms_version': null,
            'active_from': null,
            'withdrawal_requested_at': null,
            'withdrawal_due_at': null,
            'ended_at': null,
          },
        ),
      )!;
      expect(record.termsVersion, isNull);
      expect(record.activeFrom, isNull);
      expect(record.withdrawalRequestedAt, isNull);
      expect(record.withdrawalDueAt, isNull);
      expect(record.endedAt, isNull);
    });

    test('lista de secciones vacía es válida', () {
      final record = AffiliationRecord.tryParse(
        affiliationJson(extra: {'shared_sections': <Object?>[]}),
      )!;
      expect(record.sharedSections, isEmpty);
    });

    test('un status desconocido se conserva como unrecognized', () {
      final record = AffiliationRecord.tryParse(
        affiliationJson(extra: {'status': 'SUSPENDED'}),
      )!;
      expect(record.status, AffiliationStatus.unrecognized);
      expect(record.statusCode, 'SUSPENDED');
      expect(record.status.isLive, isFalse);
    });

    test('tolera campos nuevos', () {
      final record = AffiliationRecord.tryParse(
        affiliationJson(
          extra: {
            'campo_futuro': {'anidado': true},
            'otro_campo': [1, 2, 3],
          },
        ),
      );
      expect(record, isNotNull);
    });

    test('rechaza lo que no es un mapa', () {
      for (final value in <Object?>[
        null,
        'afiliación',
        42,
        [affiliationJson()],
      ]) {
        expect(AffiliationRecord.tryParse(value), isNull, reason: '$value');
      }
    });

    final invalid = <(String, Map<String, Object?>)>[
      ('id sin forma de UUID', affiliationJson(extra: {'id': 'afiliacion-1'})),
      ('id no texto', affiliationJson(extra: {'id': 7})),
      ('id con ruta', affiliationJson(extra: {'id': '$_affiliationId/../x'})),
      (
        'association_id sin forma de UUID',
        affiliationJson(extra: {'association_id': 'asociacion-ficticia'}),
      ),
      ('association_id ausente', affiliationJson()..remove('association_id')),
      ('version 0', affiliationJson(extra: {'version': 0})),
      ('version negativa', affiliationJson(extra: {'version': -1})),
      (
        'version mayor que 2147483647',
        affiliationJson(extra: {'version': 2147483648}),
      ),
      ('version decimal', affiliationJson(extra: {'version': 1.5})),
      ('version de texto', affiliationJson(extra: {'version': '3'})),
      ('version ausente', affiliationJson()..remove('version')),
      ('status vacío', affiliationJson(extra: {'status': ''})),
      ('status no texto', affiliationJson(extra: {'status': 1})),
      (
        'shared_sections que no es lista',
        affiliationJson(extra: {'shared_sections': 'IDENTIFICATION'}),
      ),
      ('shared_sections ausente', affiliationJson()..remove('shared_sections')),
      (
        'shared_sections con elemento no texto',
        affiliationJson(
          extra: {
            'shared_sections': ['IDENTIFICATION', 3],
          },
        ),
      ),
      (
        'shared_sections con elemento null',
        affiliationJson(
          extra: {
            'shared_sections': ['IDENTIFICATION', null],
          },
        ),
      ),
      (
        'shared_sections con elemento vacío',
        affiliationJson(
          extra: {
            'shared_sections': ['IDENTIFICATION', ''],
          },
        ),
      ),
      ('requested_at ausente', affiliationJson()..remove('requested_at')),
      ('requested_at null', affiliationJson(extra: {'requested_at': null})),
      (
        'requested_at sin zona',
        affiliationJson(extra: {'requested_at': '2026-11-20T18:00:00'}),
      ),
      (
        'requested_at solo fecha',
        affiliationJson(extra: {'requested_at': '2026-11-20'}),
      ),
      (
        'requested_at con espacio en lugar de T',
        affiliationJson(extra: {'requested_at': '2026-11-20 18:00:00Z'}),
      ),
      (
        'withdrawal_due_at mal formado',
        affiliationJson(extra: {'withdrawal_due_at': 'mañana'}),
      ),
      (
        'active_from sin zona',
        affiliationJson(extra: {'active_from': '2026-11-21T09:30:00'}),
      ),
      (
        'withdrawal_requested_at no texto',
        affiliationJson(extra: {'withdrawal_requested_at': 1764331200}),
      ),
      ('ended_at vacío', affiliationJson(extra: {'ended_at': ''})),
      ('terms_version vacío', affiliationJson(extra: {'terms_version': ''})),
      ('terms_version no texto', affiliationJson(extra: {'terms_version': 1})),
    ];
    for (final (label, json) in invalid) {
      test('rechaza: $label', () {
        expect(AffiliationRecord.tryParse(json), isNull);
      });
    }

    test('rechaza un instante con fecha inexistente (31 de febrero)', () {
      expect(
        AffiliationRecord.tryParse(
          affiliationJson(extra: {'requested_at': '2026-02-31T18:00:00Z'}),
        ),
        isNull,
      );
    });
  });

  group('AssociationSummary.tryParse', () {
    test('válido y recorta el nombre', () {
      final summary = AssociationSummary.tryParse({
        'id': _associationId.toUpperCase(),
        'nombre': '  Asociación Ficticia de Ovinocultores  ',
        'campo_futuro': true,
      })!;
      expect(summary.id, _associationId);
      expect(summary.name, 'Asociación Ficticia de Ovinocultores');
    });

    for (final (label, value) in <(String, Object?)>[
      ('no es mapa', 'Asociación Ficticia'),
      ('null', null),
      (
        'id sin forma de UUID',
        {'id': 'asociacion-1', 'nombre': 'Asociación Ficticia'},
      ),
      ('id ausente', {'nombre': 'Asociación Ficticia'}),
      ('nombre vacío', {'id': _associationId, 'nombre': ''}),
      ('nombre de solo espacios', {'id': _associationId, 'nombre': '   '}),
      ('nombre ausente', {'id': _associationId}),
      ('nombre no texto', {'id': _associationId, 'nombre': 5}),
    ]) {
      test('rechaza: $label', () {
        expect(AssociationSummary.tryParse(value), isNull);
      });
    }
  });

  group('AffiliationRequestDraft', () {
    AffiliationRequestDraft draft(Iterable<SharedSection> optional) =>
        AffiliationRequestDraft(
          associationId: _associationId,
          associationName: 'Asociación Ficticia del Valle',
          optionalSections: optional,
          termsVersion: '2026-11',
        );

    test('toJson sin secciones opcionales', () {
      expect(draft(const []).toJson(operationId: _operationId), {
        'operation_id': _operationId,
        'association_id': _associationId,
        'shared_sections': _institutionalCodes,
        'terms_version': '2026-11',
        'terms_accepted': true,
      });
    });

    test('toJson con las opcionales concedidas, en el orden del catálogo', () {
      final json = draft([SharedSection.finance, SharedSection.health])
          .toJson(operationId: _operationId);
      expect(json['shared_sections'], [
        ..._institutionalCodes,
        'HEALTH',
        'FINANCE',
      ]);
    });

    test('toJson con solo una opcional', () {
      final json = draft([SharedSection.finance])
          .toJson(operationId: _operationId);
      expect(json['shared_sections'], [..._institutionalCodes, 'FINANCE']);
    });

    test('las institucionales en optionalSections no se duplican', () {
      final request = draft([SharedSection.inventory, SharedSection.health]);
      expect(request.optionalSections, {SharedSection.health});
      expect(request.toJson(operationId: _operationId)['shared_sections'], [
        ..._institutionalCodes,
        'HEALTH',
      ]);
    });

    test('toJson lleva exactamente sus campos y nunca el nombre de la '
        'asociación', () {
      final json = draft([SharedSection.health])
          .toJson(operationId: _operationId);
      expect(json.keys.toSet(), {
        'operation_id',
        'association_id',
        'shared_sections',
        'terms_version',
        'terms_accepted',
      });
      expect(json['terms_accepted'], isTrue);
      expect(json.toString(), isNot(contains('Asociación Ficticia')));
    });

    test('sharedSections coincide con lo que viaja', () {
      final request = draft([SharedSection.health]);
      expect(
        request.sharedSections.map((section) => section.code),
        request.toJson(operationId: _operationId)['shared_sections'],
      );
    });
  });

  group('WithdrawalDraft', () {
    test('toJson lleva exactamente operation_id, base_version y motivo', () {
      const draft = WithdrawalDraft(
        affiliationId: _affiliationId,
        baseVersion: 4,
        reason: 'Cambio de asociación ficticia por cercanía.',
        associationName: 'Asociación Ficticia del Valle',
      );
      expect(draft.toJson(operationId: _operationId), {
        'operation_id': _operationId,
        'base_version': 4,
        'motivo': 'Cambio de asociación ficticia por cercanía.',
      });
    });
  });

  group('toStorage → fromStorage', () {
    test('ida y vuelta de una solicitud de afiliación', () {
      final original = AffiliationRequestDraft(
        associationId: _associationId,
        associationName: 'Asociación Ficticia del Valle',
        optionalSections: [SharedSection.finance, SharedSection.health],
        termsVersion: '2026-11',
      );
      final stored = original.toStorage();
      expect(stored['optional_sections'], ['HEALTH', 'FINANCE']);
      final read = AffiliationWriteDraft.fromStorage(stored);
      expect(read, isA<AffiliationRequestDraft>());
      final request = read! as AffiliationRequestDraft;
      expect(request.associationId, original.associationId);
      expect(request.associationName, original.associationName);
      expect(request.optionalSections, original.optionalSections);
      expect(request.termsVersion, original.termsVersion);
      expect(
        request.toJson(operationId: _operationId),
        original.toJson(operationId: _operationId),
      );
    });

    test('ida y vuelta de una solicitud sin opcionales', () {
      final original = AffiliationRequestDraft(
        associationId: _associationId,
        associationName: 'Asociación Ficticia del Valle',
        optionalSections: const [],
        termsVersion: 'v1',
      );
      final request =
          AffiliationWriteDraft.fromStorage(original.toStorage())!
              as AffiliationRequestDraft;
      expect(request.optionalSections, isEmpty);
    });

    test('ida y vuelta de una solicitud de baja', () {
      const original = WithdrawalDraft(
        affiliationId: _affiliationId,
        baseVersion: 2147483647,
        reason: 'Cerramos el rancho ficticio este año.',
        associationName: 'Asociación Ficticia del Valle',
      );
      final read = AffiliationWriteDraft.fromStorage(original.toStorage());
      expect(read, isA<WithdrawalDraft>());
      final withdrawal = read! as WithdrawalDraft;
      expect(withdrawal.affiliationId, original.affiliationId);
      expect(withdrawal.baseVersion, original.baseVersion);
      expect(withdrawal.reason, original.reason);
      expect(withdrawal.associationName, original.associationName);
      expect(
        withdrawal.toJson(operationId: _operationId),
        original.toJson(operationId: _operationId),
      );
    });

    Map<String, Object?> request({Map<String, Object?> extra = const {}}) => {
      'type': 'request',
      'association_id': _associationId,
      'association_name': 'Asociación Ficticia del Valle',
      'optional_sections': ['HEALTH'],
      'terms_version': '2026-11',
      ...extra,
    };

    Map<String, Object?> withdrawal({Map<String, Object?> extra = const {}}) =>
        {
          'type': 'withdrawal',
          'affiliation_id': _affiliationId,
          'base_version': 3,
          'reason': 'Cerramos el rancho ficticio este año.',
          'association_name': 'Asociación Ficticia del Valle',
          ...extra,
        };

    test('las bases de los casos inválidos sí se leen', () {
      expect(AffiliationWriteDraft.fromStorage(request()), isNotNull);
      expect(AffiliationWriteDraft.fromStorage(withdrawal()), isNotNull);
    });

    for (final (label, value) in <(String, Object?)>[
      ('no es mapa', 'request'),
      ('null', null),
      ('tipo desconocido', request(extra: {'type': 'transfer'})),
      ('sin tipo', request()..remove('type')),
      (
        'solicitud con association_id no UUID',
        request(extra: {'association_id': 'asociacion-1'}),
      ),
      (
        'solicitud sin nombre de asociación',
        request()..remove('association_name'),
      ),
      (
        'sección opcional desconocida',
        request(
          extra: {
            'optional_sections': ['GENETICS'],
          },
        ),
      ),
      (
        'sección institucional en optional_sections',
        request(
          extra: {
            'optional_sections': ['IDENTIFICATION'],
          },
        ),
      ),
      (
        'sección no texto',
        request(
          extra: {
            'optional_sections': [1],
          },
        ),
      ),
      (
        'optional_sections que no es lista',
        request(extra: {'optional_sections': 'HEALTH'}),
      ),
      ('terms_version vacío', request(extra: {'terms_version': ''})),
      (
        'terms_version con espacios de borde',
        request(extra: {'terms_version': ' 2026-11 '}),
      ),
      (
        'terms_version de 33 caracteres',
        request(extra: {'terms_version': 'v' * 33}),
      ),
      (
        'baja con affiliation_id no UUID',
        withdrawal(extra: {'affiliation_id': 'afiliacion-1'}),
      ),
      (
        'motivo con espacio inicial',
        withdrawal(extra: {'reason': ' Cerramos el rancho ficticio.'}),
      ),
      (
        'motivo con espacio final',
        withdrawal(extra: {'reason': 'Cerramos el rancho ficticio. '}),
      ),
      ('motivo de 9 caracteres', withdrawal(extra: {'reason': _reasonOf(9)})),
      (
        'motivo de 1001 caracteres',
        withdrawal(extra: {'reason': _reasonOf(1001)}),
      ),
      ('motivo vacío', withdrawal(extra: {'reason': ''})),
      ('motivo no texto', withdrawal(extra: {'reason': 12345678901})),
      ('base_version 0', withdrawal(extra: {'base_version': 0})),
      ('base_version negativa', withdrawal(extra: {'base_version': -3})),
      (
        'base_version mayor que 2147483647',
        withdrawal(extra: {'base_version': 2147483648}),
      ),
      ('base_version de texto', withdrawal(extra: {'base_version': '3'})),
      (
        'baja sin nombre de asociación',
        withdrawal()..remove('association_name'),
      ),
    ]) {
      test('fromStorage rechaza: $label', () {
        expect(AffiliationWriteDraft.fromStorage(value), isNull);
      });
    }

    test('fromStorage acepta motivos en los bordes (10 y 1000)', () {
      for (final reason in [_reasonOf(10), _reasonOf(1000)]) {
        expect(
          AffiliationWriteDraft.fromStorage(
            withdrawal(extra: {'reason': reason}),
          ),
          isA<WithdrawalDraft>(),
          reason: '${reason.length}',
        );
      }
    });
  });

  group('validateReason', () {
    test('vacío', () {
      expect(validateReason(''), 'Escribe el motivo de la baja.');
    });

    test('9 caracteres es muy corto', () {
      expect(
        validateReason(_reasonOf(9)),
        'El motivo debe tener al menos 10 caracteres.',
      );
    });

    test('10 y 1000 caracteres son válidos', () {
      expect(validateReason(_reasonOf(10)), isNull);
      expect(validateReason(_reasonOf(1000)), isNull);
    });

    test('1001 caracteres es muy largo', () {
      expect(
        validateReason(_reasonOf(1001)),
        'El motivo no puede pasar de 1000 caracteres.',
      );
    });

    test('cuenta caracteres Unicode, no unidades UTF-16', () {
      const sheep = '🐑';
      expect(sheep.length, 2);
      // 9 emojis son 18 unidades UTF-16, pero solo 9 caracteres.
      expect(validateReason(_reasonOf(9, unit: sheep)), isNotNull);
      expect(validateReason(_reasonOf(10, unit: sheep)), isNull);
      // 1000 emojis son 2000 unidades UTF-16, pero 1000 caracteres.
      expect(validateReason(_reasonOf(1000, unit: sheep)), isNull);
      expect(validateReason(_reasonOf(1001, unit: sheep)), isNotNull);
    });
  });

  group('normalizeTermsVersion', () {
    test('null, vacío y espacios no sirven', () {
      expect(normalizeTermsVersion(null), isNull);
      expect(normalizeTermsVersion(''), isNull);
      expect(normalizeTermsVersion('   '), isNull);
    });

    test('32 caracteres sirve; 33 no', () {
      expect(normalizeTermsVersion('v' * 32), 'v' * 32);
      expect(normalizeTermsVersion('v' * 33), isNull);
    });

    test('recorta los espacios de borde', () {
      expect(normalizeTermsVersion('  2026-11  '), '2026-11');
      // Los espacios de borde no cuentan para el límite.
      expect(normalizeTermsVersion('  ${'v' * 32}  '), 'v' * 32);
    });
  });

  group('formatAffiliationInstant', () {
    test('hora del centro de México (UTC−6)', () {
      expect(
        formatAffiliationInstant(DateTime.parse('2026-12-05T06:00:00Z')),
        '5 de diciembre de 2026, 00:00 h',
      );
    });

    test('un instante que cruza de día y de año', () {
      expect(
        formatAffiliationInstant(DateTime.parse('2026-01-01T03:30:00Z')),
        '31 de diciembre de 2025, 21:30 h',
      );
    });

    test('no depende de la zona del teléfono', () {
      final instant = DateTime.parse('2026-12-05T06:00:00Z');
      expect(
        formatAffiliationInstant(instant.toLocal()),
        formatAffiliationInstant(instant),
      );
    });
  });

  group('AffiliationField.fromWireName', () {
    test('campos conocidos', () {
      expect(AffiliationField.fromWireName('motivo'), AffiliationField.reason);
      expect(
        AffiliationField.fromWireName('terms_version'),
        AffiliationField.termsVersion,
      );
      expect(
        AffiliationField.fromWireName('association_id'),
        AffiliationField.association,
      );
    });

    test('una ruta dentro de una lista corresponde a su campo', () {
      expect(
        AffiliationField.fromWireName('shared_sections[1]'),
        AffiliationField.sections,
      );
    });

    test('desconocido y null dan null', () {
      expect(AffiliationField.fromWireName('campo_desconocido'), isNull);
      expect(AffiliationField.fromWireName('operation_id'), isNull);
      expect(AffiliationField.fromWireName(''), isNull);
      expect(AffiliationField.fromWireName(null), isNull);
    });
  });
}
