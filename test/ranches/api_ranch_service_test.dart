import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/ranches/api_ranch_service.dart';
import 'package:ovimobile/ranches/pending_ranch_creations.dart';
import 'package:ovimobile/ranches/ranch_models.dart';
import 'package:ovimobile/ranches/ranch_service.dart';

const _operationId = '3f2b8c1e-4d5a-4b6c-8d7e-9f0a1b2c3d4e';
const _requestId = 'req-prueba-rancho';
final _config =
    ApiConfig.parse('https://api-prueba.example.test') as ApiConfigured;

RanchDraft minimalDraft() => RanchDraft(
  name: '  Rancho Ficticio  ',
  country: 'mx',
  state: 'Jalisco',
  municipality: 'Municipio Ficticio',
  locality: 'Localidad Ficticia',
  locationDescription: 'A dos kilómetros del entronque ficticio',
  timezone: 'America/Mexico_City',
  upp: '   ',
  address: '',
  latitude: null,
  longitude: '  ',
);

RanchDraft fullDraft() => RanchDraft(
  name: 'Rancho Ficticio',
  country: 'MX',
  state: 'Jalisco',
  municipality: 'Municipio Ficticio',
  locality: 'Localidad Ficticia',
  locationDescription: 'A dos kilómetros del entronque ficticio',
  timezone: 'America/Mexico_City',
  upp: '000123',
  address: 'Camino ficticio s/n',
  latitude: '20.676667',
  longitude: '-103.3475',
);

Map<String, Object?> ranchData({Map<String, Object?> extra = const {}}) => {
  'id': '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f',
  'version': 1,
  'created_at': '2026-11-20T18:00:00Z',
  'updated_at': '2026-11-20T18:00:00Z',
  'nombre': 'Rancho Ficticio',
  'pais': 'MX',
  'estado': 'Jalisco',
  'municipio': 'Municipio Ficticio',
  'localidad': 'Localidad Ficticia',
  'ubicacion_descriptiva': 'A dos kilómetros del entronque ficticio',
  'timezone': 'America/Mexico_City',
  'upp': null,
  'affiliation': null,
  ...extra,
};

http.Response envelope(
  Map<String, Object?> body,
  int status, {
  String? requestId = _requestId,
}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json', 'x-request-id': ?requestId},
);

http.Response success(
  Object? data,
  int status, {
  Map<String, Object?> meta = const {},
}) => envelope({
  'success': true,
  'data': data,
  'meta': {'request_id': _requestId, ...meta},
}, status);

http.Response failure(
  int status,
  String code, {
  String message = 'Mensaje del servidor.',
  List<Map<String, Object?>> details = const [],
}) => envelope({
  'success': false,
  'error': {'code': code, 'message': message, 'details': details},
  'meta': {'request_id': _requestId},
}, status);

Map<String, Object?> detail(String? field, String message) => {
  'field': field,
  'code': 'INVALID_VALUE',
  'message': message,
};

/// Consulta de acuses que solo registra lo que se le pide.
final class _RecordingLookup implements OperationReceiptLookup {
  final List<String> asked = [];

  @override
  Future<ReceiptLookupResult> lookup(String operationId) async {
    asked.add(operationId);
    return const ReceiptAbsent();
  }
}

