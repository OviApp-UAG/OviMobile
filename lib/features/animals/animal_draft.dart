/// Borrador del alta de un animal comprado, donado o regularizado
/// (`POST R/animals/`, `CONTRATOS_API.md` 1.6.2 «AnimalCompra» y 1.6.5).
///
/// El borrador es inmutable: se arma al tocar «Registrar animal» y, una vez
/// enviado, queda congelado para que un reintento mande exactamente el mismo
/// contenido (ADR-005).
library;

import 'dart:convert';

import 'animal_fields.dart';
import 'animal_models.dart';

/// Dato del formulario de alta, para ubicar errores y foco.
enum AnimalFormField {
  folio,
  sex,
  sexReason,
  breed,
  breedReason,
  color,
  colorReason,
  entryReason,
  entryDate,
  birthKind,
  birthDate,
  ageYears,
  ageMonths,
  estimationDate,
  birthReason,
  weightKind,
  weight,
  weightDate,
  weightReason,
  motherKind,
  motherFolio,
  motherCertainty,
  motherReason,
  fatherKind,
  fatherFolio,
  fatherCertainty,
  fatherReason,
  ownerConfirmed,
}

/// Cómo se conoce el nacimiento. Son alternativas excluyentes.
enum BirthInfoKind {
  /// Fecha de nacimiento exacta.
  exact,

  /// Edad aproximada en años y meses, con su fecha de estimación.
  approximate,

  /// No se conoce: queda como faltante con motivo.
  unknown,
}

/// Cómo se captura el peso actual.
enum WeightInfoKind {
  /// Peso y fecha de la medición.
  measured,

  /// No se pudo pesar: queda como faltante con motivo.
  notWeighed,
}

/// Qué se declara sobre la madre o el padre.
enum ParentChoice {
  /// Desconocido: objeto Progenitor `UNKNOWN` explícito con motivo. No es un
  /// faltante ni un externo inventado (A-28).
  unknown,

  /// Animal registrado en este rancho, localizado por su folio exacto.
  internal,

  /// Se omite por ahora, sin afirmar que se desconoce su identidad.
  notCaptured,
}

const unidentifiedBreedCode = 'NO_IDENTIFICADA';
const unidentifiedColorCode = 'NO_IDENTIFICADO';

/// Animal del rancho encontrado al buscar un progenitor por folio.
final class ParentMatch {
  const ParentMatch({
    required this.animalId,
    required this.folio,
    required this.sex,
  });

  /// Identidad interna. Se envía, nunca se muestra.
  final String animalId;

  /// Folio tal como lo tiene el servidor.
  final String folio;
  final AnimalSex sex;
}

/// Lo capturado sobre un progenitor.
final class ParentInput {
  const ParentInput({
    this.choice,
    this.folio = '',
    this.match,
    this.certainty,
    this.reason = '',
  });

  final ParentChoice? choice;

  /// Folio escrito para buscar al progenitor del rancho.
  final String folio;

  /// Resultado de la búsqueda; debe corresponder al folio escrito.
  final ParentMatch? match;

  /// Solo `DECLARED` o `DOCUMENTED`: no hay evidencia genética que adjuntar.
  final ParentCertainty? certainty;
  final String reason;
}

/// Faltante declarado por la persona: ruta pública del campo y motivo.
typedef MissingDeclaration = ({String field, String reason});

/// Borrador de alta. Los textos se conservan tal como se escribieron; la
/// normalización ocurre al validar y al armar el JSON.
final class AnimalRegistrationDraft {
  const AnimalRegistrationDraft({
    this.folio = '',
    this.sex,
    this.sexReason = '',
    this.breedCode,
    this.breedReason = '',
    this.colorCode,
    this.colorReason = '',
    this.entryReason,
    this.entryDate = '',
    this.birthKind,
    this.birthDate = '',
    this.ageYears = '',
    this.ageMonths = '',
    this.estimationDate = '',
    this.birthReason = '',
    this.weightKind,
    this.weight = '',
    this.weightDate = '',
    this.weightReason = '',
    this.mother = const ParentInput(),
    this.father = const ParentInput(),
    this.ownerId,
  });

  final String folio;
  final AnimalSex? sex;

