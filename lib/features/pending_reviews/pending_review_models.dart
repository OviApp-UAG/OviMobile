/// Modelos de «Pendientes del rancho» (MOB-018): posibles duplicados de
/// parto, destinos de evidencia y archivos.
///
/// - Posibles duplicados: `CONTRATOS_API.md` 1.6.6 (`duplicate-reviews`),
///   REGLAS 3.5 y ADR-005. DOC-002 solo dice que la lista entrega «capturas
///   sospechosas sin nuevas crías en inventario»; la forma de cada elemento
///   es la que publica API-027 (OviAPI #57), todavía sin integrar.
/// - Archivos: ADR-006 y 1.6.2.F (tipo Archivo). Los códigos de `purpose`
///   son los de API-020 (OviAPI #25): DOC-002 nombra los propósitos sin
///   enumerar sus códigos.
library;

import '../animals/animal_fields.dart';
import '../animals/animal_models.dart';

/// Concesión para consultar las fichas del rancho (1.6.1, `GET R/animals/`).
const String recordsViewPermission = 'animals.view';

/// Concesión de quien revisa posibles duplicados (1.6.1: «solo se concede a
/// revisores institucionales o dueños independientes para las acciones que
/// las reglas les permiten»; 1.6.6: «Dueño independiente o revisor
/// institucional»).
const String duplicateReviewPermission = 'corrections.review';

/// Concesión con la que se ofrece adjuntar la fotografía de una ficha.
///
/// DOC-002 dice «Captura/evidencia autorizada» sin nombrar la concesión. Se
/// usa la de captura de animales, que es la que API-020 exige para ese
/// propósito con su propio nombre (`animal.capture`).
const String fichaEvidencePermission = 'animals.create';

/// Concesión con la que se ofrece adjuntar la fotografía de un parto. Misma
/// salvedad que [fichaEvidencePermission]; API-020 la llama
/// `birth.attach_evidence`.
const String birthEvidencePermission = 'reproduction.capture';

/// Límites del tipo Motivo (1.6.2): 10 a 1,000 caracteres, sin espacios de
/// borde.
const int reasonMinLength = 10;
const int reasonMaxLength = 1000;

/// Valida un Motivo ya recortado; devuelve el mensaje de error o `null`.
/// La longitud se cuenta en caracteres Unicode, no en unidades UTF-16.
String? validateReason(String trimmed) {
  final length = trimmed.runes.length;
  if (length < reasonMinLength) {
    return 'Escribe el motivo con al menos $reasonMinLength caracteres.';
  }
  if (length > reasonMaxLength) {
    return 'El motivo no puede pasar de $reasonMaxLength caracteres.';
  }
  return null;
}

/// Estado público de una revisión de posible duplicado (filtro `status`).
enum DuplicateReviewStatus {
  underReview('UNDER_REVIEW'),
  linkedDuplicate('LINKED_DUPLICATE'),
  admittedDistinct('ADMITTED_DISTINCT');

  const DuplicateReviewStatus(this.code);

  final String code;

  static DuplicateReviewStatus? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Decisión de `POST R/duplicate-reviews/{id}/resolve/` (1.6.6).
enum DuplicateDecision {
  /// Era el mismo parto: los dos envíos quedan enlazados y la captura no se
  /// admite.
  linkDuplicate('LINK_DUPLICATE'),

  /// Eran hechos distintos: se admite el segundo.
  admitDistinct('ADMIT_DISTINCT');

  const DuplicateDecision(this.code);

  final String code;

  static DuplicateDecision? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Estado del acuse vigente de la captura (ADR-005).
enum CaptureReceiptStatus {
  confirmed('CONFIRMED'),
  evidencePending('EVIDENCE_PENDING'),
  underReview('UNDER_REVIEW'),
  conflict('CONFLICT'),
  rejected('REJECTED');

  const CaptureReceiptStatus(this.code);

  final String code;

  static CaptureReceiptStatus? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Cría declarada en un envío. En una captura en revisión es solo lo que se
/// declaró: **no es una ficha del inventario**.
final class ReviewOffspring {
  const ReviewOffspring({
    required this.folio,
    required this.sexCode,
    required this.conditionCode,
    required this.breedCode,
    required this.colorCode,
    required this.weightText,
  });

  /// Folio declarado o guardado; `null` si el servidor no lo entrega.
  final String? folio;
  final String? sexCode;

