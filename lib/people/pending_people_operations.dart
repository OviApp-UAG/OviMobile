/// Acciones sobre personas cuyo resultado todavía no se conoce (ADR-005).
///
/// Invitar, cancelar, reenviar, cambiar permisos, retirar, aceptar y
/// rechazar son escrituras en línea con `operation_id`. Si la respuesta se
/// pierde, la acción no puede repetirse con un identificador nuevo ni darse
/// por no hecha: se conserva aquí, fuera de la pantalla y por cuenta, con su
/// contenido congelado.
///
/// La intención se guarda en el teléfono **antes** de enviarla
/// ([PendingIntentStore], almacén seguro del sistema) y solo se retira con un
/// resultado final: sobrevive a salir de la pantalla, a cerrar sesión y a que
/// el proceso termine.
///
/// Una acción en duda nunca se reenvía sin consultar antes su acuse (ADR-005,
/// «Reintentos»): si el acuse existe se aplica su estado; solo si el servidor
/// confirma que no existe (404) se reenvía la misma operación; si la consulta
/// falla, la acción se conserva y se espera.
///
/// Nada de esto es una cola offline: sin conexión la acción no se «guarda
/// para después» (REGLAS_DE_NEGOCIO 4.1). Solo se conserva lo que ya salió
/// del teléfono y quedó sin respuesta.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../api/api_result.dart';
import '../api/contract_reader.dart' show isOperationId;
import '../api/operation_receipts.dart';
import '../api/user_messages.dart';
import '../storage/pending_intent_store.dart';
import 'people_service.dart';

/// Acción enviada sin resultado final.
final class PendingPeopleOperation {
  const PendingPeopleOperation({
    required this.operation,
    required this.firstSentAt,
    this.inDoubt = false,
  });

  /// Identificador y contenido, tal como se enviaron la primera vez.
  final PeopleOperation operation;

  /// Momento en que empezó el primer envío.
  final DateTime firstSentAt;

  /// `true` desde que algún envío tuvo un resultado desconocido, o desde que
  /// la acción se recuperó tras un cierre de la aplicación con un envío sin
  /// respuesta: el servidor pudo haberla aplicado.
  final bool inDoubt;

  PendingPeopleOperation _markedInDoubt() => inDoubt
      ? this
      : PendingPeopleOperation(
          operation: operation,
          firstSentAt: firstSentAt,
          inDoubt: true,
        );
}

/// Estado de la lectura de las acciones guardadas de una cuenta.
enum PeopleRestoreState {
  /// Todavía no se sabe si la cuenta tiene acciones guardadas.
  loading,

  /// Ya se leyó.
  ready,

  /// No se pudo leer. Mientras no se sepa, la cuenta no puede iniciar otra
  /// acción: podría existir una en duda sobre el mismo destino.
  failed,
}

/// Qué hacer con la acción tras un paso de envío o de consulta.
enum _Effect { settle, keep, keepInDoubt }

typedef _Step = ({PeopleWriteResult result, _Effect? effect});

/// Acción en duda que quedó resuelta por su acuse al volver a la aplicación,
/// con el resultado que el acuse registró (aplicada, rechazada o en
/// conflicto).
typedef SettledOnReturn = ({
  PeopleOperation operation,
  PeopleWriteResult result,
});

