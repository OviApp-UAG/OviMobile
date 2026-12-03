import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/commercial/api_commercial_service.dart';
import 'package:ovimobile/features/commercial/commercial_models.dart';

const _ranchId = 'ranch-123';
const _offerId = '10000000-0000-4000-8000-000000000011';
const _requestId = 'req-commercial-fixture';
final _config = ApiConfig.parse('https://api-test.example') as ApiConfigured;

http.Response _success(Object? data, int status, {http.Request? command}) =>
    http.Response(
      jsonEncode({
        'success': true,
        'data': data,
        'meta': {
          'request_id': _requestId,
          if (command != null)
            'receipt': {
              'operation_id': (jsonDecode(command.body) as Map)['operation_id'],
              'resource_id': _offerId,
              'resource_version': 2,
              'status': 'CONFIRMED',
              'received_at': '2026-12-02T18:00:00Z',
            },
        },
      }),
      status,
      headers: {'content-type': 'application/json', 'x-request-id': _requestId},
    );

Map<String, Object?> _offer({String status = 'DRAFT'}) => {
  'id': _offerId,
  'animal_id': 'animal-123',
  'ranch_id': _ranchId,
  'version': 2,
  'status': status,
  'visibilidad': 'ASSOCIATION',
  'photo_ids': ['file-1'],
  'precio_mxn': null,
};

CommercialOfferDraft _draft() => CommercialOfferDraft(
  animalId: 'animal-123',
  description: 'Publicación autorizada',
  photoIds: const ['file-1'],
  publicFields: const [PublicOfferField.description],
  visibility: OfferVisibility.association,
  askingPrice: true,
  priceMxn: null,
  municipality: 'Municipio aproximado',
  contactValue: '5551234567',
  contactChannel: 'PHONE',
  contactConsent: true,
);

void main() {
  test(
    'POST de borrador envía campos permitidos y rechaza offline antes de red',
    () async {
      http.Request? sent;
      final service = ApiCommercialService(
        ApiClient(
          config: _config,
          httpClient: MockClient((request) async {
            sent = request;
            return _success(_offer(), 201, command: request);
          }),
        ),
      );

      final offline = await service.createDraft(
        ranchId: _ranchId,
        draft: _draft(),
        online: false,
      );
      expect(offline, isA<CommercialFailed>());
      expect(sent, isNull);

      final online = await service.createDraft(
        ranchId: _ranchId,
        draft: _draft(),
        online: true,
      );
      expect(online, isA<CommercialSucceeded>());
      expect(sent?.url.path, endsWith('/api/v1/ranches/$_ranchId/offers/'));
      final body = jsonDecode(sent!.body) as Map<String, Object?>;
      expect(
        body.keys,
        containsAll([
          'animal_id',
          'descripcion',
          'photo_ids',
          'precio_mxn',
          'municipio',
          'visibilidad',
        ]),
      );
      expect(body.keys, isNot(contains('expediente')));
      expect(body.keys, isNot(contains('direccion_exacta')));
      expect(body.keys, isNot(contains('telefono_trabajador')));
    },
  );

  test('publicación externa exige consentimiento y envía confirmaciones explícitas', () async {
    http.Request? sent;
    final service = ApiCommercialService(
      ApiClient(
        config: _config,
        httpClient: MockClient((request) async {
          sent = request;
          return _success(_offer(status: 'PUBLISHED'), 200, command: request);
        }),
      ),
    );
    final denied = await service.publish(
      ranchId: _ranchId,
      offerId: _offerId,
      baseVersion: 2,
      associationId: 'association-fixture',
      confirmedFields: const [PublicOfferField.description],
      confirmedAudience: OfferVisibility.external,
      ownerConfirmed: false,
      online: true,
    );
    expect(denied, isA<CommercialFailed>());
    expect(sent, isNull);

    final published = await service.publish(
      ranchId: _ranchId,
      offerId: _offerId,
      baseVersion: 2,
      associationId: 'association-fixture',
      confirmedFields: const [
        PublicOfferField.description,
        PublicOfferField.sex,
      ],
      confirmedAudience: OfferVisibility.external,
      ownerConfirmed: true,
      online: true,
    );
    expect(published, isA<CommercialSucceeded>());
    expect(
      sent?.url.path,
      endsWith('/ranches/$_ranchId/offers/$_offerId/publish/'),
    );
    final body = jsonDecode(sent!.body) as Map<String, Object?>;
    expect(body['operation_id'], isA<String>());
    expect(body['base_version'], 2);
    expect(body['campos_publicos_confirmados'], ['sexo']);
    expect(body['audiencia_confirmada'], {
      'visibilidad': 'EXTERNAL',
      'association_id': 'association-fixture',
    });
  });

  test('respuesta cerrada actualiza disponibilidad y reserva no manda datos de movimiento/cobro', () async {
    var requestNumber = 0;
    final service = ApiCommercialService(
      ApiClient(
        config: _config,
        httpClient: MockClient((request) async {
          requestNumber++;
          if (request.url.path.endsWith('/reserve/')) {
            final body = jsonDecode(request.body) as Map<String, Object?>;
            expect(body.keys, isNot(contains('movement_id')));
            expect(body.keys, isNot(contains('importe_mxn')));
            return _success(_offer(status: 'RESERVED'), 200, command: request);
          }
          return _success([_offer(status: 'CLOSED')], 200);
        }),
      ),
    );
    final reserved = await service.reserve(
      ranchId: _ranchId,
      offerId: _offerId,
      baseVersion: 2,
      online: true,
    );
    expect(
      (reserved as CommercialSucceeded).offer.status,
      OfferStatus.reserved,
    );
    final list =
        await service.listOffers(ranchId: _ranchId) as CommercialListLoaded;
    expect(list.offers.single.status, OfferStatus.closed);
    expect(requestNumber, 2);
  });
}