  /// Motivo de «No determinado»: solo vale como ficha provisional.
  final String sexReason;
  final String? breedCode;
  final String breedReason;
  final String? colorCode;
  final String colorReason;
  final EntryReason? entryReason;
  final String entryDate;
  final BirthInfoKind? birthKind;
  final String birthDate;
  final String ageYears;
  final String ageMonths;
  final String estimationDate;
  final String birthReason;
  final WeightInfoKind? weightKind;
  final String weight;
  final String weightDate;
  final String weightReason;
  final ParentInput mother;
  final ParentInput father;

  /// Cuenta que la persona confirmó como propietaria (`propietario_id`): la
  /// suya si es dueña del rancho, o la del dueño oficial que entregó el
  /// servidor. `null` si no lo confirmó.
  final String? ownerId;

  /// Folio recortado, con sus ceros y mayúsculas.
  String get trimmedFolio => trimFolio(folio);

  /// Folio para comparar sin distinguir mayúsculas.
  String get normalizedFolio => normalizeFolio(folio);

  /// Errores por dato. Vacío significa que el borrador puede enviarse.
  /// [today] es la fecha de hoy con la que se rechazan fechas futuras.
  Map<AnimalFormField, String> validate(CalendarDate today) {
    final errors = <AnimalFormField, String>{};
    void put(AnimalFormField field, String? message) {
      if (message != null) errors[field] = message;
    }

    final folioText = trimmedFolio;
    if (folioText.isEmpty) {
      errors[AnimalFormField.folio] = 'Escribe el folio.';
    } else if (!folioPattern.hasMatch(folioText)) {
      errors[AnimalFormField.folio] = folioFormatMessage;
    }

    if (sex == null) {
      errors[AnimalFormField.sex] =
          'Elige el sexo. Si no se puede saber, elige «No determinado».';
    } else if (sex == AnimalSex.undetermined) {
      put(AnimalFormField.sexReason, reasonProblem(sexReason));
    }
    if (breedCode == null) {
      errors[AnimalFormField.breed] =
          'Elige la raza. Si no la conoces, usa «No identificada» u «Otra» si '
          'el catálogo las ofrece.';
    } else if (breedCode == unidentifiedBreedCode) {
      put(AnimalFormField.breedReason, reasonProblem(breedReason));
    }
    if (colorCode == null) {
      errors[AnimalFormField.color] = 'Elige el color.';
    } else if (colorCode == unidentifiedColorCode) {
      put(AnimalFormField.colorReason, reasonProblem(colorReason));
    }
    if (entryReason == null) {
      errors[AnimalFormField.entryReason] = 'Elige el motivo de ingreso.';
    }

    final entryProblem = pastDateProblem(entryDate, today);
    put(AnimalFormField.entryDate, entryProblem);
    final entry = entryProblem == null
        ? CalendarDate.tryParse(entryDate.trim())
        : null;

    CalendarDate? birth;
    switch (birthKind) {
      case null:
        errors[AnimalFormField.birthKind] =
            'Indica si conoces la fecha de nacimiento, una edad aproximada o '
            'ninguna de las dos.';
      case BirthInfoKind.exact:
        final problem = pastDateProblem(birthDate, today);
        if (problem != null) {
          errors[AnimalFormField.birthDate] = problem;
        } else {
          birth = CalendarDate.tryParse(birthDate.trim());
          if (entry != null && birth!.isAfter(entry)) {
            errors[AnimalFormField.birthDate] =
                'El nacimiento no puede ser posterior a la fecha de ingreso.';
          }
        }
      case BirthInfoKind.approximate:
        if (ageYears.trim().isEmpty) {
          errors[AnimalFormField.ageYears] =
              'Escribe los años. Si solo conoces los meses, escribe 0.';
        } else if (parseCount(ageYears, max: maxAgeYears) == null) {
          errors[AnimalFormField.ageYears] =
              'Escribe los años con dígitos, sin decimales.';
        }
        if (ageMonths.trim().isEmpty) {
          errors[AnimalFormField.ageMonths] = 'Escribe los meses, de 0 a 11.';
        } else if (parseCount(ageMonths, max: 11) == null) {
          errors[AnimalFormField.ageMonths] = 'Los meses van de 0 a 11.';
        }
        put(
          AnimalFormField.estimationDate,
          pastDateProblem(estimationDate, today),
        );
      case BirthInfoKind.unknown:
        put(AnimalFormField.birthReason, reasonProblem(birthReason));
    }

    switch (weightKind) {
      case null:
        errors[AnimalFormField.weightKind] =
            'Indica el peso actual o que no se pudo pesar.';
      case WeightInfoKind.measured:
        put(AnimalFormField.weight, weightProblem(weight));
        final problem = pastDateProblem(weightDate, today);
        if (problem != null) {
          errors[AnimalFormField.weightDate] = problem;
        } else if (birth != null &&
            CalendarDate.tryParse(weightDate.trim())!.isBefore(birth)) {
          errors[AnimalFormField.weightDate] =
              'La fecha del peso no puede ser anterior al nacimiento.';
        }
      case WeightInfoKind.notWeighed:
        put(AnimalFormField.weightReason, reasonProblem(weightReason));
    }

    _validateParent(
      errors,
      mother,
      female: true,
      kind: AnimalFormField.motherKind,
      folio: AnimalFormField.motherFolio,
      certainty: AnimalFormField.motherCertainty,
      reason: AnimalFormField.motherReason,
    );
    _validateParent(
      errors,
      father,
      female: false,
      kind: AnimalFormField.fatherKind,
      folio: AnimalFormField.fatherFolio,
      certainty: AnimalFormField.fatherCertainty,
      reason: AnimalFormField.fatherReason,
    );

    if (ownerId == null) {
      errors[AnimalFormField.ownerConfirmed] =
          'Confirma quién es el propietario del animal.';
    }
    return errors;
  }

