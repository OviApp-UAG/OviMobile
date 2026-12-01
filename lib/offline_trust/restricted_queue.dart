/// Cola anterior de un rancho cuyo acceso fue retirado (reglas 4.3 y
/// ADR-005, «Entrega tras retiro de acceso»).
///
/// «Antes del acuse se conservan únicamente pendientes cifrados e
/// inaccesibles para consulta/edición». Esta apertura existe solo para
/// entregar esos pendientes y guardar sus acuses: no se expone a ninguna
/// pantalla, no permite capturar ni editar y no da acceso a borradores ni a
/// copias de consulta.
library;

import '../session/session_protection_ports.dart';
import '../storage/local_store.dart';
import '../storage/local_store_failure.dart';
import '../storage/operation_queue.dart';

/// Quien entrega la cola anterior por `sync/operations/`.
///
/// Es la sincronización de la cola (MOB-020) usada en modo restringido.
/// Obligaciones de quien lo implemente (ADR-005):
///
/// - consultar el acuse antes de reenviar y conservar `operation_id` y
///   contenido en cada envío;
/// - guardar con [RestrictedQueue.recordReceipt] **solo** acuses que el
///   servidor entregó para esa misma operación, y nunca sustituir un acuse
///   ya guardado por otro que no venga del servidor: la purga confía en
///   ellos;
/// - no pedir ni recibir datos del rancho;
/// - si no puede entregar (sin red, 401, 5xx), dejar la cola como está:
///   aquí nada se borra por un fallo.
abstract interface class RestrictedDeliveryPort {
  Future<void> deliver(RestrictedQueue queue);
}

/// Lo único que la entrega restringida puede hacer con la cola.
final class RestrictedQueue {
  RestrictedQueue._(this._store, this.accountId, this.deviceId, this.ranchId);

  final LocalStore _store;

  /// Cuenta dueña de la cola. La entrega solo procede con la sesión de esta
  /// misma cuenta; nunca con otra.
  final String accountId;
  final String deviceId;
  final String ranchId;

  /// Capturas del rancho sin confirmar, en orden de captura.
  Future<List<QueuedOperation>> pending() => _store.queue.pending(ranchId);

  /// Operación del rancho, en cualquier estado, o `null`.
  Future<QueuedOperation?> find(String operationId) =>
      _store.queue.find(ranchId, operationId);

  /// Acuse guardado de la operación, o `null`.
  Future<OperationReceipt?> receipt(String operationId) =>
      _store.queue.receipt(ranchId, operationId);

  /// Guarda el acuse y el estado de la operación en una sola transacción.
  Future<void> recordReceipt(OperationReceipt receipt) =>
      _store.queue.recordReceipt(ranchId, receipt);
}

/// Resultado de revisar la cola anterior de un rancho retirado.
typedef RestrictedQueueOutcome = ({
  /// Capturas sin acuse durable (o con evidencia aún pendiente de recibir).
  int awaitingReceipt,

  /// Operaciones con acuse durable que la cola no permite borrar.
  int retainedOperations,

  /// Se aplicó la purga permitida.
  bool purged,

  /// Se retiraron las copias de consulta del rancho.
  bool copiesRemoved,
});

/// Abre la base de la cuenta solo para la cola de [ranchId], ejecuta la
/// entrega y, si todo tiene acuse durable, purga lo que el almacenamiento
/// permite. Cierra la base al terminar.
///
/// La purga ocurre **solo** cuando ninguna captura queda sin acuse durable:
/// retira las operaciones confirmadas con su acuse y las copias de consulta
/// del rancho. Las operaciones en revisión, conflicto o rechazo conservan su
/// fila (la base impide borrarlas) y siguen inaccesibles.
Future<RestrictedQueueOutcome> runRestrictedQueue({
  required LocalStoreOpenFn openStore,
  required String accountId,
  required String deviceId,
  required String ranchId,
  required bool Function() isCurrent,
  RestrictedDeliveryPort? delivery,
}) async {
  final store = await openStore(accountId);
  try {
    store.bindAccess(
      (
        identity: (accountId: accountId, deviceId: deviceId),
        authorizationId: 'entrega-restringida',
        permission: (
          ranchId: ranchId,
          section: 'restricted-delivery',
          capability: OfflineCapability.consult,
        ),
        generation: 0,
        lockGeneration: 0,
      ),
      isCurrent,
      // Solo lectura de la cola de este rancho. Capturar y editar quedan
      // negados: ninguna sección admite `capture`.
      (permission) =>
          permission.ranchId == ranchId &&
          permission.capability == OfflineCapability.consult,
      queueMaintenance: (action, context, section) =>
          context.permission.ranchId == ranchId,
    );
    final queue = RestrictedQueue._(store, accountId, deviceId, ranchId);
    if (delivery != null) {
      try {
        await delivery.deliver(queue);
      } catch (_) {
        // Cualquier fallo del adaptador conserva la cola; se cuenta lo que
        // tenga acuse guardado.
      }
    }

    var awaiting = 0;
    var retained = 0;
    for (final operation in await queue.pending()) {
      final receipt = await queue.receipt(operation.operationId);
      // «Pendiente de evidencia» todavía espera bytes del teléfono: no es
      // una recepción completa.
      if (receipt == null || receipt.status == ReceiptStatus.evidencePending) {
        awaiting++;
      } else {
        retained++;
      }
    }
    if (awaiting != 0) {
      return (
        awaitingReceipt: awaiting,
        retainedOperations: retained,
        purged: false,
        copiesRemoved: false,
      );
    }

    await store.queue.purgeConfirmed(ranchId);
    var copiesRemoved = false;
    try {
      await store.downloads.removeDownloads(ranchId);
      copiesRemoved = true;
    } on LocalAccessDenied {
      // Sin el adaptador de descargas (ADR-007) la copia de consulta no se
      // puede retirar por esta vía; sigue cifrada e inaccesible.
    }
    return (
      awaitingReceipt: 0,
      retainedOperations: retained,
      purged: true,
      copiesRemoved: copiesRemoved,
    );
  } finally {
    try {
      await store.close();
    } on LocalStoreFailure {
      // El almacenamiento recuerda por su cuenta un cierre incierto.
    }
  }
}
