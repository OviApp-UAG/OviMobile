/// Escrituras de transferencias cuyo resultado todavía no se conoce
/// (MOB-037, ADR-005).
///
/// «Al empezar el envío se congela el contenido: un reintento conserva
/// identificador y datos.» Por eso la escritura no vive en un formulario:
/// se guarda aquí, por cuenta y rancho, **antes** de enviarla
/// ([PendingIntentStore], almacén seguro del sistema), y solo se retira con
/// un resultado final. Sobrevive a salir de la pantalla, a cerrar sesión y a
/// que el proceso termine.
///
/// Una escritura en duda nunca se reenvía sin consultar antes su acuse: si
/// el acuse existe se aplica su estado; solo si el servidor confirma que no
/// existe (404) se reenvía la misma operación, con el mismo identificador y
/// contenido; si la consulta falla, la escritura se conserva y se espera.
/// Así, confirmar o aceptar dos veces no mueve animales dos veces.
///
/// Mientras haya una escritura sin resultado en un rancho, no se puede
/// empezar otra en ese rancho con esa cuenta. La de una cuenta nunca se
/// muestra con otra, ni la de un rancho con otro activo.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/api_result.dart';
import '../../api/contract_reader.dart' show isOperationId;
import '../../api/operation_id.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import '../../storage/pending_intent_store.dart';
import 'transfer_models.dart';
import 'transfer_service.dart';
import 'transfer_texts.dart';

/// Escritura enviada sin resultado final.
final class PendingTransferWrite {
  const PendingTransferWrite({
    required this.operationId,
    required this.write,
    required this.firstSentAt,
    this.inDoubt = false,
    this.supersedes,
  });

  /// Operación anterior, terminada en conflicto o rechazo, que esta corrige
  /// (`supersedes_operation_id`, ADR-005). Forma parte del contenido
  /// congelado.
  final String? supersedes;

  /// Identificador de la intención. Todo reintento lo conserva.
  final String operationId;

  /// Contenido tal como se envió la primera vez. No cambia.
  final TransferWrite write;

  final DateTime firstSentAt;

  /// `true` desde que algún envío tuvo un resultado desconocido o desde que
  /// se recuperó tras un cierre con un envío sin respuesta.
  final bool inDoubt;

  PendingTransferWrite _markedInDoubt() => inDoubt
      ? this
      : PendingTransferWrite(
          operationId: operationId,
          write: write,
          firstSentAt: firstSentAt,
          inDoubt: true,
          supersedes: supersedes,
        );
}

/// Estado de la lectura de lo guardado para una cuenta y rancho.
enum TransferRestoreState {
  loading,
  ready,

  /// No se pudo leer: mientras no se sepa, no se empieza otra escritura.
  failed,
}

enum _Effect { settle, keep, keepInDoubt }

typedef _Step = ({TransferWriteResult result, _Effect? effect});
typedef _Scope = (String accountId, String ranchId);

