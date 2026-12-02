/// Motor de sincronización de la cola de capturas (RF-14, reglas 4.4 y
/// ADR-005).
///
/// Qué hace:
///
/// - Entrega las operaciones «En dispositivo» del rancho activo, **una a la
///   vez y en orden de captura**, con el mismo `operation_id` y el mismo
///   contenido congelado en cada envío.
/// - Guarda cada acuse en la cola (acuse y estado en una sola transacción)
///   antes de pasar a la siguiente operación.
/// - **Nunca reenvía una operación ya enviada sin consultar antes su acuse.**
///   Lo anota en una bitácora durable antes de cada envío, así que la regla
///   vale también si la aplicación se cerró a media entrega. Si el acuse
///   existe, se aplica; solo con 404 se reenvía la misma operación; si la
///   consulta falla, se conserva todo y se espera.
/// - Reintenta sola tras un fallo de red a los 5, 15 y 60 segundos y luego
///   cada 5 minutos con variación; un 429 o un 503 alargan la espera con su
///   `Retry-After`. Validaciones, conflictos, denegaciones y un acceso
///   vencido no se reintentan en automático.
///
/// Qué no hace: no borra operaciones, no crea operaciones nuevas, no cambia
/// el contenido de una captura y no trabaja con la app bloqueada o en
/// segundo plano (el almacenamiento no lo permite; ADR-004 y 4.4).
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/api_result.dart';
import '../api/operation_receipts.dart';
import '../api/user_messages.dart';
import '../storage/local_store_failure.dart';
import '../storage/operation_queue.dart';
import '../storage/pending_intent_store.dart';
import 'sync_backoff.dart';
import 'sync_envelope.dart';
import 'sync_http.dart';
import 'sync_ledger.dart';
import 'sync_models.dart';
import 'sync_queue_port.dart';

/// Operaciones cuyo resultado aplicado necesita [operation] para enviarse.
///
/// La cola de MOB-002/MOB-006 solo modela un enlace entre operaciones,
/// `supersedes_operation_id`, que el motor ya atiende. Un módulo de captura
/// que cree operaciones dependientes puede declararlas con esta función.
typedef SyncAntecedents = Iterable<String> Function(QueuedOperation operation);

/// Temporizador cancelable. Las pruebas usan uno manual.
abstract interface class SyncTimer {
  void cancel();
}

/// Programa [onFire] para dentro de [delay].
typedef SyncTimerFactory = SyncTimer Function(
  Duration delay,
  void Function() onFire,
);

/// Longitud máxima del mensaje del servidor que se guarda con un acuse.
const int syncServerMessageLimit = 500;

/// Cada cuánto se vuelve a leer la cola en reposo, mientras hay acceso. La
/// cola no avisa cuando un módulo de captura guarda una operación nueva;
/// esta lectura la encuentra aunque nadie llame a [QueueSyncEngine.refresh].
const Duration syncIdleCheck = Duration(minutes: 5);

/// Cuántos registros confirmados se recuerdan mientras la app está abierta.
const int syncConfirmedMemory = 500;

/// Sincroniza la cola del acceso vigente y publica su estado.
class QueueSyncEngine extends ChangeNotifier {
  /// [queue] entrega la cola del acceso vigente y [accessChanges] avisa
  /// cuando ese acceso cambia (sesión, rancho, bloqueo). [transport] es
  /// `null` si no hay servidor configurado. [attempts] guarda la bitácora de
  /// envíos. [serverChecks] avisa de una comprobación de conexión y
  /// [serverReachable] dice si resultó disponible. [renewAccess] es la
  /// renovación única de ADR-004 ante un 401; sin ella, un 401 detiene la
  /// sincronización hasta que la persona vuelva a iniciar sesión.
  QueueSyncEngine({
    required this._queue,
    required this._transport,
    required this._attempts,
    this._accessChanges,
    this._serverChecks,
    this._serverReachable,
    this.externalDelivery = false,
    SyncAntecedents? antecedentsOf,
    this._renewAccess,
    DateTime Function()? now,
    Random? random,
    SyncTimerFactory? timers,
  }) : _antecedentsOf = antecedentsOf ?? _noAntecedents,
       _now = now ?? DateTime.now,
       _random = random ?? Random(),
       _timers = timers ?? _startTimer {
    _accessChanges?.addListener(_accessChanged);
    _serverChecks?.addListener(_serverChecked);
    _reachable = _serverReachable?.call() ?? false;
    _accessChanged();
  }

  final SyncQueuePort _queue;
  final SyncTransport? _transport;
  final PendingIntentStore _attempts;
  final Listenable? _accessChanges;
  final Listenable? _serverChecks;
  final bool Function()? _serverReachable;

