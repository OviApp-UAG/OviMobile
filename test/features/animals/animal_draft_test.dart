// Borrador del alta: obligatorios, faltantes declarados y JSON exacto de
// POST R/animals/ (CONTRATOS_API 1.6.2 «AnimalCompra», 1.6.5; REGLAS 5.1).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/animals/animal_draft.dart';
import 'package:ovimobile/features/animals/animal_models.dart';

import '../../support/animal_fakes.dart';

const _operationId = '5e6f7081-0001-4e5f-8a61-000000000040';
const _responsible = responsibleIdFixture;
const _missingPhoto = {
  'field': 'evidence_ids',
  'motivo': 'El formulario de alta no permite adjuntar la fotografía.',
  'responsable_id': _responsible,
};

AnimalRegistrationDraft copy(
  AnimalRegistrationDraft d, {
  String? folio,
  AnimalSex? sex,
  String? sexReason,
  String? breedCode,
  String? breedReason,
  String? colorCode,
  String? colorReason,
  BirthInfoKind? birthKind,
  String? birthDate,
  String? ageYears,
  String? ageMonths,
  String? estimationDate,
  String? birthReason,
  WeightInfoKind? weightKind,
  String? weight,
  String? weightDate,
  String? weightReason,
  ParentInput? mother,
  ParentInput? father,
  String? entryDate,
  bool clearOwner = false,
}) => AnimalRegistrationDraft(
  folio: folio ?? d.folio,
  sex: sex ?? d.sex,
  sexReason: sexReason ?? d.sexReason,
  breedCode: breedCode ?? d.breedCode,
  breedReason: breedReason ?? d.breedReason,
  colorCode: colorCode ?? d.colorCode,
  colorReason: colorReason ?? d.colorReason,
  entryReason: d.entryReason,
  entryDate: entryDate ?? d.entryDate,
  birthKind: birthKind ?? d.birthKind,
  birthDate: birthDate ?? d.birthDate,
  ageYears: ageYears ?? d.ageYears,
  ageMonths: ageMonths ?? d.ageMonths,
  estimationDate: estimationDate ?? d.estimationDate,
  birthReason: birthReason ?? d.birthReason,
  weightKind: weightKind ?? d.weightKind,
  weight: weight ?? d.weight,
  weightDate: weightDate ?? d.weightDate,
  weightReason: weightReason ?? d.weightReason,
  mother: mother ?? d.mother,
  father: father ?? d.father,
  ownerId: clearOwner ? null : d.ownerId,
);

Map<String, Object?> body(AnimalRegistrationDraft draft) => jsonDecode(
  jsonEncode(
    draft.toJson(operationId: _operationId, responsibleId: _responsible),
  ),
) as Map<String, Object?>;

