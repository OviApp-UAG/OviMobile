/// Modelos de la ficha del animal (RF-05, RF-15, RF-20).
///
/// Códigos y formas de `CONTRATOS_API.md`: 1.6.2 «Progenitor» y «Códigos
/// iniciales», 1.6.2.D (Faltante, `estado_registro`, `etapa`, `condicion`),
/// 1.6.2.F (tipo de respuesta Animal) y «Estados de inventario».
library;

import 'animal_fields.dart';

/// Sexo del animal (enum exacto de 1.6.2; etiquetas de REGLAS 5.1).
enum AnimalSex {
  male('MALE', 'Macho'),
  female('FEMALE', 'Hembra'),
  undetermined('UNDETERMINED', 'No determinado');

  const AnimalSex(this.code, this.label);

  final String code;
  final String label;

  static AnimalSex? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Motivo de ingreso admitido por `POST R/animals/` (1.6.5). Nacimiento y
/// transferencia tienen sus propias rutas.
enum EntryReason {
  purchase('PURCHASE', 'Compra'),
  donation('DONATION', 'Donación'),
  regularization('REGULARIZATION', 'Regularización');

  const EntryReason(this.code, this.label);

  final String code;
  final String label;
}

/// Tipo de progenitor (1.6.2 «Progenitor»).
enum ParentType {
  internal('INTERNAL'),
  external('EXTERNAL'),
  presumed('PRESUMED'),
  unknown('UNKNOWN');

  const ParentType(this.code);

  final String code;

  static ParentType? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Grado de certeza de una filiación (1.6.2 «Progenitor»).
enum ParentCertainty {
  declared('DECLARED', 'Declarada'),
  documented('DOCUMENTED', 'Documentada'),
  geneticallyVerified('GENETICALLY_VERIFIED', 'Verificada genéticamente');

  const ParentCertainty(this.code, this.label);

  final String code;
  final String label;

  static ParentCertainty? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Calidad administrativa del registro (`estado_registro`, 1.6.2.D). La
/// calcula el servidor; no se edita.
enum RecordQuality {
  complete('COMPLETE', 'Completo'),
  provisional('PROVISIONAL', 'Provisional'),
  evidencePending('EVIDENCE_PENDING', 'Pendiente de evidencia'),
  underReview('UNDER_REVIEW', 'En revisión'),
  annulled('ANNULLED', 'Alta anulada');

  const RecordQuality(this.code, this.label);

  final String code;
  final String label;

  static RecordQuality? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Estado del inventario («Estados de inventario» de 1.6.2.F; REGLAS 5.3).
enum InventoryState {
  active('ACTIVE', 'Activo'),
  transferPending('TRANSFER_PENDING', 'Transferencia pendiente'),
  exited('EXITED', 'Salido por venta, transferencia o donación'),
  missing('MISSING', 'Extravío reportado'),
  dead('DEAD', 'Muerto'),
  slaughtered('SLAUGHTERED', 'Sacrificado'),
  annulled('ANNULLED', 'Alta anulada');

  const InventoryState(this.code, this.label);

  final String code;
  final String label;

  static InventoryState? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Etapa administrativa (`etapa`, 1.6.2.D; umbrales de REGLAS 5.3).
enum AnimalStage {
  suckling('SUCKLING', 'Lactante'),
  rearing('REARING', 'Recría'),
  young('YOUNG', 'Joven'),
  adult('ADULT', 'Adulto'),
  older('OLDER', 'Mayor');

  const AnimalStage(this.code, this.label);

  final String code;
  final String label;

