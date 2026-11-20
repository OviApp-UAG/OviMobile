/// Corre en una sola orden todas las comprobaciones de OviMobile.
///
/// Uso:
///
/// ```text
/// dart run tool/verificar.dart [--apk] [--dispositivo <serial>]
///     [--permitir-desinstalar] [--ayuda]
/// ```
///
/// Pasos: formato, análisis estático y pruebas de host; con
/// `--dispositivo`, pruebas de integración y ensayo de cierre y reinicio en
/// ese dispositivo; con `--apk`, compilación del APK de depuración.
///
/// Códigos de salida: 0 todo pasó, 1 alguna comprobación falló, 2 el entorno
/// no permitió ejecutar, 64 argumentos incorrectos.
library;

import 'dart:io';

import 'src/device_guard.dart';
import 'src/environment.dart';

const String _usage = '''
Uso: dart run tool/verificar.dart [opciones]

Corre las comprobaciones de OviMobile y muestra un resumen al final.

Pasos:
  1. Formato         dart format --set-exit-if-changed (lib, test,
                     integration_test, tool)
  2. Análisis        flutter analyze
  3. Pruebas de host flutter test
  4. Dispositivo     protección contra pérdida de datos,
                     flutter test integration_test -d <serial> y
                     dart run tool/ensayo_reinicio.dart  (solo con --dispositivo)
  5. Compilación     flutter build apk --debug          (solo con --apk)

Los pasos 1 a 3 se corren siempre, aunque alguno falle. Los pasos 4 y 5 se
omiten si alguno de los pasos 1 a 3 no pasó. La compilación va al final para
que el APK que queda en build/ sea el de la app y no el de las pruebas.

Opciones:
  --apk                     Compila el APK de depuración.
  --dispositivo <serial>    Corre las pruebas en el dispositivo o emulador
                            indicado (consulta el serial con «flutter devices»).
  --permitir-desinstalar    Autoriza los pasos en dispositivo aunque OviApp
                            ya esté instalada: la sustituyen y desinstalan,
                            y se pierden sus datos locales. Sin esta opción,
                            si la app está instalada no se toca el
                            dispositivo. Solo junto con --dispositivo.
  --ayuda, -h               Muestra este texto.

Códigos de salida:
  0   todo lo ejecutado pasó
  1   alguna comprobación falló
  2   el entorno no permitió ejecutar (falta Flutter, falta un archivo…)
  64  argumentos incorrectos
''';

Future<void> main(List<String> arguments) async {
  final _Options options;
  try {
    options = _Options.parse(arguments);
  } on _UsageError catch (error) {
    stderr
      ..writeln('Error: ${error.message}')
      ..writeln()
      ..write(_usage);
    exit(ExitCodes.usage);
  }
  if (options.help) {
    stdout.write(_usage);
    exit(ExitCodes.ok);
  }

  final Directory root;
  try {
    root = projectRoot();
  } on EnvironmentProblem catch (problem) {
    stderr.writeln('Error del entorno: $problem');
    exit(ExitCodes.environment);
  }

  exit(await _Verifier(options, root).run());
}

/// Opciones de la línea de órdenes.
final class _Options {
  const _Options({
    required this.apk,
    required this.device,
    required this.allowUninstall,
    required this.help,
  });

  factory _Options.parse(List<String> arguments) {
    var apk = false;
    var allowUninstall = false;
    var help = false;
    String? device;

    for (var i = 0; i < arguments.length; i++) {
      final argument = arguments[i];
      switch (argument) {
        case '--apk':
          apk = true;
        case '--permitir-desinstalar':
          allowUninstall = true;
        case '--ayuda' || '-h' || '--help':
          help = true;
        case '--dispositivo':
          if (i + 1 >= arguments.length || arguments[i + 1].startsWith('-')) {
            throw const _UsageError(
              '--dispositivo necesita el serial del dispositivo.',
            );
          }
          device = arguments[++i];
        default:
          if (argument.startsWith('--dispositivo=')) {
            final value = argument.substring('--dispositivo='.length);
            if (value.isEmpty) {
              throw const _UsageError(
                '--dispositivo necesita el serial del dispositivo.',
              );
            }
            device = value;
          } else {
            throw _UsageError('Argumento desconocido: «$argument».');
          }
      }
    }

    if (allowUninstall && device == null) {
      throw const _UsageError(
        '--permitir-desinstalar solo tiene sentido junto con --dispositivo.',
      );
    }

    return _Options(
      apk: apk,
      device: device,
      allowUninstall: allowUninstall,
      help: help,
    );
  }

