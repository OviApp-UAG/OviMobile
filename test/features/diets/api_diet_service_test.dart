// ApiDietService contra DOC-002 §1.6.8 con respuestas simuladas (ADR-001,
// ADR-002, ADR-003 y ADR-005). Datos ficticios.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/diets/api_diet_service.dart';
import 'package:ovimobile/features/diets/diet_evidence.dart';
import 'package:ovimobile/features/diets/diet_service.dart';

import '../../support/diet_fakes.dart';

const _ranch = 'f6071829-0601-4f60-9b72-000000000601';
const _requestId = 'req-prueba-nutricion';
final _config =
    ApiConfig.parse('https://api-prueba.example.test') as ApiConfigured;

http.Response _envelope(Object body, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json', 'x-request-id': _requestId},
);

http.Response _success(
  Object? data,
  int status, {
  Map<String, Object?>? meta,
}) => _envelope({
  'success': true,
  'data': data,
  'meta': {'request_id': _requestId, ...?meta},
}, status);

http.Response _failure(int status, String code) => _envelope({
  'success': false,
  'error': {'code': code, 'message': 'Mensaje ficticio.', 'details': []},
  'meta': {'request_id': _requestId},
}, status);

Map<String, Object?> _page(int total) => {
  'pagination': {
    'page': 1,
    'page_size': 100,
    'total_items': total,
    'total_pages': 1,
    'has_next': false,
    'has_previous': false,
  },
};

Map<String, Object?> _receipt(String status, {String op = dietOperationOne}) =>
    {
      'receipt': {
        'operation_id': op,
        'status': status,
        'received_at': '2026-12-01T16:00:00Z',
        'resource_id': assignmentIdOne,
        'resource_version': 1,
      },
    };

