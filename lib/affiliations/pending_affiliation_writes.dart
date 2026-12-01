/// Escrituras de afiliación (solicitud de afiliación o de baja) cuyo
/// resultado todavía no se conoce (ADR-005).
///
/// «Al empezar el envío se congela el contenido: un reintento conserva
/// identificador y datos.» La escritura sin resultado no puede vivir dentro
/// de un formulario: si la persona sale y vuelve a capturar lo mismo, un
/// `operation_id` nuevo sería otra operación. Por eso se guarda aquí, fuera
/// de los formularios, por cuenta y rancho.
///
/// La intención se guarda en el teléfono **antes** de enviarla
/// ([PendingIntentStore], almacén seguro del sistema) y solo se retira con un
/// resultado final: sobrevive a salir de la pantalla, a cerrar sesión y a que
/// el proceso de la aplicación termine.
///
/// Una escritura en duda nunca se reenvía sin consultar antes su acuse
/// (ADR-005, «Reintentos»): si el acuse existe se aplica su estado; solo si
/// el servidor confirma que no existe (404) se reenvía la misma operación; si
/// la consulta falla, la escritura se conserva y se espera.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_result.dart';
import '../api/contract_reader.dart' show isOperationId;
import '../api/operation_id.dart';
import '../api/operation_receipts.dart';
import '../api/user_messages.dart';
import '../storage/pending_intent_store.dart';
import 'affiliation_models.dart';
import 'affiliation_service.dart';

/// Escritura enviada sin resultado final: su identificador, el contenido
/// congelado, el instante del primer envío y si su resultado está en duda.
final class PendingAffiliationWrite {
  const PendingAffiliationWrite({
    required this.operationId,
    required this.draft,
    required this.firstSentAt,
    this.inDoubt = false,
  });

  /// Identificador de la intención. Todo reintento lo conserva.
  final String operationId;

  /// Contenido tal como se envió la primera vez. No cambia.
  final AffiliationWriteDraft draft;

  /// Momento en que empezó el primer envío.
  final DateTime firstSentAt;

  /// `true` desde que algún envío tuvo un resultado desconocido, o desde que
  /// la escritura se recuperó tras un cierre de la aplicación con un envío
  /// sin respuesta: el servidor pudo haberla registrado. `false` mientras
  /// todos sus envíos hayan recibido respuestas que dicen que el servidor no
  /// la procesó (401 o 429).
  final bool inDoubt;

  PendingAffiliationWrite _markedInDoubt() => inDoubt
      ? this
      : PendingAffiliationWrite(
          operationId: operationId,
          draft: draft,
          firstSentAt: firstSentAt,
          inDoubt: true,
        );
}

/// Estado de la lectura de la escritura guardada de una cuenta y rancho.
enum AffiliationRestoreState {
  /// Todavía no se sabe si hay una escritura guardada.
  loading,

  /// Ya se leyó: [PendingAffiliationWrites.pendingFor] dice lo que hay.
  ready,

  /// No se pudo leer. Mientras no se sepa, no se puede empezar otra
  /// escritura en ese rancho: podría existir una en duda.
  failed,
}

/// Qué hacer con la escritura tras un paso de envío o de consulta.
enum _Effect { settle, keep, keepInDoubt }

typedef _Step = ({AffiliationWriteResult result, _Effect? effect});