  /// `LIVE` o `STILLBORN`.
  final String? conditionCode;
  final String? breedCode;
  final String? colorCode;

  /// Peso al nacimiento tal como lo entrega el servidor, o `null`.
  final String? weightText;

  bool get stillborn => conditionCode == 'STILLBORN';

  static ReviewOffspring? tryParse(Object? json) {
    if (json is! Map<String, Object?>) return null;
    String? text(String key) {
      final value = json[key];
      return value is String && value.isNotEmpty ? value : null;
    }

    final weight = json['peso_nacimiento_kg'];
    return ReviewOffspring(
      folio: text('folio'),
      sexCode: text('sexo'),
      conditionCode: text('condicion_nacimiento'),
      breedCode: text('raza_codigo'),
      colorCode: text('color_codigo'),
      weightText: switch (weight) {
        final num value => value.toString(),
        final String value when value.isNotEmpty => value,
        _ => null,
      },
    );
  }
}

/// Un envío del parto: la captura que quedó en revisión o el primer envío
/// con el que coincide.
final class ReviewSubmission {
  const ReviewSubmission({
    required this.id,
    required this.version,
    required this.isBirth,
    required this.receivedAt,
    required this.effectiveDate,
    required this.effectiveInstant,
    required this.actorId,
    required this.offspring,
    required this.evidenceCount,
  });

  /// Identificador del parto guardado o de la captura conservada. Nunca se
  /// muestra.
  final String id;

  /// Versión del recurso; la del primer envío viaja como
  /// `first_resource_version` al resolver.
  final int version;

  /// `true` si es un parto guardado (sus crías sí están en el inventario);
  /// `false` si es una captura en revisión.
  final bool isBirth;

  /// Instante en que el servidor lo recibió.
  final DateTime receivedAt;

  /// Fecha efectiva declarada del parto.
  final CalendarDate? effectiveDate;

  /// Instante declarado del parto, si se capturó la hora.
  final DateTime? effectiveInstant;

  /// Quién lo capturó. Nunca se muestra; sirve para saber si fue la cuenta
  /// en sesión.
  final String? actorId;
  final List<ReviewOffspring> offspring;

  /// Fotografías que el envío declara.
  final int evidenceCount;

  int get liveCount => offspring.where((item) => !item.stillborn).length;
  int get stillbornCount => offspring.where((item) => item.stillborn).length;

  static ReviewSubmission? _tryParse(
    Map<String, Object?> json, {
    required String id,
    required int version,
    required DateTime receivedAt,
    required bool isBirth,
  }) {
    final rawOffspring = json['crias'];
    final rawEvidence = json['evidence_ids'];
    if (rawOffspring is! List<Object?> || rawEvidence is! List<Object?>) {
      return null;
    }
    final offspring = <ReviewOffspring>[];
    for (final item in rawOffspring) {
      final parsed = ReviewOffspring.tryParse(item);
      if (parsed == null) return null;
      offspring.add(parsed);
    }
    final rawInstant = json['instante_efectivo'];
    final instant = rawInstant == null ? null : parseInstant(rawInstant);
    if (rawInstant != null && instant == null) return null;
    final actor = json['actor_id'];
    return ReviewSubmission(
      id: id,
      version: version,
      isBirth: isBirth,
      receivedAt: receivedAt,
      effectiveDate: CalendarDate.tryParse(json['fecha_efectiva']),
      effectiveInstant: instant,
      actorId: actor is String && actor.isNotEmpty ? actor : null,
      offspring: List.unmodifiable(offspring),
      evidenceCount: rawEvidence.length,
    );
  }
}

/// Resolución registrada de una revisión.
final class DuplicateResolutionRecord {
  const DuplicateResolutionRecord({
    required this.decision,
    required this.reason,
    required this.resolvedAt,
  });

  final DuplicateDecision decision;
  final String reason;
  final DateTime resolvedAt;
}

/// Captura de parto que coincide con un envío anterior (REGLAS 3.5).
///
/// Mientras está en revisión sus crías no existen en el inventario: son una
/// propuesta. El primer envío se conserva tal cual.
final class DuplicateReview {
  const DuplicateReview({
    required this.id,
    required this.version,
    required this.status,
    required this.basisCode,
    required this.capture,
    required this.first,
    required this.captureStatusCode,
    required this.reviewReasonCode,
    required this.needsInstitutionalReview,
    required this.receiptStatus,
    required this.admittedBirthId,
    required this.resolution,
  });

