/// Vínculo de una persona con el rancho: sus permisos individuales y el
/// retiro de su acceso (`PATCH R/members/{id}/permissions/` y
/// `POST R/members/{id}/revoke/`, RF-04).
library;

import 'package:material_ui/material_ui.dart';

import '../api/operation_id.dart';
import '../session/session_models.dart';
import '../ui/status_views.dart';
import 'invite_person_page.dart' show PeopleSubmit, PermissionChecklist;
import 'people_grants.dart';
import 'people_models.dart';
import 'people_service.dart';
import 'people_widgets.dart';

/// Etiqueta del botón que revisa el cambio de permisos.
const String reviewPermissionsLabel = 'Revisar cambios';

/// Etiqueta del botón que confirma el cambio de permisos.
const String confirmPermissionsLabel = 'Guardar permisos';

/// Etiqueta del botón que inicia el retiro de acceso.
const String revokeAccessLabel = 'Retirar acceso';

/// Por qué no se ofrece una acción sobre el vínculo, o `null` si se ofrece.
String? memberActionExplanation(MemberAction action, {required bool revoke}) =>
    switch (action) {
      MemberAction.allowed => null,
      MemberAction.notGranted =>
        'Solo quien administra personas en este rancho puede hacerlo.',
      MemberAction.ownLink =>
        revoke
            ? 'Es tu propio acceso: no puedes retirártelo desde aquí.'
            : 'Son tus propios permisos: no puedes cambiártelos tú.',
      MemberAction.notActive => 'Este acceso ya no está activo.',
      MemberAction.officialOwner =>
        'Es el dueño oficial del rancho: nadie puede retirarlo desde aquí.',
      MemberAction.onlyOfficialOwner =>
        'Solo el dueño oficial del rancho puede retirar a otro dueño.',
      MemberAction.officialOwnerUnknown =>
        'No se pudo confirmar quién es el dueño oficial, así que no se '
            'ofrece retirar a un dueño. Actualiza «Personas» e intenta de '
            'nuevo.',
    };

/// Muestra el vínculo [member] y, según lo que la cuenta puede hacer, deja
/// ajustar sus permisos o retirar su acceso.
///
/// Regresa con el [PeopleWriteResult] cuando la acción se aplicó o quedó en
/// duda; los demás resultados se muestran aquí.
class MemberPage extends StatefulWidget {
  const MemberPage({
    super.key,
    required this.ranch,
    required this.grantor,
    required this.accountId,
    required this.member,
    required this.profiles,
    required this.officialOwnerId,
    required this.submit,
    required this.canStart,
  });

  final Ranch ranch;

  /// Vínculo de la cuenta en [ranch].
  final RanchMembership grantor;
  final String accountId;
  final RanchMember member;

  /// Límites de los perfiles, o `null` si no se pudieron consultar: sin
  /// ellos no se ofrece cambiar permisos.
  final PermissionProfiles? profiles;

  /// Cuenta del dueño oficial, o `null` si no se pudo confirmar.
  final String? officialOwnerId;
  final PeopleSubmit submit;
  final bool Function(String targetKey) canStart;

  @override
  State<MemberPage> createState() => _MemberPageState();
}

class _MemberPageState extends State<MemberPage> {
  late final Set<String> _selected;
  StatusPanel? _notice;
  bool _sending = false;

  RanchMember get _member => widget.member;

  @override
  void initState() {
    super.initState();
    // Solo parte de lo que se puede conservar: una facultad que ya no se
    // puede ofrecer no aparece marcada (ver [_notKept]).
    final offers = _offers;
    _selected = {
      for (final code in _member.permissions)
        if (offers[code] == PermissionOffer.available) code,
    };
  }

  Map<String, PermissionOffer> get _offers {
    final profiles = widget.profiles;
    return profiles == null
        ? const {}
        : permissionOffers(
            grantor: widget.grantor,
            targetProfile: _member.profile,
            profiles: profiles,
          );
  }

  /// Permisos que el vínculo tiene y que no se pueden ofrecer en la lista:
  /// el perfil ya no los admite, quien concede no los tiene o esta versión
  /// no los reconoce. No se conservan al guardar: la lista que se envía es
  /// explícita y solo lleva lo que se pudo revisar (RF-04: no «aceptar
  /// permisos ya retirados»).
  List<String> _notKept(Map<String, PermissionOffer> offers) => [
    for (final code in _member.permissions)
      if (offers[code] != PermissionOffer.available) code,
  ];

