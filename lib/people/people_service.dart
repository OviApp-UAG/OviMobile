/// Puerto de personas, invitaciones y permisos. La interfaz depende de este
/// contrato, no de cómo se cumple.
///
/// Implementación: `ApiPeopleService` (`api_people_service.dart`), contra
/// las rutas de `CONTRATOS_API.md` 1.6.3 y 1.6.4. Las pruebas usan dobles
/// propios.
///
/// Todas estas acciones son en línea (REGLAS_DE_NEGOCIO 4.1: «Invitación,
/// aceptación, permisos… se realiza expresamente en línea»): nada de este
/// módulo entra en la cola offline.
library;

import '../api/api_result.dart';
import '../api/operation_receipts.dart';
import '../api/user_messages.dart';
import '../ranches/ranch_models.dart';
import 'people_models.dart';

/// Acción de escritura sobre personas.
enum PeopleOperationKind {
  /// `POST R/invitations/`.
  invite('invite'),

  /// `POST R/invitations/{id}/cancel/`.
  cancelInvitation('cancel_invitation'),

  /// `POST R/invitations/{id}/resend/`.
  resendInvitation('resend_invitation'),

  /// `PATCH R/members/{id}/permissions/`.
  changePermissions('change_permissions'),

  /// `POST R/members/{id}/revoke/`.
  revokeMember('revoke_member'),

  /// `POST invitations/{id}/accept/`.
  acceptInvitation('accept_invitation'),

  /// `POST invitations/{id}/reject/`.
  rejectInvitation('reject_invitation');

  const PeopleOperationKind(this.storageName);

  /// Nombre con el que se guarda en el teléfono.
  final String storageName;

  static PeopleOperationKind? fromStorage(Object? name) {
    for (final kind in values) {
      if (kind.storageName == name) return kind;
    }
    return null;
  }
}

/// Intención de escritura con su contenido congelado (ADR-005): «Al empezar
/// el envío se congela el contenido: un reintento conserva identificador y
/// datos».
///
/// Se construye con los constructores con nombre, uno por acción, que
/// reciben exactamente lo que cada ruta admite.
final class PeopleOperation {
  PeopleOperation._({
    required this.operationId,
    required this.kind,
    this.ranchId,
    this.ranchName,
    this.resourceId,
    this.baseVersion,
    this.phone,
    this.profile,
    List<String>? permissions,
    this.reason,
  }) : permissions = permissions == null
           ? null
           : List.unmodifiable(permissions);

  /// Invita a [phone] (E.164) al rancho con [profile] y [permissions].
  PeopleOperation.invite({
    required String operationId,
    required String ranchId,
    required String ranchName,
    required String phone,
    required String profile,
    required List<String> permissions,
  }) : this._(
         operationId: operationId,
         kind: PeopleOperationKind.invite,
         ranchId: ranchId,
         ranchName: ranchName,
         phone: phone,
         profile: profile,
         permissions: permissions,
       );

  /// Cancela la invitación pendiente [invitation]. [reason] es obligatorio.
  PeopleOperation.cancelInvitation({
    required String operationId,
    required String ranchId,
    required String ranchName,
    required RanchInvitation invitation,
    required String reason,
  }) : this._(
         operationId: operationId,
         kind: PeopleOperationKind.cancelInvitation,
         ranchId: ranchId,
         ranchName: ranchName,
         resourceId: invitation.id,
         baseVersion: invitation.version,
         phone: invitation.phone,
         profile: invitation.profile,
         reason: reason,
       );

  /// Reenvía [invitation] con nueva vigencia.
  PeopleOperation.resendInvitation({
    required String operationId,
    required String ranchId,
    required String ranchName,
    required RanchInvitation invitation,
  }) : this._(
         operationId: operationId,
         kind: PeopleOperationKind.resendInvitation,
         ranchId: ranchId,
         ranchName: ranchName,
         resourceId: invitation.id,
         baseVersion: invitation.version,
         phone: invitation.phone,
         profile: invitation.profile,
       );

  /// Fija la lista explícita de permisos de [member]. [reason] es
  /// obligatorio.
  PeopleOperation.changePermissions({
    required String operationId,
    required String ranchId,
    required String ranchName,
    required RanchMember member,
    required List<String> permissions,
    required String reason,
  }) : this._(
         operationId: operationId,
         kind: PeopleOperationKind.changePermissions,
         ranchId: ranchId,
         ranchName: ranchName,
         resourceId: member.id,
         baseVersion: member.version,
         profile: member.profile,
         permissions: permissions,
         reason: reason,
       );

