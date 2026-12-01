import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/affiliations/affiliation_models.dart';
import 'package:ovimobile/affiliations/affiliation_service.dart';
import 'package:ovimobile/affiliations/api_affiliation_service.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';

import '../support/fixtures.dart';

// Identificadores inventados (UUID v4) para las pruebas.
const _ranchId = '5d3c2b1a-4e6f-4a8b-9c0d-1e2f3a4b5c6d';
const _affiliationId = 'a1b2c3d4-e5f6-4789-8abc-def012345678';
const _associationId = '7c6b5a49-3827-4d16-a5f4-e3d2c1b0a998';
const _otherAssociationId = '0f1e2d3c-4b5a-4968-a7b6-c5d4e3f2a1b0';
const _operationId = '2c9d4e1f-7a3b-4c5d-9e8f-0a1b2c3d4e5f';
const _otherOperationId = '6e5d4c3b-2a19-4f08-b7e6-d5c4b3a29180';
const _requestId = 'req-prueba-afiliacion';
const _apiBase = '$testBaseUrl/api/v1/';

Map<String, Object?> affiliationData({Map<String, Object?> extra = const {}}) =>
    {
      'id': _affiliationId,
      'version': 2,
      'association_id': _associationId,
      'status': 'ACTIVE',
      'shared_sections': [
        'IDENTIFICATION',
        'INVENTORY',
        'BIRTHS',
        'FILIATION',
        'PROCEDURES',
      ],
      'terms_version': '2026-11',
      'requested_at': '2026-11-20T18:00:00Z',
      'active_from': '2026-11-21T15:30:00Z',
      'withdrawal_requested_at': null,
      'withdrawal_due_at': null,
      'ended_at': null,
      ...extra,
    };

Map<String, Object?> associationData({
  String id = _associationId,
  String name = 'Asociación Ficticia del Valle',
}) => {'id': id, 'nombre': name};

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

http.Response envelope(
  Map<String, Object?> body,
  int status, {
  String requestId = _requestId,
}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json', 'x-request-id': requestId},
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
  Map<String, Object?> meta = const {},
}) => envelope({
  'success': false,
  'error': {'code': code, 'message': message, 'details': details},
  'meta': {'request_id': _requestId, ...meta},
}, status);

Map<String, Object?> detail(String? field, String message) => {
  'field': field,
  'code': 'INVALID_VALUE',
  'message': message,
};

/// Acuse de ADR-005 tal como viaja en `meta.receipt`.
Map<String, Object?> receiptMeta({
  String operationId = _operationId,
  String status = 'CONFLICT',
}) => {
  'receipt': {
    'operation_id': operationId,
    'status': status,
    'received_at': '2026-11-28T18:00:00Z',
    'resource_id': _affiliationId,
    'resource_version': 2,
  },
};

AffiliationRequestDraft requestDraft() => AffiliationRequestDraft(
  associationId: _associationId,
  associationName: 'Asociación Ficticia del Valle',
  optionalSections: const [SharedSection.health],
  termsVersion: '2026-11',
);

WithdrawalDraft withdrawalDraft({String affiliationId = _affiliationId}) =>
    WithdrawalDraft(
      affiliationId: affiliationId,
      baseVersion: 2,
      reason: 'Cerramos el rancho ficticio este año.',
      associationName: 'Asociación Ficticia del Valle',
    );

final UserMessage _unrecognized = describeApiFailure(
  const ApiOutOfContract(
    statusCode: 0,
    problem: ApiContractProblem.unrecognizedJson,
    requestId: null,
  ),
);

/// Consulta de acuses que solo registra lo que se le pide.
final class _RecordingLookup implements OperationReceiptLookup {
  final List<String> asked = [];

  @override
  Future<ReceiptLookupResult> lookup(String operationId) async {
    asked.add(operationId);
    return const ReceiptAbsent(supportReference: 'req-doble');
  }
}