  /// The authenticated host delivers operations and persists their receipts.
  final bool externalDelivery;
  final SyncAntecedents _antecedentsOf;
  final Future<bool> Function()? _renewAccess;
  final DateTime Function() _now;
  final Random _random;
  final SyncTimerFactory _timers;

  SyncSnapshot _snapshot = SyncSnapshot.closed();
  Object? _token;
  SyncScope? _scope;
  Future<void>? _run;
  bool? _queued;
  SyncTimer? _retryTimer;
  bool _reachable = false;
  bool _disposed = false;

  /// Fallos de red seguidos; decide la espera del siguiente reintento.
  int _failures = 0;

  /// Detención que no se reintenta en automático, y sus datos para mostrar.
  _Stop? _held;

  /// Registros que la persona pidió reintentar aunque el servidor los haya
  /// respondido con un error. Los toma la siguiente pasada manual.
  final Set<String> _retryRequested = {};

  /// Ámbitos en los que este proceso ya resolvió la consulta de su primer
  /// envío sin anotación. La anotación previa al envío pasa por el almacén
  /// seguro, que en Android confirma la escritura antes de volcarla a disco:
  /// si el proceso murió en ese instante, la anotación de la operación que
  /// iba saliendo pudo perderse. Esa operación suele ser la primera sin
  /// anotación que este proceso intentaría enviar, así que esa se consulta
  /// siempre. El ámbito solo se marca cuando esa consulta quedó resuelta:
  /// 404, o acuse encontrado **y guardado**. La consulta de una operación
  /// que sí tiene anotación no lo marca.
  final Set<SyncScope> _firstSendChecked = {};

  /// Espera pedida por el servidor (`Retry-After`). Hasta entonces ninguna
  /// sincronización automática usa la red, aunque el acceso se reabra o
  /// cambie el rancho activo. Su aviso no contiene datos de ningún rancho.
  DateTime? _waitUntil;
  _Stop? _waitStop;

  /// Confirmados mientras la app ha estado abierta, del ámbito [_scope].
  final Map<String, SyncRecord> _confirmed = {};
  DateTime? _lastRunAt;

  /// Estado actual. Sin acceso vigente no contiene ningún registro.
  SyncSnapshot get snapshot => _snapshot;

  /// Indica si hay servidor configurado.
  bool get canSync => _transport != null;

  /// «Sincronizar ahora»: entrega lo pendiente sin esperar al reintento
  /// programado y vuelve a consultar los acuses En revisión y Pendiente de
  /// evidencia. No reenvía lo que el servidor respondió con
  /// un error: eso pide «Reintentar» en el registro.
  Future<void> syncNow() => _start(manual: true);

  /// «Reintentar» de un registro: lo vuelve a intentar aunque el servidor lo
  /// haya respondido con un error. Es la misma operación, y antes de
  /// reenviarla se consulta su acuse.
  Future<void> retryRecord(String operationId) {
    _retryRequested.add(operationId);
    return _start(manual: true);
  }

  /// Vuelve a leer la cola y, si hay algo por enviar, lo intenta como lo
  /// haría un reintento automático.
  Future<void> refresh() => _start(manual: false);

  /// Termina cuando no queda ninguna sincronización en curso. No inicia
  /// ninguna.
  @visibleForTesting
  Future<void> get whenIdle async {
    while (_run != null) {
      await _run;
    }
  }

  void _accessChanged() {
    if (_disposed) return;
    final access = _queue.current();
    if (identical(access?.token, _token)) return;
    _adopt(access);
    if (access != null) unawaited(_start(manual: false));
  }

  void _adopt(SyncQueueAccess? access) {
    _token = access?.token;
    _cancelRetry();
    if (access == null) {
      // Bloqueo, cierre de sesión o cambio en curso: nada queda a la vista.
      _emit(SyncSnapshot.closed());
      return;
    }
    if (access.scope != _scope) {
      // Otra cuenta u otro rancho: lo anterior no se muestra ni se usa.
      _scope = access.scope;
      _confirmed.clear();
      _retryRequested.clear();
      _failures = 0;
      _held = null;
      _lastRunAt = null;
      // `_waitUntil` se conserva: la espera la pidió el servidor a este
      // teléfono, no a un rancho.
    } else if (_held?.clearsWithAccess ?? false) {
      _held = null;
    }
    _emit(SyncSnapshot(phase: SyncPhase.loading, scope: access.scope));
  }

  void _serverChecked() {
    if (_disposed) return;
    final reachable = _serverReachable?.call() ?? false;
    final recovered = reachable && !_reachable;
    _reachable = reachable;
    // 4.4: «empieza automáticamente al recuperar conexión».
    if (recovered && _token != null) unawaited(_start(manual: false));
  }

  Future<void> _start({required bool manual}) {
    if (_disposed) return Future<void>.value();
    final running = _run;
    if (running != null) {
      _queued = manual || (_queued ?? false);
      return running;
    }
    return _run = _loop(manual);
  }

