/// Altas de animales cuyo resultado todavía no se conoce (ADR-005).
///
/// «Al empezar el envío se congela el contenido: un reintento conserva
/// identificador y datos.» Un alta en duda no puede vivir en el formulario:
/// si la persona sale y vuelve a capturar el mismo animal, un `operation_id`
/// nuevo permitiría al servidor registrarlo dos veces. Por eso se guarda
/// aquí, fuera del `MaterialApp` (todo cambio de sesión reinicia el
/// navegador, MOB-006), por cuenta y rancho.
///
/// Límite declarado: vive solo en memoria. Si el proceso termina, el alta en
/// duda se pierde; guardarla de forma durable requiere coordinar el esquema
/// local de MOB-006 (ver README, «Límites de esta entrega» de MOB-010).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../api/operation_id.dart';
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

/// Altas en duda por cuenta y rancho, con sus reintentos.
///
/// - Se registra antes de enviar y solo se retira con un resultado que la
///   termina (ver [settles]): registrado, en revisión, rechazo de los datos,
///   `IDEMPOTENCY_CONFLICT` o, si nunca estuvo en duda, otro rechazo 4xx.
/// - `401` y `429` la conservan: el servidor no procesó la solicitud.
/// - Reintentar usa siempre el mismo `operation_id` y el mismo borrador.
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

  /// Reenvía el alta en duda [operationId] de esa cuenta y rancho con el
  /// mismo identificador y contenido. Lanza [StateError] si no existe o si
  /// ya se está enviando.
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
    return _send(service, pending);
  }

  Future<AnimalRegistrationResult> _send(
    AnimalService service,
    PendingAnimalRegistration pending,
  ) {
    // Se marca en curso antes de llamar al servicio: si este falla sin
    // esperar, `_deliver` ya encuentra la marca y la retira.
    final sending = Completer<AnimalRegistrationResult>();
    _inFlight[pending.operationId] = sending.future;
    _notify();
    unawaited(
      _deliver(
        service,
        pending,
      ).then(sending.complete, onError: sending.completeError),
    );
    return sending.future;
  }

  Future<AnimalRegistrationResult> _deliver(
    AnimalService service,
    PendingAnimalRegistration pending,
  ) async {
    AnimalRegistrationResult result = _thrownResult;
    try {
      result = await service.registerAnimal(
        ranchId: pending.ranchId,
        draft: pending.draft,
        operationId: pending.operationId,
        responsibleId: pending.accountId,
      );
    } on Exception {
      // El servicio no debería lanzar; si lo hace, no se sabe qué pasó.
      result = _thrownResult;
    } finally {
      // También ante un `Error`: el alta nunca se queda «Enviando» para
      // siempre. Queda en duda y el `Error` sigue su curso.
      _inFlight.remove(pending.operationId);
      _apply(pending, result);
      _notify();
    }
    return result;
  }

  void _apply(
    PendingAnimalRegistration pending,
    AnimalRegistrationResult result,
  ) {
    if (settles(result, inDoubt: pending.inDoubt)) {
      _pending.removeWhere((item) => identical(item, pending));
      return;
    }
    if (result case final AnimalRegistrationFailed failure) {
      pending._lastFailure = failure;
      if (failure.outcomeUnknown) pending._inDoubt = true;
    }
  }

  /// Resultado cuando el servicio lanza: no se sabe qué pasó.
  static const _thrownResult = AnimalRegistrationFailed(
    message: UserMessage(
      title: 'Ocurrió un problema al enviar los datos.',
      action: 'Intenta de nuevo.',
    ),
    kind: AnimalRegistrationFailureKind.outcomeUnknown,
  );

  /// Indica si [result] termina el alta. [inDoubt] dice si el alta ya tuvo
  /// antes un resultado desconocido.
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
  /// duda no dice si el primer envío se aplicó: se conserva.
  static bool settles(
    AnimalRegistrationResult result, {
    required bool inDoubt,
  }) => switch (result) {
    AnimalRegistered() ||
    AnimalRegistrationUnderReview() ||
    AnimalRegistrationRejected() ||
    AnimalRegistrationConflict() => true,
    AnimalRegistrationFailed(:final kind) => switch (kind) {
      AnimalRegistrationFailureKind.outcomeUnknown => false,
      AnimalRegistrationFailureKind.notProcessed => false,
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