  static AnimalStage? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Condición reproductiva (`condicion`, 1.6.2.D; dimensión gestación de
/// REGLAS 5.3).
enum ReproductiveCondition {
  noDiagnosis('NO_DIAGNOSIS', 'Sin diagnóstico'),
  exposed('EXPOSED', 'Expuesta, empadre registrado'),
  confirmed('CONFIRMED', 'Gestación confirmada'),
  endedByBirth('ENDED_BY_BIRTH', 'Gestación finalizada por parto'),
  endedByLoss('ENDED_BY_LOSS', 'Gestación finalizada por pérdida documentada');

  const ReproductiveCondition(this.code, this.label);

  final String code;
  final String label;

  static ReproductiveCondition? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Estado de un faltante, agregado por el servidor (1.6.2.D).
enum MissingFieldStatus {
  pending('PENDING'),
  resolved('RESOLVED');

  const MissingFieldStatus(this.code);

  final String code;

  static MissingFieldStatus? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// UUID versión 4 con variante estándar (1.6.2.B).
final RegExp uuidV4Pattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-'
  r'[0-9a-fA-F]{12}$',
);

bool isUuidV4(Object? value) =>
    value is String && uuidV4Pattern.hasMatch(value);

/// Código del tipo Codigo (1.6.2.B): de 1 a 64 caracteres, mayúsculas ASCII,
/// dígitos y guion bajo, empezando por letra.
final RegExp codePattern = RegExp(r'^[A-Z][A-Z0-9_]{0,63}$');

bool isCode(Object? value) => value is String && codePattern.hasMatch(value);

/// Instante RFC 3339 con zona obligatoria, de hasta 35 caracteres.
final RegExp _instantPattern = RegExp(
  r'^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])[Tt]'
  r'([01]\d|2[0-3]):[0-5]\d:([0-5]\d|60)(\.\d+)?'
  r'([Zz]|[+-]([01]\d|2[0-3]):[0-5]\d)$',
);

/// Lee un Instante; `null` si no tiene la forma del contrato.
DateTime? parseInstant(Object? value) {
  if (value is! String ||
      value.length > 35 ||
      !_instantPattern.hasMatch(value)) {
    return null;
  }
  return DateTime.tryParse(value);
}

const int _maxVersion = 2147483647;

/// Progenitor tal como viaja en el contrato.
final class ParentReference {
  const ParentReference({
    required this.type,
    required this.certainty,
    this.animalId,
    this.externalReferenceId,
    this.reason,
  });

  final ParentType type;
  final ParentCertainty certainty;

  /// Identidad interna del progenitor registrado. Nunca se muestra.
  final String? animalId;

  /// Referencia externa de genealogía. Nunca se muestra.
  final String? externalReferenceId;
  final String? reason;

  /// Lee un Progenitor y aplica las reglas por tipo de 1.6.2.D: INTERNAL
  /// exige `animal_id` y prohíbe referencia externa; EXTERNAL lo contrario;
  /// PRESUMED exige una de las dos; UNKNOWN prohíbe ambas, exige motivo y no
  /// admite certeza genética verificada.
  static ParentReference? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final type = ParentType.fromCode(json['tipo']);
    final certainty = ParentCertainty.fromCode(json['certeza']);
    final animalId = json['animal_id'];
    final externalId = json['referencia_externa_id'];
    final reason = json['motivo'];
    if (type == null || certainty == null) {
      return null;
    }
    if (animalId != null && !isUuidV4(animalId)) return null;
    if (externalId != null && !isUuidV4(externalId)) return null;
    if (reason != null && (reason is! String || reason.trim().isEmpty)) {
      return null;
    }
    final hasAnimal = animalId != null;
    final hasExternal = externalId != null;
    final valid = switch (type) {
      ParentType.internal => hasAnimal && !hasExternal,
      ParentType.external => hasExternal && !hasAnimal,
      ParentType.presumed => hasAnimal || hasExternal,
      ParentType.unknown =>
        !hasAnimal &&
            !hasExternal &&
            reason != null &&
            certainty != ParentCertainty.geneticallyVerified,
    };
    if (!valid) {
      return null;
    }
    return ParentReference(
      type: type,
      certainty: certainty,
      animalId: animalId as String?,
      externalReferenceId: externalId as String?,
      reason: reason as String?,
    );
  }
}

/// Faltante de la ficha (1.6.2.D) con los campos de solo lectura que agrega
/// el servidor.
final class MissingField {
  const MissingField({
    required this.field,
    required this.reason,
    required this.responsibleId,
    required this.status,
    required this.recordedAt,
    this.resolvedAt,
    this.resolutionReason,
  });

  /// Ruta pública del campo (ADR-002), por ejemplo `peso_actual_kg`.
  final String field;
  final String? reason;

  /// Persona responsable. Nunca se muestra.
  final String? responsibleId;
  final MissingFieldStatus status;
  final DateTime? recordedAt;
  final DateTime? resolvedAt;
  final String? resolutionReason;

  static MissingField? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final field = json['field'];
    final reason = json['motivo'];
    final responsible = json['responsable_id'];
    final status = MissingFieldStatus.fromCode(json['status']);
    final recordedAt = parseInstant(json['recorded_at']);
    final rawResolvedAt = json['resolved_at'];
    final resolutionReason = json['resolution_reason'];
    final derived =
        json.containsKey('faltante_id') &&
        json['faltante_id'] == null &&
        status == MissingFieldStatus.pending &&
        reason == null &&
        responsible == null &&
        json['recorded_at'] == null &&
        rawResolvedAt == null &&
        resolutionReason == null;
    if (field is! String ||
        field.isEmpty ||
        status == null ||
        !json.containsKey('resolved_at') ||
        !json.containsKey('resolution_reason') ||
        (!derived &&
            (reason is! String ||
                reason.trim().isEmpty ||
                !isUuidV4(responsible) ||
                recordedAt == null))) {
      return null;
    }
    final resolvedAt = rawResolvedAt == null
        ? null
        : parseInstant(rawResolvedAt);
    if (rawResolvedAt != null && resolvedAt == null) return null;
    if (resolutionReason != null && resolutionReason is! String) return null;
    return MissingField(
      field: field,
      reason: reason as String?,
      responsibleId: responsible as String?,
      status: status,
      recordedAt: recordedAt,
      resolvedAt: resolvedAt,
      resolutionReason: resolutionReason as String?,
    );
  }
}

/// Edad estimada de la respuesta (`edad_estimada`, 1.6.2.F): años y meses a
/// la fecha de estimación. No es una fecha de nacimiento.
final class EstimatedAge {
  const EstimatedAge({
    required this.years,
    required this.months,
    required this.estimatedOn,
  });

