/// Capturas de sanidad confirmadas en el teléfono cuyo resultado todavía no
/// se conoce (ADR-005).
///
/// «Al empezar el envío se congela el contenido: un reintento conserva
/// identificador y datos.» La captura se registra aquí antes de enviarse,
/// fuera del `MaterialApp` (todo cambio de sesión reinicia el navegador,
/// MOB-006), por cuenta y rancho. Sin conexión se conserva igual, con su
/// identificador y su contenido, y se entrega después.
///
/// Una captura en duda nunca se reenvía sin consultar antes su acuse
/// (ADR-005, «Reintentos»): si el acuse existe se aplica su estado; solo si
/// el servidor confirma que no existe (404) se reenvía la misma operación;
/// si la consulta falla, la captura se conserva y se espera. Un lote es una
/// sola operación: reenviarlo no lo aplica dos veces.
///
/// Límite declarado: vive solo en memoria. Guardarla de forma durable es
/// encolarla en la base cifrada (`TREATMENT_CREATE` y
/// `TREATMENT_BATCH_CREATE`), que hoy no admite esos tipos; ver
/// `docs/MOB-025.md` y `health_queue_operation.dart`.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../api/api_result.dart';
import '../../api/contract_reader.dart';
import '../../api/operation_id.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import 'health_models.dart';
import 'health_service.dart';

/// Captura confirmada que todavía no tiene un resultado que la termine.
final class PendingHealthCapture {
  PendingHealthCapture({
    required this.operationId,
    required this.accountId,
    required this.capture,
    required this.confirmedAt,
  });

  /// Identificador de la intención. Todo reintento lo conserva.
  final String operationId;

  /// Cuenta que la confirmó; solo ella la ve y la reintenta.
  final String accountId;

  /// Contenido tal como se confirmó. No cambia.
  final HealthCapture capture;

  /// Momento en que la persona la confirmó.
  final DateTime confirmedAt;

  /// Rancho de la captura; solo se ve con ese rancho activo.
  String get ranchId => capture.ranchId;

  bool _inDoubt = false;
  HealthCaptureFailed? _lastFailure;

  /// `true` si algún envío tuvo un resultado desconocido. Desde entonces
  /// ninguna respuesta que no la termine dice qué pasó con aquel envío.
  bool get inDoubt => _inDoubt;

  /// Última respuesta que la conservó, o `null` durante el primer envío.
  HealthCaptureFailed? get lastFailure => _lastFailure;
}

/// Captura que terminó sin aplicarse (rechazo o conflicto) después de haber
/// estado pendiente. Sigue visible, con su contenido y su motivo, hasta que
/// la persona la descarta (ADR-005: «los rechazos o conflictos siguen
/// visibles hasta resolverse»; reglas 4.4: «se conserva el motivo y el
/// siguiente paso»).
final class ClosedHealthCapture {
  const ClosedHealthCapture({required this.pending, required this.result});

  /// La captura tal como se confirmó, con su identificador.
  final PendingHealthCapture pending;

  /// Rechazo o conflicto que la terminó.
  final HealthSubmitResult result;
}

/// Paso de envío o de consulta: su resultado y, si el paso ya lo sabe, si
/// termina la captura. Con `settles: null` lo decide
/// [PendingHealthCaptures.settles].
typedef _Step = ({HealthSubmitResult result, bool? settles});

