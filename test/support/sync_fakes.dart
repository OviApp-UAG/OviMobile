// Dobles de la sincronización de la cola (MOB-020), exclusivos de las
// pruebas. Todos los datos son ficticios. Nada de esto se usa en lib/.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/sync/queue_sync_engine.dart';
import 'package:ovimobile/sync/sync_http.dart';
import 'package:ovimobile/sync/sync_queue_port.dart';

import 'storage_fakes.dart';

const _noAnswer = UserMessage(
  title: 'Sin respuesta del servidor ficticio.',
  action: 'Dato de prueba.',
);

/// Qué hace el servidor ficticio con un envío.
enum FakeDelivery {
  /// Registra el resultado y responde con el acuse.
  answer,

  /// Registra el resultado, pero la respuesta se pierde.
  applyAndLoseAnswer,

  /// La solicitud nunca llega: no registra nada.
  lose,

  /// 5xx sin registrar nada.
  serverError,

  /// 429 sin procesar.
  rateLimited,

  /// 401 sin procesar.
  accessRequired,

  /// 400 `VALIDATION_ERROR` sin acuse.
  refuseOperation,

  /// 403 `PERMISSION_DENIED` sin acuse.
  refuseChannel,
}

/// Qué responde el servidor ficticio a una consulta de acuse.
enum FakeLookup { answer, unavailable, accessRequired, unexpected }

/// Servidor ficticio de `sync/operations/` con registro central por
/// `operation_id`, como exige ADR-005: el mismo identificador con el mismo
/// contenido no vuelve a aplicarse y devuelve el resultado registrado.
final class FakeSyncServer implements SyncTransport {
  /// Estado que registra para cada operación; por omisión, `CONFIRMED`.
  final Map<String, ApiReceiptStatus> outcomes = {};

  /// Error que conserva junto al estado de una operación.
  final Map<String, SyncServerError> errors = {};

  /// Comportamientos de los próximos envíos de una operación, en orden. Al
  /// agotarse se usa [defaultDelivery].
  final Map<String, List<FakeDelivery>> deliveries = {};
  FakeDelivery defaultDelivery = FakeDelivery.answer;

  /// Comportamientos de las próximas consultas, en orden. Al agotarse se usa
  /// [defaultLookup].
  final List<FakeLookup> lookups = [];
  FakeLookup defaultLookup = FakeLookup.answer;

  /// Espera que el servidor pide en 429, 5xx y consultas fallidas.
  Duration? retryAfter;

  /// Si no es `null`, cada envío espera a que termine antes de responder
  /// (después de registrar, si el comportamiento registra).
  Completer<void>? gate;

  /// Se completa cada vez que un envío llega al servidor.
  void Function(String operationId)? onDeliveryStarted;

  /// Solicitudes recibidas, en orden: `POST <id>` y `GET <id>`.
  final List<String> log = [];

  /// Cuerpos recibidos por operación, como JSON.
  final Map<String, List<String>> bodies = {};

  /// Veces que el servidor aplicó cada operación.
  final Map<String, int> applied = {};

  final Map<String, ApiReceipt> _stored = {};
  final Map<String, String> _fingerprints = {};

  /// Operaciones con resultado registrado.
  Set<String> get registered => _stored.keys.toSet();

  List<String> get posts => [
    for (final entry in log)
      if (entry.startsWith('POST ')) entry.substring(5),
  ];

  List<String> get gets => [
    for (final entry in log)
      if (entry.startsWith('GET ')) entry.substring(4),
  ];

  /// Cambia el resultado registrado de [operationId] (por ejemplo, una
  /// revisión que termina) sin aplicar de nuevo.
  void resolve(String operationId, ApiReceiptStatus status) {
    final previous = _stored[operationId]!;
    errors.remove(operationId);
    _stored[operationId] = ApiReceipt(
      operationId: operationId,
      status: status,
      receivedAt: previous.receivedAt,
      resourceId: previous.resourceId,
      resourceVersion: status == ApiReceiptStatus.confirmed ? 1 : null,
    );
  }

  bool _apply(String operationId, String body) {
    final known = _fingerprints[operationId];
    if (known != null) return known == body;
    _fingerprints[operationId] = body;
    applied[operationId] = (applied[operationId] ?? 0) + 1;
    final status = outcomes[operationId] ?? ApiReceiptStatus.confirmed;
    _stored[operationId] = ApiReceipt(
      operationId: operationId,
      status: status,
      receivedAt: DateTime.utc(2026, 12, 1, 18),
      resourceId: null,
      resourceVersion: status == ApiReceiptStatus.confirmed ? 1 : null,
    );
    return true;
  }

