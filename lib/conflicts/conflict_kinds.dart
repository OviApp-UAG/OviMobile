/// Qué sabe la aplicación de cada tipo de captura para presentar su
/// conflicto (MOB-023).
///
/// Un conflicto se muestra con los nombres que la persona usa en el rancho,
/// nunca con claves del contrato ni identificadores. Por eso cada tipo
/// declara aquí qué campos de su captura se enseñan y cómo se leen. Un tipo
/// que esta versión no conoce se muestra sin valores y sin acciones: la
/// aplicación no adivina qué significa un dato que no sabe nombrar.
library;

import 'package:flutter/widgets.dart';

import 'conflict_models.dart';

/// Quién resuelve un conflicto de este tipo de registro.
///
/// Reglas 4.4: «Resuelve el dueño con permiso, salvo eventos que requieren
/// asociación o valoración veterinaria». ADR-005: «eventos protegidos
/// conservan su ruta institucional o profesional».
enum ConflictRoute {
  /// El dueño con la concesión de captura lo resuelve desde el teléfono.
  owner,

  /// Dato protegido: sigue su ruta de corrección (la asociación si el
  /// rancho está afiliado). No se resuelve desde esta pantalla.
  association,

  /// Requiere valoración veterinaria. No se resuelve desde esta pantalla.
  veterinary,
}

/// Recurso del servidor que se consulta como «valor vigente».
enum ConflictSubject {
  /// La ficha del animal de `resource_id` (`GET A/`).
  animal,
}

/// Un campo de la captura que se muestra como «lo que capturaste».
final class ConflictField {
  const ConflictField({
    required this.key,
    required this.label,
    required this.format,
    this.currentKey,
  });

  /// Clave del campo en el contenido de la captura.
  final String key;

  /// Nombre visible del campo.
  final String label;

  /// Texto visible del valor, o `null` si no debe mostrarse (por ejemplo,
  /// un valor de un tipo inesperado).
  final String? Function(Object? value) format;

  /// Clave del mismo dato en el registro vigente, cuando la captura edita
  /// un dato que ya existe. Con ella la pantalla muestra el valor vigente y
  /// el propuesto juntos. Debe estar también en [ConflictKind.currentFields].
  final String? currentKey;
}

/// Abre el formulario del módulo de captura para corregir [record] y
/// confirmar otra intención (DOC-003 §1.7.16: operación nueva con
/// `supersedes_operation_id`). Lo registra el módulo dueño del formulario.
typedef ConflictCorrectionLauncher = Future<void> Function(
  BuildContext context,
  ConflictRecord record,
);

/// Lo que se sabe de un tipo de captura.
final class ConflictKind {
  const ConflictKind({
    required this.code,
    required this.label,
    required this.captureGrant,
    required this.route,
    required this.fields,
    this.versioned = false,
    this.subject,
    this.viewGrant,
    this.currentFields = conflictAnimalFields,
    this.routeNote,
    this.correction,
  });

  /// `kind` del contrato, por ejemplo `WEIGHT_CREATE`.
  final String code;

  /// Indica si la captura edita una versión concreta de un registro que ya
  /// existe (lleva `base_version`).
  ///
  /// DOC-002 §1.6.13: «Para una escritura nueva de evento independiente
  /// `base_version` es null; una modificación usa la versión de su recurso
  /// concreto». Solo una edición versionada puede resolverse confirmando la
  /// captura sobre la versión vigente; un alta nunca.
  final bool versioned;

  /// Nombre visible del tipo de captura.
  final String label;

  /// Concesión de DOC-002 §1.6.1 que permite confirmar una captura de este
  /// tipo. La concede el servidor en el vínculo con el rancho.
  final String captureGrant;

  final ConflictRoute route;
  final List<ConflictField> fields;

  /// Registro que se consulta al servidor, o `null` si no hay uno. En una
  /// edición versionada es el registro editado; en un alta es el registro
  /// al que se refiere el hecho (su estado explica un conflicto de estado).
  final ConflictSubject? subject;

  /// Concesión de consulta necesaria para pedir ese registro.
  final String? viewGrant;

  /// Campos del registro vigente que este tipo necesita. El lector descarta
  /// cualquier otro que entregue el servidor.
  final List<String> currentFields;

