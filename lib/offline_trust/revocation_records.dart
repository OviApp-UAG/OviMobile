/// Registro durable de los retiros de acceso detectados en este teléfono.
///
/// Reglas 4.3: «Al detectarla se oculta la información del rancho». El
/// registro hace que lo oculto siga oculto después de cerrar o reiniciar la
/// aplicación, y recuerda qué cola anterior falta entregar por el canal
/// restringido antes de purgar la copia local.
///
/// No guarda datos del rancho: solo identificadores, instantes y conteos.
library;

import 'dart:convert';

import '../storage/storage_clock.dart';

/// Qué se retiró.
enum RevocationKind {
  /// La sesión de esta cuenta fue revocada (cierre remoto, recuperación de
  /// cuenta, renovación rechazada).
  session('SESSION'),

  /// Este dispositivo dejó de estar autorizado para la cuenta.
  device('DEVICE'),

  /// Se retiró el vínculo o el permiso de la cuenta en un rancho.
  permission('PERMISSION'),

  /// Suspensión global de la cuenta por seguridad.
  accountSuspended('ACCOUNT_SUSPENDED');

  const RevocationKind(this.code);

  final String code;

  static RevocationKind? fromCode(Object? code) {
    for (final kind in values) {
      if (kind.code == code) return kind;
    }
    return null;
  }
}

/// Avance de la entrega y la purga de un rancho retirado.
enum RevocationStage {
  /// Hay capturas anteriores sin acuse durable, o todavía no se ha podido
  /// comprobar. La copia local se conserva cifrada e inaccesible.
  pendingDelivery('PENDING_DELIVERY'),

  /// Todas las capturas anteriores tienen acuse durable y se retiró de este
  /// teléfono lo que el almacenamiento permite retirar. Lo que no se pudo
  /// retirar lo dicen `retainedOperations` y `copiesRemoved`.
  purged('PURGED');

  const RevocationStage(this.code);

  final String code;

  static RevocationStage? fromCode(Object? code) {
    for (final stage in values) {
      if (stage.code == code) return stage;
    }
    return null;
  }
}

/// Retiro de acceso que alguien con autoridad informó a la aplicación.
///
/// Lo informa quien habla con el servidor: la renovación de la sesión, la
/// autorización offline o la consulta de vínculos. Este módulo no adivina
/// un retiro a partir de un error HTTP aislado (ADR-004: un 401 no dice si
/// la sesión venció o fue revocada).
final class AccessRevocation {
  AccessRevocation({
    required this.kind,
    required this.accountId,
    Iterable<String>? ranchIds,
    this.revokedAt,
    this.authorizationId,
  }) : ranchIds = ranchIds == null ? null : Set.unmodifiable(ranchIds);

  final RevocationKind kind;
  final String accountId;

  /// Ranchos afectados. `null` significa todos los que la aplicación conoce
  /// de esa cuenta en este teléfono.
  final Set<String>? ranchIds;

  /// Instante efectivo del retiro según el servidor, si lo informó.
  final DateTime? revokedAt;

  /// Autorización offline que deja de valer, si se conoce.
  final String? authorizationId;
}

/// Bloqueo de toda la cuenta en este teléfono por un retiro que no es de un
/// rancho: sesión revocada, dispositivo retirado o suspensión global.
///
/// ADR-004: revocar la sesión no borra pendientes ni habilita su entrega
/// como otra persona. Mientras dura, nada se purga: la cola queda cifrada y
/// ligada a su cuenta. Termina cuando el servidor entrega una autorización
/// nueva a esa misma cuenta.
final class AccessHold {
  AccessHold({
    required this.kind,
    required this.detectedAt,
    required Iterable<String> ranchIds,
    this.revokedAt,
  }) : ranchIds = Set.unmodifiable(ranchIds);

  final RevocationKind kind;

  /// Hora del teléfono al detectar el retiro. Solo informativa.
  final DateTime detectedAt;

  /// Instante efectivo del retiro según el servidor, si lo informó.
  final DateTime? revokedAt;

  /// Ranchos que la cuenta tenía en este teléfono al detectarlo. Los que la
  /// autorización nueva ya no incluya pasan a retiro de permiso.
  final Set<String> ranchIds;

  /// Reglas 4.3: la suspensión global «se tramita por soporte antes de
  /// aceptar esa entrega».
  bool get heldForSupport => kind == RevocationKind.accountSuspended;

  Map<String, Object?> _toJson() => {
    'kind': kind.code,
    'detected_at': formatInstant(detectedAt),
    'revoked_at': revokedAt == null ? null : formatInstant(revokedAt!),
    'ranch_ids': ranchIds.toList()..sort(),
  };

