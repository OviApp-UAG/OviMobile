/// Enlace durable entre una captura en conflicto y la intención con la que
/// se resuelve (MOB-023).
///
/// Por qué hace falta: la resolución es una operación nueva en la cola
/// (`supersedes_operation_id`). Mientras esa operación no está confirmada,
/// la cola misma dice cuál es. Pero una vez confirmada deja de aparecer
/// entre los pendientes, y la captura original sigue en `CONFLICT` para
/// siempre (su contenido y su acuse no cambian). Sin este enlace, el
/// conflicto volvería a verse sin atender y podría resolverse dos veces.
///
/// Qué guarda: solo identificadores, el tipo de captura, la versión base
/// elegida y la fecha de la decisión. Nunca el contenido de la captura ni
/// datos del rancho. Vive en el almacén seguro del sistema, en una entrada
/// por cuenta (la de una cuenta no la lee otra) y, dentro de ella, por
/// rancho.
///
/// Orden de escritura: el enlace se guarda **antes** de crear la operación,
/// apuntando a una intención de captura ya registrada en la cola. Como la
/// cola convierte cada intención en una sola operación, cerrar la app en
/// cualquier punto deja a lo sumo una resolución por conflicto.
library;

import 'dart:convert';

import '../storage/pending_intent_store.dart';

/// Nombre de la entrada dentro del almacén de intenciones.
const String conflictLinksEntryKind = 'conflict_links';

/// Versión del formato guardado.
const int conflictLinksFormat = 1;

/// Decisión guardada para una captura en conflicto.
final class ConflictLink {
  const ConflictLink({
    required this.intentId,
    required this.kind,
    required this.baseVersion,
    required this.decidedAt,
    this.operationId,
  });

  /// Intención de captura registrada en la cola para la resolución.
  final String intentId;

  /// Tipo de captura de la operación que resuelve.
  final String kind;

  /// Versión vigente que la persona revisó al decidir.
  final int baseVersion;
  final DateTime decidedAt;

  /// Operación que resultó de la intención, cuando ya se conoce.
  final String? operationId;

  ConflictLink copyWith({int? baseVersion, String? operationId}) =>
      ConflictLink(
        intentId: intentId,
        kind: kind,
        baseVersion: baseVersion ?? this.baseVersion,
        decidedAt: decidedAt,
        operationId: operationId ?? this.operationId,
      );

  Map<String, Object?> _toJson() => {
    'intent_id': intentId,
    'kind': kind,
    'base_version': baseVersion,
    'decided_at': decidedAt.toUtc().toIso8601String(),
    'operation_id': ?operationId,
  };

  static ConflictLink? _fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final intent = raw['intent_id'];
    final kind = raw['kind'];
    final version = raw['base_version'];
    final decided = raw['decided_at'];
    final operation = raw['operation_id'];
    final decidedAt = decided is String ? DateTime.tryParse(decided) : null;
    if (intent is! String ||
        intent.isEmpty ||
        kind is! String ||
        kind.isEmpty ||
        version is! int ||
        version < 1 ||
        decidedAt == null ||
        (operation != null && (operation is! String || operation.isEmpty))) {
      return null;
    }
    return ConflictLink(
      intentId: intent,
      kind: kind,
      baseVersion: version,
      decidedAt: decidedAt.toUtc(),
      operationId: operation as String?,
    );
  }
}

/// Los enlaces guardados no se pudieron leer o escribir.
///
/// Sin poder leerlos no se sabe si un conflicto ya se resolvió: no se
/// resuelve nada hasta poder comprobarlo. Nada se borra ni se sobrescribe.
final class ConflictLinksUnavailable implements Exception {
  const ConflictLinksUnavailable();
}

/// Lee y guarda los enlaces de una cuenta.
final class ConflictLinks {
  ConflictLinks(this._store);

  final PendingIntentStore _store;

  /// Escrituras en orden: dos decisiones seguidas nunca se pisan.
  Future<void> _serial = Future<void>.value();

  static String _entry(String accountId) =>
      pendingIntentEntry(kind: conflictLinksEntryKind, accountId: accountId);

  /// Enlaces del rancho [ranchId] de [accountId], por captura en conflicto.
  Future<Map<String, ConflictLink>> read(
    String accountId,
    String ranchId,
  ) async {
    final all = await _readAll(accountId);
    return Map.unmodifiable(all[ranchId] ?? const <String, ConflictLink>{});
  }

  /// Guarda [link] para la captura [conflictOperationId].
  Future<void> put(
    String accountId,
    String ranchId,
    String conflictOperationId,
    ConflictLink link,
  ) => _write(accountId, (all) {
    (all[ranchId] ??= {})[conflictOperationId] = link;
  });

  /// Retira el enlace de [conflictOperationId]. Solo cuando su intención ya
  /// no existe en la cola: no hay nada que ese enlace pueda encontrar.
  Future<void> remove(
    String accountId,
    String ranchId,
    String conflictOperationId,
  ) => _write(accountId, (all) {
    all[ranchId]?.remove(conflictOperationId);
  });

  Future<void> _write(
    String accountId,
    void Function(Map<String, Map<String, ConflictLink>> all) change,
  ) {
    final result = _serial.then((_) async {
      final all = await _readAll(accountId);
      change(all);
      final body = jsonEncode({
        'v': conflictLinksFormat,
        'ranches': {
          for (final ranch in all.entries)
            if (ranch.value.isNotEmpty)
              ranch.key: {
                for (final link in ranch.value.entries)
                  link.key: link.value._toJson(),
              },
        },
      });
      try {
        await _store.write(_entry(accountId), body);
      } on Exception {
        throw const ConflictLinksUnavailable();
      }
    });
    _serial = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Map<String, Map<String, ConflictLink>>> _readAll(
    String accountId,
  ) async {
    final String? text;
    try {
      text = await _store.read(_entry(accountId));
    } on Exception {
      throw const ConflictLinksUnavailable();
    }
    if (text == null) return {};
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw const ConflictLinksUnavailable();
    }
    if (decoded is! Map<String, Object?> ||
        decoded['v'] != conflictLinksFormat ||
        decoded['ranches'] is! Map<String, Object?>) {
      throw const ConflictLinksUnavailable();
    }
    final all = <String, Map<String, ConflictLink>>{};
    for (final ranch in (decoded['ranches']! as Map<String, Object?>).entries) {
      final raw = ranch.value;
      if (raw is! Map<String, Object?>) {
        throw const ConflictLinksUnavailable();
      }
      final links = <String, ConflictLink>{};
      for (final entry in raw.entries) {
        final link = ConflictLink._fromJson(entry.value);
        // Un enlace ilegible no se descarta en silencio: sin él no se sabe
        // si su conflicto ya tiene una resolución.
        if (link == null) throw const ConflictLinksUnavailable();
        links[entry.key] = link;
      }
      all[ranch.key] = links;
    }
    return all;
  }
}
