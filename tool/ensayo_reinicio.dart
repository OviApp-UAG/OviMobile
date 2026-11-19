// Ensayo de cierre y reinicio durante una captura, en un dispositivo real o
// emulador Android (MOB-003, RNF-01, RNF-03, RNF-07).
//
//   dart run tool/ensayo_reinicio.dart --dispositivo <serial> [--ciclos N]
//       [--modo debug|release] [--reinicio-dispositivo]
//       [--permitir-desinstalar] [--evidencia <carpeta>] [--ayuda]
//
// Compila e instala la herramienta de ensayo (tool/restart_rehearsal/), que
// captura sin parar sobre el almacenamiento real del teléfono (SQLCipher y
// almacén seguro). En cada ciclo la lanza, espera a que acuse varias
// operaciones guardadas y mata el proceso en plena captura con
// `am force-stop`. Al relanzarla comprueba que todo lo acusado sigue ahí, sin
// huecos, sin duplicados y sin filas a medias, y que el borrador sobrevivió.
// Al final desinstala la herramienta y deja la evidencia en Markdown.
//
// El protocolo de líneas `OVI_ENSAYO …` está documentado en
// tool/restart_rehearsal/main.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'src/environment.dart';

const String _package = 'com.oviapp.ovimobile';
const String _activity = '$_package/.MainActivity';
const String _target = 'tool/restart_rehearsal/main.dart';
const String _prefix = 'OVI_ENSAYO';

/// Operaciones nuevas acusadas que se esperan antes de cada cierre.
const int _minAcked = 15;

const Duration _reportTimeout = Duration(seconds: 120);
const Duration _captureTimeout = Duration(seconds: 120);
const Duration _bootTimeout = Duration(minutes: 6);

const String _usage =
    '''
Ensayo de cierre y reinicio durante una captura (MOB-003).

Uso:
  dart run tool/ensayo_reinicio.dart --dispositivo <serial> [opciones]

Opciones:
  --dispositivo <serial>   Dispositivo o emulador de `adb devices` (obligatorio).
  --ciclos <N>             Cierres forzados en plena captura (por omisión 3).
  --modo debug|release     Modo de compilación de la herramienta (por omisión
                           debug).
  --reinicio-dispositivo   Agrega un ciclo en que se reinicia el dispositivo
                           (adb reboot) en lugar de cerrar la app.
  --permitir-desinstalar   Permite continuar aunque $_package ya esté
                           instalado. La herramienta usa el mismo
                           identificador que la app, así que esa instalación
                           y sus datos locales se BORRAN.
  --evidencia <carpeta>    Dónde guardar la evidencia (por omisión
                           build/evidencia).
  --ayuda                  Muestra esta ayuda.

Códigos de salida: 0 pasó, 1 el ensayo detectó pérdida o corrupción,
2 no se pudo ejecutar (entorno), 64 argumentos incorrectos.

En Windows, si Gradle falla con «Unable to establish loopback connection»,
define antes JAVA_TOOL_OPTIONS=-Djdk.net.unixdomain.tmpdir=<carpeta corta>.
''';

Future<void> main(List<String> arguments) async {
  final code = await _main(arguments);
  // Cierra cualquier proceso hijo (logcat) que siguiera abierto.
  exit(code);
}

Future<int> _main(List<String> arguments) async {
  final _Options options;
  try {
    options = _Options.parse(arguments);
  } on FormatException catch (error) {
    stderr.writeln('Argumentos incorrectos: ${error.message}');
    stderr.writeln('Usa --ayuda para ver las opciones.');
    return ExitCodes.usage;
  }
  if (options.help) {
    stdout.write(_usage);
    return ExitCodes.ok;
  }

  final rehearsal = _Rehearsal(options);
  try {
    return await rehearsal.run();
  } on EnvironmentProblem catch (problem) {
    stderr.writeln('No se pudo completar el ensayo: ${problem.message}');
    rehearsal.environmentProblem = problem.message;
    await rehearsal.writeEvidenceIfStarted();
    return ExitCodes.environment;
  } finally {
    await rehearsal.cleanUp();
  }
}

// ---------------------------------------------------------------------------
// Argumentos

final class _Options {
  _Options({
    required this.serial,
    required this.cycles,
    required this.mode,
    required this.deviceReboot,
    required this.allowUninstall,
    required this.evidenceDir,
    required this.help,
  });

