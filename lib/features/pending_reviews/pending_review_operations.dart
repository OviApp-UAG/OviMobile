/// Resoluciones de posibles duplicados y cargas de fotografías cuyo resultado
/// todavía no se conoce (ADR-005 y ADR-006).
///
/// Las dos son escrituras en línea con `operation_id`. Si la respuesta se
/// pierde, la escritura no puede repetirse con un identificador nuevo ni
/// darse por no hecha: se conserva aquí, fuera de la pantalla (todo cambio
/// de sesión reinicia el navegador, MOB-006) y por cuenta, con su contenido
/// congelado.
///
/// La intención se guarda en el teléfono **antes** de enviarla
/// ([PendingIntentStore]) y solo se retira con un resultado final: sobrevive
/// a salir de la pantalla, a cerrar sesión y a que el proceso termine. Los
/// bytes de una fotografía no se guardan: viven en memoria (ver README,
/// «Límites» de MOB-018).
///
/// Una escritura en duda nunca se reenvía sin consultar antes su acuse
/// (ADR-005, «Reintentos»): si el acuse existe se aplica su estado; solo si
/// el servidor confirma que no existe (404) se reenvía la misma operación,
/// con el mismo identificador y contenido; si la consulta falla, la
/// escritura se conserva y se espera.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../api/api_result.dart';
import '../../api/contract_reader.dart' show isOperationId;
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import '../../storage/pending_intent_store.dart';
import '../evidence/evidence_models.dart';
import 'pending_review_service.dart';

/// Escritura enviada sin resultado final.
final class PendingReviewOperation {
  const PendingReviewOperation({
    required this.write,
    required this.firstSentAt,
    this.inDoubt = false,
    this.lastFailure,
  });

  /// Identificador y contenido, tal como se enviaron la primera vez.
  final ReviewWrite write;

  /// Momento en que empezó el primer envío.
  final DateTime firstSentAt;

  /// `true` desde que algún envío tuvo un resultado desconocido, o desde que
  /// la escritura se recuperó tras un cierre de la aplicación con un envío
  /// sin respuesta: el servidor pudo haberla aplicado.
  final bool inDoubt;

  /// Última respuesta que la conservó, si la hubo en este proceso.
  final ReviewWriteFailed? lastFailure;

  PendingReviewOperation _with({bool? inDoubt, ReviewWriteFailed? failure}) =>
      PendingReviewOperation(
        write: write,
        firstSentAt: firstSentAt,
        inDoubt: inDoubt ?? this.inDoubt,
        lastFailure: failure ?? lastFailure,
      );
}

/// Estado de la lectura de las escrituras guardadas de una cuenta.
enum PendingReviewRestoreState {
  /// Todavía no se sabe si la cuenta tiene escrituras guardadas.
  loading,

  /// Ya se leyó.
  ready,

  /// No se pudo leer. Mientras no se sepa, la cuenta no puede iniciar otra
  /// escritura: podría existir una en duda sobre el mismo destino.
  failed,
}

/// Qué hacer con la escritura tras un paso de envío o de consulta (ver
/// [PendingReviewOperations.effectOf]).
enum ReviewWriteEffect {
  /// Tiene resultado final: se retira.
  settle,

  /// Se conserva tal como estaba.
  keep,

  /// Se conserva y queda en duda.
  keepInDoubt,

  /// Se conserva sin duda: el servidor dijo que no la procesó.
  keepNotProcessed,
}

typedef _Step = ({ReviewWriteResult result, ReviewWriteEffect? effect});

/// Escritura en duda que quedó resuelta por su acuse al volver a la
/// aplicación, con el resultado que el acuse registró.
typedef ReviewSettledOnReturn = ({ReviewWrite write, ReviewWriteResult result});

