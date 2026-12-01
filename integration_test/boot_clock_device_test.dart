// Prueba en dispositivo (emulador o teléfono Android) del reloj monotónico
// ligado al arranque (MOB-021), con las fuentes REALES del sistema:
// `CLOCK_BOOTTIME` por la biblioteca C y el contador de arranques de Android
// por el canal nativo.
//
//   flutter test integration_test/boot_clock_device_test.dart -d <dispositivo>
//
// No comprueba un reinicio real: eso exige reiniciar el teléfono a mano (ver
// docs/MOB-021.md). Usa identidades ficticias y no guarda nada.

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ovimobile/offline_trust/boot_context.dart';
import 'package:ovimobile/offline_trust/device_boot_clock.dart';

const _deviceId = '00000000-0000-4000-8000-0000000000aa';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('el sistema entrega contador de arranques y tiempo desde el '
      'arranque', (tester) async {
    final values = await bootContextChannel.invokeMapMethod<String, Object?>(
      'snapshot',
    );
    expect(values, isNotNull);
    expect(values!['boot_count'], isA<int>());
    expect(values['boot_count']! as int, greaterThanOrEqualTo(0));
    expect(values['elapsed_realtime_ms']! as int, greaterThan(0));
  });

  testWidgets('las dos fuentes coinciden y el reloj entrega lecturas '
      'comparables dentro del mismo arranque', (tester) async {
    final clock = await DeviceBootClock.load(deviceId: _deviceId);
    expect(clock.isAvailable, isTrue);
    expect(isCanonicalUuid(clock.bootContext!), isTrue);

    final first = clock.read()!;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final second = clock.read()!;
    final elapsed = second.since(first)!;
    expect(elapsed, greaterThanOrEqualTo(const Duration(milliseconds: 250)));
    expect(elapsed, lessThan(const Duration(seconds: 10)));

    // Cerrar y abrir la aplicación en el mismo arranque no rompe la
    // continuidad: otra carga produce el mismo contexto.
    final reopened = await DeviceBootClock.load(deviceId: _deviceId);
    expect(reopened.bootContext, clock.bootContext);
    expect(reopened.read()!.since(first), isNotNull);

    // Otra instalación obtiene otro contexto en el mismo arranque.
    final other = await DeviceBootClock.load(
      deviceId: '00000000-0000-4000-8000-0000000000bb',
    );
    expect(other.bootContext, isNot(clock.bootContext));
    expect(other.read()!.since(first), isNull);
  });
}
