// ApiAnimalService contra el contrato con respuestas simuladas
// (CONTRATOS_API 1.6.3, 1.6.4, 1.6.5, 1.6.13, ADR-001, ADR-002, ADR-003 y
// ADR-005). No es una prueba de integración con OviAPI.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/animals/animal_catalogs.dart';
import 'package:ovimobile/features/animals/animal_draft.dart';
import 'package:ovimobile/features/animals/animal_models.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/animals/api_animal_service.dart';

import '../../support/animal_fakes.dart';

const _operationId = '5e6f7081-0001-4e5f-8a61-000000000040';
const _otherOperation = '5e6f7081-0002-4e5f-8a61-000000000041';
const _ranchId = '6f708192-0001-4f60-9b72-000000000050';
const _requestId = 'req-prueba-animal';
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
}) => envelope({
  'success': false,
  'error': {
    'code': code,
    'message': 'Mensaje del servidor.',
    'details': details,
  },
  'meta': {'request_id': _requestId},
}, status);

Map<String, Object?> receipt(
  String status, {
  String operationId = _operationId,
  String? resourceId,
}) => {
  'operation_id': operationId,
  'status': status,
  'received_at': '2026-11-23T18:00:00Z',
  'resource_id': resourceId,
  'resource_version': resourceId == null ? null : 1,
};

