/// Modelos de la afiliación institucional de un rancho (RF-02 y RF-03).
///
/// Siguen `CONTRATOS_API.md` 1.6.4 (`R/affiliations/`, `associations/`) y
/// REGLAS_DE_NEGOCIO 2.4 y 7.1. El contrato no enumera los campos de una
/// afiliación ni los códigos del catálogo `SECTION`; se leen los que entrega
/// API-013 (OviAPI) y se declaran en el README como pendientes de fijar.
library;

/// Estado de una afiliación (`affiliation_status` del contrato).
enum AffiliationStatus {
  pending('PENDING'),
  active('ACTIVE'),
  rejected('REJECTED'),
  withdrawalPending('WITHDRAWAL_PENDING'),
  ended('ENDED'),

  /// Código que esta versión no conoce. Nunca se trata como afiliación
  /// vigente: «la interfaz traduce etiquetas sin transformar un estado
  /// desconocido en uno activo» (`CONTRATOS_API.md` 1.6.2.F).
  unrecognized(null);

  const AffiliationStatus(this.code);

  /// Código del contrato, o `null` en [unrecognized].
  final String? code;

  static AffiliationStatus fromCode(String code) {
    for (final status in values) {
      if (status.code == code) {
        return status;
      }
    }
    return unrecognized;
  }

  /// El vínculo institucional está vigente: activo o con la salida en curso.
  /// Un rancho tiene a lo sumo una afiliación así (REGLAS_DE_NEGOCIO 2.4).
  bool get isLive => this == active || this == withdrawalPending;

  /// Etiqueta en español para la persona usuaria.
  String get label => switch (this) {
    pending => 'Solicitud pendiente',
    active => 'Afiliación activa',
    rejected => 'Solicitud no aceptada',
    withdrawalPending => 'Salida en curso',
    ended => 'Afiliación terminada',
    unrecognized => 'Estado que esta versión no reconoce',
  };
}

/// Sección del expediente que una afiliación comparte con la asociación
/// (catálogo `SECTION`).
///
/// REGLAS_DE_NEGOCIO 2.4: la afiliación concede «un expediente institucional
/// de identificación, inventario, nacimientos, filiación y trámites del
/// rancho»; la consulta clínica o de finanzas «se habilita solo cuando sea
/// necesaria, informada y concedida expresamente».
enum SharedSection {
  identification('IDENTIFICATION', 'Identificación del rancho'),
  inventory('INVENTORY', 'Inventario de animales'),
  births('BIRTHS', 'Nacimientos'),
  filiation('FILIATION', 'Filiación de los animales'),
  procedures('PROCEDURES', 'Trámites con la asociación'),
  health('HEALTH', 'Consulta clínica (sanidad)', optional: true),
  finance('FINANCE', 'Finanzas', optional: true);

  const SharedSection(this.code, this.label, {this.optional = false});

  final String code;

  /// Nombre en español para la persona usuaria.
  final String label;

  /// `true` si solo se comparte por concesión expresa de quien solicita.
  final bool optional;

  /// Secciones del expediente institucional: toda afiliación las comparte.
  static List<SharedSection> get institutional => [
    for (final section in values)
      if (!section.optional) section,
  ];

  /// Secciones que solo se comparten si la persona las concede.
  static List<SharedSection> get optionalSections => [
    for (final section in values)
      if (section.optional) section,
  ];

  static SharedSection? fromCode(String code) {
    for (final section in values) {
      if (section.code == code) {
        return section;
      }
    }
    return null;
  }
}

/// Etiqueta de una sección recibida del servidor. Un código que esta versión
/// no conoce no se oculta: se anuncia como no reconocido.
String sharedSectionLabel(String code) =>
    SharedSection.fromCode(code)?.label ??
    'Sección que esta versión no reconoce';

/// Asociación del directorio institucional mínimo (`GET associations/`).
final class AssociationSummary {
  const AssociationSummary({required this.id, required this.name});

  /// Identificador interno; no se muestra en la interfaz.
  final String id;

  /// Nombre visible (`nombre`).
  final String name;

  /// Lee un elemento del directorio. Devuelve `null` si no trae `id` con
  /// forma de UUID y `nombre` de texto no vacío. Tolera campos nuevos.
  static AssociationSummary? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final id = json['id'];
    final name = json['nombre'];
    if (id is! String ||
        !isUuid(id) ||
        name is! String ||
        name.trim().isEmpty) {
      return null;
    }
    return AssociationSummary(id: id.toLowerCase(), name: name.trim());
  }
}