  Future<void> _loop(bool manual) async {
    try {
      bool? next = manual;
      while (next != null && !_disposed) {
        _queued = null;
        await _execute(manual: next);
        next = _queued;
      }
    } finally {
      _run = null;
      _queued = null;
    }
  }

  Future<void> _execute({required bool manual}) async {
    final access = _queue.current();
    if (access == null) {
      if (_token != null) _adopt(null);
      return;
    }
    if (!identical(access.token, _token)) _adopt(access);
    final pass = _Pass(
      access,
      isCurrent: () =>
          !_disposed && identical(_queue.current()?.token, access.token),
    );
    if (manual) {
      _failures = 0;
      _held = null;
      _waitUntil = null;
      _waitStop = null;
      pass.retryRequested.addAll(_retryRequested);
    }
    _cancelRetry();
    try {
      final List<QueuedOperation> operations;
      try {
        operations = await access.pending();
      } on LocalAccessDenied {
        if (pass.isCurrent()) {
          _emit(
            SyncSnapshot(
              phase: SyncPhase.idle,
              scope: access.scope,
              pause: SyncPause.queueNotVisible,
            ),
          );
        }
        return;
      }
      if (!pass.isCurrent()) return;

      SyncLedger? ledger;
      try {
        ledger = await SyncLedger.open(
          _attempts,
          access.scope.accountId,
          now: _now(),
        );
      } on SyncLedgerUnavailable {
        ledger = null;
      }
      if (!pass.isCurrent()) return;
      await _describe(pass, operations, ledger);
      if (!pass.isCurrent()) return;

      final deliverable = [
        for (final operation in operations)
          if (_isDeliverable(operation.state)) operation,
      ];
      // Solo a mano: son consultas de acuses que ya existen.
      final reviewable = [
        if (manual)
          for (final operation in operations)
            if (_isReviewable(operation.state)) operation,
      ];
      if (deliverable.isEmpty && reviewable.isEmpty) {
        await _finish(pass, null, ledger: ledger);
        return;
      }
      if (_transport == null) {
        final pause = !externalDelivery
            ? SyncPause.notConfigured
            : _reachable
            ? SyncPause.none
            : SyncPause.unavailable;
        _publish(pass, SyncPhase.idle, pause: pause);
        return;
      }
      final held = _held;
      if (held != null) {
        _publish(pass, SyncPhase.idle, stop: held);
        return;
      }
      final until = _waitUntil;
      if (until != null) {
        final remaining = until.difference(_now());
        if (remaining > Duration.zero) {
          // El servidor pidió esperar: se respeta aunque el acceso se haya
          // reabierto o la conexión se haya comprobado antes de tiempo.
          _scheduleRetry(pass.access.token, remaining);
          _publish(
            pass,
            SyncPhase.waiting,
            stop: _waitStop,
            pause: SyncPause.unavailable,
            nextRetryAt: until,
          );
          return;
        }
        _waitUntil = null;
        _waitStop = null;
      }
      if (ledger == null) {
        await _finish(pass, _Stop.localStorage);
        return;
      }
      if (!await access.canRecordReceipts()) {
        if (pass.isCurrent()) {
          _publish(pass, SyncPhase.idle, pause: SyncPause.receiptsNotStorable);
        }
        return;
      }
      if (!pass.isCurrent()) return;
      await _settleLedger(pass, ledger, deliverable);
      if (!pass.isCurrent()) return;

      _publish(pass, SyncPhase.running);
      _Stop? stop;
      for (final operation in deliverable) {
        stop = await _deliver(pass, ledger, operation);
        if (!pass.isCurrent()) return;
        if (stop != null) break;
      }
      if (stop == null) {
        for (final operation in reviewable) {
          stop = await _review(pass, ledger, operation);
          if (!pass.isCurrent()) return;
          if (stop != null) break;
        }
      }
      await _finish(pass, stop, ledger: ledger);
    } catch (_) {
      // El almacenamiento dejó de responder (por ejemplo, la app se bloqueó
      // a media sincronización) o entregó algo que no se pudo leer. Lo
      // enviado sin acuse guardado quedó anotado en la bitácora: la siguiente
      // vez se consulta antes de reenviar. Se captura todo para no dejar la
      // pantalla en «leyendo» por un fallo inesperado.
      if (pass.isCurrent()) {
        _publish(pass, SyncPhase.idle, pause: SyncPause.localStorage);
      }
    }
  }