  /// Retira el acceso de [member]. [reason] es obligatorio.
  PeopleOperation.revokeMember({
    required String operationId,
    required String ranchId,
    required String ranchName,
    required RanchMember member,
    required String reason,
  }) : this._(
         operationId: operationId,
         kind: PeopleOperationKind.revokeMember,
         ranchId: ranchId,
         ranchName: ranchName,
         resourceId: member.id,
         baseVersion: member.version,
         profile: member.profile,
         reason: reason,
       );

  /// Acepta la invitación [invitation] dirigida a la cuenta.
  PeopleOperation.acceptInvitation({
    required String operationId,
    required RanchInvitation invitation,
  }) : this._(
         operationId: operationId,
         kind: PeopleOperationKind.acceptInvitation,
         ranchId: invitation.ranchId,
         resourceId: invitation.id,
         baseVersion: invitation.version,
         profile: invitation.profile,
       );

  /// Rechaza la invitación [invitation]. [reason] es opcional.
  PeopleOperation.rejectInvitation({
    required String operationId,
    required RanchInvitation invitation,
    String? reason,
  }) : this._(
         operationId: operationId,
         kind: PeopleOperationKind.rejectInvitation,
         ranchId: invitation.ranchId,
         resourceId: invitation.id,
         baseVersion: invitation.version,
         profile: invitation.profile,
         reason: reason,
       );

  /// Identificador de la intención. Todo reintento lo conserva.
  final String operationId;
  final PeopleOperationKind kind;

  /// Rancho de la acción. En aceptar y rechazar es el de la invitación, si
  /// el servidor lo informó; no forma parte de la ruta.
  final String? ranchId;

  /// Nombre del rancho para describir la acción pendiente. No se envía.
  final String? ranchName;

  /// Invitación o vínculo sobre el que se actúa; `null` al invitar.
  final String? resourceId;

  /// Versión del recurso al confirmar la acción; `null` al invitar.
  final int? baseVersion;

  /// Teléfono invitado. Solo se envía al invitar; en cancelar y reenviar
  /// sirve para describir la acción pendiente.
  final String? phone;

  /// Perfil ofrecido o del vínculo. Solo se envía al invitar.
  final String? profile;

  /// Lista explícita de permisos. Se envía al invitar y al cambiar permisos.
  final List<String>? permissions;

  /// Motivo, ya recortado.
  final String? reason;

  /// La acción es del área de cuenta (destinatario), no de un rancho.
  bool get isAccountScoped =>
      kind == PeopleOperationKind.acceptInvitation ||
      kind == PeopleOperationKind.rejectInvitation;

  /// Recurso al que afecta. Mientras una operación sobre un destino no
  /// tenga resultado, no se inicia otra sobre el mismo destino.
  String get targetKey => switch (kind) {
    PeopleOperationKind.invite => 'invite:$ranchId:$phone',
    PeopleOperationKind.cancelInvitation ||
    PeopleOperationKind.resendInvitation ||
    PeopleOperationKind.acceptInvitation ||
    PeopleOperationKind.rejectInvitation => 'invitation:$resourceId',
    PeopleOperationKind.changePermissions ||
    PeopleOperationKind.revokeMember => 'member:$resourceId',
  };

  /// Cuerpo JSON de la solicitud: solo los campos que la ruta admite, con
  /// `operation_id` y, salvo al invitar, `base_version` (1.6.1,
  /// «Escrituras»).
  Map<String, Object?> toRequestBody() => {
    'operation_id': operationId,
    'base_version': ?baseVersion,
    if (kind == PeopleOperationKind.invite) ...{
      'telefono': phone,
      'profile': profile,
      'permissions': permissions,
    },
    if (kind == PeopleOperationKind.changePermissions)
      'permissions': permissions,
    'motivo': ?reason,
  };

  /// Forma en que se guarda en el teléfono.
  Map<String, Object?> toStorage() => {
    'operation_id': operationId,
    'kind': kind.storageName,
    'ranch_id': ranchId,
    'ranch_name': ranchName,
    'resource_id': resourceId,
    'base_version': baseVersion,
    'phone': phone,
    'profile': profile,
    'permissions': permissions,
    'reason': reason,
  };

