typedef EvaluationScope = ({String accountId, String ranchId, String animalId});

typedef EvaluationProfessional = ({String id, String name});

typedef ScopedEvaluationProfessional = ({
  String accountId,
  String ranchId,
  EvaluationProfessional professional,
});

Iterable<EvaluationProfessional> professionalsForScope(
  EvaluationScope scope,
  Iterable<ScopedEvaluationProfessional> professionals,
) => professionals
    .where(
      (entry) =>
          entry.accountId == scope.accountId && entry.ranchId == scope.ranchId,
    )
    .map((entry) => entry.professional);

enum EvaluationResult {
  notEvaluated('NOT_EVALUATED', 'No evaluada'),
  fit('FIT', 'Apta'),
  unfit('UNFIT', 'No apta'),
  reevaluationRequired('REEVALUATION_REQUIRED', 'Requiere reevaluación');

  const EvaluationResult(this.code, this.label);
  final String code;
  final String label;
}

enum EvaluationField {
  date,
  time,
  professional,
  result,
  protocol,
  observations,
}

/// Values from the local form. This model has no connection to API-036.
final class EvaluationForm {
  const EvaluationForm({
    required this.date,
    this.time = '',
    this.professionalId,
    this.result,
    required this.protocol,
    required this.observations,
  });

  final String date;
  final String time;
  final String? professionalId;
  final EvaluationResult? result;
  final String protocol;
  final String observations;

  String? get effectiveTime => time.trim().isEmpty ? null : time.trim();

  static final _dateFormat = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');
  static final _timeFormat = RegExp(
    r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:Z|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])$',
  );

  static bool _validDate(String value) {
    if (!_dateFormat.hasMatch(value)) return false;
    final parts = value.split('-').map(int.parse).toList();
    final parsed = DateTime.utc(parts[0], parts[1], parts[2]);
    return parts[0] > 0 &&
        parsed.year == parts[0] &&
        parsed.month == parts[1] &&
        parsed.day == parts[2];
  }

  static String? dateError(String date, String? ranchToday) {
    final value = date.trim();
    if (!_validDate(value)) {
      return 'Ingresa una fecha válida con formato AAAA-MM-DD.';
    }
    if (ranchToday == null || !_validDate(ranchToday)) {
      return 'No se pudo determinar el día actual del rancho.';
    }
    // Calendar labels are validated, zero-padded ISO dates, not instants.
    return value.compareTo(ranchToday) > 0
        ? 'La fecha de una evaluación realizada no puede ser futura.'
        : null;
  }

  Map<EvaluationField, String> validate(
    EvaluationScope scope,
    Iterable<ScopedEvaluationProfessional> professionals, {
    required String? ranchToday,
  }) => {
    EvaluationField.date: ?dateError(date, ranchToday),
    if (effectiveTime case final value? when !_timeFormat.hasMatch(value))
      EvaluationField.time: 'Ingresa HH:MM:SS con Z o desplazamiento ±HH:MM.',
    if (!professionalsForScope(
      scope,
      professionals,
    ).any((professional) => professional.id == professionalId))
      EvaluationField.professional: 'Selecciona un profesional del ámbito.',
    if (result == null)
      EvaluationField.result: 'Selecciona el resultado profesional.',
    if (protocol.trim().isEmpty || protocol.trim().runes.length > 1000)
      EvaluationField.protocol:
          'Ingresa una referencia de 1 a 1000 caracteres.',
    if (observations.trim().isEmpty || observations.trim().runes.length > 1000)
      EvaluationField.observations:
          'Ingresa observaciones de 1 a 1000 caracteres.',
  };
}

final class ExampleEvaluation {
  const ExampleEvaluation({
    required this.scope,
    required this.date,
    this.time,
    required this.professional,
    required this.result,
    required this.protocol,
    required this.observations,
  });

  final EvaluationScope scope;
  final String date;
  final String? time;
  final EvaluationProfessional professional;
  final EvaluationResult result;
  final String protocol;
  final String observations;
}