  /// Arma los registros visibles a partir de la cola y de la bitácora.
  Future<void> _describe(
    _Pass pass,
    List<QueuedOperation> operations,
    SyncLedger? ledger,
  ) async {
    pass.records.clear();
    pass.states.clear();
    for (final operation in operations) {
      pass.states[operation.operationId] = operation.state;
      // Si la cola la tiene sin confirmar, la memoria de confirmados sobra.
      _confirmed.remove(operation.operationId);
    }
    for (final operation in operations) {
      final id = operation.operationId;
      final attempt = ledger?.of(id);
      var record = SyncRecord(
        operationId: id,
        kind: operation.kind,
        status: _statusOf(operation.state),
        effectiveDate: operation.effectiveDate,
        capturedAt: operation.createdAt,
        attempts: attempt?.attempts ?? 0,
      );
      if (_isDeliverable(operation.state)) {
        if (attempt?.phase == SyncAttemptPhase.refused) {
          record = record.copyWith(
            hold: SyncHold.refused,
            errorCode: attempt?.errorCode,
          );
        } else if (attempt != null ||
            operation.state == OperationState.sending) {
          record = record.copyWith(hold: SyncHold.awaitingResult);
        } else if (buildSyncEnvelope(operation) is SyncEnvelopeIncomplete) {
          record = record.copyWith(hold: SyncHold.incomplete);
        } else {
          record = record.copyWith(
            hold: await _dependencyHold(pass, operation),
          );
        }
      } else {
        final receipt = await pass.access.receipt(id);
        record = record.copyWith(
          errorCode: receipt?.errorCode,
          serverMessage: receipt?.errorMessage,
        );
      }
      pass.records[id] = record;
    }
  }

  /// Retira de la bitácora las anotaciones de operaciones que ya tienen su
  /// acuse guardado (el guardado se confirmó aunque la app haya perdido el
  /// acceso justo después).
  ///
  /// Una operación anotada que la cola no entrega **no** se retira: la cola
  /// solo muestra las secciones que el acceso vigente permite, así que puede
  /// seguir en el teléfono, en duda, oculta por un permiso que ya no se
  /// tiene. Si el permiso vuelve, su anotación hace que se consulte antes.
  Future<void> _settleLedger(
    _Pass pass,
    SyncLedger ledger,
    List<QueuedOperation> deliverable,
  ) async {
    final annotated = ledger.operationsOf(pass.scope.ranchId).toSet();
    final keep = {...annotated};
    final waiting = {
      for (final operation in deliverable) operation.operationId,
    };
    for (final id in annotated) {
      if (waiting.contains(id)) continue;
      if (pass.states.containsKey(id)) {
        // Sigue en la cola con un acuse que no es de confirmación.
        keep.remove(id);
        continue;
      }
      final found = await pass.access.find(id);
      if (!pass.isCurrent()) return;
      if (found == null || _isDeliverable(found.state)) continue;
      keep.remove(id);
      if (found.state == OperationState.confirmed) {
        _remember(
          SyncRecord(
            operationId: id,
            kind: found.kind,
            status: SyncRecordStatus.confirmed,
            effectiveDate: found.effectiveDate,
            capturedAt: found.createdAt,
          ),
        );
      }
    }
    if (keep.length == annotated.length) return;
    try {
      await ledger.prune(pass.scope.ranchId, keep);
    } on SyncLedgerUnavailable {
      // Una anotación de más solo provoca una consulta de más.
    }
  }

  Future<SyncHold> _dependencyHold(
    _Pass pass,
    QueuedOperation operation,
  ) async {
    // Una corrección espera a que la operación que sustituye tenga un
    // resultado registrado; mientras no lo tenga no hay nada que corregir.
    final superseded = operation.supersedesOperationId;
    if (superseded != null && _isDeliverable(pass.states[superseded])) {
      return SyncHold.waitingAntecedent;
    }
    // ADR-005: «una dependiente espera el resultado necesario y no se aplica
    // si su antecedente fue rechazado».
    for (final id in _antecedentsOf(operation)) {
      var state = pass.states[id];
      state ??= (await pass.access.find(id))?.state;
      switch (state) {
        // Sin rastro en este rancho: no hay resultado que esperar.
        case null:
        case OperationState.confirmed:
        case OperationState.evidencePending:
          continue;
        case OperationState.rejected:
        case OperationState.conflict:
          return SyncHold.antecedentNotApplied;
        case OperationState.onDevice:
        case OperationState.sending:
        case OperationState.underReview:
          return SyncHold.waitingAntecedent;
      }
    }
    return SyncHold.none;
  }

