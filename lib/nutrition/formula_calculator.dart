/// Cálculo local de fórmulas y sustituciones (RF-09, reglas de negocio 6.3).
///
/// Es aritmética sobre la base declarada: las fracciones son de alimento tal
/// como se ofrece (TCO) y los análisis están en materia seca (MS). Un dato
/// ausente es desconocido y nunca se trata como cero. El resultado es un
/// borrador local: no aprueba dietas ni sustituye la evaluación del servidor
/// ni la validación profesional.
library;

/// Tolerancia de la suma de fracciones (6.3).
const double formulaSumTolerance = 0.000001;

/// Versión concreta de un ingrediente; otra versión es otro objeto.
final class NutritionIngredient {
  const NutritionIngredient({
    required this.id,
    required this.version,
    required this.name,
    required this.dryMatter,
    required this.nutrients,
    required this.priceMxnPerKg,
    this.synthetic = false,
  });

  final String id;
  final int version;
  final String name;

  /// Fracción de materia seca (0–1); `null` si se desconoce.
  final double? dryMatter;

  /// Análisis en base MS por código de nutriente; `null` es desconocido.
  final Map<String, double?> nutrients;

  /// Precio por kg tal como se ofrece; `null` es desconocido.
  final double? priceMxnPerKg;

  /// Ejemplo sintético de pruebas; nunca se presenta como dato real.
  final bool synthetic;

  String get key => '$id@$version';
}

/// Límite de un nutriente en un perfil de requerimientos.
final class NutrientLimit {
  const NutrientLimit({
    required this.code,
    required this.label,
    required this.unit,
    this.dryMatterBase = true,
    this.min,
    this.max,
  });

  final String code;
  final String label;
  final String unit;

  /// `false` cuando el límite está en otra base: no se compara.
  final bool dryMatterBase;
  final double? min;
  final double? max;
}

final class NutritionProfile {
  const NutritionProfile({
    required this.id,
    required this.version,
    required this.name,
    required this.limits,
    this.synthetic = false,
  });

  final String id;
  final int version;
  final String name;
  final List<NutrientLimit> limits;
  final bool synthetic;
}

final class FormulaLine {
  const FormulaLine(this.ingredient, this.fraction);

  final NutritionIngredient ingredient;

  /// Fracción tal como se ofrece (0.6 = 60 %).
  final double fraction;
}

/// Problemas que impiden evaluar una fórmula.
enum FormulaProblem { empty, nonPositive, repeated, sumNotOne }

final class FormulaCheck {
  const FormulaCheck(this.sum, this.problems);

  final double sum;
  final Set<FormulaProblem> problems;

  bool get isValid => problems.isEmpty;
}

FormulaCheck checkFormula(List<FormulaLine> lines) {
  final problems = <FormulaProblem>{};
  if (lines.isEmpty) problems.add(FormulaProblem.empty);
  final seen = <String>{};
  var sum = 0.0;
  for (final line in lines) {
    if (!seen.add(line.ingredient.key)) problems.add(FormulaProblem.repeated);
    if (line.fraction <= 0) {
      problems.add(FormulaProblem.nonPositive);
    } else {
      sum += line.fraction;
    }
  }
  if (lines.isNotEmpty && (sum - 1).abs() > formulaSumTolerance) {
    problems.add(FormulaProblem.sumNotOne);
  }
  return FormulaCheck(sum, problems);
}

enum LimitStatus { meets, belowMin, aboveMax, unknown }

enum OverallResult { meets, doesNotMeet, notEvaluable }

final class LimitResult {
  const LimitResult(this.limit, this.value, this.status);

  final NutrientLimit limit;
  final double? value;
  final LimitStatus status;
}

final class FormulaEvaluation {
  const FormulaEvaluation({
    required this.lines,
    required this.profile,
    required this.dryMatter,
    required this.nutrients,
    required this.costMxnPerKg,
    required this.limits,
    required this.overall,
  });

  final List<FormulaLine> lines;
  final NutritionProfile? profile;
  final double? dryMatter;
  final Map<String, double?> nutrients;
  final double? costMxnPerKg;
  final List<LimitResult> limits;
  final OverallResult overall;

