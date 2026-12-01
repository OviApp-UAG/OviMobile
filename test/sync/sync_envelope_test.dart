// «Sobre Operacion» de `POST sync/operations/` (DOC-002 §1.6.13): se arma
// siempre igual a partir de la fila congelada de la cola. Datos ficticios.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/sync/sync_envelope.dart';

const _operationId = '019b0c00-0000-4000-8000-0000000000a1';
const _supersededId = '019b0c00-0000-4000-8000-0000000000a0';
const _resourceId = '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f';
const _ranchId = 'rancho-ficticio-1';
const _deviceId = 'dispositivo-ficticio-1';
const _authorizationId = 'autorizacion-ficticia-1';

const _contractKeys = {
  'operation_id',
  'device_id',
  'ranch_id',
  'kind',
  'resource_id',
  'base_version',
  'fecha_efectiva',
  'authorization_id',
  'capture_context',
  'payload',
};

const _fullContext = <String, Object?>{
  'declared_at': '2026-11-17T12:00:00-06:00',
  'server_reference_at': '2026-11-17T17:55:00Z',
  'monotonic_elapsed_ms': 300000,
  'boot_context_id': 'arranque-ficticio-1',
  'time_confidence': 'SERVER_REFERENCED',
};

QueuedOperation _operation({
  String? resourceId = _resourceId,
  int? baseVersion = 3,
  String? supersedes,
  String? effectiveDate = '2026-11-17',
  String? authorization = _authorizationId,
  Map<String, Object?>? captureContext = _fullContext,
  Map<String, Object?>? payload,
}) => QueuedOperation(
  operationId: _operationId,
  ranchId: _ranchId,
  deviceId: _deviceId,
  kind: 'WEIGHING',
  resourceId: resourceId,
  baseVersion: baseVersion,
  supersedesOperationId: supersedes,
  effectiveDate: effectiveDate,
  authorizationRef: authorization,
  captureContext: captureContext,
  payload:
      payload ??
      {
        'animal_id': _resourceId,
        'peso_kg': 42.5,
        'notas': 'Pesaje ficticio',
        'mediciones': [1, 2, 3],
      },
  createdAt: DateTime.utc(2026, 11, 17, 18),
  updatedAt: DateTime.utc(2026, 11, 17, 18),
);

Map<String, Object?> _ready(QueuedOperation operation) {
  final envelope = buildSyncEnvelope(operation);
  expect(envelope, isA<SyncEnvelopeReady>());
  return (envelope as SyncEnvelopeReady).body;
}