  static void _validateParent(
    Map<AnimalFormField, String> errors,
    ParentInput parent, {
    required bool female,
    required AnimalFormField kind,
    required AnimalFormField folio,
    required AnimalFormField certainty,
    required AnimalFormField reason,
  }) {
    final who = female ? 'la madre' : 'el padre';
    switch (parent.choice) {
      case null:
        errors[kind] = 'Indica qué se sabe de $who.';
      case ParentChoice.unknown:
        final problem = reasonProblem(parent.reason);
        if (problem != null) errors[reason] = problem;
      case ParentChoice.notCaptured:
        break;
      case ParentChoice.internal:
        final match = parent.match;
        if (parent.folio.trim().isEmpty) {
          errors[folio] = 'Escribe el folio de $who y toca «Buscar».';
        } else if (!isValidFolio(parent.folio)) {
          errors[folio] = folioFormatMessage;
        } else if (match == null ||
            normalizeFolio(match.folio) != normalizeFolio(parent.folio)) {
          errors[folio] = 'Toca «Buscar» para encontrar a $who en este rancho.';
        } else if (match.sex == (female ? AnimalSex.male : AnimalSex.female)) {
          errors[folio] = female
              ? 'Ese animal está registrado como macho; no puede ser la madre.'
              : 'Ese animal está registrado como hembra; no puede ser el '
                    'padre.';
        }
        if (parent.certainty == null) {
          errors[certainty] = 'Elige la certeza de la filiación.';
        }
    }
  }

  /// Faltantes que admite el alta y el campo visible de cada motivo.
  List<({String field, String reason, AnimalFormField? formField})>
  get _missingEntries => [
    if (sex == AnimalSex.undetermined)
      (
        field: 'sexo',
        reason: sexReason.trim(),
        formField: AnimalFormField.sexReason,
      ),
    if (breedCode == unidentifiedBreedCode)
      (
        field: 'raza_codigo',
        reason: breedReason.trim(),
        formField: AnimalFormField.breedReason,
      ),
    if (colorCode == unidentifiedColorCode)
      (
        field: 'color_codigo',
        reason: colorReason.trim(),
        formField: AnimalFormField.colorReason,
      ),
    if (birthKind == BirthInfoKind.unknown)
      (
        field: 'edad',
        reason: birthReason.trim(),
        formField: AnimalFormField.birthReason,
      ),
    if (weightKind == WeightInfoKind.notWeighed)
      (
        field: 'peso_actual_kg',
        reason: weightReason.trim(),
        formField: AnimalFormField.weightReason,
      ),
    (
      field: 'evidence_ids',
      reason: 'El formulario de alta no permite adjuntar la fotografía.',
      formField: null,
    ),
  ];

