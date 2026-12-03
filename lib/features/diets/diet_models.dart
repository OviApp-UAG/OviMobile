/// Datos de perfiles nutricionales, versiones de fórmula, evaluaciones y
/// asignaciones de dieta tal como los define DOC-002 (§1.6.2.E, §1.6.8 y
/// tipos de respuesta), para MOB-033.
///
/// Solo se leen y se muestran: la aplicación no calcula raciones, no
/// convierte un dato ausente en cero y no da por validado lo que el servidor
/// no marca como validado.
library;

import '../animals/animal_fields.dart' show CalendarDate;

final RegExp _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// Indica si [value] tiene forma de identificador del contrato.
bool isDietIdentifier(Object? value) =>
    value is String && _uuid.hasMatch(value);

/// Número del contrato: JSON numérico o decimal en texto (DRF entrega los
/// decimales como cadena). Cualquier otra cosa es `null`, nunca cero.
double? readDietNumber(Object? value) {
  if (value is num) return value.isFinite ? value.toDouble() : null;
  if (value is String) {
    final parsed = double.tryParse(value.trim());
    return parsed != null && parsed.isFinite ? parsed : null;
  }
  return null;
}

int? _version(Object? value) => value is int && value >= 1 ? value : null;

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

/// Estado de validación de un perfil o una fórmula (DOC-002: `status`).
enum NutritionStatus {
  draft('DRAFT', 'Borrador sin validar'),
  validated('VALIDATED', 'Validada por un profesional'),
  inactive('INACTIVE', 'Inactiva');

  const NutritionStatus(this.code, this.label);
  final String code;
  final String label;

  static NutritionStatus? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Base de un análisis o límite: materia seca o tal como se ofrece.
String dietBaseLabel(String base) => switch (base) {
  'DM' => 'materia seca',
  'TCO' => 'tal como se ofrece',
  _ => base,
};

/// Límite de un nutriente en un perfil (`Perfil.limites`).
final class NutrientLimitView {
  const NutrientLimitView({
    required this.code,
    required this.unit,
    required this.base,
    this.min,
    this.max,
  });

  final String code;
  final String unit;
  final String base;
  final double? min;
  final double? max;

  bool get isKnown => min != null || max != null;

  static NutrientLimitView? tryParse(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final code = _text(raw['nutriente_codigo']);
    final unit = _text(raw['unidad']);
    final base = raw['base'];
    if (code == null || unit == null || (base != 'DM' && base != 'TCO')) {
      return null;
    }
    final min = raw['minimo'];
    final max = raw['maximo'];
    if ((min != null && readDietNumber(min) == null) ||
        (max != null && readDietNumber(max) == null)) {
      return null;
    }
    return NutrientLimitView(
      code: code,
      unit: unit,
      base: base! as String,
      min: readDietNumber(min),
      max: readDietNumber(max),
    );
  }
}

/// Una versión de perfil nutricional (`PerfilNutricional` de DOC-002).
///
/// `fuente` y `vigencia_desde` son obligatorios en el contrato; si el
/// servidor no los entrega quedan en `null` y la versión no se puede
/// validar desde el teléfono, porque el profesional no los vería.
final class NutritionProfileView {
  const NutritionProfileView({
    required this.id,
    required this.version,
    required this.name,
    required this.status,
    required this.limits,
    this.species,
    this.category,
    this.physiologicalState,
    this.source,
    this.validFrom,
    this.validUntil,
    this.weightFromKg,
    this.weightToKg,
    this.restrictions = const [],
    this.validatedAt,
    this.versionResourceId,
  });

  final String id;
  final int version;
  final String name;
  final NutritionStatus status;
  final List<NutrientLimitView> limits;
  final String? species;
  final String? category;
  final String? physiologicalState;
  final String? source;
  final CalendarDate? validFrom;
  final CalendarDate? validUntil;
  final double? weightFromKg;
  final double? weightToKg;

  /// Restricciones de ingredientes (`restricciones_ingredientes`).
  final List<IngredientRestrictionView> restrictions;
  final String? validatedAt;
  final String? versionResourceId;