void main() {
  group('sobre completo', () {
    test('trae exactamente las claves del contrato con sus valores', () {
      final operation = _operation();
      final body = _ready(operation);
      expect(body.keys.toSet(), _contractKeys);
      expect(body['operation_id'], _operationId);
      expect(body['device_id'], _deviceId);
      expect(body['ranch_id'], _ranchId);
      expect(body['kind'], 'WEIGHING');
      expect(body['resource_id'], _resourceId);
      expect(body['base_version'], 3);
      expect(body['fecha_efectiva'], '2026-11-17');
      expect(body['authorization_id'], _authorizationId);
      expect(body['capture_context'], _fullContext);
      expect(body['payload'], operation.payload);
    });

    test('no incluye estado, fechas locales ni otros campos de la cola', () {
      final body = _ready(_operation());
      for (final key in ['state', 'created_at', 'updated_at', 'account_id']) {
        expect(body.containsKey(key), isFalse, reason: key);
      }
    });

    test('resource_id y base_version null viajan como null', () {
      final body = _ready(_operation(resourceId: null, baseVersion: null));
      expect(body.keys.toSet(), _contractKeys);
      expect(body.containsKey('resource_id'), isTrue);
      expect(body.containsKey('base_version'), isTrue);
      expect(body['resource_id'], isNull);
      expect(body['base_version'], isNull);
      final json = jsonDecode(jsonEncode(body)) as Map<String, Object?>;
      expect(json.containsKey('resource_id'), isTrue);
      expect(json['resource_id'], isNull);
      expect(json.containsKey('base_version'), isTrue);
      expect(json['base_version'], isNull);
    });
  });

  group('capture_context', () {
    test('null en la cola: objeto con las cinco claves en null', () {
      final body = _ready(_operation(captureContext: null));
      final context = body['capture_context']! as Map<String, Object?>;
      expect(context.keys.toList(), captureContextFields);
      expect(context.values, everyElement(isNull));
      expect(captureContextFields, hasLength(5));
    });

    test('un contexto parcial conserva lo guardado y completa con null', () {
      final body = _ready(
        _operation(
          captureContext: const {
            'declared_at': '2026-11-17T12:00:00-06:00',
            'time_confidence': 'DEVICE_ONLY',
          },
        ),
      );
      expect(body['capture_context'], {
        'declared_at': '2026-11-17T12:00:00-06:00',
        'server_reference_at': null,
        'monotonic_elapsed_ms': null,
        'boot_context_id': null,
        'time_confidence': 'DEVICE_ONLY',
      });
    });

    test('una clave que el contrato no enumera no viaja', () {
      final body = _ready(
        _operation(
          captureContext: const {
            'boot_context_id': 'arranque-ficticio-2',
            'campo_local': 'valor-ficticio',
          },
        ),
      );
      final context = body['capture_context']! as Map<String, Object?>;
      expect(context['boot_context_id'], 'arranque-ficticio-2');
      expect(context.keys.toList(), captureContextFields);
    });

    test('un valor null guardado explícitamente sigue siendo null', () {
      final body = _ready(
        _operation(captureContext: const {'server_reference_at': null}),
      );
      final context = body['capture_context']! as Map<String, Object?>;
      expect(context.keys.toList(), captureContextFields);
      expect(context['server_reference_at'], isNull);
    });
  });

  group('supersedes_operation_id', () {
    test('no aparece cuando la operación no corrige a otra', () {
      final body = _ready(_operation());
      expect(body.containsKey('supersedes_operation_id'), isFalse);
      expect(jsonEncode(body), isNot(contains('supersedes_operation_id')));
    });

    test('aparece con el identificador corregido', () {
      final body = _ready(_operation(supersedes: _supersededId));
      expect(body['supersedes_operation_id'], _supersededId);
      expect(body.keys.toSet(), {..._contractKeys, 'supersedes_operation_id'});
    });
  });

  group('campos obligatorios faltantes', () {
    test('sin fecha_efectiva (null o vacía)', () {
      for (final value in [null, '']) {
        final envelope = buildSyncEnvelope(_operation(effectiveDate: value));
        expect(envelope, isA<SyncEnvelopeIncomplete>());
        expect((envelope as SyncEnvelopeIncomplete).missing, [
          'fecha_efectiva',
        ]);
      }
    });

    test('sin authorization_id (null o vacío)', () {
      for (final value in [null, '']) {
        final envelope = buildSyncEnvelope(_operation(authorization: value));
        expect(envelope, isA<SyncEnvelopeIncomplete>());
        expect((envelope as SyncEnvelopeIncomplete).missing, [
          'authorization_id',
        ]);
      }
    });

    test('sin ambos: nombra los dos y no arma un sobre a medias', () {
      final envelope = buildSyncEnvelope(
        _operation(effectiveDate: null, authorization: ''),
      );
      expect(envelope, isNot(isA<SyncEnvelopeReady>()));
      expect((envelope as SyncEnvelopeIncomplete).missing, [
        'fecha_efectiva',
        'authorization_id',
      ]);
    });
  });

  group('reintentos', () {
    test('armar dos veces la misma operación produce el mismo JSON', () {
      final operation = _operation(
        supersedes: _supersededId,
        captureContext: const {'declared_at': '2026-11-17T12:00:00-06:00'},
      );
      final first = jsonEncode(_ready(operation));
      final second = jsonEncode(_ready(operation));
      expect(second, first);
      expect(
        (jsonDecode(second) as Map<String, Object?>)['operation_id'],
        _operationId,
      );
    });

    test('la operación de entrada no se modifica', () {
      final context = <String, Object?>{'boot_context_id': 'arranque-1'};
      final payload = <String, Object?>{
        'peso_kg': 40,
        'mediciones': [1, 2],
      };
      final operation = _operation(captureContext: context, payload: payload);
      final contextBefore = jsonEncode(context);
      final payloadBefore = jsonEncode(payload);
      _ready(operation);
      _ready(operation);
      expect(jsonEncode(operation.captureContext), contextBefore);
      expect(jsonEncode(operation.payload), payloadBefore);
      expect(operation.captureContext!.keys, ['boot_context_id']);
      expect(operation.operationId, _operationId);
      expect(operation.effectiveDate, '2026-11-17');
      expect(operation.authorizationRef, _authorizationId);
    });
  });
}
