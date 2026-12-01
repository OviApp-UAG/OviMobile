// Modelos y validación de la captura de sanidad (MOB-025): tipo Sanidad de
// CONTRATOS_API 1.6.2, 1.6.2.E (`excluded_animal_ids`) y REGLAS_DE_NEGOCIO
// 6.1. Datos ficticios.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/health/health_models.dart';

import '../../support/health_fakes.dart';

/// Entrada válida de una aplicación individual o por lote.
HealthCaptureInput validInput({
  HealthCaptureKind kind = HealthCaptureKind.individual,
  CaptureAnimal? animal = animalA,
  List<MemberMark> members = const [
    MemberMark(animal: animalA, applied: true),
    MemberMark(
      animal: animalB,
      applied: false,
      exclusionReason: exclusionReason,
    ),
    MemberMark(animal: animalC, applied: true),
  ],
  String date = '2026-11-20',
  HealthProductOption? product = vaccineProduct,
  String quantity = '2,5',
  String? unit = 'mL',
  String route = 'Subcutánea',
  String reason = applicationReason,
  Applicator? responsible = applicatorOne,
  String nextDate = '',
  String withdrawalMeat = '',
  String withdrawalMilk = '',
}) => HealthCaptureInput(
  kind: kind,
  animal: kind == HealthCaptureKind.individual ? animal : null,
  members: kind == HealthCaptureKind.batch ? members : const [],
  date: date,
  product: product,
  quantity: quantity,
  unit: unit,
  route: route,
  reason: reason,
  responsible: responsible,
  nextDate: nextDate,
  withdrawalMeat: withdrawalMeat,
  withdrawalMilk: withdrawalMilk,
);

HealthValidation validate(
  HealthCaptureInput input, {
  bool canValidateClinical = false,
}) => validateHealthInput(
  input,
  today: healthToday,
  canValidateClinical: canValidateClinical,
  ranchId: 'rancho-ficticio-1',
  transcriberName: healthAccount.name,
);