  /// Identificador de la revisión. Nunca se muestra.
  final String id;

  /// Versión de la revisión; viaja como `base_version` al resolver.
  final int version;
  final DuplicateReviewStatus status;

  /// Base de la coincidencia: `PREGNANCY` (misma gestación) o `MOTHER_DATE`
  /// (misma madre y fecha efectiva).
  final String? basisCode;

  /// El segundo envío: la captura en revisión.
  final ReviewSubmission capture;

  /// El primer envío recibido, que se conserva.
  final ReviewSubmission first;

  /// Estado de la captura (`UNDER_REVIEW`, `CONFIRMED` o `REJECTED`).
  final String? captureStatusCode;

  /// `POSSIBLE_DUPLICATE` o `INSTITUTIONAL_REVIEW`.
  final String? reviewReasonCode;

  /// La captura necesita además la revisión de la asociación (3.2/3.3):
  /// admitirla como distinta no la incorpora al inventario.
  final bool needsInstitutionalReview;

  /// Estado del acuse vigente de la captura, si el servidor lo entrega.
  final CaptureReceiptStatus? receiptStatus;

  /// Parto guardado al admitir la captura, o `null`. Nunca se muestra; es el
  /// destino de la fotografía del parto.
  final String? admittedBirthId;
  final DuplicateResolutionRecord? resolution;

  bool get isOpen => status == DuplicateReviewStatus.underReview;

  /// La captura se admitió y a su parto le falta la fotografía.
  bool get admittedAwaitingEvidence =>
      admittedBirthId != null &&
      receiptStatus == CaptureReceiptStatus.evidencePending;

  /// Lee una revisión de API-027. Devuelve `null` si le falta algo de lo que
  /// la aplicación necesita para mostrarla o resolverla. Tolera campos
  /// nuevos y códigos que esta versión no conoce en lo que solo se muestra.
  static DuplicateReview? tryParse(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['id'];
    final version = _versionOf(json['version']);
    final status = DuplicateReviewStatus.fromCode(json['status']);
    final createdAt = parseInstant(json['created_at']);
    final rawCapture = json['captura'];
    final rawFirst = json['primer_envio'];
    if (!isUuidV4(id) ||
        version == null ||
        status == null ||
        createdAt == null ||
        rawCapture is! Map<String, Object?> ||
        rawFirst is! Map<String, Object?>) {
      return null;
    }

    // La captura es la propia revisión: comparte identidad, versión e
    // instante de registro.
    final capture = ReviewSubmission._tryParse(
      rawCapture,
      id: id as String,
      version: version,
      receivedAt: createdAt,
      isBirth: false,
    );
    final firstId = rawFirst['id'];
    final firstVersion = _versionOf(rawFirst['version']);
    final firstCreatedAt = parseInstant(rawFirst['created_at']);
    final firstKind = rawFirst['tipo'];
    if (capture == null ||
        !isUuidV4(firstId) ||
        firstVersion == null ||
        firstCreatedAt == null ||
        (firstKind != 'BIRTH' && firstKind != 'REVIEW')) {
      return null;
    }
    final first = ReviewSubmission._tryParse(
      rawFirst,
      id: firstId as String,
      version: firstVersion,
      receivedAt: firstCreatedAt,
      isBirth: firstKind == 'BIRTH',
    );
    if (first == null) return null;

    final rawReceipt = rawCapture['receipt'];
    CaptureReceiptStatus? receiptStatus;
    if (rawReceipt != null) {
      if (rawReceipt is! Map<String, Object?>) return null;
      receiptStatus = CaptureReceiptStatus.fromCode(rawReceipt['status']);
    }
    final admitted = rawCapture['parto_id'];
    if (admitted != null && !isUuidV4(admitted)) return null;

    DuplicateResolutionRecord? resolution;
    final rawResolution = json['resolucion'];
    if (rawResolution != null) {
      if (rawResolution is! Map<String, Object?>) return null;
      final decision = DuplicateDecision.fromCode(rawResolution['decision']);
      final reason = rawResolution['motivo'];
      final resolvedAt = parseInstant(rawResolution['resolved_at']);
      if (decision == null || reason is! String || resolvedAt == null) {
        return null;
      }
      resolution = DuplicateResolutionRecord(
        decision: decision,
        reason: reason,
        resolvedAt: resolvedAt,
      );
    }
    // Una revisión abierta no trae resolución y una resuelta sí.
    if ((status == DuplicateReviewStatus.underReview) != (resolution == null)) {
      return null;
    }

    String? code(Object? value) =>
        value is String && value.isNotEmpty ? value : null;
    return DuplicateReview(
      id: id,
      version: version,
      status: status,
      basisCode: code(json['coincidencia']),
      capture: capture,
      first: first,
      captureStatusCode: code(rawCapture['status']),
      reviewReasonCode: code(rawCapture['motivo_revision']),
      needsInstitutionalReview: rawCapture['revision_institucional'] == true,
      receiptStatus: receiptStatus,
      admittedBirthId: admitted as String?,
      resolution: resolution,
    );
  }

