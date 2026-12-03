/// Modelos de personas, invitaciones y permisos de un rancho (RF-04).
///
/// Siguen los tipos Invitacion y Vinculo de `CONTRATOS_API.md` (1.6.2.C) y
/// las rutas de 1.6.4. Lo que el contrato no enumera y aun así se lee está
/// marcado como tal en cada campo.
library;

import '../session/session_models.dart';

/// Perfiles que un rancho puede invitar (`POST R/invitations/`), en el orden
/// en que se ofrecen. Los perfiles institucionales (administrador y técnico)
/// los incorpora la asociación, no el rancho (REGLAS_DE_NEGOCIO 2.2).
const List<String> ranchInvitableProfiles = [
  'WORKER',
  'OWNER',
  'PRIVATE_VETERINARIAN',
  'ASSOCIATION_VETERINARIAN',
];

/// Perfiles veterinarios: sus facultades profesionales vienen del perfil y
/// de su acreditación, no de las que tenga quien invita.
const Set<String> veterinarianProfiles = {
  'PRIVATE_VETERINARIAN',
  'ASSOCIATION_VETERINARIAN',
};

/// Días de vigencia de una invitación (REGLAS_DE_NEGOCIO 2.1). Solo se usa
/// en textos: la fecha de vencimiento la fija el servidor (`expires_at`).
const int invitationValidityDays = 7;

/// Estado de una invitación (REGLAS_DE_NEGOCIO 2.1).
enum InvitationStatus {
  pending('Pendiente'),
  accepted('Aceptada'),
  rejected('Rechazada'),
  cancelled('Cancelada'),
  expired('Caducada'),

  /// Código que esta versión no conoce. No habilita ninguna acción.
  unknown('Estado no reconocido');

  const InvitationStatus(this.label);

  /// Etiqueta en español.
  final String label;

  /// Interpreta el código del contrato.
  ///
  /// DOC-002 (1.6.2) enumera `PENDING`, `APPROVED`, `REJECTED`, `CANCELLED`
  /// y `EXPIRED`. OviAPI (API-012) entrega hoy `ACCEPTED` para la aceptada;
  /// se admiten los dos códigos con el mismo significado.
  static InvitationStatus fromCode(Object? code) => switch (code) {
    'PENDING' => pending,
    'APPROVED' || 'ACCEPTED' => accepted,
    'REJECTED' => rejected,
    'CANCELLED' => cancelled,
    'EXPIRED' => expired,
    _ => unknown,
  };
}

/// Invitación a un rancho (tipo Invitacion del contrato).
final class RanchInvitation {
  RanchInvitation({
    required this.id,
    required this.version,
    required this.profile,
    required Iterable<String> permissions,
    required this.status,
    required this.expiresAt,
    this.phone,
    this.ranchId,
    this.ranchName,
  }) : permissions = List.unmodifiable(permissions);

  /// Identificador interno; no se muestra.
  final String id;

  /// Versión del recurso: es el `base_version` de cancelar, reenviar,
  /// aceptar o rechazar.
  final int version;

  /// Teléfono invitado (`telefono`). El servidor solo lo entrega a quien la
  /// emitió y a su destinatario; `null` si no viene.
  final String? phone;

  /// Código de perfil ofrecido.
  final String profile;

  /// Facultades ofrecidas, en el orden recibido.
  final List<String> permissions;

  final InvitationStatus status;

  /// Vencimiento que fijó el servidor.
  final DateTime expiresAt;

  /// Rancho de la invitación. **No es un campo del tipo Invitacion de
  /// DOC-002**: OviAPI lo entrega hoy (`ranch_id`) y se usa únicamente para
  /// consultar el rancho después de aceptar. `null` si no viene.
  final String? ranchId;
  final String? ranchName;

  bool get isPending => status == InvitationStatus.pending;

  /// Una pendiente o caducada puede reenviarse con nueva vigencia
  /// (REGLAS_DE_NEGOCIO 2.1).
  bool get canResend => isPending || status == InvitationStatus.expired;

