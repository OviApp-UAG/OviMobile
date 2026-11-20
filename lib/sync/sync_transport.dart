import '../storage/operation_queue.dart';

/// Resultado de entregar una operación o consultar su acuse (ADR-005).
sealed class DeliveryResult {
  const DeliveryResult();
}

/// El servidor tiene un resultado durable: confirmado, revisión, conflicto, etc.
final class DeliveryReceipt extends DeliveryResult {
  const DeliveryReceipt(this.receipt);

  final OperationReceipt receipt;
}

/// La consulta del acuse respondió 404: el servidor no conoce la operación.
/// No prueba que un envío anterior no siga en curso; se reenvía la misma.
final class DeliveryUnknown extends DeliveryResult {
  const DeliveryUnknown();
}

/// Sin red, tiempo agotado, 5xx, 429 o 503. Se reintenta más tarde.
final class DeliveryTransportFailure extends DeliveryResult {
  const DeliveryTransportFailure({this.retryAfter});

  /// Espera indicada por `Retry-After`, si la hubo.
  final Duration? retryAfter;
}

/// La sesión venció (401). La cola se conserva; hace falta iniciar sesión.
final class DeliveryAuthRequired extends DeliveryResult {
  const DeliveryAuthRequired();
}

/// Rechazo sin acuse durable (cuerpo ilegible, canal no permitido).
/// No se reintenta solo: necesita revisión.
final class DeliveryRefused extends DeliveryResult {
  const DeliveryRefused(this.message);

  final String message;
}

/// Canal de sincronización: `POST sync/operations/` y
/// `GET sync/operations/{operation_id}/`.
abstract interface class SyncTransport {
  Future<DeliveryResult> send(QueuedOperation operation);

  Future<DeliveryResult> lookup(String operationId);
}
