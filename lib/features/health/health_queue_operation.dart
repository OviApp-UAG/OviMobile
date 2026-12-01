/// Captura de sanidad como operación de la cola local (ADR-005, «Cola
/// local», y `CONTRATOS_API.md` 1.6.13, «Sobre Operacion»).
///
/// Es la pieza lista para encolar: arma el [OperationCapture] que espera
/// `OperationQueue.prepare`. Todavía nadie la llama, porque la cola no
/// admite los tipos `TREATMENT_CREATE` y `TREATMENT_BATCH_CREATE` (su lista
/// de tipos, `lib/storage/draft_sections.dart`, es de otro módulo) y la
/// entrega de la cola es MOB-020. Ver `docs/MOB-025.md`, «Pendiente por
/// dependencias».
library;

import '../../storage/operation_queue.dart';
import 'health_models.dart';

/// Operación de la cola para [capture].
///
/// - `kind`: `TREATMENT_CREATE` o `TREATMENT_BATCH_CREATE`.
/// - `resource_id`: el animal en una aplicación individual («en altas de
///   eventos independientes, resource_id identifica el animal/contexto»);
///   `null` en un lote, cuyo contexto es el rancho del sobre.
/// - `base_version`: `null`, porque es un evento nuevo.
/// - `fecha_efectiva`: la misma del contenido (deben coincidir exactamente).
/// - `payload`: exactamente el contenido confirmado, sin actor ni rancho y
///   sin `operation_id`. El lote es una sola operación con sus miembros y
///   exclusiones: la unidad no se parte por animal.
///
/// [captureContext] es el `capture_context` obligatorio del sobre
/// (`declared_at`, `server_reference_at`, `monotonic_elapsed_ms`,
/// `boot_context_id` y `time_confidence`; lo no comprobable va en `null`).
/// Lo arma quien encola, con el reloj y la autorización de la sesión.
///
/// El `operation_id` lo asigna la cola al preparar la captura.
OperationCapture buildHealthOperationCapture(
  HealthCapture capture, {
  required String deviceId,
  required String authorizationRef,
  required Map<String, Object?> captureContext,
}) => OperationCapture(
  ranchId: capture.ranchId,
  deviceId: deviceId,
  kind: capture.kind.operationKind,
  resourceId: capture.animal?.id,
  effectiveDate: capture.effectiveDate.toWire(),
  authorizationRef: authorizationRef,
  captureContext: captureContext,
  payload: capture.toPayload(),
);
