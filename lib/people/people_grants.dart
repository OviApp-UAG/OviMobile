/// Qué puede hacer la cuenta con las personas de un rancho.
///
/// Todo se decide con la concesión individual que el servidor entregó para
/// ese vínculo, nunca con el perfil a secas, y es solo para la interfaz: el
/// servidor vuelve a comprobarlo en cada solicitud (ADR-004, «Ocultar un
/// botón solo ayuda a la interfaz; el servidor verifica siempre»).
///
/// El catálogo de API-009 distingue los permisos por perfil de destino.
library;

import '../session/session_models.dart';
import 'people_models.dart';

/// Permiso de las sesiones anteriores al catálogo por perfil.
const String membersManagePermission = 'members.manage';

bool _can(RanchMembership? membership, String grant) =>
    membership != null &&
    membership.isActive &&
    (membership.permissions.contains(membersManagePermission) ||
        (membership.profile == 'OWNER' &&
            membership.permissions.contains(grant)));

String _grantFor(String profile, {required bool invite}) => switch (profile) {
  'WORKER' => 'vinculo.manage_workers',
  'PRIVATE_VET' ||
  'PRIVATE_VETERINARIAN' ||
  'ASSOCIATION_VET' ||
  'ASSOCIATION_VETERINARIAN' => 'vinculo.manage_vets',
  'OWNER' => invite ? 'vinculo.invite_co_owner' : 'vinculo.revoke_co_owner',
  _ => '',
};

bool canManagePeople(RanchMembership? membership) =>
    canReadRanchPeople(membership) || invitableProfiles(membership).isNotEmpty;

bool canReadRanchPeople(RanchMembership? membership) =>
    _can(membership, 'vinculo.read');

bool canInviteProfile(RanchMembership? membership, String profile) {
  final grant = _grantFor(profile, invite: true);
  return grant.isNotEmpty &&
      _can(membership, grant) &&
      (profile != 'OWNER' || membership?.profile == 'OWNER');
}

bool _canManageProfile(RanchMembership? membership, String profile) {
  final grant = _grantFor(profile, invite: false);
  return grant.isNotEmpty && _can(membership, grant);
}

/// Por qué una facultad se ofrece o no al invitar o al ajustar permisos.
enum PermissionOffer {
  /// Está dentro del perfil y quien concede puede otorgarla.
  available,

  /// Está dentro del perfil, pero quien concede no la tiene: «Nadie puede
  /// … conceder facultades que no posee» (REGLAS_DE_NEGOCIO 2.2).
  notHeldByGrantor,

  /// Esta versión no conoce el código: no se puede explicar, así que no se
  /// ofrece.
  unknownCode,
}

/// Facultades que el perfil [targetProfile] admite y si [grantor] puede
/// concederlas, en el orden en que se presentan.
///
/// - Nada fuera de los límites vigentes del perfil ([profiles]): un permiso
///   que el perfil ya no permite no se ofrece ni se conserva. Lo que el
///   vínculo ya tiene dentro de esos límites sí se conserva, aunque quien
///   edita no pueda concederlo: conservar no es conceder.
/// - Para dueño y trabajador, solo lo que [grantor] tiene en este rancho.
/// - Para los perfiles veterinarios, los límites del perfil: sus facultades
///   profesionales no son del dueño que invita, sino del perfil y de la
///   acreditación que el servidor revisa al aceptar (así lo aplica OviAPI en
///   API-009).
/// - Sin límites conocidos para el perfil, no se ofrece nada.
Map<String, PermissionOffer> permissionOffers({
  required RanchMembership grantor,
  required String targetProfile,
  required PermissionProfiles profiles,
}) {
  final limits = profiles.limitsFor(targetProfile);
  if (limits == null || !canInviteProfile(grantor, targetProfile)) {
    return const {};
  }
  final professional = veterinarianProfiles.contains(targetProfile);
  return {
    for (final code in sortPermissions(limits))
      code: permissionLabel(code) == null
          ? PermissionOffer.unknownCode
          : professional || grantor.permissions.contains(code)
          ? PermissionOffer.available
          : PermissionOffer.notHeldByGrantor,
  };
}

