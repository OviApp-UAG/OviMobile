/// Modelos de la captura de sanidad individual y por lote (MOB-025).
///
/// Siguen el tipo Sanidad de `CONTRATOS_API.md` 1.6.2 y 1.6.2.E y las reglas
/// de negocio 6.1. La aplicación no calcula ni sugiere dosis, retiros ni
/// próximas fechas: son datos que captura la persona.
library;

import '../../api/contract_reader.dart';
import '../animals/animal_fields.dart';

/// Unidades iniciales de dosis (reglas 6.1 y 1.6.2.E). Se escriben tal
/// cual: no se cambia mayúscula ni minúscula.
const List<String> doseUnits = ['mL', 'L', 'mg', 'g', 'kg', 'UI', 'dosis'];

/// Límite de la vía de aplicación que acepta el servidor (1 a 80).
const int maxRouteLength = 80;

/// Días máximos de un periodo de retiro que acepta el servidor.
const int maxWithdrawalDays = 36500;

/// Máximo de miembros de un lote, entre aplicados y excluidos (1.6.2.D).
const int maxBatchMembers = 5000;

final RegExp _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// Indica si [value] tiene forma de identificador del contrato.
bool isHealthIdentifier(Object? value) =>
    value is String && _uuid.hasMatch(value);

/// Producto sanitario tal como lo publica `GET health-products/`.
///
/// Solo la definición pública: la aplicación no administra el catálogo aquí
/// (eso es MOB-024) ni deduce dosis de él.
final class HealthProductOption {
  const HealthProductOption({
    required this.id,
    required this.version,
    required this.name,
    required this.typeCode,
    required this.unit,
    this.route,
  });

  /// Identificador interno; no se muestra.
  final String id;

  /// Versión del producto que se aplicó. Viaja con la aplicación.
  final int version;
  final String name;

  /// Código de tipo (`MEDICATION`, `VACCINE`, `OTHER`).
  final String typeCode;

  /// Unidad de dosis con la que se registró el producto. Informativa.
  final String unit;

  /// Vía con la que se registró el producto, si se conoce. Informativa.
  final String? route;

  /// Etiqueta del tipo; un código que esta versión no conoce no se presenta
  /// como un tipo conocido.
  String get typeLabel => switch (typeCode) {
    'MEDICATION' => 'Medicamento',
    'VACCINE' => 'Vacuna',
    'OTHER' => 'Otro',
    _ => 'Tipo no reconocido',
  };

  /// Lee un producto de la lista. `null` si no cumple el contrato.
  static HealthProductOption? tryParse(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['id'];
    final version = json['version'];
    final name = json['nombre'];
    final type = json['tipo'];
    final unit = json['unidad'];
    final route = json['via'];
    if (!isHealthIdentifier(id) ||
        version is! int ||
        version < 1 ||
        name is! String ||
        name.trim().isEmpty ||
        type is! String ||
        type.isEmpty ||
        unit is! String ||
        unit.isEmpty ||
        (route != null && route is! String)) {
      return null;
    }
    final knownRoute = (route as String?)?.trim();
    return HealthProductOption(
      id: id! as String,
      version: version,
      name: name.trim(),
      typeCode: type,
      unit: unit,
      route: knownRoute == null || knownRoute.isEmpty ? null : knownRoute,
    );
  }
}

/// Persona del rancho que puede figurar como responsable de la aplicación.
final class Applicator {
  const Applicator({required this.userId, required this.label});

  /// Identificador interno de la cuenta; no se muestra.
  final String userId;

  /// Cómo se nombra a la persona en pantalla.
  final String label;
}

/// Animal elegido para una captura, con el folio que la persona vio.
final class CaptureAnimal {
  const CaptureAnimal({required this.id, required this.folio});

  /// Identificador interno; no se muestra.
  final String id;
  final String folio;
}

/// Aplicación sanitaria ya registrada por OviAPI y consultada con
/// `GET A/treatments/`. No conserva identificadores internos para mostrarlos.
final class HealthTreatmentRecord {
  const HealthTreatmentRecord({
    required this.effectiveDate,
    required this.productName,
    required this.quantity,
    required this.unit,
    required this.route,
    required this.reason,
    this.nextDate,
    this.withdrawalMeatDays,
    this.withdrawalMilkDays,
  });

