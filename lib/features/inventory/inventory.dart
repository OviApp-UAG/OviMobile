/// Inventario por corte, filtros y listas reconciliables (MOB-034; RF-16, 8.1).
///
/// - Cada conteo sale de su lista: el número que se ve es el largo de la
///   lista que lo respalda.
/// - Los filtros son de igualdad y un valor por dimensión, como el contrato
///   de `GET R/animals/` (`sexo`, `etapa`, `condicion`, `corral_id`,
///   `estado_registro`).
/// - Vivos al corte, provisionales, posibles duplicados, salidos, extraviados
///   y muertos se muestran por separado; un posible duplicado no suma y un
///   extraviado no es muerto.
/// - Una copia sin conexión muestra su fecha y calidad y no se presenta como
///   inventario actualizado.
library;

enum InventoryGroup {
  alive('Vivos al corte'),
  provisional('De ellos, provisionales'),
  transferPending('De ellos, con transferencia pendiente'),
  possibleDuplicate('Posibles duplicados (no suman)'),
  exited('Salidos'),
  lost('Extraviados'),
  dead('Muertos');

  const InventoryGroup(this.label);
  final String label;

  /// Grupos que forman parte de los vivos; se listan como subconjunto.
  bool get isSubsetOfAlive =>
      this == InventoryGroup.provisional ||
      this == InventoryGroup.transferPending;
}

final class InventoryAnimal {
  const InventoryAnimal({required this.id, required this.folio, this.note});

  final String id;
  final String folio;

  /// Por ejemplo «Pendiente de evidencia» o «Venta externa 12/11».
  final String? note;
}

/// Filtros de igualdad; `null` es «Todos».
final class InventoryFilters {
  const InventoryFilters({
    this.sex,
    this.stage,
    this.condition,
    this.corralId,
    this.recordStatus,
  });

  final String? sex;
  final String? stage;
  final String? condition;
  final String? corralId;
  final String? recordStatus;

  InventoryFilters copyWith({
    String? Function()? sex,
    String? Function()? stage,
    String? Function()? condition,
    String? Function()? corralId,
    String? Function()? recordStatus,
  }) => InventoryFilters(
    sex: sex == null ? this.sex : sex(),
    stage: stage == null ? this.stage : stage(),
    condition: condition == null ? this.condition : condition(),
    corralId: corralId == null ? this.corralId : corralId(),
    recordStatus: recordStatus == null ? this.recordStatus : recordStatus(),
  );

  /// Parámetros de consulta, junto con `fecha_corte`.
  Map<String, String> toQuery(DateTime cut) => {
    'fecha_corte': formatDay(cut),
    'sexo': ?sex,
    'etapa': ?stage,
    'condicion': ?condition,
    'corral_id': ?corralId,
    'estado_registro': ?recordStatus,
  };
}

enum InventorySource { online, offlineCopy }

final class InventorySnapshot {
  const InventorySnapshot({
    required this.cut,
    required this.source,
    required this.groups,
    this.copiedAt,
    this.complete = true,
  });

  final DateTime cut;
  final InventorySource source;
  final Map<InventoryGroup, List<InventoryAnimal>> groups;

  /// Cuándo se descargó la copia sin conexión.
  final DateTime? copiedAt;

  /// `false` si la copia solo trae una parte del rancho.
  final bool complete;

  List<InventoryAnimal> listOf(InventoryGroup group) =>
      groups[group] ?? const [];

  int countOf(InventoryGroup group) => listOf(group).length;

  bool get isOfflineCopy => source == InventorySource.offlineCopy;
}

String formatDay(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

const sexOptions = [('FEMALE', 'Hembra'), ('MALE', 'Macho')];
const stageOptions = [
  ('SUCKLING', 'Lactante'),
  ('REARING', 'Recría'),
  ('YOUNG', 'Joven'),
  ('ADULT', 'Adulto'),
  ('OLDER', 'Mayor'),
];
const conditionOptions = [
  ('NO_DIAGNOSIS', 'Sin diagnóstico'),
  ('EXPOSED', 'Expuesta'),
  ('CONFIRMED', 'Gestación confirmada'),
  ('ENDED_BY_BIRTH', 'Finalizada por parto'),
  ('ENDED_BY_LOSS', 'Finalizada por pérdida'),
];
const recordStatusOptions = [
  ('COMPLETE', 'Completa'),
  ('PROVISIONAL', 'Provisional'),
  ('EVIDENCE_PENDING', 'Pendiente de evidencia'),
  ('UNDER_REVIEW', 'En revisión'),
];
