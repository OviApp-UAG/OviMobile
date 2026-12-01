// Entrega de operaciones y consulta de acuses contra OviAPI (ADR-005):
// `POST sync/operations/` y `GET sync/operations/{operation_id}/`.
// Todas las respuestas son simuladas y los datos, ficticios.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/sync/sync_http.dart';

import '../support/fixtures.dart';

const _operationId = '019b0c00-0000-4000-8000-0000000000b1';
const _otherOperationId = '019b0c00-0000-4000-8000-0000000000b2';
const _resourceId = '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f';
const _requestId = 'req-prueba-sync';
const _deliverUrl = '$testBaseUrl/api/v1/sync/operations/';
final _now = DateTime.utc(2026, 11, 17, 18);

const Map<String, Object?> _envelopeBody = {
  'operation_id': _operationId,
  'device_id': 'dispositivo-ficticio-1',
  'ranch_id': 'rancho-ficticio-1',
  'kind': 'WEIGHING',
  'resource_id': null,
  'base_version': null,
  'fecha_efectiva': '2026-11-17',
  'authorization_id': 'autorizacion-ficticia-1',
  'capture_context': {
    'declared_at': null,
    'server_reference_at': null,
    'monotonic_elapsed_ms': null,
    'boot_context_id': null,
    'time_confidence': null,
  },
  'payload': {'peso_kg': 42.5, 'notas': 'Pesaje ficticio ñandú'},
};

http.Response _json(
  Map<String, Object?> body,
  int status, {
  Map<String, String> headers = const {},
}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {
    'content-type': 'application/json',
    'x-request-id': _requestId,
    ...headers,
  },
);

Map<String, Object?> _receipt({
  String operationId = _operationId,
  String status = 'CONFIRMED',
  String receivedAt = '2026-11-17T18:00:00Z',
  Object? resourceId = _resourceId,
  Object? resourceVersion = 1,
}) => {
  'operation_id': operationId,
  'status': status,
  'received_at': receivedAt,
  'resource_id': resourceId,
  'resource_version': resourceVersion,
};

http.Response _success(
  int status, {
  Map<String, Object?>? receipt,
  Map<String, String> headers = const {},
}) => _json(
  {
    'success': true,
    'data': {'id': _resourceId},
    'meta': {'request_id': _requestId, 'receipt': ?receipt},
  },
  status,
  headers: headers,
);

http.Response _error(
  int status,
  String code, {
  Map<String, Object?>? receipt,
  Map<String, String> headers = const {},
}) => _json(
  {
    'success': false,
    'error': {
      'code': code,
      'message': 'Mensaje ficticio del servidor.',
      'details': <Object?>[],
    },
    'meta': {'request_id': _requestId, 'receipt': ?receipt},
  },
  status,
  headers: headers,
);

/// Cliente que recuerda si alguien lo cerró.
final class _ClosableClient extends http.BaseClient {
  _ClosableClient(this._inner);

  final http.Client _inner;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() {
    closed = true;
    _inner.close();
  }
}