  factory _Options.parse(List<String> arguments) {
    String? serial;
    var cycles = 3;
    var mode = 'debug';
    var reboot = false;
    var allowUninstall = false;
    var evidence = 'build/evidencia';
    var help = false;

    for (var i = 0; i < arguments.length; i++) {
      var argument = arguments[i];
      String? inlineValue;
      final eq = argument.indexOf('=');
      if (argument.startsWith('--') && eq > 0) {
        inlineValue = argument.substring(eq + 1);
        argument = argument.substring(0, eq);
      }
      String value() {
        if (inlineValue != null) {
          return inlineValue;
        }
        if (i + 1 >= arguments.length || arguments[i + 1].startsWith('--')) {
          throw FormatException('falta el valor de $argument');
        }
        return arguments[++i];
      }

      void noValue() {
        if (inlineValue != null) {
          throw FormatException('$argument no lleva valor');
        }
      }

      switch (argument) {
        case '--dispositivo':
          serial = value();
        case '--ciclos':
          final text = value();
          final parsed = int.tryParse(text);
          if (parsed == null || parsed < 1 || parsed > 100) {
            throw FormatException(
              '--ciclos debe ser un entero entre 1 y 100 (se recibió «$text»)',
            );
          }
          cycles = parsed;
        case '--modo':
          mode = value();
          if (mode != 'debug' && mode != 'release') {
            throw FormatException(
              '--modo debe ser debug o release (se recibió «$mode»)',
            );
          }
        case '--reinicio-dispositivo':
          noValue();
          reboot = true;
        case '--permitir-desinstalar':
          noValue();
          allowUninstall = true;
        case '--evidencia':
          evidence = value();
          if (evidence.trim().isEmpty) {
            throw const FormatException('--evidencia no puede estar vacío');
          }
        case '--ayuda':
        case '-h':
        case '--help':
          noValue();
          help = true;
        default:
          throw FormatException('opción desconocida «${arguments[i]}»');
      }
    }
    if (!help && (serial == null || serial.trim().isEmpty)) {
      throw const FormatException('falta --dispositivo <serial>');
    }
    return _Options(
      serial: serial ?? '',
      cycles: cycles,
      mode: mode,
      deviceReboot: reboot,
      allowUninstall: allowUninstall,
      evidenceDir: evidence,
      help: help,
    );
  }

  final String serial;
  final int cycles;
  final String mode;
  final bool deviceReboot;
  final bool allowUninstall;
  final String evidenceDir;
  final bool help;
}

// ---------------------------------------------------------------------------
// adb

final class _Adb {
  _Adb(this.executable, this.serial);

  final String executable;
  final String serial;

  Future<CommandResult> call(
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 60),
  }) => runCaptured(executable, ['-s', serial, ...arguments], timeout: timeout);

  Future<String> shell(String command) async =>
      (await call(['shell', command])).stdout.trim();

  Future<String> prop(String name) => shell('getprop $name');

  Future<bool> packageInstalled() async {
    final result = await call(['shell', 'pm', 'path', _package]);
    return result.stdout.contains('package:');
  }

  Future<bool> processAlive() async {
    final result = await call(['shell', 'pidof', _package]);
    return result.stdout.trim().isNotEmpty;
  }
}

/// Línea `OVI_ENSAYO <TIPO> [posicional] [clave=valor]…`.
final class _Event {
  _Event(this.kind, this.fields, this.positional, this.text);

  static _Event? parse(String line) {
    final start = line.indexOf('$_prefix ');
    if (start < 0) {
      return null;
    }
    final text = line.substring(start + _prefix.length + 1).trim();
    final tokens = text.split(RegExp(r'\s+'));
    if (tokens.isEmpty || tokens.first.isEmpty) {
      return null;
    }
    final fields = <String, String>{};
    final positional = <String>[];
    for (final token in tokens.skip(1)) {
      final eq = token.indexOf('=');
      if (eq > 0) {
        fields[token.substring(0, eq)] = token.substring(eq + 1);
      } else {
        positional.add(token);
      }
    }
    return _Event(tokens.first, fields, positional, text);
  }

  final String kind;
  final Map<String, String> fields;
  final List<String> positional;

  /// La línea sin el prefijo.
  final String text;

  int? intField(String name) => int.tryParse(fields[name] ?? '');
}

/// Lectura continua de logcat (etiquetas `flutter` y `AndroidRuntime`).
final class _LogcatCapture {
  _LogcatCapture._(this._process) {
    _process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
          final clean = line.trimRight();
          raw.add(clean);
          final event = _Event.parse(clean);
          if (event != null) {
            events.add(event);
          }
        });
    _process.stderr.drain<void>();
  }

  static Future<_LogcatCapture> start(_Adb adb) async {
    final Process process;
    try {
      process = await Process.start(adb.executable, [
        '-s',
        adb.serial,
        'logcat',
        '-v',
        'brief',
        'flutter:V',
        'AndroidRuntime:E',
        '*:S',
      ]);
    } on ProcessException catch (error) {
      throw EnvironmentProblem('No se pudo leer logcat: ${error.message}');
    }
    return _LogcatCapture._(process);
  }

  final Process _process;
  final List<String> raw = [];
  final List<_Event> events = [];
  bool _stopped = false;

  Future<bool> waitFor(bool Function() condition, Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (condition()) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return condition();
  }

  Future<void> stop({Duration grace = const Duration(seconds: 1)}) async {
    if (_stopped) {
      return;
    }
    _stopped = true;
    await Future<void>.delayed(grace);
    _process.kill();
    await _process.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () => -1,
    );
  }
}

// ---------------------------------------------------------------------------
// Reporte de un arranque

final class _LaunchReport {
  _LaunchReport(List<_Event> events) {
    for (final event in events) {
      lastLine = event.text;
      switch (event.kind) {
        case 'INICIO':
          started = true;
          boot = event.intField('arranque');
        case 'ERROR':
        case 'ERROR_LECTURA':
          error = '${event.kind} ${event.positional.join(' ')}'.trim();
        case 'ENCONTRADA':
          found.add((
            event.intField('seq') ?? -1,
            event.fields['ok'] == 'true',
          ));
        case 'BORRADOR':
          if (event.positional.contains('ausente')) {
            draftPresent = false;
          } else {
            draftPresent = true;
            draftStep = event.intField('paso');
            draftOk = event.fields['ok'] == 'true';
          }
        case 'RESUMEN':
          summary = event.fields;
        case 'CAPTURA':
          captureFrom = event.intField('desde');
        case 'BORRADOR_GUARDADO':
          final step = event.intField('paso');
          if (step != null && (lastDraftAck == null || step > lastDraftAck!)) {
            lastDraftAck = step;
          }
        case 'ENCOLADA':
          final seq = event.intField('seq');
          if (seq != null) {
            acked.add(seq);
          }
        case 'DUPLICADA':
          duplicates.add(event.intField('seq') ?? -1);
        case 'FALLO_ESCRITURA':
          writeFailure = event.positional.join(' ');
        case 'TOPE':
          reachedLimit = true;
      }
    }
  }