  /// Entrega una operación. Devuelve `null` para seguir con la siguiente o
  /// la razón para detener la sincronización.
  Future<_Stop?> _deliver(
    _Pass pass,
    SyncLedger ledger,
    QueuedOperation operation,
  ) async {
    final id = operation.operationId;
    final attempt = ledger.of(id);
    if (attempt?.phase == SyncAttemptPhase.refused &&
        (attempt?.errorCode == syncIdempotencyConflictCode ||
            !pass.retryRequested.contains(id))) {
      // No se reintentan en automático validaciones ni denegaciones. Un
      // conflicto de idempotencia tampoco a mano: consultar adoptaría el
      // acuse de otro contenido.
      return null;
    }
    // El pedido de «Reintentar» se da por atendido al llegar al registro.
    _retryRequested.remove(id);
    final transport = _transport!;

    // La regla central: lo que ya salió alguna vez se consulta antes, y
    // antes también de decidir si debe esperar a otra operación.
    final sentBefore =
        attempt != null ||
        operation.state == OperationState.sending ||
        ledger.coversDoubt(operation.createdAt);
    var consulted = false;
    if (sentBefore) {
      final outcome = await _consult(pass, ledger, operation);
      if (outcome.settled) return outcome.stop;
      consulted = true;
    }

    final hold = await _dependencyHold(pass, operation);
    if (hold != SyncHold.none) {
      pass.update(id, (record) => record.copyWith(hold: hold));
      return null;
    }
    final envelope = buildSyncEnvelope(operation);
    if (envelope is! SyncEnvelopeReady) {
      pass.update(id, (record) => record.copyWith(hold: SyncHold.incomplete));
      return null;
    }

    // El primer envío de este proceso en este ámbito también se consulta
    // (ver [_firstSendChecked]).
    if (!consulted && !_firstSendChecked.contains(pass.scope)) {
      final outcome = await _consult(pass, ledger, operation);
      // Con el acuse guardado (o con 404) la consulta quedó resuelta. Si el
      // acuse no se pudo guardar, la siguiente pasada consulta de nuevo.
      if (!outcome.settled || (outcome.found && outcome.stop == null)) {
        _firstSendChecked.add(pass.scope);
      }
      if (outcome.settled) return outcome.stop;
    }

    try {
      await ledger.markSent(id, pass.scope.ranchId, at: _now());
    } on SyncLedgerUnavailable {
      // Sin anotación durable no se envía: tras un cierre no habría forma
      // de saber que hay que consultar antes.
      return _Stop.localStorage;
    }
    if (!pass.isCurrent()) return const _Stop.aborted();
    pass.update(
      id,
      (record) => record.copyWith(
        status: SyncRecordStatus.sending,
        hold: SyncHold.none,
        attempts: ledger.of(id)?.attempts,
      ),
    );
    _publish(pass, SyncPhase.running);

    var result = await transport.deliver(id, envelope.body);
    if (result is SyncDeliveryNotProcessed &&
        result.reason == SyncNotProcessedReason.accessRequired &&
        pass.isCurrent() &&
        await _renew() &&
        pass.isCurrent()) {
      // ADR-004: una renovación y un solo reenvío de la misma operación.
      result = await transport.deliver(id, envelope.body);
    }
    pass.update(
      id,
      (record) => record.copyWith(
        status: SyncRecordStatus.onDevice,
        hold: SyncHold.awaitingResult,
      ),
    );
    if (!pass.isCurrent()) return const _Stop.aborted();

    switch (result) {
      case SyncDelivered(:final receipt, :final error):
        return _apply(pass, ledger, operation, receipt, error);
      case SyncDeliveryUnknown(
        :final message,
        :final retryAfter,
        :final supportReference,
      ):
        return _Stop(
          SyncPause.unavailable,
          autoRetry: true,
          retryAfter: retryAfter,
          failure: message,
          supportReference: supportReference,
        );
      case SyncDeliveryNotProcessed(
        :final reason,
        :final message,
        :final retryAfter,
        :final supportReference,
      ):
        return switch (reason) {
          SyncNotProcessedReason.accessRequired => _Stop(
            SyncPause.accessRequired,
            clearsWithAccess: true,
            failure: message,
            supportReference: supportReference,
          ),
          SyncNotProcessedReason.rateLimited => _Stop(
            SyncPause.unavailable,
            autoRetry: true,
            retryAfter: retryAfter,
            failure: message,
            supportReference: supportReference,
          ),
        };
      case final SyncDeliveryRefused refused:
        return _refused(pass, ledger, operation, refused);
    }
  }

  Future<_Stop?> _refused(
    _Pass pass,
    SyncLedger ledger,
    QueuedOperation operation,
    SyncDeliveryRefused refused,
  ) async {
    final id = operation.operationId;
    if (refused.scope == SyncRefusalScope.channel) {
      // No es un resultado de esta operación: el servidor no admite la
      // entrega. Se detiene todo y no se insiste en automático.
      return _Stop(
        SyncPause.refusedByServer,
        failure: describeErrorCode(refused.code),
        supportReference: refused.supportReference,
      );
    }
    // También un `IDEMPOTENCY_CONFLICT`: el servidor conserva su primer
    // resultado y este registro se queda en el teléfono para revisión.
    try {
      await ledger.markRefused(
        id,
        pass.scope.ranchId,
        at: _now(),
        statusCode: refused.statusCode,
        errorCode: refused.code,
      );
    } on SyncLedgerUnavailable {
      // Queda anotada como enviada: el siguiente intento consulta antes.
    }
    pass.update(
      id,
      (record) => record.copyWith(
        hold: SyncHold.refused,
        errorCode: refused.code,
        serverMessage: _clip(refused.message),
      ),
    );
    _publish(pass, SyncPhase.running);
    // Las operaciones independientes continúan.
    return null;
  }

