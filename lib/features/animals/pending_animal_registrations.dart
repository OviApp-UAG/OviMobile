/// Altas de animales cuyo resultado todavía no se conoce (ADR-005).
///
/// «Al empezar el envío se congela el contenido: un reintento conserva
/// identificador y datos.» Un alta en duda no puede vivir en el formulario:
/// si la persona sale y vuelve a capturar el mismo animal, un `operation_id`
/// nuevo permitiría al servidor registrarlo dos veces. Por eso se guarda
/// aquí, fuera del `MaterialApp` (todo cambio de sesión reinicia el
/// navegador, MOB-006), por cuenta y rancho.
///
/// Un alta en duda nunca se reenvía sin consultar antes su acuse (ADR-005,
/// «Reintentos»): si el acuse existe se aplica su estado, y si confirma el
/// alta se recupera la ficha del animal que identifica; solo si el servidor
/// confirma que no existe (404) se reenvía la misma operación; si la
/// consulta falla, el alta se conserva y se espera.
///
/// Límite declarado: vive solo en memoria. Si el proceso termina, el alta en
/// duda se pierde; guardarla de forma durable requiere coordinar el esquema
/// local de MOB-006 (ver README, «Límites de esta entrega» de MOB-010).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../api/api_result.dart';
import '../../api/operation_id.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import 'animal_draft.dart';
import 'animal_service.dart';

/// Alta enviada que todavía no tiene un resultado que la termine.
final class PendingAnimalRegistration {
  PendingAnimalRegistration({
    required this.operationId,
    required this.accountId,
    required this.ranchId,
    required this.draft,
    required this.firstSentAt,
  });

  /// Identificador de la intención. Todo reintento lo conserva.
  final String operationId;

  /// Cuenta que la envió; solo ella la ve y la reintenta.
  final String accountId;

  /// Rancho en el que se registra; solo se ve con ese rancho activo.
  final String ranchId;

  /// Contenido tal como se envió la primera vez. No cambia.
  final AnimalRegistrationDraft draft;

  /// Momento en que empezó el primer envío.
  final DateTime firstSentAt;

  bool _inDoubt = false;
  AnimalRegistrationFailed? _lastFailure;

  /// `true` si algún envío de esta alta tuvo un resultado desconocido. Desde
  /// entonces ninguna respuesta que no la termine dice qué pasó con aquel
  /// envío. La marca solo desaparece con el alta.
  bool get inDoubt => _inDoubt;

  /// Última respuesta que la conservó, o `null` si todavía no hay ninguna
  /// (por ejemplo, durante el primer envío).
  AnimalRegistrationFailed? get lastFailure => _lastFailure;
}

/// Se lanza al intentar empezar un alta con un folio que ya tiene un alta en
/// duda o en curso en el mismo rancho y la misma cuenta.
final class FolioAwaitingResult implements Exception {
  const FolioAwaitingResult();
}

/// Paso de envío o de consulta: su resultado y, si el paso ya lo sabe, si
/// termina el alta. Con `settles: null` lo decide
/// [PendingAnimalRegistrations.settles].
typedef _Step = ({AnimalRegistrationResult result, bool? settles});

