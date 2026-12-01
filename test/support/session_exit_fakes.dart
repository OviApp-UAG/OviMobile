// Dobles del cierre de sesión (MOB-022), exclusivos de las pruebas.
//
// Todos los datos son claramente ficticios. Nada de esto se usa en lib/.

import 'dart:async';

import 'package:ovimobile/session_exit/session_exit_ports.dart';

/// Almacén protegido en memoria. Puede fallar o no responder.
final class MemoryExitStore implements SessionExitStore {
  final Map<String, String> entries = {};
  bool failReads = false;
  bool failWrites = false;

  /// Si se asigna, toda llamada espera a que se complete.
  Completer<void>? hang;

  Future<void> _gate() async {
    final hang = this.hang;
    if (hang != null) await hang.future;
  }

  @override
  Future<Map<String, String>> readAll() async {
    await _gate();
    if (failReads) throw StateError('almacén protegido de prueba ilegible');
    return Map.of(entries);
  }

  @override
  Future<void> write(String entry, String value) async {
    await _gate();
    if (failWrites) {
      throw StateError('almacén protegido de prueba sin escritura');
    }
    entries[entry] = value;
  }

  @override
  Future<void> delete(String entry) async {
    await _gate();
    if (failWrites) {
      throw StateError('almacén protegido de prueba sin escritura');
    }
    entries.remove(entry);
  }

  Iterable<String> named(String prefix) =>
      entries.keys.where((entry) => entry.startsWith(prefix));
}

/// Credenciales ordinarias ficticias, una renovación por cuenta.
final class FakeCredentials implements SessionCredentialPort {
  FakeCredentials([Map<String, String>? tokens]) : tokens = {...?tokens};

  final Map<String, String> tokens;
  final List<String> surrendered = [];
  bool fail = false;

  @override
  Future<String?> surrender(String accountId) async {
    if (fail) {
      throw StateError('almacén de credenciales de prueba no disponible');
    }
    surrendered.add(accountId);
    return tokens.remove(accountId);
  }
}

/// Servidor ficticio de `auth/logout/`.
final class FakeRevoker implements RemoteSessionRevoker {
  FakeRevoker([this.result = RemoteRevocation.confirmed]);

  RemoteRevocation result;
  final List<String> revoked = [];

  /// Si se asigna, la respuesta espera a que se complete.
  Completer<void>? pending;

  @override
  Future<RemoteRevocation> revoke(String refreshToken) async {
    revoked.add(refreshToken);
    final pending = this.pending;
    if (pending != null) await pending.future;
    return result;
  }
}

/// Módulo ficticio con pendientes propios y estado en memoria por cuenta.
final class FakeParticipant implements SessionExitParticipant {
  FakeParticipant([this.work = const PendingWork()]);

  PendingWork work;
  final List<ExitingSession> counted = [];
  final List<String> released = [];
  bool fail = false;

  /// Si se asigna, el conteo espera a que se complete.
  Completer<void>? gate;

  @override
  Future<PendingWork> pendingWork(ExitingSession session) async {
    counted.add(session);
    final gate = this.gate;
    if (gate != null) await gate.future;
    if (fail) throw StateError('módulo de prueba sin conteo');
    return work;
  }

  @override
  void release(String accountId) => released.add(accountId);
}
