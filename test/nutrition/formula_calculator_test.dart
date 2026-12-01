import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/nutrition/formula_calculator.dart';

import 'nutrition_fixtures.dart';

void main() {
  group('evaluateFormula con D4-NUT', () {
    test('F-AB reproduce 0.90 MS, 140 proteína, 10.8 energía y 7.60 MXN', () {
      final e = evaluateFormula([
        FormulaLine(ingredientA, 0.6),
        FormulaLine(ingredientB, 0.4),
      ], profile: qaProfile);
      expect(e.dryMatter, closeTo(0.90, 1e-9));
      expect(e.nutrients['PROTEINA'], closeTo(140, 1e-9));
      expect(e.nutrients['ENERGIA'], closeTo(10.8, 1e-9));
      expect(e.costMxnPerKg, closeTo(7.60, 1e-9));
      expect(e.overall, OverallResult.meets);
      expect(e.professionallyApproved, isFalse);
      expect(e.usesSyntheticData, isTrue);
    });

    test('F-AC incumple ambos mínimos', () {
      final e = evaluateFormula([
        FormulaLine(ingredientA, 0.6),
        FormulaLine(ingredientC, 0.4),
      ], profile: qaProfile);
      expect(e.nutrients['PROTEINA'], closeTo(120, 1e-9));
      expect(e.nutrients['ENERGIA'], closeTo(10.4, 1e-9));
      expect(e.costMxnPerKg, closeTo(6.80, 1e-9));
      expect(e.overall, OverallResult.doesNotMeet);
      expect(e.limits.map((l) => l.status), [
        LimitStatus.belowMin,
        LimitStatus.belowMin,
      ]);
    });

    test('F-NA es No evaluable y la energía no se vuelve cero', () {
      final e = evaluateFormula([
        FormulaLine(ingredientA, 0.6),
        FormulaLine(ingredientB2, 0.4),
      ], profile: qaProfile);
      expect(e.nutrients['PROTEINA'], closeTo(140, 1e-9));
      expect(e.nutrients['ENERGIA'], isNull);
      expect(e.overall, OverallResult.notEvaluable);
    });

    test('sin perfil es No evaluable pero muestra costo', () {
      final e = evaluateFormula([
        FormulaLine(ingredientA, 0.6),
        FormulaLine(ingredientB, 0.4),
      ]);
      expect(e.overall, OverallResult.notEvaluable);
      expect(e.costMxnPerKg, closeTo(7.60, 1e-9));
    });

    test('límite en otra base no se compara', () {
      const profile = NutritionProfile(
        id: 'p',
        version: 1,
        name: 'Base distinta',
        limits: [
          NutrientLimit(
            code: 'PROTEINA',
            label: 'Proteína',
            unit: 'g/kg',
            dryMatterBase: false,
            min: 100,
          ),
        ],
      );
      final e = evaluateFormula([
        FormulaLine(ingredientA, 0.6),
        FormulaLine(ingredientB, 0.4),
      ], profile: profile);
      expect(e.overall, OverallResult.notEvaluable);
    });
  });

  group('checkFormula', () {
    test('F-110 se rechaza por sumar 110 %', () {
      final check = checkFormula([
        FormulaLine(ingredientA, 0.6),
        FormulaLine(ingredientB, 0.5),
      ]);
      expect(check.isValid, isFalse);
      expect(check.sum, closeTo(1.1, 1e-9));
      expect(check.problems, contains(FormulaProblem.sumNotOne));
      expect(
        () => evaluateFormula([
          FormulaLine(ingredientA, 0.6),
          FormulaLine(ingredientB, 0.5),
        ]),
        throwsA(isA<InvalidFormula>()),
      );
    });

    test('tolera 0.000001 de diferencia', () {
      expect(
        checkFormula([
          FormulaLine(ingredientA, 0.6000004),
          FormulaLine(ingredientB, 0.4),
        ]).isValid,
        isTrue,
      );
      expect(
        checkFormula([
          FormulaLine(ingredientA, 0.600002),
          FormulaLine(ingredientB, 0.4),
        ]).isValid,
        isFalse,
      );
    });

    test('rechaza vacía, repetidos y porcentajes no positivos', () {
      expect(checkFormula([]).problems, contains(FormulaProblem.empty));
      expect(
        checkFormula([
          FormulaLine(ingredientA, 0.5),
          FormulaLine(ingredientA, 0.5),
        ]).problems,
        contains(FormulaProblem.repeated),
      );
      expect(
        checkFormula([
          FormulaLine(ingredientA, 1.2),
          FormulaLine(ingredientB, -0.2),
        ]).problems,
        contains(FormulaProblem.nonPositive),
      );
    });
  });

  test('sustituir B por C muestra −0.80 y conserva la fórmula actual', () {
    final lines = [
      FormulaLine(ingredientA, 0.6),
      FormulaLine(ingredientB, 0.4),
    ];
    final comparison = compareSubstitution(
      lines,
      from: ingredientB,
      to: ingredientC,
      profile: qaProfile,
    );
    expect(comparison.current.overall, OverallResult.meets);
    expect(comparison.proposal.overall, OverallResult.doesNotMeet);
    expect(comparison.costDifference, closeTo(-0.80, 1e-9));
    expect(lines[1].ingredient, same(ingredientB));
  });
}
