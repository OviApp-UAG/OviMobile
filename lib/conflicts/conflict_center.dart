/// Conflictos y rechazos de la cola del rancho activo, y su resolución
/// permitida (MOB-023; RF-14, reglas 4.4, ADR-002 y ADR-005).
///
/// Qué hace:
///
/// - Lee de la cola local las capturas cuyo acuse quedó en `CONFLICT` o
///   `REJECTED` y las presenta con su motivo, sus fechas y la captura que
///   las sustituye, si existe.
/// - Consulta el valor vigente al servidor solo cuando la persona todavía
///   puede leer el registro.
/// - Guarda **una sola vez** la resolución que ADR-005 define: una
///   operación nueva con la versión vigente como base y
///   `supersedes_operation_id` de la captura en conflicto.
///
/// Qué no hace: no envía nada al servidor (la entrega y la consulta de
/// acuses antes de reenviar son de la sincronización, MOB-020), no reenvía
/// la captura en conflicto, no la borra ni cambia su contenido, no escribe
/// acuses y no aplica el valor del servidor sobre lo capturado.
///
/// Todo lo que expone pertenece a la cuenta y al rancho del acceso vigente.
/// Al cambiar de cuenta, de rancho o al bloquearse la app deja de exponer
/// lo anterior de inmediato, sin esperar a ningún aviso.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/user_messages.dart';
import '../session/session_controller.dart';
import '../storage/local_store_failure.dart';
import '../storage/operation_queue.dart';
import '../storage/pending_intent_store.dart';
import '../storage/storage_admission.dart';
import '../storage/storage_clock.dart';
import 'conflict_current.dart';
import 'conflict_kinds.dart';
import 'conflict_links.dart';
import 'conflict_models.dart';
import 'conflict_policy.dart';
import 'conflict_queue_port.dart';

/// En qué está la lectura de la cola.
enum ConflictPhase {
  /// Sin acceso: sin sesión, sin rancho activo o app bloqueada.
  closed,

  /// Leyendo la cola del rancho activo.
  loading,

  /// Cola leída.
  ready,

  /// No se pudo leer.
  failed,
}

/// Por qué no se pudo leer la cola.
enum ConflictLoadFailure {
  none,

  /// Este acceso no incluye las capturas guardadas en el teléfono.
  notVisible,

  /// El almacenamiento local falló.
  storage,
}

/// Lo que se muestra del rancho activo.
final class ConflictSnapshot {
  ConflictSnapshot({
    required this.phase,
    this.scope,
    List<ConflictRecord> records = const [],
    this.failure = ConflictLoadFailure.none,
    this.linksReadable = true,
  }) : records = List.unmodifiable(records);

  /// Sin acceso: no se expone ningún registro.
  ConflictSnapshot.closed() : this(phase: ConflictPhase.closed);

  final ConflictPhase phase;

  /// Cuenta y rancho de estos registros, o `null` sin acceso.
  final ConflictScopeKey? scope;

  /// Capturas en conflicto o rechazadas: primero las que piden atención.
  final List<ConflictRecord> records;
  final ConflictLoadFailure failure;

  /// `false` si no se pudieron leer las decisiones guardadas en el
  /// teléfono. En ese caso no se ofrece resolver nada.
  final bool linksReadable;

  /// Cuántas capturas piden algo a la persona.
  int get needingAttention =>
      records.where((record) => record.needsAttention).length;
}

/// Resultado de pedir una resolución.
enum ConflictResolutionStatus {
  /// La captura nueva quedó guardada en este teléfono.
  saved,

  /// Quedó guardada, pero no se pudo volver a leer. No hay que repetirla.
  savedUnverified,

  /// Ya existía una captura que sustituye a esta. No se creó otra.
  alreadyAnswered,

  /// No se sabe si quedó guardada. No se repite: se comprueba primero.
  inDoubt,

  /// No está permitido; `block` dice por qué.
  notAllowed,