  final CalendarDate effectiveDate;
  final String productName;
  final String quantity;
  final String unit;
  final String route;
  final String reason;
  final CalendarDate? nextDate;
  final int? withdrawalMeatDays;
  final int? withdrawalMilkDays;

  static HealthTreatmentRecord? tryParse(Object? value) {
    if (value is! Map<String, Object?>) return null;
    final date = CalendarDate.tryParse(value['fecha_efectiva']);
    final name = value['producto_nombre'];
    final rawQuantity = value['cantidad'];
    final quantity = rawQuantity is num
        ? rawQuantity.toString()
        : rawQuantity is String
        ? rawQuantity.trim()
        : null;
    final parsedQuantity = quantity == null ? null : double.tryParse(quantity);
    final unit = value['unidad'];
    final route = value['via'];
    final reason = value['motivo'];
    final nextDate = value['proxima_fecha'];
    final meat = value['retiro_carne_dias'];
    final milk = value['retiro_leche_dias'];
    if (date == null ||
        name is! String ||
        name.trim().isEmpty ||
        quantity == null ||
        parsedQuantity == null ||
        !parsedQuantity.isFinite ||
        parsedQuantity <= 0 ||
        unit is! String ||
        unit.isEmpty ||
        route is! String ||
        reason is! String ||
        (nextDate != null && CalendarDate.tryParse(nextDate) == null) ||
        (meat != null && meat is! int) ||
        (milk != null && milk is! int)) {
      return null;
    }
    return HealthTreatmentRecord(
      effectiveDate: date,
      productName: name.trim(),
      quantity: quantity,
      unit: unit,
      route: route,
      reason: reason,
      nextDate: nextDate == null ? null : CalendarDate.tryParse(nextDate),
      withdrawalMeatDays: meat as int?,
      withdrawalMilkDays: milk as int?,
    );
  }
}

/// Animal que se dejó fuera de un lote, con su motivo.
final class CaptureExclusion {
  const CaptureExclusion({required this.animal, required this.reason});

  final CaptureAnimal animal;

  /// Motivo de 10 a 1,000 caracteres, ya recortado.
  final String reason;
}

/// Cantidad aplicada: número mayor que cero con hasta 3 decimales (tipo
/// Dosis de 1.6.2.B). Se guarda en milésimas para no perder precisión.
final class DoseQuantity {
  const DoseQuantity._(this.thousandths);

  /// Milésimas de la unidad capturada; siempre mayor que cero.
  final int thousandths;

  static final RegExp _pattern = RegExp(r'^(\d{1,9})(?:[.,](\d{1,3}))?$');

  /// Lee la cantidad escrita (punto o coma decimal). `null` si no es un
  /// número mayor que cero con hasta 3 decimales y hasta 9 enteros.
  static DoseQuantity? tryParse(String text) {
    final match = _pattern.firstMatch(text.trim());
    if (match == null) return null;
    final whole = int.parse(match.group(1)!);
    final decimals = (match.group(2) ?? '').padRight(3, '0');
    final thousandths = whole * 1000 + int.parse(decimals);
    return thousandths > 0 ? DoseQuantity._(thousandths) : null;
  }

  /// Número JSON que se envía: nunca una cadena (1.6.2.A).
  num toJson() =>
      thousandths % 1000 == 0 ? thousandths ~/ 1000 : thousandths / 1000;

  /// Cantidad como se muestra, sin ceros de relleno.
  String format() {
    final whole = thousandths ~/ 1000;
    final rest = (thousandths % 1000).toString().padLeft(3, '0');
    final trimmed = rest.replaceFirst(RegExp(r'0+$'), '');
    return trimmed.isEmpty ? '$whole' : '$whole.$trimmed';
  }

  @override
  bool operator ==(Object other) =>
      other is DoseQuantity && other.thousandths == thousandths;

  @override
  int get hashCode => thousandths.hashCode;
}

/// Clase de captura y su tipo de operación (1.6.13).
enum HealthCaptureKind {
  /// Aplicación a un animal: `POST A/treatments/`.
  individual('TREATMENT_CREATE'),

  /// Aplicación a un lote: `POST R/treatment-batches/`. Una sola operación.
  batch('TREATMENT_BATCH_CREATE');

  const HealthCaptureKind(this.operationKind);

  /// `kind` del sobre de `sync/operations/`.
  final String operationKind;
}