  String get key => versionKey(id, version);

  /// Fuente y vigencia que el profesional debe ver antes de validar.
  bool get showsSourceAndValidity => source != null && validFrom != null;

  /// Vigente en [day]: empezó y no terminó.
  bool isCurrentOn(CalendarDate day) =>
      validFrom != null &&
      !validFrom!.isAfter(day) &&
      (validUntil == null || !validUntil!.isBefore(day));

  bool get hasKnownLimits =>
      limits.isNotEmpty && limits.every((limit) => limit.isKnown);

  /// Condición a la que se aplica: categoría, situación y peso.
  String get conditionLabel {
    final parts = [
      ?category,
      ?physiologicalState,
      if (weightFromKg != null || weightToKg != null)
        'peso ${_range(weightFromKg, weightToKg, 'kg')}',
    ];
    return parts.isEmpty ? 'Condición no indicada' : parts.join(' · ');
  }

  static NutritionProfileView? tryParse(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final id = raw['id'];
    final version = _version(raw['version']);
    final name = _text(raw['nombre']);
    final status = NutritionStatus.fromCode(raw['status']);
    final rawLimits = raw['limites'];
    if (!isDietIdentifier(id) ||
        version == null ||
        name == null ||
        status == null ||
        rawLimits is! List<Object?>) {
      return null;
    }
    final limits = <NutrientLimitView>[];
    for (final item in rawLimits) {
      final limit = NutrientLimitView.tryParse(item);
      if (limit == null) return null;
      limits.add(limit);
    }
    final rawRestrictions = raw['restricciones_ingredientes'];
    if (rawRestrictions != null && rawRestrictions is! List<Object?>) {
      return null;
    }
    final restrictions = <IngredientRestrictionView>[];
    for (final item in (rawRestrictions as List<Object?>?) ?? const []) {
      final restriction = IngredientRestrictionView.tryParse(item);
      if (restriction == null) return null;
      restrictions.add(restriction);
    }
    return NutritionProfileView(
      id: id! as String,
      version: version,
      name: name,
      status: status,
      limits: List.unmodifiable(limits),
      species: _text(raw['especie']),
      category: _text(raw['categoria']),
      physiologicalState: _text(raw['situacion_fisiologica']),
      source: _text(raw['fuente']),
      validFrom: CalendarDate.tryParse(raw['vigencia_desde']),
      validUntil: CalendarDate.tryParse(raw['vigencia_hasta']),
      weightFromKg: readDietNumber(raw['peso_desde_kg']),
      weightToKg: readDietNumber(raw['peso_hasta_kg']),
      restrictions: List.unmodifiable(restrictions),
      validatedAt: _text(raw['validated_at']),
      versionResourceId: isDietIdentifier(raw['version_resource_id'])
          ? raw['version_resource_id'] as String
          : null,
    );
  }
}

/// Restricción de un ingrediente en un perfil: fracción mínima o máxima.
final class IngredientRestrictionView {
  const IngredientRestrictionView({
    required this.ingredientId,
    this.minFraction,
    this.maxFraction,
  });

  final String ingredientId;
  final double? minFraction;
  final double? maxFraction;

  static IngredientRestrictionView? tryParse(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final id = raw['ingrediente_id'];
    final min = raw['minimo_fraccion'];
    final max = raw['maximo_fraccion'];
    if (!isDietIdentifier(id) ||
        (min != null && readDietNumber(min) == null) ||
        (max != null && readDietNumber(max) == null) ||
        (min == null && max == null)) {
      return null;
    }
    return IngredientRestrictionView(
      ingredientId: id! as String,
      minFraction: readDietNumber(min),
      maxFraction: readDietNumber(max),
    );
  }

