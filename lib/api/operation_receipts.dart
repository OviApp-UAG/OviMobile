/// Consulta del acuse de una operación (ADR-005):
/// `GET sync/operations/{operation_id}/`.
///
/// ADR-005, «Reintentos»: tras respuesta perdida, tiempo agotado o 5xx, «se
/// consulta primero el acuse. Si existe se aplica su estado; si no existe se
/// reenvía la misma operación, nunca una nueva. Si la consulta falla, se
/// conserva la cola y se espera».
///
/// Este módulo solo consulta y clasifica la respuesta en esos tres casos
/// ([ReceiptFound], [ReceiptAbsent] y [ReceiptLookupFailed]). Qué significa
/// aplicar el acuse lo decide cada escritura: el alta de ranchos en
/// `PendingRanchCreations`; cualquier otra escritura en línea con
/// `operation_id` (por ejemplo, el alta de animales) usa el mismo puerto.
/// No envía ni reenvía operaciones y no guarda nada.
library;

import 'api_client.dart';
import 'api_result.dart';
import 'contract_reader.dart';
import 'user_messages.dart';

/// Ruta de los acuses, relativa a `/api/v1/`.
const String operationReceiptsPath = 'sync/operations/';

/// Consulta acuses por `operation_id`. Las pruebas usan dobles propios.
abstract interface class OperationReceiptLookup {
  /// Consulta el acuse de [operationId], que debe ser un UUID versión 4.
  ///
  /// Nunca lanza por fallos de comunicación: los informa como
  /// [ReceiptLookupFailed].
  Future<ReceiptLookupResult> lookup(String operationId);
}

/// Resultado de consultar un acuse.
sealed class ReceiptLookupResult {
  const ReceiptLookupResult();
}

/// El servidor conserva un resultado durable para la operación (200).
///
/// Consultar fue exitoso aunque la operación no se haya aplicado: el estado
/// puede ser conflicto o rechazo.
final class ReceiptFound extends ReceiptLookupResult {
  const ReceiptFound({
    required this.receipt,
    this.error,
    this.hasExplicitResourceFields = false,
    this.requiresReview = false,
    this.hasReviewFlag = false,
  });

  /// Base común del acuse. Su `operationId` es el consultado.
  final ApiReceipt receipt;
  final bool hasExplicitResourceFields;
  final bool requiresReview;
  final bool hasReviewFlag;

  /// Error de ADR-002 que el acuse conserva en un rechazo o conflicto, o
  /// `null` si no lo trae.
  final ReceiptError? error;
}

/// Error conservado en un acuse rechazado o en conflicto.
final class ReceiptError {
  const ReceiptError({
    required this.code,
    required this.message,
    required this.details,
  });

  final String code;

  /// Explicación del servidor. Solo informativa; no se usa para decidir.
  final String message;
  final List<ApiErrorDetail> details;
}

/// El servidor no conoce la operación (`404 NOT_FOUND` genérico: no existe
/// o es de otra cuenta).
///
/// «Un 404 no demuestra que una petición previa no siga en curso: el
/// siguiente envío utiliza exactamente el mismo identificador» (ADR-005).
final class ReceiptAbsent extends ReceiptLookupResult {
  const ReceiptAbsent({this.supportReference});

  /// Identificador de la consulta para soporte, si lo hay.
  final String? supportReference;
}

/// Por qué no se pudo saber si el acuse existe.
enum ReceiptLookupProblem {
  /// El acceso venció (401). Hay que recuperarlo; no se borra nada.
  accessRequired,

  /// Sin conexión, tiempo agotado, 429 o 5xx: se intenta más tarde.
  unavailable,

  /// Otro 4xx o una respuesta que no cumple el contrato del acuse.
  unexpected,
}

/// La consulta no dijo si el acuse existe. No autoriza a reenviar: la
/// operación pendiente se conserva y se espera.
final class ReceiptLookupFailed extends ReceiptLookupResult {
  const ReceiptLookupFailed({
    required this.problem,
    required this.message,
    this.supportReference,
  });

  final ReceiptLookupProblem problem;

