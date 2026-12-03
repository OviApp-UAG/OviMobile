// Lectura estricta del tipo Animal, Faltante, Progenitor y catálogos
// (CONTRATOS_API 1.6.2.D, 1.6.2.F y 1.6.2.G).

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/animals/animal_catalogs.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/animals/animal_models.dart';

import '../../support/animal_fakes.dart';

Map<String, Object?> without(Map<String, Object?> json, String key) =>
    Map.of(json)..remove(key);

void main() {
  group('AnimalRecord.tryParse acepta', () {
    test('faltante detectado por la API sin declaración registrada', () {
      final result = AnimalRecord.tryParse(
        animalJson(
          missing: const [
            {
              'field': 'evidence_ids',
              'faltante_id': null,
              'motivo': null,
              'responsable_id': null,
              'status': 'PENDING',
              'recorded_at': null,
              'resolved_at': null,
              'resolution_reason': null,
            },
          ],
        ),
      )!;
      expect(result.missing.single.field, 'evidence_ids');
      expect(result.missing.single.reason, isNull);
      expect(result.missing.single.recordedAt, isNull);
    });

    test('una ficha completa con nacimiento exacto', () {
      final animal = AnimalRecord.tryParse(animalJson())!;
      expect(animal.id, animalIdOne);
      expect(animal.folio, 'OV-001');
      expect(animal.sex, AnimalSex.female);
      expect(animal.birthDate.toString(), '2024-02-10');
      expect(animal.estimatedAge, isNull);
      expect(animal.quality, RecordQuality.complete);
      expect(animal.includesMother, isFalse);
    });

    test('una edad estimada sin fecha de nacimiento', () {
      final animal = AnimalRecord.tryParse(
        animalJson(
          estimate: {
            'edad_anios': 2,
            'edad_meses': 3,
            'fecha_estimacion': '2026-11-01',
          },
        ),
      )!;
      expect(animal.birthDate, isNull);
      expect(animal.estimatedAge!.years, 2);
      expect(animal.estimatedAge!.months, 3);
    });

    test('folio con ceros iniciales tal cual', () {
      expect(AnimalRecord.tryParse(animalJson(folio: '0007'))!.folio, '0007');
    });

    test('faltantes, padres desconocidos y evidencia pendiente', () {
      final animal = AnimalRecord.tryParse(
        animalJson(
          quality: 'EVIDENCE_PENDING',
          evidence: const [],
          missing: [missingJson('peso_actual_kg')],
          extra: {
            'madre': {
              'tipo': 'UNKNOWN',
              'certeza': 'DECLARED',
              'motivo': 'Comprada sin registro de la madre',
            },
            'padre': null,
          },
        ),
      )!;
      expect(animal.evidencePending, isTrue);
      expect(animal.pendingMissing.single.field, 'peso_actual_kg');
      expect(animal.mother!.type, ParentType.unknown);
      expect(animal.includesFather, isTrue);
      expect(animal.father, isNull);
    });

    test('códigos de estado no reconocidos como código, sin volverlos '
        'un estado conocido', () {
      final animal = AnimalRecord.tryParse(
        animalJson(
          quality: 'NUEVA_CALIDAD',
          stage: null,
          extra: {'estado_inventario': 'NUEVO_ESTADO'},
        ),
      )!;
      expect(animal.quality, isNull);
      expect(animal.qualityCode, 'NUEVA_CALIDAD');
      expect(animal.inventory, isNull);
      expect(animal.stageCode, isNull);
    });

    test('campos nuevos', () {
      expect(
        AnimalRecord.tryParse(animalJson(extra: {'campo_nuevo': 1})),
        isNotNull,
      );
    });

    test('campos omitidos por permiso: etapa, nacimiento, estimación y '
        'corral; ausente no es null', () {
      var json = animalJson();
      for (final key in [
        'etapa',
        'fecha_nacimiento',
        'edad_estimada',
        'corral_id',
      ]) {
        json = without(json, key);
      }
      final animal = AnimalRecord.tryParse(json)!;
      expect(animal.includesStage, isFalse);
      expect(animal.includesBirthDate, isFalse);
      expect(animal.includesEstimatedAge, isFalse);
      expect(animal.includesCorral, isFalse);
      expect(animal.birthInfoWithheld, isTrue);
      expect(animal.stageCode, isNull);
      expect(animal.birthDate, isNull);
      expect(animal.corralId, isNull);

      final present = AnimalRecord.tryParse(
        animalJson(birthDate: null, stage: null),
      )!;
      expect(present.includesStage, isTrue);
      expect(present.includesBirthDate, isTrue);
      expect(present.includesEstimatedAge, isTrue);
      expect(present.includesCorral, isTrue);
      expect(present.birthInfoWithheld, isFalse);
    });

    test(
      'una página con un animal sin corral ni nacimiento no se invalida',
      () {
        final animal = AnimalRecord.tryParse(
          without(
            without(without(animalJson(), 'corral_id'), 'fecha_nacimiento'),
            'edad_estimada',
          ),
        );
        expect(animal, isNotNull);
      },
    );
  });

  group('Evidencia pendiente (A-12), mismo criterio en ficha y lista', () {
    test('estado EVIDENCE_PENDING', () {
      expect(animalRecord(quality: 'EVIDENCE_PENDING').evidencePending, isTrue);
    });
    test('PROVISIONAL sin fotografías', () {
      expect(
        animalRecord(
          quality: 'PROVISIONAL',
          evidence: const [],
        ).evidencePending,
        isTrue,
      );
    });
    test('faltante pendiente de evidence_ids', () {
      expect(
        animalRecord(
          quality: 'PROVISIONAL',
          missing: [missingJson('evidence_ids')],
        ).evidencePending,
        isTrue,
      );
    });
    test('completo con fotografía: sin alerta', () {
      expect(animalRecord().evidencePending, isFalse);
    });
  });

  group('AnimalRecord.tryParse rechaza', () {
    final cases = <String, Map<String, Object?>>{
      'id que no es UUID v4': animalJson(id: 'animal-ejemplo-1'),
      'id UUID de otra versión': animalJson(
        id: '1a2b3c4d-0001-1a1b-8c2d-000000000001',
      ),
      'versión cero': animalJson(extra: {'version': 0}),
      'versión como texto': animalJson(extra: {'version': '1'}),
      'created_at sin zona': animalJson(
        extra: {'created_at': '2026-11-20T18:00:00'},
      ),
      'folio de 21 caracteres': animalJson(folio: 'A' * 21),
      'folio con espacio': animalJson(folio: 'OV 1'),
      'sexo desconocido': animalJson(sex: 'OTHER'),
      'raza en minúsculas': animalJson(extra: {'raza_codigo': 'pelibuey'}),
      'fecha de ingreso inexistente': animalJson(
        extra: {'fecha_ingreso': '2026-02-30'},
      ),
      'nacimiento y estimación a la vez': {
        ...animalJson(),
        'edad_estimada': {
          'edad_anios': 1,
          'edad_meses': 0,
          'fecha_estimacion': '2026-11-01',
        },
      },
      'sin id': without(animalJson(), 'id'),
      'sin folio': without(animalJson(), 'folio'),
      'sin sexo': without(animalJson(), 'sexo'),
      'sin raza_codigo': without(animalJson(), 'raza_codigo'),
      'sin color_codigo': without(animalJson(), 'color_codigo'),
      'sin fecha_ingreso': without(animalJson(), 'fecha_ingreso'),
      'sin estado_inventario': without(animalJson(), 'estado_inventario'),
      'sin estado_registro': without(animalJson(), 'estado_registro'),
      'sin faltantes': without(animalJson(), 'faltantes'),
      'sin evidence_ids': without(animalJson(), 'evidence_ids'),
      'meses estimados fuera de rango': animalJson(
        estimate: {
          'edad_anios': 1,
          'edad_meses': 12,
          'fecha_estimacion': '2026-11-01',
        },
      ),
      'evidencia repetida': animalJson(
        evidence: const [evidenceIdFixture, evidenceIdFixture],
      ),
      'corral que no es UUID': animalJson(extra: {'corral_id': 'corral-1'}),
      'faltante sin responsable': animalJson(
        missing: [
          {...missingJson('sexo'), 'responsable_id': null},
        ],
      ),
      'faltante con estado desconocido': animalJson(
        missing: [
          {...missingJson('sexo'), 'status': 'OPEN'},
        ],
      ),
      'progenitor desconocido con animal_id': animalJson(
        extra: {
          'madre': {
            'tipo': 'UNKNOWN',
            'certeza': 'DECLARED',
            'motivo': 'Motivo ficticio de prueba',
            'animal_id': animalIdTwo,
          },
        },
      ),
      'progenitor desconocido sin motivo': animalJson(
        extra: {
          'padre': {'tipo': 'UNKNOWN', 'certeza': 'DECLARED'},
        },
      ),
      'progenitor desconocido con certeza genética': animalJson(
        extra: {
          'padre': {
            'tipo': 'UNKNOWN',
            'certeza': 'GENETICALLY_VERIFIED',
            'motivo': 'Motivo ficticio de prueba',
          },
        },
      ),
      'progenitor interno sin animal_id': animalJson(
        extra: {
          'madre': {'tipo': 'INTERNAL', 'certeza': 'DECLARED'},
        },
      ),
      'progenitor externo con animal_id': animalJson(
        extra: {
          'madre': {
            'tipo': 'EXTERNAL',
            'certeza': 'DOCUMENTED',
            'animal_id': animalIdTwo,
          },
        },
      ),
    };
    for (final MapEntry(:key, :value) in cases.entries) {
      test(key, () => expect(AnimalRecord.tryParse(value), isNull));
    }

    test('lo que no es un objeto', () {
      expect(AnimalRecord.tryParse(null), isNull);
      expect(AnimalRecord.tryParse(const ['OV-001']), isNull);
    });
  });

  group('Catálogo', () {
    Map<String, Object?> entry(
      String code, {
      String version = 'v1',
      bool active = true,
    }) => {
      'codigo': code,
      'nombre': 'Etiqueta $code',
      'version': version,
      'activo': active,
      'valid_from': '2026-01-01',
      'valid_until': null,
    };

    test('ofrece solo los activos y conserva los históricos para mostrar', () {
      final catalog = AnimalCatalog.tryParse([
        entry('PRUEBA_A'),
        entry('PRUEBA_B', active: false),
      ], CatalogKind.breed)!;
      expect(catalog.toOptionMap(), {'PRUEBA_A': 'Etiqueta PRUEBA_A'});
      expect(catalog.labelFor('PRUEBA_B'), 'Etiqueta PRUEBA_B');
      expect(
        describeCatalogCode(catalog, 'PRUEBA_X'),
        'Código no reconocido: PRUEBA_X',
      );
      expect(
        describeCatalogCode(null, 'PRUEBA_A'),
        'Código PRUEBA_A (catálogo no disponible)',
      );
    });

    test('para capturas nuevas solo ofrece entradas activas y vigentes hoy; '
        'las demás siguen sirviendo para etiquetar', () {
      const today = CalendarDate(2026, 11, 23);
      final catalog = AnimalCatalog.tryParse([
        entry('PRUEBA_VIGENTE'),
        {...entry('PRUEBA_FUTURA'), 'valid_from': '2026-11-24'},
        {...entry('PRUEBA_VENCIDA'), 'valid_until': '2026-11-22'},
        {...entry('PRUEBA_ULTIMO_DIA'), 'valid_until': '2026-11-23'},
        {...entry('PRUEBA_DESDE_HOY'), 'valid_from': '2026-11-23'},
        {
          ...entry('PRUEBA_INSTANTE_FUTURO'),
          'valid_from': '2027-01-01T12:00:00Z',
        },
        entry('PRUEBA_INACTIVA', active: false),
      ], CatalogKind.breed)!;
      expect(catalog.entriesForCapture(today).map((entry) => entry.code), [
        'PRUEBA_VIGENTE',
        'PRUEBA_ULTIMO_DIA',
        'PRUEBA_DESDE_HOY',
      ]);
      expect(catalog.toOptionMap(today: today).keys, [
        'PRUEBA_VIGENTE',
        'PRUEBA_ULTIMO_DIA',
        'PRUEBA_DESDE_HOY',
      ]);
      expect(catalog.labelFor('PRUEBA_FUTURA'), 'Etiqueta PRUEBA_FUTURA');
      expect(catalog.labelFor('PRUEBA_VENCIDA'), 'Etiqueta PRUEBA_VENCIDA');
    });

    test('acepta vigencia como instante', () {
      expect(
        AnimalCatalog.tryParse([
          {...entry('PRUEBA_A'), 'valid_from': '2026-01-01T00:00:00Z'},
        ], CatalogKind.color),
        isNotNull,
      );
    });

    test('rechaza elementos fuera de contrato', () {
      for (final bad in [
        {...entry('PRUEBA_A'), 'activo': 'true'},
        {...entry('PRUEBA_A'), 'codigo': 'prueba'},
        {...entry('PRUEBA_A'), 'version': ''},
        {...entry('PRUEBA_A'), 'version': 'x' * 33},
        {...entry('PRUEBA_A'), 'nombre': ''},
        {...entry('PRUEBA_A'), 'valid_from': 'ayer'},
        without(entry('PRUEBA_A'), 'valid_until'),
        {...entry('PRUEBA_A'), 'kind': 'COLOR'},
      ]) {
        expect(
          AnimalCatalog.tryParse([bad], CatalogKind.breed),
          isNull,
          reason: '$bad',
        );
      }
      expect(AnimalCatalog.tryParse({'data': []}, CatalogKind.breed), isNull);
    });

    test('rechaza códigos activos repetidos', () {
      expect(
        AnimalCatalog.tryParse([
          entry('PRUEBA_A'),
          entry('PRUEBA_A', version: 'v2'),
        ], CatalogKind.breed),
        isNull,
      );
      expect(
        AnimalCatalog.tryParse([
          entry('PRUEBA_A', active: false),
          entry('PRUEBA_A', version: 'v2'),
        ], CatalogKind.breed),
        isNotNull,
      );
    });
  });
}
