// ApiTransferService contra respuestas simuladas con la forma de DOC-002
// 1.6.9 (OviAPI todavía no publica estas rutas). Datos ficticios.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/transfers/api_transfer_service.dart';
import 'package:ovimobile/features/transfers/transfer_models.dart';
import 'package:ovimobile/features/transfers/transfer_service.dart';

import '../support/fixtures.dart';

const _transfer = '00000000-0000-4000-8000-00000000006e';
const _origin = '00000000-0000-4000-8000-000000000064';
const _destination = '00000000-0000-4000-8000-000000000065';
const _a = '00000000-0000-4000-8000-000000000066';
const _b = '00000000-0000-4000-8000-000000000067';
const _op = '00000000-0000-4000-8000-00000000006f';
const _request = 'b0b0b0b0-0000-4000-8000-000000000001';

Map<String, Object?> _movement({String status = 'PENDING_ACCEPTANCE'}) => {
  'id': _transfer,
  'version': 2,
  'created_at': '2026-11-16T18:00:00Z',
  'updated_at': '2026-11-16T18:00:00Z',
  'tipo': 'TRANSFER',
  'animal_ids': [_a, _b],
  'origen_ranch_id': _origin,
  'destino_ranch_id': _destination,
  'fecha_entrega': '2026-11-17',
  'status': status,
  'folios_destino': <Object?>[],
  'expires_at': '2026-11-23T18:00:00Z',
};

http.Response _json(int status, Map<String, Object?> body) => http.Response(
  jsonEncode(body),
  status,
  headers: {
    'content-type': 'application/json; charset=utf-8',
    'x-request-id': _request,
  },
);

http.Response _ok(
  Object? data, {
  int status = 200,
  Map<String, Object?>? meta,
}) => _json(status, {
  'success': true,
  'data': data,
  'meta': {'request_id': _request, ...?meta},
});

http.Response _error(
  int status,
  String code, {
  List<Map<String, Object?>> details = const [],
  Map<String, Object?>? receipt,
}) => _json(status, {
  'success': false,
  'error': {'code': code, 'message': 'Mensaje ficticio.', 'details': details},
  'meta': {'request_id': _request, 'receipt': ?receipt},
});

const _pagination = {
  'pagination': {
    'page': 1,
    'page_size': 25,
    'total_items': 1,
    'total_pages': 1,
    'has_next': false,
    'has_previous': false,
  },
};

({ApiTransferService service, List<http.Request> requests}) _service(
  http.Response Function(http.Request) respond,
) {
  final requests = <http.Request>[];
  final client = MockClient((request) async {
    requests.add(request);
    return respond(request);
  });
  return (
    service: ApiTransferService(
      ApiClient(config: testConfig, httpClient: client),
    ),
    requests: requests,
  );
}

TransferAcceptance _acceptance() => TransferAcceptance(
  id: _transfer,
  baseVersion: 2,
  folios: const [
    TransferFolio(animalId: _a, folio: 'DEST-001'),
    TransferFolio(animalId: _b, folio: 'DEST-002'),
  ],
  deliveryDate: const CalendarDate(2026, 11, 17),
  acknowledged: const [],
  versions: const [
    TransferAnimalVersion(animalId: _a, version: 5),
    TransferAnimalVersion(animalId: _b, version: 7),
  ],
);

