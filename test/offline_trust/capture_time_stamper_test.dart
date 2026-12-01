import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/offline_trust/capture_time.dart';
import 'package:ovimobile/offline_trust/capture_time_stamper.dart';
import 'package:ovimobile/offline_trust/monthly_cutoff.dart';
import 'package:ovimobile/session/offline_access_policy.dart';
import 'package:ovimobile/session/session_protection_ports.dart';

import 'support.dart';

const _identity = (accountId: 'cuenta-ficticia-1', deviceId: testDeviceId);
const _ranch = 'rancho-ficticio-1';

void main() {
  late FakeBootClock clock;
  late FakeWallClock wall;
  late CaptureTimeStamper stamper;
  late OfflineAuthorizationMetadata grant;

  /// Avanza el tiempo real: contador y reloj de pared a la vez.
  void pass(Duration time) {
    clock.advance(time);
    wall.advance(time);
  }

  setUp(() {
    clock = FakeBootClock();
    wall = FakeWallClock(serverReference);
    stamper = CaptureTimeStamper(clock: clock, wallClock: wall.call);
    grant = grantFor(_identity, clock, ranchIds: [_ranch]);
  });

  group('captura contrastable', () {
    test('relaciona la captura con la referencia del servidor, el contador y '
        'el arranque (ejemplo 1.6.14.F)', () {
      pass(const Duration(minutes: 30));
      final context = stamper.stamp(grant);

      expect(context.confidence, TimeConfidence.contrastable);
      expect(context.reasons, isEmpty);
      expect(context.estimatedAt, DateTime.utc(2026, 11, 17, 15, 30));
      expect(context.discrepancy, Duration.zero);
      expect(context.toContract(), {
        'declared_at': '2026-11-17T15:30:00.000Z',
        'server_reference_at': '2026-11-17T15:00:00.000Z',
        'monotonic_elapsed_ms': 1800000,
        'boot_context_id': clock.bootContext,
        'time_confidence': 'CONTRASTABLE',
      });
    });

    test('el contexto lleva solo los cinco campos del contrato', () {
      // API-028 rechaza campos desconocidos en `capture_context`.
      wall.advance(const Duration(days: 40));
      expect(stamper.stamp(grant).toContract().keys, [
        'declared_at',
        'server_reference_at',
        'monotonic_elapsed_ms',
        'boot_context_id',
        'time_confidence',
      ]);
      expect(stamper.stamp(null).toContract().keys, hasLength(5));
    });

    test('A-08: capturada antes del corte, conserva su marca aunque se '
        'envíe después', () {
      pass(const Duration(hours: 2));
      final captured = stamper.stamp(grant).toContract();
      // Días después, ya en otro mes, la marca guardada no cambia.
      pass(const Duration(days: 20));
      expect(captured['declared_at'], '2026-11-17T17:00:00.000Z');
      expect(captured['time_confidence'], 'CONTRASTABLE');
    });
  });

  group('reloj del teléfono frente a la referencia del servidor', () {
    void expectClock(Duration offset, {TimeReviewReason? reason}) {
      pass(const Duration(hours: 1));
      wall.advance(offset);
      final context = stamper.stamp(grant);
      // La estimación no depende del reloj de pared.
      expect(context.estimatedAt, DateTime.utc(2026, 11, 17, 16));
      expect(context.discrepancy, offset);
      expect(context.monotonicElapsed, const Duration(hours: 1));
      if (reason == null) {
        expect(context.confidence, TimeConfidence.contrastable);
        expect(context.clockWarning, isFalse);
      } else {
        expect(context.confidence, TimeConfidence.uncertain);
        expect(context.reasons, contains(reason));
        expect(context.clockWarning, isTrue);
        expect(context.toContract()['time_confidence'], 'UNCERTAIN');
      }
    }

    test('adelantado dentro de la tolerancia', () {
      expectClock(const Duration(minutes: 4, seconds: 59));
    });

    test('atrasado dentro de la tolerancia', () {
      expectClock(const Duration(minutes: -4, seconds: -59));
    });

    test('exactamente 5 minutos todavía no es «más de 5 minutos»', () {
      expectClock(const Duration(minutes: 5));
    });

    test('exactamente 5 minutos de atraso tampoco', () {
      expectClock(const Duration(minutes: -5));
    });

    test('adelantado fuera de la tolerancia: advertencia y revisión', () {
      expectClock(
        const Duration(minutes: 5, seconds: 1),
        reason: TimeReviewReason.clockAhead,
      );
    });

    test('atrasado fuera de la tolerancia: advertencia y revisión', () {
      expectClock(
        const Duration(minutes: -5, seconds: -1),
        reason: TimeReviewReason.clockBehind,
      );
    });

    test('la tolerancia es configurable y no mueve la estimación', () {
      final strict = CaptureTimeStamper(
        clock: clock,
        wallClock: wall.call,
        tolerance: const Duration(seconds: 30),
      );
      pass(const Duration(hours: 1));
      wall.advance(const Duration(seconds: 31));
      expect(strict.stamp(grant).reasons, {TimeReviewReason.clockAhead});
      expect(stamper.stamp(grant).reasons, isEmpty);
    });
  });

  group('cambio manual de hora sin conexión', () {
    test('A-09: atrasar el reloj para aparentar una captura anterior manda '
        'la captura a revisión, sin borrarla ni aprobarla', () {
      // Es 23 de noviembre; la persona regresa el reloj al día 20.
      pass(const Duration(days: 6));
      final honest = stamper.stamp(grant);
      wall.now = DateTime.utc(2026, 11, 20, 18);
      final altered = stamper.stamp(grant);

      expect(honest.confidence, TimeConfidence.contrastable);
      expect(altered.confidence, TimeConfidence.uncertain);
      expect(altered.reasons, contains(TimeReviewReason.clockBehind));
      // El hecho se conserva con lo que el teléfono declaró y con la
      // estimación real; nada se corrige ni se descarta.
      expect(altered.toContract()['declared_at'], '2026-11-20T18:00:00.000Z');
      expect(altered.estimatedAt, DateTime.utc(2026, 11, 23, 15));
      expect(altered.monotonicElapsed, const Duration(days: 6));
    });

    test('adelantar el reloj no extiende nada: la estimación sigue igual', () {
      pass(const Duration(hours: 5));
      wall.advance(const Duration(days: 3));
      final context = stamper.stamp(grant);
      expect(context.reasons, contains(TimeReviewReason.clockAhead));
      expect(context.estimatedAt, DateTime.utc(2026, 11, 17, 20));
    });

    test('al volver a la hora correcta la captura vuelve a contrastarse', () {
      pass(const Duration(hours: 5));
      final real = wall.now;
      wall.now = real.subtract(const Duration(hours: 3));
      expect(stamper.stamp(grant).confidence, TimeConfidence.uncertain);
      wall.now = real;
      expect(stamper.stamp(grant).confidence, TimeConfidence.contrastable);
    });
  });

  group('reinicio a media jornada', () {
    test('lo capturado antes es contrastable; después del reinicio queda '
        'como no verificable', () {
      pass(const Duration(hours: 3));
      final before = stamper.stamp(grant);
      final previousBoot = clock.bootContext;

      clock.reboot();
      wall.advance(const Duration(minutes: 2));
      final after = stamper.stamp(grant);

      expect(before.confidence, TimeConfidence.contrastable);
      expect(after.confidence, TimeConfidence.uncertain);
      expect(after.reasons, {TimeReviewReason.bootContextChanged});
      // No se inventa una marca confiable: sin contador ni estimación.
      expect(after.monotonicElapsed, isNull);
      expect(after.estimatedAt, isNull);
      expect(after.bootContextId, isNot(previousBoot));
      expect(after.toContract(), {
        'declared_at': '2026-11-17T18:02:00.000Z',
        'server_reference_at': '2026-11-17T15:00:00.000Z',
        'monotonic_elapsed_ms': null,
        'boot_context_id': clock.bootContext,
        'time_confidence': 'UNCERTAIN',
      });
    });

    test('un contador mayor tras el reinicio no se toma por continuidad', () {
      pass(const Duration(hours: 1));
      // El teléfono lleva encendido más que antes del reinicio.
      clock.reboot(upFor: const Duration(hours: 50));
      final context = stamper.stamp(grant);
      expect(context.reasons, contains(TimeReviewReason.bootContextChanged));
      expect(context.monotonicElapsed, isNull);
    });

    test('reiniciar no renueva la vigencia offline', () {
      final policy = OfflineAccessPolicy(clock);
      final permission = permissionFor(_ranch);
      OfflineAccessStatus status() => policy
          .evaluate(
            metadata: grant,
            identity: _identity,
            permission: permission,
          )
          .status;

      pass(const Duration(days: 6));
      expect(status(), OfflineAccessStatus.valid);
      clock.reboot();
      // Ni vigente de nuevo ni con siete días más: no se puede verificar.
      expect(status(), OfflineAccessStatus.unverifiable);
      expect(stamper.stamp(grant).confidence, TimeConfidence.uncertain);
    });

    test('un contador que retrocede en el mismo arranque no es confiable', () {
      pass(const Duration(hours: 2));
      clock.elapsed = const Duration(minutes: 10);
      final context = stamper.stamp(grant);
      expect(context.reasons, {TimeReviewReason.counterRegressed});
      expect(context.monotonicElapsed, isNull);
    });
  });

  group('sin referencia suficiente', () {
    test('sin autorización offline no hay referencia del servidor', () {
      final context = stamper.stamp(null);
      expect(context.reasons, {TimeReviewReason.noServerReference});
      expect(context.toContract(), {
        'declared_at': '2026-11-17T15:00:00.000Z',
        'server_reference_at': null,
        'monotonic_elapsed_ms': null,
        'boot_context_id': clock.bootContext,
        'time_confidence': 'UNCERTAIN',
      });
    });

    test(
      'sin lectura del contador no se usa el reloj de pared en su lugar',
      () {
        clock.elapsed = null;
        wall.advance(const Duration(hours: 1));
        final context = stamper.stamp(grant);
        expect(context.reasons, {TimeReviewReason.noMonotonicReading});
        expect(context.monotonicElapsed, isNull);
        expect(context.estimatedAt, isNull);
        expect(context.bootContextId, isNull);
      },
    );

    test('un contador que falla al leerse tampoco aprueba la captura', () {
      final failing = CaptureTimeStamper(
        clock: _ThrowingClock(),
        wallClock: wall.call,
      );
      expect(failing.stamp(grant).reasons, {
        TimeReviewReason.noMonotonicReading,
      });
      expect(failing.stamp(null).reasons, {
        TimeReviewReason.noServerReference,
        TimeReviewReason.noMonotonicReading,
      });
    });

    test('una continuidad que no es UUID no se envía como arranque', () {
      clock.continuityOverride = 'fixture';
      grant = grantFor(_identity, clock, ranchIds: [_ranch]);
      pass(const Duration(minutes: 10));
      final context = stamper.stamp(grant);
      expect(context.reasons, {TimeReviewReason.bootContextNotReportable});
      expect(context.toContract()['boot_context_id'], isNull);
      expect(context.toContract()['monotonic_elapsed_ms'], 600000);
      expect(context.toContract()['time_confidence'], 'UNCERTAIN');
    });

    test('una autorización retirada no da una referencia confiable', () {
      final revoked = grantFor(
        _identity,
        clock,
        ranchIds: [_ranch],
        revoked: true,
      );
      expect(
        stamper.stamp(revoked).reasons,
        contains(TimeReviewReason.authorizationRevoked),
      );
    });
  });

  group('vencimiento de la ventana sin conexión', () {
    test(
      'a los 7 días la sesión bloquea y una captura ya no es contrastable',
      () {
        final policy = OfflineAccessPolicy(clock);
        final capture = permissionFor(
          _ranch,
          capability: OfflineCapability.capture,
        );
        OfflineAccessStatus status() => policy
            .evaluate(metadata: grant, identity: _identity, permission: capture)
            .status;

        pass(const Duration(days: 6, hours: 23));
        expect(status(), OfflineAccessStatus.valid);
        expect(stamper.stamp(grant).confidence, TimeConfidence.contrastable);

        pass(const Duration(hours: 1));
        expect(status(), OfflineAccessStatus.expired);
        final context = stamper.stamp(grant);
        expect(
          context.reasons,
          contains(TimeReviewReason.authorizationExpired),
        );
        expect(context.confidence, TimeConfidence.uncertain);
      },
    );

    test('atrasar el reloj no devuelve la vigencia ni la confianza', () {
      pass(const Duration(days: 8));
      wall.now = serverReference.add(const Duration(days: 2));
      final context = stamper.stamp(grant);
      expect(
        context.reasons,
        containsAll([
          TimeReviewReason.authorizationExpired,
          TimeReviewReason.clockBehind,
        ]),
      );
      expect(
        OfflineAccessPolicy(clock)
            .evaluate(
              metadata: grant,
              identity: _identity,
              permission: permissionFor(_ranch),
            )
            .status,
        OfflineAccessStatus.expired,
      );
    });

    test('una ventana que toca el fin de la vigencia va a revisión', () {
      pass(const Duration(days: 7) - const Duration(seconds: 30));
      final context = stamper.stamp(grant);
      // Margen: 15 s de referencia + 100 ppm de casi 7 días (~60 s).
      expect(context.reasons, {TimeReviewReason.crossesAuthorizationEnd});
      expect(
        context.relationTo(grant.authorization.expiresAt),
        TimeRelation.uncertain,
      );
    });
  });

  group('corte mensual', () {
    // Referencia del 30 de noviembre, 12:00 en Ciudad de México.
    final reference = DateTime.utc(2026, 11, 30, 18);

    setUp(() {
      wall.now = reference;
      grant = grantFor(
        _identity,
        clock,
        ranchIds: [_ranch],
        reference: reference,
      );
    });

    test('el corte de noviembre es el 1 de diciembre a las 06:00 UTC', () {
      final cutoff = DateTime.utc(2026, 12, 1, 6);
      expect(nextMonthlyCutoff(reference), cutoff);
      expect(nextMonthlyCutoff(DateTime.utc(2026, 12, 1, 5, 59, 59)), cutoff);
      // El instante del corte ya es del mes nuevo.
      expect(nextMonthlyCutoff(cutoff), DateTime.utc(2027, 1, 1, 6));
      expect(
        nextMonthlyCutoff(DateTime.utc(2026, 12, 31, 23)),
        DateTime.utc(2027, 1, 1, 6),
      );
      expect(
        monthlyCutoffWithin(
          DateTime.utc(2026, 12, 1, 5, 59),
          DateTime.utc(2026, 12, 1, 6),
        ),
        cutoff,
      );
      expect(
        monthlyCutoffWithin(
          DateTime.utc(2026, 12, 1, 5),
          DateTime.utc(2026, 12, 1, 5, 59, 59),
        ),
        isNull,
      );
    });

    test('lejos del corte la captura es contrastable', () {
      pass(const Duration(hours: 11));
      expect(stamper.stamp(grant).confidence, TimeConfidence.contrastable);
    });

    test('si la incertidumbre cruza el corte, va a revisión', () {
      // 23:59:50 del 30 de noviembre: el margen alcanza la medianoche.
      pass(const Duration(hours: 11, minutes: 59, seconds: 50));
      final context = stamper.stamp(grant);
      expect(context.reasons, {TimeReviewReason.crossesMonthlyCutoff});
      expect(context.confidence, TimeConfidence.uncertain);
      expect(
        context.relationTo(DateTime.utc(2026, 12, 1, 6)),
        TimeRelation.uncertain,
      );
    });

    test('una diferencia tolerada no extiende el cierre del mes', () {
      // Es 00:02 del 1 de diciembre; el teléfono dice 23:58 del día 30.
      pass(const Duration(hours: 12, minutes: 2));
      wall.advance(const Duration(minutes: -4));
      final context = stamper.stamp(grant);
      expect(context.clockWarning, isFalse);
      expect(context.reasons, {TimeReviewReason.crossesMonthlyCutoff});
      expect(context.confidence, TimeConfidence.uncertain);
    });

    test('quien captura puede indicar que el corte mensual no aplica', () {
      pass(const Duration(hours: 11, minutes: 59, seconds: 50));
      expect(
        stamper.stamp(grant, monthlyCutoffApplies: false).confidence,
        TimeConfidence.contrastable,
      );
    });

    test('el margen de la estimación es configurable', () {
      final exact = CaptureTimeStamper(
        clock: clock,
        wallClock: wall.call,
        uncertainty: const TimeUncertainty(
          reference: Duration.zero,
          driftPartsPerMillion: 0,
        ),
      );
      pass(const Duration(hours: 11, minutes: 59, seconds: 50));
      expect(exact.stamp(grant).confidence, TimeConfidence.contrastable);
      expect(
        const TimeUncertainty().after(const Duration(days: 7)),
        const Duration(seconds: 15) + const Duration(microseconds: 60480000),
      );
    });
  });

  group('posición frente a un retiro de acceso', () {
    late Map<String, Object?> stored;
    setUp(() {
      pass(const Duration(hours: 2));
      stored = stamper.stamp(grant).toContract();
    });

    test('anterior, posterior o incierta según la ventana completa', () {
      final captured = DateTime.utc(2026, 11, 17, 17);
      expect(
        storedCaptureRelation(stored, captured.add(const Duration(hours: 1))),
        TimeRelation.before,
      );
      expect(
        storedCaptureRelation(
          stored,
          captured.subtract(const Duration(hours: 1)),
        ),
        TimeRelation.after,
      );
      expect(
        storedCaptureRelation(stored, captured.add(const Duration(seconds: 5))),
        TimeRelation.uncertain,
      );
    });

    test('una captura no contrastable nunca cuenta como anterior', () {
      final later = DateTime.utc(2026, 12);
      expect(
        storedCaptureRelation({
          ...stored,
          'time_confidence': 'UNCERTAIN',
        }, later),
        TimeRelation.uncertain,
      );
      expect(
        storedCaptureRelation({...stored, 'monotonic_elapsed_ms': null}, later),
        TimeRelation.uncertain,
      );
      expect(storedCaptureRelation(null, later), TimeRelation.uncertain);
      // Solo el reloj declarado (MOB-002 guardaba eso) no basta.
      expect(
        storedCaptureRelation(const {
          'declared_at': '2026-11-18T15:00:00Z',
        }, later),
        TimeRelation.uncertain,
      );
    });
  });
}

final class _ThrowingClock implements MonotonicClock {
  @override
  MonotonicReading? read() => throw Exception('contador no disponible');
}
