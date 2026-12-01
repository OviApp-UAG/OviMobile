/// Puerto de «Pendientes del rancho» (MOB-018): consultas, escrituras con
/// `operation_id` y sus resultados. Las pantallas y las pruebas dependen de
/// este puerto; la implementación contra OviAPI es `ApiPendingReviewService`.
library;

import '../../api/api_result.dart';
import '../../api/contract_reader.dart' show isOperationId;
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import '../animals/animal_models.dart';
import '../animals/animal_service.dart' show AnimalPagination;
import '../evidence/evidence_models.dart';
import 'pending_review_models.dart';

/// Tamaño de página de las listas de pendientes (ADR-003).
const int pendingPageSize = 25;

/// Consultas y escrituras de «Pendientes del rancho». No reintenta por su
/// cuenta y nunca lanza por fallos de comunicación.
abstract interface class PendingReviewService {
  /// Fichas del rancho con la calidad [quality], ordenadas por folio
  /// (`GET R/animals/?estado_registro=`).
  Future<PendingRecordsResult> listRecords({
    required String ranchId,
    required RecordQuality quality,
    int page = 1,
  });

  /// Ficha tal como la tiene hoy el servidor (`GET A/`). Se consulta después
  /// de adjuntar una fotografía: la calidad la calcula el servidor.
  Future<AnimalRecord?> refreshRecord({
    required String ranchId,
    required String animalId,
  });

  /// Capturas de parto que coinciden con un envío anterior
  /// (`GET R/duplicate-reviews/?status=`).
  Future<DuplicateReviewsResult> listDuplicateReviews({
    required String ranchId,
    required DuplicateReviewStatus status,
    int page = 1,
  });

  /// Si el rancho está afiliado (`affiliation` de `GET R/`).
  Future<RanchAffiliationResult> loadAffiliation({required String ranchId});

  /// Envía [write] una sola vez. [image] es obligatorio para una
  /// [EvidenceUpload] y debe ser exactamente el contenido cuya huella lleva.
  Future<ReviewWriteResult> send(
    ReviewWrite write, {
    ProcessedEvidenceImage? image,
  });

  /// Acuse de una operación (`GET sync/operations/{operation_id}/`).
  Future<ReceiptLookupResult> lookupReceipt(String operationId);
}

/// Página de fichas con una calidad.
sealed class PendingRecordsResult {
  const PendingRecordsResult();
}

final class PendingRecordsLoaded extends PendingRecordsResult {
  const PendingRecordsLoaded({required this.records, required this.pagination});

  final List<AnimalRecord> records;
  final AnimalPagination pagination;
}

final class PendingRecordsFailed extends PendingRecordsResult {
  const PendingRecordsFailed({required this.message, this.supportReference});

  final UserMessage message;
  final String? supportReference;
}

/// Página de posibles duplicados.
sealed class DuplicateReviewsResult {
  const DuplicateReviewsResult();
}

final class DuplicateReviewsLoaded extends DuplicateReviewsResult {
  const DuplicateReviewsLoaded({
    required this.reviews,
    required this.pagination,
  });

  final List<DuplicateReview> reviews;
  final AnimalPagination pagination;
}

/// El servidor no entrega la lista a esta cuenta (403): no es quien revisa
/// los posibles duplicados de este rancho. No es un error de la aplicación.
final class DuplicateReviewsWithheld extends DuplicateReviewsResult {
  const DuplicateReviewsWithheld({this.supportReference});

  final String? supportReference;
}

final class DuplicateReviewsFailed extends DuplicateReviewsResult {
  const DuplicateReviewsFailed({required this.message, this.supportReference});

  final UserMessage message;
  final String? supportReference;
}

/// Afiliación del rancho (1.6.2.F, tipo Rancho, `affiliation`).
sealed class RanchAffiliationResult {
  const RanchAffiliationResult();
}

final class RanchAffiliationLoaded extends RanchAffiliationResult {
  const RanchAffiliationLoaded({required this.statusCode});

  /// Código de la afiliación vigente, o `null` si el rancho es
  /// independiente.
  final String? statusCode;

  /// Mientras la afiliación está activa (o su salida sigue pendiente) rige
  /// la ruta institucional (REGLAS 3.4: «Mientras esté activa la
  /// afiliación»; 2.4).
  bool get institutional =>
      statusCode == 'ACTIVE' || statusCode == 'WITHDRAWAL_PENDING';
}

/// No se pudo saber si el rancho está afiliado.
final class RanchAffiliationUnknown extends RanchAffiliationResult {
  const RanchAffiliationUnknown();
}

/// Escritura en línea con `operation_id` (ADR-005). Su contenido se congela
/// al enviarla: un reintento conserva identificador y datos.
sealed class ReviewWrite {
  const ReviewWrite({
    required this.operationId,
    required this.ranchId,
    required this.label,
  });