void main() {
  late List<http.Request> requests;

  ApiAffiliationService serviceFor(
    FutureOr<http.Response> Function(http.Request) handler, {
    Duration timeout = const Duration(seconds: 5),
  }) {
    requests = [];
    return ApiAffiliationService(
      ApiClient(
        config: testConfig,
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

  group('listAffiliations', () {
    test('arma la ruta con page y page_size y usa GET', () async {
      final service = serviceFor(
        (_) => success([affiliationData()], 200, meta: pagination()),
      );
      await service.listAffiliations(_ranchId);
      final request = requests.single;
      expect(request.method, 'GET');
      expect(
        request.url.toString(),
        '${_apiBase}ranches/$_ranchId/affiliations/?page=1&page_size=25',
      );
      expect(request.headers['Authorization'], 'Bearer token-de-prueba');
    });

    test('lee una página válida', () async {
      final service = serviceFor(
        (_) => success(
          [
            affiliationData(),
            affiliationData(
              extra: {
                'id': '3e4f5a6b-7c8d-4e9f-a0b1-c2d3e4f5a6b7',
                'association_id': _otherAssociationId,
                'status': 'ENDED',
                'ended_at': '2026-10-01T12:00:00Z',
              },
            ),
          ],
          200,
          meta: pagination(totalItems: 2),
        ),
      );
      final result =
          await service.listAffiliations(_ranchId) as AffiliationListLoaded;
      expect(result.page, 1);
      expect(result.hasNext, isFalse);
      expect(result.affiliations.map((a) => a.status), [
        AffiliationStatus.active,
        AffiliationStatus.ended,
      ]);
      expect(result.affiliations.first.id, _affiliationId);
      expect(result.affiliations.last.associationId, _otherAssociationId);
    });

    test('hasNext sale de la paginación', () async {
      final service = serviceFor(
        (_) => success(
          [affiliationData(), affiliationData()],
          200,
          meta: pagination(page: 2, pageSize: 2, totalItems: 5),
        ),
      );
      final result = await service.listAffiliations(
        _ranchId,
        page: 2,
        pageSize: 2,
      ) as AffiliationListLoaded;
      expect(result.page, 2);
      expect(result.hasNext, isTrue);
      expect(
        requests.single.url.toString(),
        '${_apiBase}ranches/$_ranchId/affiliations/?page=2&page_size=2',
      );
    });

    test('lista vacía', () async {
      final service = serviceFor(
        (_) => success([], 200, meta: pagination(totalItems: 0)),
      );
      final result =
          await service.listAffiliations(_ranchId) as AffiliationListLoaded;
      expect(result.affiliations, isEmpty);
      expect(result.hasNext, isFalse);
    });

    test('403 PERMISSION_DENIED → permissionDenied', () async {
      final service = serviceFor((_) => failure(403, 'PERMISSION_DENIED'));
      final result =
          await service.listAffiliations(_ranchId) as AffiliationListFailed;
      expect(result.problem, AffiliationReadProblem.permissionDenied);
      expect(result.supportReference, _requestId);
      expect(result.message.title, isNot(contains('PERMISSION_DENIED')));
    });

    for (final (label, response)
        in <(String, FutureOr<http.Response> Function())>[
          ('404 NOT_FOUND', () => failure(404, 'NOT_FOUND')),
          ('500 INTERNAL_ERROR', () => failure(500, 'INTERNAL_ERROR')),
          (
            '503 SERVICE_UNAVAILABLE',
            () => failure(503, 'SERVICE_UNAVAILABLE'),
          ),
          ('sin conexión', () => throw http.ClientException('sin red')),
        ]) {
      test('$label → unavailable', () async {
        final service = serviceFor((_) => response());
        final result =
            await service.listAffiliations(_ranchId) as AffiliationListFailed;
        expect(result.problem, AffiliationReadProblem.unavailable);
      });
    }

    for (final (label, response) in <(String, http.Response Function())>[
      (
        'un elemento inválido invalida toda la página',
        () => success(
          [
            affiliationData(),
            affiliationData(extra: {'version': 0}),
          ],
          200,
          meta: pagination(totalItems: 2),
        ),
      ),
      (
        'data que no es lista',
        () => success({'results': []}, 200, meta: pagination()),
      ),
      ('sin paginación', () => success([affiliationData()], 200)),
      (
        'total_pages incoherente',
        () =>
            success([affiliationData()], 200, meta: pagination(totalPages: 4)),
      ),
      (
        'has_next incoherente',
        () =>
            success([affiliationData()], 200, meta: pagination(hasNext: true)),
      ),
      (
        'paginación de otra página',
        () => success(
          [affiliationData()],
          200,
          meta: pagination(page: 2, totalItems: 30),
        ),
      ),
      (
        'paginación de otro page_size',
        () => success([affiliationData()], 200, meta: pagination(pageSize: 10)),
      ),
      (
        'estado 201',
        () => success([affiliationData()], 201, meta: pagination()),
      ),
    ]) {
      test('no reconocido: $label', () async {
        final service = serviceFor((_) => response());
        final result =
            await service.listAffiliations(_ranchId) as AffiliationListFailed;
        expect(result.problem, AffiliationReadProblem.unavailable);
        expect(result.message.title, _unrecognized.title);
        expect(result.supportReference, _requestId);
      });
    }

    test('más registros que page_size', () async {
      final service = serviceFor(
        (_) => success(
          [affiliationData(), affiliationData()],
          200,
          meta: pagination(pageSize: 1, totalItems: 30),
        ),
      );
      expect(
        await service.listAffiliations(_ranchId, pageSize: 1),
        isA<AffiliationListFailed>(),
      );
    });

    test('un ranchId sin forma de UUID no hace ninguna solicitud', () async {
      final service = serviceFor(
        (_) => success([affiliationData()], 200, meta: pagination()),
      );
      for (final bad in ['rancho-1', '', '../auth/me', '$_ranchId/../x']) {
        final result = await service.listAffiliations(bad);
        expect(result, isA<AffiliationListFailed>(), reason: bad);
      }
      expect(requests, isEmpty);
    });

    test('page o pageSize fuera de rango lanzan ArgumentError', () async {
      final service = serviceFor((_) => success([], 200));
      await expectLater(
        service.listAffiliations(_ranchId, page: 0),
        throwsArgumentError,
      );
      await expectLater(
        service.listAffiliations(_ranchId, pageSize: 0),
        throwsArgumentError,
      );
      await expectLater(
        service.listAffiliations(_ranchId, pageSize: 101),
        throwsArgumentError,
      );
      expect(requests, isEmpty);
    });
  });

  group('listAssociations', () {
    test('ruta sin filtro', () async {
      final service = serviceFor(
        (_) => success([associationData()], 200, meta: pagination()),
      );
      await service.listAssociations();
      final request = requests.single;
      expect(request.method, 'GET');
      expect(
        request.url.toString(),
        '${_apiBase}associations/?page=1&page_size=25',
      );
    });

    test('con nombre: lo codifica en nombre=', () async {
      final service = serviceFor(
        (_) => success([associationData()], 200, meta: pagination()),
      );
      await service.listAssociations(name: 'Asociación Ficticia & Valle');
      final url = requests.single.url;
      expect(url.path, '/api/v1/associations/');
      expect(url.queryParameters, {
        'page': '1',
        'page_size': '25',
        'nombre': 'Asociación Ficticia & Valle',
      });
      expect(
        url.toString(),
        '${_apiBase}associations/?page=1&page_size=25'
        '&nombre=Asociaci%C3%B3n+Ficticia+%26+Valle',
      );
    });

    test('lee una página válida', () async {
      final service = serviceFor(
        (_) => success(
          [
            associationData(name: '  Asociación Ficticia del Valle '),
            associationData(
              id: _otherAssociationId,
              name: 'Asociación Ficticia de la Sierra',
            ),
          ],
          200,
          meta: pagination(pageSize: 2, totalItems: 3),
        ),
      );
      final result =
          await service.listAssociations(pageSize: 2) as AssociationListLoaded;
      expect(result.associations.map((a) => a.name), [
        'Asociación Ficticia del Valle',
        'Asociación Ficticia de la Sierra',
      ]);
      expect(result.associations.map((a) => a.id), [
        _associationId,
        _otherAssociationId,
      ]);
      expect(result.page, 1);
      expect(result.hasNext, isTrue);
    });

    test('404 (OviAPI aún no implementa la ruta) → fallo', () async {
      final service = serviceFor((_) => failure(404, 'NOT_FOUND'));
      final result = await service.listAssociations() as AssociationListFailed;
      expect(result.message.title, 'No se encontró la información solicitada.');
      expect(result.supportReference, _requestId);
    });

    test('5xx → fallo', () async {
      final service = serviceFor((_) => failure(503, 'SERVICE_UNAVAILABLE'));
      expect(await service.listAssociations(), isA<AssociationListFailed>());
    });

    test('un elemento inválido invalida la página', () async {
      final service = serviceFor(
        (_) => success(
          [
            associationData(),
            {'id': 'asociacion-2', 'nombre': 'Asociación Ficticia'},
          ],
          200,
          meta: pagination(totalItems: 2),
        ),
      );
      final result = await service.listAssociations() as AssociationListFailed;
      expect(result.message.title, _unrecognized.title);
    });

    test('page fuera de rango lanza ArgumentError', () async {
      final service = serviceFor((_) => success([], 200));
      await expectLater(service.listAssociations(page: 0), throwsArgumentError);
      expect(requests, isEmpty);
    });
  });

  group('send con AffiliationRequestDraft', () {
    test('POST a ranches/{id}/affiliations/ con el cuerpo exacto', () async {
      final service = serviceFor(
        (_) => success({'id': 'solicitud-1', 'status': 'PENDING'}, 201),
      );
      final draft = requestDraft();
      await service.send(_ranchId, draft, operationId: _operationId);
      final request = requests.single;
      expect(request.method, 'POST');
      expect(
        request.url.toString(),
        '${_apiBase}ranches/$_ranchId/affiliations/',
      );
      expect(
        request.headers['Content-Type'],
        'application/json; charset=utf-8',
      );
      expect(sentBody(request), draft.toJson(operationId: _operationId));
      expect(sentBody(request), {
        'operation_id': _operationId,
        'association_id': _associationId,
        'shared_sections': [
          'IDENTIFICATION',
          'INVENTORY',
          'BIRTHS',
          'FILIATION',
          'PROCEDURES',
          'HEALTH',
        ],
        'terms_version': '2026-11',
        'terms_accepted': true,
      });
    });

    test('201 con una Solicitud → requestRegistered', () async {
      final service = serviceFor(
        (_) => success({
          'id': 'solicitud-1',
          'status': 'PENDING',
          'campo_futuro': 1,
        }, 201),
      );
      final result = await service.send(
        _ranchId,
        requestDraft(),
        operationId: _operationId,
      ) as AffiliationWriteDone;
      expect(result.outcome, AffiliationWriteOutcome.requestRegistered);
      expect(result.affiliation, isNull);
    });

    for (final (label, response) in <(String, http.Response Function())>[
      (
        '200 con una Solicitud',
        () => success({'id': 'solicitud-1', 'status': 'PENDING'}, 200),
      ),
      (
        '202 con una Solicitud',
        () => success({'id': 'solicitud-1', 'status': 'PENDING'}, 202),
      ),
      ('201 sin status', () => success({'id': 'solicitud-1'}, 201)),
      ('201 con id vacío', () => success({'id': '', 'status': 'PENDING'}, 201)),
      (
        '201 con status no texto',
        () => success({'id': 'solicitud-1', 'status': 1}, 201),
      ),
      ('201 con data null', () => success(null, 201)),
      (
        '201 con lista',
        () => success([
          {'id': 'solicitud-1', 'status': 'PENDING'},
        ], 201),
      ),
    ]) {
      test('$label → outcomeUnknown', () async {
        final service = serviceFor((_) => response());
        final result = await service.send(
          _ranchId,
          requestDraft(),
          operationId: _operationId,
        ) as AffiliationWriteFailed;
        expect(result.kind, AffiliationFailureKind.outcomeUnknown);
        expect(result.message.title, _unrecognized.title);
        expect(result.supportReference, _requestId);
      });
    }
  });

  group('send con WithdrawalDraft', () {
    Map<String, Object?> withdrawalData({Object? resource}) => {
      'withdrawal_request_id': 'salida-1',
      'resource': ?resource,
    };

    test(
      'POST a .../affiliations/{id}/withdraw/ con el cuerpo exacto',
      () async {
        final service = serviceFor((_) => success(withdrawalData(), 202));
        final draft = withdrawalDraft();
        await service.send(_ranchId, draft, operationId: _operationId);
        final request = requests.single;
        expect(request.method, 'POST');
        expect(
          request.url.toString(),
          '${_apiBase}ranches/$_ranchId/affiliations/$_affiliationId/withdraw/',
        );
        expect(sentBody(request), {
          'operation_id': _operationId,
          'base_version': 2,
          'motivo': 'Cerramos el rancho ficticio este año.',
        });
      },
    );

    test('202 con withdrawal_request_id y resource válido → '
        'withdrawalRegistered con la afiliación', () async {
      final service = serviceFor(
        (_) => success(
          withdrawalData(
            resource: affiliationData(
              extra: {
                'version': 3,
                'status': 'WITHDRAWAL_PENDING',
                'withdrawal_requested_at': '2026-11-28T18:00:00Z',
                'withdrawal_due_at': '2026-12-05T06:00:00Z',
              },
            ),
          ),
          202,
        ),
      );
      final result = await service.send(
        _ranchId,
        withdrawalDraft(),
        operationId: _operationId,
      ) as AffiliationWriteDone;
      expect(result.outcome, AffiliationWriteOutcome.withdrawalRegistered);
      expect(result.affiliation, isNotNull);
      expect(result.affiliation!.status, AffiliationStatus.withdrawalPending);
      expect(result.affiliation!.version, 3);
      expect(result.affiliation!.withdrawalDueAt, DateTime.utc(2026, 12, 5, 6));
    });

    test('202 sin resource → withdrawalRegistered sin afiliación', () async {
      final service = serviceFor((_) => success(withdrawalData(), 202));
      final result = await service.send(
        _ranchId,
        withdrawalDraft(),
        operationId: _operationId,
      ) as AffiliationWriteDone;
      expect(result.outcome, AffiliationWriteOutcome.withdrawalRegistered);
      expect(result.affiliation, isNull);
    });

    test('202 con resource mal formado no falla: afiliación null', () async {
      final service = serviceFor(
        (_) => success(
          withdrawalData(resource: affiliationData(extra: {'version': 0})),
          202,
        ),
      );
      final result = await service.send(
        _ranchId,
        withdrawalDraft(),
        operationId: _operationId,
      ) as AffiliationWriteDone;
      expect(result.outcome, AffiliationWriteOutcome.withdrawalRegistered);
      expect(result.affiliation, isNull);
    });

    test('200 con withdrawal_request_id → withdrawalEffective', () async {
      final service = serviceFor(
        (_) => success(
          withdrawalData(
            resource: affiliationData(
              extra: {
                'version': 4,
                'status': 'ENDED',
                'ended_at': '2026-12-05T06:00:00Z',
              },
            ),
          ),
          200,
        ),
      );
      final result = await service.send(
        _ranchId,
        withdrawalDraft(),
        operationId: _operationId,
      ) as AffiliationWriteDone;
      expect(result.outcome, AffiliationWriteOutcome.withdrawalEffective);
      expect(result.affiliation!.status, AffiliationStatus.ended);
    });

    for (final (label, response) in <(String, http.Response Function())>[
      ('201 con withdrawal_request_id', () => success(withdrawalData(), 201)),
      (
        '202 sin withdrawal_request_id',
        () => success({'resource': affiliationData()}, 202),
      ),
      (
        '202 con withdrawal_request_id vacío',
        () => success({'withdrawal_request_id': ''}, 202),
      ),
      (
        '200 con withdrawal_request_id no texto',
        () => success({'withdrawal_request_id': 7}, 200),
      ),
      ('202 con data null', () => success(null, 202)),
    ]) {
      test('$label → outcomeUnknown', () async {
        final service = serviceFor((_) => response());
        final result = await service.send(
          _ranchId,
          withdrawalDraft(),
          operationId: _operationId,
        ) as AffiliationWriteFailed;
        expect(result.kind, AffiliationFailureKind.outcomeUnknown);
        expect(result.supportReference, _requestId);
      });
    }
  });

  final drafts = <(String, AffiliationWriteDraft Function())>[
    ('alta', requestDraft),
    ('baja', withdrawalDraft),
  ];

  group('Errores de send', () {
    test('400 VALIDATION_ERROR del alta: mensajes junto a su campo', () async {
      final service = serviceFor(
        (_) => failure(
          400,
          'VALIDATION_ERROR',
          message: 'Revisa la solicitud.',
          details: [
            detail('terms_version', 'Acepta la versión vigente.'),
            detail('shared_sections[0]', 'Sección no admitida.'),
            detail('shared_sections[3]', 'Sección repetida.'),
            detail('association_id', 'La asociación no existe.'),
            detail(null, 'La solicitud no es válida.'),
            detail('campo_desconocido', 'Dato no admitido.'),
          ],
        ),
      );
      final result = await service.send(
        _ranchId,
        requestDraft(),
        operationId: _operationId,
      ) as AffiliationWriteRejected;
      expect(result.fieldMessages, {
        AffiliationField.termsVersion: 'Acepta la versión vigente.',
        AffiliationField.sections: 'Sección no admitida.\nSección repetida.',
        AffiliationField.association: 'La asociación no existe.',
      });
      expect(result.generalMessages, [
        'La solicitud no es válida.',
        'Dato no admitido.',
      ]);
    });

    test('400 VALIDATION_ERROR de la baja: motivo junto a su campo', () async {
      final service = serviceFor(
        (_) => failure(
          400,
          'VALIDATION_ERROR',
          details: [
            detail('motivo', 'El motivo es muy corto.'),
            detail('motivo', 'El motivo es muy corto.'),
            detail('base_version', 'Versión inválida.'),
          ],
        ),
      );
      final result = await service.send(
        _ranchId,
        withdrawalDraft(),
        operationId: _operationId,
      ) as AffiliationWriteRejected;
      expect(result.fieldMessages, {
        AffiliationField.reason: 'El motivo es muy corto.',
      });
      expect(result.generalMessages, ['Versión inválida.']);
      expect(result.summary, 'El motivo es muy corto. Versión inválida.');
    });

    test('400 VALIDATION_ERROR sin detalles usa el mensaje general', () async {
      final service = serviceFor(
        (_) => failure(400, 'VALIDATION_ERROR', message: 'Revisa los datos.'),
      );
      final result = await service.send(
        _ranchId,
        requestDraft(),
        operationId: _operationId,
      ) as AffiliationWriteRejected;
      expect(result.fieldMessages, isEmpty);
      expect(result.generalMessages, ['Revisa los datos.']);
    });

    for (final (draftLabel, draft) in drafts) {
      for (final (code, kind) in [
        ('STATE_CONFLICT', AffiliationConflictKind.state),
        ('VERSION_CONFLICT', AffiliationConflictKind.version),
        ('IDEMPOTENCY_CONFLICT', AffiliationConflictKind.idempotency),
      ]) {
        test(
          '$draftLabel: 409 $code sin acuse → conflicto no durable',
          () async {
            final service = serviceFor((_) => failure(409, code));
            final result = await service.send(
              _ranchId,
              draft(),
              operationId: _operationId,
            ) as AffiliationWriteConflict;
            expect(result.kind, kind);
            expect(result.durable, isFalse);
            expect(result.supportReference, _requestId);
            final expected = conflictMessage(kind, draft());
            expect(result.message.title, expected.title);
            expect(result.message.action, expected.action);
          },
        );

        test('$draftLabel: 409 $code con acuse de esta operación → '
            'durable', () async {
          final service = serviceFor(
            (_) => failure(409, code, meta: receiptMeta()),
          );
          final result = await service.send(
            _ranchId,
            draft(),
            operationId: _operationId,
          ) as AffiliationWriteConflict;
          expect(result.kind, kind);
          expect(result.durable, isTrue);
        });
      }

      test('$draftLabel: acuse en mayúsculas de esta operación sigue siendo '
          'durable', () async {
        final service = serviceFor(
          (_) => failure(
            409,
            'STATE_CONFLICT',
            meta: receiptMeta(operationId: _operationId.toUpperCase()),
          ),
        );
        final result = await service.send(
          _ranchId,
          draft(),
          operationId: _operationId,
        ) as AffiliationWriteConflict;
        expect(result.durable, isTrue);
      });

      test('$draftLabel: acuse de otra operación → no durable', () async {
        final service = serviceFor(
          (_) => failure(
            409,
            'STATE_CONFLICT',
            meta: receiptMeta(operationId: _otherOperationId),
          ),
        );
        final result = await service.send(
          _ranchId,
          draft(),
          operationId: _operationId,
        ) as AffiliationWriteConflict;
        expect(result.durable, isFalse);
      });

      test('$draftLabel: acuse con estado que no es CONFLICT → no '
          'durable', () async {
        final service = serviceFor(
          (_) => failure(
            409,
            'VERSION_CONFLICT',
            meta: receiptMeta(status: 'CONFIRMED'),
          ),
        );
        final result = await service.send(
          _ranchId,
          draft(),
          operationId: _operationId,
        ) as AffiliationWriteConflict;
        expect(result.kind, AffiliationConflictKind.version);
        expect(result.durable, isFalse);
      });

      for (final (status, code, kind) in [
        (401, 'AUTHENTICATION_REQUIRED', AffiliationFailureKind.retryLater),
        (429, 'RATE_LIMITED', AffiliationFailureKind.retryLater),
        (403, 'PERMISSION_DENIED', AffiliationFailureKind.knownRejection),
        (404, 'NOT_FOUND', AffiliationFailureKind.knownRejection),
        (400, 'INVALID_REQUEST', AffiliationFailureKind.knownRejection),
        (409, 'CODIGO_FUTURO', AffiliationFailureKind.knownRejection),
        (500, 'INTERNAL_ERROR', AffiliationFailureKind.outcomeUnknown),
        (503, 'SERVICE_UNAVAILABLE', AffiliationFailureKind.outcomeUnknown),
      ]) {
        test('$draftLabel: $status $code → ${kind.name}', () async {
          final service = serviceFor(
            (_) => failure(
              status,
              code,
              details: [detail('motivo', 'No debe asociarse al campo.')],
            ),
          );
          final result = await service.send(
            _ranchId,
            draft(),
            operationId: _operationId,
          ) as AffiliationWriteFailed;
          expect(result.kind, kind);
          expect(result.supportReference, _requestId);
          expect(result.message.title, isNot(contains(code)));
        });
      }

      test('$draftLabel: sin conexión → outcomeUnknown', () async {
        final service = serviceFor(
          (_) => throw http.ClientException('sin red'),
        );
        final result = await service.send(
          _ranchId,
          draft(),
          operationId: _operationId,
        ) as AffiliationWriteFailed;
        expect(result.kind, AffiliationFailureKind.outcomeUnknown);
        expect(result.supportReference, isNull);
        expect(
          result.message.title,
          'No fue posible comunicarse con el servidor de OviApp.',
        );
      });

      test('$draftLabel: tiempo agotado → outcomeUnknown', () async {
        final service = serviceFor(
          (_) => Completer<http.Response>().future,
          timeout: const Duration(milliseconds: 20),
        );
        final result = await service.send(
          _ranchId,
          draft(),
          operationId: _operationId,
        ) as AffiliationWriteFailed;
        expect(result.kind, AffiliationFailureKind.outcomeUnknown);
        expect(
          result.message.title,
          'El servidor de OviApp tardó demasiado en responder.',
        );
      });

      test('$draftLabel: HTML de un proxy → outcomeUnknown', () async {
        final service = serviceFor(
          (_) => http.Response('<html>502</html>', 502),
        );
        final result = await service.send(
          _ranchId,
          draft(),
          operationId: _operationId,
        ) as AffiliationWriteFailed;
        expect(result.kind, AffiliationFailureKind.outcomeUnknown);
        expect(result.supportReference, isNull);
      });

      test('$draftLabel: x-request-id distinto de meta.request_id → '
          'outcomeUnknown', () async {
        final service = serviceFor(
          (_) => envelope({
            'success': true,
            'data': {
              'id': 'solicitud-1',
              'status': 'PENDING',
              'withdrawal_request_id': 'salida-1',
            },
            'meta': {'request_id': 'req-cuerpo'},
          }, draft() is WithdrawalDraft ? 202 : 201),
        );
        final result = await service.send(
          _ranchId,
          draft(),
          operationId: _operationId,
        ) as AffiliationWriteFailed;
        expect(result.kind, AffiliationFailureKind.outcomeUnknown);
        expect(result.supportReference, _requestId);
      });

      test('$draftLabel: un 409 con request_id distinto → outcomeUnknown, '
          'no conflicto', () async {
        final service = serviceFor(
          (_) => envelope({
            'success': false,
            'error': {
              'code': 'STATE_CONFLICT',
              'message': 'Mensaje del servidor.',
              'details': <Object?>[],
            },
            'meta': {'request_id': 'req-cuerpo', ...receiptMeta()},
          }, 409),
        );
        final result = await service.send(
          _ranchId,
          draft(),
          operationId: _operationId,
        ) as AffiliationWriteFailed;
        expect(result.kind, AffiliationFailureKind.outcomeUnknown);
      });

      test('$draftLabel: ranchId sin forma de UUID → notSent sin '
          'solicitudes', () async {
        final service = serviceFor(
          (_) => success({'id': 'x', 'status': 'PENDING'}, 201),
        );
        for (final bad in ['rancho-1', '', '../auth/me', '$_ranchId/x']) {
          final result = await service.send(
            bad,
            draft(),
            operationId: _operationId,
          ) as AffiliationWriteFailed;
          expect(result.kind, AffiliationFailureKind.notSent, reason: bad);
          expect(result.supportReference, isNull);
        }
        expect(requests, isEmpty);
      });

      test('$draftLabel: cada envío hace exactamente una solicitud, sin '
          'reintentar', () async {
        final service = serviceFor((_) => failure(503, 'SERVICE_UNAVAILABLE'));
        await service.send(_ranchId, draft(), operationId: _operationId);
        expect(requests, hasLength(1));
        await service.send(_ranchId, draft(), operationId: _operationId);
        expect(requests, hasLength(2));
        expect(requests[1].bodyBytes, requests[0].bodyBytes);
      });
    }

    test('baja con affiliationId sin forma de UUID → notSent sin '
        'solicitudes', () async {
      final service = serviceFor((_) => success({'x': 1}, 202));
      for (final bad in [
        'afiliacion-1',
        '',
        '../withdraw',
        '$_affiliationId/x',
      ]) {
        final result = await service.send(
          _ranchId,
          withdrawalDraft(affiliationId: bad),
          operationId: _operationId,
        ) as AffiliationWriteFailed;
        expect(result.kind, AffiliationFailureKind.notSent, reason: bad);
      }
      expect(requests, isEmpty);
    });

    test('ningún envío reintenta ante sin conexión o tiempo agotado', () async {
      final service = serviceFor(
        (_) => throw http.ClientException('respuesta perdida'),
      );
      await service.send(_ranchId, requestDraft(), operationId: _operationId);
      await service.send(
        _ranchId,
        withdrawalDraft(),
        operationId: _otherOperationId,
      );
      expect(requests, hasLength(2));
    });
  });

  group('lookupOperation', () {
    test('delega en la consulta de acuses inyectada', () async {
      final lookup = _RecordingLookup();
      var calls = 0;
      final service = ApiAffiliationService(
        ApiClient(
          config: testConfig,
          httpClient: MockClient((_) async {
            calls++;
            return failure(500, 'INTERNAL_ERROR');
          }),
        ),
        receipts: lookup,
      );
      final result = await service.lookupOperation(_operationId);
      expect(result, isA<ReceiptAbsent>());
      expect((result as ReceiptAbsent).supportReference, 'req-doble');
      expect(lookup.asked, [_operationId]);
      expect(calls, 0);
    });
  });

  group('send: acuse en la respuesta de éxito (ADR-005)', () {
    test('201 con el acuse de esta operación → requestRegistered', () async {
      final service = serviceFor(
        (_) => success(
          {'id': 'solicitud-1', 'status': 'PENDING'},
          201,
          meta: receiptMeta(status: 'CONFIRMED'),
        ),
      );
      final result = await service.send(
        _ranchId,
        requestDraft(),
        operationId: _operationId,
      );
      expect(result, isA<AffiliationWriteDone>());
    });

    test('202 con el acuse UNDER_REVIEW de esta operación → '
        'withdrawalRegistered', () async {
      final service = serviceFor(
        (_) => success(
          {'withdrawal_request_id': _otherAssociationId},
          202,
          meta: receiptMeta(status: 'UNDER_REVIEW'),
        ),
      );
      final result = await service.send(
        _ranchId,
        withdrawalDraft(),
        operationId: _operationId,
      ) as AffiliationWriteDone;
      expect(result.outcome, AffiliationWriteOutcome.withdrawalRegistered);
    });

    test('un acuse de otra operación no acredita el resultado', () async {
      final service = serviceFor(
        (_) => success(
          {'id': 'solicitud-1', 'status': 'PENDING'},
          201,
          meta: receiptMeta(
            operationId: _otherOperationId,
            status: 'CONFIRMED',
          ),
        ),
      );
      final result = await service.send(
        _ranchId,
        requestDraft(),
        operationId: _operationId,
      ) as AffiliationWriteFailed;
      expect(result.kind, AffiliationFailureKind.outcomeUnknown);
    });

    test('un acuse cuyo estado no corresponde al HTTP no acredita el '
        'resultado', () async {
      final service = serviceFor(
        (_) => success(
          {'withdrawal_request_id': _otherAssociationId},
          202,
          // 202 solo admite UNDER_REVIEW: este acuse está mal formado.
          meta: receiptMeta(status: 'CONFIRMED'),
        ),
      );
      final result = await service.send(
        _ranchId,
        withdrawalDraft(),
        operationId: _operationId,
      ) as AffiliationWriteFailed;
      expect(result.kind, AffiliationFailureKind.outcomeUnknown);
    });
  });
}