void main() {
  late List<http.Request> requests;
  late _ClosableClient client;

  ApiSyncTransport transportFor(
    FutureOr<http.Response> Function(http.Request) handler, {
    String? token,
  }) {
    requests = [];
    client = _ClosableClient(
      MockClient((request) async {
        requests.add(request);
        return handler(request);
      }),
    );
    return ApiSyncTransport(
      config: testConfig,
      httpClient: client,
      accessTokenProvider: token == null ? null : () => token,
      now: () => _now,
    );
  }

  /// Transporte que responde en orden las respuestas de [responses].
  ApiSyncTransport sequence(List<http.Response> responses) {
    var index = 0;
    return transportFor((_) => responses[index++]);
  }

  Future<SyncDeliveryResult> deliverWith(http.Response response) =>
      transportFor((_) => response).deliver(_operationId, _envelopeBody);

  group('deliver: la solicitud', () {
    test('POST JSON a sync/operations/ con el sobre recibido', () async {
      final transport = transportFor(
        (_) => _success(201, receipt: _receipt()),
        token: 'token-ficticio',
      );
      await transport.deliver(_operationId, _envelopeBody);
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.toString(), _deliverUrl);
      expect(request.headers['Content-Type'], startsWith('application/json'));
      expect(jsonDecode(utf8.decode(request.bodyBytes)), _envelopeBody);
      expect(request.headers['Authorization'], 'Bearer token-ficticio');
    });

    test('sin proveedor de token no envía Authorization', () async {
      await deliverWith(_success(201, receipt: _receipt()));
      expect(requests.single.headers.containsKey('Authorization'), isFalse);
    });
  });

  group('deliver: con acuse de la misma operación', () {
    for (final (httpStatus, receiptStatus, expected) in [
      (201, 'CONFIRMED', ApiReceiptStatus.confirmed),
      (200, 'CONFIRMED', ApiReceiptStatus.confirmed),
      (200, 'EVIDENCE_PENDING', ApiReceiptStatus.evidencePending),
      (202, 'UNDER_REVIEW', ApiReceiptStatus.underReview),
    ]) {
      test('$httpStatus $receiptStatus → SyncDelivered sin error', () async {
        final result = await deliverWith(
          _success(httpStatus, receipt: _receipt(status: receiptStatus)),
        );
        expect(result, isA<SyncDelivered>());
        final delivered = result as SyncDelivered;
        expect(delivered.receipt.operationId, _operationId);
        expect(delivered.receipt.status, expected);
        expect(delivered.receipt.receivedAt, DateTime.utc(2026, 11, 17, 18));
        expect(delivered.receipt.resourceId, _resourceId);
        expect(delivered.receipt.resourceVersion, 1);
        expect(delivered.error, isNull);
      });
    }

    for (final (httpStatus, receiptStatus, code, expected) in [
      (409, 'CONFLICT', 'VERSION_CONFLICT', ApiReceiptStatus.conflict),
      (400, 'REJECTED', 'VALIDATION_ERROR', ApiReceiptStatus.rejected),
      (403, 'REJECTED', 'PERMISSION_DENIED', ApiReceiptStatus.rejected),
    ]) {
      test(
        '$httpStatus $receiptStatus → SyncDelivered con code y message',
        () async {
          final result = await deliverWith(
            _error(
              httpStatus,
              code,
              receipt: _receipt(
                status: receiptStatus,
                resourceId: null,
                resourceVersion: null,
              ),
            ),
          );
          expect(result, isA<SyncDelivered>());
          final delivered = result as SyncDelivered;
          expect(delivered.receipt.operationId, _operationId);
          expect(delivered.receipt.status, expected);
          expect(delivered.receipt.resourceId, isNull);
          expect(delivered.receipt.resourceVersion, isNull);
          expect(delivered.error, isNotNull);
          expect(delivered.error!.code, code);
          expect(delivered.error!.message, 'Mensaje ficticio del servidor.');
        },
      );
    }

    test('el identificador del acuse se compara sin distinguir mayúsculas', () {
      final result = classifyDelivery(
        ApiSuccess(
          statusCode: 201,
          data: null,
          hasBody: true,
          requestId: _requestId,
          receipt: ApiReceipt(
            operationId: _operationId.toUpperCase(),
            status: ApiReceiptStatus.confirmed,
            receivedAt: DateTime.utc(2026, 11, 17, 18),
            resourceId: null,
            resourceVersion: null,
          ),
        ),
        operationId: _operationId,
      );
      expect(result, isA<SyncDelivered>());
    });
  });

  group('deliver: acuse que no se puede aplicar', () {
    test('acuse de OTRA operación → SyncDeliveryUnknown', () async {
      final result = await deliverWith(
        _success(201, receipt: _receipt(operationId: _otherOperationId)),
      );
      expect(result, isA<SyncDeliveryUnknown>());
      expect((result as SyncDeliveryUnknown).supportReference, _requestId);
    });

    test('acuse de otra operación en un 409 tampoco se aplica', () async {
      final result = await deliverWith(
        _error(
          409,
          'VERSION_CONFLICT',
          receipt: _receipt(operationId: _otherOperationId, status: 'CONFLICT'),
        ),
      );
      expect(result, isA<SyncDeliveryUnknown>());
    });

    test('received_at sin Z → SyncDeliveryUnknown', () async {
      final result = await deliverWith(
        _success(201, receipt: _receipt(receivedAt: '2026-11-17T18:00:00')),
      );
      expect(result, isA<SyncDeliveryUnknown>());
    });

    test('estado que no corresponde al HTTP → SyncDeliveryUnknown', () async {
      for (final response in [
        _success(201, receipt: _receipt(status: 'UNDER_REVIEW')),
        _success(202, receipt: _receipt(status: 'CONFIRMED')),
        _error(409, 'VERSION_CONFLICT', receipt: _receipt(status: 'REJECTED')),
        _error(400, 'VALIDATION_ERROR', receipt: _receipt(status: 'CONFLICT')),
      ]) {
        expect(await deliverWith(response), isA<SyncDeliveryUnknown>());
      }
    });

    test('operation_id que no es UUID v4 → SyncDeliveryUnknown', () async {
      final result = await deliverWith(
        _success(201, receipt: _receipt(operationId: 'operacion-ficticia')),
      );
      expect(result, isA<SyncDeliveryUnknown>());
    });

    test('resource_version 0 → SyncDeliveryUnknown', () async {
      final result = await deliverWith(
        _success(201, receipt: _receipt(resourceVersion: 0)),
      );
      expect(result, isA<SyncDeliveryUnknown>());
    });

    test('acuse mal formado en un 503 conserva su Retry-After', () async {
      final result = await deliverWith(
        _error(
          503,
          'SERVICE_UNAVAILABLE',
          receipt: _receipt(status: 'REJECTED', receivedAt: 'ayer'),
          headers: const {'retry-after': '40'},
        ),
      );
      expect(result, isA<SyncDeliveryUnknown>());
      expect(
        (result as SyncDeliveryUnknown).retryAfter,
        const Duration(seconds: 40),
      );
    });

    test('fuera de 429 y 503 el Retry-After se ignora', () async {
      final malformed = await deliverWith(
        _error(
          400,
          'VALIDATION_ERROR',
          receipt: _receipt(status: 'REJECTED', receivedAt: 'ayer'),
          headers: const {'retry-after': '40'},
        ),
      );
      expect((malformed as SyncDeliveryUnknown).retryAfter, isNull);
      final serverError = await deliverWith(
        _error(500, 'INTERNAL_ERROR', headers: const {'retry-after': '40'}),
      );
      expect((serverError as SyncDeliveryUnknown).retryAfter, isNull);
    });

    test('2xx sin acuse → SyncDeliveryUnknown', () async {
      for (final status in [200, 201, 202]) {
        final result = await deliverWith(_success(status));
        expect(result, isA<SyncDeliveryUnknown>(), reason: '$status');
        expect((result as SyncDeliveryUnknown).supportReference, _requestId);
      }
    });

    test('204 sin cuerpo → SyncDeliveryUnknown', () async {
      final result = await deliverWith(http.Response('', 204));
      expect(result, isA<SyncDeliveryUnknown>());
    });
  });

  group('deliver: sin procesar', () {
    test('401 → accessRequired', () async {
      final result = await deliverWith(_error(401, 'NOT_AUTHENTICATED'));
      expect(result, isA<SyncDeliveryNotProcessed>());
      final notProcessed = result as SyncDeliveryNotProcessed;
      expect(notProcessed.reason, SyncNotProcessedReason.accessRequired);
      expect(notProcessed.supportReference, _requestId);
    });

    test('429 con Retry-After: 120 → rateLimited con 120 s', () async {
      final result = await deliverWith(
        _error(429, 'RATE_LIMITED', headers: const {'retry-after': '120'}),
      );
      expect(result, isA<SyncDeliveryNotProcessed>());
      final notProcessed = result as SyncDeliveryNotProcessed;
      expect(notProcessed.reason, SyncNotProcessedReason.rateLimited);
      expect(notProcessed.retryAfter, const Duration(seconds: 120));
    });

    test('429 con Retry-After en fecha HTTP usa el reloj inyectado', () async {
      final result = await deliverWith(
        _error(
          429,
          'RATE_LIMITED',
          headers: const {'retry-after': 'Tue, 17 Nov 2026 18:03:00 GMT'},
        ),
      );
      expect(
        (result as SyncDeliveryNotProcessed).retryAfter,
        const Duration(minutes: 3),
      );
    });

    test('la fecha de Retry-After se mide contra la hora del servidor, no '
        'contra el reloj del teléfono', () async {
      // El teléfono (reloj inyectado) va atrasado respecto del servidor.
      final result = await deliverWith(
        _error(
          429,
          'RATE_LIMITED',
          headers: const {
            'date': 'Wed, 18 Nov 2026 09:00:00 GMT',
            'retry-after': 'Wed, 18 Nov 2026 09:01:00 GMT',
          },
        ),
      );
      expect(
        (result as SyncDeliveryNotProcessed).retryAfter,
        const Duration(minutes: 1),
      );
    });

    test('429 sin encabezado → retryAfter null', () async {
      final result = await deliverWith(_error(429, 'RATE_LIMITED'));
      final notProcessed = result as SyncDeliveryNotProcessed;
      expect(notProcessed.reason, SyncNotProcessedReason.rateLimited);
      expect(notProcessed.retryAfter, isNull);
    });
  });

  group('deliver: resultado desconocido', () {
    test('500 → SyncDeliveryUnknown', () async {
      final result = await deliverWith(_error(500, 'INTERNAL_ERROR'));
      expect(result, isA<SyncDeliveryUnknown>());
      final unknown = result as SyncDeliveryUnknown;
      expect(unknown.retryAfter, isNull);
      expect(unknown.supportReference, _requestId);
    });

    test('503 con Retry-After → SyncDeliveryUnknown con esa espera', () async {
      final result = await deliverWith(
        _error(
          503,
          'SERVICE_UNAVAILABLE',
          headers: const {'retry-after': '90'},
        ),
      );
      expect(result, isA<SyncDeliveryUnknown>());
      expect(
        (result as SyncDeliveryUnknown).retryAfter,
        const Duration(seconds: 90),
      );
    });

    test(
      'excepción del cliente HTTP (sin red) → SyncDeliveryUnknown',
      () async {
        final transport = transportFor(
          (_) => throw http.ClientException('sin red ficticia'),
        );
        final result = await transport.deliver(_operationId, _envelopeBody);
        expect(result, isA<SyncDeliveryUnknown>());
        expect((result as SyncDeliveryUnknown).retryAfter, isNull);
      },
    );

    test('502 con HTML → SyncDeliveryUnknown', () async {
      final result = await deliverWith(
        http.Response(
          '<html><body>Puerta de enlace ficticia</body></html>',
          502,
          headers: const {'content-type': 'text/html'},
        ),
      );
      expect(result, isA<SyncDeliveryUnknown>());
    });

    test(
      'meta.request_id distinto del encabezado → SyncDeliveryUnknown',
      () async {
        final result = await deliverWith(
          _success(
            201,
            receipt: _receipt(),
            headers: const {'x-request-id': 'req-otro'},
          ),
        );
        expect(result, isA<SyncDeliveryUnknown>());
      },
    );
  });

  group('deliver: error normalizado sin acuse', () {
    for (final (status, code, scope) in [
      (400, 'VALIDATION_ERROR', SyncRefusalScope.operation),
      (409, 'IDEMPOTENCY_CONFLICT', SyncRefusalScope.operation),
      (403, 'PERMISSION_DENIED', SyncRefusalScope.channel),
      (404, 'NOT_FOUND', SyncRefusalScope.channel),
    ]) {
      test('$status $code → SyncDeliveryRefused (${scope.name})', () async {
        final result = await deliverWith(_error(status, code));
        expect(result, isA<SyncDeliveryRefused>());
        final refused = result as SyncDeliveryRefused;
        expect(refused.scope, scope);
        expect(refused.statusCode, status);
        expect(refused.code, code);
        expect(refused.message, 'Mensaje ficticio del servidor.');
        expect(refused.supportReference, _requestId);
      });
    }
  });

  test(
    'el Retry-After de una respuesta no se arrastra a la siguiente',
    () async {
      final transport = sequence([
        _error(429, 'RATE_LIMITED', headers: const {'retry-after': '120'}),
        _error(429, 'RATE_LIMITED'),
        _error(
          503,
          'SERVICE_UNAVAILABLE',
          headers: const {'retry-after': '30'},
        ),
        _error(500, 'INTERNAL_ERROR'),
      ]);
      final first = await transport.deliver(_operationId, _envelopeBody);
      expect(
        (first as SyncDeliveryNotProcessed).retryAfter,
        const Duration(seconds: 120),
      );
      final second = await transport.deliver(_operationId, _envelopeBody);
      expect((second as SyncDeliveryNotProcessed).retryAfter, isNull);
      final lookup = await transport.lookup(_operationId);
      expect(lookup.retryAfter, const Duration(seconds: 30));
      final third = await transport.deliver(_operationId, _envelopeBody);
      expect((third as SyncDeliveryUnknown).retryAfter, isNull);
    },
  );

  test('una consulta tras un 429 no hereda su Retry-After', () async {
    final transport = sequence([
      _error(429, 'RATE_LIMITED', headers: const {'retry-after': '120'}),
      _json({
        'success': true,
        'data': _receipt(),
        'meta': {'request_id': _requestId},
      }, 200),
    ]);
    await transport.deliver(_operationId, _envelopeBody);
    final lookup = await transport.lookup(_operationId);
    expect(lookup.result, isA<ReceiptFound>());
    expect(lookup.retryAfter, isNull);
  });

  group('lookup', () {
    http.Response found(Map<String, Object?> receipt) => _json({
      'success': true,
      'data': receipt,
      'meta': {'request_id': _requestId},
    }, 200);

    test('GET a sync/operations/{id}/ sin cuerpo', () async {
      final transport = transportFor(
        (_) => found(_receipt()),
        token: 'token-ficticio',
      );
      await transport.lookup(_operationId);
      final request = requests.single;
      expect(request.method, 'GET');
      expect(request.url.toString(), '$_deliverUrl$_operationId/');
      expect(request.bodyBytes, isEmpty);
      expect(request.headers['Authorization'], 'Bearer token-ficticio');
    });

    test('200 con Acuse en data → ReceiptFound', () async {
      final transport = transportFor(
        (_) => found(_receipt(status: 'UNDER_REVIEW')),
      );
      final lookup = await transport.lookup(_operationId);
      expect(lookup.result, isA<ReceiptFound>());
      final receipt = (lookup.result as ReceiptFound).receipt;
      expect(receipt.operationId, _operationId);
      expect(receipt.status, ApiReceiptStatus.underReview);
      expect(lookup.retryAfter, isNull);
    });

    test('404 NOT_FOUND → ReceiptAbsent', () async {
      final transport = transportFor((_) => _error(404, 'NOT_FOUND'));
      final lookup = await transport.lookup(_operationId);
      expect(lookup.result, isA<ReceiptAbsent>());
      expect((lookup.result as ReceiptAbsent).supportReference, _requestId);
    });

    test('503 con Retry-After: 30 → unavailable con 30 s', () async {
      final transport = transportFor(
        (_) => _error(
          503,
          'SERVICE_UNAVAILABLE',
          headers: const {'retry-after': '30'},
        ),
      );
      final lookup = await transport.lookup(_operationId);
      expect(lookup.result, isA<ReceiptLookupFailed>());
      expect(
        (lookup.result as ReceiptLookupFailed).problem,
        ReceiptLookupProblem.unavailable,
      );
      expect(lookup.retryAfter, const Duration(seconds: 30));
    });

    test('401 → accessRequired', () async {
      final transport = transportFor((_) => _error(401, 'NOT_AUTHENTICATED'));
      final lookup = await transport.lookup(_operationId);
      expect(
        (lookup.result as ReceiptLookupFailed).problem,
        ReceiptLookupProblem.accessRequired,
      );
    });

    test('sin red → unavailable', () async {
      final transport = transportFor(
        (_) => throw http.ClientException('sin red ficticia'),
      );
      final lookup = await transport.lookup(_operationId);
      expect(
        (lookup.result as ReceiptLookupFailed).problem,
        ReceiptLookupProblem.unavailable,
      );
    });

    test(
      'identificador que no es UUID v4 → unexpected sin solicitud',
      () async {
        final transport = transportFor((_) => found(_receipt()));
        for (final bad in [
          '',
          'operacion-ficticia',
          '../auth/me',
          '$_operationId/../x',
          '019b0c00-0000-1000-8000-0000000000b1',
        ]) {
          final lookup = await transport.lookup(bad);
          expect(lookup.result, isA<ReceiptLookupFailed>(), reason: bad);
          expect(
            (lookup.result as ReceiptLookupFailed).problem,
            ReceiptLookupProblem.unexpected,
          );
          expect(lookup.retryAfter, isNull);
        }
        expect(requests, isEmpty);
      },
    );
  });

  test('el transporte no cierra el http.Client que recibe', () async {
    final transport = sequence([
      _success(201, receipt: _receipt()),
      _error(404, 'NOT_FOUND'),
      _error(500, 'INTERNAL_ERROR'),
    ]);
    await transport.deliver(_operationId, _envelopeBody);
    await transport.lookup(_operationId);
    await transport.deliver(_operationId, _envelopeBody);
    expect(client.closed, isFalse);
    expect(requests, hasLength(3));
  });
}