  static int? _versionOf(Object? value) =>
      value is int && value >= 1 && value <= 2147483647 ? value : null;
}

/// Propósito de un archivo de evidencia (`purpose` de `POST files/`).
enum EvidencePurpose {
  /// Fotografía del parto: sirve para todas sus crías (REGLAS 3.1).
  birth('BIRTH'),

  /// Fotografía de la ficha de un animal.
  animal('ANIMAL');

  const EvidencePurpose(this.code);

  final String code;

  static EvidencePurpose? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Advertencia de la fotografía de una ficha «Pendiente de evidencia».
const String birthEvidenceCaveat =
    'Si este animal nació en un parto registrado en OviApp, lo que le falta '
    'es la fotografía de ese parto. La fotografía de la ficha se guarda, '
    'pero puede no completar esa evidencia: después de enviarla verás cómo '
    'la marca el servidor.';

/// Registro ya guardado al que se le adjunta una fotografía (ADR-006: «el
/// registro y cada evidencia tienen identidades separadas»).
///
/// Adjuntar nunca crea un animal ni un parto: [resourceId] es el del
/// registro que ya existe.
final class EvidenceTarget {
  const EvidenceTarget({
    required this.ranchId,
    required this.resourceId,
    required this.purpose,
    required this.label,
    this.caveat,
  });

  /// Fotografía de la ficha [animal].
  factory EvidenceTarget.record({
    required String ranchId,
    required AnimalRecord animal,
  }) => EvidenceTarget(
    ranchId: ranchId,
    resourceId: animal.id,
    purpose: EvidencePurpose.animal,
    label: 'la ficha del folio ${animal.folio}',
    // La app no sabe si a la ficha le falta la fotografía del parto: el
    // tipo Animal no trae su parto. Se avisa antes de enviar.
    caveat: animal.quality == RecordQuality.evidencePending
        ? birthEvidenceCaveat
        : null,
  );

  /// Fotografía del parto [birthId], guardado al admitir una captura.
  factory EvidenceTarget.birth({
    required String ranchId,
    required String birthId,
    required String label,
  }) => EvidenceTarget(
    ranchId: ranchId,
    resourceId: birthId,
    purpose: EvidencePurpose.birth,
    label: label,
  );

  final String ranchId;

  /// Animal o parto. Nunca se muestra.
  final String resourceId;
  final EvidencePurpose purpose;

  /// Cómo se nombra el registro en pantalla, sin identificadores internos;
  /// por ejemplo «la ficha del folio A-12».
  final String label;

  /// Advertencia que se muestra antes de enviar, o `null`.
  final String? caveat;

  /// Concesión con la que se ofrece adjuntar a este destino.
  String get permission => switch (purpose) {
    EvidencePurpose.animal => fichaEvidencePermission,
    EvidencePurpose.birth => birthEvidencePermission,
  };
}

/// Tipo Archivo de 1.6.2.F.
final class ServerFile {
  const ServerFile({
    required this.id,
    required this.statusCode,
    required this.sizeBytes,
  });

  final String id;

  /// `UPLOADING`, `AVAILABLE` o `REJECTED`.
  final String statusCode;
  final int? sizeBytes;

  bool get isAvailable => statusCode == 'AVAILABLE';

  static ServerFile? tryParse(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['id'];
    final status = json['status'];
    final size = json['size_bytes'];
    if (!isUuidV4(id) || !isCode(status) || (size != null && size is! int)) {
      return null;
    }
    return ServerFile(
      id: id as String,
      statusCode: status as String,
      sizeBytes: size as int?,
    );
  }
}
