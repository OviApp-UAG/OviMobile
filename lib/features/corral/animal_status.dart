/// Dimensiones de estado y corral actual (MOB-030; reglas 5.3, RF-08).
///
/// - Etapa, sanidad, reproducción, lactancia, inventario y ubicación se
///   muestran por separado; ninguna se deduce de otra.
/// - Una edad estimada muestra la etapa como estimada. La etapa es una
///   agrupación administrativa, no un diagnóstico.
/// - Faltar un destete histórico en un comprado no se presenta como lactancia:
///   queda «Por confirmar».
/// - Solo se guarda el corral actual; no se promete un historial de cambios
///   de corral.
library;

/// Permiso de ubicación según el contrato (`animals.edit`).
const corralPermission = 'animals.edit';

enum InventoryState {
  active('Activo'),
  transferPending('Transferencia pendiente'),
  exited('Salido'),
  lost('Extravío reportado'),
  dead('Muerto'),
  slaughtered('Sacrificado'),
  annulled('Alta anulada'),
  unknown('Sin detalle disponible');

  const InventoryState(this.label);
  final String label;
}

enum Stage {
  nursing('Lactante'),
  rearing('Recría'),
  young('Joven'),
  adult('Adulto'),
  senior('Mayor');

  const Stage(this.label);
  final String label;
}

enum HealthState {
  noAlert('Sin alerta registrada'),
  inTreatment('En tratamiento'),
  isolated('Aislado'),
  reintegrated('Reintegrado'),
  unknown('Sin detalle disponible');

  const HealthState(this.label);
  final String label;
}

enum Gestation {
  none('Sin diagnóstico'),
  exposed('Expuesta / empadre registrado'),
  confirmed('Gestación confirmada'),
  endedBirth('Gestación finalizada por parto'),
  endedLoss('Gestación finalizada por pérdida documentada');

  const Gestation(this.label);
  final String label;
}

enum Aptitude {
  notEvaluated('No evaluada'),
  fit('Apta'),
  unfit('No apta'),
  reevaluate('Requiere reevaluación'),
  unknown('Sin detalle disponible');

  const Aptitude(this.label);
  final String label;
}

enum Lactation {
  withNursing('Ciclo con crías lactantes'),
  endedByWeaning('Ciclo finalizado por destete'),
  noActiveReview('Sin crías activas / requiere revisión'),
  toConfirm('Por confirmar'),
  noCycle('Sin ciclo de lactancia');

  const Lactation(this.label);
  final String label;
}

/// Lo que la API manda en la ficha; cada campo es una dimensión aparte.
final class AnimalDimensions {
  const AnimalDimensions({
    required this.inventory,
    required this.stage,
    required this.stageEstimated,
    required this.health,
    this.gestation,
    this.aptitude = Aptitude.notEvaluated,
    this.lactation,
    this.corralId,
    this.corralName,
  });

  final InventoryState inventory;

  /// `null` si no hay edad conocida ni estimada.
  final Stage? stage;
  final bool stageEstimated;
  final HealthState health;

  /// Solo hembras.
  final Gestation? gestation;
  final Aptitude aptitude;

  /// Solo madres o compradas sin datos.
  final Lactation? lactation;
  final String? corralId;
  final String? corralName;

  String get stageText {
    if (stage == null) return 'Sin edad registrada';
    return stageEstimated ? '${stage!.label} (estimada)' : stage!.label;
  }

  String get locationText => corralName ?? 'Sin corral asignado';
}

final class CorralOption {
  const CorralOption({
    required this.id,
    required this.name,
    this.active = true,
  });

  final String id;
  final String name;
  final bool active;
}

/// Asignación que se envía a `POST A/corral-assignments/` (en línea).
final class CorralAssignment {
  const CorralAssignment({
    required this.animalId,
    required this.corralId,
    required this.date,
    required this.responsibleId,
  });

  final String animalId;

  /// `null` deja al animal «Sin corral asignado».
  final String? corralId;
  final DateTime date;
  final String responsibleId;

  Map<String, Object?> toJson() => {
    'corral_id': corralId,
    'fecha_efectiva': _day(date),
    'responsable_id': responsibleId,
  };
}

String _day(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
