// Captura de sanidad como operación de la cola local (ADR-005 y
// CONTRATOS_API 1.6.13, «Sobre Operacion»). Datos ficticios.

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/health/health_models.dart';
import 'package:ovimobile/features/health/health_queue_operation.dart';

import '../../support/health_fakes.dart';

/// `capture_context` con las claves de 1.6.13; `null` donde no hay dato.
const _context = <String, Object?>{
  'declared_at': '2026-11-18T10:00:00-06:00',
  'server_reference_at': null,
  'monotonic_elapsed_ms': null,
  'boot_context_id': null,
  'time_confidence': null,
};

void main() {
  group('buildHealthOperationCapture', () {
    test('individual: TREATMENT_CREATE, resource_id del animal, sin versión '
        'base y la misma fecha que el contenido', () {
      final capture = individualCapture(
        effectiveDate: const CalendarDate(2026, 11, 18),
      );
      final operation = buildHealthOperationCapture(
        capture,
        deviceId: 'dispositivo-ficticio',
        authorizationRef: 'autorizacion-ficticia',
        captureContext: _context,
      );
      expect(operation.kind, 'TREATMENT_CREATE');
      expect(operation.ranchId, 'rancho-ficticio-1');
      expect(operation.deviceId, 'dispositivo-ficticio');
      expect(operation.authorizationRef, 'autorizacion-ficticia');
      expect(operation.captureContext, _context);
      expect(operation.captureContext!.keys.toSet(), {
        'declared_at',
        'server_reference_at',
        'monotonic_elapsed_ms',
        'boot_context_id',
        'time_confidence',
      });
      expect(operation.resourceId, animalIdOne);
      expect(operation.baseVersion, isNull);
      expect(operation.supersedesOperationId, isNull);
      expect(operation.effectiveDate, '2026-11-18');
      expect(operation.effectiveDate, operation.payload['fecha_efectiva']);
      expect(operation.payload, capture.toPayload());
      expect(operation.payload.containsKey('operation_id'), isFalse);
      expect(operation.payload.containsKey('actor_id'), isFalse);
    });

    test('lote: TREATMENT_BATCH_CREATE, resource_id null y UNA sola '
        'operación con todos sus miembros y exclusiones', () {
      final capture = batchCapture();
      final operation = buildHealthOperationCapture(
        capture,
        deviceId: 'dispositivo-ficticio',
        authorizationRef: 'autorizacion-ficticia',
        captureContext: _context,
      );
      expect(operation.kind, 'TREATMENT_BATCH_CREATE');
      expect(operation.captureContext, _context);
      expect(operation.resourceId, isNull);
      expect(operation.baseVersion, isNull);
      expect(operation.effectiveDate, operation.payload['fecha_efectiva']);
      expect(operation.payload['animal_ids'], [animalIdOne, animalIdThree]);
      expect(operation.payload['excluded_animal_ids'], [
        {'animal_id': animalIdTwo, 'motivo': exclusionReason},
      ]);
      expect(operation.payload, capture.toPayload());
      expect(operation.payload.containsKey('operation_id'), isFalse);
    });

    test('los tipos de operación son los admitidos offline', () {
      expect(HealthCaptureKind.individual.operationKind, 'TREATMENT_CREATE');
      expect(HealthCaptureKind.batch.operationKind, 'TREATMENT_BATCH_CREATE');
    });
  });
}