  /// La captura ya no está en conflicto en la cola.
  noLongerInConflict,

  /// La cuenta, el rancho o el acceso cambiaron. No se guardó nada.
  contextChanged,

  /// No se pudieron leer o guardar las decisiones en el teléfono.
  storageUnavailable,

  /// Hay otra resolución de la misma captura en curso.
  busy,

  /// No se pudo guardar. Nada cambió.
  failed,
}

final class ConflictResolution {
  const ConflictResolution(this.status, {this.block, this.operationId});

  final ConflictResolutionStatus status;

  /// Motivo, solo con [ConflictResolutionStatus.notAllowed].
  final ConflictBlock? block;

  /// Identidad de la captura nueva, cuando se conoce.
  final String? operationId;
}

/// Persona del vínculo activo de [session], o `null` sin rancho activo.
ConflictActor? conflictActorOf(SessionController session) {
  final state = session.state;
  if (state is! ActiveSession) return null;
  final membership = state.activeMembership;
  if (membership == null) return null;
  return (
    accountId: state.account.id,
    ranchId: membership.ranch.id,
    profile: membership.profile,
    permissions: membership.permissions,
  );
}

/// Mensaje cuando la aplicación no tiene servidor para consultar.
const UserMessage conflictNoServerMessage = UserMessage(
  title: 'Esta versión no tiene configurado el servidor de OviApp.',
  action:
      'Sin servidor no se puede consultar el valor vigente. Tu captura '
      'sigue guardada en este teléfono.',
);

typedef _Context = ({ConflictQueueAccess access, ConflictActor actor});

/// Presenta y resuelve los conflictos del acceso vigente.
class ConflictCenter extends ChangeNotifier {
  ConflictCenter({
    required this._queue,
    required this._actor,
    required this._actorChanges,
    required PendingIntentStore intents,
    this._currentReader,
    List<ConflictKind> kinds = defaultConflictKinds,
    StorageClock? clock,
  }) : _links = ConflictLinks(intents),
       _kinds = {for (final kind in kinds) kind.code: kind},
       _clock = clock ?? utcNow {
    _queue.changes.addListener(_contextChanged);
    _actorChanges.addListener(_contextChanged);
    _contextChanged();
  }

  final ConflictQueuePort _queue;
  final ConflictActor? Function() _actor;
  final Listenable _actorChanges;
  final ConflictLinks _links;
  final ConflictCurrentReader? _currentReader;
  final Map<String, ConflictKind> _kinds;
  final StorageClock _clock;

  ConflictSnapshot _snapshot = ConflictSnapshot.closed();

  /// Apertura de la cola a la que pertenece [_snapshot].
  Object? _token;
  int _run = 0;
  bool _disposed = false;

  /// Resoluciones en orden: dos toques seguidos nunca corren a la vez.
  Future<void> _serial = Future<void>.value();

  /// Estado del acceso vigente. Nunca entrega registros de otro acceso,
  /// aunque el aviso del cambio todavía no haya llegado.
  ConflictSnapshot get snapshot {
    final context = _context();
    if (context == null) return ConflictSnapshot.closed();
    if (!identical(context.access.token, _token)) {
      return ConflictSnapshot(
        phase: ConflictPhase.loading,
        scope: context.access.scope,
      );
    }
    return _snapshot;
  }

  _Context? _context() {
    if (_disposed) return null;
    final access = _queue.current();
    final actor = _actor();
    if (access == null ||
        actor == null ||
        access.scope.accountId != actor.accountId ||
        access.scope.ranchId != actor.ranchId) {
      return null;
    }
    return (access: access, actor: actor);
  }

  bool _isCurrent(int run, _Context context) =>
      !_disposed &&
      run == _run &&
      identical(_context()?.access.token, context.access.token);