/// Perfiles que [grantor] puede invitar, en el orden en que se ofrecen.
///
/// «Solo un dueño invita a otro dueño» (REGLAS_DE_NEGOCIO 2.2, RF-04): la
/// regla habla del perfil de quien invita, así que el perfil dueño solo se
/// ofrece a un vínculo de dueño. Lo demás depende de la concesión.
List<String> invitableProfiles(RanchMembership? grantor) {
  return [
    for (final profile in ranchInvitableProfiles)
      if (canInviteProfile(grantor, profile)) profile,
  ];
}

/// Compara dos identificadores de cuenta sin distinguir mayúsculas (el
/// servidor devuelve los UUID en minúsculas).
bool sameAccount(String a, String b) => a.toLowerCase() == b.toLowerCase();

/// Qué puede hacer la cuenta con un vínculo de la lista.
enum MemberAction {
  /// Puede hacerlo.
  allowed,

  /// La cuenta no administra personas en este rancho.
  notGranted,

  /// Es el vínculo de la propia cuenta: nadie cambia sus propios permisos
  /// ni se retira a sí mismo desde aquí (RF-04, «autoelevar privilegios»).
  ownLink,

  /// El vínculo ya no está activo.
  notActive,

  /// Es el dueño oficial: ningún codueño puede retirarlo
  /// (REGLAS_DE_NEGOCIO 2.2).
  officialOwner,

  /// Retirar a un codueño es solo del dueño oficial, y esta cuenta no lo
  /// es.
  onlyOfficialOwner,

  /// No se pudo confirmar quién es el dueño oficial: por omisión, no se
  /// ofrece retirar a un dueño.
  officialOwnerUnknown,
}

/// Si la cuenta [accountId] puede ajustar los permisos de [member].
///
/// Con un dueño aplica la misma regla que para retirarlo: quitarle sus
/// facultades (por ejemplo, la de administrar personas) sería retirarlo de
/// hecho, y «solo el oficial puede retirar un codueño. Un codueño no puede
/// retirar al oficial ni a otros codueños» (REGLAS_DE_NEGOCIO 2.2).
MemberAction canEditPermissions({
  required RanchMembership? grantor,
  required String accountId,
  required RanchMember member,
  required String? officialOwnerId,
}) {
  if (!canInviteProfile(grantor, member.profile)) {
    return MemberAction.notGranted;
  }
  if (sameAccount(member.userId, accountId)) return MemberAction.ownLink;
  if (!member.isActive) return MemberAction.notActive;
  return _ownerRule(accountId, member, officialOwnerId);
}

/// Regla de los dueños: al oficial nadie lo toca, y a un codueño solo el
/// oficial. Para los demás perfiles no restringe nada.
MemberAction _ownerRule(
  String accountId,
  RanchMember member,
  String? officialOwnerId,
) {
  if (officialOwnerId != null && sameAccount(member.userId, officialOwnerId)) {
    return MemberAction.officialOwner;
  }
  if (member.profile == 'OWNER') {
    if (officialOwnerId == null) return MemberAction.officialOwnerUnknown;
    if (!sameAccount(accountId, officialOwnerId)) {
      return MemberAction.onlyOfficialOwner;
    }
  }
  return MemberAction.allowed;
}

/// Si la cuenta [accountId] puede retirar el acceso de [member].
///
/// [officialOwnerId] es la cuenta del dueño oficial del rancho, o `null` si
/// no se pudo consultar.
MemberAction canRevoke({
  required RanchMembership? grantor,
  required String accountId,
  required RanchMember member,
  required String? officialOwnerId,
}) {
  if (!_canManageProfile(grantor, member.profile)) {
    return MemberAction.notGranted;
  }
  if (sameAccount(member.userId, accountId)) return MemberAction.ownLink;
  if (!member.isActive) return MemberAction.notActive;
  if (officialOwnerId != null && sameAccount(member.userId, officialOwnerId)) {
    return MemberAction.officialOwner;
  }
  if (member.profile == 'OWNER') {
    if (officialOwnerId == null) return MemberAction.officialOwnerUnknown;
    if (!sameAccount(accountId, officialOwnerId)) {
      return MemberAction.onlyOfficialOwner;
    }
  }
  return MemberAction.allowed;
}
