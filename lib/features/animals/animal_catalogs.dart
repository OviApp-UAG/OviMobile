/// Catálogos de raza y color (`GET catalogs/`, `CONTRATOS_API.md` 1.6.3 y
/// 1.6.2.G).
///
/// El contrato publica las etiquetas iniciales (REGLAS 5.1) pero no sus
/// códigos: por eso la aplicación no tiene ninguna lista fija de códigos de
/// raza o color y siempre usa la que entrega el servidor.
library;

import 'animal_fields.dart';
import 'animal_models.dart';

/// Tipo de catálogo (`kind`) que usa esta pantalla.
enum CatalogKind {
  breed('BREED'),
  color('COLOR');

  const CatalogKind(this.code);

  final String code;
}

/// Elemento de un catálogo: `codigo`, `nombre`, `version`, `activo`,
/// `valid_from` y `valid_until` anulable (1.6.2.G).
final class CatalogEntry {
  const CatalogEntry({
    required this.code,
    required this.label,
    required this.version,
    required this.active,
    required this.validFrom,
    this.validUntil,
  });

  final String code;

  /// Etiqueta en español que entrega el servidor.
  final String label;

  /// VersionCatalogo: texto opaco de 1 a 32 caracteres.
  final String version;

  /// Solo los activos se ofrecen para capturas nuevas; los inactivos se
  /// conservan para mostrar registros históricos.
  final bool active;

  /// Inicio de vigencia tal como llegó (Fecha o Instante; el contrato no
  /// fija cuál).
  final String? validFrom;
  final String? validUntil;

  /// Lee un elemento. Devuelve `null` si no cumple la forma del contrato.
  /// Si trae `kind`, debe ser [expectedKind].
  static CatalogEntry? tryParse(Object? json, {CatalogKind? expectedKind}) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    // This OviAPI endpoint returns only active catalogue values.
    if (expectedKind != null &&
        json['kind'] == expectedKind.code &&
        !json.containsKey('codigo') &&
        isCode(json['code']) &&
        json['label'] is String &&
        (json['label']! as String).trim().isNotEmpty &&
        json['version'] is String &&
        (json['version']! as String).isNotEmpty) {
      return CatalogEntry(
        code: json['code']! as String,
        label: json['label']! as String,
        version: json['version']! as String,
        active: true,
        validFrom: null,
      );
    }
    final code = json['codigo'];
    final label = json['nombre'];
    final version = json['version'];
    final active = json['activo'];
    final validFrom = json['valid_from'];
    final validUntil = json['valid_until'];
    if (!isCode(code) ||
        label is! String ||
        label.trim().isEmpty ||
        version is! String ||
        version.isEmpty ||
        version.runes.length > 32 ||
        active is! bool ||
        !_isDateOrInstant(validFrom) ||
        !json.containsKey('valid_until') ||
        (validUntil != null && !_isDateOrInstant(validUntil))) {
      return null;
    }
    if (json.containsKey('kind') &&
        expectedKind != null &&
        json['kind'] != expectedKind.code) {
      return null;
    }
    return CatalogEntry(
      code: code as String,
      label: label,
      version: version,
      active: active,
      validFrom: validFrom as String,
      validUntil: validUntil as String?,
    );
  }

  /// Indica si se ofrece para una captura nueva hecha [today]: activa y
  /// vigente (`valid_from` ≤ hoy y, si existe, `valid_until` ≥ hoy). Una
  /// entrada fuera de vigencia sigue sirviendo para etiquetar fichas.
  bool isOfferableOn(CalendarDate today) {
    if (!active) return false;
    if (validFrom case final start?) {
      final from = _dateOf(start);
      if (from == null || from.isAfter(today)) return false;
    }
    final until = validUntil;
    if (until == null) return true;
    final end = _dateOf(until);
    return end != null && !end.isBefore(today);
  }

  /// Fecha de calendario de una Fecha o de un Instante (en hora local).
  static CalendarDate? _dateOf(String value) {
    final date = CalendarDate.tryParse(value);
    if (date != null) return date;
    final instant = parseInstant(value);
    return instant == null
        ? null
        : CalendarDate.fromDateTime(instant.toLocal());
  }

  static bool _isDateOrInstant(Object? value) =>
      CalendarDate.tryParse(value) != null || parseInstant(value) != null;
}

/// Catálogo de un tipo, tal como lo entregó el servidor.
final class AnimalCatalog {
  AnimalCatalog({required this.kind, required Iterable<CatalogEntry> entries})
    : entries = List.unmodifiable(entries);

  final CatalogKind kind;
  final List<CatalogEntry> entries;

  /// Lee la lista `data` de `GET catalogs/?kind=`. Devuelve `null` si algún
  /// elemento no cumple el contrato, si un mismo código aparece repetido en
  /// la misma versión o si hay dos entradas activas con el mismo código.
  static AnimalCatalog? tryParse(Object? data, CatalogKind kind) {
    if (data is! List<Object?>) {
      return null;
    }
    final entries = <CatalogEntry>[];
    final seenVersions = <String>{};
    final activeCodes = <String>{};
    for (final item in data) {
      final entry = CatalogEntry.tryParse(item, expectedKind: kind);
      if (entry == null) return null;
      if (!seenVersions.add('${entry.code}\u0000${entry.version}')) return null;
      if (entry.active && !activeCodes.add(entry.code)) return null;
      entries.add(entry);
    }
    return AnimalCatalog(kind: kind, entries: entries);
  }

  /// Entradas activas, en el orden recibido, sin mirar su vigencia.
  List<CatalogEntry> get activeEntries => [
    for (final entry in entries)
      if (entry.active) entry,
  ];

  /// Entradas que se ofrecen para una captura nueva hecha [today]: activas
  /// y vigentes ese día, en el orden recibido.
  List<CatalogEntry> entriesForCapture(CalendarDate today) => [
    for (final entry in entries)
      if (entry.isOfferableOn(today)) entry,
  ];

  /// Entrada para mostrar [code]: la activa si existe; si no, la última
  /// histórica recibida; `null` si el código no está en el catálogo.
  CatalogEntry? entryFor(String code) {
    CatalogEntry? found;
    for (final entry in entries) {
      if (entry.code != code) continue;
      if (entry.active) return entry;
      found = entry;
    }
    return found;
  }

  /// Etiqueta de [code] o `null` si el código no está en el catálogo.
  String? labelFor(String code) => entryFor(code)?.label;

  /// Adaptador código → etiqueta de las entradas activas, en el orden
  /// recibido. Es la forma que espera la captura de partos (MOB-015). Con
  /// [today] deja solo las vigentes ese día.
  Map<String, String> toOptionMap({CalendarDate? today}) => {
    for (final entry
        in today == null ? activeEntries : entriesForCapture(today))
      entry.code: entry.label,
  };
}

/// Texto para mostrar un código de raza o color: la etiqueta del catálogo
/// o, si no se puede, un texto que dice que no se reconoce. El código se
/// muestra porque es un dato del catálogo, no una identidad.
String describeCatalogCode(AnimalCatalog? catalog, String code) {
  if (catalog == null) {
    return 'Código $code (catálogo no disponible)';
  }
  return catalog.labelFor(code) ?? 'Código no reconocido: $code';
}
