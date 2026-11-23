import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import 'api_result.dart';
import 'contract_reader.dart';

/// Proveedor opcional del token de acceso para `Authorization: Bearer`.
///
/// Devuelve `null` cuando no hay sesión. El inicio de sesión y la renovación
/// de credenciales todavía no forman parte de esta versión.
typedef AccessTokenProvider = FutureOr<String?> Function();

/// Cliente HTTP común para OviAPI.
///
/// Toda respuesta pasa por [readContractResponse]; los fallos de red se
/// convierten en [ApiTransportError]. Nunca lanza excepciones por fallos de
/// comunicación y nunca reintenta por su cuenta.
class ApiClient {
  ApiClient({
    required this.config,
    required this._httpClient,
    this.accessTokenProvider,
    this.timeout = const Duration(seconds: 15),
  });

  final ApiConfigured config;
  final AccessTokenProvider? accessTokenProvider;
  final Duration timeout;
  final http.Client _httpClient;

  /// Consulta una ruta relativa a `/api/v1/`, por ejemplo `health/`.
  Future<ApiResult> get(String relativePath) async {
    final uri = config.resolve(relativePath);
    return await _send(
      (headers) => _httpClient.get(uri, headers: headers),
      const {},
    );
  }

  /// Envía [body] como JSON UTF-8 a una ruta relativa a `/api/v1/`.
  ///
  /// No reintenta: una escritura con respuesta perdida se resuelve con el
  /// mismo `operation_id` (ADR-005), decisión que toma quien llama.
  Future<ApiResult> post(String relativePath, Map<String, Object?> body) async {
    final uri = config.resolve(relativePath);
    final bytes = utf8.encode(jsonEncode(body));
    return await _send(
      (headers) => _httpClient.post(uri, headers: headers, body: bytes),
      const {'Content-Type': 'application/json'},
    );
  }

  Future<ApiResult> _send(
    Future<http.Response> Function(Map<String, String> headers) request,
    Map<String, String> extraHeaders,
  ) async {
    try {
      final headers = {...await _headers(), ...extraHeaders};
      final response = await request(headers).timeout(timeout);
      return readContractResponse(
        statusCode: response.statusCode,
        bodyBytes: response.bodyBytes,
        headers: response.headers,
      );
    } on TimeoutException {
      return const ApiTransportError(ApiTransportProblem.timeout);
    } on http.ClientException {
      return const ApiTransportError(ApiTransportProblem.noConnection);
    } on Exception {
      // Por ejemplo, fallos de TLS que `package:http` no envuelve en
      // ClientException. Se tratan como falta de comunicación.
      return const ApiTransportError(ApiTransportProblem.noConnection);
    }
  }

  Future<Map<String, String>> _headers() async {
    final headers = <String, String>{'Accept': 'application/json'};
    final token = await accessTokenProvider?.call();
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }
}

/// Ruta de la comprobación de disponibilidad, relativa a `/api/v1/`.
const String healthPath = 'health/';

/// Comprueba si OviAPI responde con el contrato esperado.
///
/// Un servidor que responde fuera del envoltorio de ADR-001 (por ejemplo,
/// una versión anterior sin `/api/v1/health/`) produce [ApiOutOfContract],
/// no un éxito.
Future<ApiResult> checkApiAvailability(ApiClient client) =>
    client.get(healthPath);
