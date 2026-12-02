/// Modelos de transferencias entre ranchos (MOB-037).
///
/// Siguen el tipo de entrada Traslado y el de respuesta Movimiento de
/// DOC-002 (1.6.2.C, 1.6.2.F, 1.6.9 y el ejemplo 1.6.14.D), limitados a lo
/// que la interfaz usa. Un estado desconocido nunca se interpreta como
/// activo ni como aceptado. La aplicación no maneja cobros ni precios: el
/// campo opcional `precio_mxn` del Traslado no se captura (ver
/// `docs/MOB-037.md`).
library;

import '../animals/animal_fields.dart'
    show CalendarDate, isValidFolio, normalizeFolio, reasonProblem, trimFolio;

final RegExp _uuid = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{12}$',
);

/// Indica si [value] tiene forma de UUID (ADR-008). Nunca se arma una ruta
/// con un texto que no la tenga.
bool isTransferUuid(Object? value) => value is String && _uuid.hasMatch(value);

final RegExp _utcInstant = RegExp(
  r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]00:00)$',
);

DateTime? _instant(Object? value) {
  if (value is! String || !_utcInstant.hasMatch(value)) return null;
  return DateTime.tryParse(value)?.toUtc();
}

/// Estado de traslado de DOC-002 1.6.2.F.
enum TransferStatus {
  draft('DRAFT', 'Borrador'),
  pendingAcceptance('PENDING_ACCEPTANCE', 'Pendiente de aceptación'),
  accepted('ACCEPTED', 'Aceptada'),
  rejected('REJECTED', 'Rechazada'),
  cancelled('CANCELLED', 'Cancelada'),
  expired('EXPIRED', 'Caducada'),

  /// Un código que esta versión no conoce. No habilita ninguna acción.
  unknown('', 'Estado no reconocido');

  const TransferStatus(this.code, this.label);
  final String code;
  final String label;

  static TransferStatus fromCode(Object? code) {
    for (final status in values) {
      if (status != unknown && status.code == code) return status;
    }
    return unknown;
  }

  /// Ya no admite acciones: aceptada, rechazada, cancelada o caducada.
  bool get isClosed =>
      this == accepted ||
      this == rejected ||
      this == cancelled ||
      this == expired;
}

/// Lado del rancho activo en una transferencia (`direction` de 1.6.2.G).
enum TransferDirection {
  incoming('INCOMING'),
  outgoing('OUTGOING');

  const TransferDirection(this.code);
  final String code;
}

/// Animal y versión vista (`versiones_origen`, 1.6.2.E).
final class TransferAnimalVersion {
  const TransferAnimalVersion({required this.animalId, required this.version});

  final String animalId;
  final int version;

  Map<String, Object?> toJson() => {'animal_id': animalId, 'version': version};

  static TransferAnimalVersion? tryParse(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['animal_id'];
    final version = json['version'];
    if (!isTransferUuid(id) || version is! int || version < 1) return null;
    return TransferAnimalVersion(animalId: id! as String, version: version);
  }
}

/// Folio que el destino solicita para un animal (`folios_destino`).
final class TransferFolio {
  const TransferFolio({required this.animalId, required this.folio});

  final String animalId;

  /// Tal como se capturó, recortado; conserva mayúsculas y ceros.
  final String folio;

  Map<String, Object?> toJson() => {'animal_id': animalId, 'folio': folio};

  static TransferFolio? tryParse(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['animal_id'];
    final folio = json['folio'];
    // Lo que devuelve el servidor puede ser un folio histórico con otro
    // formato: se exige texto, no el formato de captura (ese se valida al
    // escribir, con [destinationFolioProblems]).
    if (!isTransferUuid(id) || folio is! String || folio.trim().isEmpty) {
      return null;
    }
    return TransferFolio(animalId: id! as String, folio: folio);
  }
}

