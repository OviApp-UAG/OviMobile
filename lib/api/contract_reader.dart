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
  if (meta is! Map<String, Object?>) {
    return outOfContract(ApiContractProblem.unrecognizedJson);
  }
  final metaRequestId = _nonEmpty(meta['request_id']);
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
      meta: Map.unmodifiable(meta),
      receipt: _readReceipt(meta, statusCode),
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
      receipt: _readReceipt(meta, statusCode),
    );
  }

  return outOfContract(ApiContractProblem.unrecognizedJson);
}

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);
final _operationUuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  caseSensitive: false,
);
final _utcInstant = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$');

ApiReceiptMetadata _readReceipt(Map<String, Object?> meta, int statusCode) {
  if (!meta.containsKey('receipt')) return const ApiReceiptAbsent();
  // La consulta de un acuse ya guardado responde 200 con su estado registrado.
  return readReceiptObject(
        meta['receipt'],
        statusOf: (status) => switch ((statusCode, status)) {
          (200 || 201, 'CONFIRMED') => ApiReceiptStatus.confirmed,
          (200 || 201, 'EVIDENCE_PENDING') => ApiReceiptStatus.evidencePending,
          (200 || 202, 'UNDER_REVIEW') => ApiReceiptStatus.underReview,
          (200 || 409, 'CONFLICT') => ApiReceiptStatus.conflict,
          (200 || 400 || 403 || 413 || 415, 'REJECTED') =>
            ApiReceiptStatus.rejected,
          _ => null,
        },
      ) ??
      const ApiReceiptMalformed();
}

/// Lee la base común de un Acuse de ADR-005 (`operation_id`, `status`,
/// `received_at`, `resource_id` y `resource_version`), venga en
/// `meta.receipt` de una entrega o en `data` de la consulta
/// `GET sync/operations/{operation_id}/`.
///
/// [statusOf] traduce el código de estado y devuelve `null` si no se admite
/// en ese contexto. Devuelve `null` si el objeto no cumple el contrato.
ApiReceipt? readReceiptObject(
  Object? raw, {
  required ApiReceiptStatus? Function(Object? status) statusOf,
}) {
  if (raw is! Map<String, Object?>) return null;
  final operation = raw['operation_id'];
  final instant = raw['received_at'];
  final resource = raw['resource_id'];
  final version = raw['resource_version'];
  final restricted = raw['restricted_channel'] == true;
  if (raw.containsKey('restricted_channel') ||
      raw.containsKey('purge_local_copy')) {
    if (!restricted ||
        raw['purge_local_copy'] != true ||
        raw.keys.any(
          (key) => !const {
            'operation_id',
            'received_at',
            'status',
            'restricted_channel',
            'purge_local_copy',
          }.contains(key),
        )) {
      return null;
    }
  }
  final refs = <String, String>{};
  if (raw.containsKey('client_refs')) {
    final children = raw['client_refs'];
    if (children is! List<Object?>) return null;
    for (final item in children) {
      if (item is! Map<String, Object?>) return null;
      final ref = item['client_ref'];
      final animal = item['animal_id'];
      if (ref is! String ||
          !_operationUuid.hasMatch(ref) ||
          animal is! String ||
          !_uuid.hasMatch(animal) ||
          refs.containsKey(ref) ||
          refs.containsValue(animal)) {
        return null;
      }
      refs[ref] = animal;
    }
  }
  if (operation is! String ||
      !_operationUuid.hasMatch(operation) ||
      instant is! String ||
      instant.length > 35 ||
      !_utcInstant.hasMatch(instant) ||
      (resource != null &&
          (resource is! String || !_uuid.hasMatch(resource))) ||
      (version != null && (version is! int || version <= 0))) {
    return null;
  }
  final receivedAt = DateTime.tryParse(instant);
  if (receivedAt == null ||
      !receivedAt.toIso8601String().startsWith(instant.substring(0, 19))) {
    return null;
  }
  final status = statusOf(raw['status']);
  if (status == null) return null;

  // ADR-005 can omit resource fields on the restricted channel.
  return ApiReceipt(
    operationId: operation,
    status: status,
    receivedAt: receivedAt,
    resourceId: resource as String?,
    resourceVersion: version as int?,
    purgeLocalCopy: restricted,
    clientRefs: Map.unmodifiable(refs),
  );
}

/// Lee un objeto `error` de ADR-002 (`code`, `message`, `details`).
/// Devuelve `null` si no cumple el contrato.
({String code, String message, List<ApiErrorDetail> details})? readErrorObject(
  Object? raw,
) {
  if (raw is! Map<String, Object?>) return null;
  final code = _nonEmpty(raw['code']);
  final message = _nonEmpty(raw['message']);
  final details = _readDetails(raw['details']);
  if (code == null || message == null || details == null) return null;
  return (code: code, message: message, details: details);
}

/// Indica si [value] tiene la forma de un `operation_id` (UUID versión 4).
bool isOperationId(String value) => _operationUuid.hasMatch(value);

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
