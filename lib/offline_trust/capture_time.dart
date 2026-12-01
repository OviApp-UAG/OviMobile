/// Contexto temporal de una captura (`capture_context` de DOC-002 §1.6.13).
///
/// Reglas 4.3: «Se registra hora declarada, estimación contrastada y nivel
/// de confianza». La hora declarada es el reloj del teléfono, que la persona
/// puede cambiar; la estimación sale de la referencia del servidor más el
/// contador monotónico del mismo arranque.
library;

import '../storage/storage_clock.dart';

/// Nivel de confianza del contrato (`time_confidence`).
enum TimeConfidence {
  /// La hora declarada coincide con la estimación y nada cruza un corte.
  contrastable('CONTRASTABLE'),

  /// No se pudo contrastar, o el contraste deja dudas: va a revisión.
  uncertain('UNCERTAIN');

  const TimeConfidence(this.code);

  /// Código del contrato.
  final String code;
}

/// Motivo local por el que una captura no es contrastable.
///
/// Es información para la persona y para diagnóstico. No viaja en
/// `capture_context`: el servidor rechaza campos que el contrato no define y
/// vuelve a contrastar por su cuenta.
enum TimeReviewReason {
  /// No hay autorización offline con referencia del servidor.
  noServerReference,

  /// La autorización que da la referencia ya fue retirada.
  authorizationRevoked,

  /// El contador monotónico no entregó lectura.
  noMonotonicReading,

  /// El teléfono se reinició después de recibir la referencia: el contador
  /// de este arranque no es comparable con el de la referencia.
  bootContextChanged,

  /// El contador retrocedió dentro del mismo arranque.
  counterRegressed,

  /// La continuidad del contador no es un UUID que el contrato admita.
  bootContextNotReportable,

  /// El reloj del teléfono va adelantado más que la tolerancia.
  clockAhead,

  /// El reloj del teléfono va atrasado más que la tolerancia.
  clockBehind,

  /// La estimación cae al terminar la vigencia offline o después.
  authorizationExpired,

  /// La ventana de incertidumbre contiene el fin de la vigencia offline.
  crossesAuthorizationEnd,

  /// La ventana de incertidumbre contiene un corte mensual.
  crossesMonthlyCutoff,
}

/// Posición de una captura respecto de un instante (corte o retiro).
enum TimeRelation {
  /// Toda la ventana es anterior al instante.
  before,

  /// Toda la ventana es igual o posterior al instante.
  after,

  /// La ventana contiene el instante, o no hay ventana comprobable.
  uncertain,
}

/// Resultado de contrastar el reloj del teléfono en el momento de capturar.
final class CaptureTimeContext {
  CaptureTimeContext({
    required this.declaredAt,
    required Set<TimeReviewReason> reasons,
    this.serverReferenceAt,
    this.monotonicElapsed,
    this.bootContextId,
    this.estimatedAt,
    this.earliest,
    this.latest,
  }) : reasons = Set.unmodifiable(reasons);

  /// Hora del reloj del teléfono al capturar (`declared_at`). Editable por
  /// la persona: por sí sola no acredita nada.
  final DateTime declaredAt;

  /// Referencia del servidor de la autorización offline
  /// (`server_reference_at`), o `null` si no hay autorización.
  final DateTime? serverReferenceAt;

  /// Tiempo del contador desde la referencia (`monotonic_elapsed_ms`), o
  /// `null` si el contador no es comparable con el de la referencia.
  final Duration? monotonicElapsed;

  /// Arranque en que se capturó (`boot_context_id`), o `null`.
  final String? bootContextId;

  /// Estimación contrastada: referencia del servidor más contador.
  final DateTime? estimatedAt;

  /// Extremos de la ventana de incertidumbre. Cubre la estimación con su
  /// margen y también la hora declarada.
  final DateTime? earliest;
  final DateTime? latest;

  /// Motivos de revisión. Vacío significa contrastable.
  final Set<TimeReviewReason> reasons;

  TimeConfidence get confidence =>
      reasons.isEmpty ? TimeConfidence.contrastable : TimeConfidence.uncertain;