/// Guarda, por cuenta, las acciones sobre personas sin resultado conocido,
/// consulta su acuse y envía sus reintentos.
///
/// - Por cuenta se envía o consulta una sola acción a la vez (ADR-005:
///   «entrega de una operación a la vez por cuenta/dispositivo»).
/// - Mientras una acción sobre un destino (una invitación, un vínculo o un
///   teléfono por invitar) no tenga resultado, no se inicia otra sobre ese
///   destino: solo [resolve], con el mismo identificador y contenido.
/// - Las acciones de una cuenta nunca se exponen a otra. Al cerrar sesión se
///   conservan asociadas a su cuenta.
///
/// Sin [PendingIntentStore] (pruebas de pantallas) viven solo en memoria; la
/// aplicación siempre proporciona uno.
class PendingPeopleOperations extends ChangeNotifier {
  PendingPeopleOperations({this._store, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  /// Tipo de intención en [PendingIntentStore].
  static const String intentKind = 'people_ops';

  /// Versión del formato guardado.
  static const int _formatVersion = 1;

  final PendingIntentStore? _store;
  final DateTime Function() _now;

  /// Por cuenta y por destino, en el orden en que se iniciaron.
  final Map<String, Map<String, PendingPeopleOperation>> _pending = {};

  /// Destino con envío o consulta en curso, por cuenta.
  final Map<String, String> _inFlight = {};
  final Map<String, PeopleRestoreState> _restored = {};
  final Map<String, Future<void>> _restoring = {};

  /// Destinos cuya acción en duda se recuperó del teléfono y todavía no se
  /// ha consultado en este proceso, por cuenta.
  final Map<String, Set<String>> _returnChecks = {};
  bool _disposed = false;

  /// Acciones sin resultado de [accountId], en el orden en que se iniciaron.
  ///
  /// Con [ranchId] solo las de ese rancho; con [accountScoped] solo las del
  /// área de cuenta (aceptar y rechazar). Solo es definitivo cuando
  /// [restoreStateFor] es [PeopleRestoreState.ready].
  List<PendingPeopleOperation> pendingFor(
    String accountId, {
    String? ranchId,
    bool accountScoped = false,
  }) => [
    for (final pending
        in _pending[accountId]?.values ?? const <PendingPeopleOperation>[])
      if (accountScoped
          ? pending.operation.isAccountScoped
          : ranchId == null ||
                (!pending.operation.isAccountScoped &&
                    pending.operation.ranchId == ranchId))
        pending,
  ];

  /// Acción sin resultado sobre [targetKey], o `null`.
  PendingPeopleOperation? pendingOn(String accountId, String targetKey) =>
      _pending[accountId]?[targetKey];

  /// La cuenta tiene un envío o una consulta en curso.
  bool isBusy(String accountId) => _inFlight.containsKey(accountId);

  /// Destino con envío o consulta en curso de [accountId], o `null`.
  String? inFlightTarget(String accountId) => _inFlight[accountId];

  /// Indica si ya se leyeron las acciones guardadas de [accountId].
  PeopleRestoreState restoreStateFor(String accountId) => _store == null
      ? PeopleRestoreState.ready
      : (_restored[accountId] ?? PeopleRestoreState.loading);

  /// La cuenta puede iniciar una acción nueva sobre [targetKey].
  bool canStart(String accountId, String targetKey) =>
      restoreStateFor(accountId) == PeopleRestoreState.ready &&
      !isBusy(accountId) &&
      pendingOn(accountId, targetKey) == null;

  /// Lee del teléfono las acciones guardadas de [accountId].
  ///
  /// No hace nada si ya se leyeron; tras un fallo, vuelve a intentarlo.
  Future<void> restore(String accountId) {
    final store = _store;
    if (store == null || _restored[accountId] == PeopleRestoreState.ready) {
      return Future<void>.value();
    }
    return _restoring[accountId] ??= _readStored(store, accountId).whenComplete(
      () {
        _restoring.remove(accountId);
      },
    );
  }

  Future<void> _readStored(PendingIntentStore store, String accountId) async {
    if (_restored[accountId] == PeopleRestoreState.failed) {
      _restored[accountId] = PeopleRestoreState.loading;
      _notify();
    }
    var state = PeopleRestoreState.failed;
    try {
      final text = await store.read(_entry(accountId));
      if (text == null) {
        state = PeopleRestoreState.ready;
      } else {
        // Una entrada ilegible no se borra ni se ignora: podría contener una
        // acción en duda. La lectura queda fallida.
        final stored = _decode(text, accountId);
        if (stored != null) {
          final byTarget = _pending.putIfAbsent(accountId, () => {});
          for (final pending in stored) {
            byTarget.putIfAbsent(pending.operation.targetKey, () => pending);
            if (pending.inDoubt) {
              _returnChecks
                  .putIfAbsent(accountId, () => {})
                  .add(pending.operation.targetKey);
            }
          }
          state = PeopleRestoreState.ready;
        }
      }
    } on Exception {
      state = PeopleRestoreState.failed;
    }
    _restored[accountId] = state;
    _notify();
  }

  /// Acciones de [accountId] sobre ranchos distintos de [ranchId] que siguen
  /// sin resultado. Solo se informa cuántas son: sus datos (un teléfono, un
  /// perfil) pertenecen a otro rancho y no se muestran fuera de él
  /// (RNF-02).
  int pendingElsewhere(String accountId, {String? ranchId}) => [
    for (final pending
        in _pending[accountId]?.values ?? const <PendingPeopleOperation>[])
      if (!_inScope(pending, ranchId)) pending,
  ].length;

  /// La acción es del área de cuenta o del rancho [ranchId].
  static bool _inScope(PendingPeopleOperation pending, String? ranchId) =>
      pending.operation.isAccountScoped ||
      (ranchId != null && pending.operation.ranchId == ranchId);

  /// Destinos recuperados del teléfono que todavía no se consultan y que
  /// corresponden al área de cuenta o al rancho [ranchId].
  List<String> _returnTargets(String accountId, String? ranchId) => [
    for (final targetKey in _returnChecks[accountId] ?? const <String>{})
      if (pendingOn(accountId, targetKey) case final pending?
          when pending.inDoubt && _inScope(pending, ranchId))
        targetKey,
  ];

  /// [accountId] volvió con acciones en duda guardadas, del área de cuenta o
  /// del rancho [ranchId], cuyo acuse todavía no se consulta en este proceso
  /// (ver [checkOnReturn]).
  bool awaitsReturnCheck(String accountId, {String? ranchId}) =>
      !isBusy(accountId) && _returnTargets(accountId, ranchId).isNotEmpty;

  /// Al volver con acciones en duda guardadas, consulta el acuse de cada una
  /// una vez, sin que la persona lo pida (ADR-005: «se consulta primero el
  /// acuse. Si existe se aplica su estado»).
  ///
  /// Solo consulta: nunca envía ni reenvía. Si el acuse existe se aplica su
  /// estado, sea confirmación, rechazo o conflicto: la acción termina y se
  /// devuelve con ese resultado. Las demás (sin acuse, acuse en revisión o
  /// consulta fallida) quedan en duda tal como estaban, para que la persona
  /// las retome con [resolve].
  ///
  /// Solo consulta las del área de cuenta y las del rancho [ranchId] (el
  /// rancho activo): las de otros ranchos esperan a que ese rancho esté
  /// activo, porque su resultado no se muestra fuera de él.
  Future<List<SettledOnReturn>> checkOnReturn(
    PeopleService service, {
    required String accountId,
    String? ranchId,
  }) async {
    final settled = <SettledOnReturn>[];
    while (!_disposed && !isBusy(accountId)) {
      final targets = _returnTargets(accountId, ranchId);
      if (targets.isEmpty) break;
      final targetKey = targets.first;
      _returnChecks[accountId]!.remove(targetKey);
      final pending = pendingOn(accountId, targetKey)!;
      final result = await _start(accountId, pending, () async {
        final lookup = await _lookup(service, pending);
        return switch (lookup) {
          ReceiptFound() => _applyReceipt(lookup),
          ReceiptLookupFailed() => _lookupFailed(lookup),
          ReceiptAbsent() => (result: _notResolved, effect: _Effect.keep),
        };
      });
      if (!_disposed && pendingOn(accountId, targetKey) == null) {
        settled.add((operation: pending.operation, result: result));
      }
    }
    return settled;
  }

  /// Envía [operation] en nombre de [accountId].
  ///
  /// Lanza [StateError] si [canStart] es `false` para su destino. Antes de
  /// enviar guarda la intención en el teléfono; si no se puede guardar, no
  /// envía nada y responde [PeopleFailureKind.notSent].
  Future<PeopleWriteResult> submit(
    PeopleService service, {
    required String accountId,
    required PeopleOperation operation,
  }) {
    if (!isOperationId(operation.operationId)) {
      throw ArgumentError.value(
        operation.operationId,
        'operationId',
        'Debe ser un UUID versión 4.',
      );
    }
    final targetKey = operation.targetKey;
    if (!canStart(accountId, targetKey)) {
      throw StateError(
        'La cuenta tiene una acción en curso o sin resultado sobre este '
        'destino.',
      );
    }
    final pending = PendingPeopleOperation(
      operation: operation,
      firstSentAt: _now(),
    );
    // Se registra antes de enviar: si la respuesta se pierde, la acción ya
    // existe fuera de la pantalla.
    _pending.putIfAbsent(accountId, () => {})[targetKey] = pending;
    return _start(
      accountId,
      pending,
      // Si no se pudo guardar, nunca salió del teléfono: no queda nada que
      // conservar.
      () => _saveAndPost(service, accountId, pending, unsaved: _Effect.settle),
    );
  }

  /// Retoma la acción sin resultado sobre [targetKey]. Lanza [StateError] si
  /// no hay ninguna o si la cuenta tiene un envío o una consulta en curso.
  ///
  /// Consulta primero su acuse. Si existe, aplica su estado y no envía nada;
  /// si el servidor confirma que no existe (404), reenvía la misma operación,
  /// con el mismo identificador y contenido; si la consulta falla, conserva
  /// la acción y no envía nada.
  Future<PeopleWriteResult> resolve(
    PeopleService service, {
    required String accountId,
    required String targetKey,
  }) {
    final pending = pendingOn(accountId, targetKey);
    if (pending == null || isBusy(accountId)) {
      throw StateError('No hay una acción que retomar sobre este destino.');
    }
    _returnChecks[accountId]?.remove(targetKey);
    return _start(accountId, pending, () async {
      final lookup = await _lookup(service, pending);
      switch (lookup) {
        case ReceiptFound():
          return _applyReceipt(lookup);
        case ReceiptAbsent():
          // El servidor no tiene resultado: se reenvía la misma operación.
          // Un envío anterior que siguiera en curso queda cubierto por la
          // unicidad central del identificador.
          return _saveAndPost(
            service,
            accountId,
            pending,
            unsaved: _Effect.keep,
          );
        case ReceiptLookupFailed():
          return _lookupFailed(lookup);
      }
    });
  }

  /// Guarda la intención como en duda y la envía.
  ///
  /// Tras [dispose] no guarda ni envía: este registro ya no es el de la
  /// aplicación, y escribir su vista de lo pendiente pisaría lo que haya
  /// guardado el registro nuevo. La intención sigue en el teléfono tal como
  /// estaba y, al volver, se consulta su acuse.
  Future<_Step> _saveAndPost(
    PeopleService service,
    String accountId,
    PendingPeopleOperation pending, {
    required _Effect unsaved,
  }) async {
    if (_disposed) {
      return (result: _abandoned, effect: _Effect.keep);
    }
    if (!await _save(accountId, assumeInDoubt: pending.operation.targetKey)) {
      return (result: _notSaved, effect: unsaved);
    }
    if (_disposed) {
      return (result: _abandoned, effect: _Effect.keep);
    }
    return _post(service, pending);
  }

  Future<PeopleWriteResult> _start(
    String accountId,
    PendingPeopleOperation pending,
    Future<_Step> Function() work,
  ) {
    _inFlight[accountId] = pending.operation.targetKey;
    final future = _run(accountId, pending, work);
    _notify();
    return future;
  }

  Future<PeopleWriteResult> _run(
    String accountId,
    PendingPeopleOperation pending,
    Future<_Step> Function() work,
  ) async {
    // Si el servicio lanza (no debería), no se sabe qué pasó: se trata como
    // resultado desconocido.
    _Step step = _unexpectedFailure;
    try {
      step = await work();
    } on Exception {
      step = _unexpectedFailure;
    } finally {
      // Siempre: la acción nunca se queda «enviando» para siempre y conserva
      // su identificador y contenido.
      final changed = _record(accountId, pending, step);
      try {
        // Lo guardado se pone al día antes de liberar la cuenta.
        if (changed && !_disposed) {
          await _save(accountId);
        }
      } finally {
        _inFlight.remove(accountId);
        _notify();
      }
    }
    return step.result;
  }

  Future<_Step> _post(
    PeopleService service,
    PendingPeopleOperation pending,
  ) async => (result: await service.send(pending.operation), effect: null);

  /// Consulta el acuse. Si el servicio lanza (no debería), cuenta como
  /// consulta fallida: no se sabe si el acuse existe y no se reenvía.
  static Future<ReceiptLookupResult> _lookup(
    PeopleService service,
    PendingPeopleOperation pending,
  ) async {
    try {
      return await service.lookupReceipt(pending.operation.operationId);
    } on Exception {
      return const ReceiptLookupFailed(
        problem: ReceiptLookupProblem.unexpected,
        message: UserMessage(
          title: 'Ocurrió un problema al consultar el resultado.',
          action: 'Intenta de nuevo.',
        ),
      );
    }
  }

  /// La consulta falló: la acción se conserva y no se envía nada.
  static _Step _lookupFailed(ReceiptLookupFailed lookup) => (
    result: PeopleWriteFailed(
      message: lookup.message,
      kind: PeopleFailureKind.resultUnavailable,
      supportReference: lookup.supportReference,
    ),
    effect: _Effect.keep,
  );

  /// Aplica el estado del acuse. No envía nada.
  static _Step _applyReceipt(ReceiptFound found) {
    final error = found.error;
    switch (found.receipt.status) {
      case ApiReceiptStatus.confirmed || ApiReceiptStatus.evidencePending:
        // El acuse no trae el recurso: se sabe que se aplicó y las listas se
        // vuelven a consultar.
        return (
          result: const PeopleWriteApplied(confirmedByReceipt: true),
          effect: _Effect.settle,
        );
      case ApiReceiptStatus.rejected:
        if (error != null && error.code == 'VALIDATION_ERROR') {
          return (
            result: peopleRejectedFrom(
              message: error.message,
              details: error.details,
            ),
            effect: _Effect.settle,
          );
        }
        return (
          result: PeopleWriteFailed(
            message: error == null
                ? _rejectedWithoutDetail
                : describeErrorCode(error.code),
            kind: PeopleFailureKind.settledByReceipt,
            durable: true,
          ),
          effect: _Effect.settle,
        );
      case ApiReceiptStatus.conflict:
        return (
          result: PeopleWriteFailed(
            message: error != null && error.code == 'IDEMPOTENCY_CONFLICT'
                ? describeErrorCode(error.code)
                : _conflictReceipt,
            kind: PeopleFailureKind.settledByReceipt,
            durable: true,
          ),
          effect: _Effect.settle,
        );
      case ApiReceiptStatus.underReview:
        return (
          result: const PeopleWriteFailed(
            message: _underReview,
            kind: PeopleFailureKind.underReview,
          ),
          effect: _Effect.keep,
        );
    }
  }

  /// Aplica [step] a [pending], si sigue siendo la acción registrada para su
  /// destino. Devuelve `true` si cambió lo que debe quedar guardado.
  bool _record(String accountId, PendingPeopleOperation pending, _Step step) {
    final targetKey = pending.operation.targetKey;
    final current = _pending[accountId]?[targetKey];
    if (current == null ||
        current.operation.operationId != pending.operation.operationId) {
      return false;
    }
    final effect =
        step.effect ?? _effectOf(step.result, wasInDoubt: current.inDoubt);
    switch (effect) {
      case _Effect.settle:
        _pending[accountId]!.remove(targetKey);
        return true;
      case _Effect.keepInDoubt:
        _pending[accountId]![targetKey] = current._markedInDoubt();
        return true;
      case _Effect.keep:
        // Solo se conserva una acción que ya estaba en duda (ver
        // [_effectOf]), y lo guardado ya lo dice desde antes del envío.
        return false;
    }
  }

  /// Qué hace con la acción la respuesta de un envío. [wasInDoubt] dice si
  /// algún envío anterior tuvo un resultado desconocido.
  ///
  /// | Respuesta | Nunca en duda | Ya en duda |
  /// |---|---|---|
  /// | 200/201 | termina | termina |
  /// | 400 `VALIDATION_ERROR` | termina | termina |
  /// | 409 (estado, versión o idempotencia) y otros 4xx | termina | termina |
  /// | 403, 404 con el acuse de la operación | termina | termina |
  /// | 403, 404 sin acuse | termina | se conserva en duda |
  /// | 401, 429 | termina (no se procesó) | se conserva en duda |
  /// | 5xx, transporte, tiempo agotado, fuera de contrato | queda en duda | se conserva |
  ///
  /// - Un envío que nunca estuvo en duda y recibe un rechazo, o un 401 o
  ///   429, termina: el servidor dijo que no lo aplicó. No se conserva para
  ///   enviarlo después, porque estas acciones no se encolan
  ///   (REGLAS_DE_NEGOCIO 4.1: «se realiza expresamente en línea»); la
  ///   persona lo intenta de nuevo, con conexión y acceso vigentes, como una
  ///   acción nueva. La renovación única de acceso de ADR-004 depende del
  ///   inicio de sesión real, que todavía no existe.
  /// - 401 o 429 sobre una acción en duda no dice nada del primer envío: la
  ///   acción sigue en duda.
  /// - Sobre una acción en duda, un 409 o un 400 son la evaluación de esta
  ///   misma operación: con el identificador ya registrado el servidor
  ///   habría devuelto su resultado guardado (ADR-005, «Reglas de
  ///   idempotencia»), así que no la aplicó.
  /// - Un 403 o 404 sin acuse solo dice que hoy la cuenta no puede usar la
  ///   ruta: «la ausencia de acuse no se presenta como resultado de
  ///   negocio» (ADR-005). El primer envío pudo aplicarse antes; la acción
  ///   sigue en duda.
  static _Effect _effectOf(
    PeopleWriteResult result, {
    required bool wasInDoubt,
  }) => switch (result) {
    PeopleWriteApplied() || PeopleWriteRejected() => _Effect.settle,
    PeopleWriteFailed(:final kind, :final durable) => switch (kind) {
      PeopleFailureKind.outcomeUnknown => _Effect.keepInDoubt,
      PeopleFailureKind.notProcessed =>
        wasInDoubt ? _Effect.keep : _Effect.settle,
      PeopleFailureKind.denied || PeopleFailureKind.notFound =>
        wasInDoubt && !durable ? _Effect.keep : _Effect.settle,
      PeopleFailureKind.stateConflict ||
      PeopleFailureKind.versionConflict ||
      PeopleFailureKind.idempotencyConflict ||
      PeopleFailureKind.otherRejection ||
      PeopleFailureKind.settledByReceipt => _Effect.settle,
      PeopleFailureKind.notSent => wasInDoubt ? _Effect.keep : _Effect.settle,
      PeopleFailureKind.resultUnavailable ||
      PeopleFailureKind.underReview => _Effect.keep,
    },
  };

  /// Guarda en el teléfono las acciones sin resultado de [accountId].
  ///
  /// [assumeInDoubt] es el destino que está por enviarse: se guarda como en
  /// duda aunque todavía no lo esté, para que un cierre de la aplicación sin
  /// respuesta lleve a consultar su acuse al volver. Devuelve `false` si no
  /// se pudo guardar.
  Future<bool> _save(String accountId, {String? assumeInDoubt}) async {
    final store = _store;
    if (store == null) {
      return true;
    }
    if (_disposed) {
      return false;
    }
    final pending = _pending[accountId]?.values ?? const [];
    try {
      if (pending.isEmpty) {
        await store.delete(_entry(accountId));
      } else {
        await store.write(
          _entry(accountId),
          jsonEncode({
            'v': _formatVersion,
            'account_id': accountId,
            'operations': [
              for (final item in pending)
                {
                  ...item.operation.toStorage(),
                  'first_sent_at': item.firstSentAt.toUtc().toIso8601String(),
                  'in_doubt':
                      item.inDoubt || item.operation.targetKey == assumeInDoubt,
                },
            ],
          }),
        );
      }
      return true;
    } on Exception {
      return false;
    }
  }

  /// Lee lo guardado por [_save]. Devuelve `null` si no tiene esa forma o
  /// es de otra cuenta.
  static List<PendingPeopleOperation>? _decode(String text, String accountId) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (json is! Map<String, Object?> ||
        json['v'] != _formatVersion ||
        json['account_id'] != accountId) {
      return null;
    }
    final operations = json['operations'];
    if (operations is! List<Object?>) {
      return null;
    }
    final result = <PendingPeopleOperation>[];
    for (final item in operations) {
      final operation = PeopleOperation.fromStorage(item);
      final raw = item is Map<String, Object?> ? item : const {};
      final firstSentAt = raw['first_sent_at'];
      final inDoubt = raw['in_doubt'];
      final sentAt = firstSentAt is String
          ? DateTime.tryParse(firstSentAt)
          : null;
      if (operation == null ||
          !isOperationId(operation.operationId) ||
          sentAt == null ||
          inDoubt is! bool) {
        return null;
      }
      result.add(
        PendingPeopleOperation(
          operation: operation,
          firstSentAt: sentAt,
          inDoubt: inDoubt,
        ),
      );
    }
    return result;
  }

  static String _entry(String accountId) =>
      pendingIntentEntry(kind: intentKind, accountId: accountId);

  static const _Step _unexpectedFailure = (
    result: PeopleWriteFailed(
      message: UserMessage(
        title: 'Ocurrió un problema al enviar la solicitud.',
        action: 'Consulta el resultado antes de intentar de nuevo.',
      ),
      kind: PeopleFailureKind.outcomeUnknown,
    ),
    effect: null,
  );

  static const PeopleWriteFailed _notSaved = PeopleWriteFailed(
    message: UserMessage(
      title: 'No se pudo preparar la acción en este teléfono.',
      action:
          'No se envió nada al servidor. Intenta de nuevo; si continúa, '
          'reinicia el teléfono o avisa a soporte.',
    ),
    kind: PeopleFailureKind.notSent,
  );

  static const PeopleWriteFailed _abandoned = PeopleWriteFailed(
    message: UserMessage(
      title: 'La aplicación se cerró antes de enviar la acción.',
      action: 'Al volver se consulta su resultado antes de enviarla.',
    ),
    kind: PeopleFailureKind.notSent,
  );

  static const PeopleWriteFailed _notResolved = PeopleWriteFailed(
    message: UserMessage(
      title: 'El servidor todavía no confirma que la acción se haya aplicado.',
      action: 'No se envió nada de nuevo.',
    ),
    kind: PeopleFailureKind.resultUnavailable,
  );

  static const UserMessage _rejectedWithoutDetail = UserMessage(
    title: 'El servidor registró la acción como rechazada.',
    action: 'No se aplicó. Actualiza la lista para ver cómo quedó.',
  );

  static const UserMessage _conflictReceipt = UserMessage(
    title: 'El servidor registró la acción con un conflicto y no la aplicó.',
    action:
        'Actualiza la lista para ver cómo quedó antes de intentar de nuevo.',
  );

  static const UserMessage _underReview = UserMessage(
    title: 'El servidor ya recibió la acción y la tiene en revisión.',
    action: 'No se envió de nuevo. Consulta el resultado más tarde.',
  );

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Expone [PendingPeopleOperations] a los widgets descendientes.
class PendingPeopleOperationsScope
    extends InheritedNotifier<PendingPeopleOperations> {
  const PendingPeopleOperationsScope({
    super.key,
    required PendingPeopleOperations operations,
    required super.child,
  }) : super(notifier: operations);

  /// Acciones sin resultado, o `null` si no hay un ámbito en el árbol.
  static PendingPeopleOperations? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PendingPeopleOperationsScope>()
      ?.notifier;
}

/// Expone el [PeopleService] disponible a los widgets descendientes.
///
/// [service] es `null` cuando la aplicación no puede consultar personas (por
/// ejemplo, sin servidor configurado); entonces la interfaz no ofrece
/// «Personas».
class PeopleServiceScope extends InheritedWidget {
  const PeopleServiceScope({
    super.key,
    required this.service,
    required super.child,
  });

  final PeopleService? service;

  static PeopleService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PeopleServiceScope>()?.service;

  @override
  bool updateShouldNotify(PeopleServiceScope oldWidget) =>
      !identical(service, oldWidget.service);
}