/// Guarda, por cuenta y rancho, a lo sumo una escritura de afiliación sin
/// resultado conocido, consulta su acuse y envía sus reintentos.
///
/// - Se guarda en el teléfono y se registra antes de enviar, y solo se
///   retira con un resultado final (ver [_effectOf] y [_applyReceipt]).
/// - Mientras exista, no se puede iniciar otra escritura de afiliación en
///   ese rancho con esa cuenta: solo [retry], con el mismo identificador y
///   el mismo contenido.
/// - [retry] de una escritura en duda consulta primero su acuse y solo
///   reenvía si el servidor confirma que no existe.
/// - La escritura de una cuenta nunca se expone a otra, ni la de un rancho
///   en otro.
///
/// Sin [PendingIntentStore] (pruebas de pantallas) vive solo en memoria; la
/// aplicación siempre proporciona uno.
class PendingAffiliationWrites extends ChangeNotifier {
  PendingAffiliationWrites({this._store, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  /// Versión del formato guardado.
  static const int _formatVersion = 1;

  final PendingIntentStore? _store;
  final DateTime Function() _now;
  final Map<_Scope, PendingAffiliationWrite> _pending = {};
  final Map<_Scope, Future<AffiliationWriteResult>> _inFlight = {};
  final Map<_Scope, AffiliationRestoreState> _restored = {};
  final Map<_Scope, Future<void>> _restoring = {};

  /// Ámbitos cuya escritura en duda se recuperó del teléfono y todavía no se
  /// ha consultado en este proceso.
  final Set<_Scope> _returnChecks = {};
  bool _disposed = false;

  /// Escritura sin resultado conocido de [accountId] en [ranchId], o `null`.
  ///
  /// Solo es definitivo cuando [restoreStateFor] es
  /// [AffiliationRestoreState.ready].
  PendingAffiliationWrite? pendingFor(String accountId, String ranchId) =>
      _pending[(accountId, ranchId)];

  /// Envío o consulta en curso, o `null`.
  Future<AffiliationWriteResult>? inFlightFor(
    String accountId,
    String ranchId,
  ) => _inFlight[(accountId, ranchId)];

  /// Indica si ya se leyó la escritura guardada de [accountId] en [ranchId].
  AffiliationRestoreState restoreStateFor(String accountId, String ranchId) =>
      _store == null
      ? AffiliationRestoreState.ready
      : (_restored[(accountId, ranchId)] ?? AffiliationRestoreState.loading);

  /// Lee del teléfono la escritura guardada de [accountId] en [ranchId].
  ///
  /// No hace nada si ya se leyó; tras un fallo, vuelve a intentarlo. Una
  /// escritura recuperada conserva su identificador y su contenido; si se
  /// guardó con un envío sin respuesta, vuelve en duda.
  Future<void> restore(String accountId, String ranchId) {
    final store = _store;
    final scope = (accountId, ranchId);
    if (store == null || _restored[scope] == AffiliationRestoreState.ready) {
      return Future<void>.value();
    }
    return _restoring[scope] ??= _readStored(store, scope).whenComplete(() {
      _restoring.remove(scope);
    });
  }

  Future<void> _readStored(PendingIntentStore store, _Scope scope) async {
    if (_restored[scope] == AffiliationRestoreState.failed) {
      _restored[scope] = AffiliationRestoreState.loading;
      _notify();
    }
    var state = AffiliationRestoreState.failed;
    try {
      final text = await store.read(affiliationIntentEntry(scope.$1, scope.$2));
      if (text == null) {
        state = AffiliationRestoreState.ready;
      } else {
        // Una entrada ilegible no se borra ni se ignora: podría ser una
        // escritura en duda. La lectura queda fallida.
        final stored = _decode(text, scope);
        if (stored != null) {
          // Una escritura que empezó en este proceso mientras se leía es la
          // vigente: lo guardado ya es suyo.
          _pending.putIfAbsent(scope, () {
            if (stored.inDoubt) {
              _returnChecks.add(scope);
            }
            return stored;
          });
          state = AffiliationRestoreState.ready;
        }
      }
    } on Exception {
      state = AffiliationRestoreState.failed;
    }
    _restored[scope] = state;
    _notify();
  }

  /// Indica si se volvió con una escritura en duda guardada cuyo acuse
  /// todavía no se consulta en este proceso (ver [checkOnReturn]).
  bool awaitsReturnCheck(String accountId, String ranchId) {
    final scope = (accountId, ranchId);
    return _returnChecks.contains(scope) &&
        !_inFlight.containsKey(scope) &&
        (_pending[scope]?.inDoubt ?? false);
  }

  /// Al volver con una escritura en duda guardada, consulta su acuse una
  /// vez, sin que la persona lo pida (ADR-005: «se consulta primero el
  /// acuse. Si existe se aplica su estado»).
  ///
  /// Solo consulta: nunca envía ni reenvía. Si el acuse dice que el servidor
  /// la registró, la termina y devuelve ese resultado. En cualquier otro
  /// caso (sin acuse, acuse rechazado o en conflicto, o consulta fallida)
  /// devuelve `null` y la deja en duda tal como estaba: retomarla con
  /// [retry] vuelve a consultar y muestra cada caso a la persona.
  Future<AffiliationWriteDone?> checkOnReturn(
    AffiliationService service, {
    required String accountId,
    required String ranchId,
  }) async {
    final scope = (accountId, ranchId);
    final pending = _pending[scope];
    if (pending == null || !awaitsReturnCheck(accountId, ranchId)) {
      return null;
    }
    _returnChecks.remove(scope);
    final result = await _start(scope, pending, () async {
      final lookup = await _lookup(service, pending);
      switch (lookup) {
        case ReceiptFound(:final receipt)
            when receipt.status != ApiReceiptStatus.rejected &&
                receipt.status != ApiReceiptStatus.conflict:
          return _applyReceipt(pending, lookup);
        case ReceiptLookupFailed():
          return _lookupFailed(lookup);
        case ReceiptFound() || ReceiptAbsent():
          return (result: _notResolved, effect: _Effect.keep);
      }
    });
    return result is AffiliationWriteDone && !_disposed ? result : null;
  }

  /// Empieza la escritura [draft] de [accountId] en [ranchId] con un
  /// `operation_id` nuevo.
  ///
  /// Lanza [StateError] si todavía no se leyó lo guardado, o si ya hay una
  /// escritura sin resultado o un envío en curso en ese ámbito: en ese caso
  /// solo cabe [retry].
  ///
  /// Antes de enviar guarda la intención en el teléfono. Si no se puede
  /// guardar, no envía nada y responde [AffiliationFailureKind.notSent].
  Future<AffiliationWriteResult> start(
    AffiliationService service, {
    required String accountId,
    required String ranchId,
    required AffiliationWriteDraft draft,
  }) {
    final scope = (accountId, ranchId);
    if (restoreStateFor(accountId, ranchId) != AffiliationRestoreState.ready) {
      throw StateError(
        'Todavía no se sabe si hay una escritura de afiliación guardada.',
      );
    }
    if (_pending.containsKey(scope) || _inFlight.containsKey(scope)) {
      throw StateError(
        'Ya hay una escritura de afiliación sin resultado conocido.',
      );
    }
    final pending = PendingAffiliationWrite(
      operationId: newOperationId(),
      draft: draft,
      firstSentAt: _now(),
    );
    // Se registra antes de enviar: si la respuesta se pierde, la escritura
    // ya existe fuera del formulario.
    _pending[scope] = pending;
    return _start(scope, pending, () async {
      if (!await _save(scope, pending, inDoubt: true)) {
        // Nunca salió del teléfono: no queda nada que conservar.
        return (result: _notSaved, effect: _Effect.settle);
      }
      return _post(service, scope, pending);
    });
  }

  /// Retoma la escritura sin resultado de [accountId] en [ranchId]. Lanza
  /// [StateError] si no hay ninguna o si ya hay un envío o una consulta en
  /// curso.
  ///
  /// - En duda: consulta primero su acuse. Si existe, aplica su estado y no
  ///   envía nada; si el servidor confirma que no existe (404), reenvía la
  ///   misma operación, con el mismo identificador y contenido; si la
  ///   consulta falla, la conserva y no envía nada.
  /// - Nunca en duda (el servidor dijo no haberla procesado, 401 o 429): no
  ///   hay resultado que consultar; reenvía la misma operación.
  Future<AffiliationWriteResult> retry(
    AffiliationService service, {
    required String accountId,
    required String ranchId,
  }) {
    final scope = (accountId, ranchId);
    final pending = _pending[scope];
    if (pending == null || _inFlight.containsKey(scope)) {
      throw StateError('No hay una escritura de afiliación que reintentar.');
    }
    _returnChecks.remove(scope);
    return _start(
      scope,
      pending,
      pending.inDoubt
          ? () => _resolve(service, scope, pending)
          : () async {
              if (!await _save(scope, pending, inDoubt: true)) {
                return (result: _notSaved, effect: _Effect.keep);
              }
              return _post(service, scope, pending);
            },
    );
  }

  Future<AffiliationWriteResult> _start(
    _Scope scope,
    PendingAffiliationWrite pending,
    Future<_Step> Function() work,
  ) {
    final future = _run(scope, pending, work);
    _inFlight[scope] = future;
    _notify();
    return future;
  }

  Future<AffiliationWriteResult> _run(
    _Scope scope,
    PendingAffiliationWrite pending,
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
      // Siempre, aunque el servicio lance un [Error]: la escritura nunca se
      // queda «enviando» para siempre y conserva su identificador.
      final effect = _record(scope, pending, step);
      // Lo guardado se pone al día antes de liberar el ámbito: una escritura
      // nueva no puede cruzarse con el retiro de la anterior.
      try {
        await _persist(scope, effect);
      } finally {
        _inFlight.remove(scope);
        _notify();
      }
    }
    return step.result;
  }

  /// Envía la escritura. Antes de llamarlo, el teléfono ya la tiene guardada
  /// como en duda: si el proceso termina sin respuesta, al volver se
  /// consulta el acuse.
  Future<_Step> _post(
    AffiliationService service,
    _Scope scope,
    PendingAffiliationWrite pending,
  ) async => (
    result: await service.send(
      scope.$2,
      pending.draft,
      operationId: pending.operationId,
    ),
    effect: null,
  );

  /// ADR-005, «Reintentos»: consulta el acuse antes de reenviar.
  Future<_Step> _resolve(
    AffiliationService service,
    _Scope scope,
    PendingAffiliationWrite pending,
  ) async {
    final lookup = await _lookup(service, pending);
    switch (lookup) {
      case ReceiptFound():
        return _applyReceipt(pending, lookup);
      case ReceiptAbsent():
        // El servidor no tiene resultado: se reenvía la misma operación. Un
        // envío anterior que siguiera en curso queda cubierto por la
        // unicidad central del identificador.
        if (!await _save(scope, pending, inDoubt: true)) {
          return (result: _notSaved, effect: _Effect.keep);
        }
        return _post(service, scope, pending);
      case ReceiptLookupFailed():
        return _lookupFailed(lookup);
    }
  }

  /// Consulta el acuse. Si el servicio lanza (no debería), cuenta como
  /// consulta fallida: no se sabe si el acuse existe y no se reenvía.
  static Future<ReceiptLookupResult> _lookup(
    AffiliationService service,
    PendingAffiliationWrite pending,
  ) async {
    try {
      return await service.lookupOperation(pending.operationId);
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

  /// La consulta falló: la escritura se conserva y no se envía nada.
  static _Step _lookupFailed(ReceiptLookupFailed lookup) => (
    result: AffiliationWriteFailed(
      message: lookup.message,
      kind: AffiliationFailureKind.resultUnavailable,
      supportReference: lookup.supportReference,
    ),
    effect: _Effect.keep,
  );

  /// Aplica el estado del acuse. No envía nada. Todo acuse es un resultado
  /// registrado de la operación y la termina:
  ///
  /// | Acuse | Solicitud de afiliación | Solicitud de baja |
  /// |---|---|---|
  /// | `CONFIRMED`, `EVIDENCE_PENDING` | quedó registrada | la baja ya surtió efecto |
  /// | `UNDER_REVIEW` | quedó registrada | quedó registrada; la salida espera |
  /// | `REJECTED` | rechazo: se muestra | rechazo: se muestra |
  /// | `CONFLICT` | conflicto: se muestra | conflicto: se muestra |
  ///
  /// El acuse de la baja no es terminal en el servidor (pasa de
  /// `UNDER_REVIEW` a `CONFIRMED` cuando la salida surte efecto), pero la
  /// pregunta de la aplicación sí queda resuelta: el servidor la tiene. El
  /// estado de la salida se lee del historial.
  static _Step _applyReceipt(
    PendingAffiliationWrite pending,
    ReceiptFound found,
  ) {
    final draft = pending.draft;
    final error = found.error;
    switch (found.receipt.status) {
      case ApiReceiptStatus.confirmed || ApiReceiptStatus.evidencePending:
        return (
          result: AffiliationWriteDone(
            outcome: switch (draft) {
              AffiliationRequestDraft() =>
                AffiliationWriteOutcome.requestRegistered,
              WithdrawalDraft() => AffiliationWriteOutcome.withdrawalEffective,
            },
          ),
          effect: _Effect.settle,
        );
      case ApiReceiptStatus.underReview:
        return (
          result: AffiliationWriteDone(
            outcome: switch (draft) {
              AffiliationRequestDraft() =>
                AffiliationWriteOutcome.requestRegistered,
              WithdrawalDraft() => AffiliationWriteOutcome.withdrawalRegistered,
            },
          ),
          effect: _Effect.settle,
        );
      case ApiReceiptStatus.rejected:
        if (error != null && error.code == 'VALIDATION_ERROR') {
          return (
            result: affiliationRejectedFrom(
              message: error.message,
              details: [
                for (final detail in error.details)
                  (field: detail.field, message: detail.message),
              ],
            ),
            effect: _Effect.settle,
          );
        }
        return (
          result: AffiliationWriteFailed(
            message: error == null
                ? _rejectedWithoutDetail
                : describeErrorCode(error.code),
            kind: AffiliationFailureKind.knownRejection,
          ),
          effect: _Effect.settle,
        );
      case ApiReceiptStatus.conflict:
        return (
          result: AffiliationWriteConflict(
            kind: switch (error?.code) {
              'VERSION_CONFLICT' => AffiliationConflictKind.version,
              'IDEMPOTENCY_CONFLICT' => AffiliationConflictKind.idempotency,
              _ => AffiliationConflictKind.state,
            },
            message: conflictMessage(switch (error?.code) {
              'VERSION_CONFLICT' => AffiliationConflictKind.version,
              'IDEMPOTENCY_CONFLICT' => AffiliationConflictKind.idempotency,
              _ => AffiliationConflictKind.state,
            }, draft),
            durable: true,
          ),
          effect: _Effect.settle,
        );
    }
  }

  /// Aplica [step] a la escritura [pending], si sigue siendo la registrada.
  _Effect? _record(_Scope scope, PendingAffiliationWrite pending, _Step step) {
    final current = _pending[scope];
    if (current == null || current.operationId != pending.operationId) {
      return null;
    }
    final effect =
        step.effect ?? _effectOf(step.result, wasInDoubt: current.inDoubt);
    switch (effect) {
      case _Effect.settle:
        _pending.remove(scope);
      case _Effect.keepInDoubt:
        _pending[scope] = current._markedInDoubt();
      case _Effect.keep:
        break;
    }
    return effect;
  }

  /// Qué hace con la escritura la respuesta de un envío. [wasInDoubt] dice
  /// si algún envío anterior tuvo un resultado desconocido.
  ///
  /// | Respuesta | Nunca en duda | Ya en duda |
  /// |---|---|---|
  /// | 201, 202 o 200 | termina | termina |
  /// | 400 `VALIDATION_ERROR`, 409 `IDEMPOTENCY_CONFLICT` | termina | termina |
  /// | 409 de estado o versión con el acuse de esta operación | termina | termina |
  /// | 409 de estado o versión sin acuse | termina | se conserva en duda |
  /// | 401, 429 | se conserva | se conserva |
  /// | otro 4xx | termina | se conserva en duda |
  /// | 5xx, transporte, tiempo agotado, fuera de contrato | queda en duda | se conserva |
  ///
  /// Un 4xx sin acuse sobre una escritura en duda solo dice que este envío
  /// no se aplicó; el primero pudo haberse registrado («un 404 no demuestra
  /// que una petición previa no siga en curso», ADR-005). Retirarla
  /// permitiría capturar de nuevo con otro identificador. La siguiente
  /// consulta del acuse dirá si el primero llegó.
  static _Effect _effectOf(
    AffiliationWriteResult result, {
    required bool wasInDoubt,
  }) => switch (result) {
    AffiliationWriteDone() || AffiliationWriteRejected() => _Effect.settle,
    AffiliationWriteConflict(:final kind, :final durable) =>
      kind == AffiliationConflictKind.idempotency || durable || !wasInDoubt
          ? _Effect.settle
          : _Effect.keep,
    AffiliationWriteFailed(:final kind) => switch (kind) {
      AffiliationFailureKind.knownRejection =>
        wasInDoubt ? _Effect.keep : _Effect.settle,
      AffiliationFailureKind.outcomeUnknown => _Effect.keepInDoubt,
      // El servicio no llegó a enviar (identificadores sin forma de UUID):
      // no hay nada que conservar si nunca salió.
      AffiliationFailureKind.notSent =>
        wasInDoubt ? _Effect.keep : _Effect.settle,
      AffiliationFailureKind.retryLater ||
      AffiliationFailureKind.resultUnavailable ||
      AffiliationFailureKind.notResolved => _Effect.keep,
    },
  };

  /// Deja en el teléfono lo que corresponde al estado en memoria.
  ///
  /// Es posterior al resultado y no lo cambia. Si falla, lo guardado sigue
  /// diciendo «en duda»: al volver se consulta el acuse y se llega al mismo
  /// resultado, sin enviar otra operación. Tras [dispose] no toca lo
  /// guardado.
  Future<void> _persist(_Scope scope, _Effect? effect) async {
    final store = _store;
    if (store == null || effect == null || _disposed) {
      return;
    }
    final current = _pending[scope];
    if (effect == _Effect.settle) {
      if (current == null) {
        try {
          await store.delete(affiliationIntentEntry(scope.$1, scope.$2));
        } on Exception {
          // Ver arriba.
        }
      }
    } else if (effect == _Effect.keep && current != null && !current.inDoubt) {
      // 401 o 429 sin dudas previas: el servidor dijo que no la procesó.
      await _save(scope, current, inDoubt: false);
    }
  }

  /// Guarda la escritura en el teléfono. Devuelve `false` si no se pudo.
  Future<bool> _save(
    _Scope scope,
    PendingAffiliationWrite pending, {
    required bool inDoubt,
  }) async {
    final store = _store;
    if (store == null) {
      return true;
    }
    try {
      await store.write(
        affiliationIntentEntry(scope.$1, scope.$2),
        jsonEncode({
          'v': _formatVersion,
          'account_id': scope.$1,
          'ranch_id': scope.$2,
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

  /// Lee una escritura guardada por [_save]. Devuelve `null` si no tiene esa
  /// forma o es de otra cuenta u otro rancho.
  static PendingAffiliationWrite? _decode(String text, _Scope scope) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (json is! Map<String, Object?> ||
        json['v'] != _formatVersion ||
        json['account_id'] != scope.$1 ||
        json['ranch_id'] != scope.$2) {
      return null;
    }
    final operationId = json['operation_id'];
    final firstSentAt = json['first_sent_at'];
    final inDoubt = json['in_doubt'];
    final draft = AffiliationWriteDraft.fromStorage(json['draft']);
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
    return PendingAffiliationWrite(
      operationId: operationId,
      draft: draft,
      firstSentAt: sentAt,
      inDoubt: inDoubt,
    );
  }

  static const _Step _unexpectedFailure = (
    result: AffiliationWriteFailed(
      message: UserMessage(
        title: 'Ocurrió un problema al enviar la solicitud.',
        action: 'Intenta de nuevo.',
      ),
      kind: AffiliationFailureKind.outcomeUnknown,
    ),
    effect: null,
  );

  static const AffiliationWriteFailed _notSaved = AffiliationWriteFailed(
    message: UserMessage(
      title: 'No se pudo guardar la solicitud en este teléfono.',
      action:
          'No se envió nada al servidor. Intenta de nuevo; si continúa, '
          'reinicia el teléfono o avisa a soporte.',
    ),
    kind: AffiliationFailureKind.notSent,
  );

  static const AffiliationWriteFailed _notResolved = AffiliationWriteFailed(
    message: UserMessage(
      title: 'El servidor todavía no confirma que registró la solicitud.',
      action: 'No se envió nada de nuevo.',
    ),
    kind: AffiliationFailureKind.notResolved,
  );

  static const UserMessage _rejectedWithoutDetail = UserMessage(
    title: 'El servidor rechazó la solicitud.',
    action: 'Revisa el estado actual e intenta de nuevo.',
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

/// Cuenta y rancho de una escritura.
typedef _Scope = (String accountId, String ranchId);

/// Nombre de la entrada del almacén de intenciones para la escritura de
/// afiliación de [accountId] en [ranchId].
///
/// Ni la cuenta ni el rancho aparecen tal cual: se usa el SHA-256 de ambos,
/// como en las demás entradas de [PendingIntentStore].
String affiliationIntentEntry(String accountId, String ranchId) {
  if (accountId.isEmpty || ranchId.isEmpty) {
    throw ArgumentError('La cuenta y el rancho no pueden estar vacíos.');
  }
  final digest = sha256.convert(
    utf8.encode(
      'ovimobile:affiliation:${accountId.length}:$accountId:$ranchId',
    ),
  );
  return 'ovi_intent_affiliation_write_${digest.toString().substring(0, 40)}';
}
