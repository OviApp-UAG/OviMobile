import 'dart:math';

import '../../session/ranch_day.dart';

typedef BirthScope = ({String accountId, String ranchId});

typedef BirthMother = ({BirthScope scope, String id, String label});

enum PaternityType { internal, presumed, unknown }

enum PaternityCertainty {
  declared('Declarada'),
  documented('Documentada'),
  geneticallyVerified('Verificada genéticamente');

  const PaternityCertainty(this.label);

  final String label;
}

typedef BirthPregnancy = ({
  BirthScope scope,
  String id,
  String motherId,
  String label,
  String? fatherId,
  String? fatherLabel,
  PaternityCertainty? certainty,
});

enum BirthCondition { live, stillborn }

enum FolioKind { ordinary, auxiliary }

enum OffspringSex { male, female, undetermined }

final class OffspringDraft {
  OffspringDraft(
    this.clientRef,
    BirthPregnancy? pregnancy, {
    bool presumed = false,
  }) {
    suggestFather(pregnancy, presumed: presumed);
  }

  final String clientRef;
  String _folio = '';
  FolioKind _folioKind = FolioKind.ordinary;
  String? _confirmedAuxiliary;
  BirthCondition? _condition;

  String get folio => _folio;
  FolioKind get folioKind => _folioKind;
  BirthCondition? get condition => _condition;

  set condition(BirthCondition? value) {
    if (_condition != value) _confirmedAuxiliary = null;
    _condition = value;
  }

  set folio(String value) {
    _folio = value;
    if (_confirmedAuxiliary != normalizedFolio) _confirmedAuxiliary = null;
  }

  bool get auxiliaryConfirmed =>
      _folioKind == FolioKind.auxiliary &&
      _confirmedAuxiliary == normalizedFolio;

  void proposeAuxiliaryFolio() {
    if (condition != BirthCondition.stillborn || trimmedFolio.isNotEmpty) {
      return;
    }
    _folioKind = FolioKind.auxiliary;
    folio = 'AUX-${clientRef.replaceAll('-', '').substring(0, 16)}';
  }

  void confirmAuxiliaryFolio(bool confirmed) {
    if (_folioKind != FolioKind.auxiliary ||
        condition != BirthCondition.stillborn ||
        trimmedFolio.isEmpty) {
      return;
    }
    _confirmedAuxiliary = confirmed ? normalizedFolio : null;
  }

  void useOrdinaryFolio() {
    if (_folioKind != FolioKind.auxiliary) return;
    folio = '';
    _folioKind = FolioKind.ordinary;
  }

  OffspringSex? sex;
  String? breed;
  String? color;
  String weight = '';
  String missingWeightReason = '';
  String undeterminedSexReason = '';
  late PaternityType paternity;
  String unknownReason = '';

  void suggestFather(BirthPregnancy? pregnancy, {bool presumed = false}) {
    paternity = switch ((pregnancy?.fatherId, presumed)) {
      (null, _) => PaternityType.unknown,
      (_, true) => PaternityType.presumed,
      _ => PaternityType.internal,
    };
    unknownReason = '';
  }

  String get trimmedFolio => folio.trim();
  String get normalizedFolio => trimmedFolio.toUpperCase();
  double? get weightKg => double.tryParse(weight.trim().replaceAll(',', '.'));

  List<String> get missing => [
    if (weight.trim().isEmpty) 'Peso al nacimiento',
    if (sex == OffspringSex.undetermined) 'Sexo',
    if (paternity != PaternityType.internal) 'Filiación paterna',
    'Evidencia del parto',
  ];
}

final class BirthDraft {
  /// Memory and rendering budget of the local demonstration only.
  static const previewLimit = 100;
  static const previewLimitMessage =
      'Esta demostración admite hasta $previewLimit fichas.';

  BirthDraft({
    required this.scope,
    required this.responsibleId,
    this.suggestionIsPresumed = false,
    String Function()? newReference,
  }) : _newReference = newReference ?? _uuid;

  static String newDraftId() => _uuid();

