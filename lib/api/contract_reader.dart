import 'dart:convert';

import 'api_result.dart';

/// Nombre del encabezado de trazabilidad (en minúsculas, como lo entrega
/// `package:http`).
const String requestIdHeader = 'x-request-id';

/// Lector común del contrato de respuestas de OviAPI (ADR-001 y ADR-002).
///
/// Tolera campos nuevos, pero exige los obligatorios, incluida la
/// coincidencia exacta entre `meta.request_id` y el encabezado
/// `X-Request-ID`. Todo lo que no cumpla el envoltorio se informa como
/// [ApiOutOfContract], sin suponer éxito.
ApiResult readContractResponse({
  required int statusCode,
  required List<int> bodyBytes,
  required Map<String, String> headers,
}) {
  final headerRequestId = _nonEmpty(headers[requestIdHeader]);

  ApiOutOfContract outOfContract(ApiContractProblem problem) =>
      ApiOutOfContract(
        statusCode: statusCode,
        problem: problem,
        requestId: headerRequestId,
      );

  if (statusCode == 204) {
    return ApiSuccess(
      statusCode: statusCode,
      data: null,
      hasBody: false,
      requestId: headerRequestId,
    );
  }

  if (bodyBytes.isEmpty) {
    return outOfContract(ApiContractProblem.missingBody);
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bodyBytes));
  } on FormatException {
    return outOfContract(ApiContractProblem.notJson);
  }

  if (decoded is! Map<String, Object?>) {
    return outOfContract(ApiContractProblem.unrecognizedJson);
  }

  final meta = decoded['meta'];
  final metaRequestId = meta is Map<String, Object?>
      ? _nonEmpty(meta['request_id'])
      : null;
  if (metaRequestId == null) {
    return outOfContract(ApiContractProblem.unrecognizedJson);
  }
  // ADR-001: en toda respuesta JSON normalizada, `meta.request_id` y el
  // encabezado `X-Request-ID` coinciden exactamente. Si el encabezado falta
  // o difiere, la respuesta queda fuera de contrato aunque el envoltorio sea
  // válido; se conservan ambos identificadores para diagnóstico.
  final requestIdsMatch = headerRequestId == metaRequestId;
  ApiOutOfContract requestIdMismatch() => ApiOutOfContract(
    statusCode: statusCode,
    problem: ApiContractProblem.requestIdMismatch,
    requestId: headerRequestId,
    bodyRequestId: metaRequestId,
  );

  final isHttpSuccess = statusCode >= 200 && statusCode < 300;
  final success = decoded['success'];

  if (success == true) {
    if (!isHttpSuccess ||
        !decoded.containsKey('data') ||
        decoded.containsKey('error')) {
      return outOfContract(ApiContractProblem.unrecognizedJson);
    }
    if (!requestIdsMatch) {
      return requestIdMismatch();
    }
    return ApiSuccess(
      statusCode: statusCode,
      data: decoded['data'],
      hasBody: true,
      requestId: metaRequestId,
      meta: Map.unmodifiable(meta as Map<String, Object?>),
    );
  }

  if (success == false) {
    // ADR-001: no se devuelve 2xx con `success: false`.
    if (isHttpSuccess || decoded.containsKey('data')) {
      return outOfContract(ApiContractProblem.unrecognizedJson);
    }
    final error = decoded['error'];
    if (error is! Map<String, Object?>) {
      return outOfContract(ApiContractProblem.unrecognizedJson);
    }
    final code = _nonEmpty(error['code']);
    final message = _nonEmpty(error['message']);
    final details = _readDetails(error['details']);
    if (code == null || message == null || details == null) {
      return outOfContract(ApiContractProblem.unrecognizedJson);
    }
    if (!requestIdsMatch) {
      return requestIdMismatch();
    }
    return ApiNormalizedError(
      statusCode: statusCode,
      code: code,
      message: message,
      details: details,
      requestId: metaRequestId,
    );
  }

  return outOfContract(ApiContractProblem.unrecognizedJson);
}

/// Devuelve `null` si `details` no es una lista de incidencias válidas.
List<ApiErrorDetail>? _readDetails(Object? raw) {
  if (raw is! List<Object?>) {
    return null;
  }
  final details = <ApiErrorDetail>[];
  for (final item in raw) {
    if (item is! Map<String, Object?> || !item.containsKey('field')) {
      return null;
    }
    final field = item['field'];
    if (field != null && _nonEmpty(field) == null) {
      return null;
    }
    final code = _nonEmpty(item['code']);
    final message = _nonEmpty(item['message']);
    if (code == null || message == null) {
      return null;
    }
    details.add(
      ApiErrorDetail(field: field as String?, code: code, message: message),
    );
  }
  return List.unmodifiable(details);
}

String? _nonEmpty(Object? value) =>
    value is String && value.isNotEmpty ? value : null;