/// Captura sanitaria confirmada por la persona. Inmutable: lo que se envía,
/// se reintenta y se muestra como pendiente es exactamente esto.
///
/// Quien transcribe no viaja en el contenido: el servidor lo toma de la
/// sesión. Aquí solo se guarda su nombre para mostrarlo.
final class HealthCapture {
  HealthCapture._({
    required this.kind,
    required this.ranchId,
    required this.effectiveDate,
    required this.responsible,
    required this.transcriberName,
    required this.product,
    required this.quantity,
    required this.unit,
    required this.route,
    required this.reason,
    required this.nextDate,
    required this.withdrawalMeatDays,
    required this.withdrawalMilkDays,
    required this.animal,
    required List<CaptureAnimal> included,
    required List<CaptureExclusion> excluded,
  }) : included = List.unmodifiable(included),
       excluded = List.unmodifiable(excluded);

  /// Aplicación individual a [animal].
  factory HealthCapture.individual({
    required String ranchId,
    required CaptureAnimal animal,
    required CalendarDate effectiveDate,
    required Applicator responsible,
    required String transcriberName,
    required HealthProductOption product,
    required DoseQuantity quantity,
    required String unit,
    required String route,
    required String reason,
    CalendarDate? nextDate,
    int? withdrawalMeatDays,
    int? withdrawalMilkDays,
  }) => HealthCapture._(
    kind: HealthCaptureKind.individual,
    ranchId: ranchId,
    effectiveDate: effectiveDate,
    responsible: responsible,
    transcriberName: transcriberName,
    product: product,
    quantity: quantity,
    unit: unit,
    route: route,
    reason: reason,
    nextDate: nextDate,
    withdrawalMeatDays: withdrawalMeatDays,
    withdrawalMilkDays: withdrawalMilkDays,
    animal: animal,
    included: const [],
    excluded: const [],
  );

  /// Aplicación por lote: [included] son los animales a los que sí se
  /// aplicó y [excluded] los que se dejaron fuera, con su motivo.
  ///
  /// Lanza [ArgumentError] si no hay aplicados, si un animal se repite o
  /// aparece en las dos listas, o si se supera el máximo de miembros.
  factory HealthCapture.batch({
    required String ranchId,
    required List<CaptureAnimal> included,
    required List<CaptureExclusion> excluded,
    required CalendarDate effectiveDate,
    required Applicator responsible,
    required String transcriberName,
    required HealthProductOption product,
    required DoseQuantity quantity,
    required String unit,
    required String route,
    required String reason,
    CalendarDate? nextDate,
    int? withdrawalMeatDays,
    int? withdrawalMilkDays,
  }) {
    final ids = [
      for (final animal in included) animal.id.toLowerCase(),
      for (final exclusion in excluded) exclusion.animal.id.toLowerCase(),
    ];
    if (included.isEmpty ||
        ids.toSet().length != ids.length ||
        ids.length > maxBatchMembers) {
      throw ArgumentError('Miembros del lote no válidos.');
    }
    return HealthCapture._(
      kind: HealthCaptureKind.batch,
      ranchId: ranchId,
      effectiveDate: effectiveDate,
      responsible: responsible,
      transcriberName: transcriberName,
      product: product,
      quantity: quantity,
      unit: unit,
      route: route,
      reason: reason,
      nextDate: nextDate,
      withdrawalMeatDays: withdrawalMeatDays,
      withdrawalMilkDays: withdrawalMilkDays,
      animal: null,
      included: included,
      excluded: excluded,
    );
  }

  final HealthCaptureKind kind;
  final String ranchId;
  final CalendarDate effectiveDate;

  /// Quien aplicó (`responsable_id`).
  final Applicator responsible;

  /// Nombre de la cuenta que transcribe; solo para mostrarlo.
  final String transcriberName;
  final HealthProductOption product;
  final DoseQuantity quantity;
  final String unit;
  final String route;
  final String reason;

  /// Próxima aplicación; `null` cuando no corresponde otra dosis.
  final CalendarDate? nextDate;

  /// Retiro en días; `null` es «retiro no verificado», nunca cero.
  final int? withdrawalMeatDays;
  final int? withdrawalMilkDays;

  /// Animal de una aplicación individual; `null` en un lote.
  final CaptureAnimal? animal;

