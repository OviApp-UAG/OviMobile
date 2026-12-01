/// «Sobre Operacion» de `POST sync/operations/` (DOC-002 §1.6.13).
///
/// Se arma siempre igual a partir de la fila congelada de la cola: mismo
/// `operation_id` y mismo contenido en cada envío (ADR-005, «un reintento
/// conserva identificador y datos»). Aquí no se genera ni se corrige nada.
library;

import '../storage/operation_queue.dart';

/// Campos de `capture_context` que el contrato nombra, y los únicos que
/// viajan. Los que la captura no pudo comprobar van como `null`; nunca se
/// inventan.
const List<String> captureContextFields = [
  'declared_at',
  'server_reference_at',
  'monotonic_elapsed_ms',
  'boot_context_id',
  'time_confidence',
];

/// Resultado de armar el sobre de una operación.
sealed class SyncEnvelope {
  const SyncEnvelope();
}

/// Sobre listo para enviarse.
final class SyncEnvelopeReady extends SyncEnvelope {
  const SyncEnvelopeReady(this.body);

  /// Cuerpo JSON de la entrega.
  final Map<String, Object?> body;
}

/// A la captura guardada le falta un campo obligatorio del sobre. No se
/// envía incompleta ni se rellena con un valor supuesto.
final class SyncEnvelopeIncomplete extends SyncEnvelope {
  const SyncEnvelopeIncomplete(this.missing);

  /// Nombres de contrato de los campos que faltan.
  final List<String> missing;
}

/// Arma el sobre de [operation] sin modificarla.
///
/// `supersedes_operation_id` (DOC-002 §1.6.1) solo viaja cuando la captura
/// corrige a otra. `fecha_efectiva` y `authorization_id` son obligatorios en
/// el contrato y la cola los guarda como opcionales: si faltan, el resultado
/// es [SyncEnvelopeIncomplete].
SyncEnvelope buildSyncEnvelope(QueuedOperation operation) {
  final effectiveDate = operation.effectiveDate;
  final authorization = operation.authorizationRef;
  final missing = [
    if (effectiveDate == null || effectiveDate.isEmpty) 'fecha_efectiva',
    if (authorization == null || authorization.isEmpty) 'authorization_id',
  ];
  if (missing.isNotEmpty) return SyncEnvelopeIncomplete(missing);

  final stored = operation.captureContext ?? const <String, Object?>{};
  final superseded = switch (operation.supersedesOperationId) {
    final String id when id.isNotEmpty => id,
    _ => null,
  };
  return SyncEnvelopeReady({
    'operation_id': operation.operationId,
    'device_id': operation.deviceId,
    'ranch_id': operation.ranchId,
    'kind': operation.kind,
    'resource_id': operation.resourceId,
    'base_version': operation.baseVersion,
    'fecha_efectiva': effectiveDate,
    'authorization_id': authorization,
    // Solo lo que el contrato enumera: «lo no enumerado o de solo lectura
    // se rechaza» (DOC-002 §1.6.1). Una clave local de más no viaja.
    'capture_context': {
      for (final field in captureContextFields) field: stored[field],
    },
    'payload': operation.payload,
    'supersedes_operation_id': ?superseded,
  });
}