  /// Internal SQLite snapshot. It contains no server reservation or operation.
  Map<String, Object?> snapshot() => {
    'schema': 1,
    'mother': mother?.id,
    'pregnancy': pregnancy?.id,
    'suggestedFather': pregnancy?.fatherId,
    'certainty': pregnancy?.certainty?.name,
    'date': date,
    'time': time,
    'historicalReason': historicalReason,
    'noPregnancyReason': noPregnancyReason,
    'extraConfirmed': extraConfirmed,
    'extraReason': extraReason,
    'issued': _issued.toList(),
    'offspring': [
      for (final child in _offspring)
        {
          'ref': child.clientRef,
          'folio': child.folio,
          'folioKind': child.folioKind.name,
          'auxiliaryConfirmed': child.auxiliaryConfirmed,
          'condition': child.condition?.name,
          'sex': child.sex?.name,
          'breed': child.breed,
          'color': child.color,
          'weight': child.weight,
          'missingWeightReason': child.missingWeightReason,
          'undeterminedSexReason': child.undeterminedSexReason,
          'paternity': child.paternity.name,
          'unknownReason': child.unknownReason,
        },
    ],
  };

  factory BirthDraft.restore({
    required BirthScope scope,
    required Map<String, Object?> data,
    required List<BirthMother> mothers,
    required List<BirthPregnancy> pregnancies,
    bool suggestionIsPresumed = false,
  }) {
    if (data['schema'] != 1) throw const FormatException('Versión de borrador');
    final motherId = data['mother'] as String?;
    final pregnancyId = data['pregnancy'] as String?;
    final mother = mothers
        .where((item) => item.scope == scope && item.id == motherId)
        .firstOrNull;
    final pregnancy = pregnancies
        .where(
          (item) => item.id == pregnancyId && allowsPregnancy(mother, item),
        )
        .firstOrNull;
    if ((motherId != null && mother == null) ||
        (pregnancyId != null && pregnancy == null)) {
      throw const FormatException('Origen del borrador no disponible');
    }
    if (data['suggestedFather'] != pregnancy?.fatherId ||
        data['certainty'] != pregnancy?.certainty?.name) {
      throw const FormatException('Cambió la filiación sugerida de origen');
    }
    final draft =
        BirthDraft(
            scope: scope,
            responsibleId: scope.accountId,
            suggestionIsPresumed: suggestionIsPresumed,
          )
          ..changeOrigin(mother, pregnancy)
          ..date = data['date'] as String
          ..time = data['time'] as String
          ..historicalReason = data['historicalReason'] as String
          ..noPregnancyReason = data['noPregnancyReason'] as String
          ..extraConfirmed = data['extraConfirmed'] as bool
          ..extraReason = data['extraReason'] as String;
    for (final ref in (data['issued'] as List).cast<String>()) {
      if (!_uuidPattern.hasMatch(ref) || !draft._issued.add(ref)) {
        throw const FormatException('Referencia de borrador inválida');
      }
    }
    final children = data['offspring'] as List;
    if (children.length > previewLimit) {
      throw const FormatException('Demasiadas fichas');
    }
    final restored = <String>{};
    for (final entry in children.cast<Map<String, Object?>>()) {
      final ref = entry['ref'] as String;
      if (!draft._issued.contains(ref) || !restored.add(ref)) {
        throw const FormatException('Referencia de ficha inválida');
      }
      final child = OffspringDraft(ref, pregnancy)
        .._folioKind = FolioKind.values.byName(entry['folioKind'] as String)
        ..folio = entry['folio'] as String
        ..condition = _enumValue(BirthCondition.values, entry['condition'])
        ..sex = _enumValue(OffspringSex.values, entry['sex'])
        ..breed = entry['breed'] as String?
        ..color = entry['color'] as String?
        ..weight = entry['weight'] as String
        ..missingWeightReason = entry['missingWeightReason'] as String
        ..undeterminedSexReason = entry['undeterminedSexReason'] as String
        ..confirmAuxiliaryFolio(entry['auxiliaryConfirmed'] as bool)
        ..paternity = PaternityType.values.byName(entry['paternity'] as String)
        ..unknownReason = entry['unknownReason'] as String;
      if (pregnancy?.fatherId == null &&
          child.paternity != PaternityType.unknown) {
        throw const FormatException('La ficha no tiene padre de origen');
      }
      if (suggestionIsPresumed && child.paternity == PaternityType.internal) {
        throw const FormatException('La filiación sugerida es presunta');
      }
      draft._offspring.add(child);
    }
    return draft;
  }

  static T? _enumValue<T extends Enum>(List<T> values, Object? name) =>
      name == null ? null : values.byName(name as String);

  final BirthScope scope;
  final String responsibleId;
  final bool suggestionIsPresumed;
  final String Function() _newReference;
  final _issued = <String>{};
  final _offspring = <OffspringDraft>[];

