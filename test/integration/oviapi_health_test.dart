// Comprobación opcional contra un OviAPI real (sin simulaciones).
//
// Se omite salvo que se indique la dirección del servidor:
//
//   $env:OVIAPI_TEST_BASE_URL = 'http://localhost:8000'
//   flutter test test/integration/oviapi_health_test.dart
//
// Usa el mismo ApiConfig, ApiClient y lector del contrato que la aplicación.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/config/api_config.dart';

void main() {
  final baseUrl = Platform.environment['OVIAPI_TEST_BASE_URL'] ?? '';

  test(
    'GET health/ de un OviAPI real cumple el envoltorio de ADR-001',
    () async {
      final config = ApiConfig.parse(baseUrl);
      expect(
        config,
        isA<ApiConfigured>(),
        reason: 'OVIAPI_TEST_BASE_URL debe ser una dirección válida.',
      );

      final httpClient = http.Client();
      addTearDown(httpClient.close);
      final client = ApiClient(
        config: config as ApiConfigured,
        httpClient: httpClient,
      );

      final result = await checkApiAvailability(client);

      expect(
        result,
        isA<ApiSuccess>(),
        reason: 'El servidor respondió con ${result.runtimeType}.',
      );
      expect(result.requestId, isNotNull);
    },
    skip: baseUrl.isEmpty
        ? 'Define OVIAPI_TEST_BASE_URL para ejecutar esta comprobación.'
        : false,
  );
}
