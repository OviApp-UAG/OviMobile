import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import '../api/connection_status.dart';
import '../session/session_controller.dart';
import '../session/session_navigation_coordinator.dart';
import '../storage/local_store_controller.dart';
import 'device_session_exit_store.dart';
import 'local_pending_work.dart';
import 'session_exit_ports.dart';
import 'session_exit_records.dart';

/// Dependencias que el anfitrión entrega cuando existen de verdad.
///
/// Sin [credentials] no hay credenciales que retirar ni sesión que revocar
/// en el servidor: el cierre es solo local y así se informa.
final class SessionExitDependencies {
  const SessionExitDependencies({
    this.credentials,
    this.revoker,
    this.store,
    this.participants = const [],
    this.clearTraces,
    this.clock,
  });

  /// Credenciales ordinarias de la sesión (las pone el inicio de sesión).
  final SessionCredentialPort? credentials;

  /// Revocación en el servidor. Por omisión, OviAPI si está configurada.
  final RemoteSessionRevoker? revoker;

  /// Almacén protegido de este módulo. Por omisión, el almacén seguro del
  /// sistema.
  final SessionExitStore? store;

  /// Otros módulos con pendientes propios o con estado de la cuenta en
  /// memoria (sincronización, escrituras en línea en duda…).
  final List<SessionExitParticipant> participants;

  /// Limpieza de rastros en memoria. Por omisión, [clearVolatileTraces].
  final void Function()? clearTraces;

  final DateTime Function()? clock;
}

/// Qué pasó con la sesión del dispositivo en el servidor.
enum RemoteExit {
  /// No había credenciales del servidor en este teléfono.
  notNeeded,

  /// La revocación está en curso.
  inProgress,

  /// El servidor confirmó la revocación.
  confirmed,

  /// El servidor ya no reconocía la credencial.
  notRecognized,

  /// No se pudo confirmar; se completará al reconectar.
  deferred,

  /// El servidor la rechazó; no se reintenta.
  refused,

  /// No se pudieron retirar las credenciales guardadas; se reintenta.
  credentialsRetained,
}

/// Resultado de un cierre de sesión hecho en esta ejecución.
///
/// No guarda la cuenta ni el rancho: lo que se muestra después de cerrar
/// nunca nombra a quien salió.
final class ExitOutcome {
  const ExitOutcome({
    required this.work,
    required this.remote,
    required this.storageClosed,
  });

  /// Lo contado justo antes de cerrar.
  final PendingWork work;
  final RemoteExit remote;

  /// `false` si no se pudo confirmar el cierre de la base de la cuenta.
  final bool storageClosed;

  ExitOutcome _with({RemoteExit? remote, bool? storageClosed}) => ExitOutcome(
    work: work,
    remote: remote ?? this.remote,
    storageClosed: storageClosed ?? this.storageClosed,
  );
}

/// Lo que se le muestra a la persona antes de cerrar sesión.
final class ExitReview {
  const ExitReview({required this.work, required this.consultCopyAvailable});

  final PendingWork work;

  /// Hay una copia de consulta del rancho activo que se puede retirar.
  final bool consultCopyAvailable;
}

/// Quita de la memoria del proceso lo que pudo quedar de la cuenta anterior
/// fuera de sus pantallas: imágenes decodificadas y el portapapeles.
void clearVolatileTraces() {
  final cache = PaintingBinding.instance.imageCache;
  cache.clear();
  cache.clearLiveImages();
  unawaited(
    Clipboard.setData(const ClipboardData(text: '')).catchError((Object _) {}),
  );
}