  bool _busyTarget(String targetKey) {
    if (widget.canStart(targetKey)) {
      return false;
    }
    setState(() {
      _notice = const StatusPanel(
        kind: StatusKind.warning,
        title: 'Hay una acción sin resultado sobre esta persona.',
        message:
            'Regresa a «Personas» y consulta su resultado antes de hacer '
            'otro cambio: así no se aplica dos veces.',
        liveRegion: true,
      );
    });
    return true;
  }

  Future<void> _reviewPermissions() async {
    final offers = _offers;
    final permissions = sortPermissions(
      _selected.where((code) => offers[code] == PermissionOffer.available),
    );
    final before = _member.permissions.toSet();
    final added = [
      for (final code in permissions)
        if (!before.contains(code)) code,
    ];
    final removed = sortPermissions(
      before.where((code) => !permissions.contains(code)),
    );
    if (added.isEmpty && removed.isEmpty) {
      setState(() {
        _notice = const StatusPanel(
          kind: StatusKind.info,
          title: 'No cambiaste ningún permiso.',
          message: 'Marca o desmarca una facultad antes de revisar.',
          liveRegion: true,
        );
      });
      return;
    }
    setState(() => _notice = null);
    final answer = await askReason(
      context,
      title: 'Confirma el cambio de permisos',
      confirmLabel: confirmPermissionsLabel,
      body: [
        Text(
          'Vas a cambiar lo que puede hacer esta persona '
          '(${profileLabel(_member.profile).toLowerCase()}) en '
          '${widget.ranch.name}. El cambio aplica de inmediato cuando tenga '
          'conexión.',
        ),
        if (added.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Text('Se concede:'),
          PermissionSummary(permissions: added),
        ],
        if (removed.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Text('Se retira:'),
          PermissionSummary(permissions: removed),
        ],
      ],
    );
    if (answer == null || !mounted) {
      return;
    }
    final operation = PeopleOperation.changePermissions(
      operationId: newOperationId(),
      ranchId: widget.ranch.id,
      ranchName: widget.ranch.name,
      member: _member,
      permissions: permissions,
      reason: answer.reason,
    );
    await _send(operation, failedSuffix: 'No se cambiaron los permisos.');
  }

  Future<void> _revoke() async {
    setState(() => _notice = null);
    final answer = await askReason(
      context,
      title: 'Confirma el retiro de acceso',
      confirmLabel: revokeAccessLabel,
      body: [
        Text(
          'Esta persona (${profileLabel(_member.profile).toLowerCase()}) '
          'dejará de tener acceso a ${widget.ranch.name}.',
        ),
        const SizedBox(height: 12),
        const Text(
          'En línea el retiro es inmediato. Un teléfono sin conexión puede '
          'tardar en enterarse, hasta que se conecte o venza su autorización. '
          'No se borran sus registros ni su autoría. Para darle acceso otra '
          'vez tendrás que invitarla de nuevo.',
        ),
      ],
    );
    if (answer == null || !mounted) {
      return;
    }
    final operation = PeopleOperation.revokeMember(
      operationId: newOperationId(),
      ranchId: widget.ranch.id,
      ranchName: widget.ranch.name,
      member: _member,
      reason: answer.reason,
    );
    await _send(operation, failedSuffix: 'No se retiró el acceso.');
  }

