/// Qué resolución se permite a quién (MOB-023).
///
/// Es una función pura para que la regla se lea y se cambie en un solo
/// lugar. Sus fuentes:
///
/// - ADR-005, «Versiones y conflictos»: ante 409 `VERSION_CONFLICT`, «el
///   usuario autorizado consulta la versión vigente, revisa y confirma una
///   operación nueva con versión actual; eventos protegidos conservan su
///   ruta institucional o profesional». Es la única resolución que el
///   contrato define para hacerse desde el teléfono.
/// - Reglas 4.4: «Resuelve el dueño con permiso, salvo eventos que requieren
///   asociación o valoración veterinaria».
/// - ADR-002: `STATE_CONFLICT` se revisa «sin repetirla automáticamente»;
///   `IDEMPOTENCY_CONFLICT` conserva el primer resultado.
/// - DOC-003 §1.7.16: un conflicto o rechazo se corrige con «otra intención
///   autorizada», en una operación nueva enlazada.
///
/// Lo que el contrato no define no se ofrece: no hay «conservar el valor
/// vigente» (ninguna operación lo registraría con acuse) ni «el último
/// gana».
library;

import 'conflict_current.dart';
import 'conflict_kinds.dart';
import 'conflict_models.dart';

/// Persona que mira el conflicto, según el vínculo que entregó el servidor.
typedef ConflictActor = ({
  String accountId,
  String ranchId,

  /// Perfil del vínculo activo (`profile`), por ejemplo `OWNER`.
  String profile,

  /// Concesiones efectivas del vínculo activo (`permissions`).
  Set<String> permissions,
});

/// Por qué no se ofrece confirmar la captura sobre la versión vigente.
enum ConflictBlock {
  /// Nada lo impide.
  none,

  /// Ya hay una captura que sustituye a esta.
  alreadyAnswered,

  /// No se sabe si la resolución anterior quedó guardada.
  resolutionInDoubt,

  /// El servidor la rechazó: hay que corregir los datos, no reenviarla.
  rejection,

  /// El estado actual del registro impide la operación.
  stateConflict,

  /// El folio ya está ocupado: hay que elegir otro.
  folioConflict,

  /// El servidor ya tenía otra captura con la misma identidad.
  idempotency,

  /// El servidor dio un motivo que esta versión no reconoce.
  unknownCause,

  /// Esta versión no conoce el tipo de captura.
  unknownKind,

  /// La captura no editaba una versión concreta de un registro.
  notVersioned,

  /// Dato protegido: lo resuelve la ruta institucional.
  protectedAssociation,

  /// Requiere valoración veterinaria.
  protectedVeterinary,

  /// Solo el dueño del rancho resuelve este conflicto.
  notOwner,

  /// Falta la concesión de captura de este tipo de registro.
  missingGrant,

  /// Todavía no se consulta el valor vigente.
  currentNotLoaded,

  /// La persona ya no puede consultar el registro.
  currentNotVisible,

  /// No se pudo consultar el valor vigente en este momento.
  currentUnavailable,

  /// La autorización de este teléfono no permite guardar capturas de este
  /// tipo. Lo decide la cola al guardar, no esta función.
  captureNotAllowedHere,

  /// La captura es de otra cuenta o de otro rancho que el activo.
  outOfScope,
}

/// Lo que se puede hacer con una captura en conflicto o rechazada.
final class ConflictOptions {
  const ConflictOptions({
    required this.block,
    required this.canCorrect,
    this.route,
  });

  /// Por qué no se ofrece confirmar sobre la versión vigente, o
  /// [ConflictBlock.none] si sí se ofrece.
  final ConflictBlock block;

  /// Indica si se ofrece «Corregir y volver a capturar». Solo cuando el
  /// módulo de captura registró su formulario.
  final bool canCorrect;

  /// Ruta de resolución del tipo de captura, si se conoce.
  final ConflictRoute? route;

  /// Confirmar la misma captura como operación nueva, con la versión
  /// vigente como base (ADR-005).
  bool get canConfirmOnCurrentVersion => block == ConflictBlock.none;
}

/// Perfil que el contrato nombra como dueño.
const String ownerProfile = 'OWNER';

/// Decide qué se ofrece a [actor] para [record].
///
/// [current] es el resultado de consultar el valor vigente, o `null` si
/// todavía no se consulta. Sin haberlo visto no se confirma nada: ADR-002,
/// «se consulta la versión actual y se pide revisar antes de reenviar».
ConflictOptions conflictOptions({
  required ConflictRecord record,
  required ConflictActor actor,
  ConflictCurrent? current,
}) {
  final kind = record.kind;
  final allowedHere =
      kind != null &&
      kind.route == ConflictRoute.owner &&
      actor.profile == ownerProfile &&
      actor.permissions.contains(kind.captureGrant);
  final canCorrect =
      allowedHere &&
      kind.correction != null &&
      record.followUp == null &&
      record.cause != ConflictCause.idempotency &&
      record.cause != ConflictCause.denied;

  ConflictOptions blocked(ConflictBlock block) =>
      ConflictOptions(block: block, canCorrect: canCorrect, route: kind?.route);

  if (record.stage == ConflictStage.inDoubt) {
    return blocked(ConflictBlock.resolutionInDoubt);
  }
  if (record.followUp != null) return blocked(ConflictBlock.alreadyAnswered);

  switch (record.cause) {
    case ConflictCause.validation:
    case ConflictCause.denied:
    case ConflictCause.otherRejection:
      return blocked(ConflictBlock.rejection);
    case ConflictCause.state:
      return blocked(ConflictBlock.stateConflict);
    case ConflictCause.folio:
      return blocked(ConflictBlock.folioConflict);
    case ConflictCause.idempotency:
      return blocked(ConflictBlock.idempotency);
    case ConflictCause.otherConflict:
      return blocked(ConflictBlock.unknownCause);
    case ConflictCause.version:
      break;
  }

  if (kind == null) return blocked(ConflictBlock.unknownKind);
  if (record.operation.resourceId == null ||
      record.operation.baseVersion == null) {
    return blocked(ConflictBlock.notVersioned);
  }
  switch (kind.route) {
    case ConflictRoute.association:
      return blocked(ConflictBlock.protectedAssociation);
    case ConflictRoute.veterinary:
      return blocked(ConflictBlock.protectedVeterinary);
    case ConflictRoute.owner:
      break;
  }
  if (actor.profile != ownerProfile) return blocked(ConflictBlock.notOwner);
  if (!actor.permissions.contains(kind.captureGrant)) {
    return blocked(ConflictBlock.missingGrant);
  }
  return switch (current) {
    null => blocked(ConflictBlock.currentNotLoaded),
    ConflictCurrentNotApplicable() => blocked(ConflictBlock.notVersioned),
    ConflictCurrentNotVisible() => blocked(ConflictBlock.currentNotVisible),
    ConflictCurrentUnavailable() => blocked(ConflictBlock.currentUnavailable),
    ConflictCurrentFound() => blocked(ConflictBlock.none),
  };
}
