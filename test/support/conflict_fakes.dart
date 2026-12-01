// Dobles y datos sintéticos de las pruebas de MOB-023. Todos los nombres y
// valores son ficticios. Nada de esto se usa en lib/.

import 'package:flutter/foundation.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/conflicts/conflict_current.dart';
import 'package:ovimobile/conflicts/conflict_models.dart';
import 'package:ovimobile/conflicts/conflict_policy.dart';
import 'package:ovimobile/conflicts/conflict_queue_port.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/operation_queue.dart';

import 'storage_fakes.dart';

const conflictAccount = 'cuenta-ficticia-conflictos';
const conflictRanch = 'rancho-ficticio-1';
const otherRanch = 'rancho-ficticio-2';
const conflictDevice = 'dispositivo-ficticio-1';
const conflictAuthorization = 'autorizacion-ficticia-1';
const conflictAnimal = 'animal-ficticio-1';

/// Mensaje seguro que el servidor conserva en el acuse de un 409 de versión.
const versionConflictMessage =
    'El registro cambió; revisa su versión actual antes de reenviar.';

/// Dueño con las concesiones de captura y consulta del rancho ficticio.
ConflictActor ownerActor({
  String accountId = conflictAccount,
  String ranchId = conflictRanch,
  String profile = 'OWNER',
  Set<String> permissions = const {
    'weights.capture',
    'reproduction.capture',
    'animals.view',
  },
}) => (
  accountId: accountId,
  ranchId: ranchId,
  profile: profile,
  permissions: permissions,
);

/// Vínculo activo que las pruebas cambian a mano.
final class ActorSlot extends ChangeNotifier {
  ActorSlot(this._actor);

  ConflictActor? _actor;

  ConflictActor? get actor => _actor;

  set actor(ConflictActor? value) {
    _actor = value;
    notifyListeners();
  }
}

/// Valor vigente ficticio de la ficha del animal.
ConflictCurrentFound currentAnimal({
  int version = 5,
  DateTime? updatedAt,
  Map<String, Object?> values = const {
    'folio': 'OV-FICTICIO-7',
    'estado_inventario': 'ACTIVE',
    'estado_registro': 'COMPLETE',
  },
}) => ConflictCurrentFound(
  version: version,
  updatedAt: updatedAt ?? DateTime.utc(2026, 11, 19, 14, 30),
  values: values,
);

const unavailableCurrent = ConflictCurrentUnavailable(
  message: UserMessage(
    title: 'No fue posible comunicarse con el servidor de OviApp.',
    action: 'Revisa que el teléfono tenga conexión a internet.',
  ),
);

/// Lector del valor vigente que responde lo que la prueba indique.
final class FakeCurrentReader implements ConflictCurrentReader {
  FakeCurrentReader([ConflictCurrent? result])
    : result = result ?? currentAnimal();

  ConflictCurrent result;

  /// Consultas recibidas, en orden.
  final List<({String ranchId, String animalId})> requests = [];

  /// Se ejecuta antes de responder (por ejemplo, para cambiar de rancho a
  /// media consulta).
  void Function()? beforeAnswer;

  @override
  Future<ConflictCurrent> readAnimal({
    required String ranchId,
    required String animalId,
  }) async {
    requests.add((ranchId: ranchId, animalId: animalId));
    beforeAnswer?.call();
    return result;
  }
}

/// Almacenamiento abierto que las pruebas sustituyen para imitar un cambio
/// de rancho, de cuenta o un reinicio.
final class StoreSlot extends ChangeNotifier {
  LocalStore? _store;

  LocalStore? get store => _store;

  set store(LocalStore? value) {
    _store = value;
    notifyListeners();
  }

  ConflictQueuePort port() =>
      LocalStoreConflictQueue(store: () => _store, changes: this);
}

/// Abre la base de [accountId] ligada a [ranchId], con permiso para guardar
/// acuses (lo que en la aplicación hará la sincronización, MOB-020).
Future<LocalStore> openConflictStore(
  FakePhone phone, {
  String accountId = conflictAccount,
  String ranchId = conflictRanch,
  bool Function(OfflinePermission)? permits,
}) async {
  final store = await phone.factory().open(accountId);
  store.bindAccess(
    (
      identity: (accountId: accountId, deviceId: conflictDevice),
      authorizationId: conflictAuthorization,
      permission: (
        ranchId: ranchId,
        section: 'weights',
        capability: OfflineCapability.consult,
      ),
      generation: 1,
      lockGeneration: 1,
    ),
    () => true,
    permits ?? (_) => true,
    queueMaintenance: (_, _, _) => true,
  );
  return store;
}