  /// Identificador de la intención; todo reintento lo conserva.
  final String operationId;
  final String ranchId;

  /// Cómo se nombra el registro en los avisos, sin identificadores internos.
  final String label;

  /// Destino de la escritura. Mientras una no tenga resultado, no se inicia
  /// otra sobre el mismo destino.
  String get targetKey;

  /// Si el servidor responde que no la procesó (401 o 429) en su primer
  /// envío, se conserva para repetir el mismo envío.
  ///
  /// Una resolución se hace expresamente en línea (REGLAS 4.1) y no se
  /// guarda para después. Una fotografía sí: «las fotos pendientes
  /// permanecen en su cola hasta el acuse» (ADR-006).
  bool get keptWhenNotProcessed;

  Map<String, Object?> toJson();

  /// Lee una escritura guardada; `null` si no tiene la forma esperada.
  static ReviewWrite? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final operationId = json['operation_id'];
    final ranchId = json['ranch_id'];
    final label = json['label'];
    if (operationId is! String ||
        !isOperationId(operationId) ||
        ranchId is! String ||
        ranchId.isEmpty ||
        label is! String ||
        label.isEmpty) {
      return null;
    }
    switch (json['kind']) {
      case DuplicateResolution.kind:
        final reviewId = json['review_id'];
        final baseVersion = json['base_version'];
        final firstVersion = json['first_resource_version'];
        final decision = DuplicateDecision.fromCode(json['decision']);
        final reason = json['motivo'];
        if (reviewId is! String ||
            !isUuidV4(reviewId) ||
            baseVersion is! int ||
            baseVersion < 1 ||
            firstVersion is! int ||
            firstVersion < 1 ||
            decision == null ||
            reason is! String ||
            validateReason(reason) != null) {
          return null;
        }
        return DuplicateResolution(
          operationId: operationId,
          ranchId: ranchId,
          label: label,
          reviewId: reviewId,
          baseVersion: baseVersion,
          firstResourceVersion: firstVersion,
          decision: decision,
          reason: reason,
        );
      case EvidenceUpload.kind:
        final fileId = json['file_id'];
        final resourceId = json['resource_id'];
        final purpose = EvidencePurpose.fromCode(json['purpose']);
        final hash = json['sha256'];
        if (fileId is! String ||
            !isOperationId(fileId) ||
            resourceId is! String ||
            !isUuidV4(resourceId) ||
            purpose == null ||
            hash is! String ||
            !_sha256Pattern.hasMatch(hash)) {
          return null;
        }
        return EvidenceUpload(
          operationId: operationId,
          ranchId: ranchId,
          label: label,
          fileId: fileId,
          resourceId: resourceId,
          purpose: purpose,
          sha256: hash,
        );
    }
    return null;
  }
}

final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

/// Decisión sobre un posible duplicado
/// (`POST R/duplicate-reviews/{id}/resolve/`).
final class DuplicateResolution extends ReviewWrite {
  const DuplicateResolution({
    required super.operationId,
    required super.ranchId,
    required super.label,
    required this.reviewId,
    required this.baseVersion,
    required this.firstResourceVersion,
    required this.decision,
    required this.reason,
  });

  static const String kind = 'duplicate_resolution';

  final String reviewId;

  /// Versión de la revisión que la persona vio (1.6.1: toda transición de un
  /// recurso existente lleva `base_version`).
  final int baseVersion;

  /// Versión del primer envío que la persona vio (1.6.6).
  final int firstResourceVersion;
  final DuplicateDecision decision;

  /// Motivo, ya recortado, de 10 a 1,000 caracteres.
  final String reason;

  @override
  String get targetKey => 'dup\u0000$ranchId\u0000${reviewId.toLowerCase()}';

  @override
  bool get keptWhenNotProcessed => false;

  /// Cuerpo de la solicitud.
  Map<String, Object?> toBody() => {
    'operation_id': operationId,
    'base_version': baseVersion,
    'decision': decision.code,
    'first_resource_version': firstResourceVersion,
    'motivo': reason,
  };

  @override
  Map<String, Object?> toJson() => {
    'kind': kind,
    'operation_id': operationId,
    'ranch_id': ranchId,
    'label': label,
    'review_id': reviewId,
    'base_version': baseVersion,
    'first_resource_version': firstResourceVersion,
    'decision': decision.code,
    'motivo': reason,
  };
}

/// Carga de una fotografía a un registro que ya existe (`POST files/`,
/// ADR-006). El `file_id` se genera antes del primer envío y no cambia; otros
/// bytes exigen otro `file_id` y otra operación.
final class EvidenceUpload extends ReviewWrite {
  const EvidenceUpload({
    required super.operationId,
    required super.ranchId,
    required super.label,
    required this.fileId,
    required this.resourceId,
    required this.purpose,
    required this.sha256,
  });

  static const String kind = 'evidence_upload';

  final String fileId;
  final String resourceId;
  final EvidencePurpose purpose;

