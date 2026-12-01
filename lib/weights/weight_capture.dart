import '../storage/operation_queue.dart';
import 'weight_rules.dart';

/// Datos que la persona confirma al registrar un peso.
final class WeightDraft {
  const WeightDraft({
    required this.animalId,
    required this.date,
    required this.kg,
    required this.responsibleId,
    this.milestone,
  });

  final String animalId;
  final DateTime date;
  final double kg;
  final String responsibleId;
  final WeightMilestone? milestone;
}

/// Convierte el peso en una captura `WEIGHT_CREATE` de la cola (ADR-005).
///
/// Es una alta de evento independiente: `resource_id` es el animal y
/// `base_version` es nulo. La fecha efectiva va igual en el sobre y en el
/// contenido. El `operation_id` lo asigna la cola al preparar la captura.
OperationCapture buildWeightOperation(
  WeightDraft draft, {
  required String ranchId,
  required String deviceId,
  required String authorizationRef,
  Map<String, Object?>? captureContext,
}) {
  final date = formatDate(draft.date);
  return OperationCapture(
    ranchId: ranchId,
    deviceId: deviceId,
    authorizationRef: authorizationRef,
    kind: 'WEIGHT_CREATE',
    resourceId: draft.animalId,
    effectiveDate: date,
    captureContext: captureContext,
    payload: {
      'fecha_efectiva': date,
      'responsable_id': draft.responsibleId,
      'peso_kg': double.parse(draft.kg.toStringAsFixed(2)),
      if (draft.milestone != null) 'hito': draft.milestone!.code,
    },
  );
}

/// Guarda el peso en la cola cifrada del teléfono. Sobrevive a cerrar la
/// app o quedarse sin red; la sincronización lo enviará después.
///
/// Devuelve el `operation_id` que asignó la cola.
Future<String> enqueueWeight(
  OperationQueue queue,
  WeightDraft draft, {
  required String ranchId,
  required String deviceId,
  required String authorizationRef,
}) async {
  final prepared = await queue.prepare(
    buildWeightOperation(
      draft,
      ranchId: ranchId,
      deviceId: deviceId,
      authorizationRef: authorizationRef,
      captureContext: {'declared_at': DateTime.now().toUtc().toIso8601String()},
    ),
  );
  await queue.enqueue(prepared);
  return prepared.operationId;
}