  /// Lee una Invitacion. Devuelve `null` si no cumple el contrato. Tolera
  /// campos nuevos.
  static RanchInvitation? tryParse(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['id'];
    final version = json['version'];
    final profile = json['profile'];
    final permissions = _readCodes(json['permissions']);
    final expiresAt = _readInstant(json['expires_at']);
    final phone = json['telefono'];
    final ranchId = json['ranch_id'];
    if (!_isUuid(id) ||
        !_isVersion(version) ||
        profile is! String ||
        profile.isEmpty ||
        permissions == null ||
        expiresAt == null ||
        json['status'] is! String ||
        (phone != null && (phone is! String || !_e164.hasMatch(phone))) ||
        (ranchId != null && !_isUuid(ranchId))) {
      return null;
    }
    return RanchInvitation(
      id: (id as String).toLowerCase(),
      version: version as int,
      phone: phone as String?,
      profile: profile,
      permissions: permissions,
      status: InvitationStatus.fromCode(json['status']),
      expiresAt: expiresAt,
      ranchId: (ranchId as String?)?.toLowerCase(),
      ranchName: switch (json['ranch_name']) {
        final String name when name.trim().isNotEmpty => name.trim(),
        _ => null,
      },
    );
  }
}

/// Vínculo de una persona con el rancho (tipo Vinculo del contrato), tal
/// como lo entrega `GET R/members/`.
///
/// OviAPI incluye el nombre visible para vínculos vigentes cuando procede.
final class RanchMember {
  RanchMember({
    required this.id,
    required this.version,
    required this.userId,
    required this.profile,
    required Iterable<String> permissions,
    required this.status,
    required this.validFrom,
    this.validUntil,
    this.displayName,
  }) : permissions = List.unmodifiable(permissions);

  /// Identificador del vínculo; es el `{id}` de las rutas de permisos y
  /// retiro. No se muestra.
  final String id;

  /// Versión del vínculo: `base_version` de sus cambios.
  final int version;

  /// Cuenta vinculada (`user_id`). No se muestra.
  final String userId;
  final String? displayName;

  final String profile;

  /// Concesiones del vínculo, en el orden recibido.
  final List<String> permissions;

  final MembershipStatus status;
  final DateTime validFrom;

  /// `null` mientras el vínculo no tenga fecha de término.
  final DateTime? validUntil;

  bool get isActive => status == MembershipStatus.active;

  /// Lee un Vinculo. Devuelve `null` si no cumple el contrato. Tolera
  /// campos nuevos.
  static RanchMember? tryParse(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['id'];
    final version = json['version'];
    final userId = json['user_id'];
    final profile = json['profile'];
    final status = json['status'];
    final permissions = _readCodes(json['permissions']);
    final validFrom = _readInstant(json['valid_from']);
    final rawUntil = json['valid_until'];
    final validUntil = rawUntil == null ? null : _readInstant(rawUntil);
    if (!_isUuid(id) ||
        !_isVersion(version) ||
        !_isUuid(userId) ||
        profile is! String ||
        profile.isEmpty ||
        status is! String ||
        permissions == null ||
        validFrom == null ||
        (rawUntil != null && validUntil == null)) {
      return null;
    }
    return RanchMember(
      id: (id as String).toLowerCase(),
      version: version as int,
      userId: (userId as String).toLowerCase(),
      displayName: switch (json['nombre']) {
        final String name when name.trim().isNotEmpty => name.trim(),
        _ => null,
      },
      profile: profile,
      permissions: permissions,
      status: MembershipStatus.fromCode(status),
      validFrom: validFrom,
      validUntil: validUntil,
    );
  }
}

/// Límites de un perfil versionado (`GET permission-profiles/`).
final class PermissionProfile {
  PermissionProfile({
    required this.code,
    required this.version,
    required Iterable<String> permissions,
  }) : permissions = Set.unmodifiable(permissions);

  final String code;
  final String version;

  /// Facultades máximas del perfil. Consultarlas no concede ninguna.
  final Set<String> permissions;
}

/// Perfiles versionados que entrega el servidor.
///
/// DOC-002 dice «seis perfiles versionados y límites consultables» sin fijar
/// la forma del objeto; se lee la que entrega OviAPI: `code`, `version` y
/// `permissions`.
final class PermissionProfiles {
  PermissionProfiles(Iterable<PermissionProfile> profiles)
    : _byCode = {
        for (final profile in profiles)
          if (_newest(profiles, profile)) profile.code: profile,
      };

