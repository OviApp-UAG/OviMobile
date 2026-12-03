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
        revoke
            ? 'Es el dueño oficial del rancho: nadie puede retirarlo desde '
                  'aquí.'
            : 'Es el dueño oficial del rancho: nadie puede cambiar sus '
                  'permisos desde aquí.',
      MemberAction.onlyOfficialOwner =>
        revoke
            ? 'Solo el dueño oficial del rancho puede retirar a otro dueño.'
            : 'Solo el dueño oficial del rancho puede cambiar los permisos '
                  'de otro dueño.',
      MemberAction.officialOwnerUnknown =>
        revoke
            ? 'No se pudo confirmar quién es el dueño oficial, así que no '
                  'se ofrece retirar a un dueño. Actualiza «Personas» e '
                  'intenta de nuevo.'
            : 'No se pudo confirmar quién es el dueño oficial, así que no '
                  'se ofrece cambiar los permisos de un dueño. Actualiza '
                  '«Personas» e intenta de nuevo.',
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
    // Lo que la persona tiene y quien edita puede cambiar. Lo que tiene y no
    // se puede cambiar va aparte (ver [_kept] y [_dropped]).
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

  /// Límites vigentes del perfil de la persona, o `null` si el servidor no
  /// los informó: sin ellos no se cambian permisos.
  Set<String>? get _limits => widget.profiles?.limitsFor(_member.profile);

  /// Permisos que la persona tiene, que su perfil sigue admitiendo y que
  /// quien edita no puede conceder ni retirar (no los tiene, o esta versión
  /// no los reconoce). Se conservan tal cual en la lista que se envía:
  /// conservar no es conceder.
  List<String> _kept(Map<String, PermissionOffer> offers) => [
    for (final code in _member.permissions)
      if (offers.containsKey(code) && offers[code] != PermissionOffer.available)
        code,
  ];

  /// Permisos que la persona tiene y que su perfil ya no admite. Son los
  /// únicos que se retiran sin que nadie los desmarque: «no puede
  /// conservarse un permiso que haya dejado de estar permitido»
  /// (REGLAS_DE_NEGOCIO 2.2).
  List<String> _dropped(Map<String, PermissionOffer> offers) => [
    for (final code in _member.permissions)
      if (!offers.containsKey(code)) code,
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
    if (_busyTarget('member:${_member.id}')) {
      return;
    }
    final offers = _offers;
    final permissions = sortPermissions({
      ..._selected.where((code) => offers[code] == PermissionOffer.available),
      ..._kept(offers),
    });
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
    if (_busyTarget('member:${_member.id}')) {
      return;
    }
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
          PeopleWriteFailed(kind: PeopleFailureKind.outcomeUnknown):
        // Aplicado o en duda: «Personas» muestra el resultado o conserva la
        // acción. Quedarse aquí invitaría a repetirla.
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
      officialOwnerId: widget.officialOwnerId,
    );
    final revoke = canRevoke(
      grantor: widget.grantor,
      accountId: widget.accountId,
      member: member,
      officialOwnerId: widget.officialOwnerId,
    );
    final offers = _offers;
    final kept = _kept(offers);
    final keptUnknown = kept
        .where((code) => offers[code] == PermissionOffer.unknownCode)
        .length;
    final dropped = _dropped(offers);
    final notice = _notice;
    final canEdit = edit == MemberAction.allowed && _limits != null;

    return Scaffold(
      appBar: AppBar(title: const Text('Equipo')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              children: [
                SectionHeading(
                  '${member.displayName ?? profileLabel(member.profile)}${own ? ' (tú)' : ''}',
                  large: true,
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    'Rancho: ${widget.ranch.name}',
                    if (member.displayName != null) profileLabel(member.profile),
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
                const SizedBox(height: 16),
                const Divider(height: 1),
                const SizedBox(height: 16),
                if (notice != null) ...[notice, const SizedBox(height: 20)],
                const SectionHeading('Qué puede hacer'),
                const SizedBox(height: 8),
                if (!canEdit) ...[
                  PermissionSummary(permissions: member.permissions),
                  const SizedBox(height: 8),
                  Text(
                    edit != MemberAction.allowed
                        ? memberActionExplanation(edit, revoke: false)!
                        : 'El servidor no informó qué facultades admite '
                              'su perfil, así que por ahora no se pueden '
                              'cambiar sus permisos. Actualiza «Personas» e '
                              'intenta de nuevo.',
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
                            'Los límites vigentes de este perfil están '
                            'vacíos.',
                      ),
                    )
                  else
                    PermissionChecklist(
                      offers: offers,
                      selected: _selected,
                      kept: kept.toSet(),
                      enabled: !_sending,
                      onChanged: (code, value) => setState(() {
                        value ? _selected.add(code) : _selected.remove(code);
                      }),
                    ),
                  if (keptUnknown > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      keptUnknown == 1
                          ? 'Tiene además 1 facultad que esta versión no '
                                'reconoce. Se conserva sin cambios.'
                          : 'Tiene además $keptUnknown facultades que esta '
                                'versión no reconoce. Se conservan sin '
                                'cambios.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                  if (dropped.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    StatusPanel(
                      kind: StatusKind.warning,
                      title: dropped.length == 1
                          ? 'Tiene 1 facultad que su perfil ya no admite.'
                          : 'Tiene ${dropped.length} facultades que su '
                                'perfil ya no admite.',
                      message:
                          'Un permiso que dejó de estar permitido no puede '
                          'conservarse: si guardas cambios, se retira.',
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
                const SizedBox(height: 18),
                const Divider(height: 1),
                const SizedBox(height: 16),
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
                    style: OutlinedButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                      side: BorderSide(color: theme.colorScheme.error),
                    ),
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