  void _contextChanged() {
    if (_disposed) return;
    final context = _context();
    final token = context?.access.token;
    if (identical(token, _token)) return;
    // Lo anterior deja de valer antes de leer nada del acceso nuevo.
    _token = token;
    _run++;
    if (context == null) {
      _publish(ConflictSnapshot.closed());
      return;
    }
    _publish(
      ConflictSnapshot(
        phase: ConflictPhase.loading,
        scope: context.access.scope,
      ),
    );
    unawaited(refresh());
  }

  void _publish(ConflictSnapshot next) {
    _snapshot = next;
    if (!_disposed) notifyListeners();
  }

  /// Vuelve a leer la cola del acceso vigente.
  Future<void> refresh() async {
    final context = _context();
    if (context == null) {
      _token = null;
      _run++;
      _publish(ConflictSnapshot.closed());
      return;
    }
    final scope = context.access.scope;
    final sameOpening = identical(_token, context.access.token);
    _token = context.access.token;
    final run = ++_run;
    if (!sameOpening || _snapshot.phase != ConflictPhase.ready) {
      _publish(ConflictSnapshot(phase: ConflictPhase.loading, scope: scope));
    }
    try {
      final (records, linksReadable) = await _read(context);
      if (!_isCurrent(run, context)) return;
      _publish(
        ConflictSnapshot(
          phase: ConflictPhase.ready,
          scope: scope,
          records: records,
          linksReadable: linksReadable,
        ),
      );
    } on LocalAccessDenied {
      if (!_isCurrent(run, context)) return;
      _publish(
        ConflictSnapshot(
          phase: ConflictPhase.failed,
          scope: scope,
          failure: ConflictLoadFailure.notVisible,
        ),
      );
    } on Exception {
      if (!_isCurrent(run, context)) return;
      _publish(
        ConflictSnapshot(
          phase: ConflictPhase.failed,
          scope: scope,
          failure: ConflictLoadFailure.storage,
        ),
      );
    }
  }

  Future<(List<ConflictRecord>, bool)> _read(_Context context) async {
    final access = context.access;
    final scope = access.scope;
    final pending = await access.pending();

    var linksReadable = true;
    Map<String, ConflictLink> links;
    try {
      links = await _links.read(scope.accountId, scope.ranchId);
    } on ConflictLinksUnavailable {
      links = const {};
      linksReadable = false;
    }

    final byId = {for (final op in pending) op.operationId: op};
    // Captura que sustituye a cada una, según la propia cola. Si hubiera
    // varias, vale la más reciente (la lista viene en orden de captura).
    final successor = <String, QueuedOperation>{};
    for (final op in pending) {
      final superseded = op.supersedesOperationId;
      if (superseded != null) successor[superseded] = op;
    }

    final records = <ConflictRecord>[];
    for (final op in pending) {
      if (op.state != OperationState.conflict &&
          op.state != OperationState.rejected) {
        continue;
      }
      final receipt = await access.receipt(op.operationId);
      final next = successor[op.operationId];
      var followUp = next != null
          ? _followUpOf(next.state, next.operationId)
          : await _linkedFollowUp(access, links[op.operationId], byId);
      final cause = conflictCauseOf(op.state, receipt?.errorCode);
      // Sin poder leer las decisiones guardadas no se sabe si un conflicto
      // de versión ya tiene una resolución confirmada. Solo ellos tienen
      // enlace: un rechazo o un conflicto de estado no quedan en duda.
      if (followUp == null &&
          !linksReadable &&
          cause == ConflictCause.version) {
        followUp = const ConflictFollowUp(
          status: ConflictFollowUpStatus.inDoubt,
        );
      }
      records.add(
        ConflictRecord(
          scope: scope,
          operation: op,
          receipt: receipt,
          cause: cause,
          kind: _kinds[op.kind],
          followUp: followUp,
          attempt: _attemptOf(op, byId),
        ),
      );
    }
    // Primero lo que pide atención; dentro de cada etapa, en orden de
    // captura (la ordenación de listas no garantiza conservarlo).
    final order = {
      for (final (index, record) in records.indexed) record.operationId: index,
    };
    records.sort((a, b) {
      final byStage = a.stage.index.compareTo(b.stage.index);
      return byStage != 0
          ? byStage
          : order[a.operationId]!.compareTo(order[b.operationId]!);
    });
    return (records, linksReadable);
  }

