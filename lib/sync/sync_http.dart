/// Entrega de una operación de la cola y consulta de su acuse (ADR-005):
/// `POST sync/operations/` y `GET sync/operations/{operation_id}/`.
///
/// Este archivo solo habla con el servidor y clasifica lo que respondió.
/// Qué hacer con cada caso (guardar el acuse, esperar, consultar antes de
/// reenviar) lo decide `QueueSyncEngine`.
library;

import 'package:http/http.dart' as http;

import '../api/api_client.dart';
import '../api/api_result.dart';
import '../api/contract_reader.dart';
import '../api/operation_receipts.dart';
import '../api/user_messages.dart';
import '../config/api_config.dart';
import 'sync_backoff.dart';

/// Ruta de entrega, relativa a `/api/v1/`. Es la misma de los acuses.
const String syncOperationsPath = operationReceiptsPath;

/// Puerto de red de la sincronización. Las pruebas usan un servicio simulado.
abstract interface class SyncTransport {
  /// Envía una vez el sobre [envelope] de la operación [operationId].
  ///
  /// Nunca lanza por fallos de comunicación: los informa como
  /// [SyncDeliveryUnknown].
  Future<SyncDeliveryResult> deliver(
    String operationId,
    Map<String, Object?> envelope,
  );

  /// Consulta el acuse de [operationId].
  Future<SyncLookup> lookup(String operationId);
}

/// Resultado de consultar un acuse, con la espera que pidió el servidor en
/// un 429 o un 503.
final class SyncLookup {
  const SyncLookup(this.result, {this.retryAfter});

  /// Clasificación común de la consulta de acuses (MOB-007).
  final ReceiptLookupResult result;

  /// `Retry-After` de la respuesta, si lo trajo.
  final Duration? retryAfter;
}

/// Error de ADR-002 que acompaña a un rechazo o a un conflicto.
final class SyncServerError {
  const SyncServerError({required this.code, required this.message});

  final String code;

  /// Explicación segura del servidor. Solo informativa.
  final String message;
}

/// Resultado de un envío.
sealed class SyncDeliveryResult {
  const SyncDeliveryResult();
}

/// El servidor entregó un acuse durable de esta operación (`meta.receipt`).
///
/// Incluye rechazo y conflicto: son resultados registrados, no fallos del
/// envío.
final class SyncDelivered extends SyncDeliveryResult {
  const SyncDelivered({required this.receipt, this.error});

  final ApiReceipt receipt;
  final SyncServerError? error;
}

/// No se sabe si el servidor aplicó la operación: sin respuesta, tiempo
/// agotado, 5xx, respuesta fuera de contrato o un acuse que no se pudo leer.
///
/// ADR-005: «se consulta primero el acuse» antes de cualquier reenvío.
final class SyncDeliveryUnknown extends SyncDeliveryResult {
  const SyncDeliveryUnknown({
    required this.message,
    this.retryAfter,
    this.supportReference,
  });

  final UserMessage message;
  final Duration? retryAfter;
  final String? supportReference;
}

/// Por qué el servidor no procesó el envío.
enum SyncNotProcessedReason {
  /// 401: el acceso venció. No se borra nada.
  accessRequired,

  /// 429: demasiadas solicitudes.
  rateLimited,
}

/// El servidor respondió sin procesar el envío (401 o 429).
final class SyncDeliveryNotProcessed extends SyncDeliveryResult {
  const SyncDeliveryNotProcessed({
    required this.reason,
    required this.message,
    this.retryAfter,
    this.supportReference,
  });

  final SyncNotProcessedReason reason;
  final UserMessage message;
  final Duration? retryAfter;
  final String? supportReference;
}

/// A qué se refiere una respuesta de error sin acuse.
enum SyncRefusalScope {
  /// A esta operación (por ejemplo, un cuerpo que el servidor no admite).
  operation,

  /// Al uso del canal (por ejemplo, 403 o una ruta que el servidor no tiene).
  channel,
}

/// El servidor respondió un error normalizado sin acuse. «La ausencia de
/// acuse no se presenta como resultado de negocio» (ADR-005): la operación
/// sigue en el teléfono y no se reintenta en automático.
final class SyncDeliveryRefused extends SyncDeliveryResult {
  const SyncDeliveryRefused({
    required this.scope,
    required this.statusCode,
    required this.code,
    required this.message,
    this.supportReference,
  });

  final SyncRefusalScope scope;
  final int statusCode;
  final String code;

  /// Explicación segura del servidor. Solo informativa.
  final String message;
  final String? supportReference;
}