  final bool apk;
  final String? device;
  final bool allowUninstall;
  final bool help;
}

final class _UsageError implements Exception {
  const _UsageError(this.message);

  final String message;
}

enum _Outcome { passed, failed, environment, blocked, skipped }

/// Resultado de un paso, para el resumen final.
final class _StepResult {
  _StepResult(this.title, this.outcome, {this.elapsed, this.note});

  final String title;
  final _Outcome outcome;
  final Duration? elapsed;
  final String? note;
}

final class _Verifier {
  _Verifier(this.options, this.root);

  final _Options options;
  final Directory root;
  final List<_StepResult> _results = [];
  final _Style _style = _Style.detect();

  Future<int> run() async {
    final flutter = flutterExecutable();
    final flutterProblem = _checkExecutable(flutter, 'Flutter');

    // 1. Formato.
    final formatDirs = [
      for (final name in const ['lib', 'test', 'integration_test', 'tool'])
        if (Directory(_path(name)).existsSync()) name,
    ];
    await _step(
      'Formato',
      'dart format --output=none --set-exit-if-changed ${formatDirs.join(' ')}',
      () => runStreaming(dartExecutable(), [
        'format',
        '--output=none',
        '--set-exit-if-changed',
        ...formatDirs,
      ]),
      failureNote:
          'hay archivos sin formato; corrige con «dart format '
          '${formatDirs.join(' ')}»',
    );

    // 2. Análisis.
    await _step(
      'Análisis',
      'flutter analyze',
      () => runStreaming(flutter, ['analyze']),
      environmentProblem: flutterProblem,
    );

    // 3. Pruebas de host.
    await _step(
      'Pruebas de host',
      'flutter test',
      () => runStreaming(flutter, ['test']),
      environmentProblem: flutterProblem,
    );

    final basicsPassed = _results.every((r) => r.outcome == _Outcome.passed);
    const skipNote = 'se omitió porque falló alguno de los pasos 1 a 3';

    // 4. Dispositivo.
    final device = options.device;
    if (device != null) {
      if (!basicsPassed) {
        _skip('Protección del dispositivo', skipNote);
        _skip('Integración en dispositivo', skipNote);
        _skip('Ensayo de cierre y reinicio', skipNote);
      } else if (!await _deviceGuard(device)) {
        const note =
            'se omitió porque la protección del dispositivo no permitió '
            'continuar';
        _skip('Integración en dispositivo', note);
        _skip('Ensayo de cierre y reinicio', note);
      } else {
        await _step(
          'Integración en dispositivo',
          'flutter test integration_test -d $device',
          () =>
              runStreaming(flutter, ['test', 'integration_test', '-d', device]),
          environmentProblem:
              flutterProblem ??
              (Directory(_path('integration_test')).existsSync()
                  ? null
                  : 'no existe la carpeta integration_test'),
          gradle: true,
        );

        final rehearsal = ['tool', 'ensayo_reinicio.dart'].join('/');
        final rehearsalArgs = [
          'run',
          rehearsal,
          '--dispositivo',
          device,
          if (options.allowUninstall) '--permitir-desinstalar',
        ];
        await _step(
          'Ensayo de cierre y reinicio',
          'dart ${rehearsalArgs.join(' ')}',
          () => runStreaming(dartExecutable(), rehearsalArgs),
          environmentProblem:
              File(_path('tool', 'ensayo_reinicio.dart')).existsSync()
              ? null
              : 'no existe $rehearsal; el ensayo todavía no está disponible',
          interpretExit: (code) => switch (code) {
            ExitCodes.ok => (_Outcome.passed, null),
            ExitCodes.environment => (
              _Outcome.environment,
              'el entorno no permitió correr el ensayo',
            ),
            ExitCodes.usage => (
              _Outcome.failed,
              'el ensayo rechazó los argumentos (código 64)',
            ),
            _ => (_Outcome.failed, null),
          },
          gradle: true,
        );
      }
    }

    // 5. Compilación. Va al final a propósito: las pruebas en dispositivo
    // dejan en build/ un APK que no es la app (el de integration_test), y
    // así el último app-debug.apk que queda siempre es el de OviApp.
    if (options.apk) {
      if (basicsPassed) {
        await _step(
          'Compilación APK',
          'flutter build apk --debug',
          () => runStreaming(flutter, ['build', 'apk', '--debug']),
          environmentProblem: flutterProblem,
          gradle: true,
        );
      } else {
        _skip('Compilación APK', skipNote);
      }
    }

    return _summarize();
  }

