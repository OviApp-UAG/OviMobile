/// Altas de rancho cuyo resultado todavía no se conoce (ADR-005).
///
/// «Al empezar el envío se congela el contenido: un reintento conserva
/// identificador y datos.» El alta en duda no puede vivir dentro del
/// formulario: si la persona sale y vuelve a capturar lo mismo, un
/// `operation_id` nuevo permitiría que el servidor creara dos ranchos. Por eso
/// se guarda aquí, fuera del formulario y por cuenta.
///
/// La intención se guarda en el teléfono **antes** de enviarla
/// ([PendingIntentStore], almacén seguro del sistema) y solo se retira con un
/// resultado final: sobrevive a salir del formulario, a cerrar sesión y a que
/// el proceso de la aplicación termine. Al volver, [restore] la recupera con
/// el mismo identificador y el mismo contenido.
///
/// Un alta en duda nunca se reenvía sin consultar antes su acuse (ADR-005,
/// «Reintentos»): si el acuse existe se aplica su estado; solo si el servidor
/// confirma que no existe (404) se reenvía la misma operación; si la consulta
/// falla, el alta se conserva y se espera.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../api/api_result.dart';
import '../api/contract_reader.dart' show isOperationId;
import '../api/operation_id.dart';
import '../api/operation_receipts.dart';
import '../api/user_messages.dart';
import '../storage/pending_intent_store.dart';
import 'ranch_models.dart';
import 'ranch_service.dart';

/// Alta de rancho enviada sin resultado final: su identificador, el
/// contenido congelado, el instante del primer envío y si su resultado está
/// en duda.
final class PendingRanchCreation {
  const PendingRanchCreation({
    required this.operationId,
    required this.draft,
    required this.firstSentAt,
    this.inDoubt = false,
  });

  /// Identificador de la intención. Todo reintento lo conserva.
  final String operationId;

  /// Contenido tal como se envió la primera vez. No cambia.
  final RanchDraft draft;

  /// Momento en que empezó el primer envío.
  final DateTime firstSentAt;

  /// `true` desde que algún envío de esta alta tuvo un resultado
  /// desconocido ([RanchCreationFailureKind.outcomeUnknown]) o desde que el
  /// alta se recuperó tras un cierre de la aplicación con un envío sin
  /// respuesta: el servidor pudo haber creado el rancho. La marca no se
  /// borra mientras el alta exista; solo desaparece con ella, al conocerse
  /// el resultado final.
  ///
  /// `false` mientras todos sus envíos hayan recibido respuestas que dicen
  /// que el servidor no la procesó (401 o 429).
  final bool inDoubt;

  /// La misma alta, marcada como en duda.
  PendingRanchCreation _markedInDoubt() => inDoubt
      ? this
      : PendingRanchCreation(
          operationId: operationId,
          draft: draft,
          firstSentAt: firstSentAt,
          inDoubt: true,
        );
}

/// Estado de la lectura del alta guardada de una cuenta.
enum PendingRestoreState {
  /// Todavía no se sabe si la cuenta tiene un alta guardada.
  loading,

  /// Ya se leyó: [PendingRanchCreations.pendingFor] dice lo que hay.
  ready,

  /// No se pudo leer. Mientras no se sepa, la cuenta no puede empezar otra
  /// alta: podría existir una en duda y crearse el rancho dos veces.
  failed,
}

/// Qué hacer con el alta tras un paso de envío o de consulta.
enum _Effect { settle, keep, keepInDoubt }

typedef _Step = ({RanchCreationResult result, _Effect? effect});

