// Consulta del acuse de una operación: `GET sync/operations/{operation_id}/`
// (CONTRATOS_API.md, ADR-005 y 1.6.13). Respuestas simuladas.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/config/api_config.dart';

const _operationId = '019b0c00-0000-4000-8000-000000000005';
const _otherOperationId = '019b0c00-0000-4000-8000-000000000006';
const _resourceId = '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f';
const _requestId = 'req-prueba-acuse';
final _config =
    ApiConfig.parse('https://api-prueba.example.test') as ApiConfigured;

http.Response _envelope(Map<String, Object?> body, int status) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: const {
        'content-type': 'application/json',
        'x-request-id': _requestId,
      },
    );

http.Response _found(Map<String, Object?> receipt) => _envelope({
  'success': true,
  'data': receipt,
  'meta': {'request_id': _requestId},
}, 200);

http.Response _error(int status, String code) => _envelope({
  'success': false,
  'error': {'code': code, 'message': 'Mensaje del servidor.', 'details': []},
  'meta': {'request_id': _requestId},
}, status);

Map<String, Object?> _receipt({
  String operationId = _operationId,
  String status = 'CONFIRMED',
  Object? resourceId = _resourceId,
  Object? resourceVersion = 1,
  Object? error,
}) => {
  'operation_id': operationId,
  'status': status,
  'received_at': '2026-11-17T18:00:00Z',
  'resource_id': resourceId,
  'resource_version': resourceVersion,
  'error': ?error,
};