  /// Animales del lote a los que sí se aplicó, en el orden confirmado.
  final List<CaptureAnimal> included;

  /// Animales del lote que se dejaron fuera, con su motivo.
  final List<CaptureExclusion> excluded;

  /// `true` si registra algún periodo de retiro (validación profesional).
  bool get recordsWithdrawal =>
      withdrawalMeatDays != null || withdrawalMilkDays != null;

  /// Ruta de la escritura en línea, relativa a `/api/v1/`.
  String get requestPath {
    final ranch = 'ranches/${Uri.encodeComponent(ranchId)}/';
    return switch (kind) {
      HealthCaptureKind.individual =>
        '${ranch}animals/${Uri.encodeComponent(animal!.id)}/treatments/',
      HealthCaptureKind.batch => '${ranch}treatment-batches/',
    };
  }

  /// Contenido de la operación según el tipo Sanidad: exactamente lo
  /// confirmado, sin actor ni rancho y sin `operation_id` (1.6.13).
  ///
  /// La próxima fecha y los retiros solo viajan si se capturaron: ausente
  /// significa «no corresponde» o «no verificado», nunca cero.
  Map<String, Object?> toPayload() => {
    'fecha_efectiva': effectiveDate.toWire(),
    'responsable_id': responsible.userId,
    'producto_id': product.id,
    'producto_version': product.version,
    'cantidad': quantity.toJson(),
    'unidad': unit,
    'via': route,
    'motivo': reason,
    if (nextDate case final next?) 'proxima_fecha': next.toWire(),
    'retiro_carne_dias': ?withdrawalMeatDays,
    'retiro_leche_dias': ?withdrawalMilkDays,
    if (kind == HealthCaptureKind.batch) ...{
      'animal_ids': [for (final animal in included) animal.id],
      if (excluded.isNotEmpty)
        'excluded_animal_ids': [
          for (final exclusion in excluded)
            {'animal_id': exclusion.animal.id, 'motivo': exclusion.reason},
        ],
    },
  };

  /// Cuerpo de la escritura en línea: el contenido más su `operation_id`.
  Map<String, Object?> toRequestBody(String operationId) {
    if (!isOperationId(operationId)) {
      throw ArgumentError.value(operationId, 'operationId', 'No es UUID v4.');
    }
    return {'operation_id': operationId, ...toPayload()};
  }

  /// A quién se refiere la captura, para nombrarla en avisos.
  String get subject => switch (kind) {
    HealthCaptureKind.individual => 'folio ${animal!.folio}',
    HealthCaptureKind.batch =>
      included.length == 1
          ? 'lote de 1 animal'
          : 'lote de ${included.length} animales',
  };
}

/// Dato del formulario de captura.
enum HealthField {
  animal,
  members,
  date,
  product,
  quantity,
  unit,
  route,
  reason,
  responsible,
  nextDate,
  withdrawalMeat,
  withdrawalMilk,
}

/// Animal marcado en la selección de un lote.
final class MemberMark {
  const MemberMark({
    required this.animal,
    required this.applied,
    this.exclusionReason = '',
  });

  final CaptureAnimal animal;

  /// `true`: sí se le aplicó. `false`: se excluye y lleva motivo.
  final bool applied;
  final String exclusionReason;
}

/// Lo que la persona capturó, todavía sin validar. Nada tiene valor
/// predeterminado: producto, unidad, responsable y miembros se eligen.
final class HealthCaptureInput {
  const HealthCaptureInput({
    required this.kind,
    this.animal,
    this.members = const [],
    this.date = '',
    this.product,
    this.quantity = '',
    this.unit,
    this.route = '',
    this.reason = '',
    this.responsible,
    this.nextDate = '',
    this.withdrawalMeat = '',
    this.withdrawalMilk = '',
  });

  final HealthCaptureKind kind;
  final CaptureAnimal? animal;
  final List<MemberMark> members;
  final String date;
  final HealthProductOption? product;
  final String quantity;
  final String? unit;
  final String route;
  final String reason;
  final Applicator? responsible;
  final String nextDate;
  final String withdrawalMeat;
  final String withdrawalMilk;
}

/// Resultado de validar un [HealthCaptureInput].
final class HealthValidation {
  const HealthValidation({
    required this.errors,
    required this.exclusionErrors,
    required this.capture,
  });

