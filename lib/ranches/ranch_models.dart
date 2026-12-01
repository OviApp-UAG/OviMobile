/// Modelos para crear y consultar ranchos (RF-02, REGLAS_DE_NEGOCIO 2.4).
///
/// Los nombres de campo y sus límites son los de `CONTRATOS_API.md`
/// (1.6.2 «Tipos de datos compartidos» y `POST ranches/` en 1.6.4). El
/// servidor es la autoridad: la validación local solo evita envíos que el
/// contrato ya rechaza.
library;

import '../session/session_models.dart';

/// Campo del formulario de rancho, con su nombre en el contrato.
enum RanchField {
  name('nombre'),
  country('pais'),
  state('estado'),
  municipality('municipio'),
  locality('localidad'),
  locationDescription('ubicacion_descriptiva'),
  timezone('timezone'),
  upp('upp'),
  address('direccion'),
  latitude('latitude'),
  longitude('longitude');

  const RanchField(this.wireName);

  /// Nombre del campo en JSON y en `error.details[].field`.
  final String wireName;

  /// Campo que corresponde a [wireName], o `null` si no es del formulario.
  static RanchField? fromWireName(String? wireName) {
    for (final field in values) {
      if (field.wireName == wireName) {
        return field;
      }
    }
    return null;
  }
}

/// Motivo por el que un campo no pasa la validación local.
enum RanchFieldProblem {
  /// Obligatorio y vacío.
  required,

  /// Más corto que el mínimo del contrato.
  tooShort,

  /// Más largo que el máximo del contrato.
  tooLong,

  /// No tiene la forma que pide el contrato (código de país, zona IANA,
  /// número).
  invalidFormat,

  /// Número fuera del intervalo permitido.
  outOfRange,

  /// Se dio latitud sin longitud o al revés: se aportan como par.
  incompletePair,
}

/// Límites del contrato para los campos de un rancho.
abstract final class RanchLimits {
  static const int nameMin = 2;
  static const int nameMax = 120;

  /// `estado`, `municipio` y `localidad`: texto de 1 a 120 caracteres.
  static const int placeMax = 120;

  /// `ubicacion_descriptiva`: texto de 1 a 1,000 caracteres (1.6.2.B).
  static const int locationDescriptionMax = 1000;
  static const int timezoneMax = 64;
  static const int uppMax = 64;
  static const int addressMax = 500;
  static const int coordinateDecimals = 6;
}

/// Datos capturados para crear un rancho independiente.
///
/// Los textos se guardan recortados. Los opcionales vacíos son `null`: no
/// se envían al servidor. La latitud y la longitud se conservan como texto
/// para no alterar lo que la persona escribió hasta validarlo.
final class RanchDraft {
  RanchDraft({
    required String name,
    required String country,
    required String state,
    required String municipality,
    required String locality,
    required String locationDescription,
    required String timezone,
    String? upp,
    String? address,
    String? latitude,
    String? longitude,
  }) : name = name.trim(),
       country = country.trim().toUpperCase(),
       state = state.trim(),
       municipality = municipality.trim(),
       locality = locality.trim(),
       locationDescription = locationDescription.trim(),
       timezone = timezone.trim(),
       upp = _optional(upp),
       address = _optional(address),
       latitude = _optional(latitude),
       longitude = _optional(longitude);

  /// `nombre`: de 2 a 120 caracteres.
  final String name;

  /// `pais`: dos letras mayúsculas.
  final String country;

  /// `estado`: de 1 a 120 caracteres.
  final String state;

  /// `municipio`: de 1 a 120 caracteres.
  final String municipality;

  /// `localidad`: de 1 a 120 caracteres.
  final String locality;

  /// `ubicacion_descriptiva`: de 1 a 1,000 caracteres.
  final String locationDescription;

  /// `timezone`: identificador IANA de 1 a 64 caracteres.
  final String timezone;

  /// `upp`: opcional, de 1 a 64 caracteres. Se envía tal como se escribió
  /// (los ceros a la izquierda se conservan); la aplicación no la genera ni
  /// la da por auténtica.
  final String? upp;

  /// `direccion`: opcional y privada, de 1 a 500 caracteres.
  final String? address;

  /// `latitude`: opcional y privada; va siempre junto con [longitude].
  final String? latitude;

  /// `longitude`: opcional y privada; va siempre junto con [latitude].
  final String? longitude;

