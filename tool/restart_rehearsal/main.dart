// Herramienta de pruebas: ensayo de cierre y reinicio durante una captura.
//
// NO es la aplicación OviApp. Se compila aparte y solo la usa
// `tool/ensayo_reinicio.dart`:
//
//   flutter build apk -t tool/restart_rehearsal/main.dart
//
// Usa el almacenamiento REAL del teléfono (SQLCipher y almacén seguro del
// sistema) con una cuenta y un rancho sintéticos, claramente de ensayo. Como
// aún no hay formularios de captura, la «captura» se ejercita en la capa de
// almacenamiento: un borrador que se actualiza y operaciones que se encolan
// una tras otra, sin detenerse, mientras el orquestador mata el proceso.
//
// Cada arranque: abre el almacén, informa lo que encuentra y continúa la
// captura desde la última operación encontrada.
//
// Protocolo de líneas (por `print`; en Android llegan a logcat con la
// etiqueta `flutter`). Todas empiezan con `OVI_ENSAYO ` y sus campos son
// `clave=valor` separados por un espacio:
//
//   OVI_ENSAYO INICIO arranque=<n> pid=<pid>
//       El almacén abrió. <n> cuenta los arranques que llegaron a guardar el
//       borrador (informativo).
//   OVI_ENSAYO ERROR <Tipo>
//       No se pudo abrir el almacén (por ejemplo KeyUnavailable u
//       OpenFailed). La herramienta no captura nada más.
//   OVI_ENSAYO ERROR_LECTURA <Tipo>
//       El almacén abrió pero la cola o el borrador no se pudieron leer.
//   OVI_ENSAYO ENCONTRADA seq=<n> id=<operation_id> ok=<true|false>
//       Una por cada operación pendiente del rancho de ensayo. `ok=false`
//       si el contenido no cuadra con su suma de verificación, si el
//       identificador no es un UUID v4, la secuencia se repite o el estado no es
//       ON_DEVICE. `seq=-1` si no se pudo leer.
//   OVI_ENSAYO BORRADOR paso=<n> ok=<true|false>
//   OVI_ENSAYO BORRADOR ausente
//   OVI_ENSAYO RESUMEN encontradas=<n> invalidas=<n> conteo=<n> ultima=<n>
//       `conteo` es `pendingCount` (debe coincidir con `encontradas`);
//       `ultima` es la `seq` mayor encontrada (0 si no hay).
//   OVI_ENSAYO CAPTURA desde=<seq>
//       Empieza (o continúa) la captura.
//   OVI_ENSAYO BORRADOR_GUARDADO paso=<n>
//       Se emite solo después de que `drafts.save` retornó.
//   OVI_ENSAYO ENCOLADA seq=<n> id=<operation_id>
//       Acuse local: se emite solo después de que la promoción de la intención retornó.
//   OVI_ENSAYO DUPLICADA seq=<n> id=<operation_id>
//       La intención ya estaba promovida. Se conserva el UUID original.
//   OVI_ENSAYO FALLO_ESCRITURA seq=<n> <Tipo>
//       Error inesperado al escribir; la captura se detiene.
//   OVI_ENSAYO TOPE seq=<n>
//       Se alcanzó el tope de seguridad; la captura se detiene.
//
// En cada vuelta de la captura se guarda primero el borrador con
// `paso = seq` y después se encola la operación `seq`. El
// Cada secuencia tiene un borrador estable para recuperar su intención y UUID
// tras un cierre. Repetir la misma captura conserva una sola operación.
//
// La lógica no depende de `assert` ni de `kDebugMode`: funciona igual
// compilada en modo release.

// `print` es el canal del protocolo: llega a logcat también en release.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io' show pid;

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/device_storage.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';

/// Cuenta sintética del ensayo. No corresponde a ninguna cuenta real.
const String rehearsalAccountId = 'cuenta-sintetica-ensayo-reinicio-mob003-v2';

/// Rancho sintético del ensayo.
const String rehearsalRanchId = 'rancho-sintetico-ensayo-reinicio';