/// Aviso que debe reconocerse antes de confirmar o aceptar (por ejemplo, un
/// retiro sanitario vigente). Reconocer no certifica inocuidad.
///
/// DOC-002 solo fija cómo se reconoce (`alerta_id` y `version`); el texto
/// visible (`mensaje`) y el animal al que se refiere (`animal_id`) son
/// opcionales en esta lectura porque el contrato no define la forma de las
/// «advertencias» del detalle (duda declarada).
final class TransferAlert {
  const TransferAlert({
    required this.id,
    required this.version,
    this.message,
    this.animalId,
  });

  final String id;
  final int version;
  final String? message;
  final String? animalId;

  Map<String, Object?> toAcknowledgement() => {
    'alerta_id': id,
    'version': version,
  };

  static TransferAlert? tryParse(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['alerta_id'];
    final version = json['version'];
    final message = json['mensaje'];
    final animalId = json['animal_id'];
    if (!isTransferUuid(id) || version is! int || version < 0) return null;
    if (message != null && message is! String) return null;
    if (animalId != null && !isTransferUuid(animalId)) return null;
    final text = message is String ? message.trim() : '';
    return TransferAlert(
      id: id! as String,
      version: version,
      message: text.isEmpty ? null : text,
      animalId: animalId as String?,
    );
  }
}

/// Lo que la otra parte puede ver de un animal del lote: su folio en el
/// origen, si el servidor lo comparte (`animales`, opcional).
final class TransferAnimalLabel {
  const TransferAnimalLabel({required this.animalId, required this.folio});

  final String animalId;
  final String folio;

  static TransferAnimalLabel? tryParse(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['animal_id'];
    final folio = json['folio'];
    if (!isTransferUuid(id) || folio is! String || folio.trim().isEmpty) {
      return null;
    }
    return TransferAnimalLabel(animalId: id! as String, folio: folio.trim());
  }
}

/// Movimiento de DOC-002 con lo que agrega el detalle («propuesta y
/// advertencias»).
final class TransferRecord {
  const TransferRecord({
    required this.id,
    required this.version,
    required this.kind,
    required this.animalIds,
    required this.originRanchId,
    required this.destinationRanchId,
    required this.deliveryDate,
    required this.status,
    required this.destinationFolios,
    required this.expiresAt,
    this.reason,
    this.proposedVersions,
    this.alerts,
    this.alertsUnreadable = false,
    this.animalLabels = const {},
  });

  final String id;
  final int version;

  /// `tipo` (por ejemplo `TRANSFER`). Solo informativo.
  final String kind;
  final List<String> animalIds;
  final String originRanchId;
  final String destinationRanchId;

  /// Fecha de entrega propuesta o, si ya se aceptó, la acordada.
  final CalendarDate? deliveryDate;
  final TransferStatus status;
  final List<TransferFolio> destinationFolios;

  /// Vencimiento de la propuesta pendiente; `null` en otros estados.
  final DateTime? expiresAt;

  /// Motivo del borrador, si el servidor lo comparte con esta parte.
  final String? reason;

  /// Versiones de origen de la propuesta (`versiones_origen`), si el detalle
  /// las trae. Son las que el destino reenvía al aceptar.
  final List<TransferAnimalVersion>? proposedVersions;

  /// Avisos que deben reconocerse; `null` si el detalle no los trae (por
  /// ejemplo, en una lista).
  final List<TransferAlert>? alerts;

  /// El detalle trae avisos que esta versión no puede leer. Mientras sea
  /// así no se ofrece confirmar ni aceptar: no se pueden reconocer.
  final bool alertsUnreadable;

  /// Folio de origen por animal, solo si el servidor lo comparte.
  final Map<String, String> animalLabels;

  /// Se conocen los avisos y se pueden reconocer: el detalle los trae y
  /// esta versión los lee. Sin eso no se ofrece confirmar ni aceptar
  /// («[] solo si no hay alertas requeridas», 1.6.2.E).
  bool get alertsKnown => alerts != null && !alertsUnreadable;

  /// El rancho [ranchId] es el origen.
  bool isOrigin(String ranchId) => originRanchId == ranchId;

  /// El rancho [ranchId] es el destino.
  bool isDestination(String ranchId) => destinationRanchId == ranchId;

