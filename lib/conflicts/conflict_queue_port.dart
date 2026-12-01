/// Acceso de MOB-023 a la cola local, por las interfaces públicas de
/// `LocalStore`, `OperationQueue` y `CaptureIntentCoordinator` tal como
/// están (MOB-002, MOB-005 y MOB-006).
///
/// La cola ya impone lo que importa aquí: una base por cuenta, toda lectura
/// y escritura limitada al rancho del acceso vigente y a las secciones que
/// la autorización del servidor permite, y nada utilizable con la app
/// bloqueada (cinco minutos de ADR-004), en segundo plano o con otra
/// sesión. Este archivo no relaja ninguna de esas reglas.
///
/// Esta entrega no escribe acuses ni borra operaciones: solo lee la cola y,
/// al resolver, agrega una captura nueva por el camino de cualquier captura
/// (intención registrada y promovida).
library;

import 'package:flutter/foundation.dart';

import '../storage/capture_intent_coordinator.dart';
import '../storage/local_store.dart';
import '../storage/operation_queue.dart';
import 'conflict_models.dart';

/// Cola del acceso vigente. Las pruebas usan `LocalStore` real o un doble.
abstract interface class ConflictQueuePort {
  /// Avisa cuando el acceso pudo cambiar (sesión, rancho, bloqueo).
  Listenable get changes;

  /// Apertura vigente, o `null` si no hay acceso (sin sesión, sin rancho
  /// activo, app bloqueada o almacenamiento sin abrir).
  ConflictQueueAccess? current();
}

/// En qué está una intención de captura registrada en la cola.
enum ConflictIntentStatus {
  /// Registrada y todavía sin operación.
  pending,

  /// Ya es una operación de la cola.
  promoted,

  /// La cola no tiene esa intención en este rancho.
  missing,

  /// No se sabe si la operación quedó guardada.
  inDoubt,

  /// Este acceso no permite consultarla.
  denied,

  /// No se pudo leer ahora.
  unavailable,
}

final class ConflictIntentState {
  const ConflictIntentState(this.status, [this.operationId]);

  final ConflictIntentStatus status;

  /// Operación que resultó, solo con [ConflictIntentStatus.promoted].
  final String? operationId;
}

/// Resultado de guardar la captura que resuelve.
enum ConflictWriteStatus {
  /// Guardada. `operationId` es su identidad.
  saved,

  /// Guardada, pero no se pudo volver a leer (el acceso cambió justo
  /// después). No hay que repetirla.
  savedUnverified,

  /// La intención ya se había convertido en una operación con otro
  /// contenido. No se crea otra.
  alreadySaved,

  /// No se sabe si quedó guardada. No se repite a ciegas: primero se
  /// consulta la intención.
  inDoubt,

  /// Este acceso no permite guardar capturas de ese tipo.
  denied,

  /// La cola no tiene la intención.
  intentMissing,

  /// Hay otro guardado de la misma intención en curso.
  busy,

  /// No se pudo guardar ahora.
  unavailable,
}

final class ConflictWrite {
  const ConflictWrite(this.status, [this.operationId]);

  final ConflictWriteStatus status;
  final String? operationId;
}

/// Una apertura concreta de la cola: una cuenta y un rancho.
abstract interface class ConflictQueueAccess {
  /// Identidad de la apertura. Cambia con cada sesión, rancho o desbloqueo.
  Object get token;

  ConflictScopeKey get scope;

  /// Dispositivo y autorización offline de esta apertura. Una captura
  /// nueva debe llevarlos tal cual.
  String get deviceId;
  String get authorizationId;

  /// Operaciones sin confirmar del rancho, en orden de captura.
  Future<List<QueuedOperation>> pending();

  /// Operación del rancho, en cualquier estado, o `null`.
  Future<QueuedOperation?> find(String operationId);

  /// Acuse guardado de la operación, o `null`.
  Future<OperationReceipt?> receipt(String operationId);

  /// Registra una intención de captura de [kind] y devuelve su identidad.
  Future<String> registerIntent(String kind);

  /// Estado de la intención [intentId].
  Future<ConflictIntentState> intent(String kind, String intentId);

  /// Convierte la intención en una operación con el contenido de [capture].
  /// Repetirlo con la misma intención nunca crea una segunda operación.
  Future<ConflictWrite> confirm(
    String kind,
    String intentId,
    OperationCapture capture,
  );
}