/// Guarda, por cuenta, a lo sumo un alta de rancho sin resultado conocido,
/// consulta su acuse y envía sus reintentos.
///
/// - El alta se guarda en el teléfono y se registra antes de enviar, y solo
///   se retira con un resultado final: creado (201 o acuse confirmado),
///   rechazo de validación (400), conflicto de idempotencia (409), un acuse
///   con rechazo o conflicto o, si nunca estuvo en duda, otro rechazo
///   conocido (ver [_effectOf]). 401 y 429 la conservan siempre.
/// - Mientras exista, no se puede iniciar otra alta en esa cuenta: solo
///   [retry], con el mismo identificador y el mismo contenido.
/// - [retry] de un alta en duda consulta primero su acuse y solo reenvía si
///   el servidor confirma que no existe.
/// - El alta de una cuenta nunca se expone a otra. Al cerrar sesión se
///   conserva asociada a su cuenta y reaparece solo si esa cuenta vuelve.
/// - El resultado de un envío actualiza el alta de la cuenta que lo hizo,
///   aunque mientras tanto la sesión haya cambiado de cuenta.
///
/// Sin [PendingIntentStore] (pruebas de pantallas) las altas viven solo en
/// memoria; la aplicación siempre proporciona uno.
class PendingRanchCreations extends ChangeNotifier {
  PendingRanchCreations({
    this._store,
    DateTime Function()? now,
    this.rememberMembership,
  }) : _now = now ?? DateTime.now;

  /// Tipo de intención en [PendingIntentStore].
  static const String intentKind = 'ranch_create';

  /// Versión del formato guardado.
  static const int _formatVersion = 1;

  final PendingIntentStore? _store;
  final Future<void> Function(String accountId, String ranchId)?
  rememberMembership;
  final DateTime Function() _now;
  final Map<String, PendingRanchCreation> _pending = {};
  final Map<String, Future<RanchCreationResult>> _inFlight = {};
  final Map<String, PendingRestoreState> _restored = {};
  final Map<String, Future<void>> _restoring = {};

  /// Cuentas cuya alta en duda se recuperó del teléfono y todavía no se ha
  /// consultado en este proceso.
  final Set<String> _returnChecks = {};
  bool _disposed = false;

  /// Alta sin resultado conocido de la cuenta [accountId], o `null`.
  ///
  /// Solo es definitivo cuando [restoreStateFor] es
  /// [PendingRestoreState.ready].
  PendingRanchCreation? pendingFor(String accountId) => _pending[accountId];

  /// Envío o consulta en curso de la cuenta [accountId], o `null`.
  Future<RanchCreationResult>? inFlightFor(String accountId) =>
      _inFlight[accountId];

  /// Indica si ya se leyó el alta guardada de [accountId].
  PendingRestoreState restoreStateFor(String accountId) => _store == null
      ? PendingRestoreState.ready
      : (_restored[accountId] ?? PendingRestoreState.loading);

  /// Lee del teléfono el alta guardada de [accountId], si la hay.
  ///
  /// Se llama al tener sesión de esa cuenta. No hace nada si ya se leyó;
  /// tras un fallo, vuelve a intentarlo. Un alta recuperada conserva su
  /// identificador y su contenido; si se guardó con un envío sin respuesta,
  /// vuelve en duda.
  Future<void> restore(String accountId) {
    final store = _store;
    if (store == null || _restored[accountId] == PendingRestoreState.ready) {
      return Future<void>.value();
    }
    return _restoring[accountId] ??= _readStored(store, accountId).whenComplete(
      () {
        _restoring.remove(accountId);
      },
    );
  }

  Future<void> _readStored(PendingIntentStore store, String accountId) async {
    if (_restored[accountId] == PendingRestoreState.failed) {
      _restored[accountId] = PendingRestoreState.loading;
      _notify();
    }
    var state = PendingRestoreState.failed;
    try {
      final text = await store.read(_entry(accountId));
      if (text == null) {
        state = PendingRestoreState.ready;
      } else {
        // Una entrada ilegible no se borra ni se ignora: podría ser un alta
        // en duda. La lectura queda fallida y no se permite otra alta.
        final stored = _decode(text, accountId);
        if (stored != null) {
          _pending[accountId] = stored;
          if (stored.inDoubt) {
            _returnChecks.add(accountId);
          }
          state = PendingRestoreState.ready;
        }
      }
    } on Exception {
      state = PendingRestoreState.failed;
    }
    _restored[accountId] = state;
    _notify();
  }

