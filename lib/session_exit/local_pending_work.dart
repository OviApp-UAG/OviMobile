import '../session/session_navigation_coordinator.dart';
import '../session/session_protection_ports.dart';
import '../storage/draft_sections.dart';
import '../storage/local_store_controller.dart';
import '../storage/operation_queue.dart';
import 'session_exit_ports.dart';

/// Cuenta la cola y los borradores de la base cifrada de la cuenta.
///
/// Usa solo la interfaz pública del almacenamiento: lee la apertura vigente
/// que expone [LocalStoreController] y nunca abre otra. Por eso el conteo
/// tiene el mismo alcance que esa apertura: el rancho activo y las secciones
/// que el acceso vigente deja consultar. Con la aplicación bloqueada o sin
/// autorización offline no hay apertura y no se puede contar.
final class LocalStorePendingWork implements SessionExitParticipant {
  const LocalStorePendingWork(this._localStore, this._navigation);

  final LocalStoreController _localStore;
  final SessionNavigationCoordinator _navigation;

  @override
  Future<PendingWork> pendingWork(ExitingSession session) async {
    final ranchId = session.activeRanchId;
    final store = _localStore.store;
    if (ranchId == null ||
        store == null ||
        store.accountId != session.accountId) {
      return const PendingWork.unknown();
    }
    var unsent = 0;
    var open = 0;
    var drafts = 0;
    var complete = session.ranchCount <= 1 && _consultsEverySection(ranchId);
    try {
      for (final operation in await store.queue.pending(ranchId)) {
        switch (operation.state) {
          case OperationState.onDevice || OperationState.sending:
            unsent++;
          default:
            open++;
        }
      }
    } catch (_) {
      complete = false;
    }
    try {
      drafts = (await store.drafts.list(ranchId)).length;
    } catch (_) {
      complete = false;
    }
    return PendingWork(
      unsent: unsent,
      open: open,
      drafts: drafts,
      complete: complete,
    );
  }

  /// La cola y los borradores solo entregan los tipos cuya sección se puede
  /// consultar: si falta alguna, lo contado puede quedarse corto.
  bool _consultsEverySection(String ranchId) {
    final generation = _navigation.generation;
    final lockGeneration = _navigation.protection.lockGeneration;
    return draftSections.values.toSet().every(
      (section) => _navigation.canAccess(
        (
          ranchId: ranchId,
          section: section,
          capability: OfflineCapability.consult,
        ),
        generation: generation,
        lockGeneration: lockGeneration,
      ),
    );
  }

  /// El almacenamiento lo cierra su propio controlador al cambiar la sesión.
  @override
  void release(String accountId) {}
}

/// Indica si hay una copia de consulta que se pueda retirar.
///
/// [activePackage] es la lectura del repositorio de descargas (ADR-007). Si
/// el acceso la niega, no se ofrece retirar nada.
Future<bool> consultCopyAvailable(
  Future<Object?> Function() activePackage,
) async {
  try {
    return await activePackage() != null;
  } catch (_) {
    return false;
  }
}

/// Retira copias de consulta ya sincronizadas con [removeDownloads].
///
/// Devuelve cuántas se retiraron o `null` si no se pudo. Es la única acción
/// de este módulo que quita algo del teléfono, y el repositorio de descargas
/// no toca la cola, los acuses ni los borradores (reglas de negocio 4.2).
Future<int?> removeConsultCopies(Future<int> Function() removeDownloads) async {
  try {
    return await removeDownloads();
  } catch (_) {
    return null;
  }
}