  static int _attemptOf(QueuedOperation op, Map<String, QueuedOperation> byId) {
    var attempt = 1;
    var current = op;
    final seen = <String>{op.operationId};
    while (true) {
      final previous = byId[current.supersedesOperationId];
      if (previous == null || !seen.add(previous.operationId)) return attempt;
      attempt++;
      current = previous;
    }
  }

  static ConflictFollowUp _followUpOf(OperationState state, String id) =>
      ConflictFollowUp(
        operationId: id,
        status: switch (state) {
          OperationState.onDevice ||
          OperationState.sending => ConflictFollowUpStatus.savedOnDevice,
          OperationState.underReview => ConflictFollowUpStatus.underReview,
          OperationState.evidencePending =>
            ConflictFollowUpStatus.evidencePending,
          OperationState.confirmed => ConflictFollowUpStatus.confirmed,
          OperationState.conflict => ConflictFollowUpStatus.conflict,
          OperationState.rejected => ConflictFollowUpStatus.rejected,
        },
      );

  /// Resolución creada desde esta pantalla, según su enlace guardado.
  Future<ConflictFollowUp?> _linkedFollowUp(
    ConflictQueueAccess access,
    ConflictLink? link,
    Map<String, QueuedOperation> byId,
  ) async {
    if (link == null) return null;
    var operationId = link.operationId;
    if (operationId == null) {
      final intent = await access.intent(link.kind, link.intentId);
      switch (intent.status) {
        case ConflictIntentStatus.pending:
        case ConflictIntentStatus.missing:
          // Se decidió, pero la captura nueva nunca llegó a guardarse.
          return null;
        case ConflictIntentStatus.promoted:
          operationId = intent.operationId;
        case ConflictIntentStatus.inDoubt:
        case ConflictIntentStatus.denied:
        case ConflictIntentStatus.unavailable:
          return const ConflictFollowUp(status: ConflictFollowUpStatus.inDoubt);
      }
    }
    if (operationId == null) {
      return const ConflictFollowUp(status: ConflictFollowUpStatus.inDoubt);
    }
    final op = byId[operationId] ?? await access.find(operationId);
    if (op == null) {
      // La cola solo deja salir operaciones confirmadas que tienen su acuse
      // confirmado guardado: si ya no está, fue confirmada.
      return ConflictFollowUp(
        status: ConflictFollowUpStatus.confirmed,
        operationId: operationId,
      );
    }
    return _followUpOf(op.state, op.operationId);
  }

  /// Qué se puede hacer con [record], dado lo que se consultó en [current].
  ConflictOptions optionsFor(ConflictRecord record, ConflictCurrent? current) {
    final context = _context();
    if (context == null ||
        context.access.scope != record.scope ||
        !identical(context.access.token, _token)) {
      return const ConflictOptions(
        block: ConflictBlock.outOfScope,
        canCorrect: false,
      );
    }
    return conflictOptions(
      record: record,
      actor: context.actor,
      current: current,
    );
  }

