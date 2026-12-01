import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/ranches/ranch_models.dart';

const _operationId = '3f2b8c1e-4d5a-4b6c-8d7e-9f0a1b2c3d4e';

RanchDraft draft({
  String name = 'Rancho Ficticio',
  String country = 'MX',
  String state = 'Jalisco',
  String municipality = 'Municipio Ficticio',
  String locality = 'Localidad Ficticia',
  String locationDescription = 'A dos kilómetros del entronque ficticio',
  String timezone = 'America/Mexico_City',
  String? upp,
  String? address,
  String? latitude,
  String? longitude,
}) => RanchDraft(
  name: name,
  country: country,
  state: state,
  municipality: municipality,
  locality: locality,
  locationDescription: locationDescription,
  timezone: timezone,
  upp: upp,
  address: address,
  latitude: latitude,
  longitude: longitude,
);

Map<String, Object?> ranchJson({
  Map<String, Object?> extra = const {},
  List<String> without = const [],
}) {
  final json = <String, Object?>{
    'id': '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f',
    'version': 1,
    'created_at': '2026-11-20T18:00:00Z',
    'updated_at': '2026-11-20T18:00:00Z',
    'nombre': 'Rancho Ficticio',
    'pais': 'MX',
    'estado': 'Jalisco',
    'municipio': 'Municipio Ficticio',
    'localidad': 'Localidad Ficticia',
    'ubicacion_descriptiva': 'A dos kilómetros del entronque ficticio',
    'timezone': 'America/Mexico_City',
    'upp': null,
    'affiliation': null,
    ...extra,
  };
  for (final key in without) {
    json.remove(key);
  }
  return json;
}