/// Clasifica la respuesta de una entrega según ADR-005.
///
/// Un acuse solo cuenta si es de [operationId]; el de otra operación no se
/// aplica y deja el resultado en duda.
SyncDeliveryResult classifyDelivery(
  ApiResult result, {
  required String operationId,
  Duration? retryAfter,
}) {
  final receipt = result.receipt;
  if (receipt is ApiReceipt) {
    if (receipt.operationId.toLowerCase() != operationId.toLowerCase()) {
      return SyncDeliveryUnknown(
        message: _unrecognized,
        retryAfter: retryAfter,
        supportReference: result.requestId,
      );
    }
    return SyncDelivered(
      receipt: receipt,
      error: result is ApiNormalizedError
          ? SyncServerError(code: result.code, message: result.message)
          : null,
    );
  }
  if (receipt is ApiReceiptMalformed) {
    // Hay un resultado registrado, pero no se pudo leer: se consulta.
    return SyncDeliveryUnknown(
      message: _unrecognized,
      retryAfter: retryAfter,
      supportReference: result.requestId,
    );
  }
  return switch (result) {
    // Un 2xx sin acuse no dice qué quedó registrado.
    ApiSuccess() => SyncDeliveryUnknown(
      message: _unrecognized,
      supportReference: result.requestId,
    ),
    ApiNormalizedError(statusCode: 401) => SyncDeliveryNotProcessed(
      reason: SyncNotProcessedReason.accessRequired,
      message: describeApiFailure(result),
      supportReference: result.requestId,
    ),
    ApiNormalizedError(statusCode: 429) => SyncDeliveryNotProcessed(
      reason: SyncNotProcessedReason.rateLimited,
      message: describeApiFailure(result),
      retryAfter: retryAfter,
      supportReference: result.requestId,
    ),
    ApiNormalizedError(statusCode: >= 500) => SyncDeliveryUnknown(
      message: describeApiFailure(result),
      retryAfter: retryAfter,
      supportReference: result.requestId,
    ),
    ApiNormalizedError(:final statusCode, :final code, :final message) =>
      SyncDeliveryRefused(
        scope: switch (statusCode) {
          400 || 409 || 413 || 422 => SyncRefusalScope.operation,
          _ => SyncRefusalScope.channel,
        },
        statusCode: statusCode,
        code: code,
        message: message,
        supportReference: result.requestId,
      ),
    final ApiFailure failure => SyncDeliveryUnknown(
      message: describeApiFailure(failure),
      retryAfter: retryAfter,
      supportReference: failure.requestId,
    ),
  };
}

const UserMessage _unrecognized = UserMessage(
  title: 'El servidor respondió de una forma que esta versión no reconoce.',
  action:
      'El registro sigue guardado en este teléfono. Antes de reenviarlo se '
      'consultará si el servidor ya lo recibió.',
);

/// Sincronización contra OviAPI.
///
/// Usa el [ApiClient] común y la consulta de acuses de MOB-007 tal como
/// están. Ninguno de los dos entrega los encabezados de la respuesta, así
/// que el cliente HTTP se envuelve para leer `Retry-After`. El motor hace
/// una solicitud a la vez, por lo que el último encabezado visto es el de la
/// respuesta que se está clasificando.
final class ApiSyncTransport implements SyncTransport {
  ApiSyncTransport({
    required ApiConfigured config,
    required http.Client httpClient,
    AccessTokenProvider? accessTokenProvider,
    DateTime Function()? now,
  }) : this._(
         _RetryAfterTap(httpClient),
         config,
         accessTokenProvider,
         now ?? DateTime.now,
       );

  ApiSyncTransport._(
    this._tap,
    ApiConfigured config,
    AccessTokenProvider? accessTokenProvider,
    this._now,
  ) : _client = ApiClient(
        config: config,
        httpClient: _tap,
        accessTokenProvider: accessTokenProvider,
      ) {
    _receipts = ApiOperationReceiptLookup(_client);
  }

  final _RetryAfterTap _tap;
  final ApiClient _client;
  final DateTime Function() _now;
  late final ApiOperationReceiptLookup _receipts;

  /// ADR-005: «429 y 503 respetan además `Retry-After`». En cualquier otra
  /// respuesta el encabezado se ignora.
  ///
  /// Una espera dada como fecha se mide contra la hora del servidor
  /// (encabezado `Date` de la misma respuesta) y, si no la trae, contra el
  /// reloj del teléfono.
  Duration? _retryAfter() => _tap.statusCode == 429 || _tap.statusCode == 503
      ? parseRetryAfter(
          _tap.retryAfter,
          now: parseHttpDate(_tap.date) ?? _now(),
        )
      : null;

  @override
  Future<SyncDeliveryResult> deliver(
    String operationId,
    Map<String, Object?> envelope,
  ) async {
    _tap.reset();
    final result = await _client.post(syncOperationsPath, body: envelope);
    return classifyDelivery(
      result,
      operationId: operationId,
      retryAfter: _retryAfter(),
    );
  }

  @override
  Future<SyncLookup> lookup(String operationId) async {
    if (!isOperationId(operationId)) {
      // Nunca se arma una ruta con un texto que no sea un identificador.
      return const SyncLookup(
        ReceiptLookupFailed(
          problem: ReceiptLookupProblem.unexpected,
          message: _unrecognized,
        ),
      );
    }
    _tap.reset();
    final result = await _receipts.lookup(operationId);
    return SyncLookup(result, retryAfter: _retryAfter());
  }
}

/// Deja pasar cada solicitud y recuerda el estado HTTP y el `Retry-After`
/// de la respuesta.
final class _RetryAfterTap extends http.BaseClient {
  _RetryAfterTap(this._inner);

  final http.Client _inner;
  int? statusCode;
  String? retryAfter;
  String? date;

  void reset() {
    statusCode = null;
    retryAfter = null;
    date = null;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    statusCode = response.statusCode;
    retryAfter = response.headers['retry-after'];
    date = response.headers['date'];
    return response;
  }

  /// El cliente interno es de quien lo creó: aquí no se cierra.
  @override
  void close() {}
}
