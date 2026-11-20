import 'dart:math';

import '../storage/operation_queue.dart';
import 'sync_transport.dart';

/// Esperas de 4.4: 5, 15 y 60 segundos y después cada 5 minutos con variación.
/// Si `Retry-After` pide más, se respeta.
Duration nextRetryDelay(int attempt, {Duration? retryAfter, Random? random}) {
  const steps = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 60),
  ];
  Duration base;
  if (attempt < steps.length) {
    base = steps[attempt];
  } else {
    // ±20 % alrededor de 5 minutos para no reintentar todos a la vez.
    final jitter = ((random ?? Random()).nextDouble() * 0.4) - 0.2;
    base = Duration(milliseconds: (300000 * (1 + jitter)).round());
  }
  if (retryAfter != null && retryAfter > base) return retryAfter;
  return base;
}

/// Por qué se detuvo una ronda.
enum SyncStop { finished, noConnection, authRequired }

final class SyncSummary {
  const SyncSummary({
    required this.stop,
    required this.confirmed,
    required this.needsAttention,
    required this.stillPending,
    this.retryIn,
  });

  final SyncStop stop;

  /// Operaciones que quedaron confirmadas en esta ronda.
  final int confirmed;

  /// Conflicto, rechazo, revisión o evidencia pendiente: no se reintentan solas.
  final int needsAttention;

  /// En el teléfono o enviando, a la espera de otra ronda.
  final int stillPending;

  /// Cuándo intentar de nuevo si la ronda se cortó por la red.
  final Duration? retryIn;

  /// Nunca se anuncia «todo sincronizado» si queda algo pendiente o por atender.
  bool get complete =>
      stop == SyncStop.finished && stillPending == 0 && needsAttention == 0;
}

/// Entrega la cola de un rancho, una operación a la vez (ADR-005).
///
/// - Una operación en `SENDING` quedó interrumpida: primero se consulta su
///   acuse; si no existe, se reenvía la misma, con el mismo identificador.
/// - Un acuse se guarda junto con el cambio de estado antes de seguir.
/// - Conflictos, rechazos y revisiones no se reintentan en automático.
/// - Si se corta la red, la ronda se detiene y conserva todo.
class SyncEngine {
  SyncEngine({required this.queue, required this.transport, Random? random})
    : _random = random ?? Random();

  final OperationQueue queue;
  final SyncTransport transport;
  final Random _random;
  int _failedRounds = 0;

  static const _deliverable = {OperationState.onDevice, OperationState.sending};

  /// «Sincronizar ahora» y «Reintentar»: reinicia la espera y entrega lo pendiente.
  Future<SyncSummary> syncNow(String ranchId) {
    _failedRounds = 0;
    return syncRound(ranchId);
  }

  /// Ronda automática (al recuperar conexión mientras la app está abierta).
  Future<SyncSummary> syncRound(String ranchId) async {
    var confirmed = 0;
    final pending = await queue.pending(ranchId);

    for (final operation in pending) {
      if (!_deliverable.contains(operation.state)) continue;

      DeliveryResult result;
      if (operation.state == OperationState.sending) {
        result = await transport.lookup(operation.operationId);
        if (result is DeliveryUnknown) {
          result = await transport.send(operation);
        }
      } else {
        await queue.setDeliveryState(
          ranchId,
          operation.operationId,
          OperationState.sending,
        );
        result = await transport.send(operation);
      }

      switch (result) {
        case DeliveryReceipt(:final receipt):
          await queue.recordReceipt(ranchId, receipt);
          if (receipt.status == ReceiptStatus.confirmed) confirmed++;
        case DeliveryTransportFailure(:final retryAfter):
          // Se queda en SENDING: la próxima ronda consulta el acuse antes de reenviar.
          final delay = nextRetryDelay(
            _failedRounds++,
            retryAfter: retryAfter,
            random: _random,
          );
          return _summary(ranchId, SyncStop.noConnection, confirmed, delay);
        case DeliveryAuthRequired():
          return _summary(ranchId, SyncStop.authRequired, confirmed, null);
        case DeliveryUnknown():
          // Solo puede salir de lookup y ya se reenvió; no debería llegar aquí.
          break;
        case DeliveryRefused():
          // Sin acuse durable: vuelve a «En dispositivo» y no se repite en esta ronda.
          await queue.setDeliveryState(
            ranchId,
            operation.operationId,
            OperationState.onDevice,
          );
      }
    }
    _failedRounds = 0;
    return _summary(ranchId, SyncStop.finished, confirmed, null);
  }

  Future<SyncSummary> _summary(
    String ranchId,
    SyncStop stop,
    int confirmed,
    Duration? retryIn,
  ) async {
    final remaining = await queue.pending(ranchId);
    return SyncSummary(
      stop: stop,
      confirmed: confirmed,
      needsAttention: remaining
          .where((o) => !_deliverable.contains(o.state))
          .length,
      stillPending: remaining
          .where((o) => _deliverable.contains(o.state))
          .length,
      retryIn: retryIn,
    );
  }
}

/// Texto visible de cada estado por registro (4.4).
String operationStateLabel(OperationState state) => switch (state) {
  OperationState.onDevice => 'En dispositivo',
  OperationState.sending => 'Enviando',
  OperationState.confirmed => 'Confirmado',
  OperationState.evidencePending => 'Pendiente de evidencia',
  OperationState.underReview => 'En revisión',
  OperationState.conflict => 'Conflicto',
  OperationState.rejected => 'Rechazado',
};

/// Siguiente paso que se muestra junto al estado.
String operationNextStep(OperationState state) => switch (state) {
  OperationState.onDevice => 'Se enviará al haber conexión.',
  OperationState.sending => 'Esperando respuesta del servidor.',
  OperationState.confirmed => 'Guardado en el servidor.',
  OperationState.evidencePending => 'Falta subir la foto.',
  OperationState.underReview => 'Lo revisará quien corresponde.',
  OperationState.conflict => 'Revisa el valor actual y decide.',
  OperationState.rejected => 'Corrige los datos y vuelve a capturar.',
};