  /// Consulta el valor vigente del registro de [record].
  ///
  /// Si la persona no tiene la concesión de consulta, no se pregunta nada
  /// al servidor. Si el acceso cambia mientras se consulta, la respuesta no
  /// se entrega.
  Future<ConflictCurrent> loadCurrent(ConflictRecord record) async {
    final context = _context();
    if (context == null || context.access.scope != record.scope) {
      return const ConflictCurrentNotVisible();
    }
    final kind = record.kind;
    final resourceId = record.operation.resourceId;
    final subject = kind?.subject;
    if (kind == null || subject == null || resourceId == null) {
      return const ConflictCurrentNotApplicable();
    }
    final grant = kind.viewGrant;
    if (grant != null && !context.actor.permissions.contains(grant)) {
      return const ConflictCurrentNotVisible();
    }
    final reader = _currentReader;
    if (reader == null) {
      return const ConflictCurrentUnavailable(message: conflictNoServerMessage);
    }
    final result = switch (subject) {
      ConflictSubject.animal => await reader.readAnimal(
        ranchId: record.scope.ranchId,
        animalId: resourceId,
        fields: kind.currentFields,
      ),
    };
    final after = _context();
    if (after == null || !identical(after.access.token, context.access.token)) {
      return const ConflictCurrentNotVisible();
    }
    return result;
  }

  /// Guarda la resolución de ADR-005: la misma captura como operación
  /// nueva, con la versión vigente [current] como base y enlazada a la
  /// captura en conflicto.
  ///
  /// Repetir la llamada, tocar dos veces o cerrar la app a la mitad nunca
  /// crea una segunda operación para el mismo conflicto.
  Future<ConflictResolution> confirmOnCurrentVersion(
    ConflictRecord record,
    ConflictCurrentFound current,
  ) {
    final work = _serial.then((_) => _confirm(record, current));
    _serial = work.then<void>((_) {}, onError: (Object _) {});
    return work;
  }