  /// «entre 10 % y 40 %», «desde 10 %» o «hasta 40 %».
  String get rangeLabel {
    String pct(double value) =>
        '${formatDietNumber(value * 100, decimals: 4)} %';
    if (minFraction != null && maxFraction != null) {
      return 'entre ${pct(minFraction!)} y ${pct(maxFraction!)}';
    }
    return minFraction != null
        ? 'desde ${pct(minFraction!)}'
        : 'hasta ${pct(maxFraction!)}';
  }
}

/// Nombre vigente de un ingrediente (`GET R/ingredients/`), por identidad.
final class IngredientNameView {
  const IngredientNameView({
    required this.id,
    required this.version,
    required this.name,
  });

  final String id;
  final int version;
  final String name;

  static IngredientNameView? tryParse(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final id = raw['id'];
    final version = _version(raw['version']);
    final name = _text(raw['nombre']);
    if (!isDietIdentifier(id) || version == null || name == null) return null;
    return IngredientNameView(id: id! as String, version: version, name: name);
  }
}

/// Nombre más reciente de cada ingrediente, por identidad en minúsculas.
Map<String, String> ingredientNames(List<IngredientNameView> items) {
  final latest = <String, IngredientNameView>{};
  for (final item in items) {
    final key = item.id.toLowerCase();
    final known = latest[key];
    if (known == null || item.version > known.version) latest[key] = item;
  }
  return {for (final entry in latest.entries) entry.key: entry.value.name};
}

/// Clave de una versión concreta de un recurso versionado.
String versionKey(String id, int version) => '${id.toLowerCase()}@$version';

/// Un ingrediente con su versión y fracción dentro de una fórmula.
final class FormulaComponentView {
  const FormulaComponentView({
    required this.ingredientId,
    required this.version,
    required this.fraction,
    this.name,
  });

  final String ingredientId;
  final int version;
  final double fraction;
  final String? name;
}

/// Una versión de fórmula (`Formula` de DOC-002).
final class FormulaVersionView {
  const FormulaVersionView({
    required this.id,
    required this.version,
    required this.name,
    required this.status,
    required this.components,
    this.base = 'TCO',
    this.profileId,
    this.profileVersion,
    this.dailyKg,
    this.validFrom,
    this.validUntil,
    this.validatedAt,
    this.versionResourceId,
  });

  final String id;
  final int version;
  final String name;
  final NutritionStatus status;
  final List<FormulaComponentView> components;
  final String base;
  final String? profileId;
  final int? profileVersion;

  /// Cantidad diaria propuesta por animal en la propia versión (kg TCO).
  /// Es un dato de la fórmula; la aplicación no la calcula ni la ajusta.
  final double? dailyKg;
  final CalendarDate? validFrom;
  final CalendarDate? validUntil;
  final String? validatedAt;
  final String? versionResourceId;

  String get key => versionKey(id, version);

  String? get profileKey => profileId == null || profileVersion == null
      ? null
      : versionKey(profileId!, profileVersion!);

  /// Vigente en [day]. Sin `vigencia_desde` no se puede afirmar que lo esté.
  bool isCurrentOn(CalendarDate day) =>
      validFrom != null &&
      !validFrom!.isAfter(day) &&
      (validUntil == null || !validUntil!.isBefore(day));

