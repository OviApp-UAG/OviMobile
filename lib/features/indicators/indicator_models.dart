/// Modelos de consulta de indicadores (RF-10, API-044 y DOC-002 §1.6.10).
library;

final class RanchIndicator {
  const RanchIndicator({
    required this.code,
    required this.name,
    required this.cohort,
    required this.period,
    required this.cutoffDate,
    required this.formula,
    required this.numerator,
    required this.denominator,
    required this.value,
    required this.unit,
    required this.version,
    required this.isProvisional,
    required this.quality,
    required this.missingCount,
    required this.missingDetails,
    this.category,
    this.ranchId,
    this.snapshotId,
    this.snapshotVersion,
    this.explanation,
    this.definitionVersion,
  });

  final String code;
  final String name;
  final String? cohort;
  final String? period;
  final DateTime cutoffDate;
  final String formula;
  final num? numerator;
  final num denominator;
  final num? value;
  final String unit;
  final int version;
  final bool isProvisional;
  final String quality;
  final int missingCount;
  final List<String> missingDetails;
  final String? ranchId;
  final String? snapshotId;
  final int? snapshotVersion;
  final String? category;
  final String? explanation;
  final String? definitionVersion;

  bool get isEconomic {
    final normalized = '$code $name ${category ?? ''}'.toLowerCase();
    return const [
      'cash',
      'saldo_caja',
      'finance',
      'economic',
      'cost',
      'budget',
      'presup',
      'financial',
      'económico',
    ].any(normalized.contains);
  }

  bool get hasNoBase => denominator == 0;

  /// Lee un indicador publicado. Campos de contrato ausentes o incoherentes
  /// invalidan toda la respuesta, en vez de fabricar valores de presentación.
  static RanchIndicator? tryParse(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final code = _text(raw['codigo'] ?? raw['code']);
    final name = _text(raw['name'] ?? raw['nombre']);
    final cohort = _text(
      raw['cohort'] ?? raw['cohort_id'] ?? raw['cohorte_id'],
    );
    final periodRaw = raw['period'] ?? raw['periodo'];
    final period = switch (periodRaw) {
      Map<String, Object?> period => _periodText(period),
      _ => _text(periodRaw),
    };
    final cutoffRaw = raw['fecha_corte'] ?? raw['cutoff_date'];
    final formula = _text(raw['formula']);
    final numeratorRaw = raw['numerator'] ?? raw['numerador'];
    final numerator = _finiteNumber(numeratorRaw);
    final denominator = _finiteNumber(raw['denominator'] ?? raw['denominador']);
    final valueRaw = raw['value'] ?? raw['valor'];
    final value = _finiteNumber(valueRaw);
    final unit = _text(raw['unit'] ?? raw['unidad']);
    final version = raw['version'] ?? raw['calculation_version'];
    final state =
        (raw['period_status'] ?? raw['tracking_status'] ?? raw['status'])
            ?.toString()
            .toUpperCase();
    final quality = _text(raw['quality'] ?? raw['calidad']);
    final provisional =
        raw['is_provisional'] ??
        raw['provisional'] ??
        raw['tracking_open'] ??
        (state == 'OPEN' || state == 'IN_PROGRESS' || quality == 'PROVISIONAL');
    final coverage = raw['coverage'];
    final count =
        raw['missing_count'] ??
        (coverage is Map<String, Object?>
            ? coverage['missing_count'] ?? coverage['missing']
            : null);
    final coverageDetails =
        raw['missing_details'] ??
        (coverage is Map<String, Object?> ? coverage['missing_details'] : null);
    final missingRaw = coverageDetails ?? raw['faltantes'] ?? const <Object?>[];

    if (code == null ||
        name == null ||
        (cohort == null &&
            period == null &&
            periodRaw is! Map<String, Object?>) ||
        cutoffRaw is! String ||
        formula == null ||
        (numerator == null &&
            (numeratorRaw != null ||
                denominator != 0 ||
                !raw.containsKey('numerador'))) ||
        denominator == null ||
        (valueRaw != null && value == null) ||
        unit == null ||
        version is! int ||
        version < 1 ||
        provisional is! bool ||
        quality == null ||
        count is! int ||
        count < 0 ||
        missingRaw is! List<Object?>) {
      return null;
    }
    final cutoff = DateTime.tryParse(cutoffRaw);
    if (cutoff == null ||
        cutoffRaw.length < 10 ||
        (denominator == 0 && value != null) ||
        (denominator != 0 && value == null)) {
      return null;
    }
    final details = <String>[];
    for (final item in missingRaw) {
      final detail = item is String
          ? _optionalText(item)
          : item is Map<String, Object?>
          ? _optionalText(
              item['detail'] ??
                  item['message'] ??
                  item['reason'] ??
                  item['motivo'] ??
                  item['campo'] ??
                  item['field'],
            )
          : null;
      if (detail == null) return null;
      details.add(detail);
    }
    // El presupuesto puede listar faltantes de configuración, independientes de
    // la cobertura poblacional. Estos detalles se cuentan si exceden su total.
    if (details.length > count && coverageDetails != null) {
      return null;
    }
    final missingCount = details.length > count ? details.length : count;

    final ranchId = _optionalText(raw['ranch_id']);
    final snapshot = raw['snapshot'];
    final snapshotId = _optionalText(
      raw['snapshot_id'] ??
          (snapshot is Map<String, Object?> ? snapshot['id'] : null),
    );
    final snapshotVersion =
        raw['snapshot_version'] ??
        (snapshot is Map<String, Object?> ? snapshot['version'] : null);
    if (snapshotVersion != null &&
        (snapshotVersion is! int || snapshotVersion < 1)) {
      return null;
    }
    return RanchIndicator(
      code: code,
      name: name,
      cohort: cohort,
      period: period,
      cutoffDate: cutoff,
      formula: formula,
      numerator: numerator,
      denominator: denominator,
      value: value,
      unit: unit,
      version: version,
      isProvisional: provisional,
      quality: quality,
      missingCount: missingCount,
      missingDetails: List.unmodifiable(details),
      ranchId: ranchId,
      snapshotId: snapshotId,
      snapshotVersion: snapshotVersion as int?,
      category: _optionalText(raw['category'] ?? raw['tipo']),
      explanation: _text(raw['explanation']),
      definitionVersion: _text(raw['definition_version']),
    );
  }
}

String? _text(Object? raw) =>
    raw is String && raw.trim().isNotEmpty ? raw.trim() : null;

String? _optionalText(Object? raw) => raw == null ? null : _text(raw);

num? _finiteNumber(Object? raw) {
  if (raw is! num || !raw.isFinite) return null;
  return raw;
}

String? _periodText(Map<String, Object?> period) {
  final start = _text(period['fecha_desde']);
  final end = _text(period['fecha_hasta']);
  if (start == null && end == null) return null;
  if (start == null) return 'Hasta $end';
  return end == null ? 'Desde $start' : '$start/$end';
}