  /// Problemas de validación local por campo. Vacío significa que el
  /// borrador puede enviarse.
  Map<RanchField, RanchFieldProblem> validate() {
    final problems = <RanchField, RanchFieldProblem>{};

    void check(RanchField field, RanchFieldProblem? problem) {
      if (problem != null) {
        problems[field] = problem;
      }
    }

    check(
      RanchField.name,
      _text(name, min: RanchLimits.nameMin, max: RanchLimits.nameMax),
    );
    check(
      RanchField.country,
      country.isEmpty
          ? RanchFieldProblem.required
          : (_countryCode.hasMatch(country)
                ? null
                : RanchFieldProblem.invalidFormat),
    );
    check(RanchField.state, _text(state, max: RanchLimits.placeMax));
    check(
      RanchField.municipality,
      _text(municipality, max: RanchLimits.placeMax),
    );
    check(RanchField.locality, _text(locality, max: RanchLimits.placeMax));
    check(
      RanchField.locationDescription,
      _text(locationDescription, max: RanchLimits.locationDescriptionMax),
    );
    check(
      RanchField.timezone,
      timezone.isEmpty
          ? RanchFieldProblem.required
          : (_characters(timezone) > RanchLimits.timezoneMax
                ? RanchFieldProblem.tooLong
                : (timezone == _utcZone || _ianaZone.hasMatch(timezone)
                      ? null
                      : RanchFieldProblem.invalidFormat)),
    );
    if (upp != null && _characters(upp!) > RanchLimits.uppMax) {
      problems[RanchField.upp] = RanchFieldProblem.tooLong;
    }
    if (address != null && _characters(address!) > RanchLimits.addressMax) {
      problems[RanchField.address] = RanchFieldProblem.tooLong;
    }

    if (latitude == null && longitude != null) {
      problems[RanchField.latitude] = RanchFieldProblem.incompletePair;
    } else if (latitude != null && longitude == null) {
      problems[RanchField.longitude] = RanchFieldProblem.incompletePair;
    }
    if (latitude != null) {
      check(RanchField.latitude, _coordinate(latitude!, limit: 90));
    }
    if (longitude != null) {
      check(RanchField.longitude, _coordinate(longitude!, limit: 180));
    }
    return problems;
  }

  /// Cuerpo de `POST ranches/`. Solo debe llamarse con un borrador válido.
  ///
  /// [operationId] identifica la intención (ADR-005): un reintento envía el
  /// mismo borrador con el mismo identificador.
  Map<String, Object?> toJson({required String operationId}) => {
    'operation_id': operationId,
    RanchField.name.wireName: name,
    RanchField.country.wireName: country,
    RanchField.state.wireName: state,
    RanchField.municipality.wireName: municipality,
    RanchField.locality.wireName: locality,
    RanchField.locationDescription.wireName: locationDescription,
    RanchField.timezone.wireName: timezone,
    RanchField.upp.wireName: ?upp,
    RanchField.address.wireName: ?address,
    if (latitude != null && longitude != null) ...{
      RanchField.latitude.wireName: double.parse(latitude!),
      RanchField.longitude.wireName: double.parse(longitude!),
    },
  };

  /// Representación para guardar un alta sin resultado en el teléfono.
  ///
  /// A diferencia de [toJson], conserva latitud y longitud como el texto
  /// capturado, para que [fromStorage] reconstruya exactamente el mismo
  /// borrador y un reenvío lleve el mismo contenido (ADR-005).
  Map<String, Object?> toStorage() => {
    RanchField.name.wireName: name,
    RanchField.country.wireName: country,
    RanchField.state.wireName: state,
    RanchField.municipality.wireName: municipality,
    RanchField.locality.wireName: locality,
    RanchField.locationDescription.wireName: locationDescription,
    RanchField.timezone.wireName: timezone,
    RanchField.upp.wireName: ?upp,
    RanchField.address.wireName: ?address,
    RanchField.latitude.wireName: ?latitude,
    RanchField.longitude.wireName: ?longitude,
  };