const String _deviceId = 'dispositivo-sintetico-ensayo-reinicio';
const String _draftId = 'borrador-sintetico-ensayo-reinicio';
const String _operationKind = 'WEIGHT_CREATE';
const String _draftKind = 'WEIGHT_CREATE';
const String _authorizationId = 'autorizacion-sintetica-ensayo-reinicio';
const String _prefix = 'OVI_ENSAYO';

/// Tope de seguridad: la captura no sigue indefinidamente.
const int _maxSeq = 5000;

/// Pausa entre vueltas: corta, para que el cierre caiga entre escrituras.
const Duration _pause = Duration(milliseconds: 15);

final _uuidV4 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

String _checksum(String text) =>
    sha256.convert(utf8.encode(text)).toString().substring(0, 16);

String _operationContent(int seq) => 'captura sintética de ensayo número $seq';

String _operationChecksum(int seq, String content) =>
    _checksum('op|$seq|$content');

String _draftChecksum(int step, int boot) => _checksum('borrador|$step|$boot');

void _emit(String line) => print('$_prefix $line');

/// Estado visible en la pantalla de la herramienta.
final ValueNotifier<String> _status = ValueNotifier('Abriendo almacén…');
final ValueNotifier<int> _lastSeq = ValueNotifier(0);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _RehearsalApp());
  await _run();
}

Future<void> _run() async {
  final LocalStore store;
  try {
    store = await deviceLocalStoreFactory().open(rehearsalAccountId);
    store.bindAccess(
      (
        identity: (accountId: rehearsalAccountId, deviceId: _deviceId),
        authorizationId: _authorizationId,
        permission: (
          ranchId: rehearsalRanchId,
          section: 'weights',
          capability: OfflineCapability.consult,
        ),
        generation: 1,
        lockGeneration: 1,
      ),
      () => !store.isClosed,
      (permission) =>
          permission.ranchId == rehearsalRanchId &&
          permission.section == 'weights',
    );
  } on LocalStoreFailure catch (failure) {
    _emit('ERROR ${failure.runtimeType}');
    _status.value = 'No se pudo abrir el almacén: ${failure.runtimeType}';
    return;
  } catch (error) {
    _emit('ERROR ${error.runtimeType}');
    _status.value = 'No se pudo abrir el almacén: ${error.runtimeType}';
    return;
  }

  final List<QueuedOperation> found;
  final Draft? draft;
  final int count;
  try {
    found = await store.queue.pending(rehearsalRanchId);
    draft = await store.drafts.find(rehearsalRanchId, _draftId);
    count = await store.queue.pendingCount(rehearsalRanchId);
  } catch (error) {
    _emit('ERROR_LECTURA ${error.runtimeType}');
    _status.value = 'No se pudo leer el almacén: ${error.runtimeType}';
    return;
  }

  final previousBoot = switch (draft?.payload['arranque']) {
    final int n => n,
    _ => 0,
  };
  final boot = previousBoot + 1;
  _emit('INICIO arranque=$boot pid=$pid');

  final seenSequences = <int>{};
  var invalid = 0;
  var last = 0;
  for (final operation in found) {
    final (seq, valid) = _validateOperation(operation);
    final ok = valid && seenSequences.add(seq);
    if (!ok) {
      invalid++;
    }
    if (seq > last) {
      last = seq;
    }
    _emit('ENCONTRADA seq=$seq id=${operation.operationId} ok=$ok');
  }

  if (draft == null) {
    _emit('BORRADOR ausente');
  } else {
    final (step, ok) = _validateDraft(draft);
    _emit('BORRADOR paso=$step ok=$ok');
  }
  _emit(
    'RESUMEN encontradas=${found.length} invalidas=$invalid conteo=$count '
    'ultima=$last',
  );

  _lastSeq.value = last;
  _status.value =
      'Arranque $boot: se encontraron ${found.length} operaciones '
      '($invalid inválidas). Capturando…';

  await _capture(store, from: last + 1, boot: boot);
}

