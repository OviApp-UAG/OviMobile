/// Contrasta el reloj del teléfono al capturar (reglas 4.3 y ADR-005,
/// «Autorización y tiempo offline»).
library;

import '../session/session_protection_ports.dart';
import '../storage/storage_clock.dart';
import 'boot_context.dart';
import 'capture_time.dart';
import 'monthly_cutoff.dart';

/// Arma el contexto temporal de una captura.
///
/// Qué se compara con qué:
///
/// - **Estimación** = `server_reference_at` de la autorización offline + el
///   tiempo del contador monotónico desde la lectura ligada a esa
///   referencia. Solo existe si ambas lecturas son del mismo arranque.
/// - **Hora declarada** = reloj de pared del teléfono. Nunca decide nada:
///   solo se compara contra la estimación.
/// - Una diferencia de **más de 5 minutos** deja la captura como incierta y
///   dispara la advertencia. La tolerancia es un control del sistema: no
///   mueve la fecha efectiva ni extiende el corte mensual.
/// - Si la ventana de incertidumbre contiene un corte mensual o el fin de la
///   vigencia offline, la captura queda incierta.
/// - Tras un reinicio no hay estimación: la captura se conserva como no
///   verificable; nunca como una marca confiable anterior al corte.
///
/// Este servicio no decide si se puede capturar (eso es la vigencia offline
/// de la protección de sesión) ni modifica nada: solo describe el tiempo.
final class CaptureTimeStamper {
  const CaptureTimeStamper({
    required this.clock,
    this.wallClock = utcNow,
    this.tolerance = defaultTolerance,
    this.uncertainty = const TimeUncertainty(),
  });

  /// Reglas 4.3: «Una diferencia de más de 5 minutos entre reloj declarado y
  /// estimación dispara advertencia y revisión».
  static const Duration defaultTolerance = Duration(minutes: 5);

  /// Contador monotónico con contexto de arranque.
  final MonotonicClock clock;

  /// Reloj de pared del teléfono; se sustituye en pruebas.
  final StorageClock wallClock;
  final Duration tolerance;
  final TimeUncertainty uncertainty;

  /// Contexto temporal de una captura hecha ahora con [metadata].
  ///
  /// [monthlyCutoffApplies] permite omitir el corte mensual cuando quien
  /// captura sabe que no aplica; por omisión se evalúa siempre.
  CaptureTimeContext stamp(
    OfflineAuthorizationMetadata? metadata, {
    bool monthlyCutoffApplies = true,
  }) {
    final declared = wallClock().toUtc();
    final MonotonicReading? reading;
    try {
      reading = clock.read();
    } on Exception {
      return CaptureTimeContext(
        declaredAt: declared,
        serverReferenceAt: metadata?.authorization.serverReferenceAt.toUtc(),
        reasons: {
          if (metadata == null) TimeReviewReason.noServerReference,
          TimeReviewReason.noMonotonicReading,
        },
      );
    }

    final reasons = <TimeReviewReason>{};
    String? bootContext;
    if (reading == null) {
      reasons.add(TimeReviewReason.noMonotonicReading);
    } else if (isCanonicalUuid(reading.continuityId)) {
      bootContext = reading.continuityId;
    } else {
      reasons.add(TimeReviewReason.bootContextNotReportable);
    }

    if (metadata == null) {
      reasons.add(TimeReviewReason.noServerReference);
      return CaptureTimeContext(
        declaredAt: declared,
        bootContextId: bootContext,
        reasons: reasons,
      );
    }

    final authorization = metadata.authorization;
    final reference = authorization.serverReferenceAt.toUtc();
    if (authorization.revoked) {
      reasons.add(TimeReviewReason.authorizationRevoked);
    }

    final origin = metadata.referenceReading;
    final elapsed = reading?.since(origin);
    if (reading != null && elapsed == null) {
      reasons.add(
        reading.continuityId == origin.continuityId
            ? TimeReviewReason.counterRegressed
            : TimeReviewReason.bootContextChanged,
      );
    }
    if (elapsed == null) {
      return CaptureTimeContext(
        declaredAt: declared,
        serverReferenceAt: reference,
        bootContextId: bootContext,
        reasons: reasons,
      );
    }

    final estimate = reference.add(elapsed);
    final difference = declared.difference(estimate);
    if (difference > tolerance) {
      reasons.add(TimeReviewReason.clockAhead);
    } else if (difference < -tolerance) {
      reasons.add(TimeReviewReason.clockBehind);
    }

    final margin = uncertainty.after(elapsed);
    final low = estimate.subtract(margin);
    final high = estimate.add(margin);
    final earliest = declared.isBefore(low) ? declared : low;
    final latest = declared.isAfter(high) ? declared : high;

    final expiresAt = authorization.expiresAt.toUtc();
    if (!estimate.isBefore(expiresAt)) {
      reasons.add(TimeReviewReason.authorizationExpired);
    } else if (relationOfWindow(earliest, latest, expiresAt) ==
        TimeRelation.uncertain) {
      reasons.add(TimeReviewReason.crossesAuthorizationEnd);
    }
    if (monthlyCutoffApplies && monthlyCutoffWithin(earliest, latest) != null) {
      reasons.add(TimeReviewReason.crossesMonthlyCutoff);
    }

    return CaptureTimeContext(
      declaredAt: declared,
      serverReferenceAt: reference,
      monotonicElapsed: elapsed,
      bootContextId: bootContext,
      estimatedAt: estimate,
      earliest: earliest,
      latest: latest,
      reasons: reasons,
    );
  }
}