/// Captura ficticia que edita la versión 3 de un registro.
OperationCapture conflictCapture({
  String ranchId = conflictRanch,
  String kind = 'WEIGHT_CREATE',
  int? baseVersion = 3,
  String? resourceId = conflictAnimal,
  String? supersedes,
  Map<String, Object?> payload = const {'peso_kg': 41.5, 'hito': 'Destete'},
}) => OperationCapture(
  ranchId: ranchId,
  deviceId: conflictDevice,
  kind: kind,
  resourceId: resourceId,
  baseVersion: baseVersion,
  supersedesOperationId: supersedes,
  effectiveDate: '2026-11-18',
  authorizationRef: conflictAuthorization,
  captureContext: const {'declared_at': '2026-11-18T15:00:00.000Z'},
  payload: payload,
);

/// Guarda una captura en la cola real y le registra un acuse.
Future<String> seedQueued(
  LocalStore store, {
  String ranchId = conflictRanch,
  OperationCapture? capture,
  ReceiptStatus? status = ReceiptStatus.conflict,
  String? errorCode = 'VERSION_CONFLICT',
  String? errorMessage = versionConflictMessage,
}) async {
  final id = await enqueueTestOperation(
    store.queue,
    capture ?? conflictCapture(ranchId: ranchId),
  );
  if (status != null) {
    await recordTestReceipt(
      store,
      id,
      ranchId: ranchId,
      status: status,
      errorCode: errorCode,
      errorMessage: errorMessage,
    );
  }
  return id;
}

Future<void> recordTestReceipt(
  LocalStore store,
  String operationId, {
  String ranchId = conflictRanch,
  required ReceiptStatus status,
  String? errorCode,
  String? errorMessage,
}) => store.queue.recordReceipt(
  ranchId,
  OperationReceipt(
    operationId: operationId,
    status: status,
    receivedAt: DateTime.utc(2026, 11, 19, 15, 5),
    errorCode: errorCode,
    errorMessage: errorMessage,
  ),
);

/// Envuelve una apertura real para imitar fallos al guardar la resolución.
final class FaultyQueue implements ConflictQueuePort {
  FaultyQueue(this._inner);

  final ConflictQueuePort _inner;

  /// Lo que responde `confirm` en lugar de guardar; `null` guarda de verdad.
  ConflictWriteStatus? confirmAnswers;

  /// Si es `true`, `confirm` guarda de verdad y después falla como si la
  /// aplicación se cerrara antes de enterarse.
  bool crashAfterConfirm = false;

  /// Si es `true`, `confirm` falla antes de guardar nada.
  bool crashBeforeConfirm = false;

  /// Lo que responde `intent` en lugar de leer; `null` lee de verdad.
  ConflictIntentStatus? intentAnswers;

  int confirmCalls = 0;
  int registeredIntents = 0;

  @override
  Listenable get changes => _inner.changes;

  @override
  ConflictQueueAccess? current() {
    final access = _inner.current();
    return access == null ? null : _FaultyAccess(this, access);
  }
}

final class _FaultyAccess implements ConflictQueueAccess {
  _FaultyAccess(this._owner, this._inner);

  final FaultyQueue _owner;
  final ConflictQueueAccess _inner;

  @override
  Object get token => _inner.token;

  @override
  ConflictScopeKey get scope => _inner.scope;

  @override
  String get deviceId => _inner.deviceId;

  @override
  String get authorizationId => _inner.authorizationId;

  @override
  Future<List<QueuedOperation>> pending() => _inner.pending();

  @override
  Future<QueuedOperation?> find(String operationId) => _inner.find(operationId);

  @override
  Future<OperationReceipt?> receipt(String operationId) =>
      _inner.receipt(operationId);

  @override
  Future<String> registerIntent(String kind) {
    _owner.registeredIntents++;
    return _inner.registerIntent(kind);
  }

  @override
  Future<ConflictIntentState> intent(String kind, String intentId) async {
    final answer = _owner.intentAnswers;
    return answer == null
        ? _inner.intent(kind, intentId)
        : ConflictIntentState(answer);
  }

  @override
  Future<ConflictWrite> confirm(
    String kind,
    String intentId,
    OperationCapture capture,
  ) async {
    _owner.confirmCalls++;
    if (_owner.crashBeforeConfirm) throw StateError('cierre ficticio');
    final answer = _owner.confirmAnswers;
    if (answer != null) return ConflictWrite(answer);
    final result = await _inner.confirm(kind, intentId, capture);
    if (_owner.crashAfterConfirm) throw StateError('cierre ficticio');
    return result;
  }
}