void main() {
  test(
    'lista por lado y solo acepta elementos de este rancho en ese lado',
    () async {
      final ok = _service((_) => _ok([_movement()], meta: _pagination));
      final loaded = await ok.service.listTransfers(
        ranchId: _destination,
        direction: TransferDirection.incoming,
      );
      expect(loaded, isA<TransferListLoaded>());
      expect(
        ok.requests.single.url.path,
        '/api/v1/ranches/$_destination/transfers/',
      );
      expect(ok.requests.single.url.queryParameters['direction'], 'INCOMING');

      // El servidor devolvió una de otro lado: no se muestra nada.
      final wrong = _service((_) => _ok([_movement()], meta: _pagination));
      expect(
        await wrong.service.listTransfers(
          ranchId: _destination,
          direction: TransferDirection.outgoing,
        ),
        isA<TransferListFailed>(),
      );
    },
  );

  test(
    'el detalle debe ser la transferencia pedida y de este rancho',
    () async {
      final ok = _service((_) => _ok(_movement()));
      expect(
        await ok.service.fetchTransfer(ranchId: _origin, transferId: _transfer),
        isA<TransferDetailLoaded>(),
      );
      final other = _service((_) => _ok(_movement()));
      expect(
        await other.service.fetchTransfer(
          ranchId: '00000000-0000-4000-8000-0000000000aa',
          transferId: _transfer,
        ),
        isA<TransferDetailFailed>(),
      );
      final notUuid = _service((_) => _ok(_movement()));
      expect(
        await notUuid.service.fetchTransfer(
          ranchId: 'x',
          transferId: _transfer,
        ),
        isA<TransferDetailFailed>(),
      );
      expect(notUuid.requests, isEmpty);
    },
  );

  test('cada acción usa su ruta específica y su cuerpo congelado', () async {
    final s = _service((_) => _ok(_movement(status: 'ACCEPTED')));
    await s.service.send(_destination, _acceptance(), operationId: _op);
    await s.service.send(
      _destination,
      TransferRejection(
        id: _transfer,
        baseVersion: 2,
        reason: 'Sin corral libre',
      ),
      operationId: _op,
    );
    await s.service.send(
      _origin,
      TransferConfirmation(
        id: _transfer,
        baseVersion: 1,
        versions: const [TransferAnimalVersion(animalId: _a, version: 5)],
        acknowledged: const [],
      ),
      operationId: _op,
    );
    await s.service.send(
      _origin,
      TransferCancellation(
        id: _transfer,
        baseVersion: 1,
        reason: 'El comprador canceló',
      ),
      operationId: _op,
    );
    await s.service.send(
      _origin,
      TransferDraft(
        destinationRanchId: _destination,
        deliveryDate: const CalendarDate(2026, 12, 1),
        reason: 'Venta acordada con el vecino',
        versions: const [TransferAnimalVersion(animalId: _a, version: 5)],
      ),
      operationId: _op,
    );
    expect(s.requests.map((r) => '${r.method} ${r.url.path}'), [
      'POST /api/v1/ranches/$_destination/transfers/$_transfer/accept/',
      'POST /api/v1/ranches/$_destination/transfers/$_transfer/reject/',
      'POST /api/v1/ranches/$_origin/transfers/$_transfer/confirm/',
      'POST /api/v1/ranches/$_origin/transfers/$_transfer/cancel/',
      'POST /api/v1/ranches/$_origin/transfers/',
    ]);
    expect(
      jsonDecode(s.requests.first.body),
      _acceptance().toJson(operationId: _op),
    );
  });

  test('enlaza la operación anterior solo cuando se indica', () async {
    final s = _service((_) => _ok(_movement(status: 'ACCEPTED')));
    await s.service.send(_destination, _acceptance(), operationId: _op);
    const previous = '00000000-0000-4000-8000-000000000071';
    await s.service.send(
      _destination,
      _acceptance(),
      operationId: _op,
      supersedesOperationId: previous,
    );
    final first = jsonDecode(s.requests[0].body) as Map<String, Object?>;
    final second = jsonDecode(s.requests[1].body) as Map<String, Object?>;
    expect(first.containsKey('supersedes_operation_id'), isFalse);
    expect(second['supersedes_operation_id'], previous);
  });

  test('aceptación registrada: lee la transferencia devuelta', () async {
    final s = _service((_) => _ok(_movement(status: 'ACCEPTED')));
    final result = await s.service.send(
      _destination,
      _acceptance(),
      operationId: _op,
    );
    expect(result, isA<TransferWriteDone>());
    expect(
      (result as TransferWriteDone).transfer!.status,
      TransferStatus.accepted,
    );
  });

  test(
    'folio ocupado: 409 con la posición marcada y el acuse propio',
    () async {
      final s = _service(
        (_) => _error(
          409,
          'ANIMAL_FOLIO_CONFLICT',
          details: [
            {
              'field': 'folios_destino[1].folio',
              'code': 'ALREADY_EXISTS',
              'message': 'El folio ya está registrado en el rancho destino.',
            },
          ],
          receipt: {
            'operation_id': _op,
            'status': 'CONFLICT',
            'received_at': '2026-11-17T18:00:00Z',
            'resource_id': null,
            'resource_version': null,
          },
        ),
      );
      final result = await s.service.send(
        _destination,
        _acceptance(),
        operationId: _op,
      );
      expect(result, isA<TransferWriteConflict>());
      final conflict = result as TransferWriteConflict;
      expect(conflict.kind, TransferConflictKind.folio);
      expect(conflict.folioAnimalIndexes, {1});
      expect(conflict.durable, isTrue);
    },
  );

  test('clasifica los fallos según si el servidor pudo aplicarla', () async {
    Future<TransferWriteResult> send(http.Response response) =>
        _service((_) => response).service
            .send(_destination, _acceptance(), operationId: _op);

    expect(
      await send(
        _error(
          400,
          'VALIDATION_ERROR',
          details: [
            {
              'field': 'fecha_entrega',
              'code': 'OUT_OF_RANGE',
              'message': 'No puede ser futura.',
            },
          ],
        ),
      ),
      isA<TransferWriteRejected>(),
    );
    expect(
      ((await send(
        _error(409, 'STATE_CONFLICT'),
      )) as TransferWriteConflict).durable,
      isFalse,
    );
    expect(
      ((await send(_error(429, 'RATE_LIMITED'))) as TransferWriteFailed).kind,
      TransferFailureKind.retryLater,
    );
    expect(
      ((await send(
        _error(401, 'AUTHENTICATION_REQUIRED'),
      )) as TransferWriteFailed).kind,
      TransferFailureKind.retryLater,
    );
    expect(
      ((await send(
        _error(403, 'PERMISSION_DENIED'),
      )) as TransferWriteFailed).kind,
      TransferFailureKind.knownRejection,
    );
    expect(
      ((await send(
        _error(503, 'SERVICE_UNAVAILABLE'),
      )) as TransferWriteFailed).kind,
      TransferFailureKind.outcomeUnknown,
    );
    expect(
      ((await send(
        http.Response('<html></html>', 502),
      )) as TransferWriteFailed).kind,
      TransferFailureKind.outcomeUnknown,
    );
    final lost = await ApiTransferService(
      ApiClient(
        config: testConfig,
        httpClient: MockClient((_) async => throw http.ClientException('x')),
      ),
    ).send(_destination, _acceptance(), operationId: _op);
    expect(
      (lost as TransferWriteFailed).kind,
      TransferFailureKind.outcomeUnknown,
    );
  });

  test('sin identificadores con forma de UUID no envía nada', () async {
    final s = _service((_) => _ok(null));
    final result = await s.service.send(
      'rancho-sin-forma',
      _acceptance(),
      operationId: _op,
    );
    expect((result as TransferWriteFailed).kind, TransferFailureKind.notSent);
    expect(s.requests, isEmpty);
  });
}