  List<MissingDeclaration> get missing => [
    for (final entry in _missingEntries)
      (field: entry.field, reason: entry.reason),
  ];

  /// Dato del formulario que contiene el motivo de cada faltante, en el
  /// mismo orden que [missing]. Un motivo fijo se informa en el aviso general.
  List<AnimalFormField?> get missingReasonFields => [
    for (final entry in _missingEntries) entry.formField,
  ];

  /// Cuerpo de `POST R/animals/`. Solo debe llamarse con un borrador válido.
  ///
  /// [operationId] identifica la intención (ADR-005). [responsibleId] es la
  /// cuenta en sesión que declara los faltantes. Nunca se envía una fecha de
  /// nacimiento junto con una edad aproximada, ni `evidence_ids`: esta
  /// versión todavía no puede subir la fotografía.
  Map<String, Object?> toJson({
    required String operationId,
    required String responsibleId,
  }) {
    Map<String, Object?>? parent(ParentInput input) => switch (input.choice) {
      ParentChoice.unknown => {
        'tipo': ParentType.unknown.code,
        'certeza': ParentCertainty.declared.code,
        'motivo': input.reason.trim(),
      },
      ParentChoice.internal => {
        'tipo': ParentType.internal.code,
        'animal_id': input.match!.animalId,
        'certeza': input.certainty!.code,
      },
      _ => null,
    };

    return {
      'operation_id': operationId,
      'folio': trimmedFolio,
      'sexo': sex!.code,
      'raza_codigo': breedCode,
      'color_codigo': colorCode,
      'fecha_ingreso': entryDate.trim(),
      'propietario_id': ownerId,
      'motivo_ingreso': entryReason!.code,
      if (birthKind == BirthInfoKind.exact)
        'fecha_nacimiento': birthDate.trim(),
      if (birthKind == BirthInfoKind.approximate) ...{
        'edad_anios': parseCount(ageYears, max: maxAgeYears),
        'edad_meses': parseCount(ageMonths, max: 11),
        'fecha_estimacion': estimationDate.trim(),
      },
      if (weightKind == WeightInfoKind.measured) ...{
        'peso_actual_kg': WeightKg.tryParse(weight)!.toJson(),
        'fecha_peso': weightDate.trim(),
      },
      'madre': ?parent(mother),
      'padre': ?parent(father),
      'faltantes': [
        for (final item in missing)
          {
            'field': item.field,
            'motivo': item.reason,
            'responsable_id': responsibleId,
          },
      ],
    };
  }

  /// Indica si [other] produce exactamente el mismo cuerpo: lo que el
  /// servidor compara cuando un `operation_id` se repite (ADR-005).
  bool sameContentAs(AnimalRegistrationDraft other) {
    const id = '00000000-0000-4000-8000-000000000000';
    return jsonEncode(toJson(operationId: id, responsibleId: id)) ==
        jsonEncode(other.toJson(operationId: id, responsibleId: id));
  }
}

/// Dato del formulario al que corresponde una ruta de `error.details`
/// (ADR-002), o `null` si no corresponde a ninguno visible. `faltantes[i]`
/// se asigna al motivo del faltante `i` de [draft].
///
/// Solo se asigna a un dato que el formulario dibuja con las opciones de
/// [draft]: un mensaje sobre `peso_actual_kg` cuando se eligió «No se pudo
/// pesar» no tendría dónde verse, así que va a los mensajes generales
/// (`CONTRATOS_API.md`, ADR-002: «sin perder el mensaje»).
AnimalFormField? formFieldForPath(String? path, AnimalRegistrationDraft draft) {
  final field = _fieldForPath(path, draft);
  return field != null && isFormFieldShown(field, draft) ? field : null;
}

