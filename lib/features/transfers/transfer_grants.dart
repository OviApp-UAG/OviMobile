/// Qué puede hacer la cuenta con las transferencias del rancho activo
/// (MOB-037).
///
/// Todo se decide con la concesión individual que el servidor entregó para
/// el vínculo de ese rancho; las acciones que el contrato reserva a un
/// dueño exigen además el perfil de dueño. Es solo para la interfaz: el
/// servidor vuelve a comprobarlo en cada solicitud (ADR-004, «Ocultar un
/// botón solo ayuda a la interfaz; el servidor verifica siempre»).
///
/// Es el único lugar donde se nombran las concesiones. DOC-002 (1.6.1) las
/// llama `movements.prepare` y `movements.confirm`; el catálogo de OviAPI
/// (API-009, `apps/accounts/access_policy.py`) usa hoy `movement.read`,
/// `movement.draft`, `movement.confirm` y `movement.accept`. Mientras el
/// equipo no unifique el vocabulario, vale el del contrato (ver
/// `docs/MOB-037.md`, «Dudas»).
library;

import '../../session/session_models.dart';

/// Preparar un borrador de transferencia (`POST R/transfers/`, DOC-002
/// 1.6.9). La tiene el trabajador habilitado y el dueño.
const String movementsPreparePermission = 'movements.prepare';

/// Confirmar como dueño del origen (`POST R/transfers/{id}/confirm/`).
///
/// DOC-002 no nombra una concesión para cancelar, aceptar ni rechazar: las
/// asigna al «Dueño origen» y al «Dueño destino». Se exige esta misma
/// concesión de dueño confirmador en el rancho de la acción (decisión
/// conservadora, declarada como duda).
const String movementsConfirmPermission = 'movements.confirm';

/// Código de perfil de dueño (`profile` del vínculo).
const String ownerProfile = 'OWNER';

bool _active(RanchMembership? membership) =>
    membership != null && membership.isActive;

/// La cuenta puede consultar las transferencias del rancho de
/// [membership]: REGLAS 2.3, «Miembros con permiso de movimiento».
bool canConsultTransfers(RanchMembership? membership) =>
    _active(membership) &&
    (membership!.permissions.contains(movementsPreparePermission) ||
        membership.permissions.contains(movementsConfirmPermission));

/// La cuenta puede preparar un borrador desde el rancho de [membership].
bool canPrepareTransfer(RanchMembership? membership) =>
    _active(membership) &&
    membership!.permissions.contains(movementsPreparePermission);

/// La cuenta actúa como dueño confirmador en el rancho de [membership]:
/// confirma o cancela en el origen; acepta o rechaza en el destino.
bool canDecideAsOwner(RanchMembership? membership) =>
    _active(membership) &&
    membership!.profile == ownerProfile &&
    membership.permissions.contains(movementsConfirmPermission);
