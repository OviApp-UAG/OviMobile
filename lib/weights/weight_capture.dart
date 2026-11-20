import 'dart:math';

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

/// Convierte el peso en una operación `WEIGHT_CREATE` de la cola (ADR-005).
///
/// Es una alta de evento independiente: `resource_id` es el animal y
/// `base_version` es nulo. La fecha efectiva va igual en el sobre y en el
/// contenido.
QueuedOperation buildWeightOperation(
  WeightDraft draft, {
  required String ranchId,
  required String deviceId,
  required String operationId,
  Map<String, Object?>? captureContext,
}) {
  final date = formatDate(draft.date);
  return QueuedOperation(
    operationId: operationId,
    ranchId: ranchId,
    deviceId: deviceId,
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
Future<String> enqueueWeight(
  OperationQueue queue,
  WeightDraft draft, {
  required String ranchId,
  required String deviceId,
  String Function()? newOperationId,
}) async {
  final operationId = (newOperationId ?? newUuidV4)();
  await queue.enqueue(
    buildWeightOperation(
      draft,
      ranchId: ranchId,
      deviceId: deviceId,
      operationId: operationId,
      captureContext: {'declared_at': DateTime.now().toUtc().toIso8601String()},
    ),
  );
  return operationId;
}

/// UUID v4 con `Random.secure()`, como pide ADR-008 para `operation_id`.
String newUuidV4() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