/// Afiliación de un rancho con una asociación, vigente o histórica.
final class AffiliationRecord {
  AffiliationRecord({
    required this.id,
    required this.version,
    required this.associationId,
    required this.status,
    required this.statusCode,
    required Iterable<String> sharedSections,
    required this.requestedAt,
    this.termsVersion,
    this.activeFrom,
    this.withdrawalRequestedAt,
    this.withdrawalDueAt,
    this.endedAt,
  }) : sharedSections = List.unmodifiable(sharedSections);

  /// Identificador interno; no se muestra en la interfaz.
  final String id;

  /// Versión del recurso: es el `base_version` de una solicitud de baja.
  final int version;

  /// Asociación del vínculo. Su nombre se busca en el directorio.
  final String associationId;

  final AffiliationStatus status;

  /// Código tal como llegó, por si [status] es
  /// [AffiliationStatus.unrecognized].
  final String statusCode;

  /// Códigos de las secciones compartidas, en el orden recibido.
  final List<String> sharedSections;

  /// Versión de las condiciones aceptadas al solicitar, si se informa.
  final String? termsVersion;

  /// Cuándo se pidió la afiliación.
  final DateTime requestedAt;

  /// Desde cuándo está activa (fecha efectiva), o `null` si nunca lo estuvo.
  final DateTime? activeFrom;

  /// Cuándo se pidió la baja, o `null`.
  final DateTime? withdrawalRequestedAt;

  /// Fecha límite en que la salida surte efecto aunque la asociación no
  /// responda (5 días hábiles), o `null`. La calcula el servidor.
  final DateTime? withdrawalDueAt;

  /// Cuándo terminó el vínculo, o `null`.
  final DateTime? endedAt;

  /// Lee una afiliación. Devuelve `null` si no cumple la forma esperada:
  ///
  /// - `id` y `association_id` con forma de UUID; `version` entero de 1 a
  ///   2147483647; `status` de texto no vacío.
  /// - `shared_sections`: lista de textos no vacíos.
  /// - `requested_at`: instante RFC 3339 con zona.
  /// - `terms_version`, `active_from`, `withdrawal_requested_at`,
  ///   `withdrawal_due_at` y `ended_at`: ausentes, `null` o con su forma.
  ///
  /// Tolera campos nuevos. Un `status` desconocido no invalida el registro:
  /// se conserva como [AffiliationStatus.unrecognized].
  static AffiliationRecord? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final id = json['id'];
    final version = json['version'];
    final associationId = json['association_id'];
    final status = json['status'];
    final sections = json['shared_sections'];
    final terms = json['terms_version'];
    if (id is! String ||
        !isUuid(id) ||
        version is! int ||
        version < 1 ||
        version > maxResourceVersion ||
        associationId is! String ||
        !isUuid(associationId) ||
        status is! String ||
        status.isEmpty ||
        sections is! List<Object?> ||
        (terms != null && (terms is! String || terms.isEmpty))) {
      return null;
    }
    final codes = <String>[];
    for (final section in sections) {
      if (section is! String || section.isEmpty) {
        return null;
      }
      codes.add(section);
    }
    final requestedAt = _instant(json['requested_at']);
    final activeFrom = _optionalInstant(json, 'active_from');
    final withdrawalRequestedAt = _optionalInstant(
      json,
      'withdrawal_requested_at',
    );
    final withdrawalDueAt = _optionalInstant(json, 'withdrawal_due_at');
    final endedAt = _optionalInstant(json, 'ended_at');
    if (requestedAt == null ||
        activeFrom == _invalid ||
        withdrawalRequestedAt == _invalid ||
        withdrawalDueAt == _invalid ||
        endedAt == _invalid) {
      return null;
    }
    return AffiliationRecord(
      id: id.toLowerCase(),
      version: version,
      associationId: associationId.toLowerCase(),
      status: AffiliationStatus.fromCode(status),
      statusCode: status,
      sharedSections: codes,
      termsVersion: terms as String?,
      requestedAt: requestedAt,
      activeFrom: activeFrom,
      withdrawalRequestedAt: withdrawalRequestedAt,
      withdrawalDueAt: withdrawalDueAt,
      endedAt: endedAt,
    );
  }

  /// Marca de un instante presente pero mal formado.
  static final DateTime _invalid = DateTime.utc(0);

  static DateTime? _optionalInstant(Map<String, Object?> json, String field) {
    final value = json[field];
    if (value == null) {
      return null;
    }
    return _instant(value) ?? _invalid;
  }

  static DateTime? _instant(Object? value) {
    if (value is! String ||
        value.length > 35 ||
        !_instantForm.hasMatch(value)) {
      return null;
    }
    // `DateTime.tryParse` corre una fecha inexistente (31 de febrero) al mes
    // siguiente: se comprueba que el día exista en el calendario.
    final year = int.parse(value.substring(0, 4));
    final month = int.parse(value.substring(5, 7));
    final day = int.parse(value.substring(8, 10));
    final date = DateTime.utc(year, month, day);
    if (date.month != month || date.day != day) {
      return null;
    }
    return DateTime.tryParse(value)?.toUtc();
  }

  /// Instante RFC 3339 con zona obligatoria (tipo Instante del contrato).
  static final RegExp _instantForm = RegExp(
    r'^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])[Tt]'
    r'([01]\d|2[0-3]):[0-5]\d:[0-5]\d(\.\d+)?'
    r'([Zz]|[+-]([01]\d|2[0-3]):[0-5]\d)$',
  );
}