  @override
  Future<SyncDeliveryResult> deliver(
    String operationId,
    Map<String, Object?> envelope,
  ) async {
    final body = jsonEncode(envelope);
    log.add('POST $operationId');
    (bodies[operationId] ??= []).add(body);
    final scripted = deliveries[operationId];
    final behavior = scripted == null || scripted.isEmpty
        ? defaultDelivery
        : scripted.removeAt(0);
    final applies =
        behavior == FakeDelivery.answer ||
        behavior == FakeDelivery.applyAndLoseAnswer;
    final sameContent = applies ? _apply(operationId, body) : true;
    onDeliveryStarted?.call(operationId);
    await gate?.future;
    if (!sameContent) {
      return const SyncDeliveryRefused(
        scope: SyncRefusalScope.operation,
        statusCode: 409,
        code: 'IDEMPOTENCY_CONFLICT',
        message: 'Esta operación ya fue recibida con otro contenido.',
      );
    }
    return switch (behavior) {
      FakeDelivery.answer => SyncDelivered(
        receipt: _stored[operationId]!,
        error: errors[operationId],
      ),
      FakeDelivery.applyAndLoseAnswer ||
      FakeDelivery.lose => const SyncDeliveryUnknown(message: _noAnswer),
      FakeDelivery.serverError => SyncDeliveryUnknown(
        message: _noAnswer,
        retryAfter: retryAfter,
      ),
      FakeDelivery.rateLimited => SyncDeliveryNotProcessed(
        reason: SyncNotProcessedReason.rateLimited,
        message: _noAnswer,
        retryAfter: retryAfter,
      ),
      FakeDelivery.accessRequired => const SyncDeliveryNotProcessed(
        reason: SyncNotProcessedReason.accessRequired,
        message: _noAnswer,
      ),
      FakeDelivery.refuseOperation => const SyncDeliveryRefused(
        scope: SyncRefusalScope.operation,
        statusCode: 400,
        code: 'VALIDATION_ERROR',
        message: 'Motivo ficticio del servidor.',
      ),
      FakeDelivery.refuseChannel => const SyncDeliveryRefused(
        scope: SyncRefusalScope.channel,
        statusCode: 403,
        code: 'PERMISSION_DENIED',
        message: 'Denegación ficticia.',
      ),
    };
  }

  @override
  Future<SyncLookup> lookup(String operationId) async {
    log.add('GET $operationId');
    final behavior = lookups.isEmpty ? defaultLookup : lookups.removeAt(0);
    switch (behavior) {
      case FakeLookup.answer:
        final receipt = _stored[operationId];
        if (receipt == null) return const SyncLookup(ReceiptAbsent());
        final error = errors[operationId];
        return SyncLookup(
          ReceiptFound(
            receipt: receipt,
            error: error == null
                ? null
                : ReceiptError(
                    code: error.code,
                    message: error.message,
                    details: const [],
                  ),
          ),
        );
      case FakeLookup.unavailable:
        return SyncLookup(
          const ReceiptLookupFailed(
            problem: ReceiptLookupProblem.unavailable,
            message: _noAnswer,
          ),
          retryAfter: retryAfter,
        );
      case FakeLookup.accessRequired:
        return const SyncLookup(
          ReceiptLookupFailed(
            problem: ReceiptLookupProblem.accessRequired,
            message: _noAnswer,
          ),
        );
      case FakeLookup.unexpected:
        return const SyncLookup(
          ReceiptLookupFailed(
            problem: ReceiptLookupProblem.unexpected,
            message: _noAnswer,
          ),
        );
    }
  }
}

/// Temporizador que solo corre cuando la prueba lo dispara.
final class ManualTimer implements SyncTimer {
  ManualTimer(this.delay, this._onFire);

  final Duration delay;
  final void Function() _onFire;
  bool cancelled = false;
  bool fired = false;

  bool get isActive => !cancelled && !fired;

  void fire() {
    if (!isActive) return;
    fired = true;
    _onFire();
  }

  @override
  void cancel() => cancelled = true;
}

/// Fábrica de temporizadores manuales, en orden de creación.
final class ManualTimers {
  final List<ManualTimer> all = [];

  SyncTimer call(Duration delay, void Function() onFire) {
    final timer = ManualTimer(delay, onFire);
    all.add(timer);
    return timer;
  }

  /// Temporizadores programados que no se han cancelado ni disparado.
  List<ManualTimer> get active => [
    for (final timer in all)
      if (timer.isActive) timer,
  ];

  /// El único temporizador activo.
  ManualTimer get single => active.single;
}

/// «Teléfono» con una sola fábrica de almacenamiento, para que el reloj de
/// las capturas avance igual entre aperturas.
final class SyncPhone {
  SyncPhone._(this.phone) : _factory = phone.factory();

