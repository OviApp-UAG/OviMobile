import 'dart:math';

import '../storage/operation_queue.dart';

/// Quién puede resolver un campo en conflicto (reglas de negocio 4.4).
enum ConflictRoute {
  owner('OWNER'),
  institutional('INSTITUTIONAL'),
  veterinary('VETERINARY');

  const ConflictRoute(this.code);

  final String code;

  static ConflictRoute fromCode(String? code) => values.firstWhere(
    (r) => r.code == code,
    // Un código desconocido no se resuelve desde el teléfono.
    orElse: () => ConflictRoute.institutional,
  );
}

final class ConflictField {
  const ConflictField({
    required this.field,
    required this.current,
    required this.proposed,
    required this.route,
  });

  final String field;
  final Object? current;
  final Object? proposed;
  final ConflictRoute route;
}

/// Detalle de un conflicto de versión (409 `VERSION_CONFLICT`).
///
/// Solo trae campos del recurso que la persona puede consultar; el servidor no
/// envía datos de otros ámbitos.
final class ConflictDetails {
  const ConflictDetails({
    required this.resourceId,
    required this.currentVersion,
    required this.baseVersion,
    required this.fields,
    this.currentUpdatedAt,
    this.reasons = const [],
  });

  final String resourceId;
  final int currentVersion;
  final int baseVersion;
  final List<ConflictField> fields;
  final DateTime? currentUpdatedAt;

  /// Motivos de regla que impidieron combinar.
  final List<String> reasons;

  /// Lee el detalle del contrato: `version_actual`, `base_version`,
  /// `campos[]` con `campo`, `actual`, `propuesto`, `ruta`.
  static ConflictDetails fromJson(
    String resourceId,
    Map<String, Object?> json,
  ) {
    final fields = <ConflictField>[
      for (final raw in (json['campos'] as List? ?? const []))
        if (raw is Map<String, Object?> && raw['campo'] is String)
          ConflictField(
            field: raw['campo']! as String,
            current: raw['actual'],
            proposed: raw['propuesto'],
            route: ConflictRoute.fromCode(raw['ruta'] as String?),
          ),
    ];
    final updated = json['actualizado_en'];
    return ConflictDetails(
      resourceId: resourceId,
      currentVersion: json['version_actual'] as int,
      baseVersion: json['base_version'] as int,
      fields: fields,
      currentUpdatedAt: updated is String ? DateTime.tryParse(updated) : null,
      reasons: [
        for (final m in (json['motivos'] as List? ?? const []))
          if (m is Map && m['message'] is String) m['message'] as String,
      ],
    );
  }

  /// La persona puede resolver todo desde el teléfono solo si cada campo es de
  /// la ruta del dueño y tiene ese permiso.
  bool canResolveOnPhone({required bool ownerPermission}) =>
      ownerPermission && fields.every((f) => f.route == ConflictRoute.owner);
}

enum ConflictChoice { keepCurrent, useMine }

/// Arma la operación nueva que resuelve el conflicto.
///
/// No cambia la operación original: la nueva la referencia con
/// `supersedes_operation_id` y usa la versión vigente como `base_version`.
/// Los campos de la captura original que no estaban en conflicto se conservan.
QueuedOperation buildResolutionOperation({
  required QueuedOperation original,
  required ConflictDetails details,
  required Map<String, ConflictChoice> choices,
  required String newOperationId,
  required String reason,
}) {
  final missing = details.fields.where((f) => !choices.containsKey(f.field));
  if (missing.isNotEmpty) {
    throw ArgumentError(
      'Falta decidir ${missing.map((f) => f.field).join(', ')}',
    );
  }
  if (reason.trim().isEmpty) {
    throw ArgumentError('Falta el motivo de la resolución');
  }
  final conflicted = {for (final f in details.fields) f.field};
  final payload = <String, Object?>{
    for (final entry in original.payload.entries)
      if (!conflicted.contains(entry.key)) entry.key: entry.value,
    for (final f in details.fields)
      if (choices[f.field] == ConflictChoice.useMine) f.field: f.proposed,
  };
  return QueuedOperation(
    operationId: newOperationId,
    ranchId: original.ranchId,
    deviceId: original.deviceId,
    kind: original.kind,
    resourceId: original.resourceId,
    baseVersion: details.currentVersion,
    supersedesOperationId: original.operationId,
    effectiveDate: original.effectiveDate,
    authorizationRef: original.authorizationRef,
    captureContext: original.captureContext,
    payload: {...payload, 'motivo_resolucion': reason.trim()},
  );
}

/// UUID v4 con `Random.secure()` para el `operation_id` de la resolución.
String newOperationUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