  /// Lee un Movimiento. Devuelve `null` si no cumple el contrato; un
  /// estado desconocido se conserva como [TransferStatus.unknown].
  static TransferRecord? tryParse(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['id'];
    final version = json['version'];
    final kind = json['tipo'];
    final rawAnimals = json['animal_ids'];
    final origin = json['origen_ranch_id'];
    final destination = json['destino_ranch_id'];
    final rawFolios = json['folios_destino'] ?? const <Object?>[];
    final rawDate = json['fecha_entrega'];
    if (!isTransferUuid(id) ||
        version is! int ||
        version < 1 ||
        kind is! String ||
        rawAnimals is! List<Object?> ||
        rawAnimals.isEmpty ||
        !isTransferUuid(origin) ||
        !isTransferUuid(destination) ||
        rawFolios is! List<Object?>) {
      return null;
    }
    final animalIds = <String>[];
    for (final animal in rawAnimals) {
      if (!isTransferUuid(animal) || animalIds.contains(animal)) return null;
      animalIds.add(animal! as String);
    }
    final folios = <TransferFolio>[];
    for (final raw in rawFolios) {
      final folio = TransferFolio.tryParse(raw);
      if (folio == null) return null;
      folios.add(folio);
    }
    final CalendarDate? date;
    if (rawDate == null) {
      date = null;
    } else {
      date = CalendarDate.tryParse(rawDate);
      if (date == null) return null;
    }
    final rawExpires = json['expires_at'];
    final expires = _instant(rawExpires);
    if (rawExpires != null && expires == null) return null;

    final reason = json['motivo'];
    if (reason != null && reason is! String) return null;

    List<TransferAnimalVersion>? proposed;
    final rawVersions = json['versiones_origen'];
    if (rawVersions != null) {
      proposed = _readVersions(rawVersions, animalIds);
    }

    List<TransferAlert>? alerts;
    var alertsUnreadable = false;
    final rawAlerts = json['advertencias'];
    if (rawAlerts != null) {
      if (rawAlerts is List<Object?>) {
        final read = <TransferAlert>[];
        for (final raw in rawAlerts) {
          final alert = TransferAlert.tryParse(raw);
          if (alert == null) {
            alertsUnreadable = true;
            break;
          }
          read.add(alert);
        }
        alerts = alertsUnreadable ? null : read;
      } else {
        alertsUnreadable = true;
      }
    }

    final labels = <String, String>{};
    final rawLabels = json['animales'];
    if (rawLabels is List<Object?>) {
      for (final raw in rawLabels) {
        final label = TransferAnimalLabel.tryParse(raw);
        if (label != null && animalIds.contains(label.animalId)) {
          labels[label.animalId] = label.folio;
        }
      }
    }

    return TransferRecord(
      id: id! as String,
      version: version,
      kind: kind,
      animalIds: List.unmodifiable(animalIds),
      originRanchId: origin! as String,
      destinationRanchId: destination! as String,
      deliveryDate: date,
      status: TransferStatus.fromCode(json['status']),
      destinationFolios: List.unmodifiable(folios),
      expiresAt: expires,
      reason: (reason as String?)?.trim(),
      proposedVersions: proposed,
      alerts: alerts == null ? null : List.unmodifiable(alerts),
      alertsUnreadable: alertsUnreadable,
      animalLabels: Map.unmodifiable(labels),
    );
  }

  /// `versiones_origen` válido solo si nombra exactamente los animales del
  /// traslado, una vez cada uno (1.6.2.E).
  static List<TransferAnimalVersion>? _readVersions(
    Object? raw,
    List<String> animalIds,
  ) {
    if (raw is! List<Object?> || raw.length != animalIds.length) return null;
    final versions = <TransferAnimalVersion>[];
    final seen = <String>{};
    for (final item in raw) {
      final version = TransferAnimalVersion.tryParse(item);
      if (version == null ||
          !animalIds.contains(version.animalId) ||
          !seen.add(version.animalId)) {
        return null;
      }
      versions.add(version);
    }
    return List.unmodifiable(versions);
  }
}

