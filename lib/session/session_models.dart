/// Modelos mínimos del contexto de cuenta y rancho.
///
/// Siguen los tipos compartidos Usuario, Rancho y Vinculo de
/// `CONTRATOS_API.md`, limitados a los campos que la interfaz usa hoy.
library;

/// Cuenta de la persona que usa la aplicación (tipo Usuario del contrato).
final class Account {
  const Account({
    required this.id,
    required this.name,
    this.phoneVerified,
    this.emailVerified,
    this.contactVerificationRequired,
  });

  /// Identificador interno; no se muestra en la interfaz.
  final String id;

  /// Nombre visible (`nombre`).
  final String name;
  final bool? phoneVerified;
  final bool? emailVerified;
  final bool? contactVerificationRequired;

  bool get needsContactVerification =>
      contactVerificationRequired == true &&
      phoneVerified != true &&
      emailVerified != true;
}

/// Rancho al que la cuenta tiene acceso (tipo Rancho del contrato).
final class Ranch {
  const Ranch({required this.id, required this.name});

  /// Identificador interno; no se muestra en la interfaz.
  final String id;

  /// Nombre visible (`nombre`).
  final String name;
}

/// Estado de un vínculo (`status` del contrato: `ACTIVE`/`REVOKED`).
enum MembershipStatus {
  active,
  revoked;

  /// Interpreta el código del contrato. Un código no reconocido se trata
  /// como revocado: nunca concede acceso por defecto.
  static MembershipStatus fromCode(String code) =>
      code == 'ACTIVE' ? active : revoked;
}

/// Vínculo de la cuenta con un rancho (tipo Vinculo del contrato).
///
/// Los permisos son los concedidos en ese rancho y solo valen en él.
final class RanchMembership {
  RanchMembership({
    required this.ranch,
    required this.profile,
    required Iterable<String> permissions,
    required this.status,
  }) : permissions = Set.unmodifiable(permissions);

  final Ranch ranch;

  /// Código de perfil (`profile`), por ejemplo `OWNER` o `WORKER`.
  final String profile;

  /// Concesiones efectivas (`permissions`). Vacío significa sin concesiones.
  final Set<String> permissions;

  final MembershipStatus status;

  bool get isActive => status == MembershipStatus.active;
}

/// Etiqueta en español para un código de perfil del contrato.
String profileLabel(String code) {
  return switch (code) {
    'OWNER' => 'Dueño',
    'WORKER' => 'Trabajador',
    'PRIVATE_VETERINARIAN' => 'Veterinario particular',
    'ASSOCIATION_ADMIN' => 'Administrador de asociación',
    'EVALUATOR' => 'Técnico evaluador',
    'ASSOCIATION_VETERINARIAN' => 'Veterinario de asociación',
    _ => 'Perfil no reconocido',
  };
}