  Future<ConflictResolution> _confirm(
    ConflictRecord record,
    ConflictCurrentFound current,
  ) async {
    final context = _context();
    if (context == null || context.access.scope != record.scope) {
      return const ConflictResolution(ConflictResolutionStatus.contextChanged);
    }
    final access = context.access;
    final scope = access.scope;
    try {
      // Se decide con lo que hay ahora en la cola, no con lo que mostraba
      // la pantalla.
      final (records, linksReadable) = await _read(context);
      if (!linksReadable) {
        return const ConflictResolution(
          ConflictResolutionStatus.storageUnavailable,
        );
      }
      final fresh = records
          .where((candidate) => candidate.operationId == record.operationId)
          .firstOrNull;
      if (fresh == null) {
        // Ya no está entre los conflictos ni los rechazos de la cola.
        return const ConflictResolution(
          ConflictResolutionStatus.noLongerInConflict,
        );
      }
      final options = conflictOptions(
        record: fresh,
        actor: context.actor,
        current: current,
      );
      if (!options.canConfirmOnCurrentVersion) {
        return switch (options.block) {
          ConflictBlock.alreadyAnswered => ConflictResolution(
            ConflictResolutionStatus.alreadyAnswered,
            operationId: fresh.followUp?.operationId,
          ),
          ConflictBlock.resolutionInDoubt => const ConflictResolution(
            ConflictResolutionStatus.inDoubt,
          ),
          final block => ConflictResolution(
            ConflictResolutionStatus.notAllowed,
            block: block,
          ),
        };
      }

      final op = fresh.operation;
      final capture = OperationCapture(
        ranchId: scope.ranchId,
        deviceId: access.deviceId,
        kind: op.kind,
        // El mismo contenido que la persona capturó y acaba de revisar.
        payload: op.payload,
        resourceId: op.resourceId,
        baseVersion: current.version,
        supersedesOperationId: op.operationId,
        // La fecha del hecho no cambia por resolver después.
        effectiveDate: op.effectiveDate,
        authorizationRef: access.authorizationId,
        // La decisión se toma ahora: se declara la hora del teléfono y lo
        // que no se puede comprobar viaja como `null`, sin inventarlo
        // (DOC-002 §1.6.13: «los campos no comprobables pueden ser null»).
        captureContext: {
          'declared_at': formatInstant(_clock()),
          'server_reference_at': null,
          'monotonic_elapsed_ms': null,
          'boot_context_id': null,
          'time_confidence': null,
        },
      );

      var link = (await _links.read(
        scope.accountId,
        scope.ranchId,
      ))[op.operationId];
      for (var attempt = 0; ; attempt++) {
        if (link == null) {
          final intentId = await access.registerIntent(op.kind);
          link = ConflictLink(
            intentId: intentId,
            kind: op.kind,
            baseVersion: current.version,
            decidedAt: _clock(),
          );
          // Antes de crear la operación: si la app se cierra aquí, la
          // intención guardada es la que se retoma.
          await _links.put(
            scope.accountId,
            scope.ranchId,
            op.operationId,
            link,
          );
        }
        // Una intención retomada usa la versión que se acaba de revisar.
        link = link.copyWith(baseVersion: current.version);
        final write = await access.confirm(op.kind, link.intentId, capture);
        switch (write.status) {
          case ConflictWriteStatus.saved:
            await _rememberOperation(scope, op.operationId, link, write);
            return ConflictResolution(
              ConflictResolutionStatus.saved,
              operationId: write.operationId,
            );
          case ConflictWriteStatus.savedUnverified:
            return const ConflictResolution(
              ConflictResolutionStatus.savedUnverified,
            );
          case ConflictWriteStatus.alreadySaved:
            return const ConflictResolution(
              ConflictResolutionStatus.alreadyAnswered,
            );
          case ConflictWriteStatus.inDoubt:
            return const ConflictResolution(ConflictResolutionStatus.inDoubt);
          case ConflictWriteStatus.denied:
            return const ConflictResolution(
              ConflictResolutionStatus.notAllowed,
              block: ConflictBlock.captureNotAllowedHere,
            );
          case ConflictWriteStatus.busy:
            return const ConflictResolution(ConflictResolutionStatus.busy);
          case ConflictWriteStatus.unavailable:
            return const ConflictResolution(ConflictResolutionStatus.failed);
          case ConflictWriteStatus.intentMissing:
            // La intención guardada ya no existe en la cola, así que no
            // pudo producir ninguna operación: se registra otra, una vez.
            if (attempt > 0) {
              return const ConflictResolution(ConflictResolutionStatus.failed);
            }
            await _links.remove(scope.accountId, scope.ranchId, op.operationId);
            link = null;
        }
      }
    } on LocalAccessDenied {
      return _context() == null ||
              !identical(_context()?.access.token, access.token)
          ? const ConflictResolution(ConflictResolutionStatus.contextChanged)
          : const ConflictResolution(
              ConflictResolutionStatus.notAllowed,
              block: ConflictBlock.captureNotAllowedHere,
            );
    } on ConflictLinksUnavailable {
      return const ConflictResolution(
        ConflictResolutionStatus.storageUnavailable,
      );
    } on LocalWriteDeliveryFailure {
      // Solo el registro de la intención escribe fuera del coordinador: si
      // su guardado queda incierto no existe ninguna operación nueva.
      return const ConflictResolution(ConflictResolutionStatus.failed);
    } on Exception {
      return const ConflictResolution(ConflictResolutionStatus.failed);
    } finally {
      await refresh();
    }
  }

  /// Anota en el enlace la operación que resultó. Si no se puede, no pasa
  /// nada: la intención guardada la vuelve a encontrar.
  Future<void> _rememberOperation(
    ConflictScopeKey scope,
    String conflictOperationId,
    ConflictLink link,
    ConflictWrite write,
  ) async {
    final operationId = write.operationId;
    if (operationId == null) return;
    try {
      await _links.put(
        scope.accountId,
        scope.ranchId,
        conflictOperationId,
        link.copyWith(operationId: operationId),
      );
    } on ConflictLinksUnavailable {
      // El enlace anterior sigue siendo válido.
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _queue.changes.removeListener(_contextChanged);
    _actorChanges.removeListener(_contextChanged);
    super.dispose();
  }
}