/// Cierre y cambio voluntario de sesión.
///
/// Vive fuera del navegador de la aplicación porque todo cambio de sesión lo
/// reinicia (MOB-006). Se conecta a la sesión, a la protección local y al
/// almacenamiento solo por sus interfaces públicas.
///
/// Lo que garantiza:
///
/// - **No borra pendientes.** No existe en esta clase ninguna llamada que
///   quite capturas, acuses, borradores ni claves. La única retirada es la de
///   copias de consulta ([removeConsultCopy]), que es una acción aparte.
/// - **El cierre local ocurre siempre**, con o sin red y aunque falle el
///   almacén protegido: antes de retirar la sesión solo hay pasos acotados.
/// - **Lo retenido para revocar no da acceso.** La renovación retirada solo
///   se entrega a `auth/logout/`.
final class SessionExitController extends ChangeNotifier {
  SessionExitController({
    required this._session,
    required SessionNavigationCoordinator navigation,
    required LocalStoreController localStore,
    this._connection,
    RemoteSessionRevoker? defaultRevoker,
    SessionExitDependencies? dependencies,
  }) : _localStore = localStore,
       _credentials = dependencies?.credentials,
       _revoker = dependencies?.revoker ?? defaultRevoker,
       _clearTraces = dependencies?.clearTraces ?? clearVolatileTraces,
       _records = SessionExitRecords(
         dependencies?.store ?? const SecureSessionExitStore(),
         clock: dependencies?.clock,
       ),
       _participants = [
         LocalStorePendingWork(localStore, navigation),
         ...?dependencies?.participants,
       ] {
    _accountId = _currentAccountId;
    _session.addListener(_sessionChanged);
    _connection?.addListener(_connectionChanged);
    unawaited(_loadDeviceState());
  }

  /// Límite de cada paso local. Un almacén que no responde no detiene el
  /// cierre.
  static const Duration stepLimit = Duration(seconds: 3);

  /// Límite de la espera por el servidor.
  static const Duration remoteLimit = Duration(seconds: 20);

  final SessionController _session;
  final LocalStoreController _localStore;
  final ConnectionController? _connection;
  final SessionCredentialPort? _credentials;
  final RemoteSessionRevoker? _revoker;
  final void Function() _clearTraces;
  final SessionExitRecords _records;
  final List<SessionExitParticipant> _participants;

  String? _accountId;
  bool _closing = false;
  bool _ownExit = false;
  bool _disposed = false;
  ExitOutcome? _outcome;
  ({String accountId, PendingWork work})? _lastReview;

  /// Lo leído del registro durable, por entrada.
  Map<String, RetainedWork> _storedWork = const {};

  /// Lo ocurrido en esta ejecución, por entrada; manda sobre lo leído.
  final _runWork = <String, RetainedWork?>{};
  int _storedClosures = 0;

  /// Renovaciones que no se pudieron guardar: solo viven en esta ejecución.
  final _volatileLogouts = <String>[];

  /// Entradas y renovaciones que algún paso está atendiendo ahora mismo.
  final _busy = <String>{};
  final _busyTokens = <String>{};
  int _exitSerial = 0;
  Future<void>? _flush;

  String? get _currentAccountId => switch (_session.state) {
    ActiveSession(:final account) => account.id,
    NoSession() => null,
  };

  /// Hay un cierre en curso (incluida la espera por el servidor).
  bool get isClosing => _closing;

  /// Resultado del último cierre de esta ejecución, hasta que la persona lo
  /// descarta o entra otra cuenta.
  ExitOutcome? get outcome => _outcome;

  /// Una cuenta que ya no está en sesión dejó, o pudo dejar, trabajo sin
  /// enviar en este teléfono. Sin detalle: ni quién ni cuánto.
  RetainedWork? get deviceWork {
    final entries = {..._storedWork.keys, ..._runWork.keys};
    RetainedWork? strongest;
    for (final entry in entries) {
      final state = _runWork.containsKey(entry)
          ? _runWork[entry]
          : _storedWork[entry];
      strongest = RetainedWork.strongest(strongest, state);
    }
    return strongest;
  }

  /// Cierres cuya revocación en el servidor sigue sin confirmarse.
  int get pendingRemoteClosures => _storedClosures + _volatileLogouts.length;

  /// Descarta el aviso del último cierre. No borra nada guardado.
  void acknowledgeOutcome() {
    if (_outcome == null || _closing) return;
    _outcome = null;
    _notify();
  }