  bool started = false;
  int? boot;
  String? error;
  final List<(int, bool)> found = [];
  bool? draftPresent;
  int? draftStep;
  bool draftOk = false;
  Map<String, String>? summary;
  int? captureFrom;
  int? lastDraftAck;
  final Set<int> acked = {};
  final List<int> duplicates = [];
  String? writeFailure;
  bool reachedLimit = false;

  /// Última línea del protocolo recibida (sin el prefijo).
  String? lastLine;

  bool get reported => summary != null || error != null;

  int get lastFound => found.fold(0, (a, b) => b.$1 > a ? b.$1 : a);

  int get invalid => found.where((f) => !f.$2).length;
}

enum _CloseKind {
  forceStop('cierre forzado (am force-stop)'),
  reboot('reinicio del dispositivo (adb reboot)'),
  verifyOnly('solo verificación');

  const _CloseKind(this.label);

  final String label;
}

final class _CycleRecord {
  _CycleRecord(this.number, this.closeKind);

  final int number;
  final _CloseKind closeKind;

  /// Lo que se esperaba encontrar al arrancar (del cierre anterior).
  int expectedAcked = 0;
  int? expectedDraft;

  _LaunchReport? report;
  final List<String> problems = [];
  String? logFile;
  bool processKilled = false;

  /// El arranque llegó a su final (con o sin problemas).
  bool completed = false;

  bool get passed => completed && problems.isEmpty;
}

// ---------------------------------------------------------------------------
// Ensayo

final class _Rehearsal {
  _Rehearsal(this.options);

  final _Options options;
  late final _Adb _adb;
  late final Directory _root;
  late final DateTime _startedUtc;
  late final String _stamp;
  late final Directory _evidenceDir;

  bool _started = false;
  bool _installedByUs = false;
  bool _uninstallAttempted = false;
  bool _uninstalled = false;
  String? environmentProblem;
  final List<(String, String)> _device = [];
  final List<_CycleRecord> _cycles = [];
  final List<_LogcatCapture> _captures = [];
  String _commit = 'no disponible';
  String _dirtyTree = 'no disponible';
  String? _apkPath;

  Future<int> run() async {
    _root = projectRoot();
    _adb = _Adb(adbExecutable(), options.serial);
    _startedUtc = DateTime.now().toUtc();
    _stamp = _formatStamp(_mexicoCity(_startedUtc));
    final evidence = options.evidenceDir.replaceAll(
      Platform.isWindows ? '/' : r'\',
      Platform.pathSeparator,
    );
    _evidenceDir = Directory(
      File(evidence).isAbsolute
          ? evidence
          : '${_root.path}${Platform.pathSeparator}$evidence',
    );

    _say(
      'Ensayo de cierre y reinicio — dispositivo ${options.serial}, '
      '${options.cycles} ciclo(s), modo ${options.mode}'
      '${options.deviceReboot ? ', con reinicio del dispositivo' : ''}.',
    );

    await _checkDevice();
    if (await _adb.packageInstalled()) {
      if (!options.allowUninstall) {
        stderr.writeln(
          'El paquete $_package ya está instalado en ${options.serial}.\n'
          'La herramienta de ensayo usa el mismo identificador que la app '
          'OviApp y al terminar se desinstala; eso borraría la instalación '
          'actual y sus datos locales (incluidas operaciones pendientes y '
          'claves del almacén seguro). No se modificó nada.\n'
          'Si ese dispositivo es solo de pruebas y aceptas perder esos datos, '
          'vuelve a ejecutar con --permitir-desinstalar.',
        );
        return ExitCodes.environment;
      }
      _say(
        '$_package ya estaba instalado; se desinstala porque se indicó '
        '--permitir-desinstalar (sus datos locales se pierden).',
      );
      _started = true;
      _installedByUs = true; // a partir de aquí siempre se desinstala
      final result = await _adb.call(['uninstall', _package]);
      if (!result.stdout.contains('Success')) {
        throw EnvironmentProblem(
          'No se pudo desinstalar $_package: '
          '${_lastLines(result.stdout + result.stderr)}',
        );
      }
    }
    _started = true;

    await _readContext();
    await _build();
    await _install();

    final launches = [
      for (var i = 0; i < options.cycles; i++) _CloseKind.forceStop,
      if (options.deviceReboot) _CloseKind.reboot,
      _CloseKind.verifyOnly,
    ];

    Set<int> expectedAcked = {};
    int? expectedDraft;
    var previousLast = 0;
    for (var i = 0; i < launches.length; i++) {
      final record = _CycleRecord(i + 1, launches[i])
        ..expectedAcked = expectedAcked.length
        ..expectedDraft = expectedDraft;
      _cycles.add(record);
      final report = await _launch(
        record,
        expectedAcked,
        expectedDraft,
        [previousLast, ...expectedAcked].reduce(max),
      );
      if (report == null) {
        break; // no informó: no tiene sentido seguir
      }
      previousLast = max(report.lastFound, previousLast);
      if (report.acked.isNotEmpty) {
        previousLast = max(previousLast, report.acked.reduce(max));
      }
      expectedAcked = {...report.acked};
      expectedDraft = report.lastDraftAck;
      _say(
        record.passed
            ? '  Resultado del arranque ${record.number}: correcto.'
            : '  Resultado del arranque ${record.number}: FALLA.',
      );
      if (record.problems.any((p) => p.startsWith('!'))) {
        break;
      }
    }

    final passed = _cycles.isNotEmpty && _cycles.every((c) => c.passed);
    await _uninstall();
    await _writeEvidence(passed: passed);
    if (passed) {
      _say(
        'VEREDICTO: el ensayo pasó. Nada se perdió, duplicó ni quedó a '
        'medias en ${_cycles.length} arranques.',
      );
      return ExitCodes.ok;
    }
    stderr.writeln('VEREDICTO: el ensayo FALLÓ.');
    for (final cycle in _cycles.where((c) => !c.passed)) {
      for (final problem in cycle.problems) {
        stderr.writeln('  Arranque ${cycle.number}: ${_plain(problem)}');
      }
    }
    return ExitCodes.failed;
  }

