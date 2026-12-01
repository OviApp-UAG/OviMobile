/// Reglas de pesos e hitos (reglas de negocio 5.1 y 5.3; RF-15).
///
/// - Peso en kg con hasta 2 decimales, de 0.01 a 9,999.99 (límite técnico,
///   no rango normal ovino).
/// - Hitos de 60, 120 y 150 días: la medición más cercana dentro de ±7 días
///   (60) o ±15 días (120/150). Empate: menor distancia y luego la más temprana.
/// - No se interpola ni se inventa un peso que no se tomó.
library;

const double minWeightKg = 0.01;
const double maxWeightKg = 9999.99;

/// Resultado de interpretar el texto del peso.
sealed class WeightInput {
  const WeightInput();
}

final class ValidWeight extends WeightInput {
  const ValidWeight(this.kg);

  final double kg;
}

final class InvalidWeight extends WeightInput {
  const InvalidWeight(this.message);

  final String message;
}

final _weightPattern = RegExp(r'^\d{1,4}([.,]\d{1,2})?$');

/// Acepta «41», «41.5» o «41,55». Rechaza más de 2 decimales, cero y negativos.
WeightInput parseWeightKg(String text) {
  final clean = text.trim();
  if (clean.isEmpty) return const InvalidWeight('Escribe el peso en kg.');
  if (!_weightPattern.hasMatch(clean)) {
    return const InvalidWeight(
      'Usa solo números, con hasta 2 decimales. Ejemplo: 41.50',
    );
  }
  final kg = double.parse(clean.replaceAll(',', '.'));
  if (kg < minWeightKg || kg > maxWeightKg) {
    return const InvalidWeight('El peso debe estar entre 0.01 y 9,999.99 kg.');
  }
  return ValidWeight(kg);
}

enum WeightMilestone {
  birth('NACIMIENTO', 'Nacimiento', null, null),
  weaning('DESTETE', 'Destete', null, null),
  day60('DIA_60', '60 días', 60, 7),
  day120('DIA_120', '120 días', 120, 15),
  day150('DIA_150', '150 días', 150, 15),
  current('ACTUAL', 'Peso actual', null, null);

  const WeightMilestone(this.code, this.label, this.days, this.windowDays);

  final String code;
  final String label;

  /// Días de edad del hito; `null` si el hito no se calcula por ventana.
  final int? days;
  final int? windowDays;

  bool get usesWindow => days != null;
}

/// Medición registrada. Conserva su fecha real.
final class WeightRecord {
  const WeightRecord({
    required this.id,
    required this.date,
    required this.kg,
    required this.responsibleName,
    this.milestone,
    this.version = 1,
    this.previous = const [],
    this.pendingOnDevice = false,
  });

  final String id;
  final DateTime date;
  final double kg;
  final String responsibleName;
  final WeightMilestone? milestone;
  final int version;

  /// Valores anteriores conservados por correcciones, del más antiguo al más reciente.
  final List<WeightRecord> previous;

  /// Guardado en el teléfono y aún no confirmado por el servidor.
  final bool pendingOnDevice;
}

sealed class MilestoneSelection {
  const MilestoneSelection(this.milestone);

  final WeightMilestone milestone;
}

/// Se eligió una medición real; [distanceDays] es la distancia al hito.
final class MilestoneFound extends MilestoneSelection {
  const MilestoneFound(
    super.milestone,
    this.record,
    this.targetDate,
    this.distanceDays,
  );

  final WeightRecord record;
  final DateTime? targetDate;
  final int distanceDays;
}

/// No hay medición elegible; no se inventa un valor.
final class MilestoneMissing extends MilestoneSelection {
  const MilestoneMissing(super.milestone, this.targetDate);

  final DateTime? targetDate;
}

/// Sin fecha de nacimiento exacta no se mide la distancia a un hito por días.
final class MilestoneNeedsBirthDate extends MilestoneSelection {
  const MilestoneNeedsBirthDate(super.milestone);
}

DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);

int daysBetween(DateTime a, DateTime b) => _day(b).difference(_day(a)).inDays;

/// Elige la medición representativa de [milestone].
///
/// Nacimiento y destete usan la medición marcada con ese hito. Los hitos por
/// días necesitan [birthDate] exacta.
MilestoneSelection selectMilestone(
  List<WeightRecord> records,
  WeightMilestone milestone, {
  DateTime? birthDate,
}) {
  if (!milestone.usesWindow) {
    final marked = records.where((r) => r.milestone == milestone).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    if (milestone == WeightMilestone.current) {
      final all = [...records]..sort((a, b) => b.date.compareTo(a.date));
      return all.isEmpty
          ? MilestoneMissing(milestone, null)
          : MilestoneFound(milestone, all.first, null, 0);
    }
    return marked.isEmpty
        ? MilestoneMissing(milestone, null)
        : MilestoneFound(milestone, marked.first, null, 0);
  }

  if (birthDate == null) return MilestoneNeedsBirthDate(milestone);

  final target = _day(birthDate).add(Duration(days: milestone.days!));
  final candidates = [
    for (final r in records)
      if (daysBetween(target, r.date).abs() <= milestone.windowDays!) r,
  ];
  if (candidates.isEmpty) return MilestoneMissing(milestone, target);

  candidates.sort((a, b) {
    final byDistance = daysBetween(
      target,
      a.date,
    ).abs().compareTo(daysBetween(target, b.date).abs());
    return byDistance != 0 ? byDistance : a.date.compareTo(b.date);
  });
  final best = candidates.first;
  return MilestoneFound(
    milestone,
    best,
    target,
    daysBetween(target, best.date).abs(),
  );
}

/// Texto de 2 decimales fijos para mostrar un peso.
String formatKg(double kg) => '${kg.toStringAsFixed(2)} kg';

String formatDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
