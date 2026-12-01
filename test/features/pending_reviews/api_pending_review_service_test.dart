// ApiPendingReviewService contra el contrato con respuestas simuladas
// (CONTRATOS_API 1.6.5, 1.6.6, 1.6.12, 1.6.13; ADR-001, ADR-002, ADR-003,
// ADR-005 y ADR-006). No es una prueba de integración con OviAPI. Todos los
// datos son ficticios.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/animals/animal_models.dart';
import 'package:ovimobile/features/pending_reviews/api_pending_review_service.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_models.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_service.dart';

import '../../support/animal_fakes.dart';
import '../../support/fixtures.dart';
import '../../support/pending_review_fakes.dart';

const _requestId = 'req-prueba-pendientes';
const _otherOperation = 'a3b4c5d6-0009-43a4-8fb6-000000000509';
const _base = '$testBaseUrl/api/v1';
final _ranch = ranchOne.id;

const _unrecognizedTitle =
    'El servidor respondió de una forma que esta versión no reconoce.';

http.Response _envelope(Object body, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json', 'x-request-id': _requestId},
);

http.Response _success(
  Object? data,
  int status, {
  Map<String, Object?> meta = const {},
}) => _envelope({
  'success': true,
  'data': data,
  'meta': {'request_id': _requestId, ...meta},
}, status);

http.Response _failure(
  int status,
  String code, {
  List<Map<String, Object?>> details = const [],
  Map<String, Object?> meta = const {},
}) => _envelope({
  'success': false,
  'error': {
    'code': code,
    'message': 'Mensaje ficticio del servidor.',
    'details': details,
  },
  'meta': {'request_id': _requestId, ...meta},
}, status);

http.Response _html(int status) => http.Response(
  '<html><body>Error de un intermediario</body></html>',
  status,
  headers: {'content-type': 'text/html'},
);

Map<String, Object?> _receipt(
  String status, {
  String operationId = operationIdOne,
  String? resourceId = reviewIdOne,
}) => {
  'operation_id': operationId,
  'status': status,
  'received_at': '2026-11-19T16:00:00Z',
  'resource_id': resourceId,
  'resource_version': resourceId == null ? null : 2,
};