  // -- preparación --------------------------------------------------------

  Future<void> _checkDevice() async {
    final result = await runCaptured(_adb.executable, ['devices']);
    if (!result.succeeded) {
      throw EnvironmentProblem(
        'adb no respondió (${_adb.executable}). ¿Está instalado el SDK de '
        'Android?',
      );
    }
    String? state;
    for (final line in const LineSplitter().convert(result.stdout)) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length >= 2 && parts.first == options.serial) {
        state = parts[1];
      }
    }
    if (state == null) {
      throw EnvironmentProblem(
        'El dispositivo «${options.serial}» no aparece en `adb devices`. '
        'Conéctalo o arranca el emulador.',
      );
    }
    if (state != 'device') {
      throw EnvironmentProblem(
        'El dispositivo «${options.serial}» no está en línea (estado: '
        '$state).',
      );
    }
    if (await _adb.prop('sys.boot_completed') != '1') {
      throw EnvironmentProblem(
        'El dispositivo «${options.serial}» todavía no termina de arrancar.',
      );
    }
  }

  Future<void> _readContext() async {
    final head = await _git(['rev-parse', '--short', 'HEAD']);
    if (head != null && head.isNotEmpty) {
      _commit = head;
    }
    final status = await _git(['status', '--porcelain']);
    if (status != null) {
      final changed = const LineSplitter()
          .convert(status)
          .where((l) => l.trim().isNotEmpty)
          .length;
      _dirtyTree = changed == 0
          ? 'no (árbol limpio)'
          : 'sí ($changed archivo(s) con cambios sin commit)';
    }

    Future<void> add(String label, Future<String> value) async {
      String text;
      try {
        text = (await value).trim();
      } on EnvironmentProblem catch (problem) {
        text = 'no disponible (${problem.message})';
      }
      _device.add((label, text.isEmpty ? '(vacío)' : text));
    }

    await add(
      'Fabricante (ro.product.manufacturer)',
      _adb.prop('ro.product.manufacturer'),
    );
    await add('Modelo (ro.product.model)', _adb.prop('ro.product.model'));
    await add(
      'Android (ro.build.version.release)',
      _adb.prop('ro.build.version.release'),
    );
    await add(
      'Nivel de API (ro.build.version.sdk)',
      _adb.prop('ro.build.version.sdk'),
    );
    await add('ABI (ro.product.cpu.abi)', _adb.prop('ro.product.cpu.abi'));
    final qemu = await _adb.prop('ro.kernel.qemu');
    final bootQemu = await _adb.prop('ro.boot.qemu');
    _device.add((
      'Emulador (ro.kernel.qemu / ro.boot.qemu)',
      (qemu == '1' || bootQemu == '1')
          ? 'sí (ro.kernel.qemu=${_orEmpty(qemu)}, '
                'ro.boot.qemu=${_orEmpty(bootQemu)})'
          : 'no (ro.kernel.qemu=${_orEmpty(qemu)}, '
                'ro.boot.qemu=${_orEmpty(bootQemu)})',
    ));
    final meminfo = await _adb.shell('cat /proc/meminfo');
    final memLine = const LineSplitter()
        .convert(meminfo)
        .firstWhere((l) => l.startsWith('MemTotal'), orElse: () => '');
    final kb = int.tryParse(RegExp(r'(\d+)').stringMatch(memLine) ?? '');
    _device.add((
      'RAM total (/proc/meminfo)',
      kb == null
          ? 'no disponible'
          : '${(kb / 1024 / 1024).toStringAsFixed(2)} GiB ($kb kB)',
    ));
    await add('Espacio en /data (df -h /data)', _dfData());
    await add('Pantalla (wm size)', _adb.shell('wm size'));
    await add('Densidad (wm density)', _adb.shell('wm density'));
    await add(
      'Escala de fuente (settings get system font_scale)',
      _adb.shell('settings get system font_scale'),
    );
    await add('Idioma (persist.sys.locale / ro.product.locale)', () async {
      final locale = await _adb.prop('persist.sys.locale');
      return locale.isNotEmpty ? locale : await _adb.prop('ro.product.locale');
    }());
    await add(
      'Zona horaria (persist.sys.timezone)',
      _adb.prop('persist.sys.timezone'),
    );
  }

  Future<String> _dfData() async {
    final text = await _adb.shell('df -h /data');
    final lines = const LineSplitter()
        .convert(text)
        .where((l) => l.trim().isNotEmpty)
        .toList();
    if (lines.length < 2) {
      return text;
    }
    final parts = lines.last.trim().split(RegExp(r'\s+'));
    // Filesystem Size Used Avail Use% Mounted
    if (parts.length >= 6) {
      return 'libre ${parts[3]} de ${parts[1]} (usado ${parts[4]})';
    }
    return lines.last.trim();
  }

  Future<String?> _git(List<String> arguments) async {
    try {
      final result = await runCaptured(
        'git',
        arguments,
        timeout: const Duration(seconds: 20),
      );
      return result.succeeded ? result.stdout.trim() : null;
    } on EnvironmentProblem {
      return null;
    }
  }

  Future<void> _build() async {
    _say(
      'Compilando la herramienta de ensayo ($_target, modo '
      '${options.mode})…',
    );
    final code = await runStreaming(flutterExecutable(), [
      'build',
      'apk',
      '--${options.mode}',
      '-t',
      _target,
    ]);
    final apk = File(
      [
        _root.path,
        'build',
        'app',
        'outputs',
        'flutter-apk',
        'app-${options.mode}.apk',
      ].join(Platform.pathSeparator),
    );
    if (code != 0 || !apk.existsSync()) {
      throw EnvironmentProblem(
        'La compilación del APK de ensayo falló (código $code). Si Gradle '
        'reporta «Unable to establish loopback connection», define '
        'JAVA_TOOL_OPTIONS=-Djdk.net.unixdomain.tmpdir=<carpeta corta> y '
        'vuelve a intentarlo.',
      );
    }

    // `flutter build apk` deja la herramienta en la misma ruta y con el mismo
    // nombre que el APK de la app. Se mueve a una carpeta propia para que
    // nadie instale la herramienta creyendo que es OviApp.
    final separator = Platform.pathSeparator;
    final toolDir = Directory([_root.path, 'build', 'ensayo'].join(separator))
      ..createSync(recursive: true);
    final toolApk = File(
      '${toolDir.path}${separator}herramienta-ensayo-${options.mode}.apk',
    );
    if (toolApk.existsSync()) {
      toolApk.deleteSync();
    }
    _apkPath = apk.renameSync(toolApk.path).path;
    for (final leftover in [
      File('${apk.path}.sha1'),
      File(
        [
          _root.path,
          'build',
          'app',
          'outputs',
          'apk',
          options.mode,
          'app-${options.mode}.apk',
        ].join(separator),
      ),
    ]) {
      if (leftover.existsSync()) {
        leftover.deleteSync();
      }
    }
  }

  Future<void> _install() async {
    _say('Instalando la herramienta de ensayo en ${options.serial}…');
    _installedByUs = true;
    final result = await _adb.call([
      'install',
      '-r',
      _apkPath!,
    ], timeout: const Duration(minutes: 5));
    if (!result.stdout.contains('Success')) {
      throw EnvironmentProblem(
        'adb install falló: ${_lastLines(result.stdout + result.stderr)}',
      );
    }
  }

  // -- un arranque ----------------------------------------------------------

  /// Lanza la herramienta, verifica lo que informa contra lo acusado antes
  /// del cierre anterior y, salvo en el arranque final, la cierra en plena
  /// captura. Devuelve `null` si la herramienta no llegó a informar.
  Future<_LaunchReport?> _launch(
    _CycleRecord record,
    Set<int> expectedAcked,
    int? expectedDraft,
    int previousLast,
  ) async {
    _say(
      'Arranque ${record.number} (${record.closeKind.label}): se esperan '
      '${expectedAcked.length} operaciones acusadas antes del cierre '
      'anterior.',
    );
    await _adb.call(['logcat', '-c']);
    final capture = await _LogcatCapture.start(_adb);
    _captures.add(capture);

    final start = await _adb.call(['shell', 'am', 'start', '-n', _activity]);
    if (!start.succeeded || start.stdout.contains('Error')) {
      await capture.stop(grace: Duration.zero);
      throw EnvironmentProblem(
        'No se pudo lanzar la herramienta: '
        '${_lastLines(start.stdout + start.stderr)}',
      );
    }

    final reportedInTime = await capture.waitFor(
      () => _LaunchReport(capture.events).reported,
      _reportTimeout,
    );
    if (!reportedInTime) {
      await _adb.call(['shell', 'am', 'force-stop', _package]);
      await capture.stop();
      record.problems.add(
        '!La herramienta no informó lo encontrado en '
        '${_reportTimeout.inSeconds} s (¿se cerró al arrancar?). Revisa el '
        'logcat guardado.',
      );
      record.report = _LaunchReport(capture.events);
      await _saveLog(record, capture);
      record.completed = true;
      return null;
    }

    // Verificación de lo encontrado al arrancar.
    final atStart = _LaunchReport(capture.events);
    record.report = atStart;
    _verify(record, atStart, expectedAcked, expectedDraft, previousLast);
    _say(
      '  Al arrancar: ${atStart.found.length} encontradas, '
      '${atStart.invalid} inválidas, borrador '
      '${atStart.draftPresent == true ? 'paso ${atStart.draftStep}' : 'ausente'}'
      '.',
    );

    if (atStart.error != null) {
      await _adb.call(['shell', 'am', 'force-stop', _package]);
      await capture.stop();
      record.report = _LaunchReport(capture.events);
      await _saveLog(record, capture);
      record.completed = true;
      return null;
    }

    try {
      await _close(record, capture);
    } finally {
      // Aunque el cierre falle (por ejemplo, el dispositivo no vuelve a
      // arrancar), se conserva lo que el arranque alcanzó a informar.
      record.report = _LaunchReport(capture.events);
      await _saveLog(record, capture);
    }

    final report = record.report!;
    if (report.duplicates.isNotEmpty) {
      record.problems.add(
        'enqueue rechazó como duplicadas las seq ${report.duplicates}: la '
        'lectura al arrancar no vio operaciones que sí estaban guardadas.',
      );
    }
    if (report.writeFailure != null) {
      record.problems.add(
        'Falló una escritura durante la captura: ${report.writeFailure}.',
      );
    }
    if (record.closeKind != _CloseKind.verifyOnly) {
      _say(
        '  Acusadas antes de este cierre: ${_ackedText(report)}; última '
        'línea antes del cierre: «${report.lastLine}».',
      );
    }
    record.completed = true;
    return report;
  }

  Future<void> _close(_CycleRecord record, _LogcatCapture capture) async {
    if (record.closeKind != _CloseKind.verifyOnly) {
      final enough = await capture.waitFor(
        () => _LaunchReport(capture.events).acked.length >= _minAcked,
        _captureTimeout,
      );
      if (!enough) {
        record.problems.add(
          '!La captura no acusó $_minAcked operaciones en '
          '${_captureTimeout.inSeconds} s.',
        );
      }
      // Un retraso variable para que el cierre caiga en distintos puntos.
      await Future<void>.delayed(Duration(milliseconds: Random().nextInt(400)));
      if (record.closeKind == _CloseKind.forceStop) {
        await _forceStop(record, capture);
      } else {
        await _rebootDevice(record, capture);
      }
    } else {
      await _forceStop(record, capture);
    }
  }

  void _verify(
    _CycleRecord record,
    _LaunchReport report,
    Set<int> expectedAcked,
    int? expectedDraft,
    int previousLast,
  ) {
    final problems = record.problems;
    // 5. El almacén abrió con la misma clave.
    if (report.error != null) {
      problems.add('!El almacén no abrió: ${report.error}.');
      return;
    }
    if (!report.started) {
      problems.add('Falta la línea INICIO.');
    }

    final seqs = [for (final f in report.found) f.$1]..sort();
    final seqSet = seqs.toSet();

    // 1. Nada perdido.
    final lost = expectedAcked.difference(seqSet).toList()..sort();
    if (lost.isNotEmpty) {
      problems.add(
        'Se perdieron ${lost.length} operaciones acusadas antes del cierre: '
        'seq ${_compact(lost)}.',
      );
    }
    if (report.lastFound < previousLast) {
      problems.add(
        'La última seq encontrada (${report.lastFound}) es menor que la ya '
        'conocida ($previousLast).',
      );
    }

    // 2. Exactamente 1..m: sin huecos ni repetidas.
    final m = seqs.isEmpty ? 0 : seqs.last;
    if (seqs.length != seqSet.length) {
      problems.add('Hay seq repetidas en la cola (duplicados).');
    }
    final missing = [
      for (var s = 1; s <= m; s++)
        if (!seqSet.contains(s)) s,
    ];
    if (missing.isNotEmpty) {
      problems.add('Hay huecos en la cola: faltan seq ${_compact(missing)}.');
    }
    if (seqs.isNotEmpty && seqs.first < 1) {
      problems.add('Hay filas cuya seq no se pudo leer.');
    }
    final summary = report.summary;
    if (summary == null) {
      problems.add('Falta la línea RESUMEN.');
    } else {
      final count = int.tryParse(summary['conteo'] ?? '');
      final listed = int.tryParse(summary['encontradas'] ?? '');
      if (listed != report.found.length) {
        problems.add(
          'RESUMEN dice encontradas=$listed pero se recibieron '
          '${report.found.length} líneas ENCONTRADA.',
        );
      }
      if (count != report.found.length) {
        problems.add(
          'pendingCount ($count) no coincide con la lista de pendientes '
          '(${report.found.length}).',
        );
      }
    }
    if (report.captureFrom != null && report.captureFrom != m + 1) {
      problems.add(
        'La captura continuó desde ${report.captureFrom} y no desde ${m + 1}.',
      );
    }

    // 3. Ninguna fila inválida.
    if (report.invalid > 0) {
      problems.add(
        '${report.invalid} operaciones no cuadran con su suma de '
        'verificación o no se pudieron leer.',
      );
    }

    // 4. El borrador sobrevivió y no retrocedió.
    if (expectedDraft != null) {
      if (report.draftPresent != true) {
        problems.add(
          'El borrador desapareció (último paso acusado: $expectedDraft).',
        );
      } else if (!report.draftOk) {
        problems.add('El borrador no cuadra con su suma de verificación.');
      } else if ((report.draftStep ?? -1) < expectedDraft) {
        problems.add(
          'El borrador retrocedió: paso ${report.draftStep} < $expectedDraft '
          'acusado.',
        );
      }
    } else if (report.draftPresent == true && !report.draftOk) {
      problems.add('El borrador no cuadra con su suma de verificación.');
    }
  }

  Future<void> _forceStop(_CycleRecord record, _LogcatCapture capture) async {
    await _adb.call(['shell', 'am', 'force-stop', _package]);
    var alive = true;
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      alive = await _adb.processAlive();
      if (!alive) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    // Deja que logcat entregue lo que el proceso alcanzó a escribir.
    await capture.stop();
    if (alive) {
      throw const EnvironmentProblem(
        'Tras am force-stop el proceso de la herramienta seguía vivo.',
      );
    }
    record.processKilled = true;
  }

  Future<void> _rebootDevice(
    _CycleRecord record,
    _LogcatCapture capture,
  ) async {
    _say('  Reiniciando el dispositivo en plena captura…');
    await _adb.call(['reboot'], timeout: const Duration(seconds: 60));
    // logcat termina solo al caer la conexión; se le da un margen.
    await capture.stop(grace: const Duration(seconds: 5));
    record.processKilled = true;

    final deadline = DateTime.now().add(_bootTimeout);
    await _adb.call(['wait-for-device'], timeout: _bootTimeout);
    while (DateTime.now().isBefore(deadline)) {
      try {
        if (await _adb.prop('sys.boot_completed') == '1' &&
            await _adb.packageInstalled()) {
          // Margen para que el almacén seguro y el gestor de paquetes
          // terminen de arrancar.
          await Future<void>.delayed(const Duration(seconds: 5));
          _say('  El dispositivo volvió a arrancar.');
          return;
        }
      } on EnvironmentProblem {
        // adb aún no responde: se reintenta.
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    throw EnvironmentProblem(
      'El dispositivo no terminó de arrancar en ${_bootTimeout.inMinutes} '
      'min tras el reinicio.',
    );
  }

  // -- cierre ---------------------------------------------------------------

  Future<void> _uninstall() async {
    if (!_installedByUs || _uninstallAttempted) {
      return;
    }
    _uninstallAttempted = true;
    try {
      final result = await _adb.call(['uninstall', _package]);
      if (result.stdout.contains('Success')) {
        _uninstalled = true;
        _say(
          'Se desinstaló la herramienta de ensayo ($_package) del '
          'dispositivo para no dejar instalado algo que parece la app.',
        );
      } else {
        stderr.writeln(
          'AVISO: no se pudo desinstalar $_package: '
          '${_lastLines(result.stdout + result.stderr)}. Desinstálalo a mano '
          'con: adb -s ${options.serial} uninstall $_package',
        );
      }
    } on EnvironmentProblem catch (problem) {
      stderr.writeln('AVISO: no se pudo desinstalar $_package: $problem');
    }
  }

  Future<void> cleanUp() async {
    for (final capture in _captures) {
      await capture.stop(grace: Duration.zero);
    }
    if (_started) {
      await _uninstall();
    }
  }

  Future<void> writeEvidenceIfStarted() async {
    if (!_started) {
      return;
    }
    try {
      await _uninstall();
      await _writeEvidence(passed: false);
    } catch (error) {
      stderr.writeln('AVISO: no se pudo escribir la evidencia: $error');
    }
  }

  // -- evidencia ------------------------------------------------------------

  String get _baseName => 'ensayo-reinicio-$_stamp';

  Future<void> _saveLog(_CycleRecord record, _LogcatCapture capture) async {
    await _evidenceDir.create(recursive: true);
    final name = '$_baseName-arranque-${record.number}.log';
    await File('${_evidenceDir.path}${Platform.pathSeparator}$name')
        .writeAsString('${capture.raw.join('\n')}\n');
    record.logFile = name;
  }

  Future<void> _writeEvidence({required bool passed}) async {
    await _evidenceDir.create(recursive: true);
    final local = _mexicoCity(_startedUtc);
    final b = StringBuffer()
      ..writeln('# Ensayo de cierre y reinicio durante una captura')
      ..writeln()
      ..writeln(
        '- Fecha y hora: ${_formatHuman(local)} (hora de la Ciudad de '
        'México, UTC−06:00; sin horario de verano desde 2022)',
      )
      ..writeln('- Commit: `$_commit`; cambios sin commit: $_dirtyTree')
      ..writeln('- Modo de compilación: ${options.mode}')
      ..writeln('- Herramienta: `$_target` (paquete `$_package`)')
      ..writeln(
        '- Ciclos de cierre forzado: ${options.cycles}; reinicio del '
        'dispositivo: ${options.deviceReboot ? 'sí' : 'no'}',
      )
      ..writeln(
        '- Comando: `dart run tool/ensayo_reinicio.dart --dispositivo '
        '${options.serial} --ciclos ${options.cycles} --modo ${options.mode}'
        '${options.deviceReboot ? ' --reinicio-dispositivo' : ''}`',
      )
      ..writeln()
      ..writeln('## Condiciones del dispositivo')
      ..writeln()
      ..writeln('| Dato | Valor |')
      ..writeln('|---|---|')
      ..writeln('| Serial | `${options.serial}` |');
    for (final (label, value) in _device) {
      b.writeln('| $label | ${_cell(value)} |');
    }
    b
      ..writeln()
      ..writeln('## Arranques')
      ..writeln()
      ..writeln(
        'Cada arranque verifica lo acusado antes del cierre anterior y, salvo '
        'el último, vuelve a capturar y se cierra en plena captura.',
      )
      ..writeln()
      ..writeln(
        '| Arranque | Esperadas (acusadas antes del cierre previo) | '
        'Encontradas | Inválidas | Borrador al arrancar | Cierre de este '
        'arranque | Acusadas antes de este cierre | Última línea antes del '
        'cierre | Resultado |',
      )
      ..writeln('|---|---|---|---|---|---|---|---|---|');
    for (final cycle in _cycles) {
      final r = cycle.report;
      final draft = r == null || r.draftPresent == null
          ? 'sin dato'
          : r.draftPresent!
          ? 'paso ${r.draftStep}${r.draftOk ? '' : ' (no cuadra)'}'
                '${cycle.expectedDraft == null ? '' : ' (≥ ${cycle.expectedDraft} esperado)'}'
          : 'ausente';
      final closes = r != null && cycle.closeKind != _CloseKind.verifyOnly;
      final acked = closes ? _ackedText(r) : '—';
      final lastLine = closes && r.lastLine != null ? '`${r.lastLine}`' : '—';
      b.writeln(
        '| ${cycle.number} | ${cycle.expectedAcked} | '
        '${r?.found.length ?? 'sin dato'} | ${r?.invalid ?? 'sin dato'} | '
        '$draft | ${cycle.closeKind.label} | $acked | $lastLine | '
        '${!cycle.completed
            ? 'no concluyó'
            : cycle.passed
            ? 'correcto'
            : 'FALLA'} |',
      );
    }
    final failures = [
      for (final cycle in _cycles)
        for (final problem in cycle.problems)
          '- Arranque ${cycle.number}: ${_plain(problem)}',
    ];
    if (failures.isNotEmpty) {
      b
        ..writeln()
        ..writeln('### Problemas detectados')
        ..writeln()
        ..writeln(failures.join('\n'));
    }
    if (environmentProblem != null) {
      b
        ..writeln()
        ..writeln('### El ensayo no concluyó')
        ..writeln()
        ..writeln(environmentProblem);
    }
    b
      ..writeln()
      ..writeln('## Comprobaciones en cada arranque')
      ..writeln()
      ..writeln(
        '1. Toda operación acusada (`ENCOLADA`) antes del cierre aparece '
        'después: nada perdido.',
      )
      ..writeln(
        '2. Las `seq` encontradas son exactamente 1..m, sin huecos ni '
        'repetidas, y `pendingCount` coincide: nada duplicado ni a medias.',
      )
      ..writeln(
        '3. Ninguna fila inválida: cada payload se lee y cuadra con su suma '
        'de verificación.',
      )
      ..writeln(
        '4. El borrador existe y su paso es ≥ el último `BORRADOR_GUARDADO` '
        'acusado.',
      )
      ..writeln(
        '5. El almacén abrió con la misma clave del almacén seguro (sin '
        '`ERROR`).',
      )
      ..writeln()
      ..writeln('## Registros')
      ..writeln();
    for (final cycle in _cycles) {
      if (cycle.logFile != null) {
        b.writeln('- Arranque ${cycle.number}: `${cycle.logFile}`');
      }
    }
    b
      ..writeln()
      ..writeln('## Veredicto')
      ..writeln()
      ..writeln(
        environmentProblem != null
            ? 'NO CONCLUYÓ: el ensayo no se pudo completar (ver arriba).'
            : passed
            ? 'PASÓ: ninguna operación acusada se perdió, duplicó ni quedó a '
                  'medias, y el borrador sobrevivió a cada cierre.'
            : 'FALLÓ: ver «Problemas detectados».',
      )
      ..writeln()
      ..writeln(
        'La herramienta de ensayo se desinstaló al terminar: '
        '${_uninstalled ? 'sí' : 'NO (desinstálala a mano con `adb -s ${options.serial} uninstall $_package`)'}.',
      );
    final file = File(
      '${_evidenceDir.path}${Platform.pathSeparator}$_baseName.md',
    );
    await file.writeAsString(b.toString());
    _say('Evidencia: ${file.path}');
  }
}