  static Future<SyncPhone> create() async =>
      SyncPhone._(await FakePhone.create());

  final FakePhone phone;
  final LocalStoreFactory _factory;

  /// Abre la base de [accountId] y la liga al rancho [ranchId].
  ///
  /// Con [canRecordReceipts] recibe la autorización de mantenimiento del
  /// adaptador de sincronización; sin ella queda como la abre hoy
  /// `LocalStoreController`.
  Future<LocalStore> open(
    String accountId,
    String ranchId, {
    bool canRecordReceipts = true,
    bool Function()? current,
    bool Function(OfflinePermission)? allows,
  }) async {
    final store = await _factory.open(accountId);
    bindDraftAccess(
      store,
      ranchId,
      current: current,
      allows: allows,
      queueMaintenance: canRecordReceipts ? syncQueueMaintenance : null,
    );
    return store;
  }

  Future<void> dispose() => phone.dispose();
}

/// Almacenamiento «vigente» que la prueba cambia como lo haría un cambio de
/// sesión, de rancho o un bloqueo.
final class StoreHolder extends ChangeNotifier {
  LocalStore? _store;

  LocalStore? get store => _store;

  set store(LocalStore? value) {
    _store = value;
    notifyListeners();
  }
}

/// Cola en memoria para las pruebas de la pantalla (sin SQLite).
final class MemorySyncQueue extends ChangeNotifier
    implements SyncQueuePort, SyncQueueAccess {
  MemorySyncQueue({
    this.scope = (accountId: 'cuenta-ficticia-1', ranchId: 'rancho-ficticio-1'),
    this.open = true,
    this.recordsReceipts = true,
  });

  @override
  SyncScope scope;
  bool open;
  bool recordsReceipts;
  final List<QueuedOperation> operations = [];
  final Map<String, OperationReceipt> receipts = {};
  Object _token = Object();

  /// Simula un bloqueo o un cambio de sesión.
  void close() {
    open = false;
    notifyListeners();
  }

  /// Simula una apertura nueva (desbloqueo u otro ámbito).
  void reopen({SyncScope? as}) {
    if (as != null) scope = as;
    open = true;
    _token = Object();
    notifyListeners();
  }

  /// Agrega una operación ficticia en [state].
  void add(
    String operationId, {
    String kind = 'WEIGHT_CREATE',
    OperationState state = OperationState.onDevice,
    String? effectiveDate = '2026-11-18',
    String? errorCode,
    String? errorMessage,
  }) {
    operations.add(_operation(operationId, kind, state, effectiveDate));
    if (state != OperationState.onDevice && state != OperationState.sending) {
      receipts[operationId] = OperationReceipt(
        operationId: operationId,
        status: ReceiptStatus.fromCode(state.code),
        receivedAt: DateTime.utc(2026, 12, 1, 18),
        errorCode: errorCode,
        errorMessage: errorMessage,
      );
    }
  }

  QueuedOperation _operation(
    String operationId,
    String kind,
    OperationState state,
    String? effectiveDate,
  ) => QueuedOperation(
    operationId: operationId,
    ranchId: scope.ranchId,
    deviceId: 'dispositivo-ficticio-1',
    kind: kind,
    payload: const {'dato': 'ficticio'},
    resourceId: 'animal-ficticio-1',
    effectiveDate: effectiveDate,
    authorizationRef: 'autorizacion-ficticia-1',
    state: state,
    createdAt: DateTime.utc(2026, 11, 18, 15, operations.length),
  );

  @override
  SyncQueueAccess? current() => open ? this : null;

  @override
  Object get token => _token;

  @override
  Future<bool> canRecordReceipts() async => recordsReceipts;

  @override
  Future<List<QueuedOperation>> pending() async => [
    for (final operation in operations)
      if (operation.state != OperationState.confirmed) operation,
  ];

  @override
  Future<QueuedOperation?> find(String operationId) async => operations
      .where((operation) => operation.operationId == operationId)
      .firstOrNull;

  @override
  Future<OperationReceipt?> receipt(String operationId) async =>
      receipts[operationId];

  @override
  Future<void> recordReceipt(OperationReceipt receipt) async {
    final index = operations.indexWhere(
      (operation) => operation.operationId == receipt.operationId,
    );
    final previous = operations[index];
    operations[index] = _operation(
      previous.operationId,
      previous.kind,
      receipt.status.operationState,
      previous.effectiveDate,
    );
    receipts[receipt.operationId] = receipt;
  }
}

/// Identificadores de operación ficticios (UUID versión 4 válidos).
String fakeOperationId(int n) =>
    '00000000-0000-4000-8000-${n.toRadixString(16).padLeft(12, '0')}';