  /// Por qué este tipo no sigue la ruta del dueño, para la pantalla.
  final String? routeNote;

  /// Formulario para corregir y volver a capturar, si el módulo de captura
  /// lo registró. Esta entrega no registra ninguno.
  final ConflictCorrectionLauncher? correction;

  ConflictKind withCorrection(ConflictCorrectionLauncher launcher) =>
      ConflictKind(
        code: code,
        label: label,
        captureGrant: captureGrant,
        route: route,
        fields: fields,
        versioned: versioned,
        subject: subject,
        viewGrant: viewGrant,
        currentFields: currentFields,
        routeNote: routeNote,
        correction: launcher,
      );
}

/// Campos de la ficha del animal que se muestran como estado vigente cuando
/// el tipo no pide otros.
const List<String> conflictAnimalFields = [
  'folio',
  'estado_inventario',
  'estado_registro',
];

/// Tipos de captura que la cola local admite hoy (`draftSections`).
///
/// Los dos son **altas** de eventos independientes: se envían sin
/// `base_version`, así que ninguno puede resolverse confirmando una versión.
/// Su conflicto posible es de estado (por ejemplo, el animal ya no está
/// activo) y la ficha del animal se consulta solo para explicarlo.
///
/// Los demás tipos del contrato (corral, sanidad, destete, bajas, finanzas)
/// llegan con su módulo de captura, que agrega aquí su descripción; una
/// edición versionada, como el cambio de corral, declara `versioned: true`.
const List<ConflictKind> defaultConflictKinds = [
  ConflictKind(
    code: 'WEIGHT_CREATE',
    label: 'Peso',
    captureGrant: 'weights.capture',
    route: ConflictRoute.owner,
    subject: ConflictSubject.animal,
    viewGrant: 'animals.view',
    fields: [
      // `hito` es un código de catálogo: no se muestra hasta tener sus
      // etiquetas (10.2: sin códigos en pantalla).
      ConflictField(key: 'peso_kg', label: 'Peso', format: formatKilograms),
      ConflictField(key: 'motivo', label: 'Motivo', format: formatPlainText),
    ],
  ),
  ConflictKind(
    code: 'BIRTH_CREATE',
    label: 'Parto',
    captureGrant: 'reproduction.capture',
    // Un parto fija la filiación de sus crías: las reglas 4.4 lo cuentan
    // entre los hechos que «siempre aplican sus reglas» y la sección 3 deja
    // sus correcciones a la autoridad que corresponda.
    route: ConflictRoute.association,
    routeNote:
        'Un parto fija la filiación de sus crías. Su conflicto sigue la '
        'ruta de corrección de nacimientos: la asociación si el rancho está '
        'afiliado, o el dueño si es independiente. No se resuelve desde '
        'esta pantalla.',
    subject: ConflictSubject.animal,
    viewGrant: 'animals.view',
    fields: [
      ConflictField(
        key: 'crias',
        label: 'Crías capturadas',
        format: formatListCount,
      ),
      ConflictField(
        key: 'hora_efectiva',
        label: 'Hora del parto',
        format: formatPlainText,
      ),
    ],
  ),
];

/// Peso en kilogramos, con hasta dos decimales.
String? formatKilograms(Object? value) {
  if (value is! num || !value.isFinite) return null;
  final text = value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value
            .toStringAsFixed(2)
            .replaceFirst(RegExp(r'0+$'), '')
            .replaceFirst(RegExp(r'\.$'), '');
  return '$text kg';
}

/// Texto capturado por la persona, recortado. Nunca un identificador.
String? formatPlainText(Object? value) {
  if (value is! String) return null;
  final text = value.trim();
  if (text.isEmpty || looksLikeIdentifier(text)) return null;
  return text;
}

/// Número de elementos de una lista (por ejemplo, las crías de un parto).
String? formatListCount(Object? value) =>
    value is List ? '${value.length}' : null;

final RegExp _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// Indica si [text] es un UUID. Los identificadores no se muestran (10.2:
/// «la app evita mostrar UUID»).
bool looksLikeIdentifier(String text) => _uuid.hasMatch(text);