  /// Consulta un acuse. Ante un 401 intenta la renovación única de ADR-004
  /// y consulta una vez más. Devuelve `null` si el acceso cambió.
  Future<SyncLookup?> _lookup(_Pass pass, String id) async {
    final transport = _transport!;
    var lookup = await transport.lookup(id);
    if (!pass.isCurrent()) return null;
    if (lookup.result case ReceiptLookupFailed(
      problem: ReceiptLookupProblem.accessRequired,
    )) {
      if (await _renew()) {
        if (!pass.isCurrent()) return null;
        lookup = await transport.lookup(id);
        if (!pass.isCurrent()) return null;
      }
    }
    return lookup;
  }

  /// Consulta el acuse de una operación antes de enviarla.
  ///
  /// `settled` indica que la operación ya no debe enviarse en esta pasada:
  /// su acuse existía (`found`) y `stop` dice si se pudo guardar, o la
  /// consulta no dio respuesta y `stop` dice por qué se detiene todo. Con
  /// `settled` en falso el servidor respondió 404: se envía la misma
  /// operación.
  Future<({bool settled, bool found, _Stop? stop})> _consult(
    _Pass pass,
    SyncLedger ledger,
    QueuedOperation operation,
  ) async {
    final lookup = await _lookup(pass, operation.operationId);
    if (lookup == null) {
      return (settled: true, found: false, stop: const _Stop.aborted());
    }
    switch (lookup.result) {
      case ReceiptFound(:final receipt, :final error):
        return (
          settled: true,
          found: true,
          stop: await _apply(
            pass,
            ledger,
            operation,
            receipt,
            error == null
                ? null
                : SyncServerError(code: error.code, message: error.message),
          ),
        );
      case ReceiptAbsent():
        // Sin acuse: se reenvía la misma operación, nunca una nueva.
        return (settled: false, found: false, stop: null);
      case final ReceiptLookupFailed failed:
        return (
          settled: true,
          found: false,
          stop: _lookupStop(failed, lookup.retryAfter),
        );
    }
  }

  /// Vuelve a consultar el acuse de una operación En revisión o Pendiente de
  /// evidencia, que puede cambiar en el servidor. No reenvía nada y solo
  /// aplica los cambios del diagrama de estados de la operación.
  Future<_Stop?> _review(
    _Pass pass,
    SyncLedger ledger,
    QueuedOperation operation,
  ) async {
    final lookup = await _lookup(pass, operation.operationId);
    if (lookup == null) return const _Stop.aborted();
    switch (lookup.result) {
      case ReceiptFound(:final receipt, :final error):
        if (!_isKnownTransition(operation.state, receipt.status)) return null;
        return _apply(
          pass,
          ledger,
          operation,
          receipt,
          error == null
              ? null
              : SyncServerError(code: error.code, message: error.message),
        );
      case ReceiptAbsent():
        // El servidor no lo conoce con esta sesión: se conserva lo guardado.
        return null;
      case final ReceiptLookupFailed failed:
        return _lookupStop(failed, lookup.retryAfter);
    }
  }

  _Stop _lookupStop(ReceiptLookupFailed failed, Duration? retryAfter) =>
      switch (failed.problem) {
        ReceiptLookupProblem.accessRequired => _Stop(
          SyncPause.accessRequired,
          clearsWithAccess: true,
          failure: failed.message,
          supportReference: failed.supportReference,
        ),
        // «Si la consulta falla, se conserva la cola y se espera.»
        ReceiptLookupProblem.unavailable => _Stop(
          SyncPause.unavailable,
          autoRetry: true,
          retryAfter: retryAfter,
          failure: failed.message,
          supportReference: failed.supportReference,
        ),
        ReceiptLookupProblem.unexpected => _Stop(
          SyncPause.unexpected,
          failure: failed.message,
          supportReference: failed.supportReference,
        ),
      };