  /// Cuenta lo pendiente de la cuenta en sesión, sin contenido.
  ///
  /// Devuelve `null` si no hay sesión o si la cuenta cambió mientras se
  /// contaba.
  Future<ExitReview?> review() async {
    final state = _session.state;
    if (_disposed || state is! ActiveSession) return null;
    final exiting = _exiting(state);
    final work = await _count(exiting);
    final copy = await _consultCopyAvailable(exiting);
    if (_disposed || _currentAccountId != exiting.accountId) return null;
    _lastReview = (accountId: exiting.accountId, work: work);
    return ExitReview(work: work, consultCopyAvailable: copy);
  }

  /// Retira del teléfono la copia de consulta ya sincronizada del rancho
  /// activo. No toca la cola, los acuses ni los borradores, ni borra nada en
  /// el servidor. Devuelve cuántas copias retiró o `null` si no se pudo.
  Future<int?> removeConsultCopy() async {
    final state = _session.state;
    final store = _localStore.store;
    final ranchId = state is ActiveSession ? state.activeRanch?.id : null;
    if (_disposed || _closing || store == null || ranchId == null) return null;
    return removeConsultCopies(() => store.downloads.removeDownloads(ranchId));
  }

  /// Cierra la sesión de la cuenta en uso.
  ///
  /// Termina cuando se conoce el resultado de la revocación en el servidor;
  /// el cierre local ocurre mucho antes y no depende de él.
  Future<void> signOut() async {
    final state = _session.state;
    if (_disposed || _closing || state is! ActiveSession) return;
    final exiting = _exiting(state);
    final accountId = exiting.accountId;
    final credentials = _credentials;
    final removalEntry = SessionExitRecords.removalEntry(accountId);
    _closing = true;
    _outcome = null;
    _notify();
    try {
      // 1. Contar mientras el almacenamiento sigue abierto.
      var work = await _count(exiting);
      final reviewed = _lastReview;
      if (!work.complete &&
          work.total == 0 &&
          reviewed != null &&
          reviewed.accountId == accountId &&
          reviewed.work.total > 0) {
        // Ya no se puede contar (por ejemplo, se bloqueó), pero la persona
        // acaba de ver un conteo: se conserva como mínimo conocido.
        work = reviewed.work + const PendingWork.unknown();
      }

      // 2. Dejar anotado que hay credenciales por retirar: si el proceso
      // muere después de cerrar, se retiran al volver a abrir.
      if (credentials != null) {
        _busy.add(removalEntry);
        await _attempt(() => _records.markCredentialRemoval(accountId));
      }

      // 3. Cierre local. La protección de sesión bloquea, el navegador se
      // reinicia y el almacenamiento de la cuenta se cierra.
      if (_currentAccountId == accountId) {
        _ownExit = true;
        try {
          _session.clear();
        } finally {
          _ownExit = false;
        }
      }
      _runWork[SessionExitRecords.workEntry(accountId)] = RetainedWork.of(work);
      _outcome = ExitOutcome(
        work: work,
        remote: credentials == null
            ? RemoteExit.notNeeded
            : RemoteExit.inProgress,
        storageClosed: true,
      );
      _notify();
      // El cierre de la base puede tardar más que el límite (una escritura
      // larga): se sigue observando para avisar si no se pudo confirmar.
      final serial = ++_exitSerial;
      unawaited(_watchStorageClose(serial));
      await _attempt(() => _localStore.idle);
      _noteStorageClose(serial);

      // 4. Registro durable de lo que se queda, sin contenido.
      await _attempt(() => _records.markWork(accountId, RetainedWork.of(work)));

      // 5. Retirar las credenciales ordinarias y revocar en el servidor.
      if (credentials == null) return;
      if (_currentAccountId == accountId) {
        // La misma cuenta volvió a entrar mientras tanto: sus credenciales
        // son las de la sesión nueva y no se tocan.
        await _attempt(() => _records.forget(removalEntry));
        _setRemote(RemoteExit.notNeeded);
        return;
      }
      final retired = await _surrender(accountId);
      if (retired.failed) {
        _setRemote(RemoteExit.credentialsRetained);
        return;
      }
      final token = retired.token;
      if (token == null) {
        _setRemote(RemoteExit.notNeeded);
        return;
      }
      final remote = await _settle(accountId, token, retired.entry);
      _setRemote(switch (remote) {
        RemoteRevocation.confirmed => RemoteExit.confirmed,
        RemoteRevocation.notRecognized => RemoteExit.notRecognized,
        RemoteRevocation.unreachable => RemoteExit.deferred,
        RemoteRevocation.refused => RemoteExit.refused,
      });
    } finally {
      _busy.remove(removalEntry);
      _closing = false;
      _notify();
      await _loadDeviceState();
    }
  }