Map<String, Object?> pagination({
  int page = 1,
  int pageSize = 25,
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

void main() {
  late List<http.Request> requests;

  ApiAnimalService serviceFor(
    FutureOr<http.Response> Function(http.Request) handler, {
    Duration timeout = const Duration(seconds: 5),
  }) {
    requests = [];
    return ApiAnimalService(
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

  Future<AnimalRegistrationResult> register(
    ApiAnimalService service, {
    AnimalRegistrationDraft? draft,
  }) => service.registerAnimal(
    ranchId: _ranchId,
    draft: draft ?? completeDraft(),
    operationId: _operationId,
    responsibleId: responsibleIdFixture,
  );

  group('POST R/animals/', () {
    test('ruta, método, encabezados y cuerpo', () async {
      final service = serviceFor(
        (_) => success(animalJson(folio: 'OV-010'), 201),
      );
      await register(service);
      final request = requests.single;
      expect(request.method, 'POST');
      expect(
        request.url.toString(),
        'https://api-prueba.example.test/api/v1/ranches/$_ranchId/animals/',
      );
      expect(
        request.headers['Content-Type'],
        'application/json; charset=utf-8',
      );
      expect(request.headers['Authorization'], 'Bearer token-de-prueba');
      final body = jsonDecode(utf8.decode(request.bodyBytes)) as Map;
      expect(body['operation_id'], _operationId);
      expect(body['motivo_ingreso'], 'PURCHASE');
      expect(body['propietario_id'], responsibleIdFixture);
      expect(body.containsKey('evidence_ids'), isFalse);
      expect(
        body,
        completeDraft().toJson(
          operationId: _operationId,
          responsibleId: responsibleIdFixture,
        ),
      );
    });

    test(
      '201 con Animal válido y folio igual (sin distinguir mayúsculas)',
      () async {
        final service = serviceFor(
          (_) => success(
            animalJson(folio: 'ov-010', quality: 'EVIDENCE_PENDING'),
            201,
            meta: {
              'receipt': receipt('EVIDENCE_PENDING', resourceId: animalIdOne),
            },
          ),
        );
        final result = await register(service);
        expect(result, isA<AnimalRegistered>());
        expect(
          (result as AnimalRegistered).animal.quality,
          RecordQuality.evidencePending,
        );
      },
    );

    final unknown201 = <String, http.Response Function()>{
      'otro folio': () => success(animalJson(folio: 'OV-011'), 201),
      'Animal fuera de contrato': () =>
          success(animalJson(folio: 'OV-010', id: 'animal-ejemplo-1'), 201),
      'acuse mal formado': () => success(
        animalJson(folio: 'OV-010'),
        201,
        meta: {
          'receipt': {'status': 'CONFIRMED'},
        },
      ),
      'acuse de otra operación': () => success(
        animalJson(folio: 'OV-010'),
        201,
        meta: {'receipt': receipt('CONFIRMED', operationId: _otherOperation)},
      ),
      'acuse de otro recurso': () => success(
        animalJson(folio: 'OV-010'),
        201,
        meta: {'receipt': receipt('CONFIRMED', resourceId: animalIdTwo)},
      ),
      '200 en vez de 201': () => success(animalJson(folio: 'OV-010'), 200),
      'HTML de un proxy': () => http.Response('<html>error</html>', 502),
      'X-Request-ID distinto': () => http.Response(
        jsonEncode({
          'success': true,
          'data': animalJson(folio: 'OV-010'),
          'meta': {'request_id': _requestId},
        }),
        201,
        headers: {'x-request-id': 'otro-id'},
      ),
    };
    for (final MapEntry(:key, :value) in unknown201.entries) {
      test('resultado desconocido: $key', () async {
        final result = await register(serviceFor((_) => value()));
        expect(result, isA<AnimalRegistrationFailed>());
        expect((result as AnimalRegistrationFailed).outcomeUnknown, isTrue);
      });
    }

    test('202 con acuse UNDER_REVIEW de esta operación: en revisión', () async {
      final service = serviceFor(
        (_) => success(null, 202, meta: {'receipt': receipt('UNDER_REVIEW')}),
      );
      final result = await register(service);
      expect(result, isA<AnimalRegistrationUnderReview>());
      expect((result as AnimalRegistrationUnderReview).folio, 'OV-010');
    });

    test('202 sin acuse o de otra operación: resultado desconocido', () async {
      for (final response in [
        () => success(null, 202),
        () => success(
          null,
          202,
          meta: {
            'receipt': receipt('UNDER_REVIEW', operationId: _otherOperation),
          },
        ),
      ]) {
        final result = await register(serviceFor((_) => response()));
        expect((result as AnimalRegistrationFailed).outcomeUnknown, isTrue);
      }
    });

    test('409 ANIMAL_FOLIO_CONFLICT: rechazo conocido en el folio, sin '
        'datos de la otra ficha', () async {
      final service = serviceFor(
        (_) => failure(
          409,
          'ANIMAL_FOLIO_CONFLICT',
          details: [
            {
              'field': 'folio',
              'code': 'ALREADY_EXISTS',
              'message': 'Elige otro folio.',
            },
          ],
        ),
      );
      final result = await register(service) as AnimalRegistrationRejected;
      expect(result.folioConflict, isTrue);
      expect(result.fieldMessages, {
        AnimalFormField.folio:
            'Ese folio ya está ocupado en este rancho. Elige otro.',
      });
      expect(result.supportReference, _requestId);
    });

    test('400 VALIDATION_ERROR: incidencias por campo, faltantes por índice '
        'y el resto en general', () async {
      final draft = AnimalRegistrationDraft(
        folio: 'OV-010',
        sex: AnimalSex.undetermined,
        sexReason: 'No se pudo revisar al recibirlo',
        breedCode: 'PRUEBA_PELIBUEY',
        colorCode: 'PRUEBA_BLANCO',
        entryReason: EntryReason.purchase,
        entryDate: '2026-11-01',
        birthKind: BirthInfoKind.exact,
        birthDate: '2024-02-10',
        weightKind: WeightInfoKind.measured,
        weight: '45.5',
        weightDate: '2026-11-01',
        mother: const ParentInput(
          choice: ParentChoice.unknown,
          reason: 'Comprada sin registro de la madre',
        ),
        father: const ParentInput(
          choice: ParentChoice.unknown,
          reason: 'Comprada sin registro del padre',
        ),
        ownerId: responsibleIdFixture,
      );
      Map<String, Object?> detail(String? field, String message) => {
        'field': field,
        'code': 'INVALID_VALUE',
        'message': message,
      };
      final service = serviceFor(
        (_) => failure(
          400,
          'VALIDATION_ERROR',
          details: [
            detail('raza_codigo', 'Raza no vigente.'),
            detail('faltantes[0].motivo', 'Motivo insuficiente.'),
            detail('madre.motivo', 'Motivo de la madre insuficiente.'),
            detail('propietario_id', 'No es dueño del rancho.'),
            detail('evidence_ids', 'Falta evidencia.'),
            detail(null, 'Revisa la solicitud.'),
          ],
        ),
      );
      final result =
          await register(service, draft: draft) as AnimalRegistrationRejected;
      expect(result.folioConflict, isFalse);
      expect(result.fieldMessages, {
        AnimalFormField.breed: 'Raza no vigente.',
        AnimalFormField.sexReason: 'Motivo insuficiente.',
        AnimalFormField.motherReason: 'Motivo de la madre insuficiente.',
        AnimalFormField.ownerConfirmed: 'No es dueño del rancho.',
      });
      expect(result.generalMessages, [
        'Falta evidencia.',
        'Revisa la solicitud.',
      ]);
    });

    test('409 IDEMPOTENCY_CONFLICT: resultado propio, no rechazo', () async {
      final result = await register(
        serviceFor((_) => failure(409, 'IDEMPOTENCY_CONFLICT')),
      );
      expect(result, isA<AnimalRegistrationConflict>());
    });

    test('403, 404 y 409 de estado: rechazo conocido de esta solicitud, con '
        'el catálogo de mensajes', () async {
      for (final (status, code, title) in [
        (
          403,
          'PERMISSION_DENIED',
          'No tienes permiso para esta acción en el rancho activo.',
        ),
        (404, 'NOT_FOUND', 'No se encontró la información solicitada.'),
        (
          409,
          'STATE_CONFLICT',
          'El servidor de OviApp no pudo completar la solicitud.',
        ),
      ]) {
        final result = await register(
          serviceFor((_) => failure(status, code)),
        ) as AnimalRegistrationFailed;
        expect(result.kind, AnimalRegistrationFailureKind.knownRejection);
        expect(result.outcomeUnknown, isFalse);
        expect(result.message.title, title);
      }
    });

    test('401 y 429: el servidor no procesó la solicitud', () async {
      for (final (status, code, title) in [
        (401, 'AUTHENTICATION_REQUIRED', 'Tu acceso ya no es válido.'),
        (
          429,
          'RATE_LIMITED',
          'Se hicieron demasiadas solicitudes en poco tiempo.',
        ),
      ]) {
        final result = await register(
          serviceFor((_) => failure(status, code)),
        ) as AnimalRegistrationFailed;
        expect(result.kind, AnimalRegistrationFailureKind.notProcessed);
        expect(result.outcomeUnknown, isFalse);
        expect(result.message.title, title);
      }
    });

    test('5xx, sin conexión y tiempo agotado: resultado desconocido', () async {
      for (final handler in <FutureOr<http.Response> Function(http.Request)>[
        (_) => failure(500, 'INTERNAL_ERROR'),
        (_) => failure(503, 'SERVICE_UNAVAILABLE'),
        (_) => throw http.ClientException('sin red'),
      ]) {
        final result =
            await register(serviceFor(handler)) as AnimalRegistrationFailed;
        expect(result.outcomeUnknown, isTrue);
      }
      final slow = serviceFor(
        (_) => Future.delayed(
          const Duration(milliseconds: 50),
          () => success(animalJson(folio: 'OV-010'), 201),
        ),
        timeout: const Duration(milliseconds: 1),
      );
      final result = await register(slow) as AnimalRegistrationFailed;
      expect(result.outcomeUnknown, isTrue);
    });
  });

  group('GET R/animals/', () {
    test('consulta paginada por folio, con filtro exacto codificado', () async {
      final service = serviceFor(
        (_) => success(
          [animalJson(folio: 'ov-001')],
          200,
          meta: {'pagination': pagination()},
        ),
      );
      final result = await service.listAnimals(
        ranchId: _ranchId,
        folio: ' OV-001 ',
      );
      expect(result, isA<AnimalListLoaded>());
      final url = requests.single.url;
      expect(requests.single.method, 'GET');
      expect(url.path, '/api/v1/ranches/$_ranchId/animals/');
      expect(url.queryParameters, {
        'page': '1',
        'page_size': '25',
        'ordering': 'folio',
        'folio': 'OV-001',
      });
    });

    test('sin filtro no envía folio', () async {
      final service = serviceFor(
        (_) => success([], 200, meta: {'pagination': pagination(total: 0)}),
      );
      final result = await service.listAnimals(ranchId: _ranchId, page: 1);
      expect((result as AnimalListLoaded).animals, isEmpty);
      expect(result.pagination.totalItems, 0);
      expect(requests.single.url.queryParameters.containsKey('folio'), isFalse);
    });

    test('rechaza filtros o páginas fuera del contrato antes de pedir', () {
      final service = serviceFor((_) => success([], 200));
      expect(
        () => service.listAnimals(ranchId: _ranchId, folio: 'OV 1'),
        throwsArgumentError,
      );
      expect(
        () => service.listAnimals(ranchId: _ranchId, pageSize: 101),
        throwsArgumentError,
      );
    });

    final outOfContract = <String, http.Response Function()>{
      'sin paginación': () => success([animalJson()], 200),
      'paginación incoherente': () => success(
        [animalJson()],
        200,
        meta: {
          'pagination': {...pagination(), 'total_pages': 3},
        },
      ),
      'otra página': () => success(
        [animalJson()],
        200,
        meta: {'pagination': pagination(page: 2, total: 30)},
      ),
      'otro tamaño': () => success(
        [animalJson()],
        200,
        meta: {'pagination': pagination(pageSize: 10)},
      ),
      'página incompleta con siguiente': () => success(
        [animalJson()],
        200,
        meta: {'pagination': pagination(total: 30)},
      ),
      'un elemento fuera de contrato': () => success(
        [
          animalJson(),
          {'id': 'x'},
        ],
        200,
        meta: {'pagination': pagination(total: 2)},
      ),
      'resultados envueltos en un objeto': () => success(
        {
          'results': [animalJson()],
        },
        200,
        meta: {'pagination': pagination()},
      ),
    };
    for (final MapEntry(:key, :value) in outOfContract.entries) {
      test('fuera de contrato: $key', () async {
        final result = await serviceFor((_) => value())
            .listAnimals(ranchId: _ranchId);
        expect(result, isA<AnimalListFailed>());
      });
    }

    test('un folio distinto al filtrado es fuera de contrato', () async {
      final service = serviceFor(
        (_) => success(
          [animalJson(folio: 'OV-002')],
          200,
          meta: {'pagination': pagination()},
        ),
      );
      expect(
        await service.listAnimals(ranchId: _ranchId, folio: 'OV-001'),
        isA<AnimalListFailed>(),
      );
    });

    test(
      '404 en una página posterior: se distingue para volver al inicio',
      () async {
        final service = serviceFor((_) => failure(404, 'NOT_FOUND'));
        final result = await service.listAnimals(
          ranchId: _ranchId,
          page: 3,
        ) as AnimalListFailed;
        expect(result.pageNotFound, isTrue);
        expect(result.supportReference, _requestId);
      },
    );

    test('403 con mensaje del catálogo y referencia', () async {
      final result = await serviceFor(
        (_) => failure(403, 'PERMISSION_DENIED'),
      ).listAnimals(ranchId: _ranchId) as AnimalListFailed;
      expect(result.pageNotFound, isFalse);
      expect(
        result.message.title,
        'No tienes permiso para esta acción en el rancho activo.',
      );
    });
  });

  group('GET A/', () {
    test('ruta y ficha válida', () async {
      final service = serviceFor((_) => success(animalJson(), 200));
      final result = await service.fetchAnimal(
        ranchId: _ranchId,
        animalId: animalIdOne,
      );
      expect((result as AnimalDetailLoaded).animal.id, animalIdOne);
      expect(
        requests.single.url.path,
        '/api/v1/ranches/$_ranchId/animals/$animalIdOne/',
      );
    });

    test('otra identidad o ficha inválida: fuera de contrato', () async {
      for (final data in [
        animalJson(id: animalIdTwo),
        {'folio': 'OV-001'},
      ]) {
        final result = await serviceFor((_) => success(data, 200))
            .fetchAnimal(ranchId: _ranchId, animalId: animalIdOne);
        expect(result, isA<AnimalDetailFailed>());
      }
    });
  });

  group('GET catalogs/', () {
    test('pide el tipo y lee la lista', () async {
      final service = serviceFor(
        (_) => success([
          {
            'codigo': 'PRUEBA_PELIBUEY',
            'nombre': 'Pelibuey',
            'version': '1',
            'activo': true,
            'valid_from': '2026-01-01',
            'valid_until': null,
          },
        ], 200),
      );
      final result = await service.loadCatalog(CatalogKind.breed);
      expect(requests.single.url.path, '/api/v1/catalogs/');
      expect(requests.single.url.queryParameters, {'kind': 'BREED'});
      expect((result as AnimalCatalogLoaded).catalog.toOptionMap(), {
        'PRUEBA_PELIBUEY': 'Pelibuey',
      });
    });

    test(
      'catálogo fuera de contrato o error: falla sin inventar opciones',
      () async {
        for (final response in [
          () => success([
            {'codigo': 'PRUEBA'},
          ], 200),
          () => failure(500, 'INTERNAL_ERROR'),
        ]) {
          final result = await serviceFor((_) => response())
              .loadCatalog(CatalogKind.color);
          expect(result, isA<AnimalCatalogFailed>());
        }
      },
    );
  });

  group('GET sync/operations/{operation_id}/ (acuse del alta)', () {
    test('consulta el acuse por el identificador de la operación', () async {
      final service = serviceFor(
        (_) => success(receipt('CONFIRMED', resourceId: animalIdOne), 200),
      );
      final result = await service.lookupRegistration(_operationId);
      expect(requests.single.method, 'GET');
      expect(
        requests.single.url.path,
        '/api/v1/sync/operations/$_operationId/',
      );
      expect(requests.single.body, isEmpty);
      final found = result as ReceiptFound;
      expect(found.receipt.operationId, _operationId);
      expect(found.receipt.status, ApiReceiptStatus.confirmed);
      expect(found.receipt.resourceId, animalIdOne);
    });

    test('404 NOT_FOUND: el servidor no tiene acuse', () async {
      final service = serviceFor((_) => failure(404, 'NOT_FOUND'));
      expect(
        await service.lookupRegistration(_operationId),
        isA<ReceiptAbsent>(),
      );
    });

    test('acuse de otra operación, 5xx o sin conexión: consulta fallida, no '
        'ausencia', () async {
      for (final handler in <FutureOr<http.Response> Function(http.Request)>[
        (_) => success(
          receipt(
            'CONFIRMED',
            operationId: _otherOperation,
            resourceId: animalIdOne,
          ),
          200,
        ),
        (_) => failure(503, 'SERVICE_UNAVAILABLE'),
        (_) => throw http.ClientException('sin conexión ficticia'),
      ]) {
        final result = await serviceFor(handler)
            .lookupRegistration(_operationId);
        expect(result, isA<ReceiptLookupFailed>());
      }
    });

    test('usa la consulta de acuses que se le entrega', () async {
      final lookup = _RecordingLookup();
      final service = ApiAnimalService(
        ApiClient(
          config: _config,
          httpClient: MockClient((_) async => fail('no debe pedir nada')),
        ),
        receipts: lookup,
      );
      expect(
        await service.lookupRegistration(_operationId),
        isA<ReceiptAbsent>(),
      );
      expect(lookup.calls, [_operationId]);
    });
  });

  // Fuente propuesta por esta entrega y pendiente de decidir con API-016:
  // DOC-002 no enumera `official_owner_id` en la respuesta de `GET R/`.
  group('GET R/ (referencia del propietario, contrato propuesto)', () {
    Map<String, Object?> ranchJson({
      String id = _ranchId,
      Map<String, Object?> extra = const {},
    }) => {
      'id': id,
      'version': 1,
      'created_at': '2026-11-20T18:00:00Z',
      'updated_at': '2026-11-20T18:00:00Z',
      'nombre': 'Rancho Ficticio de Prueba',
      'pais': 'MX',
      'estado': 'Jalisco',
      'municipio': 'Municipio Ficticio',
      'localidad': 'Localidad Ficticia',
      'ubicacion_descriptiva': 'Predio ficticio de prueba',
      'timezone': 'America/Mexico_City',
      'upp': null,
      'affiliation': null,
      ...extra,
    };

    test('lee official_owner_id del rancho consultado', () async {
      final service = serviceFor(
        (_) => success(
          ranchJson(extra: {'official_owner_id': officialOwnerIdFixture}),
          200,
        ),
      );
      final result = await service.loadOwnerReference(ranchId: _ranchId);
      expect(requests.single.method, 'GET');
      expect(requests.single.url.path, '/api/v1/ranches/$_ranchId/');
      expect(requests.single.url.query, isEmpty);
      expect((result as OwnerReferenceLoaded).ownerId, officialOwnerIdFixture);
    });

    test('rancho sin official_owner_id: el servidor no la entrega a esta '
        'cuenta', () async {
      final service = serviceFor((_) => success(ranchJson(), 200));
      final result = await service.loadOwnerReference(ranchId: _ranchId);
      expect(result, isA<OwnerReferenceWithheld>());
      expect((result as OwnerReferenceWithheld).supportReference, _requestId);
    });

    test(
      'otro rancho, referencia nula o que no es un identificador, o '
      'respuesta que no es un Rancho: falla sin inventar propietario',
      () async {
        for (final data in <Object?>[
          ranchJson(
            id: '6f708192-0009-4f60-9b72-000000000059',
            extra: {'official_owner_id': officialOwnerIdFixture},
          ),
          ranchJson(extra: {'official_owner_id': null}),
          ranchJson(extra: {'official_owner_id': 'dueño'}),
          ranchJson(extra: {'official_owner_id': 7}),
          [ranchJson()],
          null,
        ]) {
          final result = await serviceFor((_) => success(data, 200))
              .loadOwnerReference(ranchId: _ranchId);
          expect(result, isA<OwnerReferenceFailed>(), reason: '$data');
        }
      },
    );

    test('403 y 404: la cuenta no puede consultar el rancho; no entregada, '
        'sin bucle de reintentos', () async {
      for (final handler in <FutureOr<http.Response> Function(http.Request)>[
        (_) => failure(403, 'PERMISSION_DENIED'),
        (_) => failure(404, 'NOT_FOUND'),
      ]) {
        final result = await serviceFor(handler)
            .loadOwnerReference(ranchId: _ranchId);
        expect(result, isA<OwnerReferenceWithheld>());
        expect((result as OwnerReferenceWithheld).supportReference, _requestId);
      }
    });

    test('401, 429, 5xx y sin conexión: consulta fallida con el mensaje del '
        'catálogo, nunca «no entregada»', () async {
      for (final handler in <FutureOr<http.Response> Function(http.Request)>[
        (_) => failure(401, 'AUTHENTICATION_REQUIRED'),
        (_) => failure(429, 'RATE_LIMITED'),
        (_) => failure(503, 'SERVICE_UNAVAILABLE'),
        (_) => throw http.ClientException('sin conexión ficticia'),
      ]) {
        final result = await serviceFor(handler)
            .loadOwnerReference(ranchId: _ranchId);
        expect(result, isA<OwnerReferenceFailed>());
        expect(
          (result as OwnerReferenceFailed).message.title,
          isNot(contains('Mensaje del servidor')),
        );
      }
    });
  });
}

class _RecordingLookup implements OperationReceiptLookup {
  final List<String> calls = [];

  @override
  Future<ReceiptLookupResult> lookup(String operationId) async {
    calls.add(operationId);
    return const ReceiptAbsent();
  }
}