  /// Guarda el acuse en la cola y solo entonces retira la anotación.
  Future<_Stop?> _apply(
    _Pass pass,
    SyncLedger ledger,
    QueuedOperation operation,
    ApiReceipt receipt,
    SyncServerError? error,
  ) async {
    final id = operation.operationId;
    if (receipt.operationId.toLowerCase() != id.toLowerCase()) {
      // El acuse de otra operación nunca se aplica a esta.
      return const _Stop(SyncPause.unexpected);
    }
    final stored = OperationReceipt(
      operationId: id,
      status: ReceiptStatus.fromCode(receipt.status.code),
      receivedAt: receipt.receivedAt,
      resourceId: receipt.resourceId,
      resourceVersion: receipt.resourceVersion,
      errorCode: error?.code,
      errorMessage: _clip(error?.message),
    );
    try {
      await pass.access.recordReceipt(stored);
    } on Exception {
      // El acuse sigue en el servidor y la anotación en la bitácora: la
      // próxima vez se consulta y se guarda, sin reenviar.
      return pass.isCurrent() ? _Stop.localStorage : const _Stop.aborted();
    }
    try {
      await ledger.clear(id);
    } on SyncLedgerUnavailable {
      // Una anotación de más solo provoca una consulta de más.
    }
    // Si el acceso cambió mientras tanto, lo guardado es de otro ámbito:
    // no entra a lo que se muestra ahora.
    if (!pass.isCurrent()) return const _Stop.aborted();
    pass.progressed = true;
    pass.states[id] = stored.status.operationState;
    pass.update(
      id,
      (record) => record.copyWith(
        status: _statusOf(stored.status.operationState),
        hold: SyncHold.none,
        attempts: 0,
        errorCode: stored.errorCode,
        serverMessage: stored.errorMessage,
        clearError: stored.errorCode == null && stored.errorMessage == null,
      ),
    );
    if (stored.status == ReceiptStatus.confirmed) {
      final record = pass.records.remove(id);
      if (record != null) _remember(record);
    }
    _publish(pass, SyncPhase.running);
    return null;
  }

  Future<void> _finish(_Pass pass, _Stop? stop, {SyncLedger? ledger}) async {
    if (stop != null && stop.isAborted) return;
    // Lo que se muestra al terminar es lo que quedó guardado en la cola.
    try {
      final operations = await pass.access.pending();
      if (!pass.isCurrent()) return;
      SyncLedger? fresh = ledger;
      if (fresh == null) {
        try {
          fresh = await SyncLedger.open(
            _attempts,
            pass.scope.accountId,
            now: _now(),
          );
        } on SyncLedgerUnavailable {
          fresh = null;
        }
      }
      if (!pass.isCurrent()) return;
      final holds = {
        for (final record in pass.records.values)
          if (record.hold == SyncHold.refused) record.operationId: record,
      };
      await _describe(pass, operations, fresh);
      // El mensaje del servidor de un error sin acuse no se guarda en el
      // teléfono: se conserva mientras dure esta sincronización.
      for (final previous in holds.values) {
        pass.update(
          previous.operationId,
          (record) => record.hold == SyncHold.refused
              ? record.copyWith(serverMessage: previous.serverMessage)
              : record,
        );
      }
    } catch (_) {
      if (!pass.isCurrent()) return;
    }
    if (!pass.isCurrent()) return;

    if (pass.progressed) _failures = 0;
    final token = pass.access.token;
    if (stop == null) {
      _failures = 0;
      _lastRunAt = _now();
      _scheduleRetry(token, syncIdleCheck);
      _publish(pass, SyncPhase.idle);
      return;
    }
    if (!stop.autoRetry) {
      _held = stop;
      _publish(pass, SyncPhase.idle, stop: stop);
      return;
    }
    _failures++;
    final delay = syncRetryDelay(
      _failures,
      retryAfter: stop.retryAfter,
      random: _random,
    );
    final requested = stop.retryAfter;
    if (requested != null) {
      _waitUntil = _now().add(requested);
      _waitStop = stop;
    }
    _scheduleRetry(token, delay);
    _publish(
      pass,
      SyncPhase.waiting,
      stop: stop,
      nextRetryAt: _now().add(delay),
    );
  }

  /// Programa una pasada automática para el acceso [token].
  void _scheduleRetry(Object token, Duration delay) {
    _cancelRetry();
    _retryTimer = _timers(delay, () {
      _retryTimer = null;
      if (!_disposed && identical(_token, token)) {
        unawaited(_start(manual: false));
      }
    });
  }

  Future<bool> _renew() async {
    final renew = _renewAccess;
    if (renew == null) return false;
    try {
      return await renew();
    } on Exception {
      return false;
    }
  }

  void _remember(SyncRecord record) {
    _confirmed.remove(record.operationId);
    _confirmed[record.operationId] = record.copyWith(
      status: SyncRecordStatus.confirmed,
      hold: SyncHold.none,
      clearError: true,
    );
    while (_confirmed.length > syncConfirmedMemory) {
      _confirmed.remove(_confirmed.keys.first);
    }
  }

