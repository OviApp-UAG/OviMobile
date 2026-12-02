/// Configuración, avisos y confirmación de destetes (MOB-029; RF-11, 6.4).
///
/// - Referencia inicial de 75 días. Cambiarla pide motivo y aplica a crías
///   nuevas; a las existentes solo si se confirma después de ver la vista
///   previa. Un destete ya hecho nunca cambia.
/// - Se confirman las crías elegidas: fecha, peso conocido o motivo de no
///   tenerlo y corral destino opcional. Se puede destetar una parte del parto.
/// - Silenciar un aviso no registra un destete.
/// - El estado de la madre sale de los hechos de sus crías; si falta
///   información se muestra revisión.
library;

import '../../storage/operation_queue.dart';

const weaningCapturePermission = 'weaning.capture';
const weaningConfigurePermission = 'weaning.configure';
const initialReferenceDays = 75;

final class WeaningCandidate {
  const WeaningCandidate({
    required this.animalId,
    required this.folio,
    required this.version,
    required this.birth,
    this.alive = true,
    this.weaned = false,
    this.referenceDays = initialReferenceDays,
  });

  final String animalId;
  final String folio;
  final int version;
  final DateTime birth;
  final bool alive;
  final bool weaned;
  final int referenceDays;

  bool get nursing => alive && !weaned;

  DateTime get expectedDate => birth.add(Duration(days: referenceDays));
}

/// Fila de la vista previa: cómo cambiaría la fecha prevista de una cría.
final class PreviewRow {
  const PreviewRow(this.folio, this.before, this.after);

  final String folio;
  final DateTime before;
  final DateTime after;
}

/// Solo crías lactantes; las destetadas o muertas no cambian.
List<PreviewRow> previewReference(
  List<WeaningCandidate> calves,
  int newDays,
) => [
  for (final c in calves)
    if (c.nursing)
      PreviewRow(c.folio, c.expectedDate, c.birth.add(Duration(days: newDays))),
];

/// Lo que se captura de cada cría elegida.
final class WeaningChoice {
  const WeaningChoice({
    required this.animalId,
    required this.version,
    this.weightKg,
    this.noWeightReason,
    this.corralId,
  });

  final String animalId;
  final int version;
  final double? weightKg;
  final String? noWeightReason;
  final String? corralId;

  bool get complete =>
      weightKg != null ||
      (noWeightReason != null && noWeightReason!.trim().length >= 3);

  Map<String, Object?> toJson() => {
    'animal_id': animalId,
    'version': version,
    if (weightKg != null) 'peso_kg': double.parse(weightKg!.toStringAsFixed(2)),
    if (weightKg == null) 'sin_peso_motivo': noWeightReason!.trim(),
    'corral_id': corralId,
  };
}

/// Captura `WEANING_CREATE` para la cola; el `operation_id` lo pone la cola.
OperationCapture buildWeaningCapture({
  required String ranchId,
  required String deviceId,
  required String authorizationRef,
  required DateTime date,
  required String responsibleId,
  required List<WeaningChoice> choices,
}) {
  if (choices.isEmpty) {
    throw ArgumentError('Elige al menos una cría');
  }
  if (choices.any((c) => !c.complete)) {
    throw ArgumentError('Cada cría necesita peso o motivo de no tenerlo');
  }
  final day = formatDay(date);
  return OperationCapture(
    ranchId: ranchId,
    deviceId: deviceId,
    authorizationRef: authorizationRef,
    kind: 'WEANING_CREATE',
    effectiveDate: day,
    payload: {
      'fecha_efectiva': day,
      'responsable_id': responsibleId,
      'crias': [for (final c in choices) c.toJson()],
    },
  );
}

enum MotherCycle {
  nursing('Ciclo con crías lactantes'),
  endedByWeaning('Ciclo finalizado por destete'),
  noActiveReview('Sin crías activas / requiere revisión'),
  needsReview('Faltan datos / requiere revisión');

  const MotherCycle(this.label);
  final String label;
}

/// Estado de la madre según los hechos de sus crías.
MotherCycle motherCycle(List<WeaningCandidate> calves) {
  if (calves.isEmpty) return MotherCycle.needsReview;
  if (calves.any((c) => c.nursing)) return MotherCycle.nursing;
  if (calves.any((c) => c.alive && c.weaned)) {
    return MotherCycle.endedByWeaning;
  }
  return MotherCycle.noActiveReview;
}

enum AlertMoment {
  upcoming('Faltan pocos días'),
  today('Hoy es la fecha prevista'),
  overdue('Pendiente');

  const AlertMoment(this.label);
  final String label;
}

final class WeaningAlert {
  const WeaningAlert({
    required this.id,
    required this.folio,
    required this.expectedDate,
    required this.moment,
  });

  final String id;
  final String folio;
  final DateTime expectedDate;
  final AlertMoment moment;
}

String formatDay(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String shortDay(DateTime d) => '${d.day}/${d.month}/${d.year}';
