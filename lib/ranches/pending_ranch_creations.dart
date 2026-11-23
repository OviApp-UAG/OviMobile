/// Altas de rancho cuyo resultado todavía no se conoce (ADR-005).
///
/// «Al empezar el envío se congela el contenido: un reintento conserva
/// identificador y datos.» El alta en duda no puede vivir dentro del
/// formulario: si la persona sale y vuelve a capturar lo mismo, un
/// `operation_id` nuevo permitiría que el servidor creara dos ranchos. Por eso
/// se guarda aquí, fuera del formulario y por cuenta, mientras la aplicación
/// siga abierta.
///
/// Límite declarado: vive solo en memoria. Si el proceso de la aplicación
/// termina, el alta en duda se pierde; guardarla de forma durable necesita una
/// tabla a nivel de cuenta en la base cifrada (ver README, «Límites de esta
/// entrega»).
library;

import 'package:material_ui/material_ui.dart';

import '../api/operation_id.dart';
import '../api/user_messages.dart';
import 'ranch_models.dart';
import 'ranch_service.dart';

/// Alta de rancho enviada sin resultado final: su identificador, el
/// contenido congelado, el instante del primer envío y si alguna vez tuvo un
/// resultado desconocido.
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
  /// desconocido ([RanchCreationFailureKind.outcomeUnknown]): el servidor
  /// pudo haber creado el rancho. La marca no se borra mientras el alta
  /// exista; solo desaparece con ella, al conocerse el resultado final.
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

/// Guarda, por cuenta, a lo sumo un alta de rancho sin resultado conocido y
/// envía sus reintentos.
///
/// - El alta se registra antes de enviar y solo se retira con un resultado
///   final: creado (201), rechazo de validación (400), conflicto de
///   idempotencia (409) o, si nunca estuvo en duda, otro rechazo conocido
///   (ver [_settles]). 401 y 429 la conservan siempre.
/// - Mientras exista, no se puede iniciar otra alta en esa cuenta: solo
///   reintentar la misma, con el mismo identificador y el mismo contenido.
/// - El alta de una cuenta nunca se expone a otra. Al cerrar sesión se
///   conserva asociada a su cuenta y reaparece solo si esa cuenta vuelve.
/// - El resultado de un envío actualiza el alta de la cuenta que lo hizo,
///   aunque mientras tanto la sesión haya cambiado de cuenta.
class PendingRanchCreations extends ChangeNotifier {
  PendingRanchCreations({DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final Map<String, PendingRanchCreation> _pending = {};
  final Map<String, Future<RanchCreationResult>> _inFlight = {};
  bool _disposed = false;

  /// Alta sin resultado conocido de la cuenta [accountId], o `null`.
  PendingRanchCreation? pendingFor(String accountId) => _pending[accountId];

  /// Envío en curso de la cuenta [accountId], o `null` si no hay ninguno.
  Future<RanchCreationResult>? inFlightFor(String accountId) =>
      _inFlight[accountId];

  /// Empieza el alta de [draft] para [accountId] con un `operation_id` nuevo.
  ///
  /// [draft] debe haber pasado [RanchDraft.validate]. Lanza [StateError] si
  /// la cuenta ya tiene un alta en duda o un envío en curso: en ese caso solo
  /// cabe [retry].
  Future<RanchCreationResult> create(
    RanchService service, {
    required String accountId,
    required RanchDraft draft,
  }) {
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
    return _send(service, accountId, pending);
  }

  /// Reenvía el alta en duda de [accountId] con el mismo identificador y el
  /// mismo contenido. Lanza [StateError] si no hay alta en duda o si ya se
  /// está enviando.
  Future<RanchCreationResult> retry(
    RanchService service, {
    required String accountId,
  }) {
    final pending = _pending[accountId];
    if (pending == null || _inFlight.containsKey(accountId)) {
      throw StateError('No hay un alta de rancho que reintentar.');
    }
    return _send(service, accountId, pending);
  }

  Future<RanchCreationResult> _send(
    RanchService service,
    String accountId,
    PendingRanchCreation pending,
  ) {
    final future = _deliver(service, accountId, pending);
    _inFlight[accountId] = future;
    _notify();
    return future;
  }

  Future<RanchCreationResult> _deliver(
    RanchService service,
    String accountId,
    PendingRanchCreation pending,
  ) async {
    // Si el servicio lanza (no debería), no se sabe qué pasó: se trata como
    // resultado desconocido.
    RanchCreationResult result = _unexpectedFailure;
    try {
      result = await service.createRanch(
        pending.draft,
        operationId: pending.operationId,
      );
    } on Exception {
      result = _unexpectedFailure;
    } finally {
      // Siempre, aunque el servicio lance un [Error]: el alta nunca se queda
      // «enviando» para siempre y conserva su identificador y contenido.
      _inFlight.remove(accountId);
      _record(accountId, pending, result);
      _notify();
    }
    return result;
  }

  /// Aplica [result] al alta [pending] de [accountId], si sigue siendo la
  /// registrada para esa cuenta.
  void _record(
    String accountId,
    PendingRanchCreation pending,
    RanchCreationResult result,
  ) {
    final current = _pending[accountId];
    if (current == null || current.operationId != pending.operationId) {
      return;
    }
    if (_settles(result, wasInDoubt: current.inDoubt)) {
      _pending.remove(accountId);
    } else if (result case RanchCreationFailed(outcomeUnknown: true)) {
      _pending[accountId] = current._markedInDoubt();
    }
  }

  /// Indica si [result] da por terminada el alta. [wasInDoubt] dice si
  /// algún envío anterior de esta alta tuvo un resultado desconocido.
  ///
  /// | Respuesta | Nunca en duda | Ya en duda |
  /// |---|---|---|
  /// | 201 | termina | termina |
  /// | 400 `VALIDATION_ERROR`, 409 `IDEMPOTENCY_CONFLICT` | termina | termina |
  /// | 401, 429 | se conserva | se conserva |
  /// | otro 4xx | termina | se conserva en duda |
  /// | 5xx, transporte, tiempo agotado, fuera de contrato | se conserva | se conserva |
  ///
  /// - `400 VALIDATION_ERROR` y `409 IDEMPOTENCY_CONFLICT` responden sobre
  ///   esta operación: el servidor ya fijó su resultado para este
  ///   identificador y reintentar con él daría siempre lo mismo. El aviso
  ///   del conflicto pide revisar lo registrado antes de capturar de nuevo.
  /// - 401 y 429: el servidor no procesó la solicitud; se repite la misma.
  /// - Otro 4xx sobre un alta en duda (403, 404…) solo dice que este envío
  ///   no aplicó el cambio; el primero pudo haber creado el rancho. Retirarla
  ///   permitiría capturar de nuevo con otro identificador y crear dos.
  static bool _settles(
    RanchCreationResult result, {
    required bool wasInDoubt,
  }) => switch (result) {
    RanchCreated() || RanchRejected() || RanchCreationConflict() => true,
    RanchCreationFailed(:final kind) => switch (kind) {
      RanchCreationFailureKind.knownRejection => !wasInDoubt,
      RanchCreationFailureKind.retryLater ||
      RanchCreationFailureKind.outcomeUnknown => false,
    },
  };

  static const RanchCreationFailed _unexpectedFailure = RanchCreationFailed(
    message: UserMessage(
      title: 'Ocurrió un problema al enviar los datos.',
      action: 'Intenta de nuevo.',
    ),
    kind: RanchCreationFailureKind.outcomeUnknown,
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
