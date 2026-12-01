/// Bitácora durable de envíos sin acuse guardado, por cuenta.
///
/// Para qué existe: ADR-005 exige consultar el acuse antes de reenviar una
/// operación cuyo envío quedó sin resultado, también si la aplicación se
/// cerró a media entrega. La cola (MOB-002/MOB-006) no ofrece una forma de
/// marcar «Enviando», así que el motor anota aquí, **antes** de cada envío,
/// qué operación salió. Mientras la anotación exista, el siguiente intento
/// consulta primero el acuse.
///
/// Vive en el almacén de intenciones pendientes de MOB-007 (almacén seguro
/// del sistema), en una entrada propia por cuenta. Solo guarda identificador
/// de operación, rancho, contadores y el código del último error; nunca el
/// contenido de la captura, tokens ni contraseñas.
library;

import 'dart:convert';

import '../storage/pending_intent_store.dart';

/// Tipo de la entrada en el almacén de intenciones.
const String syncLedgerKind = 'sync_attempts';

/// Qué se sabe del último envío de una operación.
enum SyncAttemptPhase {
  /// Salió y no hay acuse guardado: el resultado está en duda.
  sent('SENT'),

  /// El servidor respondió un error sin acuse. No se reintenta en
  /// automático; un reintento manual consulta antes el acuse.
  refused('REFUSED');

  const SyncAttemptPhase(this.code);
  final String code;
}

/// Anotación de una operación enviada sin acuse guardado.
final class SyncAttempt {
  const SyncAttempt({
    required this.ranchId,
    required this.phase,
    required this.attempts,
    required this.lastAt,
    this.statusCode,
    this.errorCode,
  });

  final String ranchId;
  final SyncAttemptPhase phase;

  /// Envíos realizados.
  final int attempts;
  final DateTime lastAt;

  /// Estado HTTP y código del error, solo en [SyncAttemptPhase.refused].
  final int? statusCode;
  final String? errorCode;

  Map<String, Object?> _toJson() => {
    'ranch': ranchId,
    'phase': phase.code,
    'attempts': attempts,
    'last': lastAt.toUtc().toIso8601String(),
    'status': ?statusCode,
    'code': ?errorCode,
  };

  static SyncAttempt? _fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final ranch = raw['ranch'];
    final attempts = raw['attempts'];
    final last = raw['last'];
    final status = raw['status'];
    final code = raw['code'];
    final phase = SyncAttemptPhase.values
        .where((value) => value.code == raw['phase'])
        .firstOrNull;
    final lastAt = last is String ? DateTime.tryParse(last) : null;
    if (ranch is! String ||
        ranch.isEmpty ||
        phase == null ||
        attempts is! int ||
        attempts < 1 ||
        lastAt == null ||
        (status != null && status is! int) ||
        (code != null && code is! String)) {
      return null;
    }
    return SyncAttempt(
      ranchId: ranch,
      phase: phase,
      attempts: attempts,
      lastAt: lastAt.toUtc(),
      statusCode: status as int?,
      errorCode: code as String?,
    );
  }
}

/// El almacén seguro no dejó leer o escribir la bitácora. Sin ella no se
/// puede garantizar la consulta previa tras un cierre: no se envía nada.
final class SyncLedgerUnavailable implements Exception {
  const SyncLedgerUnavailable();
}

/// Bitácora de una cuenta, cargada en memoria y guardada en cada cambio.
final class SyncLedger {
  SyncLedger._(this._store, this._entry, this._attempts, this._doubtBefore);

  final PendingIntentStore _store;
  final String _entry;
  final Map<String, SyncAttempt> _attempts;

  /// Si no es `null`, toda operación capturada hasta ese instante se trata
  /// como en duda. No se retira: solo cubre operaciones anteriores a él, que
  /// se acaban solas al recibir su acuse, y la marca es de toda la cuenta
  /// (desde un rancho no se ve lo pendiente de otro).
  final DateTime? _doubtBefore;

  /// Lee la bitácora de [accountId].
  ///
  /// Si el contenido guardado no se puede interpretar, no se sabe qué
  /// operaciones habían salido: se empieza una bitácora nueva que trata como
  /// «en duda» a toda operación capturada hasta [now]. Si el almacén falla,
  /// lanza [SyncLedgerUnavailable].
  static Future<SyncLedger> open(
    PendingIntentStore store,
    String accountId, {
    required DateTime now,
  }) async {
    final entry = pendingIntentEntry(
      kind: syncLedgerKind,
      accountId: accountId,
    );
    final String? text;
    try {
      text = await store.read(entry);
    } on Exception {
      throw const SyncLedgerUnavailable();
    }
    if (text == null) return SyncLedger._(store, entry, {}, null);
    final parsed = _parse(text);
    if (parsed != null) {
      return SyncLedger._(store, entry, parsed.attempts, parsed.doubtBefore);
    }
    final ledger = SyncLedger._(store, entry, {}, now.toUtc());
    await ledger._save();
    return ledger;
  }