/// Entero de 32 bits con signo más grande: tope de `version`.
const int maxResourceVersion = 2147483647;

final RegExp _uuidForm = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{12}$',
);

/// Indica si [value] tiene forma de UUID. Solo con esa forma se usa un
/// identificador para armar una ruta.
bool isUuid(String value) => _uuidForm.hasMatch(value);

/// Campo de una escritura de afiliación, con su nombre en el contrato.
enum AffiliationField {
  association('association_id'),
  sections('shared_sections'),
  termsVersion('terms_version'),
  termsAccepted('terms_accepted'),
  reason('motivo');

  const AffiliationField(this.wireName);

  final String wireName;

  /// Campo al que se refiere `details[].field`. Una ruta dentro de una lista
  /// (`shared_sections[1]`) corresponde a su campo.
  static AffiliationField? fromWireName(String? name) {
    if (name == null) {
      return null;
    }
    final bracket = name.indexOf('[');
    final root = bracket < 0 ? name : name.substring(0, bracket);
    for (final field in values) {
      if (field.wireName == root) {
        return field;
      }
    }
    return null;
  }
}

/// Límites del `motivo` (tipo Motivo del contrato): 10 a 1,000 caracteres
/// Unicode, sin espacios de borde.
abstract final class ReasonLimits {
  static const int min = 10;
  static const int max = 1000;
}

/// Revisa un motivo ya recortado. Devuelve el mensaje del problema o `null`.
String? validateReason(String trimmed) {
  final length = trimmed.runes.length;
  if (length == 0) {
    return 'Escribe el motivo de la baja.';
  }
  if (length < ReasonLimits.min) {
    return 'El motivo debe tener al menos ${ReasonLimits.min} caracteres.';
  }
  if (length > ReasonLimits.max) {
    return 'El motivo no puede pasar de ${ReasonLimits.max} caracteres.';
  }
  return null;
}

/// Longitud máxima de `terms_version` (tipo VersionCatalogo).
const int termsVersionMaxLength = 32;

/// Devuelve [raw] recortado si sirve como versión de las condiciones (1 a 32
/// caracteres), o `null`.
String? normalizeTermsVersion(String? raw) {
  final value = raw?.trim() ?? '';
  return value.isEmpty || value.runes.length > termsVersionMaxLength
      ? null
      : value;
}

/// Contenido de una escritura de afiliación. Al empezar el envío queda
/// congelado: un reintento conserva identificador y datos (ADR-005).
sealed class AffiliationWriteDraft {
  const AffiliationWriteDraft();

  /// Nombre de la asociación, solo para mostrarlo. No se envía.
  String get associationName;

  /// Cuerpo JSON de la solicitud con su `operation_id`.
  Map<String, Object?> toJson({required String operationId});

  /// Representación para guardar la intención en el teléfono.
  Map<String, Object?> toStorage();

  /// Lee lo guardado por [toStorage]. Devuelve `null` si no tiene esa forma.
  static AffiliationWriteDraft? fromStorage(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    return switch (json['type']) {
      AffiliationRequestDraft._storageType => AffiliationRequestDraft._read(
        json,
      ),
      WithdrawalDraft._storageType => WithdrawalDraft._read(json),
      _ => null,
    };
  }
}

/// Solicitud de afiliación (`POST R/affiliations/`).
final class AffiliationRequestDraft extends AffiliationWriteDraft {
  AffiliationRequestDraft({
    required this.associationId,
    required this.associationName,
    required Iterable<SharedSection> optionalSections,
    required this.termsVersion,
  }) : optionalSections = Set.unmodifiable(
         optionalSections.where((section) => section.optional),
       );

  static const String _storageType = 'request';

  final String associationId;

  @override
  final String associationName;