  BirthMother? mother;
  BirthPregnancy? pregnancy;
  String date = '';
  String time = '';
  String historicalReason = '';
  String noPregnancyReason = '';
  bool extraConfirmed = false;
  String extraReason = '';

  List<OffspringDraft> get offspring => List.unmodifiable(_offspring);
  int get total => _offspring.length;
  int get live =>
      _offspring.where((c) => c.condition == BirthCondition.live).length;
  int get stillborn =>
      _offspring.where((c) => c.condition == BirthCondition.stillborn).length;

  static bool allowsPregnancy(BirthMother? mother, BirthPregnancy pregnancy) =>
      mother != null &&
      pregnancy.scope == mother.scope &&
      pregnancy.motherId == mother.id;

  /// Growth preserves existing drafts. Shrinking requires a specific reference.
  void growTo(int count) {
    if (count > previewLimit) throw RangeError(previewLimitMessage);
    if (count <= total) return;
    if (count > 10 && (!extraConfirmed || !validReason(extraReason))) {
      throw StateError(
        'Confirma la cantidad extraordinaria y escribe el motivo.',
      );
    }
    final added = <OffspringDraft>[];
    for (var index = total; index < count; index++) {
      final reference = _newReference();
      if (!_uuidPattern.hasMatch(reference) || !_issued.add(reference)) {
        throw StateError('No se pudo generar una referencia nueva.');
      }
      added.add(
        OffspringDraft(reference, pregnancy, presumed: suggestionIsPresumed),
      );
    }
    _offspring.addAll(added);
  }

  void cancel(String clientRef) {
    _offspring.removeWhere((draft) => draft.clientRef == clientRef);
    if (total <= 10) {
      extraConfirmed = false;
      extraReason = '';
    }
  }

  void changeOrigin(
    BirthMother? selectedMother,
    BirthPregnancy? selectedPregnancy,
  ) {
    if (mother == selectedMother && pregnancy == selectedPregnancy) return;
    mother = selectedMother;
    pregnancy = selectedPregnancy;
    noPregnancyReason = '';
    historicalReason = '';
    for (final child in _offspring) {
      child.suggestFather(pregnancy, presumed: suggestionIsPresumed);
    }
  }

  static bool validReason(String value) =>
      value.trim().isNotEmpty && value.trim().length <= 1000;

  Map<String, Object?> capturePayload(String? today) {
    if (errors(ranchToday: today).isNotEmpty ||
        validateOffspring().values.any((errors) => errors.isNotEmpty)) {
      throw const FormatException('Completa el parto y cada ficha.');
    }
    String reason(String value) {
      final text = value.trim();
      if (text.length < 10 || text.length > 1000) {
        throw const FormatException(
          'Los motivos deben contener entre 10 y 1000 caracteres.',
        );
      }
      return text;
    }

    Map<String, Object?> missing(String field, String value) => {
      'field': field,
      'motivo': reason(value),
      'responsable_id': responsibleId,
    };
    return {
      'madre_id': mother!.id,
      'responsable_id': responsibleId,
      'fecha_efectiva': date.trim(),
      if (time.trim().isNotEmpty) 'hora_efectiva': time.trim(),
      if (pregnancy != null) 'gestacion_id': pregnancy!.id,
      if (pregnancy == null) ...{
        'motivo_sin_gestacion': reason(noPregnancyReason),
        'motivo_historico': reason(historicalReason),
      },
      if (total > 10) ...{
        'cantidad_extra_confirmada': true,
        'motivo': reason(extraReason),
      },
      'crias': [
        for (final child in _offspring)
          {
            'client_ref': child.clientRef,
            'folio': child.trimmedFolio,
            'condicion_nacimiento': child.condition == BirthCondition.live
                ? 'LIVE'
                : 'STILLBORN',
            'sexo': child.sex!.name.toUpperCase(),
            'raza_codigo': child.breed,
            'color_codigo': child.color,
            'padre': {
              'tipo': child.paternity.name.toUpperCase(),
              if (child.paternity == PaternityType.unknown) ...{
                'motivo': child.unknownReason.trim(),
                'certeza': 'DECLARED',
              } else ...{
                'animal_id': pregnancy!.fatherId,
                'certeza': switch (pregnancy!.certainty!) {
                  PaternityCertainty.declared => 'DECLARED',
                  PaternityCertainty.documented => 'DOCUMENTED',
                  PaternityCertainty.geneticallyVerified =>
                    'GENETICALLY_VERIFIED',
                },
              },
            },
            if (child.weightKg != null) 'peso_nacimiento_kg': child.weightKg,
            'faltantes': [
              if (child.condition == BirthCondition.live &&
                  child.weightKg == null)
                missing('peso_nacimiento_kg', child.missingWeightReason),
              if (child.sex == OffspringSex.undetermined)
                missing('sexo', child.undeterminedSexReason),
            ],
          },
      ],
    };
  }