/// Cola del almacenamiento que entrega [store] (en la aplicación,
/// `LocalStoreController.store`).
final class LocalStoreConflictQueue implements ConflictQueuePort {
  const LocalStoreConflictQueue({required this._store, required this.changes});

  final LocalStore? Function() _store;

  @override
  final Listenable changes;

  @override
  ConflictQueueAccess? current() {
    final store = _store();
    final context = store?.accessContext;
    if (store == null || store.isClosed || context == null) return null;
    return _LocalStoreAccess(
      store,
      scope: (
        accountId: context.identity.accountId,
        ranchId: context.permission.ranchId,
      ),
      deviceId: context.identity.deviceId,
      authorizationId: context.authorizationId,
    );
  }
}

final class _LocalStoreAccess implements ConflictQueueAccess {
  _LocalStoreAccess(
    this._store, {
    required this.scope,
    required this.deviceId,
    required this.authorizationId,
  });

  final LocalStore _store;

  @override
  final ConflictScopeKey scope;

  @override
  final String deviceId;

  @override
  final String authorizationId;

  @override
  Object get token => _store;

  CaptureIntentReference _reference(String kind, String intentId) =>
      (ranchId: scope.ranchId, kind: kind, intentId: intentId);

  @override
  Future<List<QueuedOperation>> pending() =>
      _store.queue.pending(scope.ranchId);

  @override
  Future<QueuedOperation?> find(String operationId) =>
      _store.queue.find(scope.ranchId, operationId);

  @override
  Future<OperationReceipt?> receipt(String operationId) =>
      _store.queue.receipt(scope.ranchId, operationId);

  @override
  Future<String> registerIntent(String kind) =>
      _store.queue.registerIntent(scope.ranchId, kind);

  @override
  Future<ConflictIntentState> intent(String kind, String intentId) async {
    final result = await CaptureIntentCoordinator(_store)
        .recover(_reference(kind, intentId));
    return switch (result.status) {
      CaptureConfirmationStatus.pending => const ConflictIntentState(
        ConflictIntentStatus.pending,
      ),
      CaptureConfirmationStatus.confirmed => ConflictIntentState(
        ConflictIntentStatus.promoted,
        result.operationId,
      ),
      CaptureConfirmationStatus.absent => const ConflictIntentState(
        ConflictIntentStatus.missing,
      ),
      CaptureConfirmationStatus.denied => const ConflictIntentState(
        ConflictIntentStatus.denied,
      ),
      CaptureConfirmationStatus.unavailable => const ConflictIntentState(
        ConflictIntentStatus.unavailable,
      ),
      // Hubo un guardado cuyo desenlace no se puede leer todavía.
      CaptureConfirmationStatus.conflict ||
      CaptureConfirmationStatus.uncertain ||
      CaptureConfirmationStatus.committedAccessRevoked ||
      CaptureConfirmationStatus.committedVerificationUnavailable ||
      CaptureConfirmationStatus.inProgress => const ConflictIntentState(
        ConflictIntentStatus.inDoubt,
      ),
    };
  }

  @override
  Future<ConflictWrite> confirm(
    String kind,
    String intentId,
    OperationCapture capture,
  ) async {
    final result = await CaptureIntentCoordinator(_store)
        .confirm(_reference(kind, intentId), capture);
    return switch (result.status) {
      CaptureConfirmationStatus.confirmed => ConflictWrite(
        ConflictWriteStatus.saved,
        result.operationId,
      ),
      CaptureConfirmationStatus.committedAccessRevoked ||
      CaptureConfirmationStatus.committedVerificationUnavailable =>
        const ConflictWrite(ConflictWriteStatus.savedUnverified),
      CaptureConfirmationStatus.conflict => const ConflictWrite(
        ConflictWriteStatus.alreadySaved,
      ),
      CaptureConfirmationStatus.uncertain => const ConflictWrite(
        ConflictWriteStatus.inDoubt,
      ),
      CaptureConfirmationStatus.denied => const ConflictWrite(
        ConflictWriteStatus.denied,
      ),
      CaptureConfirmationStatus.absent => const ConflictWrite(
        ConflictWriteStatus.intentMissing,
      ),
      CaptureConfirmationStatus.inProgress => const ConflictWrite(
        ConflictWriteStatus.busy,
      ),
      CaptureConfirmationStatus.pending ||
      CaptureConfirmationStatus.unavailable => const ConflictWrite(
        ConflictWriteStatus.unavailable,
      ),
    };
  }
}