void main() {
  late List<http.Request> requests;

  ApiDietService service(http.Response Function(http.Request) handler) {
    requests = [];
    return ApiDietService(
      ApiClient(
        config: _config,
        httpClient: MockClient((request) async {
          requests.add(request);
          return handler(request);
        }),
        accessTokenProvider: () => 'token-de-prueba',
      ),
    );
  }

  test('rutas relativas de DOC-002 §1.6.8', () {
    expect(
      nutritionProfilesPath(_ranch),
      'ranches/$_ranch/nutrition-profiles/',
    );
    expect(
      profileValidatePath(_ranch, profileIdQa),
      'ranches/$_ranch/nutrition-profiles/$profileIdQa/validate/',
    );
    expect(
      formulaValidatePath(_ranch, formulaIdAb),
      'ranches/$_ranch/formulas/$formulaIdAb/validate/',
    );
    expect(
      formulaEvaluationsPath(_ranch),
      'ranches/$_ranch/formula-evaluations/',
    );
    expect(
      dietAssignmentsPath(_ranch, animalIdOne),
      'ranches/$_ranch/animals/$animalIdOne/diet-assignments/',
    );
  });

  test(
    'remite el PDF a la versión exacta y exige un acuse coincidente',
    () async {
      final pdf = DietReviewPdf.tryRead(
        Uint8List.fromList('%PDF-1.7\n'.codeUnits),
      )!;
      var receiptFile = pdf.fileId;
      final api = service((request) {
        expect(request.url.path, '/api/v1/files/');
        expect(request.headers['Authorization'], 'Bearer token-de-prueba');
        expect(request.body, contains('name="resource_id"'));
        expect(request.body, contains(profileIdQa));
        expect(request.body, contains('NUTRITION_PROFILE_REVIEW'));
        expect(request.body, contains(pdf.sha256Hash));
        expect(request.body, contains('filename="informe.pdf"'));
        return _success(
          {
            'id': pdf.fileId,
            'status': 'AVAILABLE',
            'content_type': 'application/pdf',
            'version': 1,
          },
          201,
          meta: {
            'receipt': {
              'operation_id': pdf.operationId,
              'status': 'CONFIRMED',
              'received_at': '2026-12-01T16:00:00Z',
              'resource_id': receiptFile,
              'resource_version': 1,
            },
          },
        );
      });
      final document = (
        resourceId: profileIdQa,
        purpose: DietReviewPurpose.profile,
        accountId: dietAccount.id,
        ranchId: _ranch,
      );
      expect(
        await api.uploadReviewPdf(document, pdf, canSend: () => true),
        isTrue,
      );
      receiptFile = formulaIdAb;
      expect(
        await api.uploadReviewPdf(document, pdf, canSend: () => true),
        isFalse,
      );
    },
  );

  group('listas', () {
    test('perfiles: primera página de 100', () async {
      final api = service(
        (_) => _success([profileJson()], 200, meta: _page(1)),
      );
      final result = await api.listProfiles(ranchId: _ranch);
      expect(result, isA<DietListLoaded<Object?>>());
      expect(
        requests.single.url.toString(),
        endsWith(
          '/api/v1/ranches/$_ranch/nutrition-profiles/?page=1&page_size=100',
        ),
      );
    });

    test('un elemento fuera de contrato invalida la página', () async {
      final api = service(
        (_) => _success(
          [
            formulaJson(),
            {'id': 'x'},
          ],
          200,
          meta: _page(2),
        ),
      );
      expect(
        await api.listFormulas(ranchId: _ranch),
        isA<DietListFailed<Object?>>(),
      );
    });

    test('403 y 404: no se entrega a esta cuenta', () async {
      for (final status in [403, 404]) {
        final api = service(
          (_) => _failure(
            status,
            status == 403 ? 'PERMISSION_DENIED' : 'NOT_FOUND',
          ),
        );
        expect(
          await api.listAssignments(ranchId: _ranch, animalId: animalIdOne),
          isA<DietListWithheld<Object?>>(),
        );
      }
    });
  });

  group('envío', () {
    Future<DietSendResult> send(http.Response response) =>
        service((_) => response).send(
          path: dietAssignmentsPath(_ranch, animalIdOne),
          body: const {
            'operation_id': dietOperationOne,
            'motivo': 'Motivo ficticio',
          },
          operationId: dietOperationOne,
        );

    test('201 con acuse de esta operación', () async {
      final result = await send(
        _success(
          {'id': assignmentIdOne, 'version': 1},
          201,
          meta: _receipt('CONFIRMED'),
        ),
      );
      expect(result, isA<DietSendAccepted>());
      expect(requests.single.method, 'POST');
      expect(jsonDecode(requests.single.body), {
        'operation_id': dietOperationOne,
        'motivo': 'Motivo ficticio',
      });
    });

    test('acuse de otra operación: resultado desconocido', () async {
      final result = await send(
        _success(
          {'id': assignmentIdOne, 'version': 1},
          201,
          meta: _receipt('CONFIRMED', op: dietOperationTwo),
        ),
      );
      expect(result, isA<DietSendUnknown>());
    });

    test('202 con acuse en revisión', () async {
      expect(
        await send(_success(null, 202, meta: _receipt('UNDER_REVIEW'))),
        isA<DietSendUnderReview>(),
      );
    });

    test('clasificación de errores', () async {
      expect(
        await send(_failure(400, 'VALIDATION_ERROR')),
        isA<DietSendRejected>(),
      );
      expect(
        await send(_failure(403, 'PERMISSION_DENIED')),
        isA<DietSendRejected>(),
      );
      expect(
        await send(_failure(409, 'VERSION_CONFLICT')),
        isA<DietSendRejected>(),
      );
      expect(
        await send(_failure(409, 'IDEMPOTENCY_CONFLICT')),
        isA<DietSendIdempotencyConflict>(),
      );
      expect(
        await send(_failure(401, 'AUTHENTICATION_REQUIRED')),
        isA<DietSendNotProcessed>(),
      );
      expect(
        await send(_failure(429, 'RATE_LIMITED')),
        isA<DietSendNotProcessed>(),
      );
      expect(
        await send(_failure(503, 'SERVICE_UNAVAILABLE')),
        isA<DietSendUnknown>(),
      );
      expect(
        await send(http.Response('<html></html>', 502)),
        isA<DietSendUnknown>(),
      );
    });

    test('403 explica concesión y acreditación', () async {
      final result = await send(_failure(403, 'PERMISSION_DENIED'));
      expect((result as DietSendRejected).message, dietDeniedMessage);
    });
  });
}