/// Indica si el formulario dibuja [field] con las opciones elegidas en
/// [draft].
bool isFormFieldShown(AnimalFormField field, AnimalRegistrationDraft draft) {
  bool parentShows(ParentInput input, {required bool reason}) => reason
      ? input.choice == ParentChoice.unknown
      : input.choice == ParentChoice.internal;
  return switch (field) {
    AnimalFormField.folio ||
    AnimalFormField.sex ||
    AnimalFormField.breed ||
    AnimalFormField.color ||
    AnimalFormField.entryReason ||
    AnimalFormField.entryDate ||
    AnimalFormField.birthKind ||
    AnimalFormField.weightKind ||
    AnimalFormField.motherKind ||
    AnimalFormField.fatherKind ||
    AnimalFormField.ownerConfirmed => true,
    AnimalFormField.sexReason => draft.sex == AnimalSex.undetermined,
    AnimalFormField.breedReason => draft.breedCode == unidentifiedBreedCode,
    AnimalFormField.colorReason => draft.colorCode == unidentifiedColorCode,
    AnimalFormField.birthDate => draft.birthKind == BirthInfoKind.exact,
    AnimalFormField.ageYears ||
    AnimalFormField.ageMonths ||
    AnimalFormField.estimationDate =>
      draft.birthKind == BirthInfoKind.approximate,
    AnimalFormField.birthReason => draft.birthKind == BirthInfoKind.unknown,
    AnimalFormField.weight ||
    AnimalFormField.weightDate => draft.weightKind == WeightInfoKind.measured,
    AnimalFormField.weightReason =>
      draft.weightKind == WeightInfoKind.notWeighed,
    AnimalFormField.motherFolio ||
    AnimalFormField.motherCertainty => parentShows(draft.mother, reason: false),
    AnimalFormField.motherReason => parentShows(draft.mother, reason: true),
    AnimalFormField.fatherFolio ||
    AnimalFormField.fatherCertainty => parentShows(draft.father, reason: false),
    AnimalFormField.fatherReason => parentShows(draft.father, reason: true),
  };
}

AnimalFormField? _fieldForPath(String? path, AnimalRegistrationDraft draft) {
  if (path == null) return null;
  final missingMatch = RegExp(r'^faltantes\[(\d+)\]').firstMatch(path);
  if (missingMatch != null) {
    final index = int.parse(missingMatch.group(1)!);
    final fields = draft.missingReasonFields;
    return index < fields.length ? fields[index] : null;
  }
  AnimalFormField? parentField(String path, bool mother) {
    final prefix = mother ? 'madre' : 'padre';
    if (path == prefix || path == '$prefix.tipo') {
      final choice = (mother ? draft.mother : draft.father).choice;
      return switch (choice) {
        ParentChoice.internal =>
          mother ? AnimalFormField.motherFolio : AnimalFormField.fatherFolio,
        ParentChoice.unknown =>
          mother ? AnimalFormField.motherReason : AnimalFormField.fatherReason,
        ParentChoice.notCaptured || null =>
          mother ? AnimalFormField.motherKind : AnimalFormField.fatherKind,
      };
    }
    return switch (path.substring(prefix.length)) {
      '.animal_id' =>
        mother ? AnimalFormField.motherFolio : AnimalFormField.fatherFolio,
      '.certeza' =>
        mother
            ? AnimalFormField.motherCertainty
            : AnimalFormField.fatherCertainty,
      '.motivo' =>
        mother ? AnimalFormField.motherReason : AnimalFormField.fatherReason,
      _ => mother ? AnimalFormField.motherKind : AnimalFormField.fatherKind,
    };
  }

  if (path == 'madre' || path.startsWith('madre.')) {
    return parentField(path, true);
  }
  if (path == 'padre' || path.startsWith('padre.')) {
    return parentField(path, false);
  }
  return switch (path) {
    'folio' => AnimalFormField.folio,
    'sexo' => AnimalFormField.sex,
    'raza_codigo' => AnimalFormField.breed,
    'color_codigo' => AnimalFormField.color,
    'fecha_ingreso' => AnimalFormField.entryDate,
    'motivo_ingreso' => AnimalFormField.entryReason,
    'propietario_id' => AnimalFormField.ownerConfirmed,
    'fecha_nacimiento' => AnimalFormField.birthDate,
    'edad' => AnimalFormField.birthReason,
    'edad_anios' => AnimalFormField.ageYears,
    'edad_meses' => AnimalFormField.ageMonths,
    'fecha_estimacion' => AnimalFormField.estimationDate,
    'peso_actual_kg' => AnimalFormField.weight,
    'fecha_peso' => AnimalFormField.weightDate,
    _ => null,
  };
}
