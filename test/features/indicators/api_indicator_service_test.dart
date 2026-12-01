import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/indicators/api_indicator_service.dart';
import 'package:ovimobile/features/indicators/indicator_service.dart';

const _requestId = 'req-indicadores';
const _ranchId = '6f708192-0001-4f60-9b72-000000000050';

http.Response _success(Object data) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'success': true,
      'data': data,
      'meta': {'request_id': _requestId},
    }),
  ),
  200,
  headers: {'x-request-id': _requestId},
);

Map<String, Object?> _indicator({String? ranchId}) => {
  'code': 'live_inventory',
  'name': 'Inventario vivo al corte',
  'period': '2026-08',
  'fecha_corte': '2026-08-15',
  'formula': 'altas − bajas',
  'numerator': 110,
  'denominator': 1,
  'value': 110,
  'unit': 'animales',
  'version': 1,
  'is_provisional': false,
  'quality': 'COMPLETE',
  'missing_count': 0,
  'missing_details': <Object?>[],
  ...?ranchId == null ? null : {'ranch_id': ranchId},
};

void main() {
  test('consulta el indicador bajo el ranch_id solicitado', () async {
    late http.Request sent;
    final client = ApiClient(
      config:
          ApiConfig.parse('https://api-prueba.example.test') as ApiConfigured,
      httpClient: MockClient((request) async {
        sent = request;
        return _success([_indicator(ranchId: _ranchId)]);
      }),
    );
    final service = ApiIndicatorService(client);

    final result = await service.loadIndicators(ranchId: _ranchId);

    expect(sent.url.path, '/api/v1/ranches/$_ranchId/indicators/');
    expect(result, isA<IndicatorListLoaded>());
  });

  test('rechaza respuesta que declara otro rancho', () async {
    final client = ApiClient(
      config:
          ApiConfig.parse('https://api-prueba.example.test') as ApiConfigured,
      httpClient: MockClient(
        (_) async => _success([
          _indicator(ranchId: '7f708192-0001-4f60-9b72-000000000051'),
        ]),
      ),
    );

    expect(
      await ApiIndicatorService(client).loadIndicators(ranchId: _ranchId),
      isA<IndicatorListFailed>(),
    );
  });
}