// ---------------------------------------------------------------------------
// Utilidades

void _say(String message) => stdout.writeln(message);

/// Quita la marca interna de «problema que detiene el ensayo».
String _plain(String problem) =>
    problem.startsWith('!') ? problem.substring(1) : problem;

String _ackedText(_LaunchReport report) => report.acked.isEmpty
    ? '0'
    : '${report.acked.length} (seq ${report.acked.reduce(min)}…'
          '${report.acked.reduce(max)})';

String _orEmpty(String value) => value.isEmpty ? '(vacío)' : value;

String _cell(String value) =>
    value.replaceAll('|', r'\|').replaceAll(RegExp(r'\s*\r?\n\s*'), '; ');

String _lastLines(String text) {
  final lines = const LineSplitter()
      .convert(text)
      .where((l) => l.trim().isNotEmpty)
      .toList();
  return lines.skip(max(0, lines.length - 3)).join(' / ');
}

/// Lista de enteros como rangos: `1…3, 7, 9…10`.
String _compact(List<int> values) {
  if (values.isEmpty) {
    return '';
  }
  final parts = <String>[];
  var start = values.first;
  var prev = start;
  for (final v in values.skip(1)) {
    if (v == prev + 1) {
      prev = v;
      continue;
    }
    parts.add(start == prev ? '$start' : '$start…$prev');
    start = prev = v;
  }
  parts.add(start == prev ? '$start' : '$start…$prev');
  return parts.join(', ');
}

/// Hora de la Ciudad de México. Desde octubre de 2022 México no aplica
/// horario de verano en esa zona: es UTC−06:00 todo el año.
DateTime _mexicoCity(DateTime utc) => utc.subtract(const Duration(hours: 6));

String _two(int n) => n.toString().padLeft(2, '0');

String _formatStamp(DateTime t) =>
    '${t.year}${_two(t.month)}${_two(t.day)}-'
    '${_two(t.hour)}${_two(t.minute)}${_two(t.second)}';

String _formatHuman(DateTime t) =>
    '${t.year}-${_two(t.month)}-${_two(t.day)} '
    '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';