  /// Reconstruye un borrador guardado con [toStorage]. Devuelve `null` si
  /// falta un dato, su tipo no es texto o el borrador no pasaría
  /// [validate]: un alta guardada siempre fue válida al enviarse.
  static RanchDraft? fromStorage(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    String? text(RanchField field) {
      final value = json[field.wireName];
      return value is String ? value : null;
    }

    bool optionalIsText(RanchField field) {
      final value = json[field.wireName];
      return value == null || value is String;
    }

    final name = text(RanchField.name);
    final country = text(RanchField.country);
    final state = text(RanchField.state);
    final municipality = text(RanchField.municipality);
    final locality = text(RanchField.locality);
    final locationDescription = text(RanchField.locationDescription);
    final timezone = text(RanchField.timezone);
    if (name == null ||
        country == null ||
        state == null ||
        municipality == null ||
        locality == null ||
        locationDescription == null ||
        timezone == null ||
        !const [
          RanchField.upp,
          RanchField.address,
          RanchField.latitude,
          RanchField.longitude,
        ].every(optionalIsText)) {
      return null;
    }
    final draft = RanchDraft(
      name: name,
      country: country,
      state: state,
      municipality: municipality,
      locality: locality,
      locationDescription: locationDescription,
      timezone: timezone,
      upp: text(RanchField.upp),
      address: text(RanchField.address),
      latitude: text(RanchField.latitude),
      longitude: text(RanchField.longitude),
    );
    return draft.validate().isEmpty ? draft : null;
  }

  /// Indica si [other] describe exactamente el mismo contenido. Sirve para
  /// comprobar que un reintento con el mismo `operation_id` reenvía el mismo
  /// contenido (ADR-005).
  bool sameContentAs(RanchDraft other) =>
      name == other.name &&
      country == other.country &&
      state == other.state &&
      municipality == other.municipality &&
      locality == other.locality &&
      locationDescription == other.locationDescription &&
      timezone == other.timezone &&
      upp == other.upp &&
      address == other.address &&
      latitude == other.latitude &&
      longitude == other.longitude;

  static String? _optional(String? value) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  static RanchFieldProblem? _text(
    String value, {
    int min = 1,
    required int max,
  }) {
    if (value.isEmpty) {
      return RanchFieldProblem.required;
    }
    final length = _characters(value);
    if (length < min) {
      return RanchFieldProblem.tooShort;
    }
    if (length > max) {
      return RanchFieldProblem.tooLong;
    }
    return null;
  }

  /// Longitud en caracteres Unicode (puntos de código), como cuenta el
  /// contrato; no en unidades UTF-16 de [String.length].
  static int _characters(String value) => value.runes.length;

  static RanchFieldProblem? _coordinate(String text, {required double limit}) {
    if (!_decimal.hasMatch(text)) {
      return RanchFieldProblem.invalidFormat;
    }
    final value = double.tryParse(text);
    if (value == null || !value.isFinite) {
      return RanchFieldProblem.invalidFormat;
    }
    if (value < -limit || value > limit) {
      return RanchFieldProblem.outOfRange;
    }
    return null;
  }

  static final RegExp _countryCode = RegExp(r'^[A-Z]{2}$');

  /// `UTC`: identificador IANA válido de un solo segmento. Es el único que
  /// se acepta sin la forma `Area/Ubicacion`.
  static const String _utcZone = 'UTC';

  /// Forma de un identificador IANA (`Area/Ubicacion`), no una abreviatura
  /// como `CST`. Que la zona exista lo decide el servidor.
  static final RegExp _ianaZone = RegExp(
    r'^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)+$',
  );

  /// Número decimal simple con hasta seis decimales.
  static final RegExp _decimal = RegExp(r'^-?\d{1,3}(\.\d{1,6})?$');
}

/// Afiliación institucional mínima de un rancho (`affiliation`).
final class RanchAffiliation {
  const RanchAffiliation({
    required this.id,
    required this.associationId,
    required this.status,
  });

  final String id;
  final String associationId;

  /// Código de estado tal como lo envía el servidor.
  final String status;
}

/// Rancho tal como lo devuelve el servidor (tipo Rancho del contrato).
///
/// No incluye dirección ni coordenadas: son privadas y solo llegan con
/// permiso; esta versión no las muestra.
final class RanchRecord {
  const RanchRecord({
    required this.id,
    required this.version,
    required this.name,
    required this.country,
    required this.state,
    required this.municipality,
    required this.locality,
    required this.locationDescription,
    required this.timezone,
    this.upp,
    this.affiliation,
  });

  final String id;
  final int version;
  final String name;
  final String country;
  final String state;
  final String municipality;
  final String locality;
  final String locationDescription;
  final String timezone;
  final String? upp;

  /// `null` si el rancho es independiente, que es lo normal al crearlo.
  final RanchAffiliation? affiliation;

  /// Referencia mínima para el contexto de sesión.
  Ranch toSessionRanch() => Ranch(id: id, name: name);

