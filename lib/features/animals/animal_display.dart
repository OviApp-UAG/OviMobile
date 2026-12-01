/// Textos y piezas visuales comunes de la lista, la ficha y el alta de
/// animales. Nunca muestran identificadores internos (UUID).
library;

import 'package:material_ui/material_ui.dart';

import 'animal_fields.dart';
import 'animal_models.dart';

const List<String> _monthNames = [
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre',
];

/// Fecha en español de México, por ejemplo «15 de marzo de 2026». No cambia
/// de día por zona horaria: es una fecha de calendario.
String formatCalendarDate(CalendarDate date) =>
    '${date.day} de ${_monthNames[date.month - 1]} de ${date.year}';

/// Fecha local de un instante del servidor.
String formatInstantDate(DateTime instant) =>
    formatCalendarDate(CalendarDate.fromDateTime(instant.toLocal()));

/// «2 años y 3 meses», «1 año», «5 meses» o «menos de un mes».
String yearsMonthsText(int years, int months) {
  final y = years == 1 ? '1 año' : '$years años';
  final m = months == 1 ? '1 mes' : '$months meses';
  if (years == 0 && months == 0) return 'menos de un mes';
  if (years == 0) return m;
  if (months == 0) return y;
  return '$y y $m';
}

/// Descripción de la edad con su precisión (RF-15). Con nacimiento exacto,
/// la fecha y la edad calculada a [today]. Con estimación, la edad
/// aproximada, su fecha y la edad aproximada a hoy. Nunca deriva una fecha
/// de nacimiento de una estimación.
List<String> describeAge(AnimalRecord animal, CalendarDate today) {
  final birth = animal.birthDate;
  if (birth != null) {
    final age = elapsedYearsMonths(birth, today);
    return [
      'Nacimiento: ${formatCalendarDate(birth)} (fecha exacta).',
      if (age != null) 'Edad: ${yearsMonthsText(age.years, age.months)}.',
    ];
  }
  final estimate = animal.estimatedAge;
  if (estimate != null) {
    final elapsed = elapsedYearsMonths(estimate.estimatedOn, today);
    final lines = [
      'Edad aproximada: ${yearsMonthsText(estimate.years, estimate.months)}, '
          'estimada el ${formatCalendarDate(estimate.estimatedOn)}.',
      'No se conoce la fecha de nacimiento exacta.',
    ];
    if (elapsed != null) {
      final total =
          estimate.years * 12 +
          estimate.months +
          elapsed.years * 12 +
          elapsed.months;
      lines.add(
        'Edad aproximada hoy: ${yearsMonthsText(total ~/ 12, total % 12)}.',
      );
    }
    return lines;
  }
  if (animal.birthInfoWithheld) {
    // Campos omitidos por permiso: no se afirma que falten.
    return [birthInfoWithheldText];
  }
  return ['Nacimiento sin registrar: no hay fecha ni edad aproximada.'];
}

/// Fotografía: lo que pasa con ella mientras la aplicación no puede enviar
/// fotos. No promete una función que todavía no existe.
const String animalPhotoLaterText =
    'La fotografía se adjuntará a esta misma ficha cuando la aplicación '
    'pueda enviar fotos; no tendrás que registrar el animal otra vez.';

/// Texto de la edad cuando el servidor omitió los datos de nacimiento por
/// permiso.
const String birthInfoWithheldText =
    'Nacimiento y edad: no disponibles con los permisos de tu perfil.';

/// Texto de la etapa cuando el servidor la omitió por permiso.
const String stageWithheldText =
    'Etapa: no disponible con los permisos de tu perfil.';

/// Icono y texto de una calidad de registro. Un código que esta versión no
/// reconoce se muestra como tal, nunca como un estado conocido.
({IconData icon, String label}) qualityAppearance(String code) =>
    switch (RecordQuality.fromCode(code)) {
      RecordQuality.complete => (
        icon: Icons.check_circle_outline,
        label: RecordQuality.complete.label,
      ),
      RecordQuality.provisional => (
        icon: Icons.edit_note,
        label: RecordQuality.provisional.label,
      ),
      RecordQuality.evidencePending => (
        icon: Icons.no_photography_outlined,
        label: RecordQuality.evidencePending.label,
      ),
      RecordQuality.underReview => (
        icon: Icons.hourglass_empty,
        label: RecordQuality.underReview.label,
      ),
      RecordQuality.annulled => (
        icon: Icons.block,
        label: RecordQuality.annulled.label,
      ),
      null => (
        icon: Icons.help_outline,
        label: 'Calidad no reconocida ($code)',
      ),
    };

/// Texto de un código de estado que puede no reconocerse.
String describeStatusCode(String? label, String code) =>
    label ?? 'Estado no reconocido ($code)';

/// Calidad del registro con icono y texto, nunca solo color.
class RecordQualityLabel extends StatelessWidget {
  const RecordQualityLabel({super.key, required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final appearance = qualityAppearance(code);
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(appearance.icon, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Registro: ${appearance.label}',
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

/// Texto de un progenitor para la ficha. «Desconocido» es distinto de un
/// externo registrado (REGLAS 5.2, A-28). Nunca muestra identidades.
String describeParent(ParentReference parent, {required bool female}) {
  final certainty = 'certeza ${parent.certainty.label.toLowerCase()}';
  return switch (parent.type) {
    ParentType.unknown =>
      '${female ? 'Desconocida' : 'Desconocido'}. Motivo: ${parent.reason}',
    ParentType.internal => 'Animal registrado en OviApp ($certainty).',
    ParentType.external => 'Externo, con referencia registrada ($certainty).',
    ParentType.presumed => 'Presunto ($certainty).',
  };
}