  /// Lee lo guardado por [toStorage]. Devuelve `null` si no tiene esa
  /// forma: una entrada ilegible no se interpreta a medias.
  static PeopleOperation? fromStorage(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final operationId = json['operation_id'];
    final kind = PeopleOperationKind.fromStorage(json['kind']);
    final ranchId = json['ranch_id'];
    final ranchName = json['ranch_name'];
    final resourceId = json['resource_id'];
    final baseVersion = json['base_version'];
    final phone = json['phone'];
    final profile = json['profile'];
    final rawPermissions = json['permissions'];
    final reason = json['reason'];
    if (operationId is! String ||
        kind == null ||
        ranchId is! String? ||
        ranchName is! String? ||
        resourceId is! String? ||
        baseVersion is! int? ||
        phone is! String? ||
        profile is! String? ||
        reason is! String? ||
        (rawPermissions != null &&
            (rawPermissions is! List<Object?> ||
                rawPermissions.any((item) => item is! String)))) {
      return null;
    }
    final isInvite = kind == PeopleOperationKind.invite;
    final needsPermissions =
        isInvite || kind == PeopleOperationKind.changePermissions;
    final accountScoped =
        kind == PeopleOperationKind.acceptInvitation ||
        kind == PeopleOperationKind.rejectInvitation;
    if ((isInvite
            ? phone == null || profile == null
            : resourceId == null || baseVersion == null) ||
        (!accountScoped && ranchId == null) ||
        (needsPermissions != (rawPermissions != null))) {
      return null;
    }
    return PeopleOperation._(
      operationId: operationId,
      kind: kind,
      ranchId: ranchId,
      ranchName: ranchName,
      resourceId: resourceId,
      baseVersion: baseVersion,
      phone: phone,
      profile: profile,
      permissions: (rawPermissions as List<Object?>?)?.cast<String>(),
      reason: reason,
    );
  }
}

/// Lecturas y escrituras de personas en nombre de la cuenta en sesión.
///
/// Ningún método lanza por fallos de comunicación: los informan en su
/// resultado.
abstract interface class PeopleService {
  /// Vínculos del rancho (`GET R/members/`, ADR-003).
  Future<PeopleListResult<RanchMember>> listMembers(
    String ranchId, {
    int page = 1,
  });

  /// Invitaciones emitidas por el rancho (`GET R/invitations/`).
  Future<PeopleListResult<RanchInvitation>> listRanchInvitations(
    String ranchId, {
    int page = 1,
  });

  /// Invitaciones dirigidas a la cuenta (`GET invitations/`).
  Future<PeopleListResult<RanchInvitation>> listOwnInvitations({int page = 1});

  /// Límites vigentes de los perfiles (`GET permission-profiles/`).
  Future<PermissionProfilesResult> loadPermissionProfiles();

  /// Rancho y, si el servidor lo informa, su dueño oficial (`GET R/`).
  Future<RanchDetailResult> loadRanch(String ranchId);

  /// Envía [operation] una sola vez. No reintenta: la consulta del acuse y
  /// el reenvío con el mismo `operation_id` los decide
  /// `PendingPeopleOperations`.
  Future<PeopleWriteResult> send(PeopleOperation operation);

  /// Consulta el acuse de [operationId]
  /// (`GET sync/operations/{operation_id}/`, ADR-005).
  Future<ReceiptLookupResult> lookupReceipt(String operationId);
}

/// Resultado de consultar una lista.
sealed class PeopleListResult<T> {
  const PeopleListResult();
}

/// Página leída conforme al contrato.
final class PeopleListLoaded<T> extends PeopleListResult<T> {
  PeopleListLoaded({
    required List<T> items,
    required this.page,
    required this.hasNext,
  }) : items = List.unmodifiable(items);

  final List<T> items;
  final int page;

  /// Hay más páginas después de esta.
  final bool hasNext;
}

/// No se pudo leer. Una consulta no cambia datos.
final class PeopleReadFailed<T> extends PeopleListResult<T>
    implements PermissionProfilesResult, RanchDetailResult {
  const PeopleReadFailed({
    required this.message,
    this.denied = false,
    this.supportReference,
  });

  final UserMessage message;

  /// El servidor negó la consulta (403) o no muestra el recurso (404).
  final bool denied;
  final String? supportReference;
}

/// Resultado de consultar los perfiles versionados.
sealed class PermissionProfilesResult {
  const PermissionProfilesResult();
}

final class PermissionProfilesLoaded extends PermissionProfilesResult {
  const PermissionProfilesLoaded(this.profiles);

  final PermissionProfiles profiles;
}

/// Resultado de consultar un rancho.
sealed class RanchDetailResult {
  const RanchDetailResult();
}

final class RanchDetailLoaded extends RanchDetailResult {
  const RanchDetailLoaded({required this.ranch, this.officialOwnerId});

  final RanchRecord ranch;