/// Capturas pendientes por cuenta y rancho, con la consulta de su acuse y
/// sus reintentos.
///
/// - Se registra antes de enviar y solo se retira con un resultado que la
///   termina (ver [settles]).
/// - `401` y `429` la conservan: el servidor no procesó la solicitud.
/// - [retry] de una captura en duda consulta primero su acuse y solo
///   reenvía si el servidor confirma que no existe.
/// - Todo reenvío usa el mismo `operation_id` y la misma captura.
/// - Nunca se expone a otra cuenta ni a otro rancho. Al cerrar sesión se
///   conserva ligada a su cuenta.
class PendingHealthCaptures extends ChangeNotifier {
  PendingHealthCaptures({DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final List<PendingHealthCapture> _pending = [];
  final List<ClosedHealthCapture> _closed = [];
  final Map<String, Future<HealthSubmitResult>> _inFlight = {};

  /// Capturas cuyo trabajo en curso es la consulta del acuse, no un envío.
  final Set<String> _consulting = {};
  bool _disposed = false;

  /// Capturas pendientes de [accountId] en [ranchId], en el orden en que se
  /// confirmaron.
  List<PendingHealthCapture> pendingFor(String accountId, String ranchId) =>
      List.unmodifiable([
        for (final item in _pending)
          if (item.accountId == accountId && item.ranchId == ranchId) item,
      ]);

  /// Capturas de [accountId] en [ranchId] que terminaron sin aplicarse tras
  /// haber estado pendientes y que la persona todavía no descarta.
  List<ClosedHealthCapture> closedFor(String accountId, String ranchId) =>
      List.unmodifiable([
        for (final item in _closed)
          if (item.pending.accountId == accountId &&
              item.pending.ranchId == ranchId)
            item,
      ]);

  /// Retira [closed] de la lista: la persona ya la vio.
  void dismiss(ClosedHealthCapture closed) {
    if (_closed.remove(closed)) _notify();
  }

  /// Captura pendiente [operationId] de esa cuenta y rancho, o `null`.
  PendingHealthCapture? find(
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

  /// Indica si hay un envío o una consulta en curso para [operationId].
  bool isBusy(String operationId) => _inFlight.containsKey(operationId);

  /// Indica si lo que está en curso para [operationId] es la consulta de
  /// su acuse. `false` mientras se envía o reenvía.
  bool isConsulting(String operationId) => _consulting.contains(operationId);

  /// Registra [capture] como confirmada y la envía.
  ///
  /// [operationId] permite que la identidad la asigne la cola local cuando
  /// la captura se encola (`OperationQueue.prepare`); sin él se genera aquí,
  /// una sola vez.
  Future<HealthSubmitResult> submit(
    HealthService service, {
    required String accountId,
    required HealthCapture capture,
    String? operationId,
  }) {
    final id = operationId ?? newOperationId();
    if (!isOperationId(id) || _pending.any((item) => item.operationId == id)) {
      throw ArgumentError.value(id, 'operationId', 'No válido o repetido.');
    }
    final pending = PendingHealthCapture(
      operationId: id,
      accountId: accountId,
      capture: capture,
      confirmedAt: _now(),
    );
    // Se registra antes de enviar: si la respuesta se pierde o no hay
    // conexión, la captura ya existe fuera del formulario.
    _pending.add(pending);
    return _start(pending, () => _post(service, pending));
  }

  /// Retoma la captura pendiente [operationId] de esa cuenta y rancho.
  /// Lanza [StateError] si no existe o si ya hay un envío o una consulta en
  /// curso.
  ///
  /// - En duda: consulta primero su acuse. Si existe, aplica su estado y no
  ///   envía nada; con 404 reenvía la misma operación; si la consulta
  ///   falla, conserva la captura y no envía nada.
  /// - Si el servidor dijo no haberla procesado (401 o 429) y nunca estuvo
  ///   en duda, no hay resultado que consultar: reenvía la misma operación.
  Future<HealthSubmitResult> retry(
    HealthService service, {
    required String accountId,
    required String ranchId,
    required String operationId,
  }) {
    final pending = find(accountId, ranchId, operationId);
    if (pending == null || _inFlight.containsKey(operationId)) {
      throw StateError('No hay una captura de sanidad que reintentar.');
    }
    if (!pending.inDoubt) {
      return _start(pending, () => _post(service, pending));
    }
    _consulting.add(operationId);
    return _start(pending, () => _resolve(service, pending));
  }

  Future<HealthSubmitResult> _start(
    PendingHealthCapture pending,
    Future<_Step> Function() work,
  ) {
    final running = Completer<HealthSubmitResult>();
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

  Future<HealthSubmitResult> _run(
    PendingHealthCapture pending,
    Future<_Step> Function() work,
  ) async {
    _Step step = _thrownStep;
    try {
      step = await work();
    } on Exception {
      // El servicio no debería lanzar; si lo hace, no se sabe qué pasó.
      step = _thrownStep;
    } finally {
      // También ante un `Error`: la captura nunca se queda «Enviando» para
      // siempre. Queda en duda y el `Error` sigue su curso.
      _inFlight.remove(pending.operationId);
      _consulting.remove(pending.operationId);
      _apply(pending, step);
      _notify();
    }
    return step.result;
  }

  /// Envía la captura con su identificador y su contenido congelados.
  static Future<_Step> _post(
    HealthService service,
    PendingHealthCapture pending,
  ) async => (
    result: await service.submit(
      operationId: pending.operationId,
      capture: pending.capture,
    ),
    settles: null,
  );

  /// ADR-005, «Reintentos»: consulta el acuse antes de reenviar.
  Future<_Step> _resolve(
    HealthService service,
    PendingHealthCapture pending,
  ) async {
    final lookup = await _lookup(service, pending);
    switch (lookup) {
      case ReceiptFound():
        return (result: _fromReceipt(lookup), settles: true);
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
          result: HealthCaptureFailed(
            message: lookup.message,
            kind: HealthFailureKind.resultUnavailable,
            supportReference: lookup.supportReference,
          ),
          settles: false,
        );
    }
  }

  /// Consulta el acuse. Si el servicio lanza (no debería), cuenta como
  /// consulta fallida: no se sabe si el acuse existe y no se reenvía.
  static Future<ReceiptLookupResult> _lookup(
    HealthService service,
    PendingHealthCapture pending,
  ) async {
    try {
      return await service.lookupCapture(pending.operationId);
    } on Exception {
      return const ReceiptLookupFailed(
        problem: ReceiptLookupProblem.unexpected,
        message: UserMessage(
          title: 'Ocurrió un problema al consultar el resultado de la captura.',
          action: 'Intenta de nuevo.',
        ),
      );
    }
  }

  /// Resultado que dice un acuse. Nunca envía nada: un acuse siempre
  /// termina la captura, porque habla de la operación completa.
  static HealthSubmitResult _fromReceipt(ReceiptFound found) {
    final error = found.error;
    switch (found.receipt.status) {
      case ApiReceiptStatus.confirmed || ApiReceiptStatus.evidencePending:
        return const HealthCaptureAccepted();
      case ApiReceiptStatus.underReview:
        return const HealthCaptureUnderReview();
      case ApiReceiptStatus.rejected || ApiReceiptStatus.conflict:
        switch (error?.code) {
          case 'VALIDATION_ERROR':
            return healthRejectedFrom(
              message: error!.message,
              details: error.details,
            );
          case 'STATE_CONFLICT':
            return const HealthCaptureFailed(
              message: healthStateConflictMessage,
              kind: HealthFailureKind.knownRejection,
            );
          case 'PERMISSION_DENIED':
            return const HealthCaptureFailed(
              message: healthDeniedMessage,
              kind: HealthFailureKind.knownRejection,
            );
        }
        if (found.receipt.status == ApiReceiptStatus.conflict) {
          // Conflicto de versión o de idempotencia: no se afirma si la
          // captura se aplicó.
          return HealthCaptureConflict(
            message: error == null
                ? _conflictReceipt
                : describeErrorCode(error.code),
          );
        }
        return HealthCaptureFailed(
          message: error == null
              ? _rejectedWithoutDetail
              : describeErrorCode(error.code),
          kind: HealthFailureKind.knownRejection,
        );
    }
  }

  void _apply(PendingHealthCapture pending, _Step step) {
    final result = step.result;
    if (step.settles ?? settles(result, inDoubt: pending.inDoubt)) {
      _pending.removeWhere((item) => identical(item, pending));
      // Un rechazo o conflicto que llega cuando la captura ya no está en su
      // formulario (estuvo pendiente) no se pierde con el aviso: se conserva
      // con su contenido hasta que la persona lo descarta.
      final notApplied = switch (result) {
        HealthCaptureRejected() ||
        HealthCaptureConflict() ||
        HealthCaptureFailed() => true,
        HealthCaptureAccepted() || HealthCaptureUnderReview() => false,
      };
      if (notApplied && pending.lastFailure != null) {
        _closed.add(ClosedHealthCapture(pending: pending, result: result));
      }
      return;
    }
    if (result case final HealthCaptureFailed failure) {
      pending._lastFailure = failure;
      if (failure.outcomeUnknown) pending._inDoubt = true;
    }
  }

  /// Resultado cuando el servicio lanza: no se sabe qué pasó.
  static const _Step _thrownStep = (
    result: HealthCaptureFailed(
      message: UserMessage(
        title: 'Ocurrió un problema al enviar la captura.',
        action: 'Intenta de nuevo.',
      ),
      kind: HealthFailureKind.outcomeUnknown,
    ),
    settles: null,
  );

  static const UserMessage _rejectedWithoutDetail = UserMessage(
    title: 'El servidor rechazó la captura de sanidad.',
    action: 'No se registró nada. Revisa los datos y captúrala de nuevo.',
  );

  static const UserMessage _conflictReceipt = UserMessage(
    title: 'El servidor conservó la captura con un conflicto y no la aplicó.',
    action: 'Si el problema continúa, avisa a soporte.',
  );

  /// Indica si la respuesta [result] de un envío termina la captura.
  /// [inDoubt] dice si ya tuvo antes un resultado desconocido.
  ///
  /// Sobre una captura en duda, el envío solo ocurre después de que la
  /// consulta del acuse respondió 404. Lo que viene de un acuse, o de no
  /// haber podido consultarlo, fija su propio efecto en [_resolve].
  ///
  /// | Respuesta | Nunca estuvo en duda | En duda |
  /// |---|---|---|
  /// | 201 / 202 con acuse válido | termina | termina |
  /// | 400 de validación, 409 de idempotencia | termina | termina |
  /// | 401 y 429 | se conserva | se conserva |
  /// | otros 4xx (403, 404, 409 de estado…) | termina | se conserva |
  /// | 5xx, transporte, fuera de contrato | se conserva (en duda) | se conserva |
  ///
  /// Un 403 o un 409 de estado sobre una captura en duda no dice si el
  /// primer envío se aplicó: se conserva, y la siguiente consulta del acuse
  /// dirá si aquel envío llegó.
  static bool settles(HealthSubmitResult result, {required bool inDoubt}) =>
      switch (result) {
        HealthCaptureAccepted() ||
        HealthCaptureUnderReview() ||
        HealthCaptureRejected() ||
        HealthCaptureConflict() => true,
        HealthCaptureFailed(:final kind) => switch (kind) {
          HealthFailureKind.outcomeUnknown => false,
          HealthFailureKind.notProcessed => false,
          HealthFailureKind.resultUnavailable => false,
          HealthFailureKind.knownRejection => !inDoubt,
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

/// Expone [PendingHealthCaptures] a los widgets descendientes.
class PendingHealthCapturesScope
    extends InheritedNotifier<PendingHealthCaptures> {
  const PendingHealthCapturesScope({
    super.key,
    required PendingHealthCaptures captures,
    required super.child,
  }) : super(notifier: captures);

  static PendingHealthCaptures? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PendingHealthCapturesScope>()
      ?.notifier;
}