(int, bool) _validateOperation(QueuedOperation operation) {
  try {
    final payload = operation.payload;
    final seq = payload['seq'];
    final content = payload['contenido'];
    final sum = payload['suma'];
    if (seq is! int || content is! String || sum is! String) {
      return (-1, false);
    }
    final ok =
        seq > 0 &&
        seq <= _maxSeq &&
        _uuidV4.hasMatch(operation.operationId) &&
        operation.ranchId == rehearsalRanchId &&
        operation.kind == _operationKind &&
        operation.state == OperationState.onDevice &&
        content == _operationContent(seq) &&
        sum == _operationChecksum(seq, content);
    return (seq, ok);
  } catch (_) {
    return (-1, false);
  }
}

(int, bool) _validateDraft(Draft draft) {
  try {
    final step = draft.payload['paso'];
    final boot = draft.payload['arranque'];
    final sum = draft.payload['suma'];
    if (step is! int || boot is! int || sum is! String) {
      return (-1, false);
    }
    return (step, sum == _draftChecksum(step, boot));
  } catch (_) {
    return (-1, false);
  }
}

Future<void> _capture(
  LocalStore store, {
  required int from,
  required int boot,
}) async {
  _emit('CAPTURA desde=$from');
  for (var seq = from; seq <= _maxSeq; seq++) {
    try {
      await store.drafts.save(
        Draft(
          draftId: _draftId,
          ranchId: rehearsalRanchId,
          kind: _draftKind,
          payload: {
            'paso': seq,
            'arranque': boot,
            'suma': _draftChecksum(seq, boot),
          },
        ),
      );
      _emit('BORRADOR_GUARDADO paso=$seq');

      final content = _operationContent(seq);
      final payload = {
        'seq': seq,
        'contenido': content,
        'suma': _operationChecksum(seq, content),
      };
      final captureDraftId = '$_draftId-captura-$seq';
      await store.drafts.save(
        Draft(
          draftId: captureDraftId,
          ranchId: rehearsalRanchId,
          kind: _operationKind,
          payload: payload,
        ),
      );
      final capture = OperationCapture(
        ranchId: rehearsalRanchId,
        deviceId: _deviceId,
        kind: _operationKind,
        authorizationRef: _authorizationId,
        payload: payload,
      );
      final intentId = await store.queue.registerIntent(
        rehearsalRanchId,
        _operationKind,
        draftId: captureDraftId,
      );
      final prior = await store.queue.findIntent(
        rehearsalRanchId,
        _operationKind,
        intentId,
        matchingCapture: capture,
      );
      final id = await store.queue.promoteIntent(intentId, capture);
      final event = prior?.isPromoted == true ? 'DUPLICADA' : 'ENCOLADA';
      _emit('$event seq=$seq id=$id');
    } catch (error) {
      _emit('FALLO_ESCRITURA seq=$seq ${error.runtimeType}');
      _status.value = 'Falló una escritura: ${error.runtimeType}';
      return;
    }
    _lastSeq.value = seq;
    await Future<void>.delayed(_pause);
  }
  _emit('TOPE seq=$_maxSeq');
  _status.value = 'Se alcanzó el tope de $_maxSeq operaciones.';
}

class _RehearsalApp extends StatelessWidget {
  const _RehearsalApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Herramienta de pruebas',
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        appBar: AppBar(title: const Text('Herramienta de pruebas')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Esta NO es la aplicación OviApp. Es una herramienta de '
                'pruebas que ensaya el cierre y reinicio durante una '
                'captura, con datos sintéticos. La instala y desinstala '
                'el script tool/ensayo_reinicio.dart.',
              ),
              const SizedBox(height: 16),
              ValueListenableBuilder<int>(
                valueListenable: _lastSeq,
                builder: (context, value, _) =>
                    Text('Última operación de ensayo guardada: $value'),
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<String>(
                valueListenable: _status,
                builder: (context, value, _) => Text(value),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