  static AccessHold? _fromJson(Object? value) {
    if (value is! Map) return null;
    final kind = RevocationKind.fromCode(value['kind']);
    final detectedAt = _instant(value['detected_at']);
    final ranchIds = value['ranch_ids'];
    if (kind == null ||
        kind == RevocationKind.permission ||
        detectedAt == null ||
        ranchIds is! List ||
        ranchIds.any((id) => id is! String)) {
      return null;
    }
    return AccessHold(
      kind: kind,
      detectedAt: detectedAt,
      revokedAt: _instant(value['revoked_at']),
      ranchIds: ranchIds.cast<String>(),
    );
  }
}

/// Un rancho cuyo acceso fue retirado para una cuenta en este teléfono.
final class RevocationRecord {
  const RevocationRecord({
    required this.ranchId,
    required this.detectedAt,
    this.revokedAt,
    this.stage = RevocationStage.pendingDelivery,
    this.awaitingReceipt,
    this.retainedOperations = 0,
    this.copiesRemoved = false,
    this.acknowledged = false,
  });

  final String ranchId;

  /// Hora del teléfono al detectar el retiro. Solo informativa.
  final DateTime detectedAt;

  /// Instante efectivo del retiro según el servidor, si lo informó.
  final DateTime? revokedAt;
  final RevocationStage stage;

  /// Capturas anteriores sin acuse durable, según el último recuento.
  /// `null` si todavía no se ha podido contar.
  final int? awaitingReceipt;

  /// Operaciones con acuse durable que la cola no permite borrar (revisión,
  /// conflicto o rechazo). Siguen cifradas e inaccesibles.
  final int retainedOperations;

  /// Indica si se retiraron las copias de consulta del rancho.
  final bool copiesRemoved;

  /// La persona ya vio el aviso de entrega terminada. El registro se
  /// conserva: es lo que mantiene oculto el rancho en una autorización
  /// guardada anterior al retiro.
  final bool acknowledged;

  RevocationRecord copyWith({
    DateTime? revokedAt,
    RevocationStage? stage,
    int? awaitingReceipt,
    int? retainedOperations,
    bool? copiesRemoved,
    bool? acknowledged,
  }) => RevocationRecord(
    ranchId: ranchId,
    detectedAt: detectedAt,
    revokedAt: revokedAt ?? this.revokedAt,
    stage: stage ?? this.stage,
    awaitingReceipt: awaitingReceipt ?? this.awaitingReceipt,
    retainedOperations: retainedOperations ?? this.retainedOperations,
    copiesRemoved: copiesRemoved ?? this.copiesRemoved,
    acknowledged: acknowledged ?? this.acknowledged,
  );

  Map<String, Object?> _toJson() => {
    'ranch_id': ranchId,
    'detected_at': formatInstant(detectedAt),
    'revoked_at': revokedAt == null ? null : formatInstant(revokedAt!),
    'stage': stage.code,
    'awaiting_receipt': awaitingReceipt,
    'retained_operations': retainedOperations,
    'copies_removed': copiesRemoved,
    'acknowledged': acknowledged,
  };

  static RevocationRecord? _fromJson(Object? value) {
    if (value is! Map) return null;
    final ranchId = value['ranch_id'];
    final stage = RevocationStage.fromCode(value['stage']);
    final detectedAt = _instant(value['detected_at']);
    final awaiting = value['awaiting_receipt'];
    final retained = value['retained_operations'];
    final copiesRemoved = value['copies_removed'];
    final acknowledged = value['acknowledged'];
    if (ranchId is! String ||
        ranchId.isEmpty ||
        stage == null ||
        detectedAt == null ||
        (awaiting != null && awaiting is! int) ||
        retained is! int ||
        copiesRemoved is! bool ||
        acknowledged is! bool) {
      return null;
    }
    return RevocationRecord(
      ranchId: ranchId,
      detectedAt: detectedAt,
      revokedAt: _instant(value['revoked_at']),
      stage: stage,
      awaitingReceipt: awaiting as int?,
      retainedOperations: retained,
      copiesRemoved: copiesRemoved,
      acknowledged: acknowledged,
    );
  }
}