  /// Comprueba, antes de cualquier paso que instale o desinstale, que el
  /// dispositivo no tenga ya OviApp con datos que se perderían. Devuelve
  /// `true` si se puede continuar. No modifica el dispositivo.
  Future<bool> _deviceGuard(String device) async {
    const title = 'Protección del dispositivo';
    final number = _results.length + 1;
    stdout
      ..writeln()
      ..writeln(_style.bold('== $number. $title =='))
      ..writeln(
        'Se comprueba si $oviApplicationId ya está instalado en $device '
        'antes de instalar o desinstalar nada.',
      );

    final watch = Stopwatch()..start();
    final InstallGuardVerdict verdict;
    try {
      verdict = await checkInstallGuard(
        adb: adbExecutable(),
        serial: device,
        allowUninstall: options.allowUninstall,
      );
    } on EnvironmentProblem catch (problem) {
      watch.stop();
      stdout.writeln(_style.red('✗ $title: no se pudo ejecutar — $problem'));
      _results.add(
        _StepResult(
          title,
          _Outcome.environment,
          elapsed: watch.elapsed,
          note: problem.message,
        ),
      );
      return false;
    }
    watch.stop();

    switch (verdict) {
      case InstallGuardVerdict.clear:
        stdout.writeln(
          _style.green('✓ $title: la aplicación no está instalada.'),
        );
      case InstallGuardVerdict.authorized:
        stdout.writeln(_style.yellow(installedAppWarning(device)));
      case InstallGuardVerdict.refused:
        stdout.writeln(_style.red(installedAppRefusal(device)));
        _results.add(
          _StepResult(
            title,
            _Outcome.blocked,
            elapsed: watch.elapsed,
            note:
                'OviApp ya está instalada en $device y no se indicó '
                '$allowUninstallFlag; no se modificó el dispositivo',
          ),
        );
        return false;
    }
    _results.add(_StepResult(title, _Outcome.passed, elapsed: watch.elapsed));
    return true;
  }

  /// Ejecuta un paso, mide su duración y guarda el resultado.
  Future<void> _step(
    String title,
    String command,
    Future<int> Function() action, {
    String? environmentProblem,
    String? failureNote,
    (_Outcome, String?) Function(int exitCode)? interpretExit,
    bool gradle = false,
  }) async {
    final number = _results.length + 1;
    stdout
      ..writeln()
      ..writeln(_style.bold('== $number. $title =='))
      ..writeln('\$ $command');

    if (environmentProblem != null) {
      stdout.writeln(_style.red('No se pudo ejecutar: $environmentProblem'));
      _results.add(
        _StepResult(title, _Outcome.environment, note: environmentProblem),
      );
      return;
    }

    final watch = Stopwatch()..start();
    _Outcome outcome;
    String? note;
    try {
      final code = await action();
      if (interpretExit != null) {
        (outcome, note) = interpretExit(code);
      } else {
        outcome = code == 0 ? _Outcome.passed : _Outcome.failed;
      }
      if (outcome == _Outcome.failed) {
        note ??= failureNote ?? 'terminó con código $code';
      }
    } on EnvironmentProblem catch (problem) {
      outcome = _Outcome.environment;
      note = problem.message;
    }
    watch.stop();

    _results.add(
      _StepResult(title, outcome, elapsed: watch.elapsed, note: note),
    );
    final elapsed = _formatDuration(watch.elapsed);
    switch (outcome) {
      case _Outcome.passed:
        stdout.writeln(_style.green('✓ $title: pasó ($elapsed)'));
      case _Outcome.failed:
        stdout.writeln(_style.red('✗ $title: falló ($elapsed) — $note'));
      case _Outcome.environment:
        stdout.writeln(_style.red('✗ $title: no se pudo ejecutar — $note'));
      case _Outcome.blocked:
      case _Outcome.skipped:
        break;
    }
    if (gradle && outcome != _Outcome.passed) {
      _maybeLoopbackHint();
    }
  }

  void _skip(String title, String note) {
    _results.add(_StepResult(title, _Outcome.skipped, note: note));
  }

  var _hintShown = false;

  /// Pista para el fallo de Gradle en Windows con espacios en %TEMP%.
  void _maybeLoopbackHint() {
    if (_hintShown || !Platform.isWindows) {
      return;
    }
    final options = Platform.environment['JAVA_TOOL_OPTIONS'] ?? '';
    if (options.contains('jdk.net.unixdomain.tmpdir')) {
      return;
    }
    _hintShown = true;
    stdout.writeln(
      _style.yellow(
        'Pista: si Gradle dijo «Unable to establish loopback connection», '
        'define JAVA_TOOL_OPTIONS=-Djdk.net.unixdomain.tmpdir=<carpeta sin '
        'espacios> y vuelve a intentarlo.',
      ),
    );
  }