  final Map<String, PermissionProfile> _byCode;

  /// Límites vigentes de [profile], o `null` si el servidor no lo describe.
  /// Sin límites conocidos no se ofrece ninguna facultad.
  Set<String>? limitsFor(String profile) => _byCode[profile]?.permissions;

  /// Si un perfil viene en varias versiones, vale la más reciente.
  static bool _newest(
    Iterable<PermissionProfile> all,
    PermissionProfile candidate,
  ) => !all.any(
    (other) =>
        other.code == candidate.code &&
        _compareVersions(other.version, candidate.version) > 0,
  );

  static int _compareVersions(String a, String b) {
    final left = a.split('.').map(int.tryParse).toList();
    final right = b.split('.').map(int.tryParse).toList();
    for (var i = 0; i < left.length || i < right.length; i++) {
      final l = i < left.length ? (left[i] ?? 0) : 0;
      final r = i < right.length ? (right[i] ?? 0) : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }

  /// Lee la lista de perfiles. Devuelve `null` si no tiene la forma
  /// esperada.
  static PermissionProfiles? tryParse(Object? json) {
    if (json is! List<Object?>) return null;
    final profiles = <PermissionProfile>[];
    for (final item in json) {
      if (item is! Map<String, Object?>) return null;
      final code = item['code'];
      final version = item['version'];
      final permissions = _readCodes(item['permissions']);
      if (code is! String ||
          code.isEmpty ||
          version is! String ||
          version.isEmpty ||
          permissions == null) {
        return null;
      }
      profiles.add(
        PermissionProfile(
          code: code,
          version: version,
          permissions: permissions,
        ),
      );
    }
    return PermissionProfiles(profiles);
  }
}

/// Etiqueta en español de una facultad de DOC-002 (1.6.1, «Permisos
/// utilizados»), o `null` si esta versión no conoce el código.
///
/// Un código sin etiqueta nunca se muestra tal cual ni puede concederse
/// desde la aplicación.
String? permissionLabel(String code) => _permissionLabels[code];

/// Códigos con etiqueta, en el orden en que se presentan.
List<String> get knownPermissionCodes =>
    List.unmodifiable(_permissionLabels.keys);

const Map<String, String> _permissionLabels = {
  'ranch.read': 'Consultar el rancho',
  'vinculo.read': 'Consultar accesos del rancho',
  'vinculo.manage_workers': 'Administrar trabajadores',
  'vinculo.manage_vets': 'Administrar accesos veterinarios',
  'vinculo.invite_co_owner': 'Invitar a otro dueño',
  'vinculo.revoke_co_owner': 'Gestionar el acceso de otro dueño',
  'animal.read': 'Consultar ovinos e inventario',
  'animal.capture': 'Registrar ovinos',
  'animal.edit_direct': 'Editar fichas autorizadas',
  'birth.read': 'Consultar nacimientos',
  'birth.capture': 'Registrar partos',
  'measurement.read': 'Consultar mediciones',
  'measurement.capture': 'Registrar mediciones',
  'health.read': 'Consultar la cartilla sanitaria',
  'health.validate_clinical': 'Validar registros clínicos autorizados',
  'nutrition.read': 'Consultar nutrición',
  'nutrition.manage_draft': 'Gestionar borradores de nutrición',
  'movement.read': 'Consultar movimientos y ofertas',
  'movement.draft': 'Preparar movimientos y ofertas',
  'movement.confirm': 'Confirmar movimientos y ofertas',
  'animals.view': 'Consultar animales e inventario',
  'animals.create': 'Registrar animales',
  'animals.edit': 'Editar fichas de animales',
  'reproduction.capture': 'Capturar partos y eventos reproductivos',
  'weights.capture': 'Capturar pesos',
  'weaning.capture': 'Capturar destetes',
  'weaning.configure': 'Configurar el destete y sus avisos',
  'health.capture': 'Capturar eventos sanitarios',
  'health.edit': 'Corregir y validar registros sanitarios',
  'isolation.manage': 'Aislar y reintegrar animales',
  'nutrition.view': 'Consultar fórmulas y dietas',
  'nutrition.manage': 'Gestionar ingredientes, precios y fórmulas',
  'nutrition.validate': 'Validar perfiles y fórmulas como profesional',
  'finance.view': 'Consultar finanzas',
  'finance.capture': 'Capturar ingresos y egresos',
  'finance.close': 'Cerrar periodos financieros',
  'movements.prepare': 'Preparar ventas y transferencias',
  'movements.confirm': 'Confirmar ventas y transferencias',
  'commercial.prepare': 'Preparar ofertas comerciales',
  'commercial.publish': 'Publicar ofertas comerciales',
  'members.manage': 'Administrar personas y permisos',
  'corrections.request': 'Solicitar correcciones',
  'corrections.review': 'Revisar solicitudes de corrección',
  'data.import': 'Importar datos desde Excel',
  'data.export': 'Exportar datos a Excel',
};

/// Ordena [codes] como se presentan: primero los conocidos, en el orden del
/// catálogo; después los desconocidos, por código.
List<String> sortPermissions(Iterable<String> codes) {
  final known = [
    for (final code in _permissionLabels.keys)
      if (codes.contains(code)) code,
  ];
  final unknown =
      codes
          .where((code) => !_permissionLabels.containsKey(code))
          .toSet()
          .toList()
        ..sort();
  return [...known, ...unknown];
}

/// Normaliza el teléfono capturado para invitar (`telefono`, E.164).
///
/// Quita espacios, guiones y paréntesis de captura. Exige `+` y código de
/// país: nunca se supone un país. Devuelve `null` si no es un número
/// internacional de hasta 15 dígitos.
String? normalizeInvitationPhone(String input) {
  final compact = input.replaceAll(RegExp(r'[\s\-()]'), '');
  return _e164.hasMatch(compact) ? compact : null;
}

/// Longitud mínima y máxima del tipo Motivo (1.6.2) en cancelaciones,
/// cambios de permisos y revocaciones.
const int reasonMinLength = 10;
const int reasonMaxLength = 1000;

/// Problema de un motivo capturado, o `null` si es válido. El texto se
/// evalúa recortado, como lo envía la aplicación.
String? reasonProblem(String input, {bool required = true}) {
  final text = input.trim();
  if (text.isEmpty) {
    return required ? 'Escribe el motivo.' : null;
  }
  if (text.length < reasonMinLength) {
    return 'Escribe al menos $reasonMinLength caracteres.';
  }
  if (text.length > reasonMaxLength) {
    return 'Escribe como máximo $reasonMaxLength caracteres.';
  }
  return null;
}

final RegExp _e164 = RegExp(r'^\+[1-9][0-9]{1,14}$');

final RegExp _uuid = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{12}$',
);

