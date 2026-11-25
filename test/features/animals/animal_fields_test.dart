// Validación de folio, peso, fechas, edad y motivos (CONTRATOS_API 1.6.2.B
// y 1.6.2.D; REGLAS_DE_NEGOCIO 5.1).

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';

void main() {
  group('Folio', () {
    test('conserva los ceros iniciales y las mayúsculas al recortar', () {
      expect(trimFolio('  007-A  '), '007-A');
      expect(trimFolio('0001'), '0001');
      expect(isValidFolio(' 0001 '), isTrue);
    });

    test('se compara sin distinguir mayúsculas', () {
      expect(normalizeFolio('abc-1'), normalizeFolio('ABC-1'));
      expect(normalizeFolio(' Abc-1 '), 'ABC-1');
      expect(normalizeFolio('ABC-1'), isNot(normalizeFolio('ABC-01')));
    });

    test('admite 20 caracteres y rechaza 21', () {
      expect(isValidFolio('A' * 20), isTrue);
      expect(isValidFolio('A' * 21), isFalse);
    });

    test('rechaza vacío y caracteres no permitidos', () {
      for (final folio in [
        '',
        '   ',
        'OV 001',
        'OV.001',
        'OV/001',
        'ÑU-1',
        'OV-1!',
        'á1',
      ]) {
        expect(isValidFolio(folio), isFalse, reason: folio);
      }
      for (final folio in ['OV-001', 'ov_001', '123', 'a', 'A-B_C-9']) {
        expect(isValidFolio(folio), isTrue, reason: folio);
      }
    });

    test('el mensaje es el mismo de la captura de partos', () {
      expect(
        folioFormatMessage,
        'Folio: usa de 1 a 20 letras, dígitos, guiones o guiones bajos.',
      );
    });
  });

  group('Peso', () {
    test('acepta punto o coma y hasta dos decimales', () {
      expect(WeightKg.tryParse('45.5')!.hundredths, 4550);
      expect(WeightKg.tryParse('45,5')!.hundredths, 4550);
      expect(WeightKg.tryParse('45,55')!.hundredths, 4555);
      expect(WeightKg.tryParse(' 12 ')!.hundredths, 1200);
    });

    test('límites de 0.01 a 9999.99', () {
      expect(WeightKg.tryParse('0.01'), isNotNull);
      expect(WeightKg.tryParse('9999.99'), isNotNull);
      expect(WeightKg.tryParse('0'), isNull);
      expect(WeightKg.tryParse('0.00'), isNull);
      expect(WeightKg.tryParse('10000'), isNull);
    });

    test('rechaza más decimales, signos y separador de miles', () {
      for (final text in [
        '45.555',
        '-4',
        '+4',
        '1,000.5',
        '4 5',
        'abc',
        '.5',
      ]) {
        expect(WeightKg.tryParse(text), isNull, reason: text);
      }
    });

    test('se serializa como número JSON con punto decimal', () {
      expect(WeightKg.tryParse('45,5')!.toJson(), 45.5);
      expect(WeightKg.tryParse('12')!.toJson(), 12);
      expect(WeightKg.tryParse('0.01')!.toJson(), 0.01);
      expect(WeightKg.tryParse('45.50')!.format(), '45.50');
    });
  });

  group('Fechas', () {
    const today = CalendarDate(2026, 11, 23);

    test('solo fechas existentes con formato AAAA-MM-DD', () {
      expect(CalendarDate.tryParse('2024-02-29'), isNotNull);
      expect(CalendarDate.tryParse('2023-02-29'), isNull);
      expect(CalendarDate.tryParse('2026-13-01'), isNull);
      expect(CalendarDate.tryParse('2026-1-01'), isNull);
      expect(CalendarDate.tryParse('01/11/2026'), isNull);
      expect(CalendarDate.tryParse('2026-11-01T00:00:00Z'), isNull);
      expect(CalendarDate.tryParse(20261101), isNull);
    });

    test('no admite fechas futuras respecto de hoy', () {
      expect(pastDateProblem('2026-11-23', today), isNull);
      expect(pastDateProblem('2026-11-24', today), isNotNull);
      expect(pastDateProblem('', today), 'Escribe la fecha.');
    });

    test('edad cumplida en años y meses', () {
      expect(
        elapsedYearsMonths(
          const CalendarDate(2024, 2, 10),
          const CalendarDate(2026, 11, 23),
        ),
        (years: 2, months: 9),
      );
      expect(
        elapsedYearsMonths(
          const CalendarDate(2026, 10, 24),
          const CalendarDate(2026, 11, 23),
        ),
        (years: 0, months: 0),
      );
      expect(
        elapsedYearsMonths(
          const CalendarDate(2026, 11, 24),
          const CalendarDate(2026, 11, 23),
        ),
        isNull,
      );
    });
  });

  group('Edad aproximada y motivos', () {
    test('años y meses solo con dígitos', () {
      expect(parseCount('0', max: 11), 0);
      expect(parseCount('11', max: 11), 11);
      expect(parseCount('12', max: 11), isNull);
      expect(parseCount('-1', max: 11), isNull);
      expect(parseCount('1.5', max: 11), isNull);
      expect(parseCount('', max: 11), isNull);
    });

    test('motivos de 10 a 1,000 caracteres Unicode', () {
      expect(reasonProblem('corto'), isNotNull);
      expect(reasonProblem('   '), 'Escribe el motivo.');
      expect(reasonProblem('ñ' * 10), isNull);
      // Diez emojis son 10 caracteres aunque ocupen 20 unidades UTF-16.
      expect(reasonProblem('🐑' * 10), isNull);
      expect(reasonProblem('a' * 1000), isNull);
      expect(reasonProblem('a' * 1001), isNotNull);
      expect(reasonProblem('🐑' * 1001), isNotNull);
    });
  });
}