  final int years;
  final int months;
  final CalendarDate estimatedOn;

  static EstimatedAge? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final years = json['edad_anios'];
    final months = json['edad_meses'];
    final estimatedOn = CalendarDate.tryParse(json['fecha_estimacion']);
    if (years is! int ||
        years < 0 ||
        years > maxAgeYears ||
        months is! int ||
        months < 0 ||
        months > 11 ||
        estimatedOn == null) {
      return null;
    }
    return EstimatedAge(years: years, months: months, estimatedOn: estimatedOn);
  }
}

/// Animal tal como lo devuelve el servidor (tipo Animal de 1.6.2.F).
///
/// `estado_inventario`, `etapa`, `condicion` y `estado_registro` se guardan
/// como código: un código que esta versión no reconoce se muestra como «no
/// reconocido», nunca como un estado conocido (ADR-008). Los identificadores
/// internos (`id`, `corral_id`, `evidence_ids`, progenitores) nunca se
/// muestran.
final class AnimalRecord {
  const AnimalRecord({
    required this.id,
    required this.version,
    required this.folio,
    required this.sex,
    required this.breedCode,
    required this.colorCode,
    required this.entryDate,
    required this.inventoryCode,
    required this.conditionCode,
    required this.qualityCode,
    this.birthDate,
    this.estimatedAge,
    this.stageCode,
    this.missing = const [],
    this.corralId,
    this.evidenceIds = const [],
    this.mother,
    this.father,
    this.includesMother = false,
    this.includesFather = false,
    this.includesBirthDate = true,
    this.includesEstimatedAge = true,
    this.includesStage = true,
    this.includesCorral = true,
    this.includesEvidence = true,
  });

  final String id;
  final int version;

  /// Folio tal como lo guardó el servidor, con sus ceros y mayúsculas.
  final String folio;
  final AnimalSex sex;
  final String breedCode;
  final String colorCode;
  final CalendarDate? entryDate;
  final CalendarDate? birthDate;
  final EstimatedAge? estimatedAge;
  final String inventoryCode;