  /// Para el inicio de sesión: antes de guardar las credenciales nuevas de
  /// [accountId], retira y revoca las que un cierre anterior no pudo retirar.
  ///
  /// Sin esta llamada, cuando la misma cuenta vuelve a entrar la anotación
  /// pendiente se descarta (sus credenciales ya son las nuevas) y la sesión
  /// anterior del servidor queda sin revocar hasta que venza.
  Future<void> retireStaleCredentials(String accountId) async {
    final entry = SessionExitRecords.removalEntry(accountId);
    if (_disposed ||
        _credentials == null ||
        _currentAccountId == accountId ||
        _busy.contains(entry)) {
      return;
    }
    try {
      final snapshot = await _records.read();
      if (!snapshot.removals.any((removal) => removal.entry == entry)) return;
    } catch (_) {
      return;
    }
    _busy.add(entry);
    try {
      final retired = await _surrender(accountId);
      if (retired.token case final token?) {
        await _settle(accountId, token, retired.entry);
      }
    } finally {
      _busy.remove(entry);
      await _loadDeviceState();
    }
  }

  /// Reintenta lo que quedó pendiente con el servidor: retirar credenciales
  /// que no se pudieron retirar y revocar sesiones ya cerradas aquí.
  Future<void> flushPendingClosures() =>
      _flush ??= _runFlush().whenComplete(() => _flush = null);

  Future<void> _runFlush() async {
    if (_disposed) return;
    final ExitSnapshot first;
    try {
      first = await _records.read();
    } catch (_) {
      await _flushVolatile();
      return;
    }
    if (_credentials != null) {
      for (final removal in first.removals) {
        if (_disposed) return;
        // Las credenciales de la cuenta en sesión son las vigentes.
        if (_busy.contains(removal.entry) ||
            removal.accountId == _currentAccountId) {
          continue;
        }
        _busy.add(removal.entry);
        try {
          final retired = await _surrender(removal.accountId);
          if (retired.token case final token?) {
            await _settle(removal.accountId, token, retired.entry);
          }
        } finally {
          _busy.remove(removal.entry);
        }
      }
    }
    await _flushVolatile();
    final ExitSnapshot snapshot;
    try {
      snapshot = await _records.read();
    } catch (_) {
      return;
    }
    for (final logout in snapshot.logouts) {
      if (_disposed) return;
      if (_busy.contains(logout.entry)) continue;
      if (_records.hasExpired(logout)) {
        await _background(() => _records.forget(logout.entry));
        continue;
      }
      if (_revoker == null) break;
      final remote = await _revoke(logout.token);
      // Sin servidor no tiene caso insistir con las demás.
      if (remote == RemoteRevocation.unreachable) break;
      await _background(() => _records.forget(logout.entry));
    }
    await _loadDeviceState();
    _notify();
  }

  Future<void> _flushVolatile() async {
    if (_revoker == null) return;
    for (final token in List.of(_volatileLogouts)) {
      if (_disposed) return;
      // Otro paso ya está revocando esta misma renovación.
      if (_busyTokens.contains(token)) continue;
      final remote = await _revoke(token);
      if (remote == RemoteRevocation.unreachable) break;
      _volatileLogouts.remove(token);
    }
    _notify();
  }