void main() {
  group('RanchField', () {
    test('fromWireName reconoce los nombres del contrato', () {
      for (final field in RanchField.values) {
        expect(RanchField.fromWireName(field.wireName), field);
      }
      expect(RanchField.fromWireName('operation_id'), isNull);
      expect(RanchField.fromWireName(null), isNull);
      expect(RanchField.fromWireName('Nombre'), isNull);
    });
  });

  group('RanchDraft.validate', () {
    test('un borrador mínimo completo no tiene problemas', () {
      expect(draft().validate(), isEmpty);
    });

    test('nombre: 1 corto, 2 y 120 válidos, 121 largo, vacío obligatorio', () {
      expect(draft(name: 'A').validate(), {
        RanchField.name: RanchFieldProblem.tooShort,
      });
      expect(draft(name: 'AB').validate(), isEmpty);
      expect(draft(name: 'A' * 120).validate(), isEmpty);
      expect(draft(name: 'A' * 121).validate(), {
        RanchField.name: RanchFieldProblem.tooLong,
      });
      expect(draft(name: '   ').validate(), {
        RanchField.name: RanchFieldProblem.required,
      });
    });

    test('los límites se cuentan después de recortar espacios', () {
      expect(draft(name: '  AB  ').validate(), isEmpty);
      expect(draft(name: ' A ').validate(), {
        RanchField.name: RanchFieldProblem.tooShort,
      });
      expect(draft(name: '  ${'A' * 120}  ').validate(), isEmpty);
    });

    for (final (field, build) in <(RanchField, RanchDraft Function(String))>[
      (RanchField.state, (v) => draft(state: v)),
      (RanchField.municipality, (v) => draft(municipality: v)),
      (RanchField.locality, (v) => draft(locality: v)),
    ]) {
      test('${field.wireName}: 0 obligatorio, 1 y 120 válidos, 121 largo', () {
        expect(build('').validate(), {field: RanchFieldProblem.required});
        expect(build('A').validate(), isEmpty);
        expect(build('A' * 120).validate(), isEmpty);
        expect(build('A' * 121).validate(), {field: RanchFieldProblem.tooLong});
      });
    }

    test(
      'ubicacion_descriptiva: obligatoria, 1 y 1000 válidos, 1001 larga',
      () {
        expect(draft(locationDescription: ' ').validate(), {
          RanchField.locationDescription: RanchFieldProblem.required,
        });
        expect(draft(locationDescription: 'A').validate(), isEmpty);
        expect(draft(locationDescription: 'A' * 1000).validate(), isEmpty);
        expect(draft(locationDescription: 'A' * 1001).validate(), {
          RanchField.locationDescription: RanchFieldProblem.tooLong,
        });
      },
    );

    test('país: MX y mx válidos (se normaliza), MEX inválido, vacío', () {
      expect(draft(country: 'MX').validate(), isEmpty);
      final lower = draft(country: ' mx ');
      expect(lower.country, 'MX');
      expect(lower.validate(), isEmpty);
      expect(draft(country: 'MEX').validate(), {
        RanchField.country: RanchFieldProblem.invalidFormat,
      });
      expect(draft(country: 'M1').validate(), {
        RanchField.country: RanchFieldProblem.invalidFormat,
      });
      expect(draft(country: '').validate(), {
        RanchField.country: RanchFieldProblem.required,
      });
    });

    test('zona: IANA válida; CST, vacía y 65 caracteres inválidas', () {
      expect(draft(timezone: 'America/Mexico_City').validate(), isEmpty);
      expect(
        draft(timezone: 'America/Argentina/Buenos_Aires').validate(),
        isEmpty,
      );
      expect(draft(timezone: 'CST').validate(), {
        RanchField.timezone: RanchFieldProblem.invalidFormat,
      });
      expect(draft(timezone: '').validate(), {
        RanchField.timezone: RanchFieldProblem.required,
      });
      final sixtyFive = 'America/${'A' * 57}';
      expect(sixtyFive, hasLength(65));
      expect(draft(timezone: sixtyFive).validate(), {
        RanchField.timezone: RanchFieldProblem.tooLong,
      });
      final sixtyFour = 'America/${'A' * 56}';
      expect(draft(timezone: sixtyFour).validate(), isEmpty);
    });

    test('UPP: opcional, conserva ceros a la izquierda, 64 sí y 65 no', () {
      final withZeros = draft(upp: ' 0001234 ');
      expect(withZeros.upp, '0001234');
      expect(withZeros.validate(), isEmpty);
      expect(draft(upp: '0' * 64).validate(), isEmpty);
      expect(draft(upp: '0' * 65).validate(), {
        RanchField.upp: RanchFieldProblem.tooLong,
      });
      expect(draft(upp: '   ').upp, isNull);
    });

    test('dirección: opcional, 500 sí y 501 no', () {
      expect(draft(address: 'A' * 500).validate(), isEmpty);
      expect(draft(address: 'A' * 501).validate(), {
        RanchField.address: RanchFieldProblem.tooLong,
      });
      expect(draft(address: '').address, isNull);
    });

    group('coordenadas', () {
      test('par completo válido, incluidos 0 y -0.5', () {
        expect(
          draft(latitude: '20.676667', longitude: '-103.3475').validate(),
          isEmpty,
        );
        expect(draft(latitude: '0', longitude: '0').validate(), isEmpty);
        expect(draft(latitude: '-0.5', longitude: '-0.5').validate(), isEmpty);
        expect(draft(latitude: '90', longitude: '-180').validate(), isEmpty);
        expect(draft(latitude: '-90', longitude: '180').validate(), isEmpty);
      });

      test('par incompleto', () {
        expect(draft(latitude: '20.5').validate(), {
          RanchField.longitude: RanchFieldProblem.incompletePair,
        });
        expect(draft(longitude: '-103.5').validate(), {
          RanchField.latitude: RanchFieldProblem.incompletePair,
        });
        expect(draft(latitude: '20.5', longitude: '  ').validate(), {
          RanchField.longitude: RanchFieldProblem.incompletePair,
        });
      });

      test('fuera de rango', () {
        expect(draft(latitude: '90.000001', longitude: '0').validate(), {
          RanchField.latitude: RanchFieldProblem.outOfRange,
        });
        expect(draft(latitude: '0', longitude: '-180.5').validate(), {
          RanchField.longitude: RanchFieldProblem.outOfRange,
        });
      });

      test('más de 6 decimales o texto no numérico', () {
        expect(draft(latitude: '20.1234567', longitude: '0').validate(), {
          RanchField.latitude: RanchFieldProblem.invalidFormat,
        });
        expect(draft(latitude: '0', longitude: 'abc').validate(), {
          RanchField.longitude: RanchFieldProblem.invalidFormat,
        });
        for (final text in ['1e2', '20,5', '.5', '+20', 'NaN', '20.']) {
          expect(draft(latitude: text, longitude: '0').validate(), {
            RanchField.latitude: RanchFieldProblem.invalidFormat,
          }, reason: text);
        }
      });
    });

    test('zona UTC es válida; otras abreviaturas de un segmento no', () {
      expect(draft(timezone: 'UTC').validate(), isEmpty);
      expect(draft(timezone: 'Etc/UTC').validate(), isEmpty);
      for (final zone in ['utc', 'Utc', 'UTC+6', 'GMT-6', 'CST', 'Mexico']) {
        expect(draft(timezone: zone).validate(), {
          RanchField.timezone: RanchFieldProblem.invalidFormat,
        }, reason: zone);
      }
    });

    test('los límites se cuentan en caracteres Unicode, no en unidades '
        'UTF-16', () {
      // «𝔸» es un solo carácter Unicode que ocupa dos unidades UTF-16.
      const wide = '𝔸';
      expect(wide.length, 2);
      expect(wide.runes.length, 1);

      expect(draft(name: wide * 120).validate(), isEmpty);
      expect(draft(name: wide * 121).validate(), {
        RanchField.name: RanchFieldProblem.tooLong,
      });
      expect(draft(name: wide).validate(), {
        RanchField.name: RanchFieldProblem.tooShort,
      });
      expect(draft(state: wide * 120).validate(), isEmpty);
      expect(draft(locationDescription: wide * 1000).validate(), isEmpty);
      expect(draft(locationDescription: wide * 1001).validate(), {
        RanchField.locationDescription: RanchFieldProblem.tooLong,
      });
      expect(draft(upp: wide * 64).validate(), isEmpty);
      expect(draft(upp: wide * 65).validate(), {
        RanchField.upp: RanchFieldProblem.tooLong,
      });
      expect(draft(address: wide * 500).validate(), isEmpty);
      expect(draft(address: wide * 501).validate(), {
        RanchField.address: RanchFieldProblem.tooLong,
      });
      expect(draft(timezone: 'America/${'𝔸' * 56}').validate(), {
        RanchField.timezone: RanchFieldProblem.invalidFormat,
      });
      expect(draft(timezone: 'America/${'𝔸' * 57}').validate(), {
        RanchField.timezone: RanchFieldProblem.tooLong,
      });
    });

    test('varios problemas se informan juntos', () {
      expect(draft(name: '', country: 'MEX', timezone: 'CST').validate(), {
        RanchField.name: RanchFieldProblem.required,
        RanchField.country: RanchFieldProblem.invalidFormat,
        RanchField.timezone: RanchFieldProblem.invalidFormat,
      });
    });
  });

  group('RanchDraft.toJson', () {
    test('mínimos recortados y sin opcionales vacíos', () {
      final json = draft(
        name: '  Rancho Ficticio  ',
        upp: '  ',
        address: '',
      ).toJson(operationId: _operationId);
      expect(json, {
        'operation_id': _operationId,
        'nombre': 'Rancho Ficticio',
        'pais': 'MX',
        'estado': 'Jalisco',
        'municipio': 'Municipio Ficticio',
        'localidad': 'Localidad Ficticia',
        'ubicacion_descriptiva': 'A dos kilómetros del entronque ficticio',
        'timezone': 'America/Mexico_City',
      });
    });

    test('opcionales presentes; coordenadas como números en par', () {
      final json = draft(
        upp: '000123',
        address: 'Camino ficticio s/n',
        latitude: '20.676667',
        longitude: '-103.3475',
      ).toJson(operationId: _operationId);
      expect(json['upp'], '000123');
      expect(json['direccion'], 'Camino ficticio s/n');
      expect(json['latitude'], isA<double>());
      expect(json['latitude'], 20.676667);
      expect(json['longitude'], -103.3475);
    });

    test('coordenada sin pareja no viaja', () {
      final json = draft(latitude: '20.5').toJson(operationId: _operationId);
      expect(json.containsKey('latitude'), isFalse);
      expect(json.containsKey('longitude'), isFalse);
    });
  });

  group('RanchDraft.sameContentAs', () {
    test('igual tras recortar y normalizar el país', () {
      expect(
        draft(name: ' Rancho Ficticio ', country: 'mx').sameContentAs(draft()),
        isTrue,
      );
    });

    test('distinto si cambia cualquier campo', () {
      final base = draft(upp: '1', address: 'D', latitude: '1', longitude: '2');
      final variants = [
        draft(
          name: 'Otro',
          upp: '1',
          address: 'D',
          latitude: '1',
          longitude: '2',
        ),
        draft(
          country: 'US',
          upp: '1',
          address: 'D',
          latitude: '1',
          longitude: '2',
        ),
        draft(
          state: 'Otro',
          upp: '1',
          address: 'D',
          latitude: '1',
          longitude: '2',
        ),
        draft(
          municipality: 'O',
          upp: '1',
          address: 'D',
          latitude: '1',
          longitude: '2',
        ),
        draft(
          locality: 'O',
          upp: '1',
          address: 'D',
          latitude: '1',
          longitude: '2',
        ),
        draft(
          locationDescription: 'O',
          upp: '1',
          address: 'D',
          latitude: '1',
          longitude: '2',
        ),
        draft(
          timezone: 'America/Tijuana',
          upp: '1',
          address: 'D',
          latitude: '1',
          longitude: '2',
        ),
        draft(upp: '01', address: 'D', latitude: '1', longitude: '2'),
        draft(upp: '1', latitude: '1', longitude: '2'),
        draft(upp: '1', address: 'D', latitude: '1.0', longitude: '2'),
        draft(upp: '1', address: 'D', latitude: '1'),
      ];
      expect(base.sameContentAs(base), isTrue);
      for (final (i, variant) in variants.indexed) {
        expect(base.sameContentAs(variant), isFalse, reason: 'variante $i');
      }
    });
  });

  group('RanchDraft.toStorage y fromStorage', () {
    RanchDraft full() => RanchDraft(
      name: 'Rancho Ficticio',
      country: 'MX',
      state: 'Jalisco',
      municipality: 'Municipio Ficticio',
      locality: 'Localidad Ficticia',
      locationDescription: 'A dos kilómetros del entronque ficticio',
      timezone: 'America/Mexico_City',
      upp: '000123',
      address: 'Camino ficticio s/n',
      latitude: '20.60',
      longitude: '-103.3475',
    );

    test('reconstruye exactamente el mismo contenido y el mismo cuerpo', () {
      final original = full();
      final restored = RanchDraft.fromStorage(
        jsonDecode(jsonEncode(original.toStorage())),
      )!;
      expect(restored.sameContentAs(original), isTrue);
      // La coordenada conserva el texto capturado, no su valor numérico.
      expect(restored.latitude, '20.60');
      const id = '3f2b8c1e-4d5a-4b6c-8d7e-9f0a1b2c3d4e';
      expect(
        jsonEncode(restored.toJson(operationId: id)),
        jsonEncode(original.toJson(operationId: id)),
      );
    });

    test('los opcionales vacíos no se guardan', () {
      final stored = RanchDraft(
        name: 'Rancho Ficticio',
        country: 'MX',
        state: 'Jalisco',
        municipality: 'Municipio Ficticio',
        locality: 'Localidad Ficticia',
        locationDescription: 'Camino ficticio',
        timezone: 'America/Mexico_City',
      ).toStorage();
      expect(stored.keys, isNot(contains('upp')));
      expect(stored.keys, isNot(contains('latitude')));
      expect(RanchDraft.fromStorage(stored), isNotNull);
    });

    test('rechaza lo que no es un borrador válido', () {
      final stored = full().toStorage();
      expect(RanchDraft.fromStorage(null), isNull);
      expect(RanchDraft.fromStorage('texto'), isNull);
      expect(RanchDraft.fromStorage({...stored}..remove('nombre')), isNull);
      expect(RanchDraft.fromStorage({...stored, 'upp': 7}), isNull);
      expect(RanchDraft.fromStorage({...stored, 'pais': 'México'}), isNull);
      expect(RanchDraft.fromStorage({...stored}..remove('longitude')), isNull);
    });
  });

  group('RanchRecord.confirmedByReceipt', () {
    test('toma el identificador y la versión del acuse y lo demás del '
        'contenido congelado', () {
      final draft = RanchDraft(
        name: 'Rancho Ficticio',
        country: 'MX',
        state: 'Jalisco',
        municipality: 'Municipio Ficticio',
        locality: 'Localidad Ficticia',
        locationDescription: 'Camino ficticio',
        timezone: 'America/Mexico_City',
        upp: '000123',
      );
      final record = RanchRecord.confirmedByReceipt(
        id: '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f',
        version: 3,
        draft: draft,
      );
      expect(record.id, '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f');
      expect(record.version, 3);
      expect(record.name, 'Rancho Ficticio');
      expect(record.upp, '000123');
      expect(record.affiliation, isNull);
      expect(
        RanchRecord.confirmedByReceipt(
          id: record.id,
          version: null,
          draft: draft,
        ).version,
        1,
      );
    });
  });

  group('RanchRecord.tryParse', () {
    test('lee un Rancho válido independiente', () {
      final ranch = RanchRecord.tryParse(ranchJson())!;
      expect(ranch.id, '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f');
      expect(ranch.version, 1);
      expect(ranch.name, 'Rancho Ficticio');
      expect(ranch.country, 'MX');
      expect(ranch.state, 'Jalisco');
      expect(ranch.municipality, 'Municipio Ficticio');
      expect(ranch.locality, 'Localidad Ficticia');
      expect(
        ranch.locationDescription,
        'A dos kilómetros del entronque ficticio',
      );
      expect(ranch.timezone, 'America/Mexico_City');
      expect(ranch.upp, isNull);
      expect(ranch.affiliation, isNull);
      final session = ranch.toSessionRanch();
      expect(session.id, ranch.id);
      expect(session.name, ranch.name);
    });

    test('sin claves upp ni affiliation también es válido', () {
      final ranch = RanchRecord.tryParse(
        ranchJson(without: ['upp', 'affiliation']),
      );
      expect(ranch, isNotNull);
      expect(ranch!.upp, isNull);
      expect(ranch.affiliation, isNull);
    });

    test('con upp (ceros conservados) y affiliation', () {
      final ranch = RanchRecord.tryParse(
        ranchJson(
          extra: {
            'upp': '000123',
            'affiliation': {
              'id': 'afiliacion-ficticia',
              'association_id': 'asociacion-ficticia',
              'status': 'ACTIVE',
            },
          },
        ),
      )!;
      expect(ranch.upp, '000123');
      expect(ranch.affiliation!.id, 'afiliacion-ficticia');
      expect(ranch.affiliation!.associationId, 'asociacion-ficticia');
      expect(ranch.affiliation!.status, 'ACTIVE');
    });

    test('tolera campos extra', () {
      expect(
        RanchRecord.tryParse(
          ranchJson(
            extra: {
              'campo_futuro': {'a': 1},
              'direccion': 'Privada ficticia',
              'latitude': 20.5,
              'longitude': -103.5,
            },
          ),
        ),
        isNotNull,
      );
    });

    test('no es objeto', () {
      expect(RanchRecord.tryParse(null), isNull);
      expect(RanchRecord.tryParse([ranchJson()]), isNull);
      expect(RanchRecord.tryParse('rancho'), isNull);
    });

    for (final key in [
      'id',
      'version',
      'created_at',
      'updated_at',
      'nombre',
      'pais',
      'estado',
      'municipio',
      'localidad',
      'ubicacion_descriptiva',
      'timezone',
    ]) {
      test('falta $key → null', () {
        expect(RanchRecord.tryParse(ranchJson(without: [key])), isNull);
      });
    }

    test('tipos incorrectos → null', () {
      final wrong = <String, Object?>{
        'id': 1,
        'version': '1',
        'nombre': 5,
        'pais': null,
        'estado': '',
        'municipio': ['x'],
        'localidad': true,
        'ubicacion_descriptiva': {'a': 1},
        'timezone': 3.5,
        'upp': 123,
        'affiliation': 'ACTIVE',
      };
      for (final MapEntry(:key, :value) in wrong.entries) {
        expect(
          RanchRecord.tryParse(ranchJson(extra: {key: value})),
          isNull,
          reason: key,
        );
      }
      expect(RanchRecord.tryParse(ranchJson(extra: {'version': 1.5})), isNull);
      expect(RanchRecord.tryParse(ranchJson(extra: {'id': ''})), isNull);
    });

    test('id sin forma de UUID → null', () {
      for (final id in [
        'rancho-1',
        '8a1f0c2e1b2c4d3e8f405a6b7c8d9e0f',
        '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0',
        '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0g',
        ' 8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f',
      ]) {
        expect(
          RanchRecord.tryParse(ranchJson(extra: {'id': id})),
          isNull,
          reason: id,
        );
      }
      expect(
        RanchRecord.tryParse(
          ranchJson(extra: {'id': '8A1F0C2E-1B2C-4D3E-8F40-5A6B7C8D9E0F'}),
        ),
        isNotNull,
      );
    });

    test('version: de 1 a 2147483647', () {
      for (final version in [0, -1, 2147483648]) {
        expect(
          RanchRecord.tryParse(ranchJson(extra: {'version': version})),
          isNull,
          reason: '$version',
        );
      }
      expect(
        RanchRecord.tryParse(ranchJson(extra: {'version': 2147483647})),
        isNotNull,
      );
    });

    test('created_at y updated_at: instante RFC 3339 con zona', () {
      for (final key in ['created_at', 'updated_at']) {
        for (final value in <Object?>[
          null,
          '',
          '2026-11-20',
          '2026-11-20T18:00:00',
          '2026-11-20 18:00:00Z',
          '2026-13-20T18:00:00Z',
          '2026-11-20T24:00:00Z',
          '2026-11-20T18:00:00+0600',
          'ayer',
          1763661600,
        ]) {
          expect(
            RanchRecord.tryParse(ranchJson(extra: {key: value})),
            isNull,
            reason: '$key = $value',
          );
        }
        for (final value in [
          '2026-11-20T18:00:00Z',
          '2026-11-20T12:00:00-06:00',
          '2026-11-20T18:00:00.123456Z',
        ]) {
          expect(
            RanchRecord.tryParse(ranchJson(extra: {key: value})),
            isNotNull,
            reason: '$key = $value',
          );
        }
      }
    });

    test('pais: exactamente dos letras mayúsculas', () {
      for (final country in ['MEX', 'M', 'mx', 'M1', '12']) {
        expect(
          RanchRecord.tryParse(ranchJson(extra: {'pais': country})),
          isNull,
          reason: country,
        );
      }
    });

    test('upp presente no puede estar vacía', () {
      expect(RanchRecord.tryParse(ranchJson(extra: {'upp': ''})), isNull);
    });

    test('affiliation incompleta o con tipos incorrectos → null', () {
      for (final affiliation in [
        {'id': 'a', 'association_id': 's'},
        {'id': 'a', 'association_id': 2, 'status': 'ACTIVE'},
        {'id': null, 'association_id': 's', 'status': 'ACTIVE'},
      ]) {
        expect(
          RanchRecord.tryParse(ranchJson(extra: {'affiliation': affiliation})),
          isNull,
          reason: '$affiliation',
        );
      }
    });
  });
}