  /// Secciones opcionales que la persona concedió expresamente.
  final Set<SharedSection> optionalSections;

  /// Versión de las condiciones que se presentaron y aceptaron.
  final String termsVersion;

  /// Todo lo que se comparte: el expediente institucional y, si se
  /// concedieron, las secciones opcionales. Es exactamente lo que se muestra
  /// antes de enviar y lo que viaja en `shared_sections`.
  List<SharedSection> get sharedSections => [
    for (final section in SharedSection.values)
      if (!section.optional || optionalSections.contains(section)) section,
  ];

  @override
  Map<String, Object?> toJson({required String operationId}) => {
    'operation_id': operationId,
    'association_id': associationId,
    'shared_sections': [for (final section in sharedSections) section.code],
    'terms_version': termsVersion,
    // Solo se arma este cuerpo después de que la persona aceptó.
    'terms_accepted': true,
  };

  @override
  Map<String, Object?> toStorage() => {
    'type': _storageType,
    'association_id': associationId,
    'association_name': associationName,
    'optional_sections': [
      for (final section in SharedSection.optionalSections)
        if (optionalSections.contains(section)) section.code,
    ],
    'terms_version': termsVersion,
  };

  static AffiliationRequestDraft? _read(Map<String, Object?> json) {
    final associationId = json['association_id'];
    final associationName = json['association_name'];
    final optional = json['optional_sections'];
    final terms = json['terms_version'];
    if (associationId is! String ||
        !isUuid(associationId) ||
        associationName is! String ||
        optional is! List<Object?> ||
        terms is! String ||
        normalizeTermsVersion(terms) != terms) {
      return null;
    }
    final sections = <SharedSection>[];
    for (final code in optional) {
      final section = code is String ? SharedSection.fromCode(code) : null;
      if (section == null || !section.optional) {
        return null;
      }
      sections.add(section);
    }
    return AffiliationRequestDraft(
      associationId: associationId,
      associationName: associationName,
      optionalSections: sections,
      termsVersion: terms,
    );
  }
}

/// Solicitud de baja (`POST R/affiliations/{id}/withdraw/`).
final class WithdrawalDraft extends AffiliationWriteDraft {
  const WithdrawalDraft({
    required this.affiliationId,
    required this.baseVersion,
    required this.reason,
    required this.associationName,
  });

  static const String _storageType = 'withdrawal';

  /// Afiliación de la que se pide la baja.
  final String affiliationId;

  /// Versión de la afiliación que la persona vio al pedirla.
  final int baseVersion;

  /// Motivo ya recortado y validado con [validateReason].
  final String reason;

  @override
  final String associationName;

  @override
  Map<String, Object?> toJson({required String operationId}) => {
    'operation_id': operationId,
    'base_version': baseVersion,
    'motivo': reason,
  };

  @override
  Map<String, Object?> toStorage() => {
    'type': _storageType,
    'affiliation_id': affiliationId,
    'base_version': baseVersion,
    'reason': reason,
    'association_name': associationName,
  };

  static WithdrawalDraft? _read(Map<String, Object?> json) {
    final affiliationId = json['affiliation_id'];
    final baseVersion = json['base_version'];
    final reason = json['reason'];
    final associationName = json['association_name'];
    if (affiliationId is! String ||
        !isUuid(affiliationId) ||
        baseVersion is! int ||
        baseVersion < 1 ||
        baseVersion > maxResourceVersion ||
        reason is! String ||
        reason != reason.trim() ||
        validateReason(reason) != null ||
        associationName is! String) {
      return null;
    }
    return WithdrawalDraft(
      affiliationId: affiliationId,
      baseVersion: baseVersion,
      reason: reason,
      associationName: associationName,
    );
  }
}

const List<String> _months = [
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre',
];

/// Desfase de la hora del centro de México respecto de UTC. Desde 2022 esa
/// zona (America/Mexico_City) no cambia de horario en el año.
const Duration centralMexicoOffset = Duration(hours: -6);

/// Aclaración que acompaña a las fechas de la afiliación.
const String affiliationTimeZoneNote =
    'Las fechas y horas se muestran en la hora del centro de México.';

/// Escribe un instante como fecha y hora del centro de México, por ejemplo
/// «5 de diciembre de 2026, 00:00 h».
///
/// Los plazos institucionales (como los 5 días hábiles de la baja) se
/// cuentan en America/Mexico_City; por eso no se usa la zona del teléfono.
String formatAffiliationInstant(DateTime instant) {
  final local = instant.toUtc().add(centralMexicoOffset);
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '${local.day} de ${_months[local.month - 1]} de ${local.year}, '
      '$hour:$minute h';
}