/// Guarda, por cuenta y rancho, a lo sumo una escritura de transferencia
/// sin resultado conocido, consulta su acuse y envía sus reintentos.
class PendingTransferWrites extends ChangeNotifier {
  PendingTransferWrites({this._store, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  static const int _formatVersion = 1;

  final PendingIntentStore? _store;
  final DateTime Function() _now;
  final Map<_Scope, PendingTransferWrite> _pending = {};
  final Map<_Scope, Future<TransferWriteResult>> _inFlight = {};
  final Map<_Scope, TransferRestoreState> _restored = {};
  final Map<_Scope, Future<void>> _restoring = {};

  /// Última operación de cada ámbito que terminó sin aplicarse (conflicto
  /// o rechazo), para enlazarla desde la que la corrige. Solo en memoria.
  final Map<_Scope, String> _unapplied = {};
  bool _disposed = false;

  /// Operación de [accountId] en [ranchId] que terminó en conflicto o
  /// rechazo y todavía no se ha corregido, o `null`.
  String? unappliedFor(String accountId, String ranchId) =>
      _unapplied[(accountId, ranchId)];

  /// Escritura sin resultado de [accountId] en [ranchId], o `null`.
  PendingTransferWrite? pendingFor(String accountId, String ranchId) =>
      _pending[(accountId, ranchId)];

  /// Envío o consulta en curso, o `null`.
  Future<TransferWriteResult>? inFlightFor(String accountId, String ranchId) =>
      _inFlight[(accountId, ranchId)];

  TransferRestoreState restoreStateFor(String accountId, String ranchId) =>
      _store == null
      ? TransferRestoreState.ready
      : (_restored[(accountId, ranchId)] ?? TransferRestoreState.loading);

  /// Se puede empezar una escritura nueva en ese ámbito.
  bool canStart(String accountId, String ranchId) =>
      restoreStateFor(accountId, ranchId) == TransferRestoreState.ready &&
      !_pending.containsKey((accountId, ranchId)) &&
      !_inFlight.containsKey((accountId, ranchId));

  /// Lee del teléfono la escritura guardada de [accountId] en [ranchId].
  Future<void> restore(String accountId, String ranchId) {
    final store = _store;
    final scope = (accountId, ranchId);
    if (store == null || _restored[scope] == TransferRestoreState.ready) {
      return Future<void>.value();
    }
    return _restoring[scope] ??= _readStored(store, scope).whenComplete(() {
      _restoring.remove(scope);
    });
  }

  Future<void> _readStored(PendingIntentStore store, _Scope scope) async {
    if (_restored[scope] == TransferRestoreState.failed) {
      _restored[scope] = TransferRestoreState.loading;
      _notify();
    }
    var state = TransferRestoreState.failed;
    try {
      final text = await store.read(transferIntentEntry(scope.$1, scope.$2));
      if (text == null) {
        state = TransferRestoreState.ready;
      } else {
        // Una entrada ilegible no se borra ni se ignora: podría ser una
        // escritura en duda. La lectura queda fallida.
        final stored = _decode(text, scope);
        if (stored != null) {
          _pending.putIfAbsent(scope, () => stored);
          state = TransferRestoreState.ready;
        }
      }
    } on Exception {
      state = TransferRestoreState.failed;
    }
    _restored[scope] = state;
    _notify();
  }

  /// Empieza [write] de [accountId] en [ranchId] con un `operation_id`
  /// nuevo. Lanza [StateError] si no se puede empezar ([canStart]).
  Future<TransferWriteResult> start(
    TransferService service, {
    required String accountId,
    required String ranchId,
    required TransferWrite write,
    String? supersedes,
  }) {
    final scope = (accountId, ranchId);
    if (!canStart(accountId, ranchId)) {
      throw StateError(
        'Hay una escritura de transferencia sin resultado o aún no se lee.',
      );
    }
    final pending = PendingTransferWrite(
      operationId: newOperationId(),
      write: write,
      firstSentAt: _now(),
      supersedes: supersedes,
    );
    _pending[scope] = pending;
    return _start(scope, pending, () async {
      if (!await _save(scope, pending, inDoubt: true)) {
        return (result: _notSaved, effect: _Effect.settle);
      }
      return _post(service, scope, pending);
    });
  }

  /// Retoma la escritura sin resultado de [accountId] en [ranchId].
  ///
  /// - En duda: consulta primero su acuse. Si existe, aplica su estado sin
  ///   enviar; si el servidor confirma que no existe (404), reenvía la misma
  ///   operación; si la consulta falla, la conserva y no envía nada.
  /// - Nunca en duda (401 o 429): reenvía la misma operación.
  Future<TransferWriteResult> retry(
    TransferService service, {
    required String accountId,
    required String ranchId,
  }) {
    final scope = (accountId, ranchId);
    final pending = _pending[scope];
    if (pending == null || _inFlight.containsKey(scope)) {
      throw StateError('No hay una escritura de transferencia que reintentar.');
    }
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

  Future<TransferWriteResult> _start(
    _Scope scope,
    PendingTransferWrite pending,
    Future<_Step> Function() work,
  ) {
    final future = _run(scope, pending, work);
    _inFlight[scope] = future;
    _notify();
    return future;
  }

  Future<TransferWriteResult> _run(
    _Scope scope,
    PendingTransferWrite pending,
    Future<_Step> Function() work,
  ) async {
    _Step step = _unexpectedFailure;
    try {
      step = await work();
    } on Exception {
      step = _unexpectedFailure;
    } finally {
      final effect = _record(scope, pending, step);
      try {
        await _persist(scope, effect);
      } finally {
        _inFlight.remove(scope);
        _notify();
      }
    }
    return step.result;
  }

  Future<_Step> _post(
    TransferService service,
    _Scope scope,
    PendingTransferWrite pending,
  ) async => (
    result: await service.send(
      scope.$2,
      pending.write,
      operationId: pending.operationId,
      supersedesOperationId: pending.supersedes,
    ),
    effect: null,
  );

  Future<_Step> _resolve(
    TransferService service,
    _Scope scope,
    PendingTransferWrite pending,
  ) async {
    final ReceiptLookupResult lookup;
    try {
      lookup = await service.lookupOperation(pending.operationId);
    } on Exception {
      return (
        result: const TransferWriteFailed(
          message: UserMessage(
            title: 'Ocurrió un problema al consultar el resultado.',
            action: 'No se envió nada de nuevo. Intenta más tarde.',
          ),
          kind: TransferFailureKind.resultUnavailable,
        ),
        effect: _Effect.keep,
      );
    }
    switch (lookup) {
      case ReceiptFound():
        return _applyReceipt(lookup);
      case ReceiptAbsent():
        // El servidor no tiene resultado: se reenvía la misma operación.
        if (!await _save(scope, pending, inDoubt: true)) {
          return (result: _notSaved, effect: _Effect.keep);
        }
        return _post(service, scope, pending);
      case ReceiptLookupFailed(:final message, :final supportReference):
        return (
          result: TransferWriteFailed(
            message: UserMessage(
              title: message.title,
              action: 'No se envió nada de nuevo. ${message.action}',
            ),
            kind: TransferFailureKind.resultUnavailable,
            supportReference: supportReference,
          ),
          effect: _Effect.keep,
        );
    }
  }

  /// Aplica el estado del acuse, sin enviar nada. Todo acuse es un
  /// resultado registrado y termina la escritura.
  static _Step _applyReceipt(ReceiptFound found) {
    final error = found.error;
    switch (found.receipt.status) {
      case ApiReceiptStatus.confirmed ||
          ApiReceiptStatus.evidencePending ||
          ApiReceiptStatus.underReview:
        return (
          result: TransferWriteDone(transferId: found.receipt.resourceId),
          effect: _Effect.settle,
        );
      case ApiReceiptStatus.rejected:
        if (error != null && error.code == 'VALIDATION_ERROR') {
          return (
            result: TransferWriteRejected(
              message: const UserMessage(
                title: 'El servidor no aceptó los datos.',
                action: 'Revisa lo marcado y vuelve a intentarlo.',
              ),
              details: [
                for (final detail in error.details)
                  (field: detail.field, message: detail.message),
              ],
            ),
            effect: _Effect.settle,
          );
        }
        return (
          result: TransferWriteFailed(
            message: error == null
                ? const UserMessage(
                    title: 'El servidor rechazó la solicitud.',
                    action: 'Vuelve a cargar la transferencia para revisarla.',
                  )
                : describeErrorCode(error.code),
            kind: TransferFailureKind.knownRejection,
          ),
          effect: _Effect.settle,
        );
      case ApiReceiptStatus.conflict:
        final kind = switch (error?.code) {
          'ANIMAL_FOLIO_CONFLICT' => TransferConflictKind.folio,
          'VERSION_CONFLICT' => TransferConflictKind.version,
          'IDEMPOTENCY_CONFLICT' => TransferConflictKind.idempotency,
          _ => TransferConflictKind.state,
        };
        final indexes = <int>{};
        for (final detail in error?.details ?? const <ApiErrorDetail>[]) {
          final match = RegExp(r'^folios_destino\[(\d+)\]')
              .firstMatch(detail.field ?? '');
          if (match != null) indexes.add(int.parse(match.group(1)!));
        }
        return (
          result: TransferWriteConflict(
            kind: kind,
            message: transferConflictMessage(kind),
            folioAnimalIndexes: indexes,
            durable: true,
          ),
          effect: _Effect.settle,
        );
    }
  }

  _Effect? _record(_Scope scope, PendingTransferWrite pending, _Step step) {
    final current = _pending[scope];
    if (current == null || current.operationId != pending.operationId) {
      return null;
    }
    final effect =
        step.effect ?? _effectOf(step.result, wasInDoubt: current.inDoubt);
    switch (effect) {
      case _Effect.settle:
        _pending.remove(scope);
        if (step.result is TransferWriteConflict ||
            step.result is TransferWriteRejected ||
            (step.result is TransferWriteFailed &&
                (step.result as TransferWriteFailed).kind ==
                    TransferFailureKind.knownRejection)) {
          _unapplied[scope] = current.operationId;
        } else if (step.result is TransferWriteDone) {
          _unapplied.remove(scope);
        }
      case _Effect.keepInDoubt:
        _pending[scope] = current._markedInDoubt();
      case _Effect.keep:
        break;
    }
    return effect;
  }

  /// Qué hace con la escritura la respuesta de un envío.
  ///
  /// | Respuesta | Nunca en duda | Ya en duda |
  /// |---|---|---|
  /// | 200 o 201 | termina | termina |
  /// | 400 `VALIDATION_ERROR`, 409 `IDEMPOTENCY_CONFLICT` | termina | termina |
  /// | 409 con el acuse de esta operación | termina | termina |
  /// | 409 sin acuse | termina | se conserva |
  /// | 401, 429 | se conserva | se conserva |
  /// | otro 4xx | termina | se conserva |
  /// | 5xx, transporte, tiempo agotado, fuera de contrato | queda en duda | se conserva en duda |
  ///
  /// Un 4xx sin acuse sobre una escritura en duda solo dice que este envío
  /// no se aplicó; el primero pudo haberse registrado. Retirarla permitiría
  /// actuar de nuevo con otro identificador.
  static _Effect _effectOf(
    TransferWriteResult result, {
    required bool wasInDoubt,
  }) => switch (result) {
    TransferWriteDone() || TransferWriteRejected() => _Effect.settle,
    TransferWriteConflict(:final kind, :final durable) =>
      kind == TransferConflictKind.idempotency || durable || !wasInDoubt
          ? _Effect.settle
          : _Effect.keep,
    TransferWriteFailed(:final kind) => switch (kind) {
      TransferFailureKind.knownRejection ||
      TransferFailureKind.notSent => wasInDoubt ? _Effect.keep : _Effect.settle,
      TransferFailureKind.outcomeUnknown => _Effect.keepInDoubt,
      TransferFailureKind.retryLater ||
      TransferFailureKind.resultUnavailable => _Effect.keep,
    },
  };

  Future<void> _persist(_Scope scope, _Effect? effect) async {
    final store = _store;
    if (store == null || effect == null || _disposed) return;
    final current = _pending[scope];
    if (effect == _Effect.settle) {
      if (current == null) {
        try {
          await store.delete(transferIntentEntry(scope.$1, scope.$2));
        } on Exception {
          // Lo guardado sigue «en duda»: al volver se consulta el acuse y se
          // llega al mismo resultado, sin enviar otra operación.
        }
      }
    } else if (effect == _Effect.keep && current != null && !current.inDoubt) {
      // 401 o 429 sin dudas previas: el servidor dijo que no la procesó.
      await _save(scope, current, inDoubt: false);
    }
  }

  Future<bool> _save(
    _Scope scope,
    PendingTransferWrite pending, {
    required bool inDoubt,
  }) async {
    final store = _store;
    if (store == null) return true;
    try {
      await store.write(
        transferIntentEntry(scope.$1, scope.$2),
        jsonEncode({
          'v': _formatVersion,
          'account_id': scope.$1,
          'ranch_id': scope.$2,
          'operation_id': pending.operationId,
          'first_sent_at': pending.firstSentAt.toUtc().toIso8601String(),
          'in_doubt': inDoubt,
          'write': pending.write.toStorage(),
          'supersedes': ?pending.supersedes,
        }),
      );
      return true;
    } on Exception {
      return false;
    }
  }

  static PendingTransferWrite? _decode(String text, _Scope scope) {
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
    final write = TransferWrite.fromStorage(json['write']);
    final supersedes = json['supersedes'];
    if (supersedes != null &&
        (supersedes is! String || !isOperationId(supersedes))) {
      return null;
    }
    final sentAt = firstSentAt is String
        ? DateTime.tryParse(firstSentAt)
        : null;
    if (operationId is! String ||
        !isOperationId(operationId) ||
        sentAt == null ||
        inDoubt is! bool ||
        write == null) {
      return null;
    }
    return PendingTransferWrite(
      operationId: operationId,
      write: write,
      firstSentAt: sentAt,
      inDoubt: inDoubt,
      supersedes: supersedes as String?,
    );
  }

  static const _Step _unexpectedFailure = (
    result: TransferWriteFailed(
      message: UserMessage(
        title: 'Ocurrió un problema al enviar.',
        action: 'No se sabe si el servidor lo recibió. Consulta el resultado.',
      ),
      kind: TransferFailureKind.outcomeUnknown,
    ),
    effect: null,
  );

  static const TransferWriteFailed _notSaved = TransferWriteFailed(
    message: UserMessage(
      title: 'No se pudo guardar la operación en este teléfono.',
      action:
          'No se envió nada al servidor. Intenta de nuevo; si continúa, '
          'reinicia el teléfono o avisa a soporte.',
    ),
    kind: TransferFailureKind.notSent,
  );

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Nombre de la entrada del almacén de intenciones para la escritura de
/// transferencia de [accountId] en [ranchId]. Ni la cuenta ni el rancho
/// aparecen tal cual.
String transferIntentEntry(String accountId, String ranchId) {
  if (accountId.isEmpty || ranchId.isEmpty) {
    throw ArgumentError('La cuenta y el rancho no pueden estar vacíos.');
  }
  final digest = sha256.convert(
    utf8.encode('ovimobile:transfer:${accountId.length}:$accountId:$ranchId'),
  );
  return 'ovi_intent_transfer_write_${digest.toString().substring(0, 40)}';
}
