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

  test(
    'lee el contrato del API para consultas sin periodo ni presupuesto',
    () async {
      const period = {
        'fecha_desde': null,
        'fecha_hasta': null,
        'fecha_corte': '2026-08-15',
        'cohorte_id': null,
      };
      const row = {
        ...period,
        'ranch_id': _ranchId,
        'periodo': period,
        'codigo': 'INVENTARIO_VIVO_CORTE',
        'nombre': 'Inventario vivo al corte',
        'formula': 'Identidades activas al corte',
        'numerador': 110,
        'denominador': 1,
        'valor': 110.0,
        'unidad': 'animal',
        'quality': 'FINAL',
        'coverage': {'observed': 110, 'missing': 0, 'total': 110, 'ratio': 1},
        'calculation_version': 4,
        'definition_version': '1.1',
      };
      final client = ApiClient(
        config:
            ApiConfig.parse('https://api-prueba.example.test') as ApiConfigured,
        httpClient: MockClient(
          (_) async => _success([
            row,
            {
              ...row,
              'codigo': 'COSTO_ALIMENTARIO_PREVISTO',
              'nombre': 'Costo alimentario previsto',
              'unidad': 'MXN',
              'numerador': null,
              'denominador': 0,
              'valor': null,
              'quality': 'NOT_CALCULABLE',
              'explanation': 'Se requiere una fórmula.',
              'coverage': {
                'observed': 0,
                'missing': 0,
                'total': 0,
                'ratio': null,
              },
              'faltantes': ['Fórmula pendiente'],
            },
            {
              ...row,
              'codigo': 'PRENEZ_POR_CAMPANA',
              'nombre': 'Preñez por campaña',
              'unidad': '%',
              'numerador': 8,
              'denominador': 10,
              'valor': 80.0,
              'quality': 'PROVISIONAL',
              'coverage': {
                'observed': 8,
                'missing': 2,
                'total': 10,
                'ratio': 0.8,
              },
            },
          ]),
        ),
      );
      final result = await ApiIndicatorService(client)
          .loadIndicators(ranchId: _ranchId);

      final rows = (result as IndicatorListLoaded).indicators;
      expect(rows[0].period, isNull);
      expect(rows[0].version, 4);
      expect(rows[0].definitionVersion, '1.1');
      expect(rows[1].isEconomic, isTrue);
      expect(rows[1].hasNoBase, isTrue);
      expect(rows[1].numerator, isNull);
      expect(rows[1].missingCount, 1);
      expect(rows[1].explanation, 'Se requiere una fórmula.');
      expect(rows[2].isProvisional, isTrue);
      expect(rows[2].missingCount, 2);
    },
  );
}