  /// Retira del cliente las credenciales ordinarias de [accountId] y retiene
  /// su renovación antes de hablar con el servidor: si la respuesta se pierde
  /// o el proceso muere, la revocación se completa después.
  ///
  /// Lo retenido queda marcado como «en atención» hasta [_settle], para que
  /// un reintento simultáneo no lo revoque dos veces.
  Future<({bool failed, String? token, String? entry})> _surrender(
    String accountId,
  ) async {
    final removalEntry = SessionExitRecords.removalEntry(accountId);
    final String token;
    try {
      token = await _credentials!.surrender(accountId).timeout(stepLimit) ?? '';
    } catch (_) {
      return (failed: true, token: null, entry: null);
    }
    if (token.isEmpty) {
      await _attempt(() => _records.forget(removalEntry));
      return (failed: false, token: null, entry: null);
    }
    final entry = _records.newLogoutEntry();
    _busy.add(entry);
    _busyTokens.add(token);
    try {
      await _records.retainLogout(token, entry: entry).timeout(stepLimit);
    } catch (_) {
      // Sin registro durable, la renovación solo vive en esta ejecución y la
      // anotación de «credenciales por retirar» se conserva.
      _busy.remove(entry);
      _volatileLogouts.add(token);
      return (failed: false, token: token, entry: null);
    }
    await _attempt(() => _records.forget(removalEntry));
    return (failed: false, token: token, entry: entry);
  }

  /// Revoca [token] en el servidor y, con respuesta definitiva, borra lo
  /// retenido.
  Future<RemoteRevocation> _settle(
    String accountId,
    String token,
    String? entry,
  ) async {
    try {
      final remote = await _revoke(token);
      if (remote != RemoteRevocation.unreachable) {
        _volatileLogouts.remove(token);
        if (entry != null) await _attempt(() => _records.forget(entry));
        await _attempt(
          () => _records.forget(SessionExitRecords.removalEntry(accountId)),
        );
      }
      return remote;
    } finally {
      _busy.remove(entry);
      _busyTokens.remove(token);
    }
  }

  /// Otra cuenta entró sin que la anterior cerrara sesión: sus credenciales
  /// ordinarias también se retiran del cliente y su sesión se revoca.
  Future<void> _retireAfterSwitch(String accountId) async {
    if (_credentials == null) return;
    final removalEntry = SessionExitRecords.removalEntry(accountId);
    if (_busy.contains(removalEntry)) return;
    _busy.add(removalEntry);
    try {
      await _attempt(() => _records.markCredentialRemoval(accountId));
      final retired = await _surrender(accountId);
      if (retired.token case final token?) {
        await _settle(accountId, token, retired.entry);
      }
    } finally {
      _busy.remove(removalEntry);
      await _loadDeviceState();
    }
  }

  Future<void> _watchStorageClose(int serial) async {
    try {
      await _localStore.idle;
    } catch (_) {
      // El controlador del almacenamiento ya recordó su propio fallo.
    }
    _noteStorageClose(serial);
  }

  void _noteStorageClose(int serial) {
    final outcome = _outcome;
    if (_disposed ||
        serial != _exitSerial ||
        outcome == null ||
        !outcome.storageClosed ||
        _localStore.closeFailure == null) {
      return;
    }
    _outcome = outcome._with(storageClosed: false);
    _notify();
  }

  Future<RemoteRevocation> _revoke(String token) async {
    final revoker = _revoker;
    if (revoker == null) return RemoteRevocation.unreachable;
    try {
      return await revoker.revoke(token).timeout(remoteLimit);
    } catch (_) {
      return RemoteRevocation.unreachable;
    }
  }

  ExitingSession _exiting(ActiveSession state) => (
    accountId: state.account.id,
    activeRanchId: state.activeRanch?.id,
    ranchCount: state.memberships.length,
  );

