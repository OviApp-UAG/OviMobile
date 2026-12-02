import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'session_exit_ports.dart';

/// Lo que se sabe del trabajo que una cuenta dejó en el teléfono al salir.
enum RetainedWork {
  /// Pudo dejar algo: no se pudo contar todo.
  possible('POSSIBLE'),

  /// Dejó capturas o borradores sin resolver.
  some('SOME');

  const RetainedWork(this.code);

  final String code;

  /// El más fuerte de los dos; `null` significa «nada».
  static RetainedWork? strongest(RetainedWork? a, RetainedWork? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.index >= b.index ? a : b;
  }

  /// Qué registrar para lo contado al salir. `null`: se sabe que no queda
  /// nada y la entrada se retira.
  static RetainedWork? of(PendingWork work) => work.total > 0
      ? some
      : work.complete
      ? null
      : possible;
}

/// Renovación retenida para completar una revocación en el servidor.
typedef RetainedLogout = ({String entry, String token, DateTime? since});

/// Credenciales ordinarias que no se pudieron retirar al cerrar sesión.
typedef PendingCredentialRemoval = ({String entry, String accountId});

/// Lectura completa de lo que guarda este módulo.
final class ExitSnapshot {
  ExitSnapshot({
    required Map<String, RetainedWork> work,
    required List<RetainedLogout> logouts,
    required List<PendingCredentialRemoval> removals,
  }) : work = Map.unmodifiable(work),
       logouts = List.unmodifiable(logouts),
       removals = List.unmodifiable(removals);

  /// Por entrada (una por cuenta). La cuenta no aparece: solo su huella.
  final Map<String, RetainedWork> work;
  final List<RetainedLogout> logouts;
  final List<PendingCredentialRemoval> removals;
}

/// Registro durable del cierre de sesión.
///
/// Tres clases de entradas, todas independientes para que escribir una
/// nunca pise otra:
///
/// - `work_<huella>`: una cuenta salió y dejó (o pudo dejar) trabajo sin
///   enviar. Sin nombres, ranchos, folios ni conteos.
/// - `logout_<aleatorio>`: renovación retirada del cliente cuya revocación
///   en el servidor no se pudo confirmar (ADR-004). Solo se usa contra
///   `auth/logout/`.
/// - `creds_<huella>`: las credenciales ordinarias de una cuenta que no se
///   pudieron retirar al salir; se reintenta retirarlas.
final class SessionExitRecords {
  SessionExitRecords(this._store, {DateTime Function()? clock, Random? random})
    : _clock = clock ?? _utcNow,
      _random = random ?? Random.secure();

  final SessionExitStore _store;
  final DateTime Function() _clock;
  final Random _random;

  /// ADR-004: la renovación tiene un límite absoluto de 30 días desde el
  /// inicio de su sesión. Pasado ese plazo desde que se retuvo, ya venció en
  /// el servidor y no queda nada que revocar.
  static const Duration logoutRetention = Duration(days: 30);

  static const _workPrefix = 'work_';
  static const _logoutPrefix = 'logout_';
  static const _removalPrefix = 'creds_';

  static DateTime _utcNow() => DateTime.now().toUtc();

  /// El identificador de cuenta nunca aparece tal cual en el nombre de una
  /// entrada: se usa su SHA-256, como en los nombres de las bases locales.
  static String _fingerprint(String accountId) {
    if (accountId.isEmpty) {
      throw ArgumentError.value(accountId, 'accountId', 'Vacío');
    }
    final digest = sha256.convert(utf8.encode('ovimobile:$accountId'));
    return digest.toString().substring(0, 40);
  }

  static String workEntry(String accountId) =>
      '$_workPrefix${_fingerprint(accountId)}';

  static String removalEntry(String accountId) =>
      '$_removalPrefix${_fingerprint(accountId)}';

  /// Lee todo. Lanza si el almacén no se puede leer.
  Future<ExitSnapshot> read() async {
    final entries = await _store.readAll();
    final work = <String, RetainedWork>{};
    final logouts = <RetainedLogout>[];
    final removals = <PendingCredentialRemoval>[];
    for (final MapEntry(key: entry, :value) in entries.entries) {
      final fields = _decode(value);
      if (entry.startsWith(_workPrefix)) {
        // Una entrada ilegible no se interpreta como «nada»: pudo dejar algo.
        work[entry] = fields?['state'] == RetainedWork.some.code
            ? RetainedWork.some
            : RetainedWork.possible;
      } else if (entry.startsWith(_logoutPrefix)) {
        final token = fields?['token'];
        if (token is String && token.isNotEmpty) {
          logouts.add((
            entry: entry,
            token: token,
            since: _instant(fields?['at']),
          ));
        }
      } else if (entry.startsWith(_removalPrefix)) {
        final account = fields?['account'];
        if (account is String && account.isNotEmpty) {
          removals.add((entry: entry, accountId: account));
        }
      }
    }
    logouts.sort((a, b) => a.entry.compareTo(b.entry));
    removals.sort((a, b) => a.entry.compareTo(b.entry));
    return ExitSnapshot(work: work, logouts: logouts, removals: removals);
  }

  /// Registra lo que [accountId] dejó al salir; con `null` retira la entrada.
  ///
  /// Con [keepStronger] no rebaja lo ya registrado (se usa cuando la salida
  /// no pasó por «Cerrar sesión» y no hubo ocasión de contar).
  Future<void> markWork(
    String accountId,
    RetainedWork? state, {
    bool keepStronger = false,
  }) async {
    final entry = workEntry(accountId);
    if (keepStronger) {
      RetainedWork? stored;
      try {
        stored = (await read()).work[entry];
      } catch (_) {
        // Sin lectura no se sabe qué había: se escribe solo esta entrada.
      }
      state = RetainedWork.strongest(stored, state);
    }
    if (state == null) {
      await _store.delete(entry);
      return;
    }
    await _store.write(
      entry,
      jsonEncode({'v': 1, 'state': state.code, 'at': _now()}),
    );
  }

  /// Nombre nuevo para una renovación retenida. No dice de quién es.
  String newLogoutEntry() {
    final id = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return '$_logoutPrefix$id';
  }

  /// Retiene [token] hasta que el servidor confirme la revocación. Devuelve
  /// el nombre de la entrada ([entry], o uno nuevo).
  Future<String> retainLogout(String token, {String? entry}) async {
    entry ??= newLogoutEntry();
    await _store.write(
      entry,
      jsonEncode({'v': 1, 'token': token, 'at': _now()}),
    );
    return entry;
  }

  /// La revocación de [logout] ya no puede hacer falta: venció en el servidor.
  bool hasExpired(RetainedLogout logout) {
    final since = logout.since;
    return since != null && _clock().difference(since) >= logoutRetention;
  }

  /// Anota que las credenciales ordinarias de [accountId] siguen sin
  /// retirarse. Guarda el identificador (opaco) para poder reintentarlo.
  Future<void> markCredentialRemoval(String accountId) => _store.write(
    removalEntry(accountId),
    jsonEncode({'v': 1, 'account': accountId, 'at': _now()}),
  );

  Future<void> forget(String entry) => _store.delete(entry);

  String _now() => _clock().toUtc().toIso8601String();

  static Map<String, Object?>? _decode(String value) {
    try {
      final decoded = jsonDecode(value);
      return decoded is Map<String, Object?> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  static DateTime? _instant(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toUtc() : null;
}
