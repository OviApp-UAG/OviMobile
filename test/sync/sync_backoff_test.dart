// Esperas entre reintentos de sincronización (regla 4.4 y ADR-005,
// «Reintentos»): 5, 15 y 60 segundos, después cada 5 minutos con variación,
// y `Retry-After` solo si pide una espera mayor.

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/sync/sync_backoff.dart';

/// Generador que siempre devuelve el mismo valor, para fijar la variación.
final class _FixedRandom implements Random {
  _FixedRandom(this.value);

  final double value;

  @override
  double nextDouble() => value;

  @override
  int nextInt(int max) => 0;

  @override
  bool nextBool() => false;
}

const _fourThirty = Duration(minutes: 4, seconds: 30);
const _fiveThirty = Duration(minutes: 5, seconds: 30);

void main() {
  group('syncRetryDelay sin Retry-After', () {
    test('los tres primeros reintentos esperan 5, 15 y 60 segundos', () {
      expect(syncRetryDelay(1), const Duration(seconds: 5));
      expect(syncRetryDelay(2), const Duration(seconds: 15));
      expect(syncRetryDelay(3), const Duration(seconds: 60));
    });

    test('las esperas fijas no dependen del generador aleatorio', () {
      for (final value in [0.0, 0.5, 0.999999]) {
        final random = _FixedRandom(value);
        expect(syncRetryDelay(1, random: random), const Duration(seconds: 5));
        expect(syncRetryDelay(3, random: random), const Duration(seconds: 60));
      }
    });

    test('con el valor central (0.5) la espera es exactamente 5:00', () {
      expect(
        syncRetryDelay(4, random: _FixedRandom(0.5)),
        const Duration(minutes: 5),
      );
    });

    test('el extremo inferior (0.0) da 4:30', () {
      expect(syncRetryDelay(4, random: _FixedRandom(0.0)), _fourThirty);
    });

    test('el extremo superior (casi 1.0) da 5:30 sin pasarse', () {
      final delay = syncRetryDelay(4, random: _FixedRandom(1 - 1e-12));
      expect(delay, lessThanOrEqualTo(_fiveThirty));
      expect(
        delay,
        greaterThanOrEqualTo(_fiveThirty - const Duration(milliseconds: 1)),
      );
    });

    test('del cuarto reintento en adelante sigue entre 4:30 y 5:30', () {
      for (final attempt in [4, 5, 10, 100, 100000]) {
        for (final value in [0.0, 0.25, 0.5, 0.75, 1 - 1e-12]) {
          final delay = syncRetryDelay(attempt, random: _FixedRandom(value));
          expect(delay, greaterThanOrEqualTo(_fourThirty));
          expect(delay, lessThanOrEqualTo(_fiveThirty));
        }
      }
    });

    test('con el generador real también queda dentro del margen', () {
      final random = Random(20261127);
      for (var i = 0; i < 200; i++) {
        final delay = syncRetryDelay(4 + i, random: random);
        expect(delay, greaterThanOrEqualTo(_fourThirty));
        expect(delay, lessThanOrEqualTo(_fiveThirty));
      }
      final delay = syncRetryDelay(7);
      expect(delay, greaterThanOrEqualTo(_fourThirty));
      expect(delay, lessThanOrEqualTo(_fiveThirty));
    });

    test('un intento menor que 1 lanza ArgumentError', () {
      expect(() => syncRetryDelay(0), throwsArgumentError);
      expect(() => syncRetryDelay(-3), throwsArgumentError);
    });
  });

  group('syncRetryDelay con Retry-After', () {
    test('uno mayor que la espera base la sustituye', () {
      expect(
        syncRetryDelay(1, retryAfter: const Duration(seconds: 120)),
        const Duration(seconds: 120),
      );
      expect(
        syncRetryDelay(
          4,
          retryAfter: const Duration(minutes: 20),
          random: _FixedRandom(0.5),
        ),
        const Duration(minutes: 20),
      );
    });

    test('uno menor o igual que la espera base se ignora', () {
      expect(
        syncRetryDelay(2, retryAfter: const Duration(seconds: 3)),
        const Duration(seconds: 15),
      );
      expect(
        syncRetryDelay(2, retryAfter: const Duration(seconds: 15)),
        const Duration(seconds: 15),
      );
      expect(
        syncRetryDelay(
          5,
          retryAfter: const Duration(minutes: 1),
          random: _FixedRandom(0.0),
        ),
        _fourThirty,
      );
    });

    test('uno de varias horas o días se respeta sin recortarlo', () {
      expect(
        syncRetryDelay(1, retryAfter: const Duration(hours: 6)),
        const Duration(hours: 6),
      );
      expect(
        syncRetryDelay(
          9,
          retryAfter: const Duration(days: 3),
          random: _FixedRandom(0.5),
        ),
        const Duration(days: 3),
      );
    });

    test('justo una hora se respeta sin recorte', () {
      expect(
        syncRetryDelay(3, retryAfter: const Duration(hours: 1)),
        const Duration(hours: 1),
      );
    });
  });

  group('parseRetryAfter', () {
    final now = DateTime.utc(2026, 11, 17, 18);

    test('segundos enteros', () {
      expect(parseRetryAfter('120', now: now), const Duration(seconds: 120));
      expect(parseRetryAfter('1', now: now), const Duration(seconds: 1));
    });

    test('«0» no pide espera: null', () {
      expect(parseRetryAfter('0', now: now), isNull);
      expect(parseRetryAfter('000', now: now), isNull);
    });

    test('tolera espacios alrededor', () {
      expect(parseRetryAfter('  120 ', now: now), const Duration(seconds: 120));
      expect(
        parseRetryAfter(' Tue, 17 Nov 2026 18:00:30 GMT  ', now: now),
        const Duration(seconds: 30),
      );
    });

    test('fecha HTTP futura: diferencia con now', () {
      expect(
        parseRetryAfter('Tue, 17 Nov 2026 18:02:00 GMT', now: now),
        const Duration(minutes: 2),
      );
      expect(
        parseRetryAfter('Wed, 18 Nov 2026 18:00:00 GMT', now: now),
        const Duration(days: 1),
      );
    });

    test('now en hora local se compara en UTC', () {
      final local = now.toLocal();
      expect(
        parseRetryAfter('Tue, 17 Nov 2026 18:02:00 GMT', now: local),
        const Duration(minutes: 2),
      );
    });

    test('fecha HTTP pasada o igual a now: null', () {
      expect(
        parseRetryAfter('Tue, 17 Nov 2026 17:59:00 GMT', now: now),
        isNull,
      );
      expect(
        parseRetryAfter('Tue, 17 Nov 2026 18:00:00 GMT', now: now),
        isNull,
      );
      expect(
        parseRetryAfter('Sun, 06 Nov 1994 08:49:37 GMT', now: now),
        isNull,
      );
    });

    test('texto inválido, negativo o decimal: null', () {
      for (final header in [
        'pronto',
        '-5',
        '+5',
        '1.5',
        '120s',
        '12 0',
        'Tue, 17 Nov 2026 18:02:00 UTC',
        'Tue, 17 Nov 2026 18:02:00',
        'tue, 17 Nov 2026 18:02:00 GMT',
        'Tue, 17 nov 2026 18:02:00 GMT',
        'Tue, 7 Nov 2026 18:02:00 GMT',
      ]) {
        expect(parseRetryAfter(header, now: now), isNull, reason: header);
      }
    });

    test('fechas imposibles: null', () {
      for (final header in [
        'Tue, 31 Nov 2026 18:02:00 GMT',
        'Sat, 30 Feb 2026 18:02:00 GMT',
        'Tue, 17 Nov 2026 24:00:00 GMT',
        'Tue, 17 Nov 2026 18:60:00 GMT',
        'Tue, 17 Nov 2026 18:00:61 GMT',
      ]) {
        expect(parseRetryAfter(header, now: now), isNull, reason: header);
      }
    });

    test('formatos obsoletos (RFC 850 y asctime): null', () {
      expect(
        parseRetryAfter('Tuesday, 17-Nov-26 18:02:00 GMT', now: now),
        isNull,
      );
      expect(parseRetryAfter('Tue Nov 17 18:02:00 2026', now: now), isNull);
    });

    test('null, vacío o solo espacios: null', () {
      expect(parseRetryAfter(null, now: now), isNull);
      expect(parseRetryAfter('', now: now), isNull);
      expect(parseRetryAfter('   ', now: now), isNull);
    });

    test('una fecha a más de diez años se ignora', () {
      expect(
        parseRetryAfter('Fri, 01 Jan 2100 00:00:00 GMT', now: now),
        isNull,
      );
    });

    test('parseHttpDate lee IMF-fixdate y rechaza lo demás', () {
      expect(
        parseHttpDate('Sun, 06 Nov 1994 08:49:37 GMT'),
        DateTime.utc(1994, 11, 6, 8, 49, 37),
      );
      expect(parseHttpDate('ayer'), isNull);
      expect(parseHttpDate(null), isNull);
    });

    test('un número que no es una espera utilizable se ignora', () {
      expect(parseRetryAfter('99999999999999999999999999', now: now), isNull);
      // Más de diez años tampoco es una espera.
      expect(parseRetryAfter('400000000', now: now), isNull);
      expect(parseRetryAfter('7200', now: now), const Duration(hours: 2));
    });
  });
}
