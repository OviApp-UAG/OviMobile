// Lectura de perfiles, fórmulas, evaluaciones y asignaciones de MOB-033
// según DOC-002. Datos ficticios.

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/diets/diet_models.dart';

import '../../support/diet_fakes.dart';

void main() {
  group('perfil', () {
    test('lee fuente, vigencia, condición y límites (decimales en texto)', () {
      final p = profile();
      expect(p.status, NutritionStatus.draft);
      expect(p.source, 'Ejemplo sintético del SRS §6.3');
      expect(p.validFrom, const CalendarDate(2026, 11, 1));
      expect(p.showsSourceAndValidity, isTrue);
      expect(p.limits, hasLength(2));
      expect(p.limits[1].min, 10.5);
      expect(p.hasKnownLimits, isTrue);
      expect(p.conditionLabel, 'Ensayo aritmético · Sin uso clínico');
    });

    test('sin fuente ni vigencia no se puede mostrar para validar', () {
      final p = profile(profileJson(source: null, validFrom: null));
      expect(p.showsSourceAndValidity, isFalse);
      expect(p.isCurrentOn(const CalendarDate(2026, 12, 1)), isFalse);
    });

    test('vigencia terminada no es vigente', () {
      final p = profile(profileJson(validUntil: '2026-11-30'));
      expect(p.isCurrentOn(const CalendarDate(2026, 11, 30)), isTrue);
      expect(p.isCurrentOn(const CalendarDate(2026, 12, 1)), isFalse);
    });

    test('estado desconocido o límite fuera de contrato invalida', () {
      expect(
        NutritionProfileView.tryParse(profileJson(status: 'APPROVED')),
        isNull,
      );
      expect(
        NutritionProfileView.tryParse(
          profileJson(
            limits: [
              {'nutriente_codigo': 'PB', 'unidad': 'g/kg', 'base': 'XX'},
            ],
          ),
        ),
        isNull,
      );
    });

    test('restricciones de ingredientes con su rango', () {
      final p = profile(
        profileJson()
          ..['restricciones_ingredientes'] = [
            {
              'ingrediente_id': ingredientIdA,
              'minimo_fraccion': '0.1',
              'maximo_fraccion': 0.4,
            },
          ],
      );
      expect(p.restrictions.single.rangeLabel, 'entre 10 % y 40 %');
      expect(
        NutritionProfileView.tryParse(
          profileJson()
            ..['restricciones_ingredientes'] = [
              {'ingrediente_id': ingredientIdA},
            ],
        ),
        isNull,
      );
    });

    test('nombre más reciente de cada ingrediente', () {
      expect(
        ingredientNames(const [
          IngredientNameView(id: ingredientIdA, version: 1, name: 'Viejo'),
          IngredientNameView(id: ingredientIdA, version: 2, name: 'Nuevo'),
        ]),
        {ingredientIdA: 'Nuevo'},
      );
    });

    test('un límite sin mínimo ni máximo no es conocido', () {
      final p = profile(
        profileJson(
          limits: [
            {'nutriente_codigo': 'PB', 'unidad': 'g/kg', 'base': 'DM'},
          ],
        ),
      );
      expect(p.hasKnownLimits, isFalse);
    });
  });

  group('fórmula', () {
    test('conserva versión, perfil, ingredientes y cantidad de la versión', () {
      final f = formula();
      expect(f.status, NutritionStatus.validated);
      expect(f.profileKey, versionKey(profileIdQa, 1));
      expect(f.components.first.fraction, 0.6);
      expect(f.dailyKg, 1.2);
      expect(f.isCurrentOn(const CalendarDate(2026, 12, 1)), isTrue);
    });

    test('perfil a medias se descarta: se aportan juntos', () {
      final f = formula(formulaJson(profileVersion: null));
      expect(f.profileId, isNull);
      expect(f.profileKey, isNull);
    });

    test('sin vigencia_desde no se afirma vigente', () {
      final f = formula(formulaJson(validFrom: null));
      expect(f.isCurrentOn(const CalendarDate(2026, 12, 1)), isFalse);
    });
  });

  group('evaluación', () {
    final draft = formula(formulaJson(id: formulaIdDraft, status: 'DRAFT'));
    final qa = profile();

    test('todo PASS y todos los límites cubiertos', () {
      final e = FormulaEvaluationView.tryParse(
        evaluationJson(),
        formula: draft,
        profile: qa,
      )!;
      expect(e.evaluable, isTrue);
      expect(e.costMxnPerKg, 7.6);
      expect(e.coversAllLimitsOf(qa), isTrue);
    });

    test('UNKNOWN o FAIL impiden afirmar cumplimiento', () {
      for (final json in [
        evaluationJson(energyCompliance: 'UNKNOWN', status: 'NOT_EVALUABLE'),
        evaluationJson(proteinCompliance: 'FAIL'),
      ]) {
        final e = FormulaEvaluationView.tryParse(
          json,
          formula: draft,
          profile: qa,
        )!;
        expect(e.coversAllLimitsOf(qa), isFalse);
      }
    });

    test('un límite del perfil sin resultado impide afirmarlo', () {
      final wider = profile(
        profileJson(
          limits: [
            ...profileJson()['limites']! as List<Map<String, Object?>>,
            {
              'nutriente_codigo': 'FDN',
              'unidad': 'g/kg',
              'base': 'DM',
              'maximo': 400,
            },
          ],
        ),
      );
      final e = FormulaEvaluationView.tryParse(
        evaluationJson(),
        formula: draft,
        profile: wider,
      )!;
      expect(e.coversAllLimitsOf(wider), isFalse);
    });

    test('referencias de otra versión se rechazan', () {
      final other = formula(
        formulaJson(id: formulaIdDraft, version: 2, status: 'DRAFT'),
      );
      expect(
        FormulaEvaluationView.tryParse(
          evaluationJson(),
          formula: other,
          profile: qa,
        ),
        isNull,
      );
    });
  });

  group('asignación', () {
    test('lee versión, cantidad, fechas y estado', () {
      final a = assignment(
        assignmentJson(status: 'PENDING_REEVALUATION', end: '2026-12-31'),
      );
      expect(a.status, DietAssignmentStatus.pendingReevaluation);
      expect(a.formulaKey, versionKey(formulaIdOther, 1));
      expect(a.dailyKg, 0.9);
      expect(a.endDate, const CalendarDate(2026, 12, 31));
    });

    test('estado desconocido no se interpreta como vigente', () {
      expect(
        assignment(assignmentJson(status: 'OTRO')).status,
        DietAssignmentStatus.unknown,
      );
    });

    test('animal de otra ficha invalida', () {
      expect(
        DietAssignmentView.tryParse(assignmentJson(), animalId: animalIdTwo),
        isNull,
      );
    });

    test('cruce de periodos', () {
      final a = assignment(assignmentJson(end: '2026-11-30'));
      expect(a.overlaps(const CalendarDate(2026, 11, 30), null), isTrue);
      expect(a.overlaps(const CalendarDate(2026, 12, 1), null), isFalse);
      expect(
        a.overlaps(
          const CalendarDate(2026, 10, 1),
          const CalendarDate(2026, 11, 14),
        ),
        isFalse,
      );
    });
  });

  group('captura', () {
    test('cantidad diaria: positiva, hasta 6 decimales, coma admitida', () {
      expect(parseDailyKg('1,25'), 1.25);
      expect(parseDailyKg('0.000001'), 0.000001);
      expect(parseDailyKg('0'), isNull);
      expect(parseDailyKg('-1'), isNull);
      expect(parseDailyKg('1.0000001'), isNull);
      expect(parseDailyKg(''), isNull);
    });

    test('motivo de 10 a 1000 caracteres', () {
      expect(dietReasonProblem('corto'), isNotNull);
      expect(dietReasonProblem('Motivo suficiente'), isNull);
      expect(dietReasonProblem('x' * 1001), isNotNull);
    });
  });
}