  List<String> errors({required String? ranchToday}) {
    return [
      if (mother == null || mother!.scope != scope)
        'Selecciona una madre del rancho activo.',
      if (pregnancy != null && !allowsPregnancy(mother, pregnancy!))
        'La gestación debe pertenecer a la madre y al rancho activos.',
      if (responsibleId.trim().isEmpty) 'Identifica al responsable.',
      ?occurredDateError(
        date,
        ranchToday,
        invalidMessage: 'Indica una fecha válida (AAAA-MM-DD).',
        futureMessage: 'La fecha de un parto ocurrido no puede ser futura.',
      ),
      if (time.trim().isNotEmpty && !_timePattern.hasMatch(time.trim()))
        'Indica la hora con zona (HH:MM:SS±HH:MM o con Z).',
      if (mother != null && pregnancy == null) ...[
        if (!validReason(historicalReason))
          'Indica el motivo del registro histórico.',
        if (!validReason(noPregnancyReason))
          'Justifica la ausencia de gestación.',
      ],
      if (total == 0) 'Agrega al menos una ficha.',
      if (total > 10 && (!extraConfirmed || !validReason(extraReason)))
        'Confirma la cantidad extraordinaria e indica el motivo.',
    ];
  }

  Map<String, List<String>> validateOffspring() {
    final folioCounts = <String, int>{};
    for (final child in _offspring) {
      folioCounts.update(
        child.normalizedFolio,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    return {
      for (final child in _offspring)
        child.clientRef: _offspringErrors(
          child,
          duplicate: (folioCounts[child.normalizedFolio] ?? 0) > 1,
        ),
    };
  }

  List<String> _offspringErrors(
    OffspringDraft child, {
    required bool duplicate,
  }) => [
    if (!_folioPattern.hasMatch(child.trimmedFolio))
      'Folio: usa de 1 a 20 letras, dígitos, guiones o guiones bajos.',
    if (child.trimmedFolio.isNotEmpty && duplicate)
      'El folio está repetido en el borrador.',
    if (child.condition == null) 'Selecciona la condición al nacimiento.',
    if (child.folioKind == FolioKind.auxiliary)
      if (child.condition != BirthCondition.stillborn)
        'El folio auxiliar corresponde a un mortinato.'
      else if (!child.auxiliaryConfirmed)
        'Confirma el folio auxiliar.',
    if (child.sex == null) 'Selecciona el sexo o indícalo como indeterminado.',
    if (child.breed?.trim().isNotEmpty != true) 'Selecciona la raza.',
    if (child.color?.trim().isNotEmpty != true) 'Selecciona el color.',
    if (child.paternity == PaternityType.unknown &&
        !validReason(child.unknownReason))
      'Justifica la filiación desconocida.',
    if (child.paternity != PaternityType.unknown &&
        (pregnancy?.fatherId == null || pregnancy?.certainty == null))
      'La gestación debe aportar el padre sugerido y su certeza.',
    if (child.sex == OffspringSex.undetermined &&
        !validReason(child.undeterminedSexReason))
      'Justifica el sexo indeterminado.',
    if (child.weight.trim().isEmpty && !validReason(child.missingWeightReason))
      'Justifica el peso faltante.',
    if (child.weight.trim().isNotEmpty &&
        (!_weightPattern.hasMatch(child.weight.trim()) ||
            (child.weightKg ?? 0) < 0.01 ||
            (child.weightKg ?? 0) > 9999.99))
      'Indica un peso de 0.01 a 9999.99 kg con hasta dos decimales.',
  ];

  static final _folioPattern = RegExp(r'^[A-Za-z0-9_-]{1,20}$');
  static final _timePattern = RegExp(
    r'^(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$',
  );
  static final _weightPattern = RegExp(r'^\d+(?:[.,]\d{1,2})?$');
  static final _uuidPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  static String _uuid() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