  /// Siempre falso: aprobar es una acción del profesional en línea.
  bool get professionallyApproved => false;

  bool get usesSyntheticData =>
      (profile?.synthetic ?? false) || lines.any((l) => l.ingredient.synthetic);
}

/// Error al evaluar una fórmula que no cumple [checkFormula].
final class InvalidFormula implements Exception {
  const InvalidFormula(this.check);

  final FormulaCheck check;
}

/// D = Σ(x·d); nutriente = Σ(x·d·p) / D; costo = Σ(x·precio).
FormulaEvaluation evaluateFormula(
  List<FormulaLine> lines, {
  NutritionProfile? profile,
}) {
  final check = checkFormula(lines);
  if (!check.isValid) throw InvalidFormula(check);

  final dryMatter = lines.any((l) => l.ingredient.dryMatter == null)
      ? null
      : lines.fold<double>(
          0,
          (s, l) => s + l.fraction * l.ingredient.dryMatter!,
        );

  final limits = profile?.limits ?? const <NutrientLimit>[];
  final nutrients = <String, double?>{};
  for (final limit in limits) {
    nutrients[limit.code] = _mixNutrient(lines, limit.code, dryMatter);
  }

  final cost = lines.any((l) => l.ingredient.priceMxnPerKg == null)
      ? null
      : lines.fold<double>(
          0,
          (s, l) => s + l.fraction * l.ingredient.priceMxnPerKg!,
        );

  final results = [
    for (final limit in limits)
      LimitResult(
        limit,
        limit.dryMatterBase ? nutrients[limit.code] : null,
        _limitStatus(limit, limit.dryMatterBase ? nutrients[limit.code] : null),
      ),
  ];

  final OverallResult overall;
  if (results.isEmpty || results.any((r) => r.status == LimitStatus.unknown)) {
    overall = OverallResult.notEvaluable;
  } else if (results.every((r) => r.status == LimitStatus.meets)) {
    overall = OverallResult.meets;
  } else {
    overall = OverallResult.doesNotMeet;
  }

  return FormulaEvaluation(
    lines: List.unmodifiable(lines),
    profile: profile,
    dryMatter: dryMatter,
    nutrients: nutrients,
    costMxnPerKg: cost,
    limits: results,
    overall: overall,
  );
}

double? _mixNutrient(List<FormulaLine> lines, String code, double? dryMatter) {
  if (dryMatter == null || dryMatter == 0) return null;
  var total = 0.0;
  for (final line in lines) {
    final value = line.ingredient.nutrients[code];
    if (value == null) return null;
    total += line.fraction * line.ingredient.dryMatter! * value;
  }
  return total / dryMatter;
}

LimitStatus _limitStatus(NutrientLimit limit, double? value) {
  if (value == null) return LimitStatus.unknown;
  // Se redondea a 6 decimales para que 10.799999 no se lea como incumplimiento.
  final rounded = (value * 1e6).roundToDouble() / 1e6;
  if (limit.min != null && rounded < limit.min!) return LimitStatus.belowMin;
  if (limit.max != null && rounded > limit.max!) return LimitStatus.aboveMax;
  return LimitStatus.meets;
}

final class SubstitutionComparison {
  const SubstitutionComparison(this.current, this.proposal);

  final FormulaEvaluation current;
  final FormulaEvaluation proposal;

  /// Diferencia propuesta − actual; `null` si algún costo es desconocido.
  double? get costDifference {
    final a = current.costMxnPerKg;
    final b = proposal.costMxnPerKg;
    return a == null || b == null ? null : b - a;
  }
}

/// Cambia [from] por [to] con la misma fracción. La fórmula actual no cambia.
SubstitutionComparison compareSubstitution(
  List<FormulaLine> lines, {
  required NutritionIngredient from,
  required NutritionIngredient to,
  NutritionProfile? profile,
}) {
  final proposal = [
    for (final line in lines)
      line.ingredient.key == from.key ? FormulaLine(to, line.fraction) : line,
  ];
  return SubstitutionComparison(
    evaluateFormula(lines, profile: profile),
    evaluateFormula(proposal, profile: profile),
  );
}
