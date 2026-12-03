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
/// Las respuestas JSON usan [readContractResponse]. Los fallos de red se
/// convierten en [ApiTransportError].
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

  /// Uses the same transport while obtaining credentials for a specific flow.
  ApiClient withAccessTokenProvider(AccessTokenProvider provider) => ApiClient(
    config: config,
    httpClient: _httpClient,
    timeout: timeout,
    accessTokenProvider: provider,
  );

  /// Pin one credential for an entire exchange, including receipt recovery.
  /// Clearing the session prevents any further authenticated requests.
  Future<ApiClient?> forDelivery(bool Function() isCurrent) async {
    if (!isCurrent()) return null;
    final token = await accessTokenProvider?.call();
    if (token == null || token.isEmpty || !isCurrent()) return null;
    return ApiClient(
      config: config,
      httpClient: _httpClient,
      timeout: timeout,
      accessTokenProvider: () {
        if (!isCurrent()) throw http.ClientException('Sesión cerrada.');
        return token;
      },
    );
  }

  /// Consulta una ruta relativa a `/api/v1/`, por ejemplo `health/`.
  Future<ApiResult> get(String relativePath, {bool Function()? canSend}) async {
    final request = http.Request('GET', _resolveRequest(relativePath))
      ..followRedirects = false;
    return _send<ApiResult>(
      request,
      _readJson,
      (error) => error,
      canSend: canSend,
    );
  }

  /// Envía JSON una sola vez. Un error de transporte no indica si se aplicó.
  Future<ApiResult> post(
    String relativePath, {
    required Map<String, Object?> body,
    bool Function()? canSend,
    void Function()? onDispatch,
  }) => _sendJson(
    'POST',
    relativePath,
    body,
    canSend: canSend,
    onDispatch: onDispatch,
  );

  /// Modifica un recurso con JSON una sola vez. Se conserva el control
  /// de sesión de [post] cuando el llamador proporciona [canSend].
  Future<ApiResult> patch(
    String relativePath, {
    required Map<String, Object?> body,
    bool Function()? canSend,
  }) => _sendJson('PATCH', relativePath, body, canSend: canSend);

  Future<ApiResult> _sendJson(
    String method,
    String relativePath,
    Map<String, Object?> body, {
    bool Function()? canSend,
    void Function()? onDispatch,
  }) async {
    final request = http.Request(method, _resolveRequest(relativePath))
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json; charset=utf-8'
      ..bodyBytes = utf8.encode(jsonEncode(body));
    return _send<ApiResult>(
      request,
      _readJson,
      (error) => error,
      canSend: canSend,
      onDispatch: onDispatch,
    );
  }

  /// Sends a single DELETE through the common ADR-001/002 reader.
  Future<ApiResult> delete(
    String relativePath, {
    bool Function()? canSend,
  }) async {
    final request = http.Request('DELETE', _resolveRequest(relativePath))
      ..followRedirects = false;
    return _send<ApiResult>(
      request,
      _readJson,
      (error) => error,
      canSend: canSend,
    );
  }

  /// Entrega el cuerpo 2xx sin decodificar texto o JSON ni verificar el hash.
  /// Son los bytes expuestos por el cliente HTTP, tras su descompresión
  /// transparente si la aplica. Un cliente personalizado debe entregar el
  /// cuerpo descomprimido para verificar huellas ADR-007.
  /// Las respuestas HTTP de error usan el lector JSON común.
  Future<ApiBytesResult> getBytes(String relativePath) async {
    final request = http.Request('GET', _resolveRequest(relativePath))
      ..followRedirects = false;
    return _send<ApiBytesResult>(
      request,
      (response) {
        if (response.statusCode < 200 || response.statusCode >= 300) {
          return _readJson(response) as ApiFailure;
        }
        return ApiBytesResponse(
          statusCode: response.statusCode,
          bytes: response.bodyBytes,
          headers: response.headers,
          requestId: response.headers[requestIdHeader],
        );
      },
      (error) => error,
      accept: 'application/octet-stream, application/json',
    );
  }

  /// Envía JSON y recibe un archivo, para las partes temporales de API-053.
  Future<ApiBytesResult> postBytes(
    String relativePath, {
    required Map<String, Object?> body,
  }) async {
    final request = http.Request('POST', _resolveRequest(relativePath))
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json; charset=utf-8'
      ..bodyBytes = utf8.encode(jsonEncode(body));
    return _send<ApiBytesResult>(
      request,
      (response) {
        if (response.statusCode < 200 || response.statusCode >= 300) {
          return _readJson(response) as ApiFailure;
        }
        return ApiBytesResponse(
          statusCode: response.statusCode,
          bytes: response.bodyBytes,
          headers: response.headers,
          requestId: response.headers[requestIdHeader],
        );
      },
      (error) => error,
      accept: 'application/octet-stream, application/json',
    );
  }

  Future<ApiResult> uploadPhoto(
    String relativePath, {
    required Map<String, String> fields,
    required List<int> bytes,
    String filename = 'evidencia',
    bool Function()? canSend,
    void Function()? onDispatch,
  }) {
    final request = http.MultipartRequest('POST', _resolveRequest(relativePath))
      ..followRedirects = false
      ..fields.addAll(fields)
      ..files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: filename),
      );
    return _send<ApiResult>(
      request,
      _readJson,
      (error) => error,
      canSend: canSend,
      onDispatch: onDispatch,
    );
  }

  Uri _resolveRequest(String relativePath) {
    final resolved = config.resolve(relativePath);
    if (resolved.origin != config.baseUri.origin ||
        !resolved.path.startsWith(config.baseUri.path) ||
        resolved.hasFragment) {
      throw ArgumentError('La ruta debe permanecer dentro de OviAPI.');
    }
    return resolved;
  }

  Future<T> _send<T>(
    http.BaseRequest request,
    T Function(http.Response) read,
    T Function(ApiTransportError) transportError, {
    String accept = 'application/json',
    bool Function()? canSend,
    void Function()? onDispatch,
  }) => _exchange(
    (headers) async {
      request.headers.addAll(headers);
      onDispatch?.call();
      return http.Response.fromStream(await _httpClient.send(request));
    },
    read,
    transportError,
    accept: accept,
    canSend: canSend,
  );

  static ApiResult _readJson(http.Response response) => readContractResponse(
    statusCode: response.statusCode,
    bodyBytes: response.bodyBytes,
    headers: response.headers,
  );

  Future<T> _exchange<T>(
    Future<http.Response> Function(Map<String, String>) send,
    T Function(http.Response) read,
    T Function(ApiTransportError) transportError, {
    String accept = 'application/json',
    bool Function()? canSend,
  }) async {
    try {
      const cancelled = ApiTransportError(ApiTransportProblem.noConnection);
      if (canSend != null && !canSend()) return transportError(cancelled);
      final headers = await (canSend == null
          ? _headers(accept)
          : _headers(accept).timeout(timeout));
      // The session may change while the token provider is awaiting credentials.
      if (canSend != null &&
          (!canSend() || !headers.containsKey('Authorization'))) {
        return transportError(cancelled);
      }
      return read(await send(headers).timeout(timeout));
    } on TimeoutException {
      return transportError(
        const ApiTransportError(ApiTransportProblem.timeout),
      );
    } on Exception {
      return transportError(
        const ApiTransportError(ApiTransportProblem.noConnection),
      );
    }
  }

  Future<Map<String, String>> _headers(String accept) async {
    final headers = <String, String>{'Accept': accept};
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
