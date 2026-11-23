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

/// Alta de rancho enviada sin resultado conocido: su identificador, el
/// contenido congelado y el instante del primer envío.
final class PendingRanchCreation {
  const PendingRanchCreation({
    required this.operationId,
    required this.draft,
    required this.firstSentAt,
  });

  /// Identificador de la intención. Todo reintento lo conserva.
  final String operationId;

  /// Contenido tal como se envió la primera vez. No cambia.
  final RanchDraft draft;

  /// Momento en que empezó el primer envío.
  final DateTime firstSentAt;
}

/// Guarda, por cuenta, a lo sumo un alta de rancho sin resultado conocido y
/// envía sus reintentos.
///
/// - El alta se registra antes de enviar y solo se retira con un resultado
///   conocido: creado (201), rechazo conocido (400 de validación u otro 4xx
///   que no aplicó el cambio) o conflicto de idempotencia (ver
///   [_settles]).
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
    RanchCreationResult result;
    try {
      result = await service.createRanch(
        pending.draft,
        operationId: pending.operationId,
      );
    } on Exception {
      // El servicio no debería lanzar; si lo hace, no se sabe qué pasó.
      result = const RanchCreationFailed(
        message: UserMessage(
          title: 'Ocurrió un problema al enviar los datos.',
          action: 'Intenta de nuevo.',
        ),
        outcomeUnknown: true,
      );
    }
    _inFlight.remove(accountId);
    if (_settles(result) && identical(_pending[accountId], pending)) {
      _pending.remove(accountId);
    }
    _notify();
    return result;
  }

  /// Indica si [result] da por terminada el alta en duda.
  ///
  /// - Creado o rechazo conocido: el resultado se sabe.
  /// - `409 IDEMPOTENCY_CONFLICT` ([RanchCreationConflict]): no dice si el
  ///   rancho existe, pero el servidor ya fijó para este identificador el
  ///   resultado del primer envío; reintentar con él daría siempre el mismo
  ///   409. Se retira, y el aviso pide revisar lo registrado antes de
  ///   capturar de nuevo.
  /// - Resultado desconocido: se conserva para reintentar.
  static bool _settles(RanchCreationResult result) => switch (result) {
    RanchCreated() || RanchRejected() || RanchCreationConflict() => true,
    RanchCreationFailed(:final outcomeUnknown) => !outcomeUnknown,
  };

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