  /// Cuenta del dueño oficial (`official_owner_id`). **No es un campo del
  /// tipo Rancho de DOC-002**: OviAPI lo entrega hoy a quien administra el
  /// rancho. `null` si no viene; entonces no se ofrece retirar a un dueño.
  final String? officialOwnerId;
}

/// Resultado de enviar una escritura.
sealed class PeopleWriteResult {
  const PeopleWriteResult();
}

/// La acción quedó aplicada.
final class PeopleWriteApplied extends PeopleWriteResult {
  const PeopleWriteApplied({
    this.invitation,
    this.member,
    this.confirmedByReceipt = false,
  });

  /// Invitación resultante, si la acción fue sobre una invitación y la
  /// respuesta la trae.
  final RanchInvitation? invitation;

  /// Vínculo resultante: el modificado o retirado, o el creado al aceptar.
  final RanchMember? member;

  /// El resultado consta por el acuse de la operación, no por la respuesta
  /// del envío: se sabe que se aplicó, pero no se tiene el recurso. Hay que
  /// volver a consultar las listas.
  final bool confirmedByReceipt;
}

/// El servidor rechazó los datos (`400 VALIDATION_ERROR`).
final class PeopleWriteRejected extends PeopleWriteResult {
  const PeopleWriteRejected({
    required this.fieldMessages,
    this.generalMessages = const [],
  });

  /// Explicación por campo del contrato (`telefono`, `profile`,
  /// `permissions`, `motivo`).
  final Map<String, String> fieldMessages;

  /// Explicaciones que no corresponden a un campo del formulario.
  final List<String> generalMessages;
}

/// Arma el rechazo de validación a partir de un error de ADR-002.
PeopleWriteRejected peopleRejectedFrom({
  required String message,
  required List<ApiErrorDetail> details,
}) {
  const fields = {'telefono', 'profile', 'permissions', 'motivo'};
  final byField = <String, List<String>>{};
  final general = <String>[];
  for (final detail in details) {
    final field = detail.field;
    final target = field != null && fields.contains(field)
        ? byField.putIfAbsent(field, () => <String>[])
        : general;
    if (!target.contains(detail.message)) {
      target.add(detail.message);
    }
  }
  if (byField.isEmpty && general.isEmpty) {
    general.add(message);
  }
  return PeopleWriteRejected(
    fieldMessages: Map.unmodifiable({
      for (final MapEntry(:key, :value) in byField.entries)
        key: value.join('\n'),
    }),
    generalMessages: List.unmodifiable(general),
  );
}

/// Qué dice un [PeopleWriteFailed] sobre el envío que lo recibió.
enum PeopleFailureKind {
  /// No se sabe si el servidor aplicó la acción: sin conexión a media
  /// solicitud, tiempo agotado, 5xx o respuesta fuera de contrato. La
  /// operación queda en duda y nunca se afirma que «no se aplicó».
  outcomeUnknown,

  /// El servidor no procesó la solicitud (401 o 429).
  notProcessed,

  /// 403: la cuenta no tiene esa facultad.
  denied,

  /// 404: el recurso no existe o ya no es visible para la cuenta.
  notFound,

  /// 409 `STATE_CONFLICT`: el estado actual no admite la acción (por
  /// ejemplo, la invitación ya no está pendiente).
  stateConflict,

  /// 409 `VERSION_CONFLICT`: alguien cambió el recurso antes.
  versionConflict,

  /// 409 `IDEMPOTENCY_CONFLICT`: el identificador ya se usó con otro
  /// contenido.
  idempotencyConflict,

  /// Otro 4xx: rechazo conocido de este envío.
  otherRejection,

  /// No se pudo consultar el acuse de la operación en duda. No se reenvió
  /// nada.
  resultUnavailable,

  /// El acuse dice que la operación sigue en revisión.
  underReview,

  /// El acuse dice que la operación se registró con rechazo o conflicto.
  settledByReceipt,

  /// La intención no pudo guardarse en el teléfono, así que no se envió.
  notSent,
}

/// La acción no quedó aplicada con este envío, y no fue por los datos.
final class PeopleWriteFailed extends PeopleWriteResult {
  const PeopleWriteFailed({
    required this.message,
    required this.kind,
    this.supportReference,
    this.durable = false,
  });

  /// Qué ocurrió y qué hacer, en lenguaje llano.
  final UserMessage message;
  final PeopleFailureKind kind;
  final String? supportReference;

  /// La respuesta trae el acuse de esta operación (`meta.receipt`): el
  /// rechazo o conflicto es su resultado durable (ADR-005), no solo el de
  /// este envío.
  final bool durable;
}
