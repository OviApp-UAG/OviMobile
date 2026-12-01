/// Identificadores del animal y trámites de rectificación o reposición
/// (MOB-011; reglas de negocio 5.1 y 5.2).
///
/// - Arete, SINIIGA, chip y folio genealógico son opcionales y se guardan
///   como texto: los ceros iniciales se conservan.
/// - El arete no es de edición libre: cambiarlo es una solicitud con motivo.
/// - Un número ocupado se explica y no cambia la identidad del animal.
/// - OviApp registra el trámite; no expide identificación oficial.
library;

enum IdentifierType {
  tag('ARETE', 'Arete de manejo', 32, issuerRequired: false, official: false),
  siniiga('SINIIGA', 'SINIIGA', 64, issuerRequired: true, official: true),
  chip('CHIP', 'Chip', 64, issuerRequired: false, official: false),
  pedigreeFolio(
    'FOLIO_GENEALOGICO',
    'Folio genealógico',
    64,
    issuerRequired: true,
    official: true,
  );

  const IdentifierType(
    this.code,
    this.label,
    this.maxLength, {
    required this.issuerRequired,
    required this.official,
  });

  final String code;
  final String label;
  final int maxLength;
  final bool issuerRequired;

  /// Oficial o institucional: lo revisa un técnico competente.
  final bool official;

  static IdentifierType? fromCode(String? code) {
    for (final t in values) {
      if (t.code == code) return t;
    }
    return null;
  }
}

enum RequestAction {
  add('ALTA', 'Agregar'),
  rectify('RECTIFICACION', 'Rectificación'),
  replace('REPOSICION', 'Reposición');

  const RequestAction(this.code, this.label);

  final String code;
  final String label;
}

final class AnimalIdentifier {
  const AnimalIdentifier({
    required this.type,
    required this.value,
    this.issuer,
    this.retired = false,
    this.retiredReason,
  });

  final IdentifierType type;

  /// Texto exacto, con ceros iniciales.
  final String value;
  final String? issuer;
  final bool retired;
  final String? retiredReason;
}

enum RequestStatus { pending, approved, rejected }

final class IdentifierRequest {
  const IdentifierRequest({
    required this.id,
    required this.type,
    required this.action,
    required this.newValue,
    required this.reason,
    this.status = RequestStatus.pending,
    this.resolution,
  });

  final String id;
  final IdentifierType type;
  final RequestAction action;
  final String newValue;
  final String reason;
  final RequestStatus status;
  final String? resolution;
}

/// Lo que captura el dueño.
final class IdentifierRequestDraft {
  const IdentifierRequestDraft({
    required this.type,
    required this.action,
    required this.newValue,
    required this.reason,
    this.issuer = '',
    this.evidenceIds = const [],
    this.noEvidenceReason = '',
  });

  final IdentifierType type;
  final RequestAction action;
  final String newValue;
  final String reason;
  final String issuer;
  final List<String> evidenceIds;
  final String noEvidenceReason;

  /// Cuerpo de `POST A/identifier-requests/`. El valor viaja como texto.
  Map<String, Object?> toJson() => {
    'tipo': type.code,
    'accion': action.code,
    'valor_nuevo': newValue.trim(),
    if (issuer.trim().isNotEmpty) 'emisor': issuer.trim(),
    'motivo': reason.trim(),
    if (evidenceIds.isNotEmpty) 'evidence_ids': evidenceIds,
    if (evidenceIds.isEmpty && noEvidenceReason.trim().isNotEmpty)
      'sin_evidencia_motivo': noEvidenceReason.trim(),
  };
}

/// Errores por campo; vacío si se puede enviar.
Map<String, String> validateRequest(IdentifierRequestDraft d) {
  final errors = <String, String>{};
  final value = d.newValue.trim();
  if (value.isEmpty) {
    errors['valor_nuevo'] = 'Escribe el número o código.';
  } else if (value.length > d.type.maxLength) {
    errors['valor_nuevo'] = 'Usa hasta ${d.type.maxLength} caracteres.';
  } else if (RegExp(r'[\u0000-\u001f]').hasMatch(value)) {
    errors['valor_nuevo'] = 'Quita los caracteres especiales.';
  }
  if (d.type.issuerRequired && d.issuer.trim().isEmpty) {
    errors['emisor'] = 'Indica quién lo emitió.';
  }
  if (d.reason.trim().isEmpty) {
    errors['motivo'] = 'Escribe el motivo.';
  }
  if (d.type.official &&
      d.evidenceIds.isEmpty &&
      d.noEvidenceReason.trim().isEmpty) {
    errors['sin_evidencia_motivo'] =
        'Adjunta evidencia o explica por qué no la tienes.';
  }
  return errors;
}

sealed class RequestResult {
  const RequestResult();
}

final class RequestCreated extends RequestResult {
  const RequestCreated(this.request);

  final IdentifierRequest request;
}

/// 409: el número ya pertenece a otro animal.
final class IdentifierOccupied extends RequestResult {
  const IdentifierOccupied();
}

final class RequestOffline extends RequestResult {
  const RequestOffline();
}

final class RequestForbidden extends RequestResult {
  const RequestForbidden();
}

final class IdentifiersSnapshot {
  const IdentifiersSnapshot(this.identifiers, this.requests);

  final List<AnimalIdentifier> identifiers;
  final List<IdentifierRequest> requests;
}

abstract interface class IdentifierService {
  Future<IdentifiersSnapshot?> load();

  Future<RequestResult> submit(IdentifierRequestDraft draft);
}