void main() {
  group('Validación', () {
    test(
      'un borrador vacío pide todos los mínimos y no preselecciona nada',
      () {
        final errors = const AnimalRegistrationDraft().validate(testToday);
        expect(
          errors.keys,
          containsAll([
            AnimalFormField.folio,
            AnimalFormField.sex,
            AnimalFormField.breed,
            AnimalFormField.color,
            AnimalFormField.entryReason,
            AnimalFormField.entryDate,
            AnimalFormField.birthKind,
            AnimalFormField.weightKind,
            AnimalFormField.motherKind,
            AnimalFormField.fatherKind,
            AnimalFormField.ownerConfirmed,
          ]),
        );
      },
    );

    test('una compra con todos los datos es válida', () {
      expect(completeDraft().validate(testToday), isEmpty);
    });

    test('sin confirmar el propietario no se envía', () {
      expect(copy(completeDraft(), clearOwner: true).validate(testToday).keys, [
        AnimalFormField.ownerConfirmed,
      ]);
    });

    test('folio de 21 caracteres o con caracteres no permitidos', () {
      expect(
        copy(
          completeDraft(),
          folio: 'A' * 21,
        ).validate(testToday)[AnimalFormField.folio],
        'Folio: usa de 1 a 20 letras, dígitos, guiones o guiones bajos.',
      );
      expect(
        copy(completeDraft(), folio: 'OV 1').validate(testToday),
        contains(AnimalFormField.folio),
      );
      expect(
        copy(completeDraft(), folio: ' ${'A' * 20} ').validate(testToday),
        isEmpty,
      );
    });

    test('sexo no determinado exige motivo', () {
      final draft = copy(completeDraft(), sex: AnimalSex.undetermined);
      expect(draft.validate(testToday), contains(AnimalFormField.sexReason));
      expect(
        copy(
          draft,
          sexReason: 'No se pudo revisar al recibirlo',
        ).validate(testToday),
        isEmpty,
      );
    });

    test('fechas futuras y nacimiento posterior al ingreso', () {
      expect(
        copy(completeDraft(), entryDate: '2026-11-24').validate(testToday),
        contains(AnimalFormField.entryDate),
      );
      expect(
        copy(
          completeDraft(),
          birthDate: '2026-11-02',
        ).validate(testToday)[AnimalFormField.birthDate],
        'El nacimiento no puede ser posterior a la fecha de ingreso.',
      );
      expect(
        copy(completeDraft(), weightDate: '2024-01-01').validate(testToday),
        contains(AnimalFormField.weightDate),
      );
    });

    test('edad aproximada: años, meses 0–11 y fecha de estimación', () {
      final draft = copy(
        completeDraft(),
        birthKind: BirthInfoKind.approximate,
        ageYears: '',
        ageMonths: '12',
        estimationDate: '2026-12-01',
      );
      expect(
        draft.validate(testToday).keys,
        containsAll([
          AnimalFormField.ageYears,
          AnimalFormField.ageMonths,
          AnimalFormField.estimationDate,
        ]),
      );
      expect(
        copy(
          draft,
          ageYears: '0',
          ageMonths: '11',
          estimationDate: '2026-11-01',
        ).validate(testToday),
        isEmpty,
      );
    });

    test('peso inválido o sin pesar sin motivo', () {
      expect(
        copy(completeDraft(), weight: '45.555').validate(testToday),
        contains(AnimalFormField.weight),
      );
      expect(
        copy(
          completeDraft(),
          weightKind: WeightInfoKind.notWeighed,
        ).validate(testToday),
        contains(AnimalFormField.weightReason),
      );
    });

    test('progenitor del rancho: búsqueda vigente, sexo compatible y '
        'certeza', () {
      const male = ParentMatch(
        animalId: animalIdTwo,
        folio: 'OV-002',
        sex: AnimalSex.male,
      );
      final wrongSex = copy(
        completeDraft(),
        mother: const ParentInput(
          choice: ParentChoice.internal,
          folio: 'ov-002',
          match: male,
          certainty: ParentCertainty.declared,
        ),
      );
      expect(
        wrongSex.validate(testToday)[AnimalFormField.motherFolio],
        'Ese animal está registrado como macho; no puede ser la madre.',
      );
      final changedFolio = copy(
        completeDraft(),
        father: const ParentInput(
          choice: ParentChoice.internal,
          folio: 'OV-003',
          match: male,
        ),
      );
      expect(
        changedFolio.validate(testToday).keys,
        containsAll([
          AnimalFormField.fatherFolio,
          AnimalFormField.fatherCertainty,
        ]),
      );
      final ok = copy(
        completeDraft(),
        father: const ParentInput(
          choice: ParentChoice.internal,
          folio: ' ov-002 ',
          match: male,
          certainty: ParentCertainty.documented,
        ),
      );
      expect(ok.validate(testToday), isEmpty);
    });
  });

  group('JSON de POST R/animals/', () {
    test('compra con todos los datos: cuerpo exacto, sin evidencia', () {
      expect(body(completeDraft()), {
        'operation_id': _operationId,
        'folio': 'OV-010',
        'sexo': 'FEMALE',
        'raza_codigo': 'PRUEBA_PELIBUEY',
        'color_codigo': 'PRUEBA_BLANCO',
        'fecha_ingreso': '2026-11-01',
        'propietario_id': responsibleIdFixture,
        'motivo_ingreso': 'PURCHASE',
        'fecha_nacimiento': '2024-02-10',
        'peso_actual_kg': 45.5,
        'fecha_peso': '2026-11-01',
        'madre': {
          'tipo': 'UNKNOWN',
          'certeza': 'DECLARED',
          'motivo': 'Comprada sin registro de la madre',
        },
        'padre': {
          'tipo': 'UNKNOWN',
          'certeza': 'DECLARED',
          'motivo': 'Comprada sin registro del padre',
        },
        'faltantes': [_missingPhoto],
      });
    });

    test('compra con edad aproximada y padres desconocidos: nunca una '
        'fecha de nacimiento', () {
      final draft = copy(
        completeDraft(folio: ' 0007 '),
        birthKind: BirthInfoKind.approximate,
        birthDate: '2024-02-10',
        ageYears: '2',
        ageMonths: '3',
        estimationDate: '2026-11-01',
      );
      final json = body(draft);
      expect(json.containsKey('fecha_nacimiento'), isFalse);
      expect(json['folio'], '0007');
      expect(json['edad_anios'], 2);
      expect(json['edad_meses'], 3);
      expect(json['fecha_estimacion'], '2026-11-01');
      expect((json['madre'] as Map)['tipo'], 'UNKNOWN');
      expect((json['padre'] as Map)['tipo'], 'UNKNOWN');
      expect((json['madre'] as Map).containsKey('animal_id'), isFalse);
      expect(json['faltantes'], [_missingPhoto]);
    });

    test('sexo no determinado genera un faltante con responsable', () {
      final draft = copy(
        completeDraft(),
        sex: AnimalSex.undetermined,
        sexReason: '  No se pudo revisar al recibirlo  ',
      );
      final json = body(draft);
      expect(json['sexo'], 'UNDETERMINED');
      expect(json['faltantes'], [
        {
          'field': 'sexo',
          'motivo': 'No se pudo revisar al recibirlo',
          'responsable_id': _responsible,
        },
        _missingPhoto,
      ]);
    });

    test('sin peso: ni peso ni fecha de peso, con faltante', () {
      final draft = copy(
        completeDraft(),
        weightKind: WeightInfoKind.notWeighed,
        weightReason: 'La báscula no estaba disponible',
      );
      final json = body(draft);
      expect(json.containsKey('peso_actual_kg'), isFalse);
      expect(json.containsKey('fecha_peso'), isFalse);
      expect(json['faltantes'], [
        {
          'field': 'peso_actual_kg',
          'motivo': 'La báscula no estaba disponible',
          'responsable_id': _responsible,
        },
        _missingPhoto,
      ]);
    });

    test('nacimiento desconocido y padres sin capturar: faltantes en orden; '
        'los progenitores no viajan', () {
      final draft = copy(
        completeDraft(),
        birthKind: BirthInfoKind.unknown,
        birthReason: 'El vendedor no tenía registros',
        mother: const ParentInput(choice: ParentChoice.notCaptured),
        father: const ParentInput(choice: ParentChoice.notCaptured),
      );
      final json = body(draft);
      expect(json.containsKey('madre'), isFalse);
      expect(json.containsKey('padre'), isFalse);
      expect(json.containsKey('fecha_nacimiento'), isFalse);
      expect(json.containsKey('edad_anios'), isFalse);
      expect(
        [for (final item in json['faltantes'] as List) (item as Map)['field']],
        ['edad', 'evidence_ids'],
      );
      expect(draft.missingReasonFields, [AnimalFormField.birthReason, null]);
      expect(draft.validate(testToday), isEmpty);
      expect(missingFieldLabel('edad'), 'Nacimiento o edad');
    });

    test('los códigos reservados piden el motivo de cada dato', () {
      final missingReasons = copy(
        completeDraft(),
        breedCode: unidentifiedBreedCode,
        colorCode: unidentifiedColorCode,
      );
      expect(missingReasons.validate(testToday).keys, [
        AnimalFormField.breedReason,
        AnimalFormField.colorReason,
      ]);
      final draft = copy(
        missingReasons,
        breedReason: 'El vendedor no identificó la raza',
        colorReason: 'No se pudo revisar al recibirlo',
      );
      expect(draft.validate(testToday), isEmpty);
      expect(
        [
          for (final item in body(draft)['faltantes'] as List)
            (item as Map)['field'],
        ],
        ['raza_codigo', 'color_codigo', 'evidence_ids'],
      );
      expect(
        formFieldForPath('faltantes[1].motivo', draft),
        AnimalFormField.colorReason,
      );
    });

    test('progenitor del rancho: INTERNAL con su identidad y certeza', () {
      final draft = copy(
        completeDraft(),
        father: const ParentInput(
          choice: ParentChoice.internal,
          folio: 'OV-002',
          match: ParentMatch(
            animalId: animalIdTwo,
            folio: 'OV-002',
            sex: AnimalSex.male,
          ),
          certainty: ParentCertainty.documented,
        ),
      );
      expect(body(draft)['padre'], {
        'tipo': 'INTERNAL',
        'animal_id': animalIdTwo,
        'certeza': 'DOCUMENTED',
      });
    });

    test('mismo contenido produce el mismo cuerpo', () {
      expect(completeDraft().sameContentAs(completeDraft()), isTrue);
      expect(
        completeDraft().sameContentAs(completeDraft(folio: 'OV-011')),
        isFalse,
      );
    });
  });

  group('Rutas de error.details', () {
    final draft = copy(
      completeDraft(),
      sex: AnimalSex.undetermined,
      sexReason: 'No se pudo revisar al recibirlo',
      weightKind: WeightInfoKind.notWeighed,
      weightReason: 'La báscula no estaba disponible',
    );

    test('campos simples, progenitores y faltantes por índice', () {
      expect(formFieldForPath('folio', draft), AnimalFormField.folio);
      expect(formFieldForPath('raza_codigo', draft), AnimalFormField.breed);
      expect(
        formFieldForPath('propietario_id', draft),
        AnimalFormField.ownerConfirmed,
      );
      expect(
        formFieldForPath('madre.motivo', draft),
        AnimalFormField.motherReason,
      );
      expect(formFieldForPath('padre', draft), AnimalFormField.fatherReason);
      expect(
        formFieldForPath('faltantes[0].motivo', draft),
        AnimalFormField.sexReason,
      );
      expect(
        formFieldForPath('faltantes[1]', draft),
        AnimalFormField.weightReason,
      );
      expect(formFieldForPath('faltantes[2]', draft), isNull);
      expect(formFieldForPath('evidence_ids', draft), isNull);
      expect(formFieldForPath(null, draft), isNull);
    });

    test('una ruta de un dato que no está en pantalla con la opción elegida '
        'no se asigna a ningún campo', () {
      // Se eligió «No se pudo pesar» y fecha exacta de nacimiento.
      expect(formFieldForPath('peso_actual_kg', draft), isNull);
      expect(formFieldForPath('fecha_peso', draft), isNull);
      expect(formFieldForPath('edad_anios', draft), isNull);
      expect(formFieldForPath('edad_meses', draft), isNull);
      expect(formFieldForPath('fecha_estimacion', draft), isNull);
      expect(
        formFieldForPath('fecha_nacimiento', draft),
        AnimalFormField.birthDate,
      );
      // Padres desconocidos: no hay folio ni certeza en pantalla.
      expect(formFieldForPath('madre.certeza', draft), isNull);
      expect(formFieldForPath('padre.animal_id', draft), isNull);
      // Con la opción que sí los muestra, se asignan.
      final measured = completeDraft();
      expect(
        formFieldForPath('peso_actual_kg', measured),
        AnimalFormField.weight,
      );
      expect(formFieldForPath('sexo', draft), AnimalFormField.sex);
    });
  });
}