  /// Diferencia entre el reloj del teléfono y la estimación (positiva si el
  /// teléfono va adelantado), o `null` si no hay estimación.
  Duration? get discrepancy => estimatedAt == null
      ? null
      : declaredAt.toUtc().difference(estimatedAt!.toUtc());

  /// Reglas 4.3: una diferencia mayor a la tolerancia «dispara advertencia».
  bool get clockWarning =>
      reasons.contains(TimeReviewReason.clockAhead) ||
      reasons.contains(TimeReviewReason.clockBehind);

  /// Posición de la captura respecto de [instant].
  TimeRelation relationTo(DateTime instant) =>
      relationOfWindow(earliest, latest, instant);

  /// Los cinco campos de `capture_context`, y solo esos.
  ///
  /// Lo que no se pudo comprobar viaja como `null`; nunca se rellena con un
  /// valor supuesto.
  Map<String, Object?> toContract() => {
    'declared_at': formatInstant(declaredAt),
    'server_reference_at': serverReferenceAt == null
        ? null
        : formatInstant(serverReferenceAt!),
    'monotonic_elapsed_ms': monotonicElapsed?.inMilliseconds,
    'boot_context_id': bootContextId,
    'time_confidence': confidence.code,
  };
}

/// Posición de la ventana [earliest]–[latest] respecto de [instant].
TimeRelation relationOfWindow(
  DateTime? earliest,
  DateTime? latest,
  DateTime instant,
) {
  if (earliest == null || latest == null) return TimeRelation.uncertain;
  final point = instant.toUtc();
  if (latest.toUtc().isBefore(point)) return TimeRelation.before;
  if (!earliest.toUtc().isBefore(point)) return TimeRelation.after;
  return TimeRelation.uncertain;
}

/// Margen de la estimación contrastada.
///
/// El contrato exige tratar la incertidumbre pero no fija su tamaño: estos
/// valores son conservadores y configurables (ver `docs/MOB-021.md`,
/// «Dudas»).
final class TimeUncertainty {
  const TimeUncertainty({
    this.reference = const Duration(seconds: 15),
    this.driftPartsPerMillion = 100,
  }) : assert(driftPartsPerMillion >= 0);

  /// Margen de la referencia: tiempo que pudo pasar entre que el servidor
  /// fijó su hora y el teléfono leyó el contador. Por omisión, el tiempo
  /// máximo de espera del cliente de OviAPI.
  final Duration reference;

  /// Deriva máxima supuesta del contador, en partes por millón.
  final int driftPartsPerMillion;

  /// Margen tras [elapsed] de contador desde la referencia.
  Duration after(Duration elapsed) {
    final drift = elapsed.isNegative
        ? 0
        : (elapsed.inMicroseconds * driftPartsPerMillion / 1000000).ceil();
    final margin = reference.isNegative ? Duration.zero : reference;
    return margin + Duration(microseconds: drift);
  }
}

/// Posición, respecto de [instant], de una captura ya guardada en la cola.
///
/// Usa solo lo que quedó congelado en su `capture_context`. Sirve para
/// informar cuántos pendientes son anteriores, posteriores o inciertos
/// frente a un retiro de acceso; quien decide es el servidor (reglas 4.3:
/// las inciertas no se admiten «solo por el reloj declarado»).
TimeRelation storedCaptureRelation(
  Map<String, Object?>? captureContext,
  DateTime instant, {
  TimeUncertainty uncertainty = const TimeUncertainty(),
}) {
  if (captureContext == null ||
      captureContext['time_confidence'] != TimeConfidence.contrastable.code) {
    return TimeRelation.uncertain;
  }
  final reference = _instant(captureContext['server_reference_at']);
  final declared = _instant(captureContext['declared_at']);
  final elapsedMs = captureContext['monotonic_elapsed_ms'];
  if (reference == null ||
      declared == null ||
      elapsedMs is! int ||
      elapsedMs < 0) {
    return TimeRelation.uncertain;
  }
  final elapsed = Duration(milliseconds: elapsedMs);
  final estimate = reference.add(elapsed);
  final margin = uncertainty.after(elapsed);
  final low = estimate.subtract(margin);
  final high = estimate.add(margin);
  return relationOfWindow(
    declared.isBefore(low) ? declared : low,
    declared.isAfter(high) ? declared : high,
    instant,
  );
}

DateTime? _instant(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;