  /// `null` cuando el servidor no puede ubicar la etapa (por ejemplo, sin
  /// nacimiento ni estimación).
  final String? stageCode;
  final String conditionCode;
  final String qualityCode;
  final List<MissingField> missing;
  final String? corralId;
  final List<String> evidenceIds;
  final ParentReference? mother;
  final ParentReference? father;

  /// El servidor incluyó `madre`/`padre` en la respuesta (aunque sea
  /// `null`). Si no lo incluyó, la ficha no dice nada de ese progenitor.
  final bool includesMother;
  final bool includesFather;

  /// El servidor incluyó el campo (aunque sea `null`). Un campo ausente no
  /// está disponible con los permisos actuales (1.6.1, «Campos sin permiso
  /// se omiten»): la ficha no afirma que falte el dato.
  final bool includesBirthDate;
  final bool includesEstimatedAge;
  final bool includesStage;
  final bool includesCorral;
  final bool includesEvidence;

  /// Hay datos de nacimiento que el perfil actual no puede consultar.
  bool get birthInfoWithheld => !includesBirthDate || !includesEstimatedAge;

  RecordQuality? get quality => RecordQuality.fromCode(qualityCode);
  InventoryState? get inventory => InventoryState.fromCode(inventoryCode);
  AnimalStage? get stage => AnimalStage.fromCode(stageCode);
  ReproductiveCondition? get condition =>
      ReproductiveCondition.fromCode(conditionCode);

  /// Faltantes que siguen sin resolverse.
  List<MissingField> get pendingMissing => [
    for (final item in missing)
      if (item.status == MissingFieldStatus.pending) item,
  ];

  /// Hay evidencia pendiente (A-12): la calidad es «Pendiente de evidencia»,
  /// hay un faltante pendiente de `evidence_ids` o `evidence_ids` viene
  /// vacío. Una ficha provisional puede tener también evidencia pendiente
  /// (1.6.2.D). Es el único criterio de la ficha y de la lista.
  bool get evidencePending =>
      quality == RecordQuality.evidencePending ||
      (includesEvidence && evidenceIds.isEmpty) ||
      pendingMissing.any((item) => item.field == 'evidence_ids');

  /// Lee un Animal y devuelve `null` si no cumple el contrato:
  ///
  /// - BaseRecurso: `id` UUID v4, `version` de 1 a 2147483647,
  ///   `created_at`/`updated_at` Instante.
  /// - `folio` con el formato de 1.6.2.D; `sexo` del enum; `raza_codigo` y
  ///   `color_codigo` con forma de Codigo; `fecha_ingreso` Fecha.
  /// - `fecha_nacimiento` y `edad_estimada` anulables, nunca los dos con
  ///   valor (son alternativas excluyentes).
  /// - `estado_inventario`, `condicion` y `estado_registro` con forma de
  ///   Codigo; `etapa` Codigo o `null`.
  /// - `faltantes` lista de Faltante; `evidence_ids` lista de UUID sin
  ///   repetidos; `corral_id` UUID o `null`.
  /// - `etapa`, `fecha_nacimiento`, `edad_estimada` y `corral_id` pueden
  ///   faltar: los campos sin permiso se omiten (1.6.1). Ausente no es
  ///   `null`; se distingue con `includes…`.
  /// - `madre`/`padre`, si vienen, Progenitor válido o `null`.
  ///
  /// Tolera campos nuevos.
  static AnimalRecord? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final id = json['id'];
    // OviAPI's inventory projection sends dimensions rather than the full
    // contract representation. Fields it did not send stay unavailable.
    final projected = isUuidV4(json['ranch_id']) && json['edad'] is Map;
    final version = json['version'];
    final folio = json['folio'];
    final sex = AnimalSex.fromCode(json['sexo']);
    final breed = json['raza_codigo'];
    final color = json['color_codigo'];
    final entryDate = CalendarDate.tryParse(json['fecha_ingreso']);
    final inventory = json['estado_inventario'];
    final rawStage = json['etapa'];
    final stage = projected && rawStage is Map ? rawStage['etapa'] : rawStage;
    final condition = json['condicion'] ?? (projected ? 'NOT_AVAILABLE' : null);
    final quality = json['estado_registro'];
    if (!isUuidV4(id) ||
        version is! int ||
        version < 1 ||
        version > _maxVersion ||
        parseInstant(json['created_at']) == null ||
        ((!projected || json.containsKey('updated_at')) &&
            parseInstant(json['updated_at']) == null) ||
        folio is! String ||
        !folioPattern.hasMatch(folio) ||
        sex == null ||
        !isCode(breed) ||
        !isCode(color) ||
        ((!projected || json.containsKey('fecha_ingreso')) &&
            entryDate == null) ||
        !isCode(inventory) ||
        (stage != null && !isCode(stage)) ||
        !isCode(condition) ||
        !isCode(quality)) {
      return null;
    }