  static FormulaVersionView? tryParse(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final id = raw['id'];
    final version = _version(raw['version']);
    final name = _text(raw['nombre']);
    final status = NutritionStatus.fromCode(raw['status']);
    final rawComponents = raw['ingredientes'];
    if (!isDietIdentifier(id) ||
        version == null ||
        name == null ||
        status == null ||
        rawComponents is! List<Object?>) {
      return null;
    }
    final components = <FormulaComponentView>[];
    for (final item in rawComponents) {
      if (item is! Map<String, Object?>) return null;
      final ingredient = item['ingrediente_id'];
      final ingredientVersion = _version(item['version']);
      final fraction = readDietNumber(item['fraccion']);
      if (!isDietIdentifier(ingredient) ||
          ingredientVersion == null ||
          fraction == null) {
        return null;
      }
      components.add(
        FormulaComponentView(
          ingredientId: ingredient! as String,
          version: ingredientVersion,
          fraction: fraction,
          name: _text(item['nombre']),
        ),
      );
    }
    final profileId = raw['perfil_id'];
    final profileVersion = _version(raw['perfil_version']);
    // Se aportan o retiran juntos (DOC-002 §1.6.2.E).
    final hasProfile = isDietIdentifier(profileId) && profileVersion != null;
    return FormulaVersionView(
      id: id! as String,
      version: version,
      name: name,
      status: status,
      components: List.unmodifiable(components),
      base: _text(raw['base']) ?? 'TCO',
      profileId: hasProfile ? profileId! as String : null,
      profileVersion: hasProfile ? profileVersion : null,
      dailyKg: readDietNumber(raw['cantidad_diaria_kg']),
      validFrom: CalendarDate.tryParse(raw['vigencia_desde']),
      validUntil: CalendarDate.tryParse(raw['vigencia_hasta']),
      validatedAt: _text(raw['validated_at']),
      versionResourceId: isDietIdentifier(raw['version_resource_id'])
          ? raw['version_resource_id'] as String
          : null,
    );
  }
}

/// Resultado de una condición del perfil en una evaluación.
enum Compliance {
  pass('PASS', 'Cumple'),
  fail('FAIL', 'No cumple'),
  unknown('UNKNOWN', 'No evaluable');

  const Compliance(this.code, this.label);
  final String code;
  final String label;

  static Compliance? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

final class EvaluationLineView {
  const EvaluationLineView({
    required this.nutrientCode,
    required this.unit,
    required this.base,
    required this.compliance,
    this.value,
    this.min,
    this.max,
  });

  final String nutrientCode;
  final String unit;
  final String base;
  final Compliance compliance;
  final double? value;
  final double? min;
  final double? max;
}

/// Evaluación aritmética de una versión de fórmula contra una versión de
/// perfil (`EvaluacionFormula` de DOC-002). No es aprobación clínica.
final class FormulaEvaluationView {
  const FormulaEvaluationView({
    required this.id,
    required this.version,
    required this.formulaKey,
    required this.profileKey,
    required this.evaluable,
    required this.lines,
    required this.missingFields,
    this.ingredientCompliance = const {},
    this.costMxnPerKg,
  });

  final String id;
  final int version;
  final String formulaKey;
  final String profileKey;
  final bool evaluable;
  final List<EvaluationLineView> lines;
  final List<String> missingFields;
  final Map<String, bool> ingredientCompliance;
  final double? costMxnPerKg;

  /// Todas las condiciones del perfil [profile] están evaluadas y cumplen.
  /// `UNKNOWN` o una condición sin resultado impiden afirmarlo (6.3).
  bool coversAllLimitsOf(NutritionProfileView profile) {
    if (!evaluable || lines.isEmpty || missingFields.isNotEmpty) return false;
    if (lines.any((line) => line.compliance != Compliance.pass)) return false;
    if (!profile.restrictions.every(
      (item) => ingredientCompliance[item.ingredientId.toLowerCase()] == true,
    )) {
      return false;
    }
    for (final limit in profile.limits) {
      final covered = lines.any(
        (line) =>
            line.nutrientCode == limit.code &&
            line.unit == limit.unit &&
            line.base == limit.base,
      );
      if (!covered) return false;
    }
    return true;
  }