  Future<void> _send(
    PeopleOperation operation, {
    required String failedSuffix,
  }) async {
    if (_busyTarget(operation.targetKey)) {
      return;
    }
    setState(() => _sending = true);
    final result = await widget.submit(operation);
    if (!mounted) {
      return;
    }
    setState(() => _sending = false);
    switch (result) {
      case PeopleWriteApplied() ||
          PeopleWriteFailed(
            kind: PeopleFailureKind.outcomeUnknown ||
                PeopleFailureKind.notProcessed,
          ):
        // Aplicado, en duda o sin procesar: «Personas» muestra el resultado
        // o conserva la acción. Quedarse aquí invitaría a repetirla.
        Navigator.of(context).pop<PeopleWriteResult>(result);
      case PeopleWriteRejected(:final fieldMessages, :final generalMessages):
        setState(() {
          _notice = StatusPanel(
            kind: StatusKind.error,
            title: 'El servidor no aceptó el cambio.',
            message: [
              ...fieldMessages.values,
              ...generalMessages,
              failedSuffix,
            ].join('\n'),
            liveRegion: true,
          );
        });
      case PeopleWriteFailed(:final message, :final supportReference):
        setState(() {
          _notice = StatusPanel(
            kind: StatusKind.error,
            title: message.title,
            message: '${message.action} $failedSuffix',
            supportReference: supportReference,
            liveRegion: true,
          );
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final member = _member;
    final own = sameAccount(member.userId, widget.accountId);
    final official =
        widget.officialOwnerId != null &&
        sameAccount(member.userId, widget.officialOwnerId!);
    final edit = canEditPermissions(
      grantor: widget.grantor,
      accountId: widget.accountId,
      member: member,
    );
    final revoke = canRevoke(
      grantor: widget.grantor,
      accountId: widget.accountId,
      member: member,
      officialOwnerId: widget.officialOwnerId,
    );
    final offers = _offers;
    final notKept = _notKept(offers);
    final notice = _notice;
    final canEdit = edit == MemberAction.allowed && widget.profiles != null;

    return Scaffold(
      appBar: AppBar(title: const Text('Persona del rancho')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              children: [
                SectionHeading(
                  own
                      ? '${profileLabel(member.profile)} (tú)'
                      : profileLabel(member.profile),
                  large: true,
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    'Rancho: ${widget.ranch.name}',
                    if (official) 'Dueño oficial del rancho',
                    member.isActive
                        ? 'Con acceso desde ${formatInstant(context, member.validFrom)}'
                        : member.validUntil == null
                        ? 'Acceso retirado'
                        : 'Acceso retirado el '
                              '${formatInstant(context, member.validUntil!)}',
                  ].join('\n'),
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 20),
                if (notice != null) ...[notice, const SizedBox(height: 20)],
                const SectionHeading('Permisos'),
                const SizedBox(height: 8),
                if (!canEdit) ...[
                  PermissionSummary(permissions: member.permissions),
                  const SizedBox(height: 8),
                  Text(
                    edit != MemberAction.allowed
                        ? memberActionExplanation(edit, revoke: false)!
                        : 'No se pudieron consultar los límites del perfil, '
                              'así que por ahora no se pueden cambiar los '
                              'permisos. Actualiza «Personas» e intenta de '
                              'nuevo.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ] else ...[
                  Text(
                    'Solo aparecen las facultades que su perfil admite. '
                    'Marcar una la concede; desmarcarla la retira.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (offers.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: StatusPanel(
                        kind: StatusKind.info,
                        title: 'Su perfil no admite facultades que conceder.',
                        message:
                            'El servidor no informó límites para este perfil.',
                      ),
                    )
                  else
                    PermissionChecklist(
                      offers: offers,
                      selected: _selected,
                      enabled: !_sending,
                      onChanged: (code, value) => setState(() {
                        value ? _selected.add(code) : _selected.remove(code);
                      }),
                    ),
                  if (notKept.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    StatusPanel(
                      kind: StatusKind.warning,
                      title: notKept.length == 1
                          ? 'Tiene 1 facultad que ya no se puede conservar.'
                          : 'Tiene ${notKept.length} facultades que ya no se '
                                'pueden conservar.',
                      message:
                          'Su perfil ya no las admite, no las tienes tú o '
                          'esta versión no las reconoce. Si guardas cambios, '
                          'se retiran; si no guardas, el servidor decide qué '
                          'sigue vigente.',
                    ),
                  ],
                  const SizedBox(height: 16),
                  if (_sending)
                    const LoadingView(label: 'Enviando…')
                  else
                    FilledButton.icon(
                      onPressed: _reviewPermissions,
                      icon: const Icon(Icons.fact_check_outlined),
                      label: const Text(reviewPermissionsLabel),
                    ),
                ],
                const SizedBox(height: 28),
                const SectionHeading('Acceso al rancho'),
                const SizedBox(height: 8),
                if (revoke == MemberAction.allowed) ...[
                  Text(
                    'Retirar el acceso termina este vínculo. No borra lo que '
                    'la persona registró.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _sending ? null : _revoke,
                    icon: const Icon(Icons.person_remove_outlined),
                    label: const Text(revokeAccessLabel),
                  ),
                ] else
                  Text(
                    memberActionExplanation(revoke, revoke: true)!,
                    style: theme.textTheme.bodyMedium,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