void main() {
  late List<http.Request> requests;

  ApiRanchService serviceFor(
    FutureOr<http.Response> Function(http.Request) handler, {
    Duration timeout = const Duration(seconds: 5),
  }) {
    requests = [];
    return ApiRanchService(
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

  Map<String, Object?> sentBody(http.Request request) =>
      jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, Object?>;

  group('Solicitud de POST ranches/', () {
    test('ruta, método y encabezados', () async {
      final service = serviceFor((_) => success(ranchData(), 201));
      await service.createRanch(minimalDraft(), operationId: _operationId);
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
      expect(request.headers['Authorization'], 'Bearer token-de-prueba');
    });

    test('cuerpo exacto de un borrador mínimo: los opcionales vacíos no '
        'viajan', () async {
      final service = serviceFor((_) => success(ranchData(), 201));
      await service.createRanch(minimalDraft(), operationId: _operationId);
      expect(sentBody(requests.single), {
        'operation_id': _operationId,
        'nombre': 'Rancho Ficticio',
        'pais': 'MX',
        'estado': 'Jalisco',
        'municipio': 'Municipio Ficticio',
        'localidad': 'Localidad Ficticia',
        'ubicacion_descriptiva': 'A dos kilómetros del entronque ficticio',
        'timezone': 'America/Mexico_City',
      });
    });

    test('cuerpo exacto completo: coordenadas como números y en par', () async {
      final service = serviceFor((_) => success(ranchData(), 201));
      await service.createRanch(fullDraft(), operationId: _operationId);
      final raw = utf8.decode(requests.single.bodyBytes);
      expect(raw, contains('"latitude":20.676667'));
      expect(raw, contains('"longitude":-103.3475'));
      expect(raw, contains('"upp":"000123"'));
      final body = sentBody(requests.single);
      expect(body, {
        'operation_id': _operationId,
        'nombre': 'Rancho Ficticio',
        'pais': 'MX',
        'estado': 'Jalisco',
        'municipio': 'Municipio Ficticio',
        'localidad': 'Localidad Ficticia',
        'ubicacion_descriptiva': 'A dos kilómetros del entronque ficticio',
        'timezone': 'America/Mexico_City',
        'upp': '000123',
        'direccion': 'Camino ficticio s/n',
        'latitude': 20.676667,
        'longitude': -103.3475,
      });
      expect(body['latitude'], isA<num>());
      expect(body['longitude'], isA<num>());
    });

    test(
      'un reintento con el mismo operationId envía el mismo cuerpo',
      () async {
        var calls = 0;
        final service = serviceFor((_) {
          calls++;
          if (calls == 1) {
            throw http.ClientException('respuesta perdida');
          }
          return success(ranchData(), 201);
        });
        final first = await service.createRanch(
          fullDraft(),
          operationId: _operationId,
        );
        expect((first as RanchCreationFailed).outcomeUnknown, isTrue);
        final second = await service.createRanch(
          fullDraft(),
          operationId: _operationId,
        );
        expect(second, isA<RanchCreated>());
        expect(requests, hasLength(2));
        expect(requests[0].bodyBytes, requests[1].bodyBytes);
        expect(sentBody(requests[1])['operation_id'], _operationId);
      },
    );

    test('no reintenta por su cuenta', () async {
      final service = serviceFor((_) => failure(503, 'SERVICE_UNAVAILABLE'));
      await service.createRanch(fullDraft(), operationId: _operationId);
      expect(requests, hasLength(1));
    });
  });

  group('Creado', () {
    test('201 con Rancho válido', () async {
      final service = serviceFor(
        (_) => success(ranchData(extra: {'campo_futuro': 1}), 201),
      );
      final result = await service.createRanch(
        fullDraft(),
        operationId: _operationId,
      ) as RanchCreated;
      expect(result.ranch.id, '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f');
      expect(result.ranch.name, 'Rancho Ficticio');
      expect(result.ranch.affiliation, isNull);
      expect(result.possibleCoincidence, isFalse);
    });

    test('ningún campo de la respuesta activa la advertencia', () async {
      final service = serviceFor(
        (_) => success(
          ranchData(
            extra: {
              'possible_coincidence': true,
              'coincidence': true,
              'warnings': ['COINCIDENCE'],
            },
          ),
          201,
        ),
      );
      final result = await service.createRanch(
        fullDraft(),
        operationId: _operationId,
      ) as RanchCreated;
      expect(result.possibleCoincidence, isFalse);
    });
  });

  group('Respuesta exitosa no reconocida → resultado desconocido', () {
    final unrecognized = describeApiFailure(
      const ApiOutOfContract(
        statusCode: 0,
        problem: ApiContractProblem.unrecognizedJson,
        requestId: null,
      ),
    );

    for (final (label, response) in <(String, http.Response Function())>[
      ('201 con data que no es Rancho', () => success({'id': 'x'}, 201)),
      (
        '201 con Rancho cuyo id no es UUID',
        () => success(ranchData(extra: {'id': 'rancho-1'}), 201),
      ),
      (
        '201 con Rancho sin created_at',
        () => success({...ranchData()}..remove('created_at'), 201),
      ),
      (
        '201 con Rancho de versión 0',
        () => success(ranchData(extra: {'version': 0}), 201),
      ),
      (
        '201 con Rancho de país de tres letras',
        () => success(ranchData(extra: {'pais': 'MEX'}), 201),
      ),
      ('201 con data null', () => success(null, 201)),
      ('201 con lista', () => success([ranchData()], 201)),
      ('200 con Rancho válido', () => success(ranchData(), 200)),
      ('202 con Rancho válido', () => success(ranchData(), 202)),
      (
        '204 sin cuerpo',
        () => http.Response('', 204, headers: {'x-request-id': _requestId}),
      ),
    ]) {
      test(label, () async {
        final service = serviceFor((_) => response());
        final result = await service.createRanch(
          fullDraft(),
          operationId: _operationId,
        ) as RanchCreationFailed;
        expect(result.outcomeUnknown, isTrue);
        expect(result.message.title, unrecognized.title);
        expect(result.message.action, unrecognized.action);
        expect(result.supportReference, _requestId);
      });
    }
  });

  group('Rechazado (400 VALIDATION_ERROR)', () {
    test('detalles por campo y generales', () async {
      final service = serviceFor(
        (_) => failure(
          400,
          'VALIDATION_ERROR',
          message: 'Revisa los datos del rancho.',
          details: [
            detail('nombre', 'El nombre es muy corto.'),
            detail('timezone', 'Elige una zona horaria válida.'),
            detail(null, 'La solicitud no es válida.'),
            detail('campo_desconocido', 'Dato no admitido.'),
            detail('operation_id', 'Identificador inválido.'),
          ],
        ),
      );
      final result = await service.createRanch(
        fullDraft(),
        operationId: _operationId,
      ) as RanchRejected;
      expect(result.fieldMessages, {
        RanchField.name: 'El nombre es muy corto.',
        RanchField.timezone: 'Elige una zona horaria válida.',
      });
      expect(result.generalMessages, [
        'La solicitud no es válida.',
        'Dato no admitido.',
        'Identificador inválido.',
      ]);
    });

    test('varias incidencias del mismo campo se unen en líneas', () async {
      final service = serviceFor(
        (_) => failure(
          400,
          'VALIDATION_ERROR',
          details: [
            detail('latitude', 'Indica la latitud junto con la longitud.'),
            detail('latitude', 'Usa máximo seis decimales.'),
            detail('latitude', 'Usa máximo seis decimales.'),
          ],
        ),
      );
      final result = await service.createRanch(
        fullDraft(),
        operationId: _operationId,
      ) as RanchRejected;
      expect(result.fieldMessages, {
        RanchField.latitude:
            'Indica la latitud junto con la longitud.\n'
            'Usa máximo seis decimales.',
      });
      expect(result.generalMessages, isEmpty);
    });

    test('sin detalles usa el mensaje del error como general', () async {
      final service = serviceFor(
        (_) => failure(
          400,
          'VALIDATION_ERROR',
          message: 'Revisa los datos del rancho.',
        ),
      );
      final result = await service.createRanch(
        fullDraft(),
        operationId: _operationId,
      ) as RanchRejected;
      expect(result.fieldMessages, isEmpty);
      expect(result.generalMessages, ['Revisa los datos del rancho.']);
    });

    test('los resultados no se pueden modificar', () async {
      final service = serviceFor(
        (_) => failure(
          400,
          'VALIDATION_ERROR',
          details: [detail('nombre', 'Mal.'), detail(null, 'General.')],
        ),
      );
      final result = await service.createRanch(
        fullDraft(),
        operationId: _operationId,
      ) as RanchRejected;
      expect(
        () => result.fieldMessages[RanchField.state] = 'x',
        throwsUnsupportedError,
      );
      expect(() => result.generalMessages.add('x'), throwsUnsupportedError);
    });
  });

  group('Fallos con resultado conocido', () {
    for (final (status, code, kind) in [
      (400, 'INVALID_REQUEST', RanchCreationFailureKind.knownRejection),
      // El servidor no procesó la solicitud: se repite la misma más tarde.
      (401, 'AUTHENTICATION_REQUIRED', RanchCreationFailureKind.retryLater),
      (403, 'PERMISSION_DENIED', RanchCreationFailureKind.knownRejection),
      (404, 'NOT_FOUND', RanchCreationFailureKind.knownRejection),
      (409, 'VERSION_CONFLICT', RanchCreationFailureKind.knownRejection),
      (409, 'STATE_CONFLICT', RanchCreationFailureKind.knownRejection),
      (413, 'PAYLOAD_TOO_LARGE', RanchCreationFailureKind.knownRejection),
      (415, 'UNSUPPORTED_MEDIA_TYPE', RanchCreationFailureKind.knownRejection),
      (429, 'RATE_LIMITED', RanchCreationFailureKind.retryLater),
      (409, 'CODIGO_FUTURO', RanchCreationFailureKind.knownRejection),
      // Mismo código con otro estado: no es el rechazo de formulario.
      (409, 'VALIDATION_ERROR', RanchCreationFailureKind.knownRejection),
    ]) {
      test('$status $code → ${kind.name}', () async {
        final service = serviceFor(
          (_) => failure(
            status,
            code,
            details: [detail('nombre', 'No debe asociarse al campo.')],
          ),
        );
        final result = await service.createRanch(
          fullDraft(),
          operationId: _operationId,
        ) as RanchCreationFailed;
        expect(result.kind, kind);
        expect(result.outcomeUnknown, isFalse);
        expect(result.supportReference, _requestId);
        final expected = describeApiFailure(
          ApiNormalizedError(
            statusCode: status,
            code: code,
            message: 'x',
            details: const [],
            requestId: 'x',
          ),
        );
        expect(result.message.title, expected.title);
        expect(result.message.title, isNot(contains(code)));
      });
    }

    test('409 IDEMPOTENCY_CONFLICT no es un rechazo conocido: conserva el '
        'resultado del primer envío', () async {
      final service = serviceFor((_) => failure(409, 'IDEMPOTENCY_CONFLICT'));
      final result = await service.createRanch(
        fullDraft(),
        operationId: _operationId,
      );
      expect(result, isA<RanchCreationConflict>());
      final conflict = result as RanchCreationConflict;
      final catalog = describeErrorCode('IDEMPOTENCY_CONFLICT');
      expect(conflict.message.title, catalog.title);
      expect(conflict.message.action, catalog.action);
      expect(conflict.supportReference, _requestId);
      // El catálogo no afirma que el rancho no se creó.
      expect(
        '${catalog.title} ${catalog.action}',
        isNot(contains('no se creó')),
      );
    });

    test('IDEMPOTENCY_CONFLICT tiene un mensaje propio en lenguaje llano', () {
      final message = describeApiFailure(
        const ApiNormalizedError(
          statusCode: 409,
          code: 'IDEMPOTENCY_CONFLICT',
          message: 'x',
          details: [],
          requestId: 'r',
        ),
      );
      expect(
        message.title,
        'Esta operación ya se había enviado antes con otros datos.',
      );
      expect(message.action, contains('no se guardaron'));
      expect('${message.title}${message.action}', isNot(contains('_')));
    });
  });

  group('Resultado desconocido', () {
    for (final (status, code) in [
      (500, 'INTERNAL_ERROR'),
      (503, 'SERVICE_UNAVAILABLE'),
      (502, 'CODIGO_FUTURO'),
    ]) {
      test('$status $code normalizado', () async {
        final service = serviceFor((_) => failure(status, code));
        final result = await service.createRanch(
          fullDraft(),
          operationId: _operationId,
        ) as RanchCreationFailed;
        expect(result.outcomeUnknown, isTrue);
        expect(result.supportReference, _requestId);
      });
    }

    test('sin conexión', () async {
      final service = serviceFor((_) => throw http.ClientException('sin red'));
      final result = await service.createRanch(
        fullDraft(),
        operationId: _operationId,
      ) as RanchCreationFailed;
      expect(result.outcomeUnknown, isTrue);
      expect(result.supportReference, isNull);
      expect(
        result.message.title,
        'No fue posible comunicarse con el servidor de OviApp.',
      );
    });

    test('tiempo agotado', () async {
      final service = serviceFor(
        (_) => Completer<http.Response>().future,
        timeout: const Duration(milliseconds: 20),
      );
      final result = await service.createRanch(
        fullDraft(),
        operationId: _operationId,
      ) as RanchCreationFailed;
      expect(result.outcomeUnknown, isTrue);
      expect(
        result.message.title,
        'El servidor de OviApp tardó demasiado en responder.',
      );
    });

    test('HTML de un proxy', () async {
      final service = serviceFor((_) => http.Response('<html>502</html>', 502));
      final result = await service.createRanch(
        fullDraft(),
        operationId: _operationId,
      ) as RanchCreationFailed;
      expect(result.outcomeUnknown, isTrue);
      expect(result.supportReference, isNull);
    });

    test('201 con X-Request-ID distinto conserva la referencia del '
        'encabezado', () async {
      final service = serviceFor(
        (_) => envelope({
          'success': true,
          'data': ranchData(),
          'meta': {'request_id': 'req-cuerpo'},
        }, 201),
      );
      final result = await service.createRanch(
        fullDraft(),
        operationId: _operationId,
      ) as RanchCreationFailed;
      expect(result.outcomeUnknown, isTrue);
      expect(result.supportReference, _requestId);
    });
  });

  group('Con PendingRanchCreations: tiempo agotado y luego otra respuesta', () {
    // El primer POST agota el tiempo (el servidor pudo crear el rancho).
    // Cada reintento consulta primero el acuse (GET), que aquí responde 404:
    // el servidor no tiene resultado. Solo entonces se reenvía, y el
    // reintento recibe [status]. Ninguna de estas respuestas dice qué pasó
    // con el primer envío: el alta se conserva y el siguiente reintento
    // manda exactamente el mismo cuerpo.
    for (final (status, code) in [
      (401, 'AUTHENTICATION_REQUIRED'),
      (403, 'PERMISSION_DENIED'),
      (404, 'NOT_FOUND'),
      (409, 'STATE_CONFLICT'),
      (429, 'RATE_LIMITED'),
    ]) {
      test('$status $code conserva el alta en duda', () async {
        var calls = 0;
        final service = serviceFor((request) {
          if (request.method == 'GET') {
            return failure(404, 'NOT_FOUND');
          }
          calls++;
          return switch (calls) {
            1 => Completer<http.Response>().future,
            2 => failure(status, code),
            _ => success(ranchData(), 201),
          };
        }, timeout: const Duration(milliseconds: 20));
        final creations = PendingRanchCreations();
        addTearDown(creations.dispose);

        final first = await creations.create(
          service,
          accountId: 'cuenta-ficticia',
          draft: fullDraft(),
        );
        expect((first as RanchCreationFailed).outcomeUnknown, isTrue);
        final pending = creations.pendingFor('cuenta-ficticia')!;
        expect(pending.inDoubt, isTrue);

        final second = await creations.retry(
          service,
          accountId: 'cuenta-ficticia',
        );
        expect((second as RanchCreationFailed).outcomeUnknown, isFalse);
        final kept = creations.pendingFor('cuenta-ficticia')!;
        expect(kept.operationId, pending.operationId);
        expect(kept.inDoubt, isTrue);

        final third = await creations.retry(
          service,
          accountId: 'cuenta-ficticia',
        );
        expect(third, isA<RanchCreated>());
        expect(creations.pendingFor('cuenta-ficticia'), isNull);
        // Cada reenvío va precedido de la consulta de su acuse.
        expect(requests.map((request) => request.method), [
          'POST',
          'GET',
          'POST',
          'GET',
          'POST',
        ]);
        for (final lookup in [requests[1], requests[3]]) {
          expect(
            lookup.url.toString(),
            'https://api-prueba.example.test/api/v1/sync/operations/'
            '${pending.operationId}/',
          );
        }
        expect(requests[2].bodyBytes, requests[0].bodyBytes);
        expect(requests[4].bodyBytes, requests[0].bodyBytes);
        expect(sentBody(requests[4])['operation_id'], pending.operationId);
      });
    }

    test('tiempo agotado y el acuse existe: se aplica sin reenviar', () async {
      const ranchId = '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f';
      late String operationId;
      final service = serviceFor((request) {
        if (request.method == 'GET') {
          return success({
            'operation_id': operationId,
            'status': 'CONFIRMED',
            'received_at': '2026-11-20T18:00:00Z',
            'resource_id': ranchId,
            'resource_version': 1,
          }, 200);
        }
        return Completer<http.Response>().future;
      }, timeout: const Duration(milliseconds: 20));
      final creations = PendingRanchCreations();
      addTearDown(creations.dispose);

      await creations.create(
        service,
        accountId: 'cuenta-ficticia',
        draft: fullDraft(),
      );
      operationId = creations.pendingFor('cuenta-ficticia')!.operationId;

      final result = await creations.retry(
        service,
        accountId: 'cuenta-ficticia',
      );
      expect((result as RanchCreated).ranch.id, ranchId);
      expect(result.ranch.name, fullDraft().name);
      expect(creations.pendingFor('cuenta-ficticia'), isNull);
      // Un solo POST: el acuse bastó.
      expect(requests.map((request) => request.method), ['POST', 'GET']);
    });

    test('tiempo agotado y la consulta del acuse falla: no se reenvía y el '
        'alta se conserva', () async {
      final service = serviceFor((request) {
        if (request.method == 'GET') {
          return failure(503, 'SERVICE_UNAVAILABLE');
        }
        return Completer<http.Response>().future;
      }, timeout: const Duration(milliseconds: 20));
      final creations = PendingRanchCreations();
      addTearDown(creations.dispose);

      await creations.create(
        service,
        accountId: 'cuenta-ficticia',
        draft: fullDraft(),
      );
      final pending = creations.pendingFor('cuenta-ficticia')!;
      final result = await creations.retry(
        service,
        accountId: 'cuenta-ficticia',
      );
      expect(
        (result as RanchCreationFailed).kind,
        RanchCreationFailureKind.resultUnavailable,
      );
      final kept = creations.pendingFor('cuenta-ficticia')!;
      expect(kept.operationId, pending.operationId);
      expect(kept.inDoubt, isTrue);
      expect(requests.map((request) => request.method), ['POST', 'GET']);
    });

    test('lookupCreation usa la consulta de acuses compartida', () async {
      final lookup = _RecordingLookup();
      final service = ApiRanchService(
        ApiClient(
          config: _config,
          httpClient: MockClient((_) async => failure(500, 'INTERNAL_ERROR')),
        ),
        receipts: lookup,
      );
      expect(await service.lookupCreation(_operationId), isA<ReceiptAbsent>());
      expect(lookup.asked, [_operationId]);
    });

    for (final (status, code) in [
      (401, 'AUTHENTICATION_REQUIRED'),
      (429, 'RATE_LIMITED'),
    ]) {
      test('$status $code en el primer envío también conserva el alta, sin '
          'marcarla en duda', () async {
        var calls = 0;
        final service = serviceFor((_) {
          calls++;
          return calls == 1 ? failure(status, code) : success(ranchData(), 201);
        });
        final creations = PendingRanchCreations();
        addTearDown(creations.dispose);

        await creations.create(
          service,
          accountId: 'cuenta-ficticia',
          draft: fullDraft(),
        );
        final pending = creations.pendingFor('cuenta-ficticia')!;
        expect(pending.inDoubt, isFalse);
        await creations.retry(service, accountId: 'cuenta-ficticia');
        expect(requests, hasLength(2));
        expect(requests[1].bodyBytes, requests[0].bodyBytes);
        expect(sentBody(requests[1])['operation_id'], pending.operationId);
        expect(creations.pendingFor('cuenta-ficticia'), isNull);
      });
    }

    test('403 en el primer envío retira el alta', () async {
      final service = serviceFor((_) => failure(403, 'PERMISSION_DENIED'));
      final creations = PendingRanchCreations();
      addTearDown(creations.dispose);
      await creations.create(
        service,
        accountId: 'cuenta-ficticia',
        draft: fullDraft(),
      );
      expect(creations.pendingFor('cuenta-ficticia'), isNull);
    });
  });

  group('GET ranches/', () {
    Map<String, Object?> pagination({
      int page = 1,
      int pageSize = 25,
      int totalItems = 1,
      int? totalPages,
      bool? hasNext,
      bool? hasPrevious,
    }) {
      final pages =
          totalPages ??
          (totalItems == 0 ? 1 : (totalItems + pageSize - 1) ~/ pageSize);
      return {
        'pagination': {
          'page': page,
          'page_size': pageSize,
          'total_items': totalItems,
          'total_pages': pages,
          'has_next': hasNext ?? page < pages,
          'has_previous': hasPrevious ?? page > 1,
        },
      };
    }

    test('envía page y page_size explícitos con GET', () async {
      final service = serviceFor(
        (_) => success([ranchData()], 200, meta: pagination()),
      );
      await service.listRanches();
      expect(requests.single.method, 'GET');
      expect(
        requests.single.url.toString(),
        'https://api-prueba.example.test/api/v1/ranches/?page=1&page_size=25',
      );
    });

    test('lee la página y la paginación', () async {
      final service = serviceFor(
        (_) => success(
          [
            ranchData(),
            ranchData(
              extra: {
                'id': '1b2c3d4e-5f60-4718-8293-a4b5c6d7e8f9',
                'nombre': 'Otro',
              },
            ),
          ],
          200,
          meta: pagination(page: 2, pageSize: 2, totalItems: 5),
        ),
      );
      final result =
          await service.listRanches(page: 2, pageSize: 2) as RanchListLoaded;
      expect(result.ranches.map((r) => r.name), ['Rancho Ficticio', 'Otro']);
      expect(result.pagination.totalItems, 5);
      expect(result.pagination.totalPages, 3);
      expect(result.pagination.hasNext, isTrue);
      expect(result.pagination.hasPrevious, isTrue);
    });

    test('lista vacía', () async {
      final service = serviceFor(
        (_) => success([], 200, meta: pagination(totalItems: 0)),
      );
      final result = await service.listRanches() as RanchListLoaded;
      expect(result.ranches, isEmpty);
      expect(result.pagination.totalPages, 1);
    });

    for (final (label, response) in <(String, http.Response Function())>[
      ('sin pagination', () => success([ranchData()], 200)),
      (
        'data que no es lista',
        () => success({'results': []}, 200, meta: pagination()),
      ),
      (
        'un elemento que no es Rancho',
        () => success(
          [
            ranchData(),
            {'id': 'x'},
          ],
          200,
          meta: pagination(),
        ),
      ),
      (
        'página distinta de la pedida',
        () => success([ranchData()], 200, meta: pagination(page: 2)),
      ),
      (
        'total_pages incoherente',
        () => success([ranchData()], 200, meta: pagination(totalPages: 4)),
      ),
      (
        'has_next incoherente',
        () => success([ranchData()], 200, meta: pagination(hasNext: true)),
      ),
      ('estado 201', () => success([ranchData()], 201, meta: pagination())),
    ]) {
      test('no reconocido: $label', () async {
        final service = serviceFor((_) => response());
        final result = await service.listRanches() as RanchListFailed;
        expect(result.supportReference, _requestId);
      });
    }

    test('no reconocido: más registros que page_size', () async {
      final service = serviceFor(
        (_) => success(
          [ranchData(), ranchData()],
          200,
          meta: pagination(pageSize: 1, totalItems: 30),
        ),
      );
      expect(await service.listRanches(pageSize: 1), isA<RanchListFailed>());
    });

    test('404 por página fuera de rango', () async {
      final service = serviceFor((_) => failure(404, 'NOT_FOUND'));
      final result = await service.listRanches(page: 9) as RanchListFailed;
      expect(result.message.title, 'No se encontró la información solicitada.');
      expect(result.supportReference, _requestId);
    });

    test('parámetros fuera de ADR-003 se rechazan sin enviar nada', () async {
      final service = serviceFor((_) => success([], 200));
      await expectLater(service.listRanches(page: 0), throwsArgumentError);
      await expectLater(
        service.listRanches(pageSize: 101),
        throwsArgumentError,
      );
      await expectLater(service.listRanches(pageSize: 0), throwsArgumentError);
      expect(requests, isEmpty);
    });
  });
}