/// Guarda, por cuenta, las escrituras sin resultado conocido, consulta su
/// acuse y envía sus reintentos.
///
/// - Por cuenta se envía o consulta una sola a la vez (ADR-005: «entrega de
///   una operación a la vez por cuenta/dispositivo»).
/// - Mientras una escritura sobre un destino (una revisión, o la fotografía
///   de un registro) no tenga resultado, no se inicia otra sobre ese destino:
///   solo [resolve], con el mismo identificador y contenido.
/// - Las escrituras de una cuenta nunca se exponen a otra. Al cerrar sesión
///   se conservan asociadas a su cuenta.
///
/// Sin [PendingIntentStore] (pruebas de pantallas) viven solo en memoria; la
/// aplicación siempre proporciona uno.
class PendingReviewOperations extends ChangeNotifier {
  PendingReviewOperations({this._store, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  /// Tipo de intención en [PendingIntentStore].
  static const String intentKind = 'review_ops';

  /// Versión del formato guardado.
  static const int _formatVersion = 1;

  final PendingIntentStore? _store;
  final DateTime Function() _now;

  /// Por cuenta y por destino, en el orden en que se iniciaron.
  final Map<String, Map<String, PendingReviewOperation>> _pending = {};

  /// Bytes de las fotografías pendientes, por `operation_id`. Solo en
  /// memoria.
  final Map<String, ProcessedEvidenceImage> _images = {};

  /// Destino con envío o consulta en curso, por cuenta.
  final Map<String, String> _inFlight = {};
  final Map<String, PendingReviewRestoreState> _restored = {};
  final Map<String, Future<void>> _restoring = {};

  /// Destinos cuya escritura en duda se recuperó del teléfono y todavía no
  /// se ha consultado en este proceso, por cuenta.
  final Map<String, Set<String>> _returnChecks = {};
  bool _disposed = false;

  /// Escrituras sin resultado de [accountId] en el rancho [ranchId], en el
  /// orden en que se iniciaron. Solo es definitivo cuando [restoreStateFor]
  /// es [PendingReviewRestoreState.ready].
  List<PendingReviewOperation> pendingFor(
    String accountId, {
    required String ranchId,
  }) => [
    for (final pending
        in _pending[accountId]?.values ?? const <PendingReviewOperation>[])
      if (pending.write.ranchId == ranchId) pending,
  ];

  /// Escritura sin resultado sobre [targetKey], o `null`.
  PendingReviewOperation? pendingOn(String accountId, String targetKey) =>
      _pending[accountId]?[targetKey];

  /// La cuenta tiene un envío o una consulta en curso.
  bool isBusy(String accountId) => _inFlight.containsKey(accountId);

  /// Destino con envío o consulta en curso de [accountId], o `null`.
  String? inFlightTarget(String accountId) => _inFlight[accountId];

  /// El teléfono conserva los bytes de la fotografía de [operationId].
  bool hasImage(String operationId) => _images.containsKey(operationId);

  /// Indica si ya se leyeron las escrituras guardadas de [accountId].
  PendingReviewRestoreState restoreStateFor(String accountId) => _store == null
      ? PendingReviewRestoreState.ready
      : (_restored[accountId] ?? PendingReviewRestoreState.loading);

  /// La cuenta puede iniciar una escritura nueva sobre [targetKey].
  bool canStart(String accountId, String targetKey) =>
      restoreStateFor(accountId) == PendingReviewRestoreState.ready &&
      !isBusy(accountId) &&
      pendingOn(accountId, targetKey) == null;

  /// Lee del teléfono las escrituras guardadas de [accountId].
  ///
  /// No hace nada si ya se leyeron; tras un fallo, vuelve a intentarlo.
  Future<void> restore(String accountId) {
    final store = _store;
    if (store == null ||
        _restored[accountId] == PendingReviewRestoreState.ready) {
      return Future<void>.value();
    }
    return _restoring[accountId] ??= _readStored(store, accountId).whenComplete(
      () {
        _restoring.remove(accountId);
      },
    );
  }

  Future<void> _readStored(PendingIntentStore store, String accountId) async {
    if (_restored[accountId] == PendingReviewRestoreState.failed) {
      _restored[accountId] = PendingReviewRestoreState.loading;
      _notify();
    }
    var state = PendingReviewRestoreState.failed;
    try {
      final text = await store.read(_entry(accountId));
      if (text == null) {
        state = PendingReviewRestoreState.ready;
      } else {
        // Una entrada ilegible no se borra ni se ignora: podría contener una
        // escritura en duda. La lectura queda fallida.
        final stored = _decode(text, accountId);
        if (stored != null) {
          final byTarget = _pending.putIfAbsent(accountId, () => {});
          for (final pending in stored) {
            final targetKey = pending.write.targetKey;
            if (byTarget.containsKey(targetKey)) continue;
            byTarget[targetKey] = pending;
            if (pending.inDoubt) {
              _returnChecks.putIfAbsent(accountId, () => {}).add(targetKey);
            }
          }
          state = PendingReviewRestoreState.ready;
        }
      }
    } on Exception {
      state = PendingReviewRestoreState.failed;
    }
    _restored[accountId] = state;
    _notify();
  }

  List<String> _returnTargets(String accountId, String ranchId) => [
    for (final targetKey in _returnChecks[accountId] ?? const <String>{})
      if (pendingOn(accountId, targetKey) case final pending?
          when pending.inDoubt && pending.write.ranchId == ranchId)
        targetKey,
  ];

  /// [accountId] volvió con escrituras en duda guardadas del rancho
  /// [ranchId] cuyo acuse todavía no se consulta en este proceso.
  bool awaitsReturnCheck(String accountId, {required String ranchId}) =>
      !isBusy(accountId) && _returnTargets(accountId, ranchId).isNotEmpty;

  /// Al volver con escrituras en duda guardadas, consulta el acuse de cada
  /// una una vez, sin que la persona lo pida (ADR-005: «se consulta primero
  /// el acuse. Si existe se aplica su estado»).
  ///
  /// Solo consulta: nunca envía ni reenvía. Si el acuse existe se aplica su
  /// estado y la escritura termina; las demás (sin acuse, acuse en revisión
  /// o consulta fallida) quedan en duda, para que la persona las retome con
  /// [resolve]. Solo consulta las del rancho [ranchId] (el rancho activo):
  /// el resultado de las demás no se muestra fuera de su rancho.
  Future<List<ReviewSettledOnReturn>> checkOnReturn(
    PendingReviewService service, {
    required String accountId,
    required String ranchId,
  }) async {
    final settled = <ReviewSettledOnReturn>[];
    while (!_disposed && !isBusy(accountId)) {
      final targets = _returnTargets(accountId, ranchId);
      if (targets.isEmpty) break;
      final targetKey = targets.first;
      _returnChecks[accountId]!.remove(targetKey);
      final pending = pendingOn(accountId, targetKey)!;
      final result = await _start(accountId, pending, () async {
        final lookup = await _lookup(service, pending);
        return switch (lookup) {
          ReceiptFound() => _applyReceipt(pending.write, lookup),
          ReceiptLookupFailed() => _lookupFailed(lookup),
          ReceiptAbsent() => (
            result: _notResolved,
            effect: ReviewWriteEffect.keep,
          ),
        };
      });
      if (!_disposed && pendingOn(accountId, targetKey) == null) {
        settled.add((write: pending.write, result: result));
      }
    }
    return settled;
  }

  /// Envía [write] en nombre de [accountId].
  ///
  /// Lanza [StateError] si [canStart] es `false` para su destino. Antes de
  /// enviar guarda la intención en el teléfono; si no se puede guardar, no
  /// envía nada y responde [ReviewFailureKind.notSent]. Una [EvidenceUpload]
  /// necesita [image], con exactamente la huella que declara.
  Future<ReviewWriteResult> submit(
    PendingReviewService service, {
    required String accountId,
    required ReviewWrite write,
    ProcessedEvidenceImage? image,
  }) {
    if (!isOperationId(write.operationId)) {
      throw ArgumentError.value(
        write.operationId,
        'operationId',
        'Debe ser un UUID versión 4.',
      );
    }
    if (write is EvidenceUpload &&
        (image == null || image.hash != write.sha256)) {
      throw ArgumentError(
        'La carga necesita exactamente los bytes cuya huella declara.',
      );
    }
    final targetKey = write.targetKey;
    if (!canStart(accountId, targetKey)) {
      throw StateError(
        'La cuenta tiene una escritura en curso o sin resultado sobre este '
        'destino.',
      );
    }
    final pending = PendingReviewOperation(write: write, firstSentAt: _now());
    // Se registra antes de enviar: si la respuesta se pierde, la escritura
    // ya existe fuera de la pantalla.
    _pending.putIfAbsent(accountId, () => {})[targetKey] = pending;
    if (image != null) _images[write.operationId] = image;
    return _start(
      accountId,
      pending,
      // Si no se pudo guardar, nunca salió del teléfono: no queda nada que
      // conservar.
      () => _saveAndSend(
        service,
        accountId,
        pending,
        unsaved: ReviewWriteEffect.settle,
      ),
    );
  }

  /// Retoma la escritura sin resultado sobre [targetKey]. Lanza [StateError]
  /// si no hay ninguna o si la cuenta tiene un envío o una consulta en
  /// curso.
  ///
  /// Si estuvo en duda, consulta primero su acuse: si existe, aplica su
  /// estado y no envía nada; si el servidor confirma que no existe (404),
  /// reenvía la misma operación; si la consulta falla, la conserva y no
  /// envía nada. Si nunca estuvo en duda (el servidor dijo que no la
  /// procesó), reenvía sin consultar: no hay resultado que buscar.
  ///
  /// Una fotografía cuyos bytes ya no están en memoria no se puede reenviar:
  /// si el servidor no tiene constancia de ella, la carga termina con
  /// [ReviewFailureKind.photoNeeded] y la persona la elige otra vez (otros
  /// bytes son otro `file_id` y otra operación, ADR-006).
  Future<ReviewWriteResult> resolve(
    PendingReviewService service, {
    required String accountId,
    required String targetKey,
  }) {
    final pending = pendingOn(accountId, targetKey);
    if (pending == null || isBusy(accountId)) {
      throw StateError('No hay una escritura que retomar sobre este destino.');
    }
    _returnChecks[accountId]?.remove(targetKey);
    return _start(accountId, pending, () async {
      if (pending.inDoubt) {
        final lookup = await _lookup(service, pending);
        switch (lookup) {
          case ReceiptFound():
            return _applyReceipt(pending.write, lookup);
          case ReceiptLookupFailed():
            return _lookupFailed(lookup);
          case ReceiptAbsent():
            // El servidor no tiene resultado: se reenvía la misma operación.
            // Un envío anterior que siguiera en curso queda cubierto por la
            // unicidad central del identificador.
            break;
        }
      }
      if (pending.write is EvidenceUpload &&
          !_images.containsKey(pending.write.operationId)) {
        return (result: _photoNeeded, effect: ReviewWriteEffect.settle);
      }
      return _saveAndSend(
        service,
        accountId,
        pending,
        unsaved: ReviewWriteEffect.keep,
      );
    });
  }

  /// Guarda la intención como en duda y la envía.
  ///
  /// Tras [dispose] no guarda ni envía: este registro ya no es el de la
  /// aplicación. La intención sigue en el teléfono tal como estaba y, al
  /// volver, se consulta su acuse.
  Future<_Step> _saveAndSend(
    PendingReviewService service,
    String accountId,
    PendingReviewOperation pending, {
    required ReviewWriteEffect unsaved,
  }) async {
    if (_disposed) {
      return (result: _abandoned, effect: ReviewWriteEffect.keep);
    }
    if (!await _save(accountId, assumeInDoubt: pending.write.targetKey)) {
      return (result: _notSaved, effect: unsaved);
    }
    if (_disposed) {
      return (result: _abandoned, effect: ReviewWriteEffect.keep);
    }
    return (
      result: await service.send(
        pending.write,
        image: _images[pending.write.operationId],
      ),
      effect: null,
    );
  }

  Future<ReviewWriteResult> _start(
    String accountId,
    PendingReviewOperation pending,
    Future<_Step> Function() work,
  ) {
    _inFlight[accountId] = pending.write.targetKey;
    final future = _run(accountId, pending, work);
    _notify();
    return future;
  }

  Future<ReviewWriteResult> _run(
    String accountId,
    PendingReviewOperation pending,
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
      // Siempre: la escritura nunca se queda «enviando» para siempre y
      // conserva su identificador y contenido.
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

  /// Consulta el acuse. Si el servicio lanza (no debería), cuenta como
  /// consulta fallida: no se sabe si el acuse existe y no se reenvía.
  static Future<ReceiptLookupResult> _lookup(
    PendingReviewService service,
    PendingReviewOperation pending,
  ) async {
    try {
      return await service.lookupReceipt(pending.write.operationId);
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
    result: ReviewWriteFailed(
      kind: ReviewFailureKind.resultUnavailable,
      message: lookup.message,
      supportReference: lookup.supportReference,
    ),
    effect: ReviewWriteEffect.keep,
  );

  /// Aplica el estado del acuse. No envía nada.
  static _Step _applyReceipt(ReviewWrite write, ReceiptFound found) {
    final error = found.error;
    switch (found.receipt.status) {
      case ApiReceiptStatus.confirmed || ApiReceiptStatus.evidencePending:
        // El acuse no trae el recurso: se sabe que se aplicó y las listas se
        // vuelven a consultar.
        return (
          result: switch (write) {
            DuplicateResolution() => const ResolutionApplied(
              confirmedByReceipt: true,
            ),
            EvidenceUpload() => const EvidenceStored(confirmedByReceipt: true),
          },
          effect: ReviewWriteEffect.settle,
        );
      case ApiReceiptStatus.rejected:
        if (error != null && error.code == 'VALIDATION_ERROR') {
          return (
            result: reviewRejectedFrom(details: error.details),
            effect: ReviewWriteEffect.settle,
          );
        }
        return (
          result: ReviewWriteFailed(
            kind: ReviewFailureKind.settledByReceipt,
            message: error == null
                ? _rejectedWithoutDetail
                : describeErrorCode(error.code),
            code: error?.code,
          ),
          effect: ReviewWriteEffect.settle,
        );
      case ApiReceiptStatus.conflict:
        return (
          result: ReviewWriteFailed(
            kind: ReviewFailureKind.settledByReceipt,
            message: error != null && error.code == 'IDEMPOTENCY_CONFLICT'
                ? describeErrorCode(error.code)
                : _conflictReceipt,
            code: error?.code,
          ),
          effect: ReviewWriteEffect.settle,
        );
      case ApiReceiptStatus.underReview:
        return (
          result: const ReviewWriteFailed(
            kind: ReviewFailureKind.underReview,
            message: _underReview,
          ),
          effect: ReviewWriteEffect.keep,
        );
    }
  }

  /// Aplica [step] a [pending], si sigue siendo la escritura registrada para
  /// su destino. Devuelve `true` si cambió lo que debe quedar guardado.
  bool _record(String accountId, PendingReviewOperation pending, _Step step) {
    final targetKey = pending.write.targetKey;
    final current = _pending[accountId]?[targetKey];
    if (current == null ||
        current.write.operationId != pending.write.operationId) {
      return false;
    }
    final result = step.result;
    final failure = result is ReviewWriteFailed ? result : null;
    final effect =
        step.effect ??
        effectOf(
          result,
          wasInDoubt: current.inDoubt,
          keptWhenNotProcessed: current.write.keptWhenNotProcessed,
        );
    switch (effect) {
      case ReviewWriteEffect.settle:
        _pending[accountId]!.remove(targetKey);
        _images.remove(current.write.operationId);
        return true;
      case ReviewWriteEffect.keepInDoubt:
        _pending[accountId]![targetKey] = current._with(
          inDoubt: true,
          failure: failure,
        );
        return true;
      case ReviewWriteEffect.keepNotProcessed:
        _pending[accountId]![targetKey] = current._with(failure: failure);
        // Antes de enviar se guardó como en duda: se reescribe.
        return true;
      case ReviewWriteEffect.keep:
        _pending[accountId]![targetKey] = current._with(failure: failure);
        return false;
    }
  }

  /// Qué hace con la escritura la respuesta de un envío. [wasInDoubt] dice
  /// si algún envío anterior tuvo un resultado desconocido.
  ///
  /// | Respuesta | Nunca en duda | Ya en duda |
  /// |---|---|---|
  /// | 200/201 aplicada | termina | termina |
  /// | 400 `VALIDATION_ERROR` | termina | termina |
  /// | 409 (versión, estado, folio o idempotencia), 413, 415 | termina | termina |
  /// | 403, 404 con el acuse de la operación | termina | termina |
  /// | 403, 404 sin acuse | termina | se conserva en duda |
  /// | 401, 429 | resolución: termina; fotografía: se conserva | se conserva en duda |
  /// | 5xx, transporte, tiempo agotado, fuera de contrato | queda en duda | se conserva |
  ///
  /// - Sobre una escritura en duda, un 401, 403, 404 o 429 habla del reenvío
  ///   y no de lo que pasó con el primer envío, que podía seguir en curso
  ///   cuando se consultó el acuse («un 404 no demuestra que una petición
  ///   previa no siga en curso», ADR-005): se conserva en duda y el
  ///   siguiente reintento vuelve a consultar el acuse.
  /// - Una resolución que nunca estuvo en duda y recibe 401 o 429 termina:
  ///   el servidor dijo que no la procesó y las resoluciones no se guardan
  ///   para después (REGLAS 4.1); la persona decide de nuevo, como una
  ///   operación nueva. Una fotografía se conserva con su `file_id` para
  ///   repetir el mismo envío (ADR-006).
  static ReviewWriteEffect effectOf(
    ReviewWriteResult result, {
    required bool wasInDoubt,
    required bool keptWhenNotProcessed,
  }) {
    switch (result) {
      case ResolutionApplied() || EvidenceStored() || ReviewWriteRejected():
        return ReviewWriteEffect.settle;
      case ReviewWriteFailed(
        :final kind,
        :final statusCode,
        :final acknowledged,
      ):
        switch (kind) {
          case ReviewFailureKind.outcomeUnknown:
            return wasInDoubt
                ? ReviewWriteEffect.keep
                : ReviewWriteEffect.keepInDoubt;
          case ReviewFailureKind.notProcessed:
            if (wasInDoubt) return ReviewWriteEffect.keep;
            return keptWhenNotProcessed
                ? ReviewWriteEffect.keepNotProcessed
                : ReviewWriteEffect.settle;
          case ReviewFailureKind.rejected:
            final aboutResend =
                wasInDoubt &&
                !acknowledged &&
                (statusCode == 403 || statusCode == 404);
            return aboutResend
                ? ReviewWriteEffect.keep
                : ReviewWriteEffect.settle;
          case ReviewFailureKind.notSent ||
              ReviewFailureKind.settledByReceipt ||
              ReviewFailureKind.photoNeeded:
            return ReviewWriteEffect.settle;
          case ReviewFailureKind.resultUnavailable ||
              ReviewFailureKind.underReview:
            return ReviewWriteEffect.keep;
        }
    }
  }

  /// Escribe lo pendiente de [accountId]. Con [assumeInDoubt], el destino
  /// indicado se guarda ya como en duda: si el proceso termina con la
  /// solicitud en vuelo, al volver se consulta su acuse.
  Future<bool> _save(String accountId, {String? assumeInDoubt}) async {
    final store = _store;
    if (store == null) return true;
    final pending = _pending[accountId]?.values.toList() ?? const [];
    try {
      if (pending.isEmpty) {
        await store.delete(_entry(accountId));
      } else {
        await store.write(
          _entry(accountId),
          jsonEncode({
            'format': _formatVersion,
            'account_id': accountId,
            'operations': [
              for (final item in pending)
                {
                  'write': item.write.toJson(),
                  'first_sent_at': item.firstSentAt.toUtc().toIso8601String(),
                  'in_doubt':
                      item.inDoubt || item.write.targetKey == assumeInDoubt,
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

  static String _entry(String accountId) =>
      pendingIntentEntry(kind: intentKind, accountId: accountId);

  /// Lee lo guardado; `null` si no es de esta cuenta, de este formato o no
  /// tiene la forma esperada.
  static List<PendingReviewOperation>? _decode(String text, String accountId) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (json is! Map<String, Object?> ||
        json['format'] != _formatVersion ||
        json['account_id'] != accountId) {
      return null;
    }
    final raw = json['operations'];
    if (raw is! List<Object?>) return null;
    final operations = <PendingReviewOperation>[];
    for (final item in raw) {
      if (item is! Map<String, Object?>) return null;
      final write = ReviewWrite.fromJson(item['write']);
      final sentAt = item['first_sent_at'];
      final inDoubt = item['in_doubt'];
      final firstSentAt = sentAt is String ? DateTime.tryParse(sentAt) : null;
      if (write == null || firstSentAt == null || inDoubt is! bool) {
        return null;
      }
      operations.add(
        PendingReviewOperation(
          write: write,
          firstSentAt: firstSentAt,
          inDoubt: inDoubt,
        ),
      );
    }
    return operations;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _images.clear();
    super.dispose();
  }

  static const ReviewWriteFailed _notSaved = ReviewWriteFailed(
    kind: ReviewFailureKind.notSent,
    message: UserMessage(
      title: 'No se pudo preparar el envío en este teléfono.',
      action:
          'No se envió nada. Intenta de nuevo; si continúa, reinicia la '
          'aplicación.',
    ),
  );

  static const ReviewWriteFailed _abandoned = ReviewWriteFailed(
    kind: ReviewFailureKind.resultUnavailable,
    message: UserMessage(
      title: 'La sesión cambió antes de terminar.',
      action: 'Vuelve a «Pendientes del rancho» para consultar el resultado.',
    ),
  );

  static const ReviewWriteFailed _notResolved = ReviewWriteFailed(
    kind: ReviewFailureKind.resultUnavailable,
    message: UserMessage(
      title: 'El servidor todavía no tiene un resultado.',
      action: 'Toca «Consultar resultado» para retomarlo.',
    ),
  );

  static const ReviewWriteFailed _photoNeeded = ReviewWriteFailed(
    kind: ReviewFailureKind.photoNeeded,
    message: UserMessage(
      title: 'El servidor no tiene constancia de la fotografía.',
      action:
          'El teléfono ya no conserva esa imagen. Elige la fotografía otra '
          'vez para adjuntarla al mismo registro.',
    ),
  );

  static const _Step _unexpectedFailure = (
    result: ReviewWriteFailed(
      kind: ReviewFailureKind.outcomeUnknown,
      message: UserMessage(
        title: 'Ocurrió un problema al enviar.',
        action: 'Consulta el resultado antes de intentarlo de nuevo.',
      ),
    ),
    effect: null,
  );

  static const UserMessage _rejectedWithoutDetail = UserMessage(
    title: 'El servidor no aplicó la operación.',
    action: 'Actualiza la lista para ver cómo quedó el registro.',
  );

  static const UserMessage _conflictReceipt = UserMessage(
    title: 'El servidor registró un conflicto y no aplicó la operación.',
    action: 'Actualiza la lista para revisar la versión actual.',
  );

  static const UserMessage _underReview = UserMessage(
    title: 'El servidor conserva la operación en revisión.',
    action: 'No la envíes de nuevo. Consulta el resultado más tarde.',
  );
}