  /// Indica si [accountId] volvió con un alta en duda guardada cuyo acuse
  /// todavía no se consulta en este proceso (ver [checkOnReturn]).
  bool awaitsReturnCheck(String accountId) =>
      _returnChecks.contains(accountId) &&
      !_inFlight.containsKey(accountId) &&
      (_pending[accountId]?.inDoubt ?? false);

  /// Al volver con un alta en duda guardada, consulta su acuse una vez, sin
  /// que la persona lo pida (ADR-005: «se consulta primero el acuse. Si
  /// existe se aplica su estado»).
  ///
  /// Solo consulta: nunca envía ni reenvía. Si el acuse confirma el rancho,
  /// lo aplica, termina el alta y lo devuelve. En cualquier otro caso (sin
  /// acuse, acuse rechazado, en conflicto o en revisión, o consulta fallida)
  /// devuelve `null` y deja el alta en duda tal como estaba: retomarla con
  /// [retry] vuelve a consultar y resuelve cada caso donde la persona puede
  /// verlo y corregirlo.
  ///
  /// No hace nada si [awaitsReturnCheck] es `false`. Devuelve `null` si este
  /// registro se desechó mientras se consultaba.
  Future<RanchCreated?> checkOnReturn(
    RanchService service, {
    required String accountId,
  }) async {
    final pending = _pending[accountId];
    if (pending == null || !awaitsReturnCheck(accountId)) {
      return null;
    }
    _returnChecks.remove(accountId);
    final result = await _start(accountId, pending, () async {
      final lookup = await _lookup(service, pending);
      switch (lookup) {
        case ReceiptFound(:final receipt)
            when (receipt.status == ApiReceiptStatus.confirmed ||
                    receipt.status == ApiReceiptStatus.evidencePending) &&
                receipt.resourceId != null:
          return _applyReceipt(pending, lookup);
        case ReceiptLookupFailed():
          return _lookupFailed(lookup);
        case ReceiptFound() || ReceiptAbsent():
          return (result: _notResolved, effect: _Effect.keep);
      }
    });
    // Tras [dispose] (la aplicación se está cerrando) nadie debe aplicar el
    // resultado: la sesión que lo recibiría ya no existe. La intención sigue
    // en el teléfono (ver [_persist]) y se consulta al volver.
    return result is RanchCreated && !_disposed ? result : null;
  }

  /// Empieza el alta de [draft] para [accountId] con un `operation_id` nuevo.
  ///
  /// [draft] debe haber pasado [RanchDraft.validate]. Lanza [StateError] si
  /// todavía no se leyó el alta guardada de la cuenta, o si la cuenta ya
  /// tiene un alta sin resultado o un envío en curso: en ese caso solo cabe
  /// [retry].
  ///
  /// Antes de enviar guarda la intención en el teléfono. Si no se puede
  /// guardar, no envía nada y responde
  /// [RanchCreationFailureKind.notSent].
  Future<RanchCreationResult> create(
    RanchService service, {
    required String accountId,
    required RanchDraft draft,
  }) {
    if (restoreStateFor(accountId) != PendingRestoreState.ready) {
      throw StateError(
        'Todavía no se sabe si la cuenta tiene un alta de rancho guardada.',
      );
    }
    if (_pending.containsKey(accountId) || _inFlight.containsKey(accountId)) {
      throw StateError(
        'La cuenta ya tiene un alta de rancho sin resultado conocido.',
      );
    }
    final pending = PendingRanchCreation(
      operationId: newOperationId(),
      draft: draft,
      firstSentAt: _now(),
    );
    // Se registra antes de enviar: si la respuesta se pierde, el alta ya
    // existe fuera del formulario.
    _pending[accountId] = pending;
    return _start(accountId, pending, () async {
      if (!await _save(accountId, pending, inDoubt: true)) {
        // Nunca salió del teléfono: no queda nada que conservar.
        return (result: _notSaved, effect: _Effect.settle);
      }
      return _post(service, pending);
    });
  }