  /// Huella de los bytes ya procesados que se envían.
  final String sha256;

  @override
  String get targetKey =>
      'file\u0000$ranchId\u0000${resourceId.toLowerCase()}\u0000${purpose.code}';

  @override
  bool get keptWhenNotProcessed => true;

  /// Campos de texto del multipart, sin el archivo.
  Map<String, String> toFields() => {
    'file_id': fileId,
    'operation_id': operationId,
    'resource_id': resourceId,
    'purpose': purpose.code,
    'sha256': sha256,
  };

  @override
  Map<String, Object?> toJson() => {
    'kind': kind,
    'operation_id': operationId,
    'ranch_id': ranchId,
    'label': label,
    'file_id': fileId,
    'resource_id': resourceId,
    'purpose': purpose.code,
    'sha256': sha256,
  };
}

/// Destino de la fotografía de [target], igual al de una [EvidenceUpload]
/// sobre él.
String evidenceTargetKey(EvidenceTarget target) =>
    'file\u0000${target.ranchId}\u0000'
    '${target.resourceId.toLowerCase()}\u0000${target.purpose.code}';

/// Destino de la resolución de la revisión [reviewId].
String duplicateTargetKey(String ranchId, String reviewId) =>
    'dup\u0000$ranchId\u0000${reviewId.toLowerCase()}';

/// Resultado de una escritura.
sealed class ReviewWriteResult {
  const ReviewWriteResult();
}

/// La decisión quedó registrada.
final class ResolutionApplied extends ReviewWriteResult {
  const ResolutionApplied({this.review, this.confirmedByReceipt = false});

  /// Revisión resuelta que devolvió el servidor; `null` si el resultado se
  /// supo por el acuse, que no trae el recurso.
  final DuplicateReview? review;
  final bool confirmedByReceipt;
}

/// La fotografía quedó disponible en su registro.
final class EvidenceStored extends ReviewWriteResult {
  const EvidenceStored({this.file, this.confirmedByReceipt = false});

  final ServerFile? file;
  final bool confirmedByReceipt;
}

/// El servidor rechazó los datos (`400 VALIDATION_ERROR`).
final class ReviewWriteRejected extends ReviewWriteResult {
  const ReviewWriteRejected({
    required this.fieldErrors,
    required this.general,
    this.supportReference,
  });

  /// Mensaje por campo público (`motivo`, `decision`, `file`, `sha256`…).
  final Map<String, String> fieldErrors;

  /// Incidencias sin campo.
  final List<String> general;
  final String? supportReference;
}

/// Qué se sabe de una escritura que no se aplicó.
enum ReviewFailureKind {
  /// No salió del teléfono: no se pudo guardar la intención antes de enviar.
  notSent,

  /// No se sabe si el servidor la aplicó (sin conexión, tiempo agotado, 5xx
  /// o respuesta fuera de contrato).
  outcomeUnknown,

  /// El servidor dijo que no la procesó (401 o 429).
  notProcessed,

  /// El servidor la rechazó con un resultado conocido (403, 404, 409, 413,
  /// 415…).
  rejected,

  /// No se pudo consultar el acuse: la escritura se conserva y no se
  /// reenvía.
  resultUnavailable,

  /// El acuse dice que el servidor la conserva en revisión.
  underReview,

  /// El acuse registró un rechazo o un conflicto.
  settledByReceipt,

  /// El servidor no tiene constancia de la fotografía y el teléfono ya no
  /// conserva sus bytes: hay que elegirla otra vez.
  photoNeeded,
}

/// La escritura no se aplicó, o no se sabe.
final class ReviewWriteFailed extends ReviewWriteResult {
  const ReviewWriteFailed({
    required this.kind,
    required this.message,
    this.statusCode,
    this.code,
    this.acknowledged = false,
    this.supportReference,
  });

  final ReviewFailureKind kind;
  final UserMessage message;

  /// Estado HTTP de la respuesta, si la hubo.
  final int? statusCode;

  /// Código de ADR-002, si la respuesta fue un error normalizado.
  final String? code;

  /// La respuesta trae el acuse de esta operación: el resultado es durable
  /// aunque la escritura hubiera estado en duda.
  final bool acknowledged;
  final String? supportReference;
}

/// Traduce las incidencias de un `VALIDATION_ERROR` a mensajes por campo.
ReviewWriteRejected reviewRejectedFrom({
  required List<ApiErrorDetail> details,
  String? supportReference,
}) {
  final fields = <String, String>{};
  final general = <String>[];
  for (final detail in details) {
    final field = detail.field;
    if (field == null) {
      general.add(detail.message);
    } else {
      fields.putIfAbsent(field, () => detail.message);
    }
  }
  return ReviewWriteRejected(
    fieldErrors: Map.unmodifiable(fields),
    general: List.unmodifiable(general),
    supportReference: supportReference,
  );
}
