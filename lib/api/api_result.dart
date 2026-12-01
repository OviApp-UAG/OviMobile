/// Resultado de una solicitud a OviAPI según ADR-001 y ADR-002.
///
/// Se distinguen cuatro casos: éxito, error normalizado, error de transporte
/// y respuesta fuera de contrato. Ninguna decisión del cliente debe tomarse
/// comparando el texto de `message`.
library;

sealed class ApiResult {
  const ApiResult();

  /// Identificador de la solicitud HTTP, si el servidor lo entregó.
  ///
  /// Sirve para soporte; no acredita que una operación se haya guardado.
  String? get requestId;

  /// Metadata from the envelope, without a decision about local state.
  ApiReceiptMetadata get receipt => const ApiReceiptAbsent();
}

sealed class ApiReceiptMetadata {
  const ApiReceiptMetadata();
}

final class ApiReceiptAbsent extends ApiReceiptMetadata {
  const ApiReceiptAbsent();
}

final class ApiReceiptMalformed extends ApiReceiptMetadata {
  const ApiReceiptMalformed();
}

enum ApiReceiptStatus {
  confirmed('CONFIRMED'),
  evidencePending('EVIDENCE_PENDING'),
  underReview('UNDER_REVIEW'),
  conflict('CONFLICT'),
  rejected('REJECTED');

  const ApiReceiptStatus(this.code);
  final String code;
}

final class ApiReceipt extends ApiReceiptMetadata {
  const ApiReceipt({
    required this.operationId,
    required this.status,
    required this.receivedAt,
    required this.resourceId,
    required this.resourceVersion,
    this.purgeLocalCopy = false,
    this.clientRefs = const {},
  });

  final String operationId;
  final ApiReceiptStatus status;
  final DateTime receivedAt;
  final String? resourceId;
  final int? resourceVersion;
  final bool purgeLocalCopy;
  final Map<String, String> clientRefs;
}

sealed class ApiBytesResult {
  const ApiBytesResult();
  String? get requestId;
}

/// Successful HTTP response before validation of content, coverage or hash.
final class ApiBytesResponse extends ApiBytesResult {
  ApiBytesResponse({
    required this.statusCode,
    required List<int> bytes,
    required Map<String, String> headers,
    required this.requestId,
  }) : bytes = List.unmodifiable(bytes),
       headers = Map.unmodifiable(headers);

  final int statusCode;
  final List<int> bytes;
  final Map<String, String> headers;
  @override
  final String? requestId;
}

/// Respuesta exitosa del contrato (`success: true`) o `204 No Content`.
final class ApiSuccess extends ApiResult {
  const ApiSuccess({
    required this.statusCode,
    required this.data,
    required this.hasBody,
    required this.requestId,
    this.meta = const {},
    this.receipt = const ApiReceiptAbsent(),
  });

  final int statusCode;

  /// Valor JSON de `data`; puede ser `null`, lista, objeto u otro valor.
  final Object? data;

  /// Objeto `meta` completo del envoltorio (por ejemplo, `pagination` de
  /// ADR-003). Vacío en `204`. No se interpreta aquí: cada recurso valida
  /// lo que necesita.
  final Map<String, Object?> meta;

  /// `false` cuando la respuesta fue `204` sin cuerpo.
  final bool hasBody;

  @override
  final String? requestId;
  @override
  final ApiReceiptMetadata receipt;
}

/// Cualquier resultado que no es éxito.
sealed class ApiFailure extends ApiResult implements ApiBytesResult {
  const ApiFailure();
}

/// Incidencia de `error.details`.
final class ApiErrorDetail {
  const ApiErrorDetail({
    required this.field,
    required this.code,
    required this.message,
  });

  /// Ruta del campo o `null` si el problema es general.
  final String? field;
  final String code;
  final String message;
}

/// Error JSON normalizado (`success: false`) con su estado HTTP.
final class ApiNormalizedError extends ApiFailure {
  const ApiNormalizedError({
    required this.statusCode,
    required this.code,
    required this.message,
    required this.details,
    required this.requestId,
    this.receipt = const ApiReceiptAbsent(),
  });

  final int statusCode;
  final String code;

  /// Explicación del servidor. Solo informativa; no se usa para decidir.
  final String message;
  final List<ApiErrorDetail> details;

  @override
  final String requestId;
  @override
  final ApiReceiptMetadata receipt;
}

enum ApiTransportProblem {
  /// No se pudo establecer o completar la comunicación.
  noConnection,

  /// El servidor no respondió dentro del tiempo límite.
  timeout,
}

/// Fallo de red o tiempo agotado: no hubo respuesta HTTP utilizable.
final class ApiTransportError extends ApiFailure {
  const ApiTransportError(this.problem);

  final ApiTransportProblem problem;

  @override
  String? get requestId => null;
}

enum ApiContractProblem {
  /// La respuesta no trae cuerpo y no es `204`.
  missingBody,

  /// El cuerpo no es JSON (por ejemplo, HTML de un proxy).
  notJson,

  /// Es JSON, pero no sigue el envoltorio de ADR-001/ADR-002.
  unrecognizedJson,

  /// El envoltorio es válido, pero el encabezado `X-Request-ID` falta o no
  /// coincide exactamente con `meta.request_id` (ADR-001).
  requestIdMismatch,
}

/// Respuesta que no puede interpretarse como contrato de OviAPI.
final class ApiOutOfContract extends ApiFailure {
  const ApiOutOfContract({
    required this.statusCode,
    required this.problem,
    required this.requestId,
    this.bodyRequestId,
  });

  final int statusCode;
  final ApiContractProblem problem;

  /// Tomado del encabezado `X-Request-ID` cuando existe.
  @override
  final String? requestId;

  /// `meta.request_id` del cuerpo, solo cuando el problema es
  /// [ApiContractProblem.requestIdMismatch]. Junto con [requestId] permite
  /// diagnosticar la discrepancia; ninguno de los dos acredita un guardado.
  final String? bodyRequestId;
}