/// Altas en duda por cuenta y rancho, con la consulta de su acuse y sus
/// reintentos.
///
/// - Se registra antes de enviar y solo se retira con un resultado que la
///   termina (ver [settles]): registrado, en revisión, rechazo de los datos,
///   `IDEMPOTENCY_CONFLICT`, un acuse que la resuelve o, si nunca estuvo en
///   duda, otro rechazo 4xx.
/// - `401` y `429` la conservan: el servidor no procesó la solicitud.
/// - [retry] de un alta en duda consulta primero su acuse y solo reenvía si
///   el servidor confirma que no existe.
/// - Todo reenvío usa el mismo `operation_id` y el mismo borrador.
/// - Mientras exista un alta en duda o en curso con un folio (normalizado)
///   en un rancho, esa cuenta no puede empezar otra con ese folio en ese
///   rancho. Con otro folio, o en otro rancho, sí.
/// - Nunca se expone a otra cuenta ni a otro rancho. Al cerrar sesión se
///   conserva ligada a su cuenta.
/// - El resultado de un envío actualiza el alta de su cuenta y rancho aunque
///   la sesión haya cambiado mientras tanto.
class PendingAnimalRegistrations extends ChangeNotifier {
  PendingAnimalRegistrations({DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final List<PendingAnimalRegistration> _pending = [];
  final Map<String, Future<AnimalRegistrationResult>> _inFlight = {};

  /// Altas cuyo trabajo en curso es una consulta (del acuse o de la ficha
  /// que confirma), no un envío.
  final Set<String> _consulting = {};
  bool _disposed = false;

  /// Altas en duda (incluidas las que se están enviando) de [accountId] en
  /// [ranchId], en el orden en que se enviaron.
  List<PendingAnimalRegistration> pendingFor(
    String accountId,
    String ranchId,
  ) => List.unmodifiable([
    for (final item in _pending)
      if (item.accountId == accountId && item.ranchId == ranchId) item,
  ]);

  /// Alta en duda con [operationId] de esa cuenta y rancho, o `null`.
  PendingAnimalRegistration? find(
    String accountId,
    String ranchId,
    String operationId,
  ) {
    for (final item in _pending) {
      if (item.operationId == operationId &&
          item.accountId == accountId &&
          item.ranchId == ranchId) {
        return item;
      }
    }
    return null;
  }

  /// Envío en curso de [operationId], o `null`.
  Future<AnimalRegistrationResult>? inFlight(String operationId) =>
      _inFlight[operationId];

  /// Indica si lo que está en curso para [operationId] es la consulta de su
  /// acuse (o de la ficha que el acuse confirma). `false` mientras se envía
  /// o se reenvía el alta, y cuando no hay nada en curso.
  bool isConsulting(String operationId) => _consulting.contains(operationId);

  /// Indica si hay un alta en duda o en curso con el folio [folio]
  /// (comparado normalizado) para esa cuenta y rancho.
  bool folioAwaitingResult(String accountId, String ranchId, String folio) {
    final normalized = folio.trim().toUpperCase();
    return _pending.any(
      (item) =>
          item.accountId == accountId &&
          item.ranchId == ranchId &&
          item.draft.normalizedFolio == normalized,
    );
  }

  /// Empieza el alta de [draft] con un `operation_id` nuevo. [draft] debe
  /// haber pasado la validación. Lanza [FolioAwaitingResult] si ese folio ya
  /// tiene un alta en duda en el mismo rancho y cuenta.
  Future<AnimalRegistrationResult> register(
    AnimalService service, {
    required String accountId,
    required String ranchId,
    required AnimalRegistrationDraft draft,
  }) {
    if (folioAwaitingResult(accountId, ranchId, draft.folio)) {
      throw const FolioAwaitingResult();
    }
    final pending = PendingAnimalRegistration(
      operationId: newOperationId(),
      accountId: accountId,
      ranchId: ranchId,
      draft: draft,
      firstSentAt: _now(),
    );
    // Se registra antes de enviar: si la respuesta se pierde, el alta ya
    // existe fuera del formulario.
    _pending.add(pending);
    return _send(service, pending);
  }

  /// Retoma el alta conservada [operationId] de esa cuenta y rancho. Lanza
  /// [StateError] si no existe o si ya hay un envío o una consulta en curso.
  ///
  /// - Alta en duda: consulta primero su acuse (ADR-005, «Reintentos»). Si
  ///   existe, aplica su estado y no envía nada; si el servidor confirma que
  ///   no existe (404), reenvía la misma operación, con el mismo
  ///   identificador y contenido; si la consulta falla, conserva el alta y
  ///   no envía nada.
  /// - Alta que el servidor dijo no haber procesado (401 o 429) y que nunca
  ///   estuvo en duda: no hay resultado que consultar; reenvía la misma
  ///   operación.
  Future<AnimalRegistrationResult> retry(
    AnimalService service, {
    required String accountId,
    required String ranchId,
    required String operationId,
  }) {
    final pending = find(accountId, ranchId, operationId);
    if (pending == null || _inFlight.containsKey(operationId)) {
      throw StateError('No hay un alta de animal que reintentar.');
    }
    if (!pending.inDoubt) {
      return _start(pending, () => _post(service, pending));
    }
    // Mientras dura la consulta nada sale hacia `POST R/animals/`: la
    // interfaz lo dice con [isConsulting] desde el primer aviso.
    _consulting.add(operationId);
    return _start(pending, () => _resolve(service, pending));
  }

  Future<AnimalRegistrationResult> _send(
    AnimalService service,
    PendingAnimalRegistration pending,
  ) => _start(pending, () => _post(service, pending));

  Future<AnimalRegistrationResult> _start(
    PendingAnimalRegistration pending,
    Future<_Step> Function() work,
  ) {
    // Se marca en curso antes de llamar al servicio: si este falla sin
    // esperar, `_run` ya encuentra la marca y la retira.
    final running = Completer<AnimalRegistrationResult>();
    _inFlight[pending.operationId] = running.future;
    _notify();
    unawaited(
      _run(
        pending,
        work,
      ).then(running.complete, onError: running.completeError),
    );
    return running.future;
  }

  Future<AnimalRegistrationResult> _run(
    PendingAnimalRegistration pending,
    Future<_Step> Function() work,
  ) async {
    _Step step = _thrownStep;
    try {
      step = await work();
    } on Exception {
      // El servicio no debería lanzar; si lo hace, no se sabe qué pasó.
      step = _thrownStep;
    } finally {
      // También ante un `Error`: el alta nunca se queda «Enviando» para
      // siempre. Queda en duda y el `Error` sigue su curso.
      _inFlight.remove(pending.operationId);
      _consulting.remove(pending.operationId);
      _apply(pending, step);
      _notify();
    }
    return step.result;
  }

  /// Envía el alta con su identificador y su contenido congelados.
  static Future<_Step> _post(
    AnimalService service,
    PendingAnimalRegistration pending,
  ) async => (
    result: await service.registerAnimal(
      ranchId: pending.ranchId,
      draft: pending.draft,
      operationId: pending.operationId,
      responsibleId: pending.accountId,
    ),
    settles: null,
  );

  /// ADR-005, «Reintentos»: consulta el acuse antes de reenviar.
  Future<_Step> _resolve(
    AnimalService service,
    PendingAnimalRegistration pending,
  ) async {
    final lookup = await _lookup(service, pending);
    switch (lookup) {
      case ReceiptFound():
        return _applyReceipt(service, pending, lookup);
      case ReceiptAbsent():
        // El servidor no tiene resultado: se reenvía la misma operación. Un
        // envío anterior que siguiera en curso queda cubierto por la
        // unicidad central del identificador.
        _consulting.remove(pending.operationId);
        _notify();
        return _post(service, pending);
      case ReceiptLookupFailed():
        // No se sabe si el acuse existe: se conserva y no se envía nada.
        return (
          result: AnimalRegistrationFailed(
            message: lookup.message,
            kind: AnimalRegistrationFailureKind.resultUnavailable,
            supportReference: lookup.supportReference,
          ),
          settles: false,
        );
    }
  }

  /// Consulta el acuse. Si el servicio lanza (no debería), cuenta como
  /// consulta fallida: no se sabe si el acuse existe y no se reenvía.
  static Future<ReceiptLookupResult> _lookup(
    AnimalService service,
    PendingAnimalRegistration pending,
  ) async {
    try {
      return await service.lookupRegistration(pending.operationId);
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

  /// Aplica el estado del acuse al alta. Nunca envía el alta de nuevo; un
  /// acuse siempre la termina, porque habla de la operación completa.
  static Future<_Step> _applyReceipt(
    AnimalService service,
    PendingAnimalRegistration pending,
    ReceiptFound found,
  ) async {
    final receipt = found.receipt;
    final folio = pending.draft.trimmedFolio;
    switch (receipt.status) {
      case ApiReceiptStatus.confirmed || ApiReceiptStatus.evidencePending:
        final animalId = receipt.resourceId;
        if (animalId == null) {
          // El alta se aplicó, pero el acuse no identifica al animal:
          // `resource_id` es anulable (ADR-005, «Acuse y estados») y el
          // canal restringido lo omite. No se afirma por qué falta.
          return (
            result: AnimalRegistrationConfirmed(
              folio: folio,
              recordWithheld: true,
            ),
            settles: true,
          );
        }
        // El acuse no trae el expediente: la ficha se consulta por el
        // animal que identifica.
        final detail = await _fetchRecord(service, pending, animalId);
        return (
          result: switch (detail) {
            AnimalDetailLoaded(:final animal) => AnimalRegistered(
              animal: animal,
            ),
            AnimalDetailFailed(:final supportReference) =>
              AnimalRegistrationConfirmed(
                folio: folio,
                recordWithheld: false,
                supportReference: supportReference,
              ),
          },
          settles: true,
        );
      case ApiReceiptStatus.underReview:
        return (
          result: AnimalRegistrationUnderReview(folio: folio),
          settles: true,
        );
      case ApiReceiptStatus.rejected || ApiReceiptStatus.conflict:
        return (
          result: _notApplied(pending, receipt.status, found.error),
          settles: true,
        );
    }
  }

  /// Ficha del animal que confirma el acuse. Si el servicio lanza (no
  /// debería), el alta sigue confirmada; solo falta su ficha.
  static Future<AnimalDetailResult> _fetchRecord(
    AnimalService service,
    PendingAnimalRegistration pending,
    String animalId,
  ) async {
    try {
      return await service.fetchAnimal(
        ranchId: pending.ranchId,
        animalId: animalId,
      );
    } on Exception {
      return const AnimalDetailFailed(
        message: UserMessage(
          title: 'Ocurrió un problema al consultar la ficha.',
          action: 'Intenta de nuevo.',
        ),
      );
    }
  }

  /// Resultado de un acuse `REJECTED` o `CONFLICT`: el servidor conserva la
  /// captura sin aplicarla, con el error de ADR-002 de su primer resultado.
  static AnimalRegistrationResult _notApplied(
    PendingAnimalRegistration pending,
    ApiReceiptStatus status,
    ReceiptError? error,
  ) {
    switch (error?.code) {
      case 'VALIDATION_ERROR':
        return animalRejectedFrom(
          message: error!.message,
          details: error.details,
          draft: pending.draft,
        );
      case 'ANIMAL_FOLIO_CONFLICT':
        return const AnimalRegistrationRejected(
          fieldMessages: {AnimalFormField.folio: folioTakenMessage},
          folioConflict: true,
        );
    }
    if (status == ApiReceiptStatus.conflict) {
      // Conflicto de estado, de versión o de idempotencia: no se afirma si
      // el animal existe; se pide revisar la lista antes de capturar.
      return AnimalRegistrationConflict(
        message: error == null
            ? _conflictReceipt
            : describeErrorCode(error.code),
      );
    }
    return AnimalRegistrationFailed(
      message: error == null
          ? _rejectedWithoutDetail
          : describeErrorCode(error.code),
      kind: AnimalRegistrationFailureKind.knownRejection,
    );
  }

  void _apply(PendingAnimalRegistration pending, _Step step) {
    final result = step.result;
    if (step.settles ?? settles(result, inDoubt: pending.inDoubt)) {
      _pending.removeWhere((item) => identical(item, pending));
      return;
    }
    if (result case final AnimalRegistrationFailed failure) {
      pending._lastFailure = failure;
      if (failure.outcomeUnknown) pending._inDoubt = true;
    }
  }

  /// Resultado cuando el servicio lanza: no se sabe qué pasó.
  static const _Step _thrownStep = (
    result: AnimalRegistrationFailed(
      message: UserMessage(
        title: 'Ocurrió un problema al enviar los datos.',
        action: 'Intenta de nuevo.',
      ),
      kind: AnimalRegistrationFailureKind.outcomeUnknown,
    ),
    settles: null,
  );

  static const UserMessage _rejectedWithoutDetail = UserMessage(
    title: 'El servidor rechazó el alta del animal.',
    action: 'Revisa los datos e intenta de nuevo.',
  );

  static const UserMessage _conflictReceipt = UserMessage(
    title: 'El servidor conservó la captura con un conflicto y no la aplicó.',
    action: 'Si el problema continúa, avisa a soporte.',
  );

  /// Indica si la respuesta [result] de un envío (`POST R/animals/`) termina
  /// el alta. [inDoubt] dice si el alta ya tuvo antes un resultado
  /// desconocido.
  ///
  /// Sobre un alta en duda, el envío solo ocurre después de que la consulta
  /// del acuse respondió 404. Los resultados que vienen de un acuse, o de no
  /// haber podido consultarlo, fijan su propio efecto en [_applyReceipt] y
  /// [_resolve]: un acuse siempre termina el alta y una consulta fallida
  /// siempre la conserva.
  ///
  /// | Respuesta | Nunca estuvo en duda | Alta en duda |
  /// |---|---|---|
  /// | 201 / 202 con acuse válido | termina | termina |
  /// | 400, 409 de folio o de idempotencia | termina | termina |
  /// | 401 y 429 | se conserva | se conserva |
  /// | otros 4xx (403, 404, 409 de estado…) | termina | se conserva |
  /// | 5xx, transporte, fuera de contrato | se conserva (en duda) | se conserva |
  ///
  /// `409 IDEMPOTENCY_CONFLICT` responde sobre esta operación: reintentar
  /// con ese identificador daría siempre el mismo 409, así que se retira y
  /// el formulario pide revisar lo registrado. Un 403 o 404 sobre un alta en
  /// duda no dice si el primer envío se aplicó: se conserva, y la siguiente
  /// consulta del acuse dirá si aquel envío llegó.
  static bool settles(
    AnimalRegistrationResult result, {
    required bool inDoubt,
  }) => switch (result) {
    AnimalRegistered() ||
    AnimalRegistrationConfirmed() ||
    AnimalRegistrationUnderReview() ||
    AnimalRegistrationRejected() ||
    AnimalRegistrationConflict() => true,
    AnimalRegistrationFailed(:final kind) => switch (kind) {
      AnimalRegistrationFailureKind.outcomeUnknown => false,
      AnimalRegistrationFailureKind.notProcessed => false,
      AnimalRegistrationFailureKind.resultUnavailable => false,
      AnimalRegistrationFailureKind.knownRejection => !inDoubt,
    },
  };

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Expone [PendingAnimalRegistrations] a los widgets descendientes.
class PendingAnimalRegistrationsScope
    extends InheritedNotifier<PendingAnimalRegistrations> {
  const PendingAnimalRegistrationsScope({
    super.key,
    required PendingAnimalRegistrations registrations,
    required super.child,
  }) : super(notifier: registrations);

  static PendingAnimalRegistrations? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PendingAnimalRegistrationsScope>()
      ?.notifier;
}