DateTime? _instant(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;

/// Retiros conocidos de **una** cuenta en este teléfono.
final class RevocationLedger {
  RevocationLedger({
    Iterable<RevocationRecord> records = const [],
    Iterable<String> revokedAuthorizationIds = const [],
    Iterable<String> trustedAuthorizationIds = const [],
    this.distrustStored = false,
    this.hold,
  }) : records = Map.unmodifiable({
         for (final record in records) record.ranchId: record,
       }),
       revokedAuthorizationIds = Set.unmodifiable(revokedAuthorizationIds),
       trustedAuthorizationIds = Set.unmodifiable(trustedAuthorizationIds);

  /// Un registro por rancho retirado.
  final Map<String, RevocationRecord> records;

  /// Autorizaciones offline que dejaron de valer por un bloqueo de la
  /// cuenta (sesión, dispositivo o suspensión).
  final Set<String> revokedAuthorizationIds;

  /// Autorizaciones que el servidor entregó después del último retiro.
  final Set<String> trustedAuthorizationIds;

  /// Hubo un bloqueo de la cuenta: ninguna autorización guardada vale hasta
  /// que el servidor entregue una nueva.
  final bool distrustStored;

  /// Bloqueo vigente de toda la cuenta, o `null`.
  final AccessHold? hold;

  bool get isEmpty =>
      records.isEmpty &&
      revokedAuthorizationIds.isEmpty &&
      !distrustStored &&
      hold == null;

  /// Ranchos retirados: una autorización guardada no los vuelve a mostrar.
  Set<String> get revokedRanchIds => records.keys.toSet();

  /// Indica si una autorización **guardada** con este identificador puede
  /// volver a dar acceso a los ranchos que no están retirados.
  bool allowsStoredAuthorization(String authorizationId) {
    if (hold != null) return false;
    if (revokedAuthorizationIds.contains(authorizationId)) return false;
    return !distrustStored || trustedAuthorizationIds.contains(authorizationId);
  }

  RevocationLedger copyWith({
    Iterable<RevocationRecord>? records,
    Iterable<String>? revokedAuthorizationIds,
    Iterable<String>? trustedAuthorizationIds,
    bool? distrustStored,
    AccessHold? hold,
    bool clearHold = false,
  }) => RevocationLedger(
    records: records ?? this.records.values,
    revokedAuthorizationIds:
        revokedAuthorizationIds ?? this.revokedAuthorizationIds,
    trustedAuthorizationIds:
        trustedAuthorizationIds ?? this.trustedAuthorizationIds,
    distrustStored: distrustStored ?? this.distrustStored,
    hold: clearHold ? null : hold ?? this.hold,
  );

  /// Sustituye o agrega el registro de su rancho.
  RevocationLedger withRecord(RevocationRecord record) =>
      copyWith(records: [...records.values, record]);

  /// Quita los registros de [ranchIds].
  RevocationLedger withoutRecords(Iterable<String> ranchIds) {
    final removed = ranchIds.toSet();
    return copyWith(
      records: [
        for (final record in records.values)
          if (!removed.contains(record.ranchId)) record,
      ],
    );
  }

  String encode() => jsonEncode({
    'version': 1,
    'records': [for (final record in records.values) record._toJson()],
    'revoked_authorization_ids': revokedAuthorizationIds.toList()..sort(),
    'trusted_authorization_ids': trustedAuthorizationIds.toList()..sort(),
    'distrust_stored': distrustStored,
    'hold': hold?._toJson(),
  });

  /// Interpreta un registro guardado. Lanza [FormatException] si no se
  /// reconoce: quien lo lee debe negar el acceso, no suponer que no hay
  /// retiros.
  static RevocationLedger decode(String? text) {
    if (text == null) return RevocationLedger();
    final Object? value;
    try {
      value = jsonDecode(text);
    } on FormatException {
      throw const FormatException('Registro de retiros ilegible');
    }
    if (value is! Map || value['version'] != 1) {
      throw const FormatException('Registro de retiros no reconocido');
    }
    final rawRecords = value['records'];
    final revoked = value['revoked_authorization_ids'];
    final trusted = value['trusted_authorization_ids'];
    final distrust = value['distrust_stored'];
    final rawHold = value['hold'];
    final hold = rawHold == null ? null : AccessHold._fromJson(rawHold);
    if (rawRecords is! List ||
        revoked is! List ||
        trusted is! List ||
        distrust is! bool ||
        revoked.any((id) => id is! String) ||
        trusted.any((id) => id is! String) ||
        (rawHold != null && hold == null)) {
      throw const FormatException('Registro de retiros no reconocido');
    }
    final records = <RevocationRecord>[];
    for (final raw in rawRecords) {
      final record = RevocationRecord._fromJson(raw);
      if (record == null) {
        throw const FormatException('Registro de retiros no reconocido');
      }
      records.add(record);
    }
    return RevocationLedger(
      records: records,
      revokedAuthorizationIds: revoked.cast<String>(),
      trustedAuthorizationIds: trusted.cast<String>(),
      distrustStored: distrust,
      hold: hold,
    );
  }
}

/// Dónde se guarda el registro de cada cuenta.
///
/// En el teléfono es el almacén seguro del sistema. No vive en la base
/// cifrada de la cuenta porque esa base queda cerrada justo cuando se
/// detecta el retiro.
abstract interface class RevocationRecordStore {
  /// Texto guardado para [accountId], o `null` si no hay.
  Future<String?> read(String accountId);

  Future<void> write(String accountId, String value);
}
