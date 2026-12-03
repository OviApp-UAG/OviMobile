// ApiHealthService contra el contrato con respuestas simuladas
// (CONTRATOS_API 1.6.4, 1.6.7, 1.6.13, ADR-001, ADR-002, ADR-003 y ADR-005).
// No es una prueba de integración con OviAPI. Datos ficticios.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/health/api_health_service.dart';
import 'package:ovimobile/features/health/health_models.dart';
import 'package:ovimobile/features/health/health_service.dart';

import '../../support/health_fakes.dart';

const _operationId = healthOperationOne;
const _otherOperation = healthOperationTwo;
const _ranchId = 'f6071829-0601-4f60-9b72-000000000601';
const _requestId = 'req-prueba-sanidad';
final _config =
    ApiConfig.parse('https://api-prueba.example.test') as ApiConfigured;

http.Response envelope(
  Object body,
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
  List<Map<String, Object?>> details = const [],
  String message = 'Mensaje ficticio del servidor.',
}) => envelope({
  'success': false,
  'error': {'code': code, 'message': message, 'details': details},
  'meta': {'request_id': _requestId},
}, status);

Map<String, Object?> receipt(
  String status, {
  String operationId = _operationId,
  String? resourceId = treatmentIdFixture,
}) => {
  'operation_id': operationId,
  'status': status,
  'received_at': '2026-11-23T18:00:00Z',
  'resource_id': resourceId,
  'resource_version': resourceId == null ? null : 1,
};

Map<String, Object?> pagination({
  int page = 1,
  int pageSize = 100,
  int total = 1,
}) {
  final pages = total == 0 ? 1 : (total + pageSize - 1) ~/ pageSize;
  return {
    'page': page,
    'page_size': pageSize,
    'total_items': total,
    'total_pages': pages,
    'has_next': page < pages,
    'has_previous': page > 1,
  };
}

Map<String, Object?> productJson({
  String id = productIdVaccine,
  int version = 2,
  String name = 'Vacuna Ficticia Clostridial',
  String type = 'VACCINE',
  String unit = 'mL',
  Object? route = 'Subcutánea',
}) => {
  'id': id,
  'version': version,
  'nombre': name,
  'tipo': type,
  'unidad': unit,
  'via': route,
};

Map<String, Object?> treatmentRecordJson({
  required String date,
  required String productName,
}) => {
  'id': treatmentIdFixture,
  'version': 1,
  'fecha_efectiva': date,
  'producto_id': productIdVaccine,
  'producto_version': 2,
  'producto_nombre': productName,
  'cantidad': '2.500',
  'unidad': 'mL',
  'via': 'Subcutánea',
  'motivo': 'Prevención de campaña anual',
  'responsable_id': applicatorIdOne,
  'proxima_fecha': null,
  'retiro_carne_dias': null,
  'retiro_leche_dias': null,
};

Map<String, Object?> memberJson({
  required String userId,
  String status = 'ACTIVE',
  Object? name = 'Persona Ficticia',
}) => {'user_id': userId, 'status': status, 'perfil': 'WORKER', 'nombre': name};

/// Aplicación individual creada (Evento/Sanidad), con datos ficticios.
Map<String, Object?> treatmentJson({Map<String, Object?> extra = const {}}) => {
  'id': treatmentIdFixture,
  'version': 1,
  'tipo': 'TREATMENT',
  'animal_id': animalIdOne,
  ...extra,
};

/// Lote creado con sus miembros.
Map<String, Object?> batchJson({
  List<String> animalIds = const [animalIdOne, animalIdThree],
  List<String> excludedIds = const [animalIdTwo],
}) => {
  'id': treatmentIdFixture,
  'version': 1,
  'animal_ids': animalIds,
  'excluded_animal_ids': [
    for (final id in excludedIds) {'animal_id': id, 'motivo': exclusionReason},
  ],
};