Map<String, Object?> _pagination({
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

Map<String, Object?> _availableFile({
  String id = fileIdOne,
  String status = 'AVAILABLE',
}) => {
  'id': id,
  'status': status,
  'size_bytes': testPngBytes.length,
  'purpose': 'ANIMAL',
};

/// Partes de un cuerpo `multipart/form-data`, por nombre.
typedef _Part = ({Map<String, String> headers, Uint8List bytes});

Map<String, _Part> _readMultipart(http.Request request) {
  final contentType = request.headers['content-type']!;
  final boundary = RegExp(r'boundary=(.+)$').firstMatch(contentType)!.group(1)!;
  // latin1 conserva cada byte como un carácter: se puede volver a bytes.
  final body = latin1.decode(request.bodyBytes);
  final parts = <String, _Part>{};
  final chunks = body.split('--$boundary');
  // El primero es el preámbulo y el último, el cierre «--».
  for (final chunk in chunks.sublist(1, chunks.length - 1)) {
    final content = chunk.substring(2, chunk.length - 2); // \r\n … \r\n
    final split = content.indexOf('\r\n\r\n');
    final headers = <String, String>{};
    for (final line in content.substring(0, split).split('\r\n')) {
      final colon = line.indexOf(':');
      headers[line.substring(0, colon).trim().toLowerCase()] = line
          .substring(colon + 1)
          .trim();
    }
    final name = RegExp(r'name="([^"]*)"')
        .firstMatch(headers['content-disposition']!)!
        .group(1)!;
    parts[name] = (
      headers: headers,
      bytes: Uint8List.fromList(latin1.encode(content.substring(split + 4))),
    );
  }
  return parts;
}

void main() {
  late List<http.Request> requests;

  ApiPendingReviewService serviceFor(
    FutureOr<http.Response> Function(http.Request) handler, {
    Duration uploadTimeout = const Duration(seconds: 5),
  }) {
    requests = [];
    final mock = MockClient((request) async {
      requests.add(request);
      return handler(request);
    });
    return ApiPendingReviewService(
      ApiClient(
        config: testConfig,
        httpClient: mock,
        accessTokenProvider: () => 'token-de-prueba',
      ),
      httpClient: mock,
      uploadTimeout: uploadTimeout,
    );
  }

  ApiPendingReviewService throwing() =>
      serviceFor((_) => throw http.ClientException('sin red ficticia'));

  group('listRecords', () {
    Future<PendingRecordsResult> list(
      ApiPendingReviewService service, {
      RecordQuality quality = RecordQuality.provisional,
      int page = 1,
    }) => service.listRecords(ranchId: _ranch, quality: quality, page: page);

    test('ruta, método, encabezados y query exactos', () async {
      final service = serviceFor(
        (_) => _success([], 200, meta: {'pagination': _pagination(total: 0)}),
      );
      await list(service);
      final request = requests.single;
      expect(request.method, 'GET');
      expect(
        request.url.toString(),
        '$_base/ranches/$_ranch/animals/'
        '?page=1&page_size=25&ordering=folio&estado_registro=PROVISIONAL',
      );
      expect(request.headers['Accept'], 'application/json');
      expect(request.headers['Authorization'], 'Bearer token-de-prueba');
    });

    test('pide la página indicada', () async {
      final service = serviceFor(
        (_) => _success(
          [],
          200,
          meta: {'pagination': _pagination(page: 2, total: 30)},
        ),
      );
      await list(service, quality: RecordQuality.evidencePending, page: 2);
      expect(
        requests.single.url.query,
        'page=2&page_size=25&ordering=folio&estado_registro=EVIDENCE_PENDING',
      );
    });

    test('página menor que 1 lanza ArgumentError sin consultar', () {
      final service = serviceFor((_) => _success([], 200));
      expect(() => list(service, page: 0), throwsArgumentError);
      expect(requests, isEmpty);
    });

    test('éxito con fichas de la calidad pedida', () async {
      final service = serviceFor(
        (_) => _success(
          [
            animalJson(quality: 'PROVISIONAL'),
            animalJson(
              id: animalIdTwo,
              folio: 'OV-002',
              quality: 'PROVISIONAL',
              missing: [missingJson('fecha_nacimiento')],
            ),
          ],
          200,
          meta: {'pagination': _pagination(total: 2)},
        ),
      );
      final result = await list(service);
      expect(result, isA<PendingRecordsLoaded>());
      result as PendingRecordsLoaded;
      expect(result.records.map((record) => record.folio), [
        'OV-001',
        'OV-002',
      ]);
      expect(result.pagination.totalItems, 2);
      expect(result.pagination.hasNext, isFalse);
    });

    final unrecognized = <String, http.Response Function()>{
      'una ficha con otra estado_registro': () => _success(
        [
          animalJson(quality: 'PROVISIONAL'),
          animalJson(id: animalIdTwo, folio: 'OV-002'),
        ],
        200,
        meta: {'pagination': _pagination(total: 2)},
      ),
      'paginación de otra página': () => _success(
        [animalJson(quality: 'PROVISIONAL')],
        200,
        meta: {'pagination': _pagination(page: 2, total: 30)},
      ),
      'paginación con otro tamaño de página': () => _success(
        [animalJson(quality: 'PROVISIONAL')],
        200,
        meta: {'pagination': _pagination(pageSize: 50)},
      ),
      'más fichas que el total': () => _success(
        [animalJson(quality: 'PROVISIONAL')],
        200,
        meta: {'pagination': _pagination(total: 0)},
      ),
      'página incompleta con siguiente': () => _success(
        [animalJson(quality: 'PROVISIONAL')],
        200,
        meta: {'pagination': _pagination(total: 30)},
      ),
      'sin paginación': () =>
          _success([animalJson(quality: 'PROVISIONAL')], 200),
      'data que no es lista': () => _success(
        animalJson(quality: 'PROVISIONAL'),
        200,
        meta: {'pagination': _pagination()},
      ),
      'ficha fuera de contrato': () => _success(
        [animalJson(id: 'ficha-ficticia-1', quality: 'PROVISIONAL')],
        200,
        meta: {'pagination': _pagination()},
      ),
      '201 en vez de 200': () => _success(
        [animalJson(quality: 'PROVISIONAL')],
        201,
        meta: {'pagination': _pagination()},
      ),
    };
    for (final MapEntry(key: name, value: response) in unrecognized.entries) {
      test('fallo «no reconocido»: $name', () async {
        final result = await list(serviceFor((_) => response()));
        expect(result, isA<PendingRecordsFailed>());
        result as PendingRecordsFailed;
        expect(result.message.title, _unrecognizedTitle);
        expect(result.supportReference, _requestId);
      });
    }

    test('403 normalizado', () async {
      final result = await list(
        serviceFor((_) => _failure(403, 'PERMISSION_DENIED')),
      );
      result as PendingRecordsFailed;
      expect(
        result.message.title,
        describeErrorCode('PERMISSION_DENIED').title,
      );
      expect(result.supportReference, _requestId);
    });

    test('503 normalizado', () async {
      final result = await list(
        serviceFor((_) => _failure(503, 'SERVICE_UNAVAILABLE')),
      );
      result as PendingRecordsFailed;
      expect(
        result.message.title,
        describeErrorCode('SERVICE_UNAVAILABLE').title,
      );
    });

    test('fallo de transporte', () async {
      final result = await list(throwing());
      result as PendingRecordsFailed;
      expect(
        result.message.title,
        'No fue posible comunicarse con el servidor de OviApp.',
      );
      expect(result.supportReference, isNull);
    });
  });

  group('listDuplicateReviews', () {
    Future<DuplicateReviewsResult> list(
      ApiPendingReviewService service, {
      DuplicateReviewStatus status = DuplicateReviewStatus.underReview,
    }) => service.listDuplicateReviews(ranchId: _ranch, status: status);

    test('ruta y query exactos', () async {
      final service = serviceFor(
        (_) => _success([], 200, meta: {'pagination': _pagination(total: 0)}),
      );
      await list(service);
      expect(requests.single.method, 'GET');
      expect(
        requests.single.url.toString(),
        '$_base/ranches/$_ranch/duplicate-reviews/'
        '?page=1&page_size=25&status=UNDER_REVIEW',
      );
    });

    test('éxito con revisiones abiertas', () async {
      final service = serviceFor(
        (_) => _success(
          [duplicateReviewJson(), duplicateReviewJson(id: reviewIdTwo)],
          200,
          meta: {'pagination': _pagination(total: 2)},
        ),
      );
      final result = await list(service);
      result as DuplicateReviewsLoaded;
      expect(result.reviews.map((review) => review.id), [
        reviewIdOne,
        reviewIdTwo,
      ]);
      expect(result.pagination.totalItems, 2);
    });

    test('éxito con revisiones enlazadas', () async {
      final service = serviceFor(
        (_) => _success(
          [linkedReviewJson()],
          200,
          meta: {'pagination': _pagination()},
        ),
      );
      final result = await list(
        service,
        status: DuplicateReviewStatus.linkedDuplicate,
      );
      expect(requests.single.url.queryParameters['status'], 'LINKED_DUPLICATE');
      expect(result, isA<DuplicateReviewsLoaded>());
    });

    test('403 → la lista no se entrega a esta cuenta', () async {
      final result = await list(
        serviceFor((_) => _failure(403, 'PERMISSION_DENIED')),
      );
      expect(result, isA<DuplicateReviewsWithheld>());
      expect((result as DuplicateReviewsWithheld).supportReference, _requestId);
    });

    test('revisión con otro estado que el pedido → fallo', () async {
      final result = await list(
        serviceFor(
          (_) => _success(
            [duplicateReviewJson(), linkedReviewJson(id: reviewIdTwo)],
            200,
            meta: {'pagination': _pagination(total: 2)},
          ),
        ),
      );
      result as DuplicateReviewsFailed;
      expect(result.message.title, _unrecognizedTitle);
      expect(result.supportReference, _requestId);
    });

    test('revisión fuera de contrato → fallo', () async {
      final result = await list(
        serviceFor(
          (_) => _success(
            [duplicateReviewJson(version: 0)],
            200,
            meta: {'pagination': _pagination()},
          ),
        ),
      );
      expect(result, isA<DuplicateReviewsFailed>());
    });

    test('paginación incoherente → fallo', () async {
      final result = await list(
        serviceFor(
          (_) => _success(
            [duplicateReviewJson()],
            200,
            meta: {'pagination': _pagination(total: 0)},
          ),
        ),
      );
      expect(result, isA<DuplicateReviewsFailed>());
    });

    test('5xx → DuplicateReviewsFailed', () async {
      final result = await list(
        serviceFor((_) => _failure(500, 'INTERNAL_ERROR')),
      );
      result as DuplicateReviewsFailed;
      expect(result.supportReference, _requestId);
    });

    test('404 → DuplicateReviewsFailed, no retenido', () async {
      final result = await list(serviceFor((_) => _failure(404, 'NOT_FOUND')));
      expect(result, isA<DuplicateReviewsFailed>());
    });

    test('403 con HTML no se toma como retenido', () async {
      final result = await list(serviceFor((_) => _html(403)));
      expect(result, isA<DuplicateReviewsFailed>());
    });

    test('transporte → DuplicateReviewsFailed', () async {
      expect(await list(throwing()), isA<DuplicateReviewsFailed>());
    });
  });

  group('loadAffiliation', () {
    Future<RanchAffiliationResult> load(http.Response Function() response) =>
        serviceFor((_) => response()).loadAffiliation(ranchId: _ranch);

    Map<String, Object?> ranch(Object? affiliation) => {
      'id': _ranch,
      'nombre': 'Rancho Ficticio Uno',
      'affiliation': affiliation,
    };

    test('ruta del rancho', () async {
      await load(() => _success(ranch(null), 200));
      expect(requests.single.method, 'GET');
      expect(requests.single.url.toString(), '$_base/ranches/$_ranch/');
    });

    test('affiliation null → independiente', () async {
      final result = await load(() => _success(ranch(null), 200));
      result as RanchAffiliationLoaded;
      expect(result.statusCode, isNull);
      expect(result.institutional, isFalse);
    });

    for (final (status, institutional) in [
      ('ACTIVE', true),
      ('WITHDRAWAL_PENDING', true),
      ('ENDED', false),
      ('PENDING', false),
    ]) {
      test('affiliation $status → institucional $institutional', () async {
        final result = await load(
          () => _success(ranch({'status': status, 'campo_nuevo': 1}), 200),
        );
        result as RanchAffiliationLoaded;
        expect(result.statusCode, status);
        expect(result.institutional, institutional);
      });
    }

    final unknown = <String, http.Response Function()>{
      'sin la clave affiliation': () =>
          _success({'id': _ranch, 'nombre': 'Rancho Ficticio Uno'}, 200),
      'id distinto': () => _success({...ranch(null), 'id': ranchTwo.id}, 200),
      'id ausente': () => _success({'affiliation': null}, 200),
      'affiliation que no es objeto': () => _success(ranch('ACTIVE'), 200),
      'estado de afiliación sin forma de código': () =>
          _success(ranch({'status': 'active'}), 200),
      'data que no es objeto': () => _success([ranch(null)], 200),
      '403': () => _failure(403, 'PERMISSION_DENIED'),
      '404': () => _failure(404, 'NOT_FOUND'),
      '500': () => _failure(500, 'INTERNAL_ERROR'),
      'HTML': () => _html(502),
    };
    for (final MapEntry(key: name, value: response) in unknown.entries) {
      test('$name → desconocida', () async {
        expect(await load(response), isA<RanchAffiliationUnknown>());
      });
    }

    test('transporte → desconocida', () async {
      expect(
        await throwing().loadAffiliation(ranchId: _ranch),
        isA<RanchAffiliationUnknown>(),
      );
    });
  });

  group('refreshRecord', () {
    Future<AnimalRecord?> refresh(http.Response Function() response) =>
        serviceFor((_) => response())
            .refreshRecord(ranchId: _ranch, animalId: animalIdOne);

    test('ruta y ficha válida', () async {
      final animal = await refresh(
        () => _success(animalJson(quality: 'EVIDENCE_PENDING'), 200),
      );
      expect(
        requests.single.url.toString(),
        '$_base/ranches/$_ranch/animals/$animalIdOne/',
      );
      expect(animal!.id, animalIdOne);
      expect(animal.quality, RecordQuality.evidencePending);
    });

    test('mismo id en mayúsculas se admite', () async {
      final animal = await refresh(
        () => _success(animalJson(id: animalIdOne.toUpperCase()), 200),
      );
      expect(animal, isNotNull);
    });

    final none = <String, http.Response Function()>{
      'id distinto': () => _success(animalJson(id: animalIdTwo), 200),
      'ficha fuera de contrato': () =>
          _success(animalJson(id: 'ficha-ficticia'), 200),
      '404': () => _failure(404, 'NOT_FOUND'),
      '500': () => _failure(500, 'INTERNAL_ERROR'),
      'HTML': () => _html(200),
    };
    for (final MapEntry(key: name, value: response) in none.entries) {
      test('$name → null', () async {
        expect(await refresh(response), isNull);
      });
    }

    test('transporte → null', () async {
      expect(
        await throwing().refreshRecord(ranchId: _ranch, animalId: animalIdOne),
        isNull,
      );
    });
  });

  group('send(DuplicateResolution)', () {
    Future<ReviewWriteResult> resolve(
      http.Response Function() response, {
      DuplicateResolution? write,
    }) => serviceFor((_) => response()).send(write ?? testResolution());

    test('método, ruta, encabezados y cuerpo JSON exacto', () async {
      await resolve(() => _success(linkedReviewJson(), 200));
      final request = requests.single;
      expect(request.method, 'POST');
      expect(
        request.url.toString(),
        '$_base/ranches/$_ranch/duplicate-reviews/$reviewIdOne/resolve/',
      );
      expect(
        request.headers['Content-Type'],
        'application/json; charset=utf-8',
      );
      expect(request.headers['Accept'], 'application/json');
      expect(request.headers['Authorization'], 'Bearer token-de-prueba');
      expect(jsonDecode(utf8.decode(request.bodyBytes)), {
        'operation_id': operationIdOne,
        'base_version': 1,
        'decision': 'LINK_DUPLICATE',
        'first_resource_version': 3,
        'motivo': validReason,
      });
    });

    test('200 con la revisión resuelta → aplicada', () async {
      final result = await resolve(() => _success(linkedReviewJson(), 200));
      expect(result, isA<ResolutionApplied>());
      result as ResolutionApplied;
      expect(result.review!.id, reviewIdOne);
      expect(result.review!.status, DuplicateReviewStatus.linkedDuplicate);
      expect(result.confirmedByReceipt, isFalse);
    });

    test('200 con acuse CONFIRMED de esta operación → aplicada', () async {
      final result = await resolve(
        () => _success(
          linkedReviewJson(),
          200,
          meta: {'receipt': _receipt('CONFIRMED')},
        ),
      );
      expect(result, isA<ResolutionApplied>());
    });

    test('200 admitida como distinta → aplicada', () async {
      final result = await resolve(
        () => _success(admittedReviewJson(), 200),
        write: testResolution(decision: DuplicateDecision.admitDistinct),
      );
      result as ResolutionApplied;
      expect(result.review!.admittedAwaitingEvidence, isTrue);
    });

    test('200 con la revisión en mayúsculas → aplicada', () async {
      final result = await resolve(
        () => _success(linkedReviewJson(id: reviewIdOne.toUpperCase()), 200),
      );
      expect(result, isA<ResolutionApplied>());
    });

    void expectUnknown(ReviewWriteResult result, {int? statusCode}) {
      expect(result, isA<ReviewWriteFailed>());
      result as ReviewWriteFailed;
      expect(result.kind, ReviewFailureKind.outcomeUnknown);
      expect(result.acknowledged, isFalse);
      if (statusCode != null) expect(result.statusCode, statusCode);
    }

    final unknown = <String, (http.Response Function(), int?)>{
      '200 con otra revisión': (
        () => _success(linkedReviewJson(id: reviewIdTwo), 200),
        200,
      ),
      '200 con otra decisión': (() => _success(admittedReviewJson(), 200), 200),
      '200 aún abierta': (() => _success(duplicateReviewJson(), 200), 200),
      '200 fuera de contrato': (() => _success({'resultado': 'ok'}, 200), 200),
      '201 en vez de 200': (() => _success(linkedReviewJson(), 201), 201),
      '200 con acuse de OTRA operación': (
        () => _success(
          linkedReviewJson(),
          200,
          meta: {
            'receipt': _receipt('CONFIRMED', operationId: _otherOperation),
          },
        ),
        200,
      ),
      '200 con acuse ilegible': (
        () => _success(
          linkedReviewJson(),
          200,
          meta: {
            'receipt': {'status': 'CONFIRMED'},
          },
        ),
        200,
      ),
      '500': (() => _failure(500, 'INTERNAL_ERROR'), 500),
      '503': (() => _failure(503, 'SERVICE_UNAVAILABLE'), 503),
      'HTML de un intermediario': (() => _html(502), 502),
      'HTML con 200': (() => _html(200), 200),
      'JSON sin envoltorio': (
        () => http.Response(
          jsonEncode(linkedReviewJson()),
          200,
          headers: {'x-request-id': _requestId},
        ),
        200,
      ),
    };
    for (final MapEntry(key: name, value: (response, status))
        in unknown.entries) {
      test('$name → resultado desconocido', () async {
        expectUnknown(await resolve(response), statusCode: status);
      });
    }

    test('transporte (el cliente lanza) → resultado desconocido', () async {
      final result = await throwing().send(testResolution());
      expectUnknown(result);
      expect((result as ReviewWriteFailed).statusCode, isNull);
      expect(
        result.message.title,
        'No fue posible comunicarse con el servidor de OviApp.',
      );
    });

    test('400 VALIDATION_ERROR → rechazo por campo', () async {
      final result = await resolve(
        () => _failure(
          400,
          'VALIDATION_ERROR',
          details: [
            {'field': 'motivo', 'code': 'TOO_SHORT', 'message': 'Muy corto.'},
            {'field': null, 'code': 'GENERAL', 'message': 'Revisa los datos.'},
          ],
        ),
      );
      expect(result, isA<ReviewWriteRejected>());
      result as ReviewWriteRejected;
      expect(result.fieldErrors, {'motivo': 'Muy corto.'});
      expect(result.general, ['Revisa los datos.']);
      expect(result.supportReference, _requestId);
    });

    for (final (status, code) in [
      (401, 'AUTHENTICATION_REQUIRED'),
      (429, 'RATE_LIMITED'),
    ]) {
      test('$status → no procesada', () async {
        final result = await resolve(() => _failure(status, code));
        result as ReviewWriteFailed;
        expect(result.kind, ReviewFailureKind.notProcessed);
        expect(result.statusCode, status);
        expect(result.code, code);
        expect(result.message.title, describeErrorCode(code).title);
        expect(result.supportReference, _requestId);
      });
    }

    for (final (status, code) in [
      (403, 'PERMISSION_DENIED'),
      (404, 'NOT_FOUND'),
      (409, 'VERSION_CONFLICT'),
      (409, 'STATE_CONFLICT'),
      (409, 'ANIMAL_FOLIO_CONFLICT'),
      (409, 'IDEMPOTENCY_CONFLICT'),
      (400, 'OTRO_ERROR'),
    ]) {
      test('$status $code → rechazada', () async {
        final result = await resolve(() => _failure(status, code));
        result as ReviewWriteFailed;
        expect(result.kind, ReviewFailureKind.rejected);
        expect(result.statusCode, status);
        expect(result.code, code);
        expect(result.acknowledged, isFalse);
        expect(
          result.message.title,
          describeWriteError(testResolution(), status, code).title,
        );
        expect(result.supportReference, _requestId);
      });
    }

    test('403 con acuse REJECTED de esta operación → rechazada y '
        'acusada', () async {
      final result = await resolve(
        () => _failure(
          403,
          'PERMISSION_DENIED',
          meta: {'receipt': _receipt('REJECTED', resourceId: null)},
        ),
      );
      result as ReviewWriteFailed;
      expect(result.kind, ReviewFailureKind.rejected);
      expect(result.acknowledged, isTrue);
    });

    test('409 con acuse CONFLICT de esta operación → rechazada y '
        'acusada', () async {
      final result = await resolve(
        () => _failure(
          409,
          'VERSION_CONFLICT',
          meta: {'receipt': _receipt('CONFLICT')},
        ),
      );
      result as ReviewWriteFailed;
      expect(result.kind, ReviewFailureKind.rejected);
      expect(result.acknowledged, isTrue);
    });

    test('409 con acuse de OTRA operación → rechazada sin acuse', () async {
      final result = await resolve(
        () => _failure(
          409,
          'VERSION_CONFLICT',
          meta: {'receipt': _receipt('CONFLICT', operationId: _otherOperation)},
        ),
      );
      result as ReviewWriteFailed;
      expect(result.kind, ReviewFailureKind.rejected);
      expect(result.acknowledged, isFalse);
    });

    test('409 con acuse REJECTED (par no admitido) → rechazada sin '
        'acuse', () async {
      // contract_reader solo admite CONFLICT con 409: el acuse es ilegible.
      final result = await resolve(
        () => _failure(
          409,
          'STATE_CONFLICT',
          meta: {'receipt': _receipt('REJECTED')},
        ),
      );
      result as ReviewWriteFailed;
      expect(result.kind, ReviewFailureKind.rejected);
      expect(result.acknowledged, isFalse);
    });
  });

  group('send(EvidenceUpload)', () {
    Future<ReviewWriteResult> upload(
      FutureOr<http.Response> Function() response, {
      EvidenceUpload? write,
      Duration uploadTimeout = const Duration(seconds: 5),
    }) => serviceFor(
      (_) => response(),
      uploadTimeout: uploadTimeout,
    ).send(write ?? testUpload(), image: testImage());

    test('multipart a files/ con campos, archivo y encabezados', () async {
      await upload(() => _success(_availableFile(), 201));
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.toString(), '$_base/files/');
      expect(request.followRedirects, isFalse);
      expect(
        request.headers['content-type'],
        startsWith('multipart/form-data; boundary='),
      );
      expect(request.headers['Accept'], 'application/json');
      expect(request.headers['Authorization'], 'Bearer token-de-prueba');

      final parts = _readMultipart(request);
      expect(parts.keys.toSet(), {
        'file_id',
        'operation_id',
        'resource_id',
        'purpose',
        'sha256',
        'file',
      });
      String text(String name) => utf8.decode(parts[name]!.bytes);
      expect(text('file_id'), fileIdOne);
      expect(text('operation_id'), operationIdTwo);
      expect(text('resource_id'), firstBirthId);
      expect(text('purpose'), 'ANIMAL');
      expect(text('sha256'), testImage().hash);
      expect(parts['file']!.bytes, testPngBytes);
      expect(
        parts['file']!.headers['content-disposition'],
        contains('filename="evidencia.png"'),
      );
    });

    test('propósito BIRTH viaja como BIRTH', () async {
      await upload(
        () => _success(_availableFile(), 201),
        write: testUpload(
          purpose: EvidencePurpose.birth,
          resourceId: admittedBirthId,
        ),
      );
      final parts = _readMultipart(requests.single);
      expect(utf8.decode(parts['purpose']!.bytes), 'BIRTH');
      expect(utf8.decode(parts['resource_id']!.bytes), admittedBirthId);
    });

    test('201 con Archivo AVAILABLE y el mismo file_id → guardada', () async {
      final result = await upload(() => _success(_availableFile(), 201));
      expect(result, isA<EvidenceStored>());
      result as EvidenceStored;
      expect(result.file!.id, fileIdOne);
      expect(result.file!.isAvailable, isTrue);
      expect(result.confirmedByReceipt, isFalse);
    });

    test('201 con acuse CONFIRMED de esta operación → guardada', () async {
      final result = await upload(
        () => _success(
          _availableFile(),
          201,
          meta: {
            'receipt': _receipt(
              'CONFIRMED',
              operationId: operationIdTwo,
              resourceId: fileIdOne,
            ),
          },
        ),
      );
      expect(result, isA<EvidenceStored>());
    });

    void expectUnknown(ReviewWriteResult result) {
      expect(result, isA<ReviewWriteFailed>());
      expect(
        (result as ReviewWriteFailed).kind,
        ReviewFailureKind.outcomeUnknown,
      );
    }

    final unknown = <String, http.Response Function()>{
      '201 con UPLOADING': () =>
          _success(_availableFile(status: 'UPLOADING'), 201),
      '201 con REJECTED': () =>
          _success(_availableFile(status: 'REJECTED'), 201),
      '201 con otro file_id': () =>
          _success(_availableFile(id: fileIdTwo), 201),
      '201 fuera de contrato': () => _success({'id': 'archivo-1'}, 201),
      '200 en vez de 201': () => _success(_availableFile(), 200),
      '201 con acuse de OTRA operación': () => _success(
        _availableFile(),
        201,
        meta: {'receipt': _receipt('CONFIRMED', operationId: _otherOperation)},
      ),
      '503': () => _failure(503, 'SERVICE_UNAVAILABLE'),
      '500': () => _failure(500, 'INTERNAL_ERROR'),
      'HTML 502': () => _html(502),
    };
    for (final MapEntry(key: name, value: response) in unknown.entries) {
      test('$name → resultado desconocido', () async {
        expectUnknown(await upload(response));
      });
    }

    test('transporte (el cliente lanza) → resultado desconocido', () async {
      final result = await throwing().send(testUpload(), image: testImage());
      expectUnknown(result);
      expect(
        (result as ReviewWriteFailed).message.title,
        'No fue posible comunicarse con el servidor de OviApp.',
      );
    });

    test('tiempo agotado → resultado desconocido', () async {
      final never = Completer<http.Response>();
      final result = await upload(
        () => never.future,
        uploadTimeout: const Duration(milliseconds: 20),
      );
      expectUnknown(result);
      expect(
        (result as ReviewWriteFailed).message.title,
        'El servidor de OviApp tardó demasiado en responder.',
      );
    });

    test('400 VALIDATION_ERROR → rechazo por campo', () async {
      final result = await upload(
        () => _failure(
          400,
          'VALIDATION_ERROR',
          details: [
            {'field': 'sha256', 'code': 'MISMATCH', 'message': 'No coincide.'},
            {'field': 'file', 'code': 'INVALID', 'message': 'No es imagen.'},
          ],
        ),
      );
      result as ReviewWriteRejected;
      expect(result.fieldErrors, {
        'sha256': 'No coincide.',
        'file': 'No es imagen.',
      });
      expect(result.general, isEmpty);
    });

    void expectRejected(
      ReviewWriteResult result, {
      required int statusCode,
      String? code,
      required String title,
    }) {
      expect(result, isA<ReviewWriteFailed>());
      result as ReviewWriteFailed;
      expect(result.kind, ReviewFailureKind.rejected);
      expect(result.statusCode, statusCode);
      expect(result.code, code);
      expect(result.message.title, title);
    }

    test('413 normalizado → rechazada', () async {
      expectRejected(
        await upload(() => _failure(413, 'PAYLOAD_TOO_LARGE')),
        statusCode: 413,
        code: 'PAYLOAD_TOO_LARGE',
        title: 'La fotografía pesa más de lo que el servidor admite (5 MB).',
      );
    });

    test('413 con HTML de un intermediario → rechazada, no en duda', () async {
      final result = await upload(() => _html(413));
      expectRejected(
        result,
        statusCode: 413,
        title: 'La fotografía pesa más de lo que el servidor admite (5 MB).',
      );
      expect((result as ReviewWriteFailed).acknowledged, isFalse);
    });

    test('415 → rechazada', () async {
      expectRejected(
        await upload(() => _failure(415, 'UNSUPPORTED_MEDIA_TYPE')),
        statusCode: 415,
        code: 'UNSUPPORTED_MEDIA_TYPE',
        title: 'El servidor no admite ese tipo de archivo.',
      );
    });

    test('409 IDEMPOTENCY_CONFLICT → rechazada', () async {
      expectRejected(
        await upload(() => _failure(409, 'IDEMPOTENCY_CONFLICT')),
        statusCode: 409,
        code: 'IDEMPOTENCY_CONFLICT',
        title: describeErrorCode('IDEMPOTENCY_CONFLICT').title,
      );
    });

    test(
      '403 PERMISSION_DENIED → rechazada con mensaje de fotografía',
      () async {
        expectRejected(
          await upload(() => _failure(403, 'PERMISSION_DENIED')),
          statusCode: 403,
          code: 'PERMISSION_DENIED',
          title: 'Tu cuenta no puede adjuntar fotografías a este registro.',
        );
      },
    );

    for (final (status, code) in [
      (401, 'AUTHENTICATION_REQUIRED'),
      (429, 'RATE_LIMITED'),
    ]) {
      test('$status → no procesada', () async {
        final result = await upload(() => _failure(status, code));
        result as ReviewWriteFailed;
        expect(result.kind, ReviewFailureKind.notProcessed);
        expect(result.statusCode, status);
      });
    }

    test('sin imagen lanza ArgumentError y no envía', () async {
      final service = serviceFor((_) => _success(_availableFile(), 201));
      await expectLater(service.send(testUpload()), throwsArgumentError);
      expect(requests, isEmpty);
    });

    test('imagen con otra huella lanza ArgumentError y no envía', () async {
      final service = serviceFor((_) => _success(_availableFile(), 201));
      await expectLater(
        service.send(testUpload(), image: otherTestImage()),
        throwsArgumentError,
      );
      expect(requests, isEmpty);
    });
  });

  group('describeWriteError', () {
    final resolution = testResolution();
    final evidence = testUpload();

    test('resolución: mensajes por código', () {
      expect(
        describeWriteError(resolution, 409, 'VERSION_CONFLICT').title,
        'La revisión o el primer parto cambiaron mientras decidías.',
      );
      expect(
        describeWriteError(resolution, 409, 'STATE_CONFLICT').title,
        'Esta captura ya no se puede resolver como la enviaste.',
      );
      expect(
        describeWriteError(resolution, 409, 'ANIMAL_FOLIO_CONFLICT').title,
        'Un folio de la captura ya está ocupado en este rancho.',
      );
      expect(
        describeWriteError(resolution, 403, 'PERMISSION_DENIED').title,
        'Tu cuenta no puede resolver este posible duplicado.',
      );
    });

    test('resolución: otros códigos usan el catálogo general', () {
      for (final code in ['IDEMPOTENCY_CONFLICT', 'NOT_FOUND', 'DESCONOCIDO']) {
        expect(
          describeWriteError(resolution, 404, code).title,
          describeErrorCode(code).title,
          reason: code,
        );
      }
    });

    test('fotografía: mensajes por estado y código', () {
      expect(
        describeWriteError(evidence, 413, 'PAYLOAD_TOO_LARGE').title,
        'La fotografía pesa más de lo que el servidor admite (5 MB).',
      );
      // El estado manda aunque el código sea otro.
      expect(
        describeWriteError(evidence, 413, 'OTRO').title,
        'La fotografía pesa más de lo que el servidor admite (5 MB).',
      );
      expect(
        describeWriteError(evidence, 415, 'UNSUPPORTED_MEDIA_TYPE').title,
        'El servidor no admite ese tipo de archivo.',
      );
      expect(
        describeWriteError(evidence, 403, 'PERMISSION_DENIED').title,
        'Tu cuenta no puede adjuntar fotografías a este registro.',
      );
    });

    test('fotografía: los códigos de resolución no aplican', () {
      expect(
        describeWriteError(evidence, 409, 'VERSION_CONFLICT').title,
        describeErrorCode('VERSION_CONFLICT').title,
      );
      expect(
        describeWriteError(evidence, 409, 'IDEMPOTENCY_CONFLICT').title,
        describeErrorCode('IDEMPOTENCY_CONFLICT').title,
      );
    });

    test('mensaje genérico para un código desconocido', () {
      expect(
        describeWriteError(evidence, 400, 'CODIGO_FICTICIO').title,
        'El servidor de OviApp no pudo completar la solicitud.',
      );
    });
  });
}
