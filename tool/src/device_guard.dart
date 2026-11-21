/// Protección compartida contra la pérdida de datos en un dispositivo.
///
/// Las pruebas de integración y el ensayo de cierre y reinicio instalan un
/// APK con el mismo identificador que OviApp y lo desinstalan al terminar,
/// junto con sus datos locales (capturas pendientes y claves del almacén
/// seguro). Por eso, antes de cualquier paso que instale, sustituya o
/// desinstale, `tool/verificar.dart` y `tool/ensayo_reinicio.dart` pasan
/// por [checkInstallGuard]: si la aplicación ya está instalada, solo se
/// continúa con autorización explícita.
library;

import 'dart:convert';

import 'environment.dart';

/// Identificador de la aplicación OviApp en Android. Las herramientas de
/// prueba lo comparten.
const String oviApplicationId = 'com.oviapp.ovimobile';

/// Opción con la que se autoriza perder la instalación existente.
const String allowUninstallFlag = '--permitir-desinstalar';

/// Resultado de [checkInstallGuard].
enum InstallGuardVerdict {
  /// La aplicación no está instalada: no hay datos que perder.
  clear,

  /// Está instalada y se autorizó perder sus datos.
  authorized,

  /// Está instalada y no hay autorización: no debe tocarse el dispositivo.
  refused,
}

/// Comprueba que [serial] aparezca en `adb devices`, esté en línea y haya
/// terminado de arrancar. Lanza [EnvironmentProblem] si no.
Future<void> requireDeviceReady(String adb, String serial) async {
  final result = await runCaptured(adb, [
    'devices',
  ], timeout: const Duration(seconds: 30));
  if (!result.succeeded) {
    throw EnvironmentProblem(
      'adb no respondió ($adb). ¿Está instalado el SDK de Android?',
    );
  }
  String? state;
  for (final line in const LineSplitter().convert(result.stdout)) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2 && parts.first == serial) {
      state = parts[1];
    }
  }
  if (state == null) {
    throw EnvironmentProblem(
      'El dispositivo «$serial» no aparece en `adb devices`. Conéctalo o '
      'arranca el emulador.',
    );
  }
  if (state != 'device') {
    throw EnvironmentProblem(
      'El dispositivo «$serial» no está en línea (estado: $state).',
    );
  }
  final boot = await runCaptured(adb, [
    '-s',
    serial,
    'shell',
    'getprop',
    'sys.boot_completed',
  ], timeout: const Duration(seconds: 30));
  if (boot.stdout.trim() != '1') {
    throw EnvironmentProblem(
      'El dispositivo «$serial» todavía no termina de arrancar.',
    );
  }
}

/// Indica si OviApp (o una herramienta con su identificador) está instalada
/// en [serial].
///
/// Si no se puede saber con certeza lanza [EnvironmentProblem]: ante la
/// duda no se supone que el dispositivo está limpio.
Future<bool> isAppInstalled(String adb, String serial) async {
  final result = await runCaptured(adb, [
    '-s',
    serial,
    'shell',
    'pm',
    'list',
    'packages',
    oviApplicationId,
  ], timeout: const Duration(seconds: 60));
  if (!result.succeeded) {
    final detail = (result.stdout + result.stderr).trim();
    throw EnvironmentProblem(
      'No se pudo comprobar si $oviApplicationId está instalado en '
      '«$serial»${detail.isEmpty ? '' : ' ($detail)'}. No se continúa para '
      'no arriesgar datos del dispositivo.',
    );
  }
  // El filtro de `pm list packages` es por subcadena: se exige el nombre
  // exacto.
  return const LineSplitter()
      .convert(result.stdout)
      .any((line) => line.trim() == 'package:$oviApplicationId');
}

/// Decide si se puede seguir con pasos que instalan o desinstalan
/// [oviApplicationId] en [serial]. No modifica el dispositivo.
///
/// Lanza [EnvironmentProblem] si el dispositivo no está listo o no se pudo
/// comprobar la instalación.
Future<InstallGuardVerdict> checkInstallGuard({
  required String adb,
  required String serial,
  required bool allowUninstall,
}) async {
  await requireDeviceReady(adb, serial);
  if (!await isAppInstalled(adb, serial)) {
    return InstallGuardVerdict.clear;
  }
  return allowUninstall
      ? InstallGuardVerdict.authorized
      : InstallGuardVerdict.refused;
}

/// Mensaje cuando la protección detiene la ejecución.
String installedAppRefusal(String serial) =>
    'El paquete $oviApplicationId ya está instalado en $serial.\n'
    'Las pruebas en dispositivo usan el mismo identificador que la app '
    'OviApp: la sustituyen y al terminar la desinstalan. Eso borraría la '
    'instalación actual y sus datos locales (incluidas operaciones '
    'pendientes y claves del almacén seguro). No se modificó nada.\n'
    'Si ese dispositivo es solo de pruebas y aceptas perder esos datos, '
    'vuelve a ejecutar con $allowUninstallFlag.';

/// Advertencia cuando se continúa con autorización.
String installedAppWarning(String serial) =>
    'ADVERTENCIA: $oviApplicationId ya está instalado en $serial y se '
    'indicó $allowUninstallFlag. Las pruebas lo sustituyen y lo desinstalan: '
    'se pierden sus datos locales (operaciones pendientes y claves del '
    'almacén seguro).';