/// Cola en memoria para las pruebas de pantallas, que no pueden esperar a
/// SQLite. Cumple el mismo contrato que la apertura real: una intención
/// produce a lo sumo una operación.
final class MemoryConflictQueue extends ChangeNotifier
    implements ConflictQueuePort, ConflictQueueAccess {
  MemoryConflictQueue({
    this.scope = (accountId: conflictAccount, ranchId: conflictRanch),
  });

  @override
  ConflictScopeKey scope;

  @override
  Object token = Object();

  @override
  String deviceId = conflictDevice;

  @override
  String authorizationId = conflictAuthorization;

  /// `false` imita la app bloqueada o sin acceso.
  bool open = true;

  final List<QueuedOperation> operations = [];
  final Map<String, OperationReceipt> receipts = {};
  final Map<String, String?> intents = {};
  int _sequence = 0;

  /// Cambia de apertura (otro rancho, otra cuenta o un desbloqueo).
  void reopen({ConflictScopeKey? scope, bool keepOperations = false}) {
    token = Object();
    if (scope != null) this.scope = scope;
    if (!keepOperations) {
      operations.clear();
      receipts.clear();
      intents.clear();
    }
    notifyListeners();
  }

  String add({
    String? id,
    String kind = 'WEIGHT_CREATE',
    OperationState state = OperationState.conflict,
    String? errorCode = 'VERSION_CONFLICT',
    String? errorMessage = versionConflictMessage,
    int? baseVersion = 3,
    String? resourceId = conflictAnimal,
    String? supersedes,
    Map<String, Object?> payload = const {'peso_kg': 41.5, 'hito': 'Destete'},
  }) {
    final operationId = id ?? 'operacion-ficticia-${++_sequence}';
    operations.add(
      QueuedOperation(
        operationId: operationId,
        ranchId: scope.ranchId,
        deviceId: deviceId,
        kind: kind,
        payload: payload,
        resourceId: resourceId,
        baseVersion: baseVersion,
        supersedesOperationId: supersedes,
        effectiveDate: '2026-11-18',
        authorizationRef: authorizationId,
        state: state,
        createdAt: DateTime.utc(2026, 11, 18, 15),
        updatedAt: DateTime.utc(2026, 11, 19, 15, 5),
      ),
    );
    final status = switch (state) {
      OperationState.conflict => ReceiptStatus.conflict,
      OperationState.rejected => ReceiptStatus.rejected,
      OperationState.underReview => ReceiptStatus.underReview,
      OperationState.evidencePending => ReceiptStatus.evidencePending,
      OperationState.confirmed => ReceiptStatus.confirmed,
      _ => null,
    };
    if (status != null) {
      receipts[operationId] = OperationReceipt(
        operationId: operationId,
        status: status,
        receivedAt: DateTime.utc(2026, 11, 19, 15, 5),
        errorCode: errorCode,
        errorMessage: errorMessage,
      );
    }
    return operationId;
  }

  @override
  Listenable get changes => this;

  @override
  ConflictQueueAccess? current() => open ? this : null;

  @override
  Future<List<QueuedOperation>> pending() async => [
    for (final op in operations)
      if (op.state != OperationState.confirmed) op,
  ];

  @override
  Future<QueuedOperation?> find(String operationId) async {
    for (final op in operations) {
      if (op.operationId == operationId) return op;
    }
    return null;
  }

  @override
  Future<OperationReceipt?> receipt(String operationId) async =>
      receipts[operationId];

  @override
  Future<String> registerIntent(String kind) async {
    final id = 'intencion-ficticia-${++_sequence}';
    intents[id] = null;
    return id;
  }

  @override
  Future<ConflictIntentState> intent(String kind, String intentId) async {
    if (!intents.containsKey(intentId)) {
      return const ConflictIntentState(ConflictIntentStatus.missing);
    }
    final operationId = intents[intentId];
    return operationId == null
        ? const ConflictIntentState(ConflictIntentStatus.pending)
        : ConflictIntentState(ConflictIntentStatus.promoted, operationId);
  }

  @override
  Future<ConflictWrite> confirm(
    String kind,
    String intentId,
    OperationCapture capture,
  ) async {
    if (!intents.containsKey(intentId)) {
      return const ConflictWrite(ConflictWriteStatus.intentMissing);
    }
    if (intents[intentId] != null) {
      return const ConflictWrite(ConflictWriteStatus.alreadySaved);
    }
    final operationId = 'resolucion-ficticia-${++_sequence}';
    operations.add(
      QueuedOperation(
        operationId: operationId,
        ranchId: capture.ranchId,
        deviceId: capture.deviceId,
        kind: capture.kind,
        payload: capture.payload,
        resourceId: capture.resourceId,
        baseVersion: capture.baseVersion,
        supersedesOperationId: capture.supersedesOperationId,
        effectiveDate: capture.effectiveDate,
        authorizationRef: capture.authorizationRef,
        captureContext: capture.captureContext,
        createdAt: DateTime.utc(2026, 11, 20, 9),
        updatedAt: DateTime.utc(2026, 11, 20, 9),
      ),
    );
    intents[intentId] = operationId;
    return ConflictWrite(ConflictWriteStatus.saved, operationId);
  }
}