  /// Problema de cada dato.
  final Map<HealthField, String> errors;

  /// Problema del motivo de exclusión, por identificador del animal.
  final Map<String, String> exclusionErrors;

  /// Captura lista para revisar; `null` si hay algún problema.
  final HealthCapture? capture;

  bool get isValid => capture != null;
}

/// Unidades que se ofrecen para [product]: las iniciales y, si el producto
/// se registró con otra («unidad comercial identificada», 1.6.2.E), también
/// la suya. Ninguna viene elegida.
List<String> unitOptionsFor(HealthProductOption? product) => [
  ...doseUnits,
  if (product != null && !doseUnits.contains(product.unit)) product.unit,
];

/// Lee un periodo de retiro en días. `null` si no es un entero de 0 a
/// [maxWithdrawalDays].
int? parseWithdrawalDays(String text) {
  final trimmed = text.trim();
  if (!RegExp(r'^\d{1,5}$').hasMatch(trimmed)) return null;
  final days = int.parse(trimmed);
  return days <= maxWithdrawalDays ? days : null;
}

/// Valida [input] contra los datos obligatorios de reglas 6.1 y arma la
/// captura si no hay problemas.
///
/// [canValidateClinical] es la concesión `health.validate_clinical` del
/// vínculo activo: sin ella, un periodo de retiro nunca entra en la captura
/// (reglas 6.1: el retiro lo registra el veterinario). [transcriberName] y
/// [ranchId] vienen de la sesión.
HealthValidation validateHealthInput(
  HealthCaptureInput input, {
  required CalendarDate today,
  required bool canValidateClinical,
  required String ranchId,
  required String transcriberName,
}) {
  final errors = <HealthField, String>{};
  final exclusionErrors = <String, String>{};

  final dateProblem = pastDateProblem(input.date, today);
  if (dateProblem != null) errors[HealthField.date] = dateProblem;
  final date = dateProblem == null
      ? CalendarDate.tryParse(input.date.trim())
      : null;

  if (input.product == null) {
    errors[HealthField.product] = 'Elige el producto que se aplicó.';
  }

  final quantity = DoseQuantity.tryParse(input.quantity);
  if (input.quantity.trim().isEmpty) {
    errors[HealthField.quantity] = 'Escribe la cantidad aplicada.';
  } else if (quantity == null) {
    errors[HealthField.quantity] =
        'Escribe un número mayor que cero, con hasta 3 decimales.';
  }

  final product = input.product;
  final unit = input.unit;
  if (unit == null || !unitOptionsFor(product).contains(unit)) {
    errors[HealthField.unit] = 'Elige la unidad de la cantidad.';
  } else if (product != null && unit != product.unit) {
    // El servidor rechaza una unidad distinta de la del producto: «no se
    // convierte la dosis implícitamente» (reglas 6.1).
    errors[HealthField.unit] =
        'La unidad no corresponde a la del producto (${product.unit}). No '
        'se convierten unidades: revisa la cantidad y su unidad, o elige '
        'otro producto.';
  }

  final route = input.route.trim();
  if (route.isEmpty) {
    errors[HealthField.route] = 'Escribe la vía de aplicación.';
  } else if (route.runes.length > maxRouteLength) {
    errors[HealthField.route] =
        'La vía admite como máximo $maxRouteLength caracteres.';
  } else if (product?.route case final registered? when registered != route) {
    errors[HealthField.route] =
        'La vía no corresponde a la registrada para el producto '
        '($registered). Revisa la vía o elige otro producto.';
  }

  final reasonError = reasonProblem(input.reason);
  if (reasonError != null) errors[HealthField.reason] = reasonError;

  if (input.responsible == null) {
    errors[HealthField.responsible] = 'Indica quién aplicó el producto.';
  }

  CalendarDate? nextDate;
  final nextText = input.nextDate.trim();
  if (nextText.isNotEmpty) {
    nextDate = CalendarDate.tryParse(nextText);
    if (nextDate == null) {
      errors[HealthField.nextDate] =
          'Escribe una fecha existente con el formato AAAA-MM-DD, o deja el '
          'campo vacío si no corresponde otra aplicación.';
    } else if (date != null && nextDate.isBefore(date)) {
      errors[HealthField.nextDate] =
          'La próxima aplicación no puede ser anterior a esta.';
    }
  }

  int? withdrawal(String text, HealthField field) {
    if (text.trim().isEmpty) return null;
    if (!canValidateClinical) {
      errors[field] =
          'Tu cuenta no puede registrar el periodo de retiro. Lo registra '
          'el veterinario.';
      return null;
    }
    final days = parseWithdrawalDays(text);
    if (days == null) {
      errors[field] =
          'Escribe los días con un número entero de 0 a $maxWithdrawalDays, '
          'o deja el campo vacío si no se conoce.';
    }
    return days;
  }

  final meat = withdrawal(input.withdrawalMeat, HealthField.withdrawalMeat);
  final milk = withdrawal(input.withdrawalMilk, HealthField.withdrawalMilk);

  final included = <CaptureAnimal>[];
  final excluded = <CaptureExclusion>[];
  switch (input.kind) {
    case HealthCaptureKind.individual:
      if (input.animal == null) {
        errors[HealthField.animal] = 'Busca el animal por su folio.';
      }
    case HealthCaptureKind.batch:
      final seen = <String>{};
      var repeated = false;
      for (final mark in input.members) {
        if (!seen.add(mark.animal.id.toLowerCase())) repeated = true;
        if (mark.applied) {
          included.add(mark.animal);
          continue;
        }
        final problem = reasonProblem(mark.exclusionReason);
        if (problem != null) {
          exclusionErrors[mark.animal.id] = problem;
        } else {
          excluded.add(
            CaptureExclusion(
              animal: mark.animal,
              reason: mark.exclusionReason.trim(),
            ),
          );
        }
      }
      if (repeated) {
        errors[HealthField.members] =
            'Un animal aparece más de una vez en el lote.';
      } else if (included.isEmpty) {
        errors[HealthField.members] =
            'Marca al menos un animal al que sí se le aplicó.';
      } else if (input.members.length > maxBatchMembers) {
        errors[HealthField.members] =
            'El lote admite como máximo 5,000 animales entre aplicados y '
            'excluidos.';
      }
  }

  if (errors.isNotEmpty || exclusionErrors.isNotEmpty) {
    return HealthValidation(
      errors: Map.unmodifiable(errors),
      exclusionErrors: Map.unmodifiable(exclusionErrors),
      capture: null,
    );
  }

  final capture = switch (input.kind) {
    HealthCaptureKind.individual => HealthCapture.individual(
      ranchId: ranchId,
      animal: input.animal!,
      effectiveDate: date!,
      responsible: input.responsible!,
      transcriberName: transcriberName,
      product: input.product!,
      quantity: quantity!,
      unit: input.unit!,
      route: route,
      reason: input.reason.trim(),
      nextDate: nextDate,
      withdrawalMeatDays: meat,
      withdrawalMilkDays: milk,
    ),
    HealthCaptureKind.batch => HealthCapture.batch(
      ranchId: ranchId,
      included: included,
      excluded: excluded,
      effectiveDate: date!,
      responsible: input.responsible!,
      transcriberName: transcriberName,
      product: input.product!,
      quantity: quantity!,
      unit: input.unit!,
      route: route,
      reason: input.reason.trim(),
      nextDate: nextDate,
      withdrawalMeatDays: meat,
      withdrawalMilkDays: milk,
    ),
  };
  return HealthValidation(
    errors: const {},
    exclusionErrors: const {},
    capture: capture,
  );
}

/// Ruta de `error.details[].field` que corresponde a cada dato, para
/// mostrar un rechazo del servidor junto a su campo. `null` si la ruta no
/// es de un dato que el formulario dibuje.
HealthField? healthFieldForPath(String? path) {
  if (path == null) return null;
  if (path.startsWith('animal_ids') || path.startsWith('excluded_animal_ids')) {
    return HealthField.members;
  }
  return switch (path) {
    'fecha_efectiva' => HealthField.date,
    'producto_id' || 'producto_version' => HealthField.product,
    'cantidad' => HealthField.quantity,
    'unidad' => HealthField.unit,
    'via' => HealthField.route,
    'motivo' => HealthField.reason,
    'responsable_id' => HealthField.responsible,
    'proxima_fecha' => HealthField.nextDate,
    'retiro_carne_dias' => HealthField.withdrawalMeat,
    'retiro_leche_dias' => HealthField.withdrawalMilk,
    _ => null,
  };
}