void main() {
  late List<http.Request> requests;

  ApiHealthService serviceFor(
    FutureOr<http.Response> Function(http.Request) handler,
  ) {
    requests = [];
    return ApiHealthService(
      ApiClient(
        config: _config,
        httpClient: MockClient((request) async {
          requests.add(request);
          return handler(request);
        }),
        accessTokenProvider: () => 'token-de-prueba',
        timeout: const Duration(seconds: 5),
      ),
    );
  }

  final individual = individualCapture(ranchId: _ranchId);
  final batch = batchCapture(ranchId: _ranchId);

  Future<HealthSubmitResult> submit(
    ApiHealthService service, {
    HealthCapture? capture,
  }) =>
      service.submit(operationId: _operationId, capture: capture ?? individual);

  Map<String, Object?> sentBody() =>
      jsonDecode(utf8.decode(requests.single.bodyBytes))
          as Map<String, Object?>;

  group('GET A/treatments/', () {
    test(
      'consulta cartilla del animal y ordena lo más reciente primero',
      () async {
        final service = serviceFor((request) async {
          final page = int.parse(request.url.queryParameters['page']!);
          return success(
            [
              treatmentRecordJson(
                date: page == 1 ? '2026-10-01' : '2026-11-20',
                productName: page == 1
                    ? 'Producto anterior'
                    : 'Producto reciente',
              ),
            ],
            200,
            meta: {'pagination': pagination(page: page, total: 101)},
          );
        });

        final result = await service.listTreatments(
          ranchId: _ranchId,
          animalId: animalIdOne,
        ) as HealthTreatmentsLoaded;

        expect(requests, hasLength(2));
        expect(requests.first.method, 'GET');
        expect(
          requests.first.url.path,
          '/api/v1/ranches/$_ranchId/animals/$animalIdOne/treatments/',
        );
        expect(requests.map((r) => r.url.queryParameters['page']), ['1', '2']);
        expect(requests.first.url.queryParameters['page_size'], '100');
        expect(result.records.map((r) => r.productName), [
          'Producto reciente',
          'Producto anterior',
        ]);
        expect(result.records.first.quantity, '2.500');
      },
    );

    test('403 no se interpreta como historial vacío', () async {
      final service = serviceFor((_) => failure(403, 'PERMISSION_DENIED'));
      final result = await service.listTreatments(
        ranchId: _ranchId,
        animalId: animalIdOne,
      );
      expect(result, isA<HealthTreatmentsWithheld>());
    });
  });

  group('POST A/treatments/ y R/treatment-batches/', () {
    test('individual: ruta, método y cuerpo exactos; la cantidad viaja como '
        'número JSON', () async {
      final service = serviceFor((_) => success(treatmentJson(), 201));
      await submit(service);
      final request = requests.single;
      expect(request.method, 'POST');
      expect(
        request.url.toString(),
        'https://api-prueba.example.test/api/v1/ranches/$_ranchId/animals/'
        '$animalIdOne/treatments/',
      );
      expect(request.headers['Authorization'], 'Bearer token-de-prueba');
      expect(sentBody(), individual.toRequestBody(_operationId));
      expect(sentBody()['cantidad'], 2.5);
      expect(sentBody()['cantidad'], isA<num>());
      expect(utf8.decode(request.bodyBytes), contains('"cantidad":2.5'));
      expect(sentBody().containsKey('actor_id'), isFalse);
    });

    test('lote: ruta y cuerpo exactos con miembros y exclusiones', () async {
      final service = serviceFor((_) => success(batchJson(), 201));
      final result = await submit(service, capture: batch);
      expect(result, isA<HealthCaptureAccepted>());
      expect(
        requests.single.url.toString(),
        'https://api-prueba.example.test/api/v1/ranches/$_ranchId/'
        'treatment-batches/',
      );
      final body = sentBody();
      expect(body, batch.toRequestBody(_operationId));
      expect(body['animal_ids'], [animalIdOne, animalIdThree]);
      expect(body['excluded_animal_ids'], [
        {'animal_id': animalIdTwo, 'motivo': exclusionReason},
      ]);
      expect(body['cantidad'], 2);
      expect(utf8.decode(requests.single.bodyBytes), contains('"cantidad":2,'));
    });

    test('201 con meta.receipt válido de esta operación: aceptada', () async {
      final service = serviceFor(
        (_) => success(
          treatmentJson(),
          201,
          meta: {'receipt': receipt('CONFIRMED')},
        ),
      );
      final result = await submit(service) as HealthCaptureAccepted;
      expect(result.membersDiffer, isFalse);
      expect(result.supportReference, _requestId);
    });

    test('201 mínimo (id y version, para quien no tiene consulta): '
        'aceptada', () async {
      for (final capture in [individual, batch]) {
        final service = serviceFor(
          (_) => success({'id': treatmentIdFixture, 'version': 1}, 201),
        );
        final result = await submit(service, capture: capture);
        expect(result, isA<HealthCaptureAccepted>());
        expect((result as HealthCaptureAccepted).membersDiffer, isFalse);
      }
    });

    final unknown201 = <String, http.Response Function()>{
      'acuse de otra operación': () => success(
        treatmentJson(),
        201,
        meta: {'receipt': receipt('CONFIRMED', operationId: _otherOperation)},
      ),
      'acuse de otro recurso': () => success(
        treatmentJson(),
        201,
        meta: {'receipt': receipt('CONFIRMED', resourceId: animalIdTwo)},
      ),
      'acuse mal formado': () => success(
        treatmentJson(),
        201,
        meta: {
          'receipt': {'status': 'CONFIRMED'},
        },
      ),
      'data sin id': () => success({'version': 1}, 201),
      'id que no es UUID': () =>
          success({'id': 'aplicacion-1', 'version': 1}, 201),
      'versión cero': () =>
          success({'id': treatmentIdFixture, 'version': 0}, 201),
      'data que no es objeto': () => success([treatmentJson()], 201),
      '200 en vez de 201': () => success(treatmentJson(), 200),
    };
    for (final MapEntry(:key, :value) in unknown201.entries) {
      test('resultado desconocido: $key', () async {
        final result = await submit(serviceFor((_) => value()));
        expect(result, isA<HealthCaptureFailed>());
        expect(
          (result as HealthCaptureFailed).kind,
          HealthFailureKind.outcomeUnknown,
        );
      });
    }

    test('201 de lote cuyos animal_ids difieren de los enviados: '
        'membersDiffer', () async {
      for (final response in [
        batchJson(animalIds: [animalIdOne]),
        batchJson(animalIds: [animalIdOne, animalIdTwo, animalIdThree]),
        batchJson(excludedIds: const []),
        {...batchJson(), 'animal_ids': 'no-es-lista'},
      ]) {
        final service = serviceFor((_) => success(response, 201));
        final result =
            await submit(service, capture: batch) as HealthCaptureAccepted;
        expect(result.membersDiffer, isTrue, reason: '$response');
      }
    });

    test(
      '201 de lote con los mismos miembros en otro orden: no difiere',
      () async {
        final service = serviceFor(
          (_) => success(
            batchJson(animalIds: [animalIdThree, animalIdOne.toUpperCase()]),
            201,
          ),
        );
        final result =
            await submit(service, capture: batch) as HealthCaptureAccepted;
        expect(result.membersDiffer, isFalse);
      },
    );

    test('201 individual de otro animal: membersDiffer', () async {
      final service = serviceFor(
        (_) => success(treatmentJson(extra: {'animal_id': animalIdTwo}), 201),
      );
      final result = await submit(service) as HealthCaptureAccepted;
      expect(result.membersDiffer, isTrue);
    });

    test('202 con acuse UNDER_REVIEW de esta operación: en revisión', () async {
      final service = serviceFor(
        (_) => success(null, 202, meta: {'receipt': receipt('UNDER_REVIEW')}),
      );
      expect(await submit(service), isA<HealthCaptureUnderReview>());
    });

    test('202 sin acuse, con otro estado o de otra operación: resultado '
        'desconocido', () async {
      for (final response in [
        () => success(null, 202),
        () => success(null, 202, meta: {'receipt': receipt('CONFIRMED')}),
        () => success(
          null,
          202,
          meta: {
            'receipt': receipt('UNDER_REVIEW', operationId: _otherOperation),
          },
        ),
      ]) {
        final result =
            await submit(serviceFor((_) => response())) as HealthCaptureFailed;
        expect(result.kind, HealthFailureKind.outcomeUnknown);
      }
    });

    test('400 VALIDATION_ERROR con details: rechazada con el mensaje en su '
        'dato', () async {
      final service = serviceFor(
        (_) => failure(
          400,
          'VALIDATION_ERROR',
          details: [
            {
              'field': 'animal_ids[1]',
              'code': 'INVALID',
              'message': 'Ese animal ya no está en el inventario.',
            },
            {
              'field': 'excluded_animal_ids[0].animal_id',
              'code': 'INVALID',
              'message': 'El excluido no pertenece al rancho.',
            },
            {
              'field': 'cantidad',
              'code': 'INVALID',
              'message': 'La cantidad no es compatible con la unidad.',
            },
            {
              'field': null,
              'code': 'INVALID',
              'message': 'Revisa la captura completa.',
            },
          ],
        ),
      );
      final result =
          await submit(service, capture: batch) as HealthCaptureRejected;
      expect(result.fieldMessages, {
        HealthField.members:
            'Ese animal ya no está en el inventario.\n'
            'El excluido no pertenece al rancho.',
        HealthField.quantity: 'La cantidad no es compatible con la unidad.',
      });
      expect(result.generalMessages, ['Revisa la captura completa.']);
      expect(result.supportReference, _requestId);
    });

    test(
      '400 VALIDATION_ERROR sin details: el mensaje queda como general',
      () async {
        final service = serviceFor(
          (_) =>
              failure(400, 'VALIDATION_ERROR', message: 'Captura no válida.'),
        );
        final result = await submit(service) as HealthCaptureRejected;
        expect(result.fieldMessages, isEmpty);
        expect(result.generalMessages, ['Captura no válida.']);
      },
    );

    test('403: rechazo conocido con healthDeniedMessage', () async {
      final result = await submit(
        serviceFor((_) => failure(403, 'PERMISSION_DENIED')),
      ) as HealthCaptureFailed;
      expect(result.kind, HealthFailureKind.knownRejection);
      expect(result.message, same(healthDeniedMessage));
      expect(result.supportReference, _requestId);
    });

    test('409 STATE_CONFLICT: rechazo conocido con '
        'healthStateConflictMessage, sin nombrar animal', () async {
      final result = await submit(
        serviceFor((_) => failure(409, 'STATE_CONFLICT')),
        capture: batch,
      ) as HealthCaptureFailed;
      expect(result.kind, HealthFailureKind.knownRejection);
      expect(result.message, same(healthStateConflictMessage));
      expect(result.message.title, isNot(contains('OV-')));
      expect(result.message.action, isNot(contains('OV-')));
    });

    test('409 IDEMPOTENCY_CONFLICT: conflicto', () async {
      final result = await submit(
        serviceFor((_) => failure(409, 'IDEMPOTENCY_CONFLICT')),
      );
      expect(result, isA<HealthCaptureConflict>());
    });

    test('401 y 429: no procesada', () async {
      for (final (status, code) in [
        (401, 'AUTHENTICATION_REQUIRED'),
        (429, 'RATE_LIMITED'),
      ]) {
        final result = await submit(
          serviceFor((_) => failure(status, code)),
        ) as HealthCaptureFailed;
        expect(result.kind, HealthFailureKind.notProcessed, reason: '$status');
        expect(result.outcomeUnknown, isFalse);
      }
    });

    test('otros 4xx (404): rechazo conocido', () async {
      final result = await submit(
        serviceFor((_) => failure(404, 'NOT_FOUND')),
      ) as HealthCaptureFailed;
      expect(result.kind, HealthFailureKind.knownRejection);
    });

    test('500, sin conexión y HTML: resultado desconocido', () async {
      for (final handler in <FutureOr<http.Response> Function(http.Request)>[
        (_) => failure(500, 'INTERNAL_ERROR'),
        (_) => failure(503, 'SERVICE_UNAVAILABLE'),
        (_) => throw http.ClientException('sin conexión ficticia'),
        (_) => http.Response(
          '<html>error</html>',
          502,
          headers: {'content-type': 'text/html'},
        ),
        (_) => http.Response(
          '<html>creado</html>',
          201,
          headers: {'content-type': 'text/html'},
        ),
      ]) {
        final result = await submit(serviceFor(handler)) as HealthCaptureFailed;
        expect(result.kind, HealthFailureKind.outcomeUnknown);
        expect(result.outcomeUnknown, isTrue);
      }
    });
  });

  group('GET health-products/', () {
    test('ruta con status=ACTIVE y sin filtro de nombre vacío', () async {
      for (final name in [null, '', '   ']) {
        final service = serviceFor(
          (_) =>
              success([productJson()], 200, meta: {'pagination': pagination()}),
        );
        await service.listProducts(name: name);
        final url = requests.single.url;
        expect(requests.single.method, 'GET');
        expect(url.path, '/api/v1/health-products/');
        expect(url.queryParameters, {
          'status': 'ACTIVE',
          'page': '1',
          'page_size': '100',
        });
      }
    });

    test('filtro nombre codificado solo si no está vacío', () async {
      final service = serviceFor(
        (_) => success([], 200, meta: {'pagination': pagination(total: 0)}),
      );
      final result = await service.listProducts(name: '  Vacuna & Ficticia ');
      expect(
        requests.single.url.queryParameters['nombre'],
        'Vacuna & Ficticia',
      );
      expect(requests.single.url.query, contains('nombre=Vacuna+%26+Ficticia'));
      expect((result as HealthProductsLoaded).products, isEmpty);
    });

    test('deduplica por producto quedándose con la versión más alta', () async {
      final service = serviceFor(
        (_) => success(
          [
            productJson(version: 1, name: 'Vacuna vieja'),
            productJson(version: 3, name: 'Vacuna nueva'),
            productJson(version: 2, name: 'Vacuna intermedia'),
            productJson(
              id: productIdDewormer,
              version: 1,
              name: 'Desparasitante Ficticio',
              type: 'MEDICATION',
              route: null,
            ),
          ],
          200,
          meta: {'pagination': pagination(total: 4)},
        ),
      );
      final result = await service.listProducts() as HealthProductsLoaded;
      expect(result.products, hasLength(2));
      final vaccine = result.products.firstWhere(
        (p) => p.id == productIdVaccine,
      );
      expect(vaccine.version, 3);
      expect(vaccine.name, 'Vacuna nueva');
      expect(result.hasMore, isFalse);
    });

    test('hasMore según meta.pagination', () async {
      final service = serviceFor(
        (_) => success(
          [productJson()],
          200,
          meta: {'pagination': pagination(total: 150)},
        ),
      );
      final result = await service.listProducts() as HealthProductsLoaded;
      expect(result.hasMore, isTrue);
    });

    test('403: catálogo retenido', () async {
      final service = serviceFor((_) => failure(403, 'PERMISSION_DENIED'));
      final result = await service.listProducts();
      expect(result, isA<HealthProductsWithheld>());
      expect((result as HealthProductsWithheld).supportReference, _requestId);
    });

    test('un elemento fuera de contrato invalida la página', () async {
      final service = serviceFor(
        (_) => success(
          [productJson(), productJson(id: 'producto-1')],
          200,
          meta: {'pagination': pagination(total: 2)},
        ),
      );
      expect(await service.listProducts(), isA<HealthProductsFailed>());
    });

    test('sin paginación, 500 o sin conexión: fallo', () async {
      for (final handler in <FutureOr<http.Response> Function(http.Request)>[
        (_) => success([productJson()], 200),
        (_) => failure(500, 'INTERNAL_ERROR'),
        (_) => throw http.ClientException('sin conexión ficticia'),
      ]) {
        expect(
          await serviceFor(handler).listProducts(),
          isA<HealthProductsFailed>(),
        );
      }
    });
  });

  group('GET R/members/ (responsables)', () {
    Future<ApplicatorsResult> load(ApiHealthService service) =>
        service.loadApplicators(ranchId: _ranchId, accountId: healthAccount.id);

    test('ruta con status=ACTIVE; omite a la propia cuenta y estados que no '
        'son ACTIVE; cuenta a quien viene sin nombre', () async {
      final service = serviceFor(
        (_) => success(
          [
            memberJson(userId: healthAccount.id, name: 'Yo misma'),
            memberJson(
              userId: applicatorIdOne,
              name: ' Persona Aplicadora Ficticia ',
            ),
            memberJson(
              userId: applicatorIdTwo,
              status: 'SUSPENDED',
              name: 'Persona Suspendida Ficticia',
            ),
            memberJson(
              userId: 'b2c3d4e5-0203-4b2c-ad3e-000000000203',
              name: null,
            ),
            memberJson(
              userId: 'b2c3d4e5-0204-4b2c-bd3e-000000000204',
              name: '  ',
            ),
          ],
          200,
          meta: {'pagination': pagination(total: 5)},
        ),
      );
      final result = await load(service) as ApplicatorsLoaded;
      expect(requests.single.url.path, '/api/v1/ranches/$_ranchId/members/');
      expect(requests.single.url.queryParameters['status'], 'ACTIVE');
      expect(result.people, hasLength(1));
      expect(result.people.single.userId, applicatorIdOne);
      expect(result.people.single.label, 'Persona Aplicadora Ficticia');
      expect(result.unnamed, 2);
    });

    test('la propia cuenta se omite sin distinguir mayúsculas', () async {
      final service = serviceFor(
        (_) => success(
          [memberJson(userId: healthAccount.id.toUpperCase())],
          200,
          meta: {'pagination': pagination()},
        ),
      );
      final result = await load(service) as ApplicatorsLoaded;
      expect(result.people, isEmpty);
      expect(result.unnamed, 0);
    });

    test('403 y 404: personas retenidas', () async {
      for (final (status, code) in [
        (403, 'PERMISSION_DENIED'),
        (404, 'NOT_FOUND'),
      ]) {
        expect(
          await load(serviceFor((_) => failure(status, code))),
          isA<ApplicatorsWithheld>(),
          reason: '$status',
        );
      }
    });

    test('elemento sin user_id válido, 500 o sin conexión: fallo', () async {
      for (final handler in <FutureOr<http.Response> Function(http.Request)>[
        (_) => success(
          [memberJson(userId: 'persona-1')],
          200,
          meta: {'pagination': pagination()},
        ),
        (_) => failure(500, 'INTERNAL_ERROR'),
        (_) => throw http.ClientException('sin conexión ficticia'),
      ]) {
        expect(await load(serviceFor(handler)), isA<ApplicatorsFailed>());
      }
    });
  });

  group('GET sync/operations/{operation_id}/ (acuse de la captura)', () {
    test('consulta el acuse por el identificador de la operación', () async {
      final service = serviceFor((_) => success(receipt('CONFIRMED'), 200));
      final result = await service.lookupCapture(_operationId) as ReceiptFound;
      expect(requests.single.method, 'GET');
      expect(
        requests.single.url.path,
        '/api/v1/sync/operations/$_operationId/',
      );
      expect(result.receipt.operationId, _operationId);
    });

    test('404 NOT_FOUND: el servidor no tiene acuse', () async {
      final service = serviceFor((_) => failure(404, 'NOT_FOUND'));
      expect(await service.lookupCapture(_operationId), isA<ReceiptAbsent>());
    });

    test('sin conexión: consulta fallida', () async {
      final service = serviceFor(
        (_) => throw http.ClientException('sin conexión ficticia'),
      );
      expect(
        await service.lookupCapture(_operationId),
        isA<ReceiptLookupFailed>(),
      );
    });
  });
}