void main() {
  late List<http.Request> requests;

  ApiOperationReceiptLookup lookupFor(
    FutureOr<http.Response> Function(http.Request) handler, {
    Duration timeout = const Duration(seconds: 5),
  }) {
    requests = [];
    return ApiOperationReceiptLookup(
      ApiClient(
        config: _config,
        httpClient: MockClient((request) async {
          requests.add(request);
          return handler(request);
        }),
        accessTokenProvider: () => 'token-de-prueba',
        timeout: timeout,
      ),
    );
  }

  test('consulta con GET la ruta del acuse y nunca envía cuerpo', () async {
    final lookup = lookupFor((_) => _found(_receipt()));
    await lookup.lookup(_operationId);
    final request = requests.single;
    expect(request.method, 'GET');
    expect(
      request.url.toString(),
      'https://api-prueba.example.test/api/v1/sync/operations/$_operationId/',
    );
    expect(request.bodyBytes, isEmpty);
    expect(request.headers['Authorization'], 'Bearer token-de-prueba');
  });

  test('un identificador que no es UUID v4 no llega a la ruta', () async {
    final lookup = lookupFor((_) => _found(_receipt()));
    for (final bad in ['', 'x', '../auth/me', '$_operationId/../x']) {
      await expectLater(lookup.lookup(bad), throwsArgumentError);
    }
    expect(requests, isEmpty);
  });

  group('200: el acuse existe', () {
    test('confirmado con su recurso', () async {
      final lookup = lookupFor((_) => _found(_receipt()));
      final found = await lookup.lookup(_operationId) as ReceiptFound;
      expect(found.receipt.operationId, _operationId);
      expect(found.receipt.status, ApiReceiptStatus.confirmed);
      expect(found.receipt.receivedAt, DateTime.utc(2026, 11, 17, 18));
      expect(found.receipt.resourceId, _resourceId);
      expect(found.receipt.resourceVersion, 1);
      expect(found.error, isNull);
    });

    for (final (code, status) in [
      ('CONFIRMED', ApiReceiptStatus.confirmed),
      ('EVIDENCE_PENDING', ApiReceiptStatus.evidencePending),
      ('UNDER_REVIEW', ApiReceiptStatus.underReview),
      ('CONFLICT', ApiReceiptStatus.conflict),
      ('REJECTED', ApiReceiptStatus.rejected),
    ]) {
      test('estado $code con 200: consultar fue exitoso', () async {
        final lookup = lookupFor(
          (_) => _found(
            _receipt(status: code, resourceId: null, resourceVersion: null),
          ),
        );
        final found = await lookup.lookup(_operationId) as ReceiptFound;
        expect(found.receipt.status, status);
        expect(found.receipt.resourceId, isNull);
      });
    }

    test('un rechazo conserva su error de ADR-002', () async {
      final lookup = lookupFor(
        (_) => _found(
          _receipt(
            status: 'REJECTED',
            resourceId: null,
            resourceVersion: null,
            error: {
              'code': 'VALIDATION_ERROR',
              'message': 'Datos no válidos.',
              'details': [
                {
                  'field': 'nombre',
                  'code': 'INVALID_VALUE',
                  'message': 'Nombre no admitido.',
                },
              ],
            },
          ),
        ),
      );
      final found = await lookup.lookup(_operationId) as ReceiptFound;
      expect(found.error!.code, 'VALIDATION_ERROR');
      expect(found.error!.message, 'Datos no válidos.');
      expect(found.error!.details.single.field, 'nombre');
    });

    test('tolera campos nuevos', () async {
      final lookup = lookupFor(
        (_) => _found({..._receipt(), 'campo_nuevo': true}),
      );
      expect(await lookup.lookup(_operationId), isA<ReceiptFound>());
    });
  });

  group('Un acuse que no cumple el contrato no se aplica', () {
    for (final (label, data) in <(String, Object?)>[
      ('de otra operación', _receipt(operationId: _otherOperationId)),
      ('estado desconocido', _receipt(status: 'APPLIED')),
      ('sin estado', {..._receipt()}..remove('status')),
      ('recurso que no es UUID', _receipt(resourceId: 'rancho-1')),
      ('versión no positiva', _receipt(resourceVersion: 0)),
      (
        'instante sin zona UTC',
        {..._receipt(), 'received_at': '2026-11-17T18:00:00'},
      ),
      ('error mal formado', _receipt(status: 'REJECTED', error: 'x')),
      ('data no es objeto', [_receipt()]),
      ('data nula', null),
    ]) {
      test(label, () async {
        final lookup = lookupFor(
          (_) => _envelope({
            'success': true,
            'data': data,
            'meta': {'request_id': _requestId},
          }, 200),
        );
        final failed = await lookup.lookup(_operationId) as ReceiptLookupFailed;
        expect(failed.problem, ReceiptLookupProblem.unexpected);
        expect(failed.supportReference, _requestId);
      });
    }

    test('otro 2xx no es «200 Acuse»', () async {
      final lookup = lookupFor(
        (_) => _envelope({
          'success': true,
          'data': _receipt(),
          'meta': {'request_id': _requestId},
        }, 201),
      );
      expect(await lookup.lookup(_operationId), isA<ReceiptLookupFailed>());
    });
  });

  test('404 NOT_FOUND: el servidor no conoce la operación', () async {
    final lookup = lookupFor((_) => _error(404, 'NOT_FOUND'));
    final absent = await lookup.lookup(_operationId) as ReceiptAbsent;
    expect(absent.supportReference, _requestId);
  });

  group('Sin respuesta que diga si el acuse existe', () {
    for (final (status, code, problem) in [
      (401, 'AUTHENTICATION_REQUIRED', ReceiptLookupProblem.accessRequired),
      (403, 'PERMISSION_DENIED', ReceiptLookupProblem.unexpected),
      // Un 404 con otro código no es la ausencia genérica del contrato.
      (404, 'RESOURCE_GONE', ReceiptLookupProblem.unexpected),
      (429, 'RATE_LIMITED', ReceiptLookupProblem.unavailable),
      (500, 'INTERNAL_ERROR', ReceiptLookupProblem.unavailable),
      (503, 'SERVICE_UNAVAILABLE', ReceiptLookupProblem.unavailable),
    ]) {
      test('$status $code', () async {
        final lookup = lookupFor((_) => _error(status, code));
        final failed = await lookup.lookup(_operationId) as ReceiptLookupFailed;
        expect(failed.problem, problem);
        expect(failed.supportReference, _requestId);
      });
    }

    test('sin conexión', () async {
      final lookup = lookupFor((_) => throw http.ClientException('sin red'));
      final failed = await lookup.lookup(_operationId) as ReceiptLookupFailed;
      expect(failed.problem, ReceiptLookupProblem.unavailable);
    });

    test('tiempo agotado', () async {
      final lookup = lookupFor(
        (_) => Completer<http.Response>().future,
        timeout: const Duration(milliseconds: 20),
      );
      final failed = await lookup.lookup(_operationId) as ReceiptLookupFailed;
      expect(failed.problem, ReceiptLookupProblem.unavailable);
    });

    test('HTML de un proxy con 404 no es una ausencia', () async {
      final lookup = lookupFor((_) => http.Response('<html>404</html>', 404));
      final failed = await lookup.lookup(_operationId) as ReceiptLookupFailed;
      expect(failed.problem, ReceiptLookupProblem.unexpected);
    });
  });
}
