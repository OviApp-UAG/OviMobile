/// Utilidades comunes de las herramientas de verificación de OviMobile.
///
/// Solo usan `dart:io`, para poder ejecutarse con `dart run tool/<script>`
/// en Windows, macOS o Linux sin depender de que `flutter` o `adb` estén en
/// el PATH.
library;

import 'dart:convert';
import 'dart:io';

/// Códigos de salida compartidos por las herramientas.
abstract final class ExitCodes {
  /// Todo pasó.
  static const int ok = 0;

  /// Una comprobación falló.
  static const int failed = 1;

  /// El entorno no permite ejecutar (falta el SDK, no hay dispositivo…).
  static const int environment = 2;

  /// Argumentos incorrectos.
  static const int usage = 64;
}

/// Problema del entorno que impide ejecutar una herramienta.
final class EnvironmentProblem implements Exception {
  const EnvironmentProblem(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Raíz del proyecto OviMobile: la carpeta que contiene `pubspec.yaml`.
///
/// Se busca hacia arriba desde el directorio actual para que las
/// herramientas funcionen aunque se invoquen desde una subcarpeta.
Directory projectRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    if (File(_join(dir.path, 'pubspec.yaml')).existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw const EnvironmentProblem(
        'No se encontró pubspec.yaml. Ejecuta la herramienta desde la '
        'carpeta de OviMobile.',
      );
    }
    dir = parent;
  }
}

/// Ruta del ejecutable `flutter`.
///
/// Orden: variable `FLUTTER_ROOT`, el SDK de Flutter al que pertenece el
/// `dart` que ejecuta este script y, por último, `flutter` del PATH.
String flutterExecutable() {
  final name = Platform.isWindows ? 'flutter.bat' : 'flutter';

  final fromEnv = Platform.environment['FLUTTER_ROOT'];
  if (fromEnv != null && fromEnv.isNotEmpty) {
    final candidate = File(_join(fromEnv, 'bin', name));
    if (candidate.existsSync()) {
      return candidate.path;
    }
  }

  // <flutter>/bin/cache/dart-sdk/bin/dart[.exe]
  final dart = File(Platform.resolvedExecutable);
  final root = dart.parent.parent.parent.parent.parent;
  final candidate = File(_join(root.path, 'bin', name));
  if (candidate.existsSync()) {
    return candidate.path;
  }

  return name;
}

/// Ruta del ejecutable `dart` que corre este script.
String dartExecutable() => Platform.resolvedExecutable;

/// Carpeta del SDK de Android, o `null` si no se localiza.
///
/// Orden: `ANDROID_HOME`, `ANDROID_SDK_ROOT`, `sdk.dir` de
/// `android/local.properties` y la ubicación por omisión de Android Studio.
String? androidSdkRoot() {
  for (final variable in const ['ANDROID_HOME', 'ANDROID_SDK_ROOT']) {
    final value = Platform.environment[variable];
    if (value != null && value.isNotEmpty && Directory(value).existsSync()) {
      return value;
    }
  }

  final properties = File(
    _join(projectRoot().path, 'android', 'local.properties'),
  );
  if (properties.existsSync()) {
    for (final line in properties.readAsLinesSync()) {
      if (line.startsWith('sdk.dir=')) {
        // En Windows el archivo escapa `\` y `:` al estilo de Java.
        final value = line
            .substring('sdk.dir='.length)
            .replaceAll(r'\\', r'\')
            .replaceAll(r'\:', ':')
            .trim();
        if (value.isNotEmpty && Directory(value).existsSync()) {
          return value;
        }
      }
    }
  }

  final env = Platform.environment;
  final defaults = <String?>[
    if (Platform.isWindows && env['LOCALAPPDATA'] != null)
      _join(env['LOCALAPPDATA']!, 'Android', 'Sdk'),
    if (Platform.isMacOS && env['HOME'] != null)
      _join(env['HOME']!, 'Library', 'Android', 'sdk'),
    if (Platform.isLinux && env['HOME'] != null)
      _join(env['HOME']!, 'Android', 'Sdk'),
  ];
  for (final candidate in defaults) {
    if (candidate != null && Directory(candidate).existsSync()) {
      return candidate;
    }
  }
  return null;
}

/// Ruta del ejecutable `adb`; recurre al PATH si no localiza el SDK.
String adbExecutable() {
  final name = Platform.isWindows ? 'adb.exe' : 'adb';
  final sdk = androidSdkRoot();
  if (sdk != null) {
    final candidate = File(_join(sdk, 'platform-tools', name));
    if (candidate.existsSync()) {
      return candidate.path;
    }
  }
  return name;
}

/// Resultado de un proceso que ya terminó.
final class CommandResult {
  const CommandResult(this.exitCode, this.stdout, this.stderr);

  final int exitCode;
  final String stdout;
  final String stderr;

  bool get succeeded => exitCode == 0;
}

/// Ejecuta un proceso y devuelve su salida completa, sin mostrarla.
///
/// Si el ejecutable no existe lanza [EnvironmentProblem] con un mensaje
/// que dice qué falta, en vez de una excepción del sistema.
Future<CommandResult> runCaptured(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Duration? timeout,
}) async {
  final Process process;
  try {
    process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory ?? projectRoot().path,
      runInShell: _needsShell(executable),
    );
  } on ProcessException catch (error) {
    throw EnvironmentProblem(
      'No se pudo ejecutar «$executable»: ${error.message}',
    );
  }
  final stdoutText = process.stdout.transform(_decoder).join();
  final stderrText = process.stderr.transform(_decoder).join();
  var exit = process.exitCode;
  if (timeout != null) {
    exit = exit.timeout(
      timeout,
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
  }
  return CommandResult(await exit, await stdoutText, await stderrText);
}

/// Ejecuta un proceso mostrando su salida en vivo y devuelve el código de
/// salida.
Future<int> runStreaming(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
}) async {
  final Process process;
  try {
    process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory ?? projectRoot().path,
      runInShell: _needsShell(executable),
      mode: ProcessStartMode.inheritStdio,
    );
  } on ProcessException catch (error) {
    throw EnvironmentProblem(
      'No se pudo ejecutar «$executable»: ${error.message}',
    );
  }
  return process.exitCode;
}

/// Los `.bat` de Windows (como `flutter.bat`) necesitan el intérprete.
bool _needsShell(String executable) =>
    Platform.isWindows &&
    (executable.toLowerCase().endsWith('.bat') ||
        executable.toLowerCase().endsWith('.cmd'));

const Utf8Decoder _decoder = Utf8Decoder(allowMalformed: true);

String _join(String first, [String? second, String? third, String? fourth]) =>
    [first, ?second, ?third, ?fourth].join(Platform.pathSeparator);