    final rawBirth = json['fecha_nacimiento'];
    final birthDate = rawBirth == null ? null : CalendarDate.tryParse(rawBirth);
    if (rawBirth != null && birthDate == null) return null;
    final rawEstimate = json['edad_estimada'];
    final estimate = rawEstimate == null
        ? null
        : EstimatedAge.tryParse(rawEstimate);
    if (rawEstimate != null && estimate == null) return null;
    if (birthDate != null && estimate != null) return null;

    final corral = json['corral_id'];
    if (corral != null && !isUuidV4(corral)) return null;

    final rawMissing =
        json['faltantes'] ??
        (projected && !json.containsKey('faltantes') ? const [] : null);
    if (rawMissing is! List<Object?>) return null;
    final missing = <MissingField>[];
    for (final item in rawMissing) {
      final parsed = MissingField.tryParse(item);
      if (parsed == null) return null;
      missing.add(parsed);
    }

    final rawEvidence =
        json['evidence_ids'] ??
        (projected && !json.containsKey('evidence_ids') ? const [] : null);
    if (rawEvidence is! List<Object?>) return null;
    final evidence = <String>[];
    for (final item in rawEvidence) {
      if (!isUuidV4(item)) return null;
      final value = (item as String).toLowerCase();
      if (evidence.contains(value)) return null;
      evidence.add(value);
    }

    ParentReference? readParent(String key) =>
        json[key] == null ? null : ParentReference.tryParse(json[key]);
    final mother = readParent('madre');
    final father = readParent('padre');
    if (json['madre'] != null && mother == null) return null;
    if (json['padre'] != null && father == null) return null;

    return AnimalRecord(
      id: id as String,
      version: version,
      folio: folio,
      sex: sex,
      breedCode: breed as String,
      colorCode: color as String,
      entryDate: entryDate,
      birthDate: birthDate,
      estimatedAge: estimate,
      inventoryCode: inventory as String,
      stageCode: stage as String?,
      conditionCode: condition as String,
      qualityCode: quality as String,
      missing: List.unmodifiable(missing),
      corralId: corral as String?,
      evidenceIds: List.unmodifiable(evidence),
      mother: mother,
      father: father,
      includesMother: json.containsKey('madre'),
      includesFather: json.containsKey('padre'),
      includesBirthDate: json.containsKey('fecha_nacimiento'),
      includesEstimatedAge: json.containsKey('edad_estimada'),
      includesStage: json.containsKey('etapa'),
      includesCorral: json.containsKey('corral_id'),
      includesEvidence: json.containsKey('evidence_ids'),
    );
  }
}

/// Nombre en español de una ruta de faltante. Una ruta que esta versión no
/// conoce se muestra tal cual: es un nombre público de campo, no una
/// identidad.
String missingFieldLabel(String field) => switch (field) {
  'sexo' => 'Sexo',
  'raza_codigo' => 'Raza',
  'color_codigo' => 'Color',
  'edad' ||
  'fecha_nacimiento' ||
  'edad_anios' ||
  'edad_meses' ||
  'fecha_estimacion' => 'Nacimiento o edad',
  'peso_actual_kg' || 'fecha_peso' => 'Peso actual',
  'madre' => 'Madre',
  'padre' => 'Padre',
  'evidence_ids' => 'Fotografía',
  _ => 'Dato «$field»',
};