  /// Lee la respuesta de `POST R/formula-evaluations/` para la petición de
  /// [formula] contra [profile]. Las referencias que traiga deben coincidir.
  static FormulaEvaluationView? tryParse(
    Object? raw, {
    required FormulaVersionView formula,
    required NutritionProfileView profile,
  }) {
    if (raw is! Map<String, Object?>) return null;
    final id = raw['id'];
    final version = _version(raw['version']);
    final status = raw['status'];
    final rawLines = raw['results'];
    final rawMissing = raw['missing_fields'];
    if (!isDietIdentifier(id) ||
        version == null ||
        (status != 'EVALUABLE' && status != 'NOT_EVALUABLE') ||
        rawLines is! List<Object?> ||
        (rawMissing != null && rawMissing is! List<Object?>)) {
      return null;
    }
    bool sameRef(String idField, String versionField, String id, int v) {
      if (!raw.containsKey(idField) && !raw.containsKey(versionField)) {
        return true;
      }
      final rawId = raw[idField];
      return rawId is String &&
          rawId.toLowerCase() == id.toLowerCase() &&
          raw[versionField] == v;
    }

    if (!sameRef(
          'formula_id',
          'formula_version',
          formula.id,
          formula.version,
        ) ||
        !sameRef('perfil_id', 'perfil_version', profile.id, profile.version)) {
      return null;
    }
    final lines = <EvaluationLineView>[];
    for (final item in rawLines) {
      if (item is! Map<String, Object?>) return null;
      final code = _text(item['nutriente_codigo']);
      final unit = _text(item['unidad']);
      final base = _text(item['base']);
      final compliance = Compliance.fromCode(item['compliance']);
      if (code == null || unit == null || base == null || compliance == null) {
        return null;
      }
      lines.add(
        EvaluationLineView(
          nutrientCode: code,
          unit: unit,
          base: base,
          compliance: compliance,
          value: readDietNumber(item['valor']),
          min: readDietNumber(item['minimo']),
          max: readDietNumber(item['maximo']),
        ),
      );
    }
    final missing = <String>[
      for (final item in (rawMissing as List<Object?>?) ?? const <Object?>[])
        if (item is String) item,
    ];
    final rawRestrictions = raw['restricciones_ingredientes'];
    if (rawRestrictions != null && rawRestrictions is! List<Object?>) {
      return null;
    }
    final ingredientCompliance = <String, bool>{};
    for (final item in (rawRestrictions as List<Object?>?) ?? const []) {
      if (item is! Map<String, Object?> ||
          !isDietIdentifier(item['ingrediente_id']) ||
          item['resultado'] is! String) {
        return null;
      }
      final ingredient = (item['ingrediente_id']! as String).toLowerCase();
      if (ingredientCompliance.containsKey(ingredient)) return null;
      ingredientCompliance[ingredient] = item['resultado'] == 'MEETS';
    }
    return FormulaEvaluationView(
      id: id! as String,
      version: version,
      formulaKey: formula.key,
      profileKey: profile.key,
      evaluable: status == 'EVALUABLE',
      lines: List.unmodifiable(lines),
      missingFields: List.unmodifiable(missing),
      ingredientCompliance: Map.unmodifiable(ingredientCompliance),
      costMxnPerKg: readDietNumber(raw['cost_mxn_kg_tco']),
    );
  }
}

/// Estado de una asignación de dieta.
///
/// DOC-002 §1.6.8 admite el filtro `status?` y habla de «pendientes de
/// reevaluación», pero no enumera los códigos. Estos son una propuesta de
/// esta entrega (duda en `docs/MOB-033.md`); un código desconocido se
/// muestra como tal y, al revisar cruces de fechas, se trata como vigente
/// (lo conservador).
enum DietAssignmentStatus {
  active('ACTIVE', 'Vigente'),
  pendingReevaluation('PENDING_REEVALUATION', 'Pendiente de reevaluación'),
  ended('ENDED', 'Terminada'),
  unknown('', 'Estado no reconocido');

  const DietAssignmentStatus(this.code, this.label);
  final String code;
  final String label;

  static DietAssignmentStatus fromCode(Object? code) {
    for (final value in values) {
      if (value != unknown && value.code == code) return value;
    }
    return unknown;
  }
}

/// Una asignación de dieta de un animal (`AsignacionDieta` de DOC-003).
final class DietAssignmentView {
  const DietAssignmentView({
    required this.id,
    required this.version,
    required this.animalId,
    required this.formulaId,
    required this.formulaVersion,
    required this.dailyKg,
    required this.startDate,
    required this.status,
    this.endDate,
    this.reason,
  });

  final String id;
  final int version;
  final String animalId;
  final String formulaId;
  final int formulaVersion;
  final double dailyKg;
  final CalendarDate startDate;
  final CalendarDate? endDate;
  final DietAssignmentStatus status;
  final String? reason;

  String get formulaKey => versionKey(formulaId, formulaVersion);