void main() {
  group('DoseQuantity', () {
    test('acepta punto y coma decimal, con hasta 3 decimales', () {
      expect(DoseQuantity.tryParse('2,5')!.thousandths, 2500);
      expect(DoseQuantity.tryParse('2.5')!.thousandths, 2500);
      expect(DoseQuantity.tryParse('0,125')!.thousandths, 125);
      expect(DoseQuantity.tryParse('0.001')!.thousandths, 1);
      expect(DoseQuantity.tryParse(' 10 ')!.thousandths, 10000);
      expect(DoseQuantity.tryParse('2,5'), DoseQuantity.tryParse('2.500'));
    });

    test('rechaza cero, negativos, 4 decimales y texto', () {
      for (final text in [
        '',
        '0',
        '0,0',
        '0.000',
        '-1',
        '-0,5',
        '1.2345',
        '0,0001',
        'dos',
        '2 mL',
        '1e3',
        '1,2,3',
        '.5',
        '5.',
        '1234567890',
      ]) {
        expect(DoseQuantity.tryParse(text), isNull, reason: text);
      }
    });

    test('toJson devuelve un número, nunca una cadena', () {
      final whole = DoseQuantity.tryParse('2')!.toJson();
      expect(whole, isA<int>());
      expect(whole, 2);
      final decimal = DoseQuantity.tryParse('2,5')!.toJson();
      expect(decimal, isA<double>());
      expect(decimal, 2.5);
      expect(DoseQuantity.tryParse('0,125')!.toJson(), 0.125);
      for (final text in ['2', '2,5', '0,125', '1.000']) {
        expect(DoseQuantity.tryParse(text)!.toJson(), isNot(isA<String>()));
      }
      expect(jsonEncode({'cantidad': decimal}), '{"cantidad":2.5}');
    });

    test('format muestra la cantidad sin ceros de relleno', () {
      expect(DoseQuantity.tryParse('2,500')!.format(), '2.5');
      expect(DoseQuantity.tryParse('2')!.format(), '2');
      expect(DoseQuantity.tryParse('1.000')!.format(), '1');
      expect(DoseQuantity.tryParse('0,125')!.format(), '0.125');
      expect(DoseQuantity.tryParse('3,05')!.format(), '3.05');
    });
  });

  group('parseWithdrawalDays', () {
    test('enteros de 0 a 36,500; el cero se conserva', () {
      expect(parseWithdrawalDays('0'), 0);
      expect(parseWithdrawalDays(' 7 '), 7);
      expect(parseWithdrawalDays('36500'), 36500);
    });

    test('rechaza vacío, negativos, decimales, texto y más de 36,500', () {
      for (final text in ['', ' ', '-1', '1.5', '1,5', 'siete', '36501']) {
        expect(parseWithdrawalDays(text), isNull, reason: text);
      }
      expect(parseWithdrawalDays('123456'), isNull);
    });
  });

  group('validateHealthInput: obligatorios', () {
    test('entrada válida individual arma la captura', () {
      final result = validate(validInput());
      expect(result.isValid, isTrue);
      expect(result.errors, isEmpty);
      final capture = result.capture!;
      expect(capture.kind, HealthCaptureKind.individual);
      expect(capture.animal!.id, animalIdOne);
      expect(capture.ranchId, 'rancho-ficticio-1');
      expect(capture.transcriberName, healthAccount.name);
      expect(capture.quantity.format(), '2.5');
      expect(capture.reason, applicationReason);
    });

    final missing = <HealthField, (HealthCaptureInput, String)>{
      HealthField.date: (validInput(date: ''), 'Escribe la fecha.'),
      HealthField.product: (
        validInput(product: null),
        'Elige el producto que se aplicó.',
      ),
      HealthField.quantity: (
        validInput(quantity: '  '),
        'Escribe la cantidad aplicada.',
      ),
      HealthField.unit: (
        validInput(unit: null),
        'Elige la unidad de la cantidad.',
      ),
      HealthField.route: (
        validInput(route: ' '),
        'Escribe la vía de aplicación.',
      ),
      HealthField.reason: (validInput(reason: ''), 'Escribe el motivo.'),
      HealthField.responsible: (
        validInput(responsible: null),
        'Indica quién aplicó el producto.',
      ),
      HealthField.animal: (
        validInput(animal: null),
        'Busca el animal por su folio.',
      ),
    };
    for (final MapEntry(:key, value: (input, message)) in missing.entries) {
      test('falta ${key.name}: su error y sin captura', () {
        final result = validate(input);
        expect(result.isValid, isFalse);
        expect(result.capture, isNull);
        expect(result.errors, {key: message});
      });
    }

    test('nada capturado: un error por cada obligatorio', () {
      final result = validate(
        const HealthCaptureInput(kind: HealthCaptureKind.individual),
      );
      expect(result.errors.keys.toSet(), {
        HealthField.animal,
        HealthField.date,
        HealthField.product,
        HealthField.quantity,
        HealthField.unit,
        HealthField.route,
        HealthField.reason,
        HealthField.responsible,
      });
    });

    test('motivo de 10 a 1,000 caracteres', () {
      expect(
        validate(validInput(reason: 'corto')).errors[HealthField.reason],
        'El motivo necesita al menos 10 caracteres.',
      );
      expect(validate(validInput(reason: 'a' * 10)).isValid, isTrue);
      expect(validate(validInput(reason: 'a' * 1000)).isValid, isTrue);
      expect(
        validate(validInput(reason: 'a' * 1001)).errors[HealthField.reason],
        'El motivo admite como máximo 1,000 caracteres.',
      );
    });

    test('cantidad no válida: mensaje de formato', () {
      for (final text in ['0', '-1', '1.2345', 'dos']) {
        expect(
          validate(validInput(quantity: text)).errors[HealthField.quantity],
          'Escribe un número mayor que cero, con hasta 3 decimales.',
          reason: text,
        );
      }
    });

    test('unidad fuera de la lista: error genérico; se respeta mayúscula', () {
      expect(
        validate(validInput(unit: 'ml')).errors[HealthField.unit],
        'Elige la unidad de la cantidad.',
      );
      expect(
        validate(validInput(unit: 'cc')).errors[HealthField.unit],
        'Elige la unidad de la cantidad.',
      );
      expect(validate(validInput(unit: 'mL')).capture!.unit, 'mL');
    });

    test('unidad distinta de la del producto: error y sin captura', () {
      for (final unit in doseUnits.where((u) => u != 'mL')) {
        final result = validate(validInput(unit: unit));
        expect(result.capture, isNull, reason: unit);
        expect(result.errors.keys, [HealthField.unit], reason: unit);
        expect(
          result.errors[HealthField.unit],
          startsWith('La unidad no corresponde a la del producto (mL).'),
          reason: unit,
        );
      }
    });

    test('vía distinta de la registrada para el producto: error', () {
      for (final route in ['Intramuscular', 'subcutánea']) {
        final result = validate(validInput(route: route));
        expect(result.capture, isNull, reason: route);
        expect(
          result.errors[HealthField.route],
          startsWith(
            'La vía no corresponde a la registrada para el producto '
            '(Subcutánea).',
          ),
          reason: route,
        );
      }
      // Los espacios de borde no cuentan.
      expect(validate(validInput(route: '  Subcutánea ')).isValid, isTrue);
    });

    test('producto sin vía registrada acepta cualquier vía', () {
      for (final route in ['Oral', 'Intramuscular', 'Tópica en el lomo']) {
        final capture = validate(
          validInput(product: dewormerProduct, route: route),
        ).capture!;
        expect(capture.route, route);
      }
    });

    test('producto con unidad fuera de la lista inicial: se ofrece y se '
        'admite', () {
      expect(unitOptionsFor(null), doseUnits);
      expect(unitOptionsFor(vaccineProduct), doseUnits);
      expect(unitOptionsFor(vialProduct), [...doseUnits, 'frasco']);
      final capture = validate(
        validInput(product: vialProduct, unit: 'frasco', route: 'Oral'),
      ).capture!;
      expect(capture.unit, 'frasco');
      expect(capture.toPayload()['unidad'], 'frasco');
      expect(
        validate(validInput(product: vialProduct, unit: 'mL', route: 'Oral'))
            .errors[HealthField.unit],
        startsWith('La unidad no corresponde a la del producto (frasco).'),
      );
      // Sin producto, una unidad ajena no se ofrece.
      expect(
        validate(validInput(product: null, unit: 'frasco')).errors,
        contains(HealthField.unit),
      );
    });

    test('vía de más de 80 caracteres: error', () {
      expect(
        validate(validInput(product: dewormerProduct, route: 'v' * 80)).isValid,
        isTrue,
      );
      expect(
        validate(validInput(product: dewormerProduct, route: 'v' * 81))
            .errors[HealthField.route],
        'La vía admite como máximo 80 caracteres.',
      );
    });

    test('fecha futura rechazada; hoy se admite', () {
      expect(
        validate(validInput(date: '2026-11-24')).errors[HealthField.date],
        'La fecha no puede ser posterior a hoy.',
      );
      expect(validate(validInput(date: '2026-11-23')).isValid, isTrue);
      expect(
        validate(validInput(date: '2026-02-30')).errors,
        contains(HealthField.date),
      );
    });
  });

  group('validateHealthInput: próxima fecha', () {
    test('vacía no impide guardar (A-17) y no viaja', () {
      final capture = validate(validInput(nextDate: '   ')).capture!;
      expect(capture.nextDate, isNull);
      expect(capture.toPayload().containsKey('proxima_fecha'), isFalse);
    });

    test('no puede ser anterior a la aplicación; igual o futura sí', () {
      expect(
        validate(validInput(nextDate: '2026-11-19'))
            .errors[HealthField.nextDate],
        'La próxima aplicación no puede ser anterior a esta.',
      );
      expect(
        validate(validInput(nextDate: '2026-11-20')).capture!.nextDate,
        const CalendarDate(2026, 11, 20),
      );
      // La programación de la próxima sí puede ser futura.
      expect(
        validate(validInput(nextDate: '2027-05-20')).capture!.nextDate,
        const CalendarDate(2027, 5, 20),
      );
    });

    test('formato no válido: error', () {
      expect(
        validate(validInput(nextDate: '20/12/2026')).errors,
        contains(HealthField.nextDate),
      );
    });
  });

  group('validateHealthInput: periodo de retiro', () {
    test('sin validación clínica nunca entra en la captura y da error si se '
        'escribió', () {
      final result = validate(validInput(withdrawalMeat: '5'));
      expect(result.isValid, isFalse);
      expect(result.errors.keys, [HealthField.withdrawalMeat]);
      expect(
        result.errors[HealthField.withdrawalMeat],
        contains('Lo registra el veterinario'),
      );
      final milk = validate(validInput(withdrawalMilk: '0'));
      expect(milk.errors.keys, [HealthField.withdrawalMilk]);

      final empty = validate(validInput()).capture!;
      expect(empty.withdrawalMeatDays, isNull);
      expect(empty.withdrawalMilkDays, isNull);
      expect(empty.recordsWithdrawal, isFalse);
    });

    test('con validación clínica: vacío queda null (no verificado, no cero) '
        'y 0 explícito se conserva', () {
      final empty = validate(validInput(), canValidateClinical: true).capture!;
      expect(empty.withdrawalMeatDays, isNull);
      expect(empty.withdrawalMilkDays, isNull);
      final payload = empty.toPayload();
      expect(payload.containsKey('retiro_carne_dias'), isFalse);
      expect(payload.containsKey('retiro_leche_dias'), isFalse);

      final zero = validate(
        validInput(withdrawalMeat: '0', withdrawalMilk: ' 14 '),
        canValidateClinical: true,
      ).capture!;
      expect(zero.withdrawalMeatDays, 0);
      expect(zero.withdrawalMilkDays, 14);
      expect(zero.recordsWithdrawal, isTrue);
      expect(zero.toPayload()['retiro_carne_dias'], 0);
      expect(zero.toPayload()['retiro_leche_dias'], 14);
    });

    test('con validación clínica: valor fuera de rango da error', () {
      expect(
        validate(
          validInput(withdrawalMeat: '-3'),
          canValidateClinical: true,
        ).errors,
        contains(HealthField.withdrawalMeat),
      );
      expect(
        validate(
          validInput(withdrawalMilk: '36501'),
          canValidateClinical: true,
        ).errors,
        contains(HealthField.withdrawalMilk),
      );
    });
  });

  group('validateHealthInput: lote', () {
    test('aplicados y excluidos en el orden confirmado', () {
      final capture = validate(validInput(kind: HealthCaptureKind.batch))
          .capture!;
      expect(capture.kind, HealthCaptureKind.batch);
      expect(capture.animal, isNull);
      expect(
        [for (final a in capture.included) a.id],
        [animalIdOne, animalIdThree],
      );
      expect(capture.excluded.single.animal.id, animalIdTwo);
      expect(capture.excluded.single.reason, exclusionReason);
    });

    test('sin ningún aplicado: error de miembros', () {
      for (final members in [
        const <MemberMark>[],
        const [
          MemberMark(
            animal: animalB,
            applied: false,
            exclusionReason: exclusionReason,
          ),
        ],
      ]) {
        final result = validate(
          validInput(kind: HealthCaptureKind.batch, members: members),
        );
        expect(
          result.errors[HealthField.members],
          'Marca al menos un animal al que sí se le aplicó.',
        );
        expect(result.capture, isNull);
      }
    });

    test('cada exclusión necesita su motivo de 10 a 1,000', () {
      final result = validate(
        validInput(
          kind: HealthCaptureKind.batch,
          members: const [
            MemberMark(animal: animalA, applied: true),
            MemberMark(animal: animalB, applied: false),
            MemberMark(
              animal: animalC,
              applied: false,
              exclusionReason: 'corto',
            ),
          ],
        ),
      );
      expect(result.capture, isNull);
      expect(result.errors, isEmpty);
      expect(result.exclusionErrors, {
        animalIdTwo: 'Escribe el motivo.',
        animalIdThree: 'El motivo necesita al menos 10 caracteres.',
      });
    });

    test('un animal repetido en el lote: error de miembros', () {
      final result = validate(
        validInput(
          kind: HealthCaptureKind.batch,
          members: const [
            MemberMark(animal: animalA, applied: true),
            MemberMark(
              animal: CaptureAnimal(id: animalIdOne, folio: folioA),
              applied: false,
              exclusionReason: exclusionReason,
            ),
          ],
        ),
      );
      expect(
        result.errors[HealthField.members],
        'Un animal aparece más de una vez en el lote.',
      );
    });

    test('el motivo de la exclusión se guarda recortado', () {
      final capture = validate(
        validInput(
          kind: HealthCaptureKind.batch,
          members: const [
            MemberMark(animal: animalA, applied: true),
            MemberMark(
              animal: animalB,
              applied: false,
              exclusionReason: '  $exclusionReason  ',
            ),
          ],
        ),
      ).capture!;
      expect(capture.excluded.single.reason, exclusionReason);
    });
  });

  group('HealthCapture.toPayload y toRequestBody', () {
    test('individual: claves exactas del contrato, sin opcionales vacíos', () {
      final payload = individualCapture().toPayload();
      expect(payload, {
        'fecha_efectiva': '2026-11-20',
        'responsable_id': applicatorIdOne,
        'producto_id': productIdVaccine,
        'producto_version': 2,
        'cantidad': 2.5,
        'unidad': 'mL',
        'via': 'Subcutánea',
        'motivo': applicationReason,
      });
      expect(payload['cantidad'], isA<num>());
      for (final key in [
        'operation_id',
        'actor_id',
        'ranch_id',
        'rancho_id',
        'animal_id',
        'animal_ids',
        'excluded_animal_ids',
        'proxima_fecha',
        'retiro_carne_dias',
        'retiro_leche_dias',
      ]) {
        expect(payload.containsKey(key), isFalse, reason: key);
      }
    });

    test('individual con próxima fecha y retiros capturados', () {
      final payload = individualCapture(
        nextDate: const CalendarDate(2027, 1, 15),
        withdrawalMeatDays: 0,
        withdrawalMilkDays: 3,
      ).toPayload();
      expect(payload['proxima_fecha'], '2027-01-15');
      expect(payload['retiro_carne_dias'], 0);
      expect(payload['retiro_leche_dias'], 3);
    });

    test('lote: animal_ids en el orden confirmado y exclusiones como '
        'objetos animal_id + motivo', () {
      final payload = batchCapture(included: const [animalC, animalA])
          .toPayload();
      expect(payload.keys.toSet(), {
        'fecha_efectiva',
        'responsable_id',
        'producto_id',
        'producto_version',
        'cantidad',
        'unidad',
        'via',
        'motivo',
        'animal_ids',
        'excluded_animal_ids',
      });
      expect(payload['animal_ids'], [animalIdThree, animalIdOne]);
      expect(payload['excluded_animal_ids'], [
        {'animal_id': animalIdTwo, 'motivo': exclusionReason},
      ]);
      expect(payload['cantidad'], 2);
      expect(payload['cantidad'], isA<int>());
    });

    test('lote sin exclusiones: excluded_animal_ids ausente', () {
      final payload = batchCapture(excluded: const []).toPayload();
      expect(payload.containsKey('excluded_animal_ids'), isFalse);
      expect(payload['animal_ids'], [animalIdOne, animalIdThree]);
    });

    test('toRequestBody agrega solo operation_id', () {
      final capture = batchCapture();
      final body = capture.toRequestBody(healthOperationOne);
      expect(body['operation_id'], healthOperationOne);
      expect(Map.of(body)..remove('operation_id'), capture.toPayload());
      // El contenido nunca anida el identificador.
      expect(capture.toPayload().containsKey('operation_id'), isFalse);
    });

    test('toRequestBody rechaza un identificador que no es UUID v4', () {
      final capture = individualCapture();
      for (final id in [
        '',
        'operacion-1',
        'c3d4e5f6-0301-1c3d-8e4f-000000000301',
        'c3d4e5f6-0301-4c3d-ce4f-000000000301',
      ]) {
        expect(
          () => capture.toRequestBody(id),
          throwsArgumentError,
          reason: id,
        );
      }
    });

    test('ruta de cada clase de captura', () {
      expect(
        individualCapture().requestPath,
        'ranches/rancho-ficticio-1/animals/$animalIdOne/treatments/',
      );
      expect(
        batchCapture().requestPath,
        'ranches/rancho-ficticio-1/treatment-batches/',
      );
    });

    test('las listas de la captura son inmutables', () {
      final capture = batchCapture();
      expect(() => capture.included.add(animalB), throwsUnsupportedError);
      expect(() => capture.excluded.clear(), throwsUnsupportedError);
      expect(
        () => individualCapture().included.add(animalB),
        throwsUnsupportedError,
      );
    });

    test('la captura no cambia si se modifica la lista de origen', () {
      final source = [animalA];
      final capture = batchCapture(included: source, excluded: const []);
      source.add(animalC);
      expect(capture.included, hasLength(1));
    });

    test('subject nombra el folio o el tamaño del lote', () {
      expect(individualCapture().subject, 'folio $folioA');
      expect(batchCapture().subject, 'lote de 2 animales');
      expect(
        batchCapture(included: const [animalA], excluded: const []).subject,
        'lote de 1 animal',
      );
    });
  });

  group('HealthCapture.batch', () {
    test('lanza con repetidos, con un animal en las dos listas o sin '
        'aplicados', () {
      expect(
        () => batchCapture(
          included: const [animalA, animalA],
          excluded: const [],
        ),
        throwsArgumentError,
      );
      expect(
        () => batchCapture(
          included: const [animalA],
          excluded: const [
            CaptureExclusion(animal: animalA, reason: exclusionReason),
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => batchCapture(
          included: const [
            animalA,
            CaptureAnimal(
              id: '1A2B3C4D-0001-4A1B-8C2D-000000000001',
              folio: folioA,
            ),
          ],
          excluded: const [],
        ),
        throwsArgumentError,
        reason: 'el mismo animal con otra capitalización',
      );
      expect(() => batchCapture(included: const []), throwsArgumentError);
    });
  });

  group('healthFieldForPath', () {
    test('rutas de error.details a cada dato', () {
      expect(healthFieldForPath('animal_ids[1]'), HealthField.members);
      expect(healthFieldForPath('animal_ids'), HealthField.members);
      expect(
        healthFieldForPath('excluded_animal_ids[0].animal_id'),
        HealthField.members,
      );
      expect(
        healthFieldForPath('excluded_animal_ids[0].motivo'),
        HealthField.members,
      );
      expect(healthFieldForPath('fecha_efectiva'), HealthField.date);
      expect(healthFieldForPath('producto_id'), HealthField.product);
      expect(healthFieldForPath('producto_version'), HealthField.product);
      expect(healthFieldForPath('cantidad'), HealthField.quantity);
      expect(healthFieldForPath('unidad'), HealthField.unit);
      expect(healthFieldForPath('via'), HealthField.route);
      expect(healthFieldForPath('motivo'), HealthField.reason);
      expect(healthFieldForPath('responsable_id'), HealthField.responsible);
      expect(healthFieldForPath('proxima_fecha'), HealthField.nextDate);
      expect(
        healthFieldForPath('retiro_carne_dias'),
        HealthField.withdrawalMeat,
      );
      expect(
        healthFieldForPath('retiro_leche_dias'),
        HealthField.withdrawalMilk,
      );
    });

    test('ruta desconocida o ausente: null', () {
      expect(healthFieldForPath(null), isNull);
      expect(healthFieldForPath('actor_id'), isNull);
      expect(healthFieldForPath(''), isNull);
    });
  });

  group('HealthProductOption.tryParse', () {
    Map<String, Object?> json({Map<String, Object?> extra = const {}}) => {
      'id': productIdVaccine,
      'version': 2,
      'nombre': '  Vacuna Ficticia Clostridial ',
      'tipo': 'VACCINE',
      'unidad': 'mL',
      'via': ' ',
      ...extra,
    };

    test('lee un producto válido; vía vacía queda null', () {
      final product = HealthProductOption.tryParse(json())!;
      expect(product.name, 'Vacuna Ficticia Clostridial');
      expect(product.route, isNull);
      expect(product.typeLabel, 'Vacuna');
    });

    test('fuera de contrato: null', () {
      for (final extra in [
        {'id': 'producto-1'},
        {'version': 0},
        {'version': '2'},
        {'nombre': ' '},
        {'tipo': ''},
        {'unidad': null},
        {'via': 5},
      ]) {
        expect(
          HealthProductOption.tryParse(json(extra: extra)),
          isNull,
          reason: '$extra',
        );
      }
    });

    test('un tipo desconocido no se presenta como conocido', () {
      final product = HealthProductOption.tryParse(
        json(extra: {'tipo': 'NUEVO'}),
      )!;
      expect(product.typeLabel, 'Tipo no reconocido');
    });
  });
}
