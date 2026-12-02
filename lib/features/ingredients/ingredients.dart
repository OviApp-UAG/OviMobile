/// Ingredientes, análisis y precios de alimentación (MOB-031; RF-09, 6.3).
///
/// - Precio fresco (MXN/kg tal como se suministra), materia seca, análisis
///   con unidad/base/fuente y vigencia van en secciones separadas.
/// - Lo que falta se envía como `null` y se muestra «Desconocido»; nunca se
///   convierte a cero.
/// - `nutrition.manage` crea borradores y versiones; validar el análisis es
///   de un profesional con `nutrition.validate`. Una versión validada no se
///   edita: se crea la siguiente.
library;

const nutritionManagePermission = 'nutrition.manage';
const nutritionValidatePermission = 'nutrition.validate';

const nutrientUnits = ['g/kg', 'MJ/kg', '%', 'mg/kg'];
const nutrientBases = [('DM', 'Materia seca'), ('TCO', 'Tal como se ofrece')];

enum IngredientStatus {
  draft('Borrador'),
  validated('Validado'),
  inactive('Inactivo');

  const IngredientStatus(this.label);
  final String label;

  static IngredientStatus fromCode(String code) => switch (code) {
    'VALIDATED' => validated,
    'INACTIVE' => inactive,
    _ => draft,
  };
}

final class NutrientValue {
  const NutrientValue({
    required this.code,
    required this.value,
    required this.unit,
    required this.base,
  });

  final String code;
  final double value;
  final String unit;
  final String base;

  Map<String, Object?> toJson() => {
    'nutriente_codigo': code,
    'valor': value,
    'unidad': unit,
    'base': base,
  };
}

/// Una versión tal como la devuelve `GET R/ingredients/`.
final class IngredientVersion {
  const IngredientVersion({
    required this.id,
    required this.version,
    required this.name,
    required this.purchaseUnit,
    required this.kgPerUnit,
    required this.sourceDate,
    required this.source,
    required this.status,
    this.priceMxnKg,
    this.dryMatter,
    this.analysis,
    this.validatedBy,
  });

  final String id;
  final int version;
  final String name;
  final String purchaseUnit;
  final double kgPerUnit;
  final DateTime sourceDate;
  final String source;
  final IngredientStatus status;
  final double? priceMxnKg;
  final double? dryMatter;

  /// `null`: sin análisis. Una lista vacía tampoco significa composición cero.
  final List<NutrientValue>? analysis;
  final String? validatedBy;

  bool get canBeValidated =>
      status == IngredientStatus.draft &&
      dryMatter != null &&
      (analysis?.isNotEmpty ?? false);
}

/// Lo que se manda al crear o versionar (`POST R/ingredients/...`).
final class IngredientDraft {
  const IngredientDraft({
    required this.name,
    required this.purchaseUnit,
    required this.kgPerUnit,
    required this.sourceDate,
    required this.source,
    this.priceMxnKg,
    this.dryMatter,
    this.analysis,
    this.reason,
  });

  final String name;
  final String purchaseUnit;
  final double kgPerUnit;
  final DateTime sourceDate;
  final String source;
  final double? priceMxnKg;
  final double? dryMatter;
  final List<NutrientValue>? analysis;

  /// Solo al crear una versión nueva.
  final String? reason;

  Map<String, Object?> toJson() => {
    'nombre': name,
    'unidad_compra': purchaseUnit,
    'kg_por_unidad': kgPerUnit,
    'precio_mxn_kg_tco': priceMxnKg,
    'fraccion_ms': dryMatter,
    'analisis': analysis?.map((n) => n.toJson()).toList(),
    'fecha_fuente': formatDay(sourceDate),
    'fuente': source,
    'motivo': ?reason,
  };
}

/// Número con coma o punto; vacío es `null` (desconocido), no cero.
double? parseOptional(String text) {
  final clean = text.trim().replaceAll(',', '.');
  if (clean.isEmpty) return null;
  return double.tryParse(clean);
}

String unknownOr(double? value, String Function(double v) format) =>
    value == null ? 'Desconocido' : format(value);

String formatDay(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String shortDay(DateTime d) => '${d.day}/${d.month}/${d.year}';
