import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/user_messages.dart';

import '../support/fixtures.dart';

http.Response jsonResponse(
  Object? body,
  int status, {
  String? requestId = 'req-prueba-001',
}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json', 'x-request-id': ?requestId},
);

Map<String, Object?> successBody(
  Object? data, {
  String id = 'req-prueba-001',
}) => {
  'success': true,
  'data': data,
  'meta': {'request_id': id},
};

Map<String, Object?> errorBody({
  String code = 'VALIDATION_ERROR',
  String message = 'Revisa los datos.',
  Object? details = const [],
  String id = 'req-prueba-001',
}) => {
  'success': false,
  'error': {'code': code, 'message': message, 'details': details},
  'meta': {'request_id': id},
};

void main() {
  late List<http.Request> requests;

  ApiClient clientFor(
    FutureOr<http.Response> Function(http.Request) handler, {
    AccessTokenProvider? token,
    Duration timeout = const Duration(seconds: 5),
  }) {
    requests = [];
    return ApiClient(
      config: testConfig,
      httpClient: MockClient((request) async {
        requests.add(request);
        return handler(request);
      }),
      accessTokenProvider: token,
      timeout: timeout,
    );
  }

  group('Solicitud', () {
    test('usa /api/v1/health/, Accept JSON y sin Authorization', () async {
      final client = clientFor((_) => healthOk());
      await checkApiAvailability(client);
      expect(requests.single.method, 'GET');
      expect(
        requests.single.url.toString(),
        'https://api-prueba.example.test/api/v1/health/',
      );
      expect(requests.single.headers['Accept'], 'application/json');
      expect(requests.single.headers.containsKey('Authorization'), isFalse);
    });

    test('agrega Authorization cuando el proveedor da un token', () async {
      final client = clientFor(
        (_) => healthOk(),
        token: () async => 'token-de-prueba',
      );
      await client.get('health/');
      expect(
        requests.single.headers['Authorization'],
        'Bearer token-de-prueba',
      );
    });
  });

  group('Éxito', () {
    test('data objeto conserva request_id', () async {
      final client = clientFor(
        (_) => jsonResponse(successBody({'status': 'ok', 'nuevo': 1}), 200),
      );
      final result = await client.get('health/');
      expect(result, isA<ApiSuccess>());
      final success = result as ApiSuccess;
      expect(success.data, {'status': 'ok', 'nuevo': 1});
      expect(success.hasBody, isTrue);
      expect(success.requestId, 'req-prueba-001');
    });

    test('data null es éxito con cuerpo', () async {
      final client = clientFor((_) => jsonResponse(successBody(null), 200));
      final result = await client.get('health/') as ApiSuccess;
      expect(result.data, isNull);
      expect(result.hasBody, isTrue);
    });

    test('lista vacía es éxito', () async {
      final client = clientFor((_) => jsonResponse(successBody([]), 200));
      final result = await client.get('ranches/') as ApiSuccess;
      expect(result.data, isEmpty);
    });

    test('tolera campos nuevos en el envoltorio y en meta', () async {
      final client = clientFor(
        (_) => jsonResponse({
          ...successBody(true),
          'campo_futuro': 'x',
          'meta': {'request_id': 'req-prueba-001', 'pagination': {}},
        }, 200),
      );
      expect(await client.get('health/'), isA<ApiSuccess>());
    });

    test('204 sin cuerpo es éxito sin datos y conserva X-Request-ID', () async {
      final client = clientFor(
        (_) => http.Response('', 204, headers: {'x-request-id': 'req-204'}),
      );
      final result = await client.get('health/') as ApiSuccess;
      expect(result.statusCode, 204);
      expect(result.hasBody, isFalse);
      expect(result.data, isNull);
      expect(result.requestId, 'req-204');
    });
  });

  group('Error normalizado', () {
    test('lee code, message, details y request_id', () async {
      final client = clientFor(
        (_) => jsonResponse(
          errorBody(
            details: [
              {
                'field': 'folio',
                'code': 'REQUIRED',
                'message': 'Escribe el folio.',
              },
              {
                'field': 'folio',
                'code': 'INVALID_FORMAT',
                'message': 'Usa letras y números.',
              },
              {
                'field': null,
                'code': 'INVALID_VALUE',
                'message': 'Revisa la solicitud.',
              },
            ],
          ),
          400,
        ),
      );
      final result = await client.get('health/');
      expect(result, isA<ApiNormalizedError>());
      final error = result as ApiNormalizedError;
      expect(error.statusCode, 400);
      expect(error.code, 'VALIDATION_ERROR');
      expect(error.message, 'Revisa los datos.');
      expect(error.requestId, 'req-prueba-001');
      expect(error.details, hasLength(3));
      expect(error.details.where((d) => d.field == 'folio'), hasLength(2));
      expect(error.details.last.field, isNull);
      expect(error.details.last.code, 'INVALID_VALUE');
    });

    test(
      'código desconocido conserva datos y recibe mensaje general',
      () async {
        final client = clientFor(
          (_) => jsonResponse(
            errorBody(code: 'CODIGO_FUTURO', message: 'Algo nuevo.'),
            409,
          ),
        );
        final error = await client.get('health/') as ApiNormalizedError;
        expect(error.code, 'CODIGO_FUTURO');
        expect(error.requestId, 'req-prueba-001');
        final message = describeApiFailure(error);
        expect(
          message.title,
          'El servidor de OviApp no pudo completar la solicitud.',
        );
        expect(message.title, isNot(contains('CODIGO_FUTURO')));
        expect(message.action, isNot(contains('req-prueba-001')));
        // No reintenta por su cuenta.
        expect(requests, hasLength(1));
      },
    );

    test('el mensaje se decide por código, no por el texto del servidor', () {
      const a = ApiNormalizedError(
        statusCode: 503,
        code: 'SERVICE_UNAVAILABLE',
        message: 'Texto A',
        details: [],
        requestId: 'r1',
      );
      const b = ApiNormalizedError(
        statusCode: 503,
        code: 'SERVICE_UNAVAILABLE',
        message: 'Texto B distinto',
        details: [],
        requestId: 'r2',
      );
      expect(describeApiFailure(a).title, describeApiFailure(b).title);
    });

    test('details que no es lista queda fuera de contrato', () async {
      final client = clientFor(
        (_) => jsonResponse(errorBody(details: {'folio': 'mal'}), 400),
      );
      final result = await client.get('health/') as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.unrecognizedJson);
    });
  });

  group('Fuera de contrato', () {
    test('HTML de un proxy', () async {
      final client = clientFor(
        (_) => http.Response(
          '<html><body>502 Bad Gateway</body></html>',
          502,
          headers: {'content-type': 'text/html'},
        ),
      );
      final result = await client.get('health/') as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.notJson);
      expect(result.statusCode, 502);
      expect(result.requestId, isNull);
    });

    test('JSON no reconocido (health/ sin envoltorio)', () async {
      final client = clientFor(
        (_) => jsonResponse({'status': 'ok'}, 200, requestId: null),
      );
      final result = await client.get('health/') as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.unrecognizedJson);
    });

    test('JSON que no es objeto', () async {
      final client = clientFor((_) => jsonResponse([1, 2], 200));
      final result = await client.get('health/') as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.unrecognizedJson);
      expect(result.requestId, 'req-prueba-001');
    });

    test('success:false sin error', () async {
      final client = clientFor(
        (_) => jsonResponse({
          'success': false,
          'meta': {'request_id': 'req-prueba-001'},
        }, 400),
      );
      final result = await client.get('health/') as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.unrecognizedJson);
    });

    test('200 con success:false', () async {
      final client = clientFor((_) => jsonResponse(errorBody(), 200));
      expect(await client.get('health/'), isA<ApiOutOfContract>());
    });

    test('success:true sin data o sin meta.request_id', () async {
      var client = clientFor(
        (_) => jsonResponse({
          'success': true,
          'meta': {'request_id': 'req-prueba-001'},
        }, 200),
      );
      expect(await client.get('health/'), isA<ApiOutOfContract>());
      client = clientFor(
        (_) => jsonResponse({'success': true, 'data': null}, 200),
      );
      expect(await client.get('health/'), isA<ApiOutOfContract>());
    });

    test('cuerpo ausente en un estado distinto de 204', () async {
      final client = clientFor((_) => http.Response('', 500));
      final result = await client.get('health/') as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.missingBody);
    });
  });

  group('Identificador de solicitud (ADR-001)', () {
    test('éxito con X-Request-ID igual a meta.request_id se acepta', () async {
      final client = clientFor(
        (_) => jsonResponse(
          successBody(null, id: 'req-a'),
          200,
          requestId: 'req-a',
        ),
      );
      final result = await client.get('health/') as ApiSuccess;
      expect(result.requestId, 'req-a');
    });

    test('error con X-Request-ID igual a meta.request_id se acepta', () async {
      final client = clientFor(
        (_) => jsonResponse(errorBody(id: 'req-a'), 400, requestId: 'req-a'),
      );
      final result = await client.get('health/') as ApiNormalizedError;
      expect(result.requestId, 'req-a');
    });

    test('éxito con X-Request-ID distinto queda fuera de contrato', () async {
      final client = clientFor(
        (_) => jsonResponse(
          successBody({'status': 'ok'}, id: 'req-a'),
          200,
          requestId: 'req-b',
        ),
      );
      final result = await client.get('health/') as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.requestIdMismatch);
      expect(result.statusCode, 200);
      // Conserva ambos identificadores para diagnóstico.
      expect(result.requestId, 'req-b');
      expect(result.bodyRequestId, 'req-a');
    });

    test('éxito sin X-Request-ID queda fuera de contrato', () async {
      final client = clientFor(
        (_) => jsonResponse(
          successBody({'status': 'ok'}, id: 'req-a'),
          200,
          requestId: null,
        ),
      );
      final result = await client.get('health/') as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.requestIdMismatch);
      expect(result.requestId, isNull);
      expect(result.bodyRequestId, 'req-a');
    });

    test('error con X-Request-ID distinto queda fuera de contrato', () async {
      final client = clientFor(
        (_) => jsonResponse(errorBody(id: 'req-a'), 409, requestId: 'req-b'),
      );
      final result = await client.get('health/') as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.requestIdMismatch);
      expect(result.statusCode, 409);
      expect(result.requestId, 'req-b');
      expect(result.bodyRequestId, 'req-a');
    });

    test('error sin X-Request-ID queda fuera de contrato', () async {
      final client = clientFor(
        (_) => jsonResponse(errorBody(id: 'req-a'), 503, requestId: null),
      );
      final result = await client.get('health/') as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.requestIdMismatch);
      expect(result.requestId, isNull);
      expect(result.bodyRequestId, 'req-a');
    });

    test(
      'la comparación es exacta: no ignora mayúsculas ni espacios',
      () async {
        var client = clientFor(
          (_) => jsonResponse(
            successBody(null, id: 'req-a'),
            200,
            requestId: 'REQ-A',
          ),
        );
        expect(
          (await client.get('health/') as ApiOutOfContract).problem,
          ApiContractProblem.requestIdMismatch,
        );
        client = clientFor(
          (_) => jsonResponse(
            successBody(null, id: 'req-a '),
            200,
            requestId: 'req-a',
          ),
        );
        expect(
          (await client.get('health/') as ApiOutOfContract).problem,
          ApiContractProblem.requestIdMismatch,
        );
      },
    );

    test('un envoltorio inválido se informa como tal aunque los '
        'identificadores difieran', () async {
      final client = clientFor(
        (_) => jsonResponse(
          {
            'success': true,
            'meta': {'request_id': 'req-a'},
          },
          200,
          requestId: 'req-b',
        ),
      );
      final result = await client.get('health/') as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.unrecognizedJson);
      expect(result.bodyRequestId, isNull);
    });

    test('una discrepancia recibe el mensaje de respuesta no reconocida, '
        'sin identificadores', () async {
      final client = clientFor(
        (_) => jsonResponse(
          successBody(null, id: 'req-a'),
          200,
          requestId: 'req-b',
        ),
      );
      final failure = await client.get('health/') as ApiOutOfContract;
      final message = describeApiFailure(failure);
      expect(
        message.title,
        'El servidor respondió de una forma que esta versión no reconoce.',
      );
      expect(message.title, isNot(contains('req-')));
      expect(message.action, isNot(contains('req-')));
    });
  });

  group('POST', () {
    const body = <String, Object?>{
      'operation_id': '3f2b8c1e-4d5a-4b6c-8d7e-9f0a1b2c3d4e',
      'nombre': 'Rancho Ficticio Ñandú',
      'latitude': 20.5,
      'upp': '007',
    };

    test(
      'usa POST, la URL resuelta, encabezados y cuerpo JSON UTF-8',
      () async {
        final client = clientFor(
          (_) => jsonResponse(successBody({'id': 'x'}), 201),
          token: () => 'token-de-prueba',
        );
        await client.post('ranches/', body: body);
        final request = requests.single;
        expect(request.method, 'POST');
        expect(
          request.url.toString(),
          'https://api-prueba.example.test/api/v1/ranches/',
        );
        expect(
          request.headers['Content-Type'],
          'application/json; charset=utf-8',
        );
        expect(request.headers['Accept'], 'application/json');
        expect(request.headers['Authorization'], 'Bearer token-de-prueba');
        expect(request.bodyBytes, utf8.encode(jsonEncode(body)));
        expect(jsonDecode(utf8.decode(request.bodyBytes)), body);
      },
    );

    test('sin token no envía Authorization', () async {
      final client = clientFor(
        (_) => jsonResponse(successBody(null), 201),
        token: () => null,
      );
      await client.post('ranches/', body: body);
      expect(requests.single.headers.containsKey('Authorization'), isFalse);
    });

    test('201 con data es éxito', () async {
      final client = clientFor(
        (_) => jsonResponse(successBody({'id': 'rancho-1'}), 201),
      );
      final result = await client.post('ranches/', body: body) as ApiSuccess;
      expect(result.statusCode, 201);
      expect(result.data, {'id': 'rancho-1'});
      expect(result.requestId, 'req-prueba-001');
    });

    test('expone meta completo del éxito', () async {
      final client = clientFor(
        (_) => jsonResponse({
          ...successBody([]),
          'meta': {
            'request_id': 'req-prueba-001',
            'pagination': {'page': 1},
          },
        }, 200),
      );
      final result = await client.get('ranches/') as ApiSuccess;
      expect(result.meta['pagination'], {'page': 1});
    });

    test('error normalizado sin reintentar', () async {
      final client = clientFor(
        (_) => jsonResponse(
          errorBody(
            details: [
              {
                'field': 'nombre',
                'code': 'REQUIRED',
                'message': 'Escribe el nombre.',
              },
            ],
          ),
          400,
        ),
      );
      final error =
          await client.post('ranches/', body: body) as ApiNormalizedError;
      expect(error.code, 'VALIDATION_ERROR');
      expect(error.details.single.field, 'nombre');
      expect(requests, hasLength(1));
    });

    test('fuera de contrato', () async {
      final client = clientFor((_) => http.Response('<html>502</html>', 502));
      final result =
          await client.post('ranches/', body: body) as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.notJson);
      expect(requests, hasLength(1));
    });

    test('excepción de red', () async {
      final client = clientFor((_) => throw http.ClientException('sin red'));
      final result =
          await client.post('ranches/', body: body) as ApiTransportError;
      expect(result.problem, ApiTransportProblem.noConnection);
      expect(requests, hasLength(1));
    });

    test('tiempo agotado', () async {
      final client = clientFor(
        (_) => Completer<http.Response>().future,
        timeout: const Duration(milliseconds: 20),
      );
      final result =
          await client.post('ranches/', body: body) as ApiTransportError;
      expect(result.problem, ApiTransportProblem.timeout);
      expect(requests, hasLength(1));
    });

    test('ruta absoluta se rechaza sin enviar nada', () async {
      final client = clientFor((_) => jsonResponse(successBody(null), 201));
      await expectLater(
        client.post('/otra/', body: body),
        throwsA(isA<ArgumentError>()),
      );
      expect(requests, isEmpty);
    });

    group('PATCH', () {
      test(
        'usa PATCH con la misma URL, encabezados y cuerpo que POST',
        () async {
          final client = clientFor(
            (_) => jsonResponse(successBody({'id': 'x'}), 200),
            token: () => 'token-de-prueba',
          );
          await client.post('ranches/', body: body);
          await client.patch('ranches/', body: body);
          final [posted, patched] = requests;
          expect(patched.method, 'PATCH');
          expect(patched.url, posted.url);
          expect(
            patched.url.toString(),
            'https://api-prueba.example.test/api/v1/ranches/',
          );
          for (final header in ['Content-Type', 'Accept', 'Authorization']) {
            expect(
              patched.headers[header],
              posted.headers[header],
              reason: header,
            );
          }
          expect(
            patched.headers['Content-Type'],
            'application/json; charset=utf-8',
          );
          expect(patched.bodyBytes, posted.bodyBytes);
          expect(jsonDecode(utf8.decode(patched.bodyBytes)), body);
        },
      );

      test('un error de transporte se informa igual que en POST', () async {
        final client = clientFor((_) => throw http.ClientException('sin red'));
        final result =
            await client.patch('ranches/', body: body) as ApiTransportError;
        expect(result.problem, ApiTransportProblem.noConnection);
        expect(requests, hasLength(1));
      });
    });
  });

  group('Transporte', () {
    test('excepción de red', () async {
      final client = clientFor(
        (_) => throw http.ClientException('sin red de prueba'),
      );
      final result = await client.get('health/') as ApiTransportError;
      expect(result.problem, ApiTransportProblem.noConnection);
      expect(result.requestId, isNull);
      final message = describeApiFailure(result);
      expect(message.title, isNot(contains('ClientException')));
    });

    test('tiempo agotado', () async {
      final client = clientFor(
        (_) => Completer<http.Response>().future,
        timeout: const Duration(milliseconds: 20),
      );
      final result = await client.get('health/') as ApiTransportError;
      expect(result.problem, ApiTransportProblem.timeout);
    });
  });
}
