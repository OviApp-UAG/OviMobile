/// Modelos de los conflictos y rechazos de la cola local (MOB-023).
///
/// Un conflicto es una captura de la cola cuyo acuse quedó en `CONFLICT`
/// (409: versión, estado, folio o identidad). Un rechazo es una captura con
/// acuse `REJECTED` (400 de validación o 403 de autorización histórica).
/// Ninguno de los dos se reenvía igual: ADR-005, «no se reintentan
/// automáticamente validaciones, conflictos o denegaciones de permiso».
library;

import '../storage/operation_queue.dart';
import 'conflict_kinds.dart';

/// Cuenta y rancho a los que pertenece lo que se muestra.
typedef ConflictScopeKey = ({String accountId, String ranchId});

/// Por qué el servidor no aplicó la captura (ADR-002 y ADR-005).
enum ConflictCause {
  /// 409 `VERSION_CONFLICT`: la versión enviada ya no es la vigente.
  version,

  /// 409 `STATE_CONFLICT`: el estado actual impide la operación.
  state,

  /// 409 `ANIMAL_FOLIO_CONFLICT`: el folio ya está ocupado en el rancho.
  folio,

  /// 409 `IDEMPOTENCY_CONFLICT`: misma identidad con otro contenido.
  idempotency,

  /// Acuse `CONFLICT` con un código que esta versión no reconoce.
  otherConflict,

  /// Acuse `REJECTED` por validación (400).
  validation,

  /// Acuse `REJECTED` por falta de autorización al capturar (403).
  denied,

  /// Acuse `REJECTED` con un código que esta versión no reconoce.
  otherRejection;

  /// Indica si la captura fue rechazada (no es un conflicto).
  bool get isRejection =>
      this == validation || this == denied || this == otherRejection;
}

/// Clasifica una captura en conflicto o rechazada por el código que el
/// acuse conserva. Se decide por código, nunca por el texto del mensaje.
ConflictCause conflictCauseOf(OperationState state, String? errorCode) {
  if (state == OperationState.rejected) {
    return switch (errorCode) {
      'VALIDATION_ERROR' || 'INVALID_REQUEST' => ConflictCause.validation,
      'PERMISSION_DENIED' => ConflictCause.denied,
      _ => ConflictCause.otherRejection,
    };
  }
  return switch (errorCode) {
    'VERSION_CONFLICT' => ConflictCause.version,
    'STATE_CONFLICT' => ConflictCause.state,
    'ANIMAL_FOLIO_CONFLICT' => ConflictCause.folio,
    'IDEMPOTENCY_CONFLICT' => ConflictCause.idempotency,
    _ => ConflictCause.otherConflict,
  };
}

/// En qué quedó la captura que sustituye a una en conflicto.
enum ConflictFollowUpStatus {
  /// Guardada en este teléfono; todavía sin acuse del servidor.
  savedOnDevice,

  /// El servidor la recibió y la tiene en revisión.
  underReview,

  /// El servidor la aplicó y espera evidencia.
  evidencePending,

  /// El servidor la confirmó: el conflicto quedó resuelto con acuse.
  confirmed,

  /// Volvió a chocar. Es, a su vez, un conflicto por resolver.
  conflict,

  /// El servidor la rechazó. Es, a su vez, un rechazo por corregir.
  rejected,

  /// No se pudo comprobar en este teléfono si quedó guardada.
  inDoubt,
}

/// Captura que sustituye a otra (`supersedes_operation_id`).
final class ConflictFollowUp {
  const ConflictFollowUp({required this.status, this.operationId});

  final ConflictFollowUpStatus status;

  /// Identidad de la captura nueva; `null` mientras está en duda.
  final String? operationId;
}

/// Etapa visible de una captura en conflicto o rechazada.
enum ConflictStage {
  /// Nadie la ha atendido.
  open,

  /// No se sabe si la resolución quedó guardada; hay que comprobarlo antes
  /// de cualquier otra cosa.
  inDoubt,

  /// Hay una captura que la sustituye y todavía no tiene resultado final.
  onTheWay,

  /// La captura que la sustituía tampoco se aplicó; esa es ahora la que hay
  /// que atender.
  replaced,

  /// La captura que la sustituye fue confirmada por el servidor.
  resolved,
}

/// Una captura de la cola en conflicto o rechazada, lista para mostrarse.
final class ConflictRecord {
  const ConflictRecord({
    required this.scope,
    required this.operation,
    required this.cause,
    this.receipt,
    this.kind,
    this.followUp,
    this.attempt = 1,
  });

  /// Cuenta y rancho de la cola de la que se leyó.
  final ConflictScopeKey scope;

  /// La captura tal como se guardó. No cambia: resolver crea otra.
  final QueuedOperation operation;

  /// Acuse guardado con la captura, si lo hay.
  final OperationReceipt? receipt;
  final ConflictCause cause;

  /// Descripción del tipo de captura, o `null` si esta versión no lo conoce.
  final ConflictKind? kind;

  /// Captura que la sustituye, si existe.
  final ConflictFollowUp? followUp;

  /// Número de intento: 1 para la captura original, 2 para la que la
  /// sustituyó, y así sucesivamente.
  final int attempt;

  String get operationId => operation.operationId;

  ConflictStage get stage => switch (followUp?.status) {
    null => ConflictStage.open,
    ConflictFollowUpStatus.inDoubt => ConflictStage.inDoubt,
    ConflictFollowUpStatus.savedOnDevice ||
    ConflictFollowUpStatus.underReview ||
    ConflictFollowUpStatus.evidencePending => ConflictStage.onTheWay,
    ConflictFollowUpStatus.conflict ||
    ConflictFollowUpStatus.rejected => ConflictStage.replaced,
    ConflictFollowUpStatus.confirmed => ConflictStage.resolved,
  };

  /// Indica si todavía pide algo a la persona.
  bool get needsAttention =>
      stage == ConflictStage.open || stage == ConflictStage.inDoubt;
}