/// Problema de una lista de folios de destino, por animal, o vacío si
/// todos son válidos: obligatorios, con el formato del contrato y sin
/// repetirse dentro del mismo lote (se compara sin mayúsculas, como el
/// servidor).
Map<String, String> destinationFolioProblems(Map<String, String> folios) {
  final problems = <String, String>{};
  final seen = <String, String>{};
  folios.forEach((animalId, raw) {
    final folio = trimFolio(raw);
    if (folio.isEmpty) {
      problems[animalId] = 'Escribe el folio que tendrá en tu rancho.';
    } else if (!isValidFolio(folio)) {
      problems[animalId] = 'Usa de 1 a 20 letras, dígitos, guion o guion bajo.';
    } else {
      final key = normalizeFolio(folio);
      final other = seen[key];
      if (other != null) {
        problems[animalId] =
            'Ese folio ya lo pusiste para otro animal del lote.';
        problems[other] ??=
            'Ese folio ya lo pusiste para otro animal del lote.';
      } else {
        seen[key] = animalId;
      }
    }
  });
  return problems;
}

/// Problema de un motivo de transferencia (tipo Motivo, 1.6.2.B), o `null`.
String? transferReasonProblem(String reason) => reasonProblem(reason);

// ------------------------------------------------------------- escrituras

/// Escritura en línea sobre transferencias. Cada una se envía con su propio
/// `operation_id`; su contenido se congela al confirmar y no cambia en los
/// reintentos (ADR-005).
sealed class TransferWrite {
  const TransferWrite();

  /// Cuerpo JSON del envío.
  Map<String, Object?> toJson({required String operationId});

  /// Forma guardada en el teléfono mientras no hay resultado.
  Map<String, Object?> toStorage();

  /// Transferencia a la que se refiere, o `null` en un borrador nuevo.
  String? get transferId;

  /// Relee [toStorage]; `null` si no tiene esa forma.
  static TransferWrite? fromStorage(Object? json) {
    if (json is! Map<String, Object?>) return null;
    return switch (json['kind']) {
      'create' => TransferDraft._fromStorage(json),
      'confirm' => TransferConfirmation._fromStorage(json),
      'cancel' => TransferCancellation._fromStorage(json),
      'accept' => TransferAcceptance._fromStorage(json),
      'reject' => TransferRejection._fromStorage(json),
      _ => null,
    };
  }
}

List<TransferAnimalVersion>? _versionsFrom(Object? raw) {
  if (raw is! List<Object?> || raw.isEmpty) return null;
  final versions = <TransferAnimalVersion>[];
  for (final item in raw) {
    final version = TransferAnimalVersion.tryParse(item);
    if (version == null) return null;
    versions.add(version);
  }
  return versions;
}

List<TransferAlert>? _alertsFrom(Object? raw) {
  if (raw is! List<Object?>) return null;
  final alerts = <TransferAlert>[];
  for (final item in raw) {
    final alert = TransferAlert.tryParse(item);
    if (alert == null) return null;
    alerts.add(alert);
  }
  return alerts;
}

String? _validReason(Object? raw) =>
    raw is String && transferReasonProblem(raw) == null ? raw.trim() : null;

/// Borrador nuevo desde el rancho de origen (`POST R/transfers/`, tipo
/// Traslado). No cambia propiedad ni inventario.
final class TransferDraft extends TransferWrite {
  TransferDraft({
    required this.destinationRanchId,
    required this.deliveryDate,
    required String reason,
    required List<TransferAnimalVersion> versions,
  }) : reason = reason.trim(),
       versions = List.unmodifiable(versions);

  final String destinationRanchId;
  final CalendarDate deliveryDate;
  final String reason;

  /// Animales en el orden en que se eligieron, con la versión vista.
  final List<TransferAnimalVersion> versions;

  List<String> get animalIds => [for (final v in versions) v.animalId];

  @override
  String? get transferId => null;