  /// Rancho cuya creación consta por un acuse confirmado (ADR-005), no por
  /// la respuesta de `POST ranches/`.
  ///
  /// El acuse no trae el expediente: solo [id] y, quizá, [version]. Los
  /// demás datos son los del contenido congelado [draft], que es lo que el
  /// servidor aplicó con ese identificador. Si el acuse no trae versión se
  /// usa 1, la de todo recurso recién creado.
  factory RanchRecord.confirmedByReceipt({
    required String id,
    required int? version,
    required RanchDraft draft,
  }) => RanchRecord(
    id: id,
    version: version ?? 1,
    name: draft.name,
    country: draft.country,
    state: draft.state,
    municipality: draft.municipality,
    locality: draft.locality,
    locationDescription: draft.locationDescription,
    timezone: draft.timezone,
    upp: draft.upp,
  );

  /// Lee un objeto Rancho y devuelve `null` si no cumple la forma del
  /// contrato (BaseRecurso y tipo Rancho):
  ///
  /// - `id` con forma de UUID; `version` entero de 1 a 2147483647;
  ///   `created_at` y `updated_at` con forma de instante RFC 3339 con zona.
  /// - `nombre`, `estado`, `municipio`, `localidad`,
  ///   `ubicacion_descriptiva` y `timezone`: texto no vacío. No se revisan
  ///   sus longitudes: el servidor es la autoridad sobre lo que guardó.
  /// - `pais`: exactamente dos letras mayúsculas.
  /// - `upp`: ausente, `null` o texto no vacío.
  /// - `affiliation`: ausente, `null` u objeto con `id`, `association_id` y
  ///   `status` de texto.
  ///
  /// Tolera campos nuevos. Que una respuesta tenga esta forma no prueba que
  /// sus valores sean ciertos.
  static RanchRecord? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    String? text(RanchField field) {
      final value = json[field.wireName];
      return value is String && value.isNotEmpty ? value : null;
    }

    final id = json['id'];
    final version = json['version'];
    final createdAt = json['created_at'];
    final updatedAt = json['updated_at'];
    final name = text(RanchField.name);
    final country = text(RanchField.country);
    final state = text(RanchField.state);
    final municipality = text(RanchField.municipality);
    final locality = text(RanchField.locality);
    final locationDescription = text(RanchField.locationDescription);
    final timezone = text(RanchField.timezone);
    if (id is! String ||
        !_uuid.hasMatch(id) ||
        version is! int ||
        version < 1 ||
        version > _maxVersion ||
        !_isInstant(createdAt) ||
        !_isInstant(updatedAt) ||
        name == null ||
        country == null ||
        !_countryCode.hasMatch(country) ||
        state == null ||
        municipality == null ||
        locality == null ||
        locationDescription == null ||
        timezone == null) {
      return null;
    }

    final upp = json[RanchField.upp.wireName];
    if (upp != null && (upp is! String || upp.isEmpty)) {
      return null;
    }

    RanchAffiliation? affiliation;
    final rawAffiliation = json['affiliation'];
    if (rawAffiliation != null) {
      if (rawAffiliation is! Map<String, Object?>) {
        return null;
      }
      final affiliationId = rawAffiliation['id'];
      final associationId = rawAffiliation['association_id'];
      final status = rawAffiliation['status'];
      if (affiliationId is! String ||
          associationId is! String ||
          status is! String) {
        return null;
      }
      affiliation = RanchAffiliation(
        id: affiliationId,
        associationId: associationId,
        status: status,
      );
    }

    return RanchRecord(
      id: id,
      version: version,
      name: name,
      country: country,
      state: state,
      municipality: municipality,
      locality: locality,
      locationDescription: locationDescription,
      timezone: timezone,
      upp: upp as String?,
      affiliation: affiliation,
    );
  }

  /// Entero de 32 bits con signo más grande: tope de `version`.
  static const int _maxVersion = 2147483647;

  static final RegExp _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{12}$',
  );

  static final RegExp _countryCode = RegExp(r'^[A-Z]{2}$');

  /// Instante RFC 3339 con zona obligatoria (tipo Instante, máximo 35
  /// caracteres), por ejemplo `2026-11-17T18:00:00Z`.
  static final RegExp _instant = RegExp(
    r'^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])[Tt]'
    r'([01]\d|2[0-3]):[0-5]\d:([0-5]\d|60)(\.\d+)?'
    r'([Zz]|[+-]([01]\d|2[0-3]):[0-5]\d)$',
  );

  static bool _isInstant(Object? value) =>
      value is String && value.length <= 35 && _instant.hasMatch(value);
}
