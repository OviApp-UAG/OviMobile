/// Muertes, otras bajas y anulación (MOB-036; RF-17, reglas 7.2–7.3).
///
/// - La muerte exige fecha y responsable; la causa puede quedar «Pendiente»
///   y no lleva foto. Si se sabe la hora se guarda con esa precisión.
/// - Corregir o anular sigue la afiliación: en un rancho afiliado se pide a la
///   asociación; en uno independiente la hace quien tiene permiso de
///   corrección. Una muerte ya anulada no se vuelve a anular.
/// - Venta externa, donación, sacrificio y extravío registran el hecho, piden
///   reconocer los avisos sanitarios y no se presentan como certificado.
///   Un extravío no cuenta como muerte.
library;

import '../../storage/operation_queue.dart';

const deathCapturePermission = 'animals.edit';
const correctionReviewPermission = 'corrections.review';
const correctionRequestPermission = 'corrections.request';
const movementPermission = 'movements.confirm';

final class DeathDraft {
  const DeathDraft({
    required this.animalId,
    required this.date,
    required this.responsibleId,
    this.time,
    this.cause,
  });

  final String animalId;
  final DateTime date;

  /// Hora conocida (minutos desde medianoche), si existe.
  final int? time;
  final String responsibleId;

  /// `null` deja la causa «Pendiente».
  final String? cause;
}

/// Captura `DEATH_CREATE`; el `operation_id` lo pone la cola.
OperationCapture buildDeathCapture(
  DeathDraft draft, {
  required String ranchId,
  required String deviceId,
  required String authorizationRef,
}) {
  final day = formatDay(draft.date);
  final cause = draft.cause?.trim();
  return OperationCapture(
    ranchId: ranchId,
    deviceId: deviceId,
    authorizationRef: authorizationRef,
    kind: 'DEATH_CREATE',
    resourceId: draft.animalId,
    effectiveDate: day,
    payload: {
      'fecha_efectiva': day,
      'precision': draft.time == null ? 'FECHA' : 'HORA',
      if (draft.time != null) 'hora': formatTime(draft.time!),
      'responsable_id': draft.responsibleId,
      'causa': (cause == null || cause.isEmpty) ? null : cause,
    },
  );
}

/// Muerte ya registrada, como la devuelve `GET A/deaths/`.
final class DeathRecord {
  const DeathRecord({
    required this.id,
    required this.date,
    required this.version,
    this.cause,
    this.annulled = false,
    this.annulmentPending = false,
  });

  final String id;
  final DateTime date;
  final int version;
  final String? cause;
  final bool annulled;

  /// Ya hay una solicitud de anulación en espera de la asociación.
  final bool annulmentPending;

  String get causeText => cause ?? 'Pendiente';
}

enum AnnulmentRoute {
  /// Rancho independiente con permiso: anula directo con motivo.
  direct,

  /// Rancho afiliado: se pide a la asociación.
  requestToAssociation,

  /// Ya anulada o con solicitud en espera: no hay botón.
  alreadyHandled,

  /// Sin permiso.
  none,
}

AnnulmentRoute annulmentRoute(
  DeathRecord death, {
  required bool affiliated,
  required Set<String> permissions,
}) {
  if (death.annulled || death.annulmentPending) {
    return AnnulmentRoute.alreadyHandled;
  }
  if (affiliated) {
    return permissions.contains(correctionRequestPermission)
        ? AnnulmentRoute.requestToAssociation
        : AnnulmentRoute.none;
  }
  return permissions.contains(correctionReviewPermission)
      ? AnnulmentRoute.direct
      : AnnulmentRoute.none;
}

enum ExitType {
  externalSale('EXTERNAL_SALE', 'Venta externa'),
  donation('DONATION', 'Donación'),
  slaughter('SLAUGHTER', 'Sacrificio'),
  lost('LOST', 'Extravío');

  const ExitType(this.code, this.label);
  final String code;
  final String label;

  bool get hasRecipient => this == externalSale || this == donation;
}

enum LostStatus {
  reported('Reportado'),
  recovered('Recuperado'),
  closed('Cierre');

  const LostStatus(this.label);
  final String label;
}

final class ExitDraft {
  const ExitDraft({
    required this.animalId,
    required this.animalVersion,
    required this.type,
    required this.date,
    required this.reason,
    required this.responsibleId,
    this.recipient,
    this.destination,
    this.acknowledgedAlerts = const [],
  });

  final String animalId;
  final int animalVersion;
  final ExitType type;
  final DateTime date;
  final String reason;
  final String responsibleId;

  /// Destinatario externo sin cuenta (venta o donación).
  final String? recipient;

  /// Destino del sacrificio, si se conoce.
  final String? destination;
  final List<String> acknowledgedAlerts;

  Map<String, Object?> toJson() => {
    'tipo': type.code,
    'animal_ids': [animalId],
    'versiones_origen': [animalVersion],
    'fecha_efectiva': formatDay(date),
    'motivo': reason,
    'responsable_id': responsibleId,
    if (recipient != null) 'destinatario_externo': recipient,
    if (destination != null) 'destino': destination,
    if (acknowledgedAlerts.isNotEmpty)
      'alertas_reconocidas': acknowledgedAlerts,
  };
}

String formatDay(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String formatTime(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
    '${(minutes % 60).toString().padLeft(2, '0')}';

String shortDay(DateTime d) => '${d.day}/${d.month}/${d.year}';