  @override
  Map<String, Object?> toJson({required String operationId}) => {
    'operation_id': operationId,
    'animal_ids': animalIds,
    'destino_ranch_id': destinationRanchId,
    'fecha_entrega': deliveryDate.toWire(),
    'motivo': reason,
    'versiones_origen': [for (final v in versions) v.toJson()],
  };

  @override
  Map<String, Object?> toStorage() => {
    'kind': 'create',
    'destino_ranch_id': destinationRanchId,
    'fecha_entrega': deliveryDate.toWire(),
    'motivo': reason,
    'versiones_origen': [for (final v in versions) v.toJson()],
  };

  static TransferDraft? _fromStorage(Map<String, Object?> json) {
    final destination = json['destino_ranch_id'];
    final date = CalendarDate.tryParse(json['fecha_entrega']);
    final reason = _validReason(json['motivo']);
    final versions = _versionsFrom(json['versiones_origen']);
    if (!isTransferUuid(destination) ||
        date == null ||
        reason == null ||
        versions == null) {
      return null;
    }
    return TransferDraft(
      destinationRanchId: destination! as String,
      deliveryDate: date,
      reason: reason,
      versions: versions,
    );
  }
}

/// Base de las acciones sobre una transferencia existente.
sealed class TransferAction extends TransferWrite {
  const TransferAction({required this.id, required this.baseVersion});

  final String id;

  /// Versión de la transferencia que se revisó (`base_version`).
  final int baseVersion;

  @override
  String get transferId => id;

  Map<String, Object?> _base(String kind) => {
    'kind': kind,
    'transfer_id': id,
    'base_version': baseVersion,
  };

  static (String, int)? _readBase(Map<String, Object?> json) {
    final id = json['transfer_id'];
    final version = json['base_version'];
    if (!isTransferUuid(id) || version is! int || version < 1) return null;
    return (id! as String, version);
  }
}

/// El dueño del origen confirma: la propuesta pasa a Pendiente de
/// aceptación. No saca animales (`POST R/transfers/{id}/confirm/`).
final class TransferConfirmation extends TransferAction {
  TransferConfirmation({
    required super.id,
    required super.baseVersion,
    required List<TransferAnimalVersion> versions,
    required List<TransferAlert> acknowledged,
  }) : versions = List.unmodifiable(versions),
       acknowledged = List.unmodifiable(acknowledged);

  final List<TransferAnimalVersion> versions;
  final List<TransferAlert> acknowledged;

  @override
  Map<String, Object?> toJson({required String operationId}) => {
    'operation_id': operationId,
    'base_version': baseVersion,
    'versiones_origen': [for (final v in versions) v.toJson()],
    'alertas_reconocidas': [
      for (final a in acknowledged) a.toAcknowledgement(),
    ],
  };

  @override
  Map<String, Object?> toStorage() => {
    ..._base('confirm'),
    'versiones_origen': [for (final v in versions) v.toJson()],
    'alertas_reconocidas': [
      for (final a in acknowledged) a.toAcknowledgement(),
    ],
  };

  static TransferConfirmation? _fromStorage(Map<String, Object?> json) {
    final base = TransferAction._readBase(json);
    final versions = _versionsFrom(json['versiones_origen']);
    final alerts = _alertsFrom(json['alertas_reconocidas']);
    if (base == null || versions == null || alerts == null) return null;
    return TransferConfirmation(
      id: base.$1,
      baseVersion: base.$2,
      versions: versions,
      acknowledged: alerts,
    );
  }
}

/// El dueño del origen cancela un borrador o una propuesta pendiente.
final class TransferCancellation extends TransferAction {
  TransferCancellation({
    required super.id,
    required super.baseVersion,
    required String reason,
  }) : reason = reason.trim();

  final String reason;

  @override
  Map<String, Object?> toJson({required String operationId}) => {
    'operation_id': operationId,
    'base_version': baseVersion,
    'motivo': reason,
  };

  @override
  Map<String, Object?> toStorage() => {..._base('cancel'), 'motivo': reason};