  /// Retoma el alta sin resultado de [accountId]. Lanza [StateError] si no
  /// hay ninguna o si ya hay un envío o una consulta en curso.
  ///
  /// - Alta en duda: consulta primero su acuse. Si existe, aplica su estado
  ///   y no envía nada; si el servidor confirma que no existe (404), reenvía
  ///   la misma operación, con el mismo identificador y contenido; si la
  ///   consulta falla, conserva el alta y no envía nada.
  /// - Alta que el servidor dijo no haber procesado (401 o 429) y que nunca
  ///   estuvo en duda: no hay resultado que consultar; reenvía la misma
  ///   operación.
  Future<RanchCreationResult> retry(
    RanchService service, {
    required String accountId,
  }) {
    final pending = _pending[accountId];
    if (pending == null || _inFlight.containsKey(accountId)) {
      throw StateError('No hay un alta de rancho que reintentar.');
    }
    _returnChecks.remove(accountId);
    return _start(
      accountId,
      pending,
      pending.inDoubt
          ? () => _resolve(service, accountId, pending)
          : () async {
              if (!await _save(accountId, pending, inDoubt: true)) {
                return (result: _notSaved, effect: _Effect.keep);
              }
              return _post(service, pending);
            },
    );
  }

  Future<RanchCreationResult> _start(
    String accountId,
    PendingRanchCreation pending,
    Future<_Step> Function() work,
  ) {
    final future = _run(accountId, pending, work);
    _inFlight[accountId] = future;
    _notify();
    return future;
  }