/// Instante RFC 3339 con zona obligatoria (tipo Instante).
final RegExp _instant = RegExp(
  r'^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])[Tt]'
  r'([01]\d|2[0-3]):[0-5]\d:([0-5]\d|60)(\.\d+)?'
  r'([Zz]|[+-]([01]\d|2[0-3]):[0-5]\d)$',
);

/// Entero de 32 bits con signo más grande: tope de `version`.
const int _maxVersion = 2147483647;

bool _isUuid(Object? value) => value is String && _uuid.hasMatch(value);

/// Indica si [value] tiene forma de UUID. Las rutas solo se arman con
/// identificadores que la cumplen.
bool isResourceId(String value) => _uuid.hasMatch(value);

bool _isVersion(Object? value) =>
    value is int && value >= 1 && value <= _maxVersion;

DateTime? _readInstant(Object? value) =>
    value is String && value.length <= 35 && _instant.hasMatch(value)
    ? DateTime.tryParse(value)
    : null;

/// Lista de códigos sin repetidos ni vacíos, o `null` si no lo es.
List<String>? _readCodes(Object? value) {
  if (value is! List<Object?>) return null;
  final codes = <String>[];
  for (final item in value) {
    if (item is! String || item.isEmpty || codes.contains(item)) return null;
    codes.add(item);
  }
  return codes;
}