  static ({Map<String, SyncAttempt> attempts, DateTime? doubtBefore})? _parse(
    String text,
  ) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (decoded is! Map<String, Object?> || decoded['v'] != 1) return null;
    final rawOps = decoded['ops'];
    final rawDoubt = decoded['doubt_before'];
    if (rawOps is! Map<String, Object?> ||
        (rawDoubt != null && rawDoubt is! String)) {
      return null;
    }
    final doubtBefore = rawDoubt == null
        ? null
        : DateTime.tryParse(rawDoubt as String);
    if (rawDoubt != null && doubtBefore == null) return null;
    final attempts = <String, SyncAttempt>{};
    for (final item in rawOps.entries) {
      final attempt = SyncAttempt._fromJson(item.value);
      if (attempt == null) return null;
      attempts[item.key] = attempt;
    }
    return (attempts: attempts, doubtBefore: doubtBefore?.toUtc());
  }

  /// Anotación de [operationId], o `null` si nunca salió o ya tiene acuse.
  SyncAttempt? of(String operationId) => _attempts[operationId];

  /// Indica si una operación capturada en [createdAt] debe tratarse como en
  /// duda aunque no tenga anotación (la bitácora anterior se perdió).
  bool coversDoubt(DateTime? createdAt) {
    final limit = _doubtBefore;
    if (limit == null) return false;
    return createdAt == null || !createdAt.toUtc().isAfter(limit);
  }

  /// Operaciones anotadas del rancho [ranchId].
  Iterable<String> operationsOf(String ranchId) => [
    for (final item in _attempts.entries)
      if (item.value.ranchId == ranchId) item.key,
  ];

  /// Anota que [operationId] está por enviarse. Debe terminar antes del
  /// envío: si falla, no se envía.
  Future<void> markSent(
    String operationId,
    String ranchId, {
    required DateTime at,
  }) => _update(
    operationId,
    SyncAttempt(
      ranchId: ranchId,
      phase: SyncAttemptPhase.sent,
      attempts: (_attempts[operationId]?.attempts ?? 0) + 1,
      lastAt: at.toUtc(),
    ),
  );

  /// Anota que el servidor respondió un error sin acuse a [operationId].
  Future<void> markRefused(
    String operationId,
    String ranchId, {
    required DateTime at,
    required int statusCode,
    required String errorCode,
  }) => _update(
    operationId,
    SyncAttempt(
      ranchId: ranchId,
      phase: SyncAttemptPhase.refused,
      attempts: _attempts[operationId]?.attempts ?? 1,
      lastAt: at.toUtc(),
      statusCode: statusCode,
      errorCode: errorCode,
    ),
  );

  /// Retira la anotación de [operationId]. Solo se llama cuando su acuse ya
  /// quedó guardado en la cola.
  Future<void> clear(String operationId) async {
    final previous = _attempts.remove(operationId);
    if (previous == null) return;
    try {
      await _save();
    } on SyncLedgerUnavailable {
      _attempts[operationId] = previous;
      rethrow;
    }
  }

  /// Retira las anotaciones del rancho [ranchId] que no están en [keep]:
  /// operaciones que ya no esperan envío (su acuse quedó guardado).
  Future<void> prune(String ranchId, Set<String> keep) async {
    final stale = [
      for (final id in operationsOf(ranchId))
        if (!keep.contains(id)) id,
    ];
    if (stale.isEmpty) return;
    final removed = {for (final id in stale) id: _attempts.remove(id)!};
    try {
      await _save();
    } on SyncLedgerUnavailable {
      _attempts.addAll(removed);
      rethrow;
    }
  }

  Future<void> _update(String operationId, SyncAttempt attempt) async {
    final previous = _attempts[operationId];
    _attempts[operationId] = attempt;
    try {
      await _save();
    } on SyncLedgerUnavailable {
      if (previous == null) {
        _attempts.remove(operationId);
      } else {
        _attempts[operationId] = previous;
      }
      rethrow;
    }
  }

  Future<void> _save() async {
    try {
      if (_attempts.isEmpty && _doubtBefore == null) {
        await _store.delete(_entry);
        return;
      }
      await _store.write(
        _entry,
        jsonEncode({
          'v': 1,
          'doubt_before': ?_doubtBefore?.toIso8601String(),
          'ops': {
            for (final item in _attempts.entries)
              item.key: item.value._toJson(),
          },
        }),
      );
    } on Exception {
      throw const SyncLedgerUnavailable();
    }
  }
}