  void _publish(
    _Pass pass,
    SyncPhase phase, {
    SyncPause pause = SyncPause.none,
    _Stop? stop,
    DateTime? nextRetryAt,
  }) {
    if (!pass.isCurrent()) return;
    _emit(
      SyncSnapshot(
        phase: phase,
        scope: pass.scope,
        pause: stop?.pause ?? pause,
        records: [...pass.records.values, ..._confirmed.values],
        nextRetryAt: nextRetryAt,
        lastRunAt: _lastRunAt,
        failure: stop?.failure,
        supportReference: stop?.supportReference,
      ),
    );
  }

  void _emit(SyncSnapshot snapshot) {
    if (_disposed) return;
    _snapshot = snapshot;
    notifyListeners();
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _accessChanges?.removeListener(_accessChanged);
    _serverChecks?.removeListener(_serverChecked);
    _cancelRetry();
    super.dispose();
  }

  static bool _isDeliverable(OperationState? state) =>
      state == OperationState.onDevice || state == OperationState.sending;

  static bool _isReviewable(OperationState state) =>
      state == OperationState.underReview ||
      state == OperationState.evidencePending;

  /// Cambios de un acuse ya guardado que admite el diagrama de estados de
  /// la operación (OviDocs, `07_estados.md`): una revisión termina en
  /// cualquier otro estado y una evidencia pendiente solo se confirma.
  /// Conflicto y Rechazado conservan su acuse.
  static bool _isKnownTransition(OperationState from, ApiReceiptStatus to) =>
      switch (from) {
        OperationState.underReview => to != ApiReceiptStatus.underReview,
        OperationState.evidencePending => to == ApiReceiptStatus.confirmed,
        _ => false,
      };

  /// En la cola, `SENDING` solo significa que un envío quedó sin resultado.
  /// «Enviando» se muestra únicamente mientras hay una solicitud en curso.
  static SyncRecordStatus _statusOf(OperationState state) => switch (state) {
    OperationState.onDevice ||
    OperationState.sending => SyncRecordStatus.onDevice,
    OperationState.confirmed => SyncRecordStatus.confirmed,
    OperationState.evidencePending => SyncRecordStatus.evidencePending,
    OperationState.underReview => SyncRecordStatus.underReview,
    OperationState.conflict => SyncRecordStatus.conflict,
    OperationState.rejected => SyncRecordStatus.rejected,
  };

  static String? _clip(String? message) =>
      message == null || message.length <= syncServerMessageLimit
      ? message
      : message.substring(0, syncServerMessageLimit);

  static Iterable<String> _noAntecedents(QueuedOperation operation) => const [];

  static SyncTimer _startTimer(Duration delay, void Function() onFire) =>
      _DartTimer(Timer(delay, onFire));
}

final class _DartTimer implements SyncTimer {
  const _DartTimer(this._timer);

  final Timer _timer;

  @override
  void cancel() => _timer.cancel();
}

/// Estado de una pasada sobre la cola de un acceso.
final class _Pass {
  _Pass(this.access, {required this.isCurrent});

  final SyncQueueAccess access;

  /// Indica si el acceso con el que empezó la pasada sigue vigente. Tras un
  /// cambio de cuenta, de rancho o un bloqueo, la pasada no publica ni
  /// escribe nada más.
  final bool Function() isCurrent;

  /// Registros visibles, en orden de captura.
  final Map<String, SyncRecord> records = {};

  /// Estado conocido de cada operación sin confirmar del rancho.
  final Map<String, OperationState> states = {};

  /// Indica si en esta pasada se guardó algún acuse.
  bool progressed = false;

  /// Registros con error sin acuse que la persona pidió reintentar.
  final Set<String> retryRequested = {};

  SyncScope get scope => access.scope;

  void update(String id, SyncRecord Function(SyncRecord) change) {
    final record = records[id];
    if (record != null) records[id] = change(record);
  }
}

/// Por qué se detiene una pasada.
final class _Stop {
  const _Stop(
    this.pause, {
    this.autoRetry = false,
    this.clearsWithAccess = false,
    this.retryAfter,
    this.failure,
    this.supportReference,
  }) : isAborted = false;

  /// No se pudo leer o guardar en el teléfono. Una apertura nueva del
  /// almacenamiento vuelve a intentarlo.
  static const _Stop localStorage = _Stop(
    SyncPause.localStorage,
    clearsWithAccess: true,
  );

  /// El acceso cambió: la pasada termina sin publicar nada.
  const _Stop.aborted()
    : pause = SyncPause.none,
      autoRetry = false,
      clearsWithAccess = false,
      retryAfter = null,
      failure = null,
      supportReference = null,
      isAborted = true;

  final SyncPause pause;
  final bool isAborted;

  /// Fallo de red o de disponibilidad: se programa un reintento.
  final bool autoRetry;

  /// Indica si una apertura nueva del almacenamiento (por ejemplo, tras
  /// iniciar sesión otra vez) permite volver a intentar en automático.
  final bool clearsWithAccess;
  final Duration? retryAfter;
  final UserMessage? failure;
  final String? supportReference;
}
