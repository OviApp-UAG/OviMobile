// Reglas de validación y asignación de MOB-033 (reglas 6.3, DOC-002 §1.6.8).
// Datos ficticios.

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/diets/assign_diet_page.dart';
import 'package:ovimobile/features/diets/diet_models.dart';
import 'package:ovimobile/features/diets/formula_review_page.dart';
import 'package:ovimobile/features/diets/profile_review_page.dart';

import '../../support/diet_fakes.dart';

const today = CalendarDate(2026, 12, 1);

void main() {
  final validatedQa = profile(profileJson(status: 'VALIDATED'));
  final profiles = {validatedQa.key: validatedQa};
  final otherProfile = profile(
    profileJson(
      id: profileIdOther,
      status: 'VALIDATED',
      category: 'Otra condición ficticia',
    ),
  );
  final ab = formula();
  final other = formula(
    formulaJson(id: formulaIdOther, profileId: profileIdOther),
  );
  final formulas = {ab.key: ab, other.key: other};

  group('validar perfil', () {
    test('borrador con fuente, vigencia y límites: se puede', () {
      expect(profileValidationBlockers(profile(), today), isEmpty);
    });

    test('restricción con ingrediente que no se ve: no', () {
      final restricted = profile(
        profileJson()
          ..['restricciones_ingredientes'] = [
            {'ingrediente_id': ingredientIdA, 'minimo_fraccion': 0.1},
          ],
      );
      expect(profileValidationBlockers(restricted, today), hasLength(1));
      expect(
        profileValidationBlockers(
          restricted,
          today,
          ingredientNames: {ingredientIdA: 'Ingrediente ficticio A'},
        ),
        isEmpty,
      );
    });

    test('ya validado, sin fuente, vencido o sin límites: no', () {
      expect(profileValidationBlockers(validatedQa, today), hasLength(1));
      expect(
        profileValidationBlockers(profile(profileJson(source: null)), today),
        hasLength(1),
      );
      expect(
        profileValidationBlockers(
          profile(profileJson(validUntil: '2026-11-30')),
          today,
        ),
        hasLength(1),
      );
    });
  });

  group('validar fórmula', () {
    final draft = formula(formulaJson(id: formulaIdDraft, status: 'DRAFT'));
    final pass = FormulaEvaluationView.tryParse(
      evaluationJson(),
      formula: draft,
      profile: validatedQa,
    );

    test('borrador, perfil validado y vigente, evaluación que cumple: sí', () {
      expect(
        formulaValidationBlockers(draft, validatedQa, pass, today),
        isEmpty,
      );
    });

    test('sin evaluación, o perfil en borrador: no', () {
      expect(
        formulaValidationBlockers(draft, validatedQa, null, today),
        isNotEmpty,
      );
      final draftProfile = profile();
      final evaluation = FormulaEvaluationView.tryParse(
        evaluationJson(),
        formula: draft,
        profile: draftProfile,
      );
      expect(
        formulaValidationBlockers(draft, draftProfile, evaluation, today),
        contains('Su perfil destino no está validado por un profesional.'),
      );
    });

    test('perfil destino con restricciones de ingredientes: no', () {
      final restricted = profile(
        profileJson(status: 'VALIDATED')
          ..['restricciones_ingredientes'] = [
            {'ingrediente_id': ingredientIdA, 'maximo_fraccion': 0.7},
          ],
      );
      expect(
        formulaValidationBlockers(draft, restricted, pass, today),
        contains(contains('restricciones de ingredientes')),
      );
    });

    test('evaluación con un dato no evaluable: no', () {
      final unknown = FormulaEvaluationView.tryParse(
        evaluationJson(status: 'NOT_EVALUABLE', energyCompliance: 'UNKNOWN'),
        formula: draft,
        profile: validatedQa,
      );
      expect(
        formulaValidationBlockers(draft, validatedQa, unknown, today),
        isNotEmpty,
      );
    });
  });

  group('versiones asignables', () {
    test('validada, vigente y con perfil validado y vigente', () {
      expect(formulaAssignBlockers(ab, validatedQa, today), isEmpty);
    });

    test('borrador, sin vigencia, vencida o con perfil en borrador: no', () {
      expect(
        formulaAssignBlockers(
          formula(formulaJson(status: 'DRAFT')),
          validatedQa,
          today,
        ),
        isNotEmpty,
      );
      expect(
        formulaAssignBlockers(
          formula(formulaJson(validFrom: null)),
          validatedQa,
          today,
        ),
        isNotEmpty,
      );
      expect(
        formulaAssignBlockers(
          formula(formulaJson(validUntil: '2026-11-30')),
          validatedQa,
          today,
        ),
        isNotEmpty,
      );
      expect(formulaAssignBlockers(ab, profile(), today), isNotEmpty);
      expect(
        formulaAssignBlockers(
          formula(formulaJson(profileId: null)),
          null,
          today,
        ),
        isNotEmpty,
      );
    });

    test('vigencia futura: se ofrece y el periodo la respeta', () {
      final future = formula(formulaJson(validFrom: '2027-01-01'));
      expect(formulaAssignBlockers(future, validatedQa, today), isEmpty);
      expect(
        assignmentPeriodProblems(future, validatedQa, today, null),
        isNotEmpty,
      );
      expect(
        assignmentPeriodProblems(
          future,
          validatedQa,
          const CalendarDate(2027, 1, 1),
          null,
        ),
        isEmpty,
      );
    });

    test('periodo dentro de la vigencia de fórmula y perfil', () {
      final limited = formula(formulaJson(validUntil: '2026-12-31'));
      expect(
        assignmentPeriodProblems(limited, validatedQa, today, null),
        isNotEmpty,
        reason: 'con fin de vigencia, la asignación necesita fin',
      );
      expect(
        assignmentPeriodProblems(
          limited,
          validatedQa,
          today,
          const CalendarDate(2027, 1, 1),
        ),
        isNotEmpty,
      );
      expect(
        assignmentPeriodProblems(
          limited,
          validatedQa,
          today,
          const CalendarDate(2026, 12, 31),
        ),
        isEmpty,
      );
      expect(
        assignmentPeriodProblems(
          ab,
          validatedQa,
          const CalendarDate(2026, 10, 1),
          null,
        ),
        isNotEmpty,
      );
    });
  });

  group('animal', () {
    AnimalAssignmentCheck check(
      List<DietAssignmentView>? existing, {
      bool pending = false,
    }) => checkAnimalAssignment(
      formula: ab,
      existing: existing,
      formulas: formulas,
      profiles: {...profiles, otherProfile.key: otherProfile},
      start: today,
      end: null,
      hasPendingWrite: pending,
    );

    test('sin dietas: se puede', () {
      final result = check(const []);
      expect(result.blockers, isEmpty);
      expect(result.notes, isEmpty);
    });

    test('otra condición vigente sin perfil combinado: se advierte y no', () {
      final result = check([assignment()]);
      expect(result.blockers.single, contains('compiten'));
      expect(result.blockers.single, contains('Otra condición ficticia'));
    });

    test('misma condición vigente: ajuste individual, se informa y no '
        'impide', () {
      final result = check([
        assignment(assignmentJson(formulaId: formulaIdAb)),
      ]);
      expect(result.blockers, isEmpty);
      expect(result.notes.single, contains('misma condición'));
    });

    test(
      'fórmula no visible: no se afirma que compiten, pero no se asigna',
      () {
        final result = check([
          assignment(assignmentJson(formulaId: formulaIdDraft)),
        ]);
        expect(result.blockers.single, contains('no se pudo comprobar'));
        expect(result.blockers.single, isNot(contains('compiten')));
      },
    );

    test('pendiente de reevaluación: se informa y no impide', () {
      final result = check([
        assignment(assignmentJson(status: 'PENDING_REEVALUATION')),
      ]);
      expect(result.blockers, isEmpty);
      expect(result.notes.single, contains('pendiente de reevaluación'));
    });

    test('terminada o fuera del periodo: no cuenta', () {
      final result = check([
        assignment(assignmentJson(status: 'ENDED')),
        assignment(assignmentJson(end: '2026-11-30')),
      ]);
      expect(result.blockers, isEmpty);
    });

    test('estado desconocido se trata como vigente', () {
      final result = check([assignment(assignmentJson(status: 'OTRO'))]);
      expect(result.blockers, isNotEmpty);
    });

    test('sin poder consultar sus dietas, o con una pendiente: no', () {
      expect(check(null).blockers, isNotEmpty);
      expect(check(const [], pending: true).blockers, isNotEmpty);
    });
  });
}
