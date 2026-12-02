/// Acceso de la sincronización a la cola local, por las interfaces públicas
/// de `LocalStore` y `OperationQueue` (MOB-002/MOB-006) tal como están.
///
/// La cola ya impone lo que importa aquí: una base por cuenta, toda lectura
/// y escritura limitada al rancho del acceso vigente, y nada utilizable con
/// la app bloqueada, en segundo plano o con otra sesión. Este archivo no
/// relaja ninguna de esas reglas; solo las presenta al motor.
library;

import '../session/session_protection_ports.dart';
import '../storage/local_store.dart';
import '../storage/local_store_failure.dart';
import '../storage/operation_queue.dart';
import '../storage/storage_admission.dart';

/// Cuenta y rancho de una apertura de la cola.
typedef SyncScope = ({String accountId, String ranchId});

/// Cola del acceso vigente. Las pruebas del motor usan `LocalStore` real.
abstract interface class SyncQueuePort {
  /// Apertura vigente, o `null` si no hay acceso (sin sesión, sin rancho
  /// activo, app bloqueada o almacenamiento sin abrir).
  SyncQueueAccess? current();
}

/// Una apertura concreta de la cola: una cuenta y un rancho.
abstract interface class SyncQueueAccess {
  /// Identidad de la apertura. Cambia con cada sesión, rancho o desbloqueo.
  Object get token;

  SyncScope get scope;

  /// Operaciones sin confirmar del rancho, en orden de captura.
  Future<List<QueuedOperation>> pending();

  /// Operación del rancho, en cualquier estado, o `null`.
  Future<QueuedOperation?> find(String operationId);

  /// Acuse guardado de la operación, o `null`.
  Future<OperationReceipt?> receipt(String operationId);

  /// Indica si esta apertura puede guardar acuses.
  Future<bool> canRecordReceipts();

  /// Guarda el acuse y el estado de la operación en una sola transacción.
  Future<void> recordReceipt(OperationReceipt receipt);
}

/// Autorización de mantenimiento de la cola para el adaptador de
/// sincronización (`QueueMaintenanceAuthorizer` de MOB-006).
///
/// Solo admite guardar acuses. No autoriza la purga de confirmadas: esta
/// entrega nunca borra operaciones del teléfono.
///
/// Quien abre el almacenamiento debe pasarla a `LocalStore.bindAccess`. El
/// motor solo guarda un acuse que el servidor entregó para esa misma
/// operación, con la sesión de la cuenta dueña de la base y dentro del
/// rancho del acceso vigente.
bool syncQueueMaintenance(
  QueueMaintenanceAction action,
  LocalStoreAccessContext context,
  String section,
) =>
    action == QueueMaintenanceAction.recordReceipt &&
    context.identity.accountId.isNotEmpty &&
    context.authorizationId.isNotEmpty;

/// Cola del almacenamiento que entrega [_store] (por ejemplo,
/// `LocalStoreController.store`).
final class LocalStoreSyncQueue implements SyncQueuePort {
  const LocalStoreSyncQueue(this._store, {this.confirmedSince});

  final LocalStore? Function() _store;
  final DateTime? confirmedSince;

  @override
  SyncQueueAccess? current() {
    final store = _store();
    final context = store?.accessContext;
    if (store == null || store.isClosed || context == null) return null;
    return _LocalStoreAccess(store, context, confirmedSince);
  }
}

/// Identificador del sondeo de [SyncQueueAccess.canRecordReceipts]. No es
/// un UUID, así que nunca coincide con una operación de la cola.
const String _probeOperationId = 'ovimobile-sondeo-de-acuses';

final class _LocalStoreAccess implements SyncQueueAccess {
  _LocalStoreAccess(
    this._store,
    LocalStoreAccessContext context,
    this.confirmedSince,
  ) : scope = (
        accountId: context.identity.accountId,
        ranchId: context.permission.ranchId,
      );

  final LocalStore _store;
  final DateTime? confirmedSince;

  @override
  final SyncScope scope;

  @override
  Object get token => _store;

  @override
  Future<List<QueuedOperation>> pending() =>
      _store.queue.pending(scope.ranchId, confirmedSince: confirmedSince);

  @override
  Future<QueuedOperation?> find(String operationId) =>
      _store.queue.find(scope.ranchId, operationId);

  @override
  Future<OperationReceipt?> receipt(String operationId) =>
      _store.queue.receipt(scope.ranchId, operationId);

  /// La cola no tiene una consulta para esto. Se le pide guardar el acuse de
  /// una operación que no existe: con autorización responde «no existe» sin
  /// escribir nada; sin ella niega el acceso. Así nunca se envía una captura
  /// cuyo acuse después no se podría guardar.
  @override
  Future<bool> canRecordReceipts() async {
    try {
      await _store.queue.recordReceipt(
        scope.ranchId,
        OperationReceipt(
          operationId: _probeOperationId,
          status: ReceiptStatus.underReview,
          receivedAt: DateTime.utc(2026),
        ),
      );
    } on LocalRecordNotFound {
      return true;
    } on LocalAccessDenied {
      return false;
    }
    // La cola solo genera identificadores UUID: ese texto no puede existir.
    return false;
  }

  @override
  Future<void> recordReceipt(OperationReceipt receipt) =>
      _store.queue.recordReceipt(scope.ranchId, receipt);
}