  /// Se cruza con el periodo [start]–[end] (`end` nulo: sin fin).
  bool overlaps(CalendarDate start, CalendarDate? end) {
    final endsBeforeStart = endDate != null && endDate!.isBefore(start);
    final startsAfterEnd = end != null && startDate.isAfter(end);
    return !endsBeforeStart && !startsAfterEnd;
  }

  static DietAssignmentView? tryParse(Object? raw, {required String animalId}) {
    if (raw is! Map<String, Object?>) return null;
    final id = raw['id'];
    final version = _version(raw['version']);
    final formulaId = raw['formula_id'];
    final formulaVersion = _version(raw['formula_version']);
    final dailyKg = readDietNumber(raw['cantidad_diaria_kg']);
    final start = CalendarDate.tryParse(raw['fecha_inicio']);
    final rawAnimal = raw['animal_id'];
    if (!isDietIdentifier(id) ||
        version == null ||
        !isDietIdentifier(formulaId) ||
        formulaVersion == null ||
        dailyKg == null ||
        start == null ||
        (rawAnimal != null &&
            (rawAnimal is! String ||
                rawAnimal.toLowerCase() != animalId.toLowerCase()))) {
      return null;
    }
    final rawEnd = raw['fecha_fin'];
    final end = CalendarDate.tryParse(rawEnd);
    if (rawEnd != null && end == null) return null;
    return DietAssignmentView(
      id: id! as String,
      version: version,
      animalId: animalId,
      formulaId: formulaId! as String,
      formulaVersion: formulaVersion,
      dailyKg: dailyKg,
      startDate: start,
      endDate: end,
      status: DietAssignmentStatus.fromCode(raw['status']),
      reason: _text(raw['motivo']),
    );
  }
}

/// Mínimo y máximo de caracteres de un Motivo (DOC-002 §1.6.2).
const int dietReasonMin = 10;
const int dietReasonMax = 1000;

/// Problema del motivo escrito, o `null` si cumple.
String? dietReasonProblem(String text) {
  final value = text.trim();
  if (value.isEmpty) return 'Escribe el motivo.';
  if (value.length < dietReasonMin) {
    return 'El motivo debe tener al menos $dietReasonMin caracteres.';
  }
  if (value.length > dietReasonMax) {
    return 'El motivo no puede pasar de $dietReasonMax caracteres.';
  }
  return null;
}

/// Lee una `CantidadDecimal` escrita por la persona (número positivo con
/// hasta 6 decimales; admite coma decimal). `null` si no es válida.
double? parseDailyKg(String text) {
  final value = text.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d+(\.\d{1,6})?$').hasMatch(value)) return null;
  final parsed = double.tryParse(value);
  return parsed != null && parsed > 0 && parsed.isFinite ? parsed : null;
}

/// Número con hasta [decimals] decimales, sin ceros sobrantes, con punto.
String formatDietNumber(double value, {int decimals = 6}) {
  var text = value.toStringAsFixed(decimals);
  if (text.contains('.')) {
    text = text.replaceFirst(RegExp(r'0+$'), '');
    text = text.replaceFirst(RegExp(r'\.$'), '');
  }
  return text;
}

String _range(double? from, double? to, String unit) {
  if (from != null && to != null) {
    return '${formatDietNumber(from)}–${formatDietNumber(to)} $unit';
  }
  if (from != null) return 'desde ${formatDietNumber(from)} $unit';
  return 'hasta ${formatDietNumber(to!)} $unit';
}

/// Texto de un límite: «130–160», «desde 130» o «hasta 160».
String limitRangeLabel(double? min, double? max, String unit) =>
    min == null && max == null ? 'sin límite conocido' : _range(min, max, unit);

/// Texto de vigencia: «desde 2026-11-01 hasta 2027-01-31».
String validityLabel(CalendarDate? from, CalendarDate? until) {
  if (from == null) return 'Vigencia no entregada por el servidor';
  return until == null
      ? 'Desde $from, sin fecha de fin'
      : 'Del $from al $until';
}