  static TransferCancellation? _fromStorage(Map<String, Object?> json) {
    final base = TransferAction._readBase(json);
    final reason = _validReason(json['motivo']);
    if (base == null || reason == null) return null;
    return TransferCancellation(
      id: base.$1,
      baseVersion: base.$2,
      reason: reason,
    );
  }
}

/// El dueño del destino acepta el lote completo, de forma atómica
/// (`POST R/transfers/{id}/accept/`).
final class TransferAcceptance extends TransferAction {
  TransferAcceptance({
    required super.id,
    required super.baseVersion,
    required List<TransferFolio> folios,
    required this.deliveryDate,
    required List<TransferAlert> acknowledged,
    required List<TransferAnimalVersion> versions,
  }) : folios = List.unmodifiable(folios),
       acknowledged = List.unmodifiable(acknowledged),
       versions = List.unmodifiable(versions);

  final List<TransferFolio> folios;
  final CalendarDate deliveryDate;
  final List<TransferAlert> acknowledged;
  final List<TransferAnimalVersion> versions;

  @override
  Map<String, Object?> toJson({required String operationId}) => {
    'operation_id': operationId,
    'base_version': baseVersion,
    'folios_destino': [for (final f in folios) f.toJson()],
    'fecha_entrega': deliveryDate.toWire(),
    'alertas_reconocidas': [
      for (final a in acknowledged) a.toAcknowledgement(),
    ],
    'versiones_origen': [for (final v in versions) v.toJson()],
  };

  @override
  Map<String, Object?> toStorage() => {
    ..._base('accept'),
    'folios_destino': [for (final f in folios) f.toJson()],
    'fecha_entrega': deliveryDate.toWire(),
    'alertas_reconocidas': [
      for (final a in acknowledged) a.toAcknowledgement(),
    ],
    'versiones_origen': [for (final v in versions) v.toJson()],
  };

  static TransferAcceptance? _fromStorage(Map<String, Object?> json) {
    final base = TransferAction._readBase(json);
    final rawFolios = json['folios_destino'];
    final date = CalendarDate.tryParse(json['fecha_entrega']);
    final alerts = _alertsFrom(json['alertas_reconocidas']);
    final versions = _versionsFrom(json['versiones_origen']);
    if (base == null ||
        rawFolios is! List<Object?> ||
        rawFolios.isEmpty ||
        date == null ||
        alerts == null ||
        versions == null) {
      return null;
    }
    final folios = <TransferFolio>[];
    for (final raw in rawFolios) {
      final folio = TransferFolio.tryParse(raw);
      if (folio == null) return null;
      folios.add(folio);
    }
    return TransferAcceptance(
      id: base.$1,
      baseVersion: base.$2,
      folios: folios,
      deliveryDate: date,
      acknowledged: alerts,
      versions: versions,
    );
  }
}

/// El dueño del destino rechaza la propuesta; no cambia pertenencia.
final class TransferRejection extends TransferAction {
  TransferRejection({
    required super.id,
    required super.baseVersion,
    required String reason,
  }) : reason = reason.trim();

  final String reason;

  @override
  Map<String, Object?> toJson({required String operationId}) => {
    'operation_id': operationId,
    'base_version': baseVersion,
    'motivo': reason,
  };

  @override
  Map<String, Object?> toStorage() => {..._base('reject'), 'motivo': reason};

  static TransferRejection? _fromStorage(Map<String, Object?> json) {
    final base = TransferAction._readBase(json);
    final reason = _validReason(json['motivo']);
    if (base == null || reason == null) return null;
    return TransferRejection(id: base.$1, baseVersion: base.$2, reason: reason);
  }
}

/// Nombre de la acción para los mensajes («la confirmación», …).
String transferWriteNoun(TransferWrite write) => switch (write) {
  TransferDraft() => 'el borrador de transferencia',
  TransferConfirmation() => 'la confirmación de la transferencia',
  TransferCancellation() => 'la cancelación de la transferencia',
  TransferAcceptance() => 'la aceptación de la transferencia',
  TransferRejection() => 'el rechazo de la transferencia',
};