  /// Qué ocurrió con la consulta y qué hacer, en lenguaje llano.
  final UserMessage message;

  /// Identificador de la consulta para soporte, si lo hay.
  final String? supportReference;
}

/// Consulta acuses en OviAPI con [ApiClient].
final class ApiOperationReceiptLookup implements OperationReceiptLookup {
  const ApiOperationReceiptLookup(this._client, {this.canSend});

  final ApiClient _client;
  final bool Function()? canSend;

  @override
  Future<ReceiptLookupResult> lookup(String operationId) async {
    if (!isOperationId(operationId)) {
      // Nunca se arma una ruta con un texto que no sea un identificador.
      throw ArgumentError.value(
        operationId,
        'operationId',
        'Debe ser un UUID versión 4.',
      );
    }
    final result = await _client.get(
      '$operationReceiptsPath$operationId/',
      canSend: canSend,
    );
    return switch (result) {
      ApiSuccess(statusCode: 200, :final data) => _readFound(
        data,
        operationId: operationId,
        requestId: result.requestId,
      ),
      // Otro 2xx no es la respuesta del contrato («200 Acuse»).
      ApiSuccess() => _outOfContract(result.requestId),
      ApiNormalizedError(statusCode: 404, code: 'NOT_FOUND') => ReceiptAbsent(
        supportReference: result.requestId,
      ),
      ApiNormalizedError(:final statusCode) => ReceiptLookupFailed(
        problem: switch (statusCode) {
          401 => ReceiptLookupProblem.accessRequired,
          429 || >= 500 => ReceiptLookupProblem.unavailable,
          _ => ReceiptLookupProblem.unexpected,
        },
        message: describeApiFailure(result),
        supportReference: result.requestId,
      ),
      ApiTransportError() => ReceiptLookupFailed(
        problem: ReceiptLookupProblem.unavailable,
        message: describeApiFailure(result),
      ),
      ApiOutOfContract() => ReceiptLookupFailed(
        problem: ReceiptLookupProblem.unexpected,
        message: describeApiFailure(result),
        supportReference: result.requestId,
      ),
    };
  }

  /// Lee el tipo Acuse de `data`. Un acuse de otra operación, o uno que no
  /// cumple el contrato, no se aplica: se informa como consulta fallida.
  static ReceiptLookupResult _readFound(
    Object? data, {
    required String operationId,
    required String? requestId,
  }) {
    final receipt = readReceiptObject(
      data,
      // La consulta responde 200 con cualquier estado registrado.
      statusOf: (status) => switch (status) {
        'CONFIRMED' => ApiReceiptStatus.confirmed,
        'EVIDENCE_PENDING' => ApiReceiptStatus.evidencePending,
        'UNDER_REVIEW' => ApiReceiptStatus.underReview,
        'CONFLICT' => ApiReceiptStatus.conflict,
        'REJECTED' => ApiReceiptStatus.rejected,
        _ => null,
      },
    );
    if (receipt == null ||
        receipt.operationId.toLowerCase() != operationId.toLowerCase()) {
      return _outOfContract(requestId);
    }
    ReceiptError? error;
    final payload = data! as Map<String, Object?>;
    final rawError = payload['error'];
    if (rawError != null) {
      final parsed = readErrorObject(rawError);
      if (parsed == null) {
        return _outOfContract(requestId);
      }
      error = ReceiptError(
        code: parsed.code,
        message: parsed.message,
        details: parsed.details,
      );
    }
    return ReceiptFound(
      receipt: receipt,
      error: error,
      hasExplicitResourceFields:
          payload.containsKey('resource_id') &&
          payload.containsKey('resource_version'),
      requiresReview: payload['requires_review'] == true,
      hasReviewFlag: payload['requires_review'] is bool,
    );
  }

  static ReceiptLookupFailed _outOfContract(String? requestId) =>
      ReceiptLookupFailed(
        problem: ReceiptLookupProblem.unexpected,
        message: describeApiFailure(
          ApiOutOfContract(
            statusCode: 200,
            problem: ApiContractProblem.unrecognizedJson,
            requestId: requestId,
          ),
        ),
        supportReference: requestId,
      );
}