  int _summarize() {
    final titleWidth = _results.fold<int>(
      'Paso'.length,
      (width, r) => r.title.length > width ? r.title.length : width,
    );
    const resultWidth = 'no ejecutado'.length + 2;

    stdout
      ..writeln()
      ..writeln(_style.bold('== Resumen =='))
      ..writeln(
        '${'Paso'.padRight(titleWidth)}  '
        '${'Resultado'.padRight(resultWidth)}  Duración',
      )
      ..writeln('${'-' * titleWidth}  ${'-' * resultWidth}  --------');

    for (final result in _results) {
      final (symbol, label) = switch (result.outcome) {
        _Outcome.passed => ('✓', 'pasó'),
        _Outcome.failed => ('✗', 'falló'),
        _Outcome.environment => ('✗', 'no ejecutado'),
        _Outcome.blocked => ('✗', 'detenido'),
        _Outcome.skipped => ('-', 'omitido'),
      };
      final cell = '$symbol $label'.padRight(resultWidth);
      final colored = switch (result.outcome) {
        _Outcome.passed => _style.green(cell),
        _Outcome.skipped => cell,
        _ => _style.red(cell),
      };
      final elapsed = result.elapsed == null
          ? '—'
          : _formatDuration(result.elapsed!);
      stdout.writeln(
        '${result.title.padRight(titleWidth)}  $colored  $elapsed',
      );
      if (result.note != null && result.outcome != _Outcome.passed) {
        stdout.writeln('${' ' * titleWidth}    ${result.note}');
      }
    }

    final failed = _results.any((r) => r.outcome == _Outcome.failed);
    final environment = _results.any((r) => r.outcome == _Outcome.environment);
    final blocked = _results.any((r) => r.outcome == _Outcome.blocked);
    stdout.writeln();
    if (failed) {
      stdout.writeln(_style.red('Resultado: hay comprobaciones que fallaron.'));
      return ExitCodes.failed;
    }
    if (environment) {
      stdout.writeln(
        _style.red('Resultado: el entorno no permitió ejecutar algún paso.'),
      );
      return ExitCodes.environment;
    }
    if (blocked) {
      stdout.writeln(
        _style.red(
          'Resultado: la protección del dispositivo detuvo los pasos en '
          'dispositivo; no se instaló ni desinstaló nada.',
        ),
      );
      return ExitCodes.environment;
    }
    stdout.writeln(_style.green('Resultado: todo lo ejecutado pasó.'));
    return ExitCodes.ok;
  }

  /// Devuelve un problema si [executable] es un nombre suelto que no está
  /// en el PATH (así no se confunde «falta Flutter» con «falló la prueba»).
  String? _checkExecutable(String executable, String label) {
    if (executable.contains('/') || executable.contains(r'\')) {
      return File(executable).existsSync() ? null : 'no existe $executable';
    }
    final path = Platform.environment['PATH'] ?? '';
    final separator = Platform.isWindows ? ';' : ':';
    for (final dir in path.split(separator)) {
      if (dir.isNotEmpty &&
          File('$dir${Platform.pathSeparator}$executable').existsSync()) {
        return null;
      }
    }
    return 'no se encontró $label: define FLUTTER_ROOT, ejecuta este script '
        'con el dart de Flutter o agrega flutter al PATH';
  }

  String _path(String first, [String? second]) =>
      [root.path, first, ?second].join(Platform.pathSeparator);
}

String _formatDuration(Duration duration) {
  final seconds = duration.inMilliseconds / 1000;
  if (seconds < 60) {
    return '${seconds.toStringAsFixed(1)} s';
  }
  final minutes = duration.inMinutes;
  final rest = duration.inSeconds - minutes * 60;
  return '$minutes min ${rest.toString().padLeft(2, '0')} s';
}

/// Colores ANSI opcionales: se desactivan si stdout no es una terminal o si
/// existe la variable `NO_COLOR`.
final class _Style {
  const _Style(this.enabled);

  factory _Style.detect() => _Style(
    stdout.hasTerminal &&
        stdout.supportsAnsiEscapes &&
        !Platform.environment.containsKey('NO_COLOR'),
  );

  final bool enabled;

  String _wrap(String code, String text) =>
      enabled ? '\x1B[${code}m$text\x1B[0m' : text;

  String bold(String text) => _wrap('1', text);
  String red(String text) => _wrap('31', text);
  String green(String text) => _wrap('32', text);
  String yellow(String text) => _wrap('33', text);
}