  Future<PendingWork> _count(ExitingSession exiting) async {
    final counts = await Future.wait([
      for (final participant in _participants)
        Future<PendingWork>.sync(() => participant.pendingWork(exiting))
            .timeout(stepLimit)
            .catchError((Object _) => const PendingWork.unknown()),
    ]);
    return counts.fold<PendingWork>(
      const PendingWork(),
      (sum, one) => sum + one,
    );
  }

  Future<bool> _consultCopyAvailable(ExitingSession exiting) async {
    final store = _localStore.store;
    final ranchId = exiting.activeRanchId;
    if (store == null || ranchId == null) return false;
    return consultCopyAvailable(() => store.downloads.activePackage(ranchId));
  }

  void _sessionChanged() {
    if (_disposed) return;
    final previous = _accountId;
    final current = _currentAccountId;
    // Cambiar de rancho o recargar los vínculos no es salir de la cuenta.
    if (previous == current) return;
    _accountId = current;
    _lastReview = null;
    if (previous != null) {
      _leave(previous);
      if (!_ownExit) {
        // La cuenta salió sin pasar por «Cerrar sesión» (otra cuenta entró
        // directo o un módulo retiró la sesión): no hubo ocasión de contar.
        final entry = SessionExitRecords.workEntry(previous);
        _runWork[entry] = RetainedWork.strongest(
          _runWork[entry] ?? _storedWork[entry],
          RetainedWork.possible,
        );
        unawaited(
          _background(
            () => _records.markWork(
              previous,
              RetainedWork.possible,
              keepStronger: true,
            ),
          ),
        );
        // ADR-004: al cambiar de cuenta, las credenciales ordinarias de la
        // anterior tampoco se quedan en el cliente. Si la sesión solo se
        // retiró (sin otra cuenta), las credenciales son de quien la retiró.
        if (current != null) unawaited(_retireAfterSwitch(previous));
      }
    }
    if (current != null) {
      // Entró una cuenta: el aviso del cierre anterior ya no se muestra y
      // sus credenciales nuevas no son «credenciales por retirar».
      _outcome = null;
      final entry = SessionExitRecords.removalEntry(current);
      if (!_busy.contains(entry)) {
        unawaited(_background(() => _records.forget(entry)));
      }
      // Iniciar sesión exige conexión: buen momento para completar cierres.
      unawaited(flushPendingClosures());
    }
    _notify();
  }

  /// Suelta de memoria lo de [accountId]. Nada durable se borra.
  void _leave(String accountId) {
    for (final participant in _participants) {
      try {
        participant.release(accountId);
      } catch (_) {
        // Un participante que falla no impide soltar a los demás.
      }
    }
    try {
      _clearTraces();
    } catch (_) {
      // Sin motor gráfico (pruebas sin interfaz) no hay nada que limpiar.
    }
  }

  void _connectionChanged() {
    if (_connection?.status is ConnectionAvailable) {
      unawaited(flushPendingClosures());
    }
  }

  Future<void> _loadDeviceState() async {
    try {
      final snapshot = await _records.read();
      if (_disposed) return;
      _storedWork = snapshot.work;
      _storedClosures = snapshot.logouts.length + snapshot.removals.length;
      // Lo durable ya refleja lo ocurrido en esta ejecución.
      _runWork.removeWhere((entry, state) => snapshot.work[entry] == state);
      _notify();
    } catch (_) {
      // Sin lectura se conserva lo sabido en memoria; nada se sobrescribe.
    }
  }

  void _setRemote(RemoteExit remote) {
    _outcome = _outcome?._with(remote: remote);
    _notify();
  }

  Future<void> _attempt(Future<void> Function() step) async {
    try {
      await step().timeout(stepLimit);
    } catch (_) {
      // El cierre no depende de este paso.
    }
  }

  /// Como [_attempt], sin límite de tiempo: para lo que corre fuera de un
  /// cierre y no debe dejar temporizadores vivos si el almacén no responde.
  Future<void> _background(Future<void> Function() step) async {
    try {
      await step();
    } catch (_) {
      // Se reintenta en la siguiente ocasión.
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_sessionChanged);
    _connection?.removeListener(_connectionChanged);
    super.dispose();
  }
}
