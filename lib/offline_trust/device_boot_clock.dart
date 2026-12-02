/// Contador monotónico del teléfono ligado a su arranque.
///
/// Implementa el puerto `MonotonicClock` de la protección de sesión con el
/// tiempo desde el arranque del sistema (incluye el tiempo en reposo) y el
/// contador de arranques de Android. No usa el reloj de pared en ningún
/// punto: cambiar la hora del teléfono no altera sus lecturas.
library;

import 'dart:ffi';
import 'dart:io' show Platform;

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/operation_id.dart';
import '../session/session_protection_ports.dart';
import 'boot_context.dart';

/// Lo que el sistema informa del arranque en curso.
typedef BootSnapshot = ({int bootCount, Duration elapsed});

/// Consulta única al sistema, al abrir la aplicación.
typedef BootSnapshotReader = Future<BootSnapshot?> Function();

/// Tiempo transcurrido desde el arranque, incluido el reposo, o `null` si
/// no se puede leer. Debe ser síncrono: el puerto de sesión lo es.
typedef ElapsedSinceBoot = Duration? Function();

/// Reloj monotónico de un arranque concreto.
///
/// - `continuityId` es el `boot_context_id`: cambia en cada reinicio, así
///   que una lectura posterior a un reinicio nunca es comparable con una
///   anterior (`MonotonicReading.since` devuelve `null`).
/// - Sin contador de arranques, o si el contador de tiempo no coincide con
///   el del sistema, no entrega lecturas: quien lo use debe tratar el tiempo
///   como no verificable. Nunca se sustituye por el reloj de pared.
final class DeviceBootClock implements MonotonicClock {
  DeviceBootClock._(this.bootContext, this._elapsed);

  /// Reloj que nunca entrega lecturas.
  DeviceBootClock.unavailable() : this._(null, _noReading);

  /// Diferencia máxima admitida entre las dos fuentes del tiempo desde el
  /// arranque al cargar. Solo detecta una lectura mal interpretada; no es
  /// una tolerancia de negocio.
  static const Duration sourceAgreement = Duration(seconds: 5);

  /// `boot_context_id` del arranque en curso, o `null` si no se pudo
  /// establecer.
  final String? bootContext;
  final ElapsedSinceBoot _elapsed;

  bool get isAvailable => bootContext != null;

  /// Lee una vez el contador de arranques y comprueba el contador de tiempo.
  ///
  /// Sin argumentos usa las fuentes del teléfono. Cualquier fallo produce un
  /// reloj no disponible; nunca lanza.
  static Future<DeviceBootClock> load({
    required String deviceId,
    BootSnapshotReader? readSnapshot,
    ElapsedSinceBoot? elapsed,
    Future<String> Function(String fingerprint)? resolveBootId,
  }) async {
    final read = readSnapshot ?? _platformSnapshot;
    final counter = elapsed ?? _bootTimeCounter();
    if (deviceId.isEmpty || counter == null) {
      return DeviceBootClock.unavailable();
    }
    try {
      final snapshot = await read();
      final before = counter();
      if (snapshot == null ||
          before == null ||
          snapshot.bootCount < 0 ||
          snapshot.elapsed.isNegative ||
          before.isNegative ||
          before < snapshot.elapsed ||
          before - snapshot.elapsed > sourceAgreement) {
        return DeviceBootClock.unavailable();
      }
      final fingerprint = bootContextId(
        deviceId: deviceId,
        bootCount: snapshot.bootCount,
      );
      final resolve = resolveBootId;
      final identity = resolve == null
          ? fingerprint
          : await resolve(fingerprint);
      if (!isCanonicalUuid(identity)) return DeviceBootClock.unavailable();
      return DeviceBootClock._(identity, counter);
    } on Exception {
      return DeviceBootClock.unavailable();
    }
  }

  @override
  MonotonicReading? read() {
    final context = bootContext;
    if (context == null) return null;
    final Duration? elapsed;
    try {
      elapsed = _elapsed();
    } on Exception {
      return null;
    }
    if (elapsed == null || elapsed.isNegative) return null;
    return MonotonicReading(elapsed, context);
  }
}

const _bootIdentityStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(
    storageNamespace: 'ovimobile_boot_identity',
    resetOnError: false,
  ),
);

/// OviAPI requires UUID v4 for a boot context. Keep a random UUID for the
/// current boot, keyed by the locally derived installation/boot fingerprint.
Future<String> persistedBootIdentity(String fingerprint) async {
  const key = 'current-boot';
  final stored = await _bootIdentityStorage.read(key: key);
  final parts = stored?.split(':');
  if (parts != null && parts.length == 2 && parts.first == fingerprint) {
    final existing = parts.last;
    if (isCanonicalUuid(existing) && existing[14] == '4') return existing;
  }
  final identity = newOperationId();
  await _bootIdentityStorage.write(key: key, value: '$fingerprint:$identity');
  return identity;
}

Duration? _noReading() => null;

/// Canal con el código nativo de Android (`BootContextChannel.kt`).
const MethodChannel bootContextChannel = MethodChannel(
  'com.oviapp.ovimobile/boot_context',
);

Future<BootSnapshot?> _platformSnapshot() async {
  if (!Platform.isAndroid) return null;
  final values = await bootContextChannel.invokeMapMethod<String, Object?>(
    'snapshot',
  );
  final bootCount = values?['boot_count'];
  final elapsedMs = values?['elapsed_realtime_ms'];
  if (bootCount is! int || elapsedMs is! int) return null;
  return (bootCount: bootCount, elapsed: Duration(milliseconds: elapsedMs));
}

/// `struct timespec` de la plataforma (`long` en ambos campos en Android).
final class _Timespec extends Struct {
  @Long()
  external int seconds;

  @Long()
  external int nanoseconds;
}

typedef _ClockGettimeNative = Int Function(Int, Pointer<_Timespec>);
typedef _ClockGettime = int Function(int, Pointer<_Timespec>);
typedef _MallocNative = Pointer<Void> Function(Size);
typedef _Malloc = Pointer<Void> Function(int);

/// `CLOCK_BOOTTIME` de Linux: tiempo desde el arranque, incluido el reposo.
/// Es el mismo contador que `SystemClock.elapsedRealtime()` en Android.
const int _clockBootTime = 7;

/// Lector síncrono de `CLOCK_BOOTTIME` mediante la biblioteca C del sistema.
/// Solo existe en Android; en otra plataforma devuelve `null`.
ElapsedSinceBoot? _bootTimeCounter() {
  if (!Platform.isAndroid) return null;
  try {
    final process = DynamicLibrary.process();
    final clockGettime = process
        .lookupFunction<_ClockGettimeNative, _ClockGettime>('clock_gettime');
    final malloc = process.lookupFunction<_MallocNative, _Malloc>('malloc');
    // Una sola reserva para toda la vida del proceso; se reutiliza.
    final buffer = malloc(sizeOf<_Timespec>()).cast<_Timespec>();
    if (buffer == nullptr) return null;
    return () {
      if (clockGettime(_clockBootTime, buffer) != 0) return null;
      final time = buffer.ref;
      return Duration(
        seconds: time.seconds,
        microseconds: time.nanoseconds ~/ 1000,
      );
    };
  } on ArgumentError {
    return null;
  } on UnsupportedError {
    return null;
  }
}