  Future<RanchCreationResult> _run(
    String accountId,
    PendingRanchCreation pending,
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
      // Siempre, aunque el servicio lance un [Error]: el alta nunca se queda
      // «enviando» para siempre y conserva su identificador y contenido.
      final remember = rememberMembership;
      if (step.result case RanchCreated(:final ranch)
          when remember != null && !_disposed) {
        try {
          // Primero persiste el vínculo, después retira la intención del alta.
          // Un cierre entre ambas escrituras deja el mismo acuse recuperable.
          await remember(accountId, ranch.id);
        } on Exception {
          step = (result: step.result, effect: _Effect.keepInDoubt);
        }
      }
      final effect = _record(accountId, pending, step);
      // Lo guardado se pone al día antes de liberar la cuenta: una alta
      // nueva no puede cruzarse con el retiro de la anterior.
      try {
        await _persist(accountId, effect);
      } finally {
        _inFlight.remove(accountId);
        _notify();
      }
    }
    return step.result;
  }

  /// Envía el alta. Antes de llamarlo, el teléfono ya la tiene guardada como
  /// en duda: si el proceso termina sin respuesta, al volver se consulta el
  /// acuse.
  Future<_Step> _post(
    RanchService service,
    PendingRanchCreation pending,
  ) async => (
    result: await service.createRanch(
      pending.draft,
      operationId: pending.operationId,
    ),
    effect: null,
  );

  /// ADR-005, «Reintentos»: consulta el acuse antes de reenviar.
  Future<_Step> _resolve(
    RanchService service,
    String accountId,
    PendingRanchCreation pending,
  ) async {
    final lookup = await _lookup(service, pending);
    switch (lookup) {
      case ReceiptFound():
        return _applyReceipt(pending, lookup);
      case ReceiptAbsent():
        // El servidor no tiene resultado: se reenvía la misma operación. Un
        // envío anterior que siguiera en curso queda cubierto por la
        // unicidad central del identificador. Antes se asegura de nuevo que
        // el teléfono la tiene guardada como en duda.
        if (!await _save(accountId, pending, inDoubt: true)) {
          return (result: _notSaved, effect: _Effect.keep);
        }
        return _post(service, pending);
      case ReceiptLookupFailed():
        return _lookupFailed(lookup);
    }
  }

  /// Consulta el acuse. Si el servicio lanza (no debería), cuenta como
  /// consulta fallida: no se sabe si el acuse existe y no se reenvía.
  static Future<ReceiptLookupResult> _lookup(
    RanchService service,
    PendingRanchCreation pending,
  ) async {
    try {
      return await service.lookupCreation(pending.operationId);
    } on Exception {
      return const ReceiptLookupFailed(
        problem: ReceiptLookupProblem.unexpected,
        message: UserMessage(
          title: 'Ocurrió un problema al consultar el resultado del alta.',
          action: 'Intenta de nuevo.',
        ),
      );
    }
  }

  /// La consulta falló: el alta se conserva y no se envía nada.
  static _Step _lookupFailed(ReceiptLookupFailed lookup) => (
    result: RanchCreationFailed(
      message: lookup.message,
      kind: RanchCreationFailureKind.resultUnavailable,
      supportReference: lookup.supportReference,
    ),
    effect: _Effect.keep,
  );

  /// Aplica el estado del acuse al alta. No envía nada.
  static _Step _applyReceipt(PendingRanchCreation pending, ReceiptFound found) {
    final receipt = found.receipt;
    final error = found.error;
    switch (receipt.status) {
      case ApiReceiptStatus.confirmed || ApiReceiptStatus.evidencePending:
        final ranchId = receipt.resourceId;
        if (ranchId == null) {
          // Canal restringido de ADR-005: el alta se aplicó, pero el acuse
          // ya no entrega un rancho que esta cuenta pueda consultar.
          return (
            result: const RanchCreationSettledByReceipt(
              message: _confirmedWithoutRanch,
            ),
            effect: _Effect.settle,
          );
        }
        return (
          result: RanchCreated(
            ranch: RanchRecord.confirmedByReceipt(
              id: ranchId,
              version: receipt.resourceVersion,
              draft: pending.draft,
            ),
          ),
          effect: _Effect.settle,
        );
      case ApiReceiptStatus.rejected:
        if (error != null && error.code == 'VALIDATION_ERROR') {
          return (
            result: ranchRejectedFrom(
              message: error.message,
              details: error.details,
            ),
            effect: _Effect.settle,
          );
        }
        // El rechazo consta en el acuse: habla del alta completa, no de un
        // reintento, así que la termina aunque haya estado en duda.
        return (
          result: RanchCreationFailed(
            message: error == null
                ? _rejectedWithoutDetail
                : describeErrorCode(error.code),
            kind: RanchCreationFailureKind.knownRejection,
          ),
          effect: _Effect.settle,
        );
      case ApiReceiptStatus.conflict:
        return (
          result: RanchCreationSettledByReceipt(
            message: error != null && error.code == 'IDEMPOTENCY_CONFLICT'
                ? describeErrorCode(error.code)
                : _conflictReceipt,
          ),
          effect: _Effect.settle,
        );
      case ApiReceiptStatus.underReview:
        return (
          result: const RanchCreationFailed(
            message: _underReview,
            kind: RanchCreationFailureKind.underReview,
          ),
          effect: _Effect.keep,
        );
    }
  }

  /// Aplica [step] al alta [pending] de [accountId], si sigue siendo la
  /// registrada para esa cuenta. Devuelve lo que se hizo, o `null` si el
  /// alta ya no era la registrada.
  _Effect? _record(String accountId, PendingRanchCreation pending, _Step step) {
    final current = _pending[accountId];
    if (current == null || current.operationId != pending.operationId) {
      return null;
    }
    final effect =
        step.effect ?? _effectOf(step.result, wasInDoubt: current.inDoubt);
    switch (effect) {
      case _Effect.settle:
        _pending.remove(accountId);
      case _Effect.keepInDoubt:
        _pending[accountId] = current._markedInDoubt();
      case _Effect.keep:
        break;
    }
    return effect;
  }

  /// Qué hace con el alta la respuesta de un envío (`POST ranches/`).
  /// [wasInDoubt] dice si algún envío anterior de esta alta tuvo un
  /// resultado desconocido.
  ///
  /// | Respuesta | Nunca en duda | Ya en duda |
  /// |---|---|---|
  /// | 201 | termina | termina |
  /// | 400 `VALIDATION_ERROR`, 409 `IDEMPOTENCY_CONFLICT` | termina | termina |
  /// | 401, 429 | se conserva | se conserva |
  /// | otro 4xx | termina | se conserva en duda |
  /// | 5xx, transporte, tiempo agotado, fuera de contrato | queda en duda | se conserva |
  ///
  /// - `400 VALIDATION_ERROR` y `409 IDEMPOTENCY_CONFLICT` responden sobre
  ///   esta operación: el servidor ya fijó su resultado para este
  ///   identificador y reintentar con él daría siempre lo mismo. El aviso
  ///   del conflicto pide revisar lo registrado antes de capturar de nuevo.
  /// - 401 y 429: el servidor no procesó la solicitud; se repite la misma.
  /// - Otro 4xx sobre un alta en duda (403, 404…) solo dice que este envío
  ///   no aplicó el cambio; el primero pudo haber creado el rancho. Retirarla
  ///   permitiría capturar de nuevo con otro identificador y crear dos. La
  ///   siguiente consulta del acuse dirá si el primero llegó.
  ///
  /// Los resultados que vienen de un acuse o de no haber podido consultarlo
  /// fijan su propio efecto en [_applyReceipt] y [_resolve].
  static _Effect _effectOf(
    RanchCreationResult result, {
    required bool wasInDoubt,
  }) => switch (result) {
    RanchCreated() ||
    RanchRejected() ||
    RanchCreationConflict() ||
    RanchCreationSettledByReceipt() => _Effect.settle,
    RanchCreationFailed(:final kind) => switch (kind) {
      RanchCreationFailureKind.knownRejection =>
        wasInDoubt ? _Effect.keep : _Effect.settle,
      RanchCreationFailureKind.outcomeUnknown => _Effect.keepInDoubt,
      RanchCreationFailureKind.retryLater ||
      RanchCreationFailureKind.resultUnavailable ||
      RanchCreationFailureKind.underReview ||
      RanchCreationFailureKind.notResolved ||
      RanchCreationFailureKind.notSent => _Effect.keep,
    },
  };

  /// Deja en el teléfono lo que corresponde al estado en memoria.
  ///
  /// Es posterior al resultado y no lo cambia. Si falla, lo guardado sigue
  /// diciendo «en duda» (o conserva un alta ya terminada): al volver se
  /// consulta el acuse y se llega al mismo resultado, sin enviar otra
  /// operación.
  ///
  /// Tras [dispose] no toca lo guardado: quien recibiría el resultado ya no
  /// existe, así que la intención se queda en el teléfono como en duda y al
  /// volver se consulta su acuse.
  Future<void> _persist(String accountId, _Effect? effect) async {
    final store = _store;
    if (store == null || effect == null || _disposed) {
      return;
    }
    final current = _pending[accountId];
    if (effect == _Effect.settle) {
      if (current == null) {
        try {
          await store.delete(_entry(accountId));
        } on Exception {
          // Ver arriba.
        }
      }
    } else if (effect == _Effect.keep && current != null && !current.inDoubt) {
      // 401 o 429 sin dudas previas: el servidor dijo que no la procesó.
      await _save(accountId, current, inDoubt: false);
    }
  }

  /// Guarda el alta en el teléfono. Devuelve `false` si no se pudo.
  Future<bool> _save(
    String accountId,
    PendingRanchCreation pending, {
    required bool inDoubt,
  }) async {
    final store = _store;
    if (store == null) {
      return true;
    }
    try {
      await store.write(
        _entry(accountId),
        jsonEncode({
          'v': _formatVersion,
          'account_id': accountId,
          'operation_id': pending.operationId,
          'first_sent_at': pending.firstSentAt.toUtc().toIso8601String(),
          'in_doubt': inDoubt,
          'draft': pending.draft.toStorage(),
        }),
      );
      return true;
    } on Exception {
      return false;
    }
  }

  /// Lee un alta guardada por [_save]. Devuelve `null` si no tiene esa
  /// forma, es de otra cuenta o su contenido ya no sería válido.
  static PendingRanchCreation? _decode(String text, String accountId) {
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
    final operationId = json['operation_id'];
    final firstSentAt = json['first_sent_at'];
    final inDoubt = json['in_doubt'];
    final draft = RanchDraft.fromStorage(json['draft']);
    final sentAt = firstSentAt is String
        ? DateTime.tryParse(firstSentAt)
        : null;
    if (operationId is! String ||
        !isOperationId(operationId) ||
        sentAt == null ||
        inDoubt is! bool ||
        draft == null) {
      return null;
    }
    return PendingRanchCreation(
      operationId: operationId,
      draft: draft,
      firstSentAt: sentAt,
      inDoubt: inDoubt,
    );
  }

  static String _entry(String accountId) =>
      pendingIntentEntry(kind: intentKind, accountId: accountId);

  static const _Step _unexpectedFailure = (
    result: RanchCreationFailed(
      message: UserMessage(
        title: 'Ocurrió un problema al enviar los datos.',
        action: 'Intenta de nuevo.',
      ),
      kind: RanchCreationFailureKind.outcomeUnknown,
    ),
    effect: null,
  );

  static const RanchCreationFailed _notSaved = RanchCreationFailed(
    message: UserMessage(
      title: 'No se pudo guardar el alta en este teléfono.',
      action:
          'No se envió nada al servidor. Intenta de nuevo; si continúa, '
          'reinicia el teléfono o avisa a soporte.',
    ),
    kind: RanchCreationFailureKind.notSent,
  );

  static const RanchCreationFailed _notResolved = RanchCreationFailed(
    message: UserMessage(
      title: 'El servidor todavía no confirma que el rancho se haya creado.',
      action: 'No se envió nada de nuevo.',
    ),
    kind: RanchCreationFailureKind.notResolved,
  );

  static const UserMessage _confirmedWithoutRanch = UserMessage(
    title: 'El servidor confirmó que el alta del rancho se registró.',
    action:
        'Esta cuenta ya no puede consultar ese rancho, así que no aparece en '
        'tu lista. No lo captures de nuevo; si crees que es un error, avisa '
        'a soporte.',
  );

  static const UserMessage _rejectedWithoutDetail = UserMessage(
    title: 'El servidor rechazó el alta del rancho.',
    action: 'Revisa los datos e intenta de nuevo.',
  );

  static const UserMessage _conflictReceipt = UserMessage(
    title: 'El servidor registró el alta con un conflicto y no la aplicó.',
    action:
        'Revisa tu lista de ranchos antes de capturar de nuevo. Si el '
        'problema continúa, avisa a soporte.',
  );

  static const UserMessage _underReview = UserMessage(
    title: 'El servidor ya recibió el alta y la tiene en revisión.',
    action:
        'No se envió de nuevo. Consulta el resultado más tarde; mientras '
        'tanto no captures el rancho otra vez.',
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

/// Expone [PendingRanchCreations] a los widgets descendientes.
class PendingRanchCreationsScope
    extends InheritedNotifier<PendingRanchCreations> {
  const PendingRanchCreationsScope({
    super.key,
    required PendingRanchCreations creations,
    required super.child,
  }) : super(notifier: creations);

  /// Altas en duda, o `null` si no hay un ámbito en el árbol.
  static PendingRanchCreations? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PendingRanchCreationsScope>()
      ?.notifier;
}
