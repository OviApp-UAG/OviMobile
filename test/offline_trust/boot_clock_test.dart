import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/offline_trust/boot_context.dart';
import 'package:ovimobile/offline_trust/device_boot_clock.dart';

import 'support.dart';

void main() {
  group('boot_context_id', () {
    test('es un UUID v5 estable dentro del mismo arranque', () {
      final first = bootContextId(deviceId: testDeviceId, bootCount: 12);
      final again = bootContextId(deviceId: testDeviceId, bootCount: 12);
      expect(first, again);
      expect(isCanonicalUuid(first), isTrue);
      expect(first[14], '5');
      expect('89ab'.contains(first[19]), isTrue);
    });

    test('cambia con cada reinicio y con cada instalación', () {
      final boot = bootContextId(deviceId: testDeviceId, bootCount: 12);
      expect(bootContextId(deviceId: testDeviceId, bootCount: 13), isNot(boot));
      expect(
        bootContextId(
          deviceId: '00000000-0000-4000-8000-0000000000ff',
          bootCount: 12,
        ),
        isNot(boot),
      );
    });

    test('rechaza una identidad vacía o un contador negativo', () {
      expect(
        () => bootContextId(deviceId: '', bootCount: 1),
        throwsArgumentError,
      );
      expect(
        () => bootContextId(deviceId: testDeviceId, bootCount: -1),
        throwsArgumentError,
      );
    });

    test('solo reconoce UUID canónicos en minúsculas', () {
      expect(isCanonicalUuid('00000000-0000-4000-8000-000000000131'), isTrue);
      expect(isCanonicalUuid('00000000-0000-4000-8000-00000000013'), isFalse);
      expect(isCanonicalUuid('00000000-0000-4000-8000-00000000013G'), isFalse);
      expect(isCanonicalUuid('00000000-0000-4000-8000-00000000013A'), isFalse);
      expect(isCanonicalUuid('fixture'), isFalse);
      expect(isCanonicalUuid(''), isFalse);
    });
  });

  group('DeviceBootClock', () {
    var elapsed = const Duration(hours: 3);
    Duration? counter() => elapsed;

    setUp(() => elapsed = const Duration(hours: 3));

    Future<DeviceBootClock> load({
      int bootCount = 4,
      Duration? reported,
      Duration? Function()? read,
      String deviceId = testDeviceId,
    }) => DeviceBootClock.load(
      deviceId: deviceId,
      readSnapshot: () async =>
          (bootCount: bootCount, elapsed: reported ?? elapsed),
      elapsed: read ?? counter,
    );

    test('liga cada lectura al arranque en curso', () async {
      final clock = await load();
      final first = clock.read()!;
      elapsed += const Duration(minutes: 30);
      final later = clock.read()!;

      expect(clock.isAvailable, isTrue);
      expect(
        first.continuityId,
        bootContextId(deviceId: testDeviceId, bootCount: 4),
      );
      expect(later.since(first), const Duration(minutes: 30));
    });

    test(
      'tras un reinicio el contador ya no es comparable con el anterior',
      () async {
        final beforeReboot = (await load()).read()!;
        // El teléfono se reinicia y lleva más tiempo encendido que antes:
        // el contador por sí solo no delataría el reinicio.
        elapsed = const Duration(hours: 9);
        final afterReboot = (await load(bootCount: 5)).read()!;

        expect(afterReboot.continuityId, isNot(beforeReboot.continuityId));
        expect(afterReboot.since(beforeReboot), isNull);
      },
    );

    test(
      'el mismo arranque sigue siendo comparable tras cerrar la app',
      () async {
        final first = (await load()).read()!;
        elapsed += const Duration(hours: 2);
        final reopened = (await load()).read()!;
        expect(reopened.since(first), const Duration(hours: 2));
      },
    );

    test('sin contador de arranques no entrega lecturas', () async {
      final clock = await DeviceBootClock.load(
        deviceId: testDeviceId,
        readSnapshot: () async => null,
        elapsed: counter,
      );
      expect(clock.isAvailable, isFalse);
      expect(clock.read(), isNull);
      expect(DeviceBootClock.unavailable().read(), isNull);
    });

    test('sin identidad de instalación no entrega lecturas', () async {
      expect((await load(deviceId: '')).read(), isNull);
    });

    test('un fallo del sistema deja el reloj no disponible', () async {
      final clock = await DeviceBootClock.load(
        deviceId: testDeviceId,
        readSnapshot: () async => throw Exception('canal no disponible'),
        elapsed: counter,
      );
      expect(clock.read(), isNull);
    });

    test('descarta un contador que no coincide con el del sistema', () async {
      // El sistema informa 3 h y el lector síncrono, otra cosa: no se
      // confía en ninguna lectura.
      expect(
        (await load(reported: const Duration(hours: 3, seconds: 6))).read(),
        isNull,
      );
      expect(
        (await load(reported: const Duration(hours: 2, minutes: 59))).read(),
        isNull,
      );
      expect(
        (await load(
          reported: const Duration(hours: 2, minutes: 59, seconds: 58),
        )).read(),
        isNotNull,
      );
      expect((await load(read: () => null)).read(), isNull);
      expect((await load(bootCount: -1)).read(), isNull);
    });

    test('una lectura ilegible o negativa no se convierte en tiempo', () async {
      Duration? value = const Duration(hours: 3);
      final clock = await load(read: () => value);
      expect(clock.read(), isNotNull);
      value = null;
      expect(clock.read(), isNull);
      value = const Duration(seconds: -1);
      expect(clock.read(), isNull);
    });
  });
}
