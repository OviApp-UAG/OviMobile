/// «Personas»: invitaciones para la cuenta, personas del rancho activo e
/// invitaciones enviadas (RF-04; REGLAS_DE_NEGOCIO 2.1 a 2.3).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/operation_id.dart';
import '../auth/membership_refresh_scope.dart';
import '../ranches/ranch_change_notices.dart';
import '../session/session_controller.dart';
import '../session/session_models.dart';
import '../ui/status_views.dart';
import 'invite_person_page.dart';
import 'member_page.dart';
import 'pending_people_operations.dart';
import 'people_grants.dart';
import 'people_models.dart';
import 'people_service.dart';
import 'people_widgets.dart';

/// Etiqueta del botón que abre el formulario de invitación.
const String invitePersonLabel = 'Invitar a una persona';

/// Etiqueta del botón que acepta una invitación recibida.
const String acceptInvitationLabel = 'Aceptar invitación';

/// Etiqueta del botón que rechaza una invitación recibida.
const String rejectInvitationLabel = 'Rechazar invitación';

/// Etiqueta de la acción que da nueva vigencia a una invitación.
const String resendInvitationLabel = 'Reenviar';

/// Etiqueta de la acción que cancela una invitación pendiente.
const String cancelInvitationLabel = 'Cancelar invitación';

/// Lo que se dice de una invitación recibida: el contrato no entrega el
/// nombre del rancho ni de quien invita.
const String ownInvitationRanchUnknown =
    'El servidor todavía no informa el nombre del rancho ni de quien te '
    'invita. Confírmalo con esa persona antes de aceptar.';

/// Título del aviso cuando la aceptación quedó registrada pero la aplicación
/// no pudo agregar el rancho a la sesión.
const String acceptedWithoutRanchTitle = 'Aceptaste la invitación.';

/// Mensaje de ese aviso.
const String acceptedWithoutRanchMessage =
    'El rancho aparecerá en «Tus ranchos» cuando la aplicación vuelva a '
    'consultar tus vínculos con el servidor.';

/// Título de la confirmación de una invitación aceptada al rancho [name].
String invitationAcceptedTitle(String name) =>
    'Aceptaste la invitación. Ahora trabajas en $name.';

/// Página «Personas». Se abre desde «Cuenta y rancho».
class PeoplePage extends StatelessWidget {
  const PeoplePage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = SessionScope.of(context);
    final service = PeopleServiceScope.maybeOf(context);
    final operations = PendingPeopleOperationsScope.maybeOf(context);
    final state = controller.state;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          state is ActiveSession && state.memberships.isEmpty
              ? 'Mis invitaciones'
              : 'Personas',
        ),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: state is! ActiveSession || service == null
                ? ListView(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                    children: const [
                      StatusPanel(
                        kind: StatusKind.info,
                        title: 'Personas no está disponible.',
                        message:
                            'Hace falta una sesión iniciada y un servidor de '
                            'OviApp configurado.',
                      ),
                    ],
                  )
                : _PeopleView(
                    // Un estado por cuenta y rancho: nada de un rancho se
                    // muestra en otro ni a otra cuenta.
                    key: ValueKey(
                      '${state.account.id}|${state.activeRanch?.id}',
                    ),
                    session: state,
                    controller: controller,
                    service: service,
                    operations: operations ?? _fallbackOperations,
                  ),
          ),
        ),
      ),
    );
  }

  /// Solo para montar la página sin el ámbito de la aplicación (pruebas de
  /// la página suelta): las acciones viven entonces en memoria.
  static final PendingPeopleOperations _fallbackOperations =
      PendingPeopleOperations();
}

/// Lista consultada al servidor, con su estado de carga.
final class _Listing<T> {
  List<T> items = const [];
  bool loading = false;
  bool loaded = false;
  bool hasNext = false;
  int page = 0;
  PeopleReadFailed<T>? failure;
}

class _PeopleView extends StatefulWidget {
  const _PeopleView({
    super.key,
    required this.session,
    required this.controller,
    required this.service,
    required this.operations,
  });

  final ActiveSession session;
  final SessionController controller;
  final PeopleService service;
  final PendingPeopleOperations operations;

  @override
  State<_PeopleView> createState() => _PeopleViewState();
}

class _PeopleViewState extends State<_PeopleView> {
  final _own = _Listing<RanchInvitation>();
  final _members = _Listing<RanchMember>();
  final _sent = _Listing<RanchInvitation>();
  PermissionProfiles? _profiles;
  String? _officialOwnerId;
  StatusPanel? _notice;

  /// Desplazamiento de la lista: el aviso de un resultado está arriba y la
  /// lista regresa ahí para que la persona lo vea.
  final _scroll = ScrollController();
  bool _reloading = false;
  bool _reloadAgain = false;

  String get _accountId => widget.session.account.id;
  RanchMembership? get _membership => widget.session.activeMembership;
  bool get _manages => canManagePeople(_membership);
  PeopleService get _service => widget.service;
  PendingPeopleOperations get _operations => widget.operations;

  @override
  void initState() {
    super.initState();
    _operations.addListener(_operationsChanged);
    // Fuera de la construcción: las lecturas notifican.
    Future<void>.microtask(_start);
  }

  @override
  void dispose() {
    _operations.removeListener(_operationsChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _operationsChanged() {
    if (mounted) setState(() {});
  }

  /// Muestra [notice] arriba de la lista y la lleva ahí.
  void _announce(StatusPanel notice) {
    setState(() => _notice = notice);
    if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  Future<void> _start() async {
    unawaited(_reloadAll());
    await _operations.restore(_accountId);
    final ranchId = _membership?.ranch.id;
    if (!mounted ||
        !_operations.awaitsReturnCheck(_accountId, ranchId: ranchId)) {
      return;
    }
    // ADR-005: al volver con acciones en duda guardadas, se consulta su
    // acuse sin que la persona lo pida. No se envía nada. Solo las del área
    // de cuenta y las del rancho activo: el resultado de una acción de otro
    // rancho no se anuncia fuera de él (RNF-02).
    final settled = await _operations.checkOnReturn(
      _service,
      accountId: _accountId,
      ranchId: ranchId,
    );
    if (!mounted || settled.isEmpty) {
      return;
    }
    final applied = [
      for (final item in settled)
        if (item.result is PeopleWriteApplied) item.operation,
    ];
    if (settled.length == 1 && applied.isEmpty) {
      // El acuse registró un rechazo o un conflicto: se muestra tal cual.
      final (title, message) = _appliedText(settled.single.operation);
      _show(
        settled.single.operation,
        settled.single.result,
        appliedTitle: title,
        appliedMessage: message,
      );
      return;
    }
    final notApplied = settled.length - applied.length;
    final joined = applied.any(
      (operation) => operation.kind == PeopleOperationKind.acceptInvitation,
    );
    if (joined) {
      final refresh = MembershipRefreshScope.read(context);
      for (final operation in applied) {
        if (operation.kind == PeopleOperationKind.acceptInvitation &&
            operation.ranchId != null &&
            refresh != null) {
          if (await refresh(_accountId, operation.ranchId!) || !mounted) return;
        }
      }
    }
    _announce(
      StatusPanel(
        kind: notApplied == 0 ? StatusKind.success : StatusKind.warning,
        title: settled.length == 1
            ? 'El servidor confirmó ${describeOperation(applied.single)}.'
            : 'El servidor ya tenía el resultado de ${settled.length} '
                  'acciones que estaban sin resultado.',
        message: [
          if (settled.length == 1)
            'Ya se había aplicado; no se envió de nuevo.'
          else ...[
            'Se aplicaron: ${applied.length}.',
            if (notApplied > 0)
              'No se aplicaron (rechazo o conflicto): $notApplied.',
            'No se envió nada de nuevo.',
          ],
          joined ? acceptedWithoutRanchMessage : 'La lista se actualizó.',
        ].join(' '),
        liveRegion: true,
      ),
    );
    unawaited(_reloadAll());
  }

  /// Vuelve a consultar todas las listas. Si ya hay una consulta en curso,
  /// se repite al terminar: lo que se pide después de una acción nunca se
  /// queda con la respuesta de una consulta anterior a ella.
  Future<void> _reloadAll() async {
    if (_reloading) {
      _reloadAgain = true;
      return;
    }
    _reloading = true;
    try {
      do {
        _reloadAgain = false;
        await Future.wait([
          _load(_own, (page) => _service.listOwnInvitations(page: page)),
          if (_manages) ..._reloadRanch(),
        ]);
      } while (_reloadAgain && mounted);
    } finally {
      _reloading = false;
    }
  }

  List<Future<void>> _reloadRanch() {
    final membership = _membership!;
    final ranchId = membership.ranch.id;
    return [
      if (canReadRanchPeople(membership))
        _load(_members, (page) => _service.listMembers(ranchId, page: page)),
      if (invitableProfiles(membership).isNotEmpty)
        _load(
          _sent,
          (page) => _service.listRanchInvitations(ranchId, page: page),
        ),
      _loadProfiles(),
      if (canReadRanchPeople(membership)) _loadOfficialOwner(ranchId),
    ];
  }

  /// Carga la primera página de [listing], o la siguiente con [more].
  Future<void> _load<T>(
    _Listing<T> listing,
    Future<PeopleListResult<T>> Function(int page) read, {
    bool more = false,
  }) async {
    if (listing.loading) return;
    final page = more ? listing.page + 1 : 1;
    setState(() {
      listing.loading = true;
      listing.failure = null;
    });
    final result = await read(page);
    if (!mounted) return;
    setState(() {
      listing.loading = false;
      switch (result) {
        case PeopleListLoaded<T>(:final items, :final hasNext):
          listing.items = more ? [...listing.items, ...items] : items;
          listing.page = page;
          listing.hasNext = hasNext;
          listing.loaded = true;
        case PeopleReadFailed<T>():
          listing.failure = result;
      }
    });
  }

  Future<void> _loadProfiles() async {
    final result = await _service.loadPermissionProfiles();
    if (!mounted) return;
    setState(() {
      _profiles = result is PermissionProfilesLoaded ? result.profiles : null;
    });
  }

  Future<void> _loadOfficialOwner(String ranchId) async {
    final result = await _service.loadRanch(ranchId);
    if (!mounted) return;
    setState(() {
      _officialOwnerId = result is RanchDetailLoaded
          ? result.officialOwnerId
          : null;
    });
  }

  bool _canStart(String targetKey) =>
      _operations.canStart(_accountId, targetKey);

  /// Envía [operation] por `PendingPeopleOperations`.
  Future<PeopleWriteResult> _submit(PeopleOperation operation) =>
      _operations.submit(_service, accountId: _accountId, operation: operation);

  /// Muestra el resultado de una acción y vuelve a consultar las listas.
  void _show(
    PeopleOperation operation,
    PeopleWriteResult result, {
    required String appliedTitle,
    required String appliedMessage,
  }) {
    if (!mounted) return;
    // Si la acción sigue guardada, el aviso dice por qué y qué hacer con
    // ella; si no, el resultado es final.
    final kept = _operations.pendingOn(_accountId, operation.targetKey);
    final described = describeOperation(operation);
    _announce(switch (result) {
      PeopleWriteApplied(:final confirmedByReceipt) => StatusPanel(
        kind: StatusKind.success,
        title: appliedTitle,
        message: confirmedByReceipt
            ? 'El servidor confirmó que ya se había aplicado; no se envió '
                  'de nuevo. $appliedMessage'
            : appliedMessage,
        liveRegion: true,
      ),
      PeopleWriteRejected(:final fieldMessages, :final generalMessages) =>
        StatusPanel(
          kind: StatusKind.error,
          title: 'El servidor no aceptó $described.',
          message: [
            ...fieldMessages.values,
            ...generalMessages,
            'No se cambió nada.',
          ].join('\n'),
          liveRegion: true,
        ),
      PeopleWriteFailed(:final message, :final supportReference)
          when kept != null =>
        StatusPanel(
          kind: StatusKind.warning,
          title: message.title,
          message:
              '${message.action} No sabemos si se aplicó $described: quedó '
              'registrada abajo para consultar su resultado. No la repitas.',
          supportReference: supportReference,
          liveRegion: true,
        ),
      PeopleWriteFailed(:final message, :final supportReference) => StatusPanel(
        kind: StatusKind.error,
        title: message.title,
        message: message.action,
        supportReference: supportReference,
        liveRegion: true,
      ),
    });
    unawaited(_reloadAll());
  }

  Future<void> _invite() async {
    final membership = _membership;
    final profiles = _profiles;
    if (membership == null || profiles == null) return;
    PeopleOperation? sent;
    final result = await Navigator.of(context).push<PeopleWriteResult>(
      MaterialPageRoute<PeopleWriteResult>(
        builder: (_) => InvitePersonPage(
          ranch: membership.ranch,
          grantor: membership,
          profiles: profiles,
          canStart: _canStart,
          submit: (operation) => _submit(sent = operation),
        ),
      ),
    );
    final operation = sent;
    if (result == null || operation == null || !mounted) return;
    final expires = result is PeopleWriteApplied && result.invitation != null
        ? ' Vence el ${_instant(result.invitation!.expiresAt)}.'
        : '';
    _show(
      operation,
      result,
      appliedTitle: 'Invitación registrada para ${operation.phone}.',
      appliedMessage: 'Queda pendiente.$expires $invitationChannelMessage',
    );
  }

  String _instant(DateTime instant) => formatInstant(context, instant);

  Future<void> _openMember(RanchMember member) async {
    final membership = _membership;
    if (membership == null) return;
    PeopleOperation? sent;
    final result = await Navigator.of(context).push<PeopleWriteResult>(
      MaterialPageRoute<PeopleWriteResult>(
        builder: (_) => MemberPage(
          ranch: membership.ranch,
          grantor: membership,
          accountId: _accountId,
          member: member,
          profiles: _profiles,
          officialOwnerId: _officialOwnerId,
          canStart: _canStart,
          submit: (operation) => _submit(sent = operation),
        ),
      ),
    );
    final operation = sent;
    if (result == null || operation == null) return;
    final revoked = operation.kind == PeopleOperationKind.revokeMember;
    _show(
      operation,
      result,
      appliedTitle: revoked
          ? 'Se retiró el acceso de la persona.'
          : 'Se guardaron los permisos de la persona.',
      appliedMessage: revoked
          ? 'Ya no puede entrar al rancho en línea. Sus registros se '
                'conservan.'
          : 'Aplican de inmediato en línea.',
    );
  }

  Future<void> _resend(RanchInvitation invitation) async {
    final membership = _membership;
    if (membership == null) return;
    final phone = phoneOrUnknown(invitation.phone);
    final confirmed = await confirmPeopleAction(
      context,
      title: 'Confirma el reenvío',
      confirmLabel: resendInvitationLabel,
      body: [
        Text(
          'La invitación a $phone volverá a estar pendiente con una '
          'vigencia nueva de $invitationValidityDays días.',
        ),
        const SizedBox(height: 12),
        const Text(invitationChannelMessage),
      ],
    );
    if (!confirmed || !mounted) return;
    final operation = PeopleOperation.resendInvitation(
      operationId: newOperationId(),
      ranchId: membership.ranch.id,
      ranchName: membership.ranch.name,
      invitation: invitation,
    );
    final result = await _submit(operation);
    final expires = result is PeopleWriteApplied && result.invitation != null
        ? ' Vence el ${_instantIfMounted(result.invitation!.expiresAt)}.'
        : '';
    _show(
      operation,
      result,
      appliedTitle: 'La invitación a $phone tiene nueva vigencia.',
      appliedMessage:
          'Sigue pendiente.$expires No se envió ningún mensaje fuera de '
          'OviApp.',
    );
  }

  String _instantIfMounted(DateTime instant) =>
      mounted ? _instant(instant) : '';

  Future<void> _cancel(RanchInvitation invitation) async {
    final membership = _membership;
    if (membership == null) return;
    final phone = phoneOrUnknown(invitation.phone);
    final answer = await askReason(
      context,
      title: 'Confirma la cancelación',
      confirmLabel: cancelInvitationLabel,
      body: [
        Text(
          'La invitación a $phone dejará de estar pendiente y ya no podrá '
          'aceptarse. Para invitar de nuevo a esa persona tendrás que crear '
          'otra invitación.',
        ),
      ],
    );
    if (answer == null || !mounted) return;
    final operation = PeopleOperation.cancelInvitation(
      operationId: newOperationId(),
      ranchId: membership.ranch.id,
      ranchName: membership.ranch.name,
      invitation: invitation,
      reason: answer.reason,
    );
    _show(
      operation,
      await _submit(operation),
      appliedTitle: 'Se canceló la invitación a $phone.',
      appliedMessage: 'Ya no puede aceptarse.',
    );
  }

  Future<void> _accept(RanchInvitation invitation) async {
    final profile = profileLabel(invitation.profile).toLowerCase();
    final name = invitation.ranchName;
    final confirmed = await confirmPeopleAction(
      context,
      title: 'Confirma que aceptas',
      confirmLabel: acceptInvitationLabel,
      body: [
        Text(
          'Al aceptar participarás en ${name ?? 'el rancho'} como $profile.',
        ),
        const SizedBox(height: 12),
        const Text('Podrás:'),
        const SizedBox(height: 4),
        PermissionSummary(
          permissions: invitation.permissions,
          emptyText: 'Nada todavía: la invitación no trae facultades.',
        ),
        const SizedBox(height: 12),
        Text(
          name == null ? ownInvitationRanchUnknown : 'Si tienes dudas sobre quién te invita, confírmalo antes de aceptar.',
        ),
      ],
    );
    if (!confirmed || !mounted) return;
    // Se capturan antes de esperar: aceptar cambia la sesión y esta vista
    // puede desmontarse.
    final controller = widget.controller;
    final notices = RanchChangeNoticesScope.maybeOf(context);
    final accountId = _accountId;
    final refresh = MembershipRefreshScope.read(context);
    final operation = PeopleOperation.acceptInvitation(
      operationId: newOperationId(),
      invitation: invitation,
    );
    final result = await _submit(operation);
    if (result is PeopleWriteApplied &&
        await _joinRanch(
          result,
          invitation,
          accountId: accountId,
          controller: controller,
          notices: notices,
          refresh: refresh,
        )) {
      // La sesión cambió: la aplicación se bloquea y regresa al inicio
      // (MOB-006), donde se muestra la confirmación.
      return;
    }
    _show(
      operation,
      result,
      appliedTitle: acceptedWithoutRanchTitle,
      appliedMessage: acceptedWithoutRanchMessage,
    );
  }

  /// Incorpora a la sesión el rancho de la invitación aceptada. Devuelve
  /// `false` si no fue posible; entonces el acceso existe en el servidor,
  /// pero la aplicación no puede mostrar el rancho todavía.
  ///
  /// El acceso solo se agrega aquí, con la respuesta de la aceptación: una
  /// invitación pendiente nunca cambia la sesión (RF-04).
  Future<bool> _joinRanch(
    PeopleWriteApplied applied,
    RanchInvitation invitation, {
    required String accountId,
    required SessionController controller,
    required RanchChangeNotices? notices,
    required MembershipRefresh? refresh,
  }) async {
    final member = applied.member;
    final ranchId = applied.invitation?.ranchId ?? invitation.ranchId;
    if (member == null ||
        ranchId == null ||
        !member.isActive ||
        !sameAccount(member.userId, accountId)) {
      return false;
    }
    if (refresh != null) {
      final name = invitation.ranchName;
      final notice = RanchChangeNotice(
        accountId: accountId,
        ranchId: ranchId,
        title: name == null
            ? acceptedWithoutRanchTitle
            : invitationAcceptedTitle(name),
        message: 'Entraste como ${profileLabel(member.profile).toLowerCase()}.',
        withoutAccess: (
          title: name == null
              ? acceptedWithoutRanchTitle
              : 'Aceptaste la invitación a $name.',
          message: 'Antes de trabajar con este rancho necesitas validar el acceso en este teléfono.',
        ),
      );
      notices?.post(notice);
      final joined = await refresh(accountId, ranchId);
      if (!joined) notices?.withdraw(notice);
      return joined;
    }
    final detail = await _service.loadRanch(ranchId);
    if (detail is! RanchDetailLoaded) {
      return false;
    }
    final ranch = detail.ranch.toSessionRanch();
    final profile = profileLabel(member.profile).toLowerCase();
    final notice = RanchChangeNotice(
      accountId: accountId,
      ranchId: ranch.id,
      title: invitationAcceptedTitle(ranch.name),
      message:
          'Entraste como $profile. Lo que puedes hacer depende de este '
          'rancho. Puedes cambiar de rancho cuando quieras en «Cuenta y '
          'rancho».',
      withoutAccess: (
        title: 'Aceptaste la invitación a ${ranch.name}.',
        message:
            'Entraste como $profile. Todavía no puedes trabajar en él desde '
            'este teléfono porque falta validar el acceso.',
      ),
    );
    notices?.post(notice);
    final added = controller.addMembership(
      RanchMembership(
        ranch: ranch,
        profile: member.profile,
        // Solo las concesiones de este vínculo: nunca se copian las de otro
        // rancho (REGLAS_DE_NEGOCIO 2.1).
        permissions: member.permissions,
        status: MembershipStatus.active,
      ),
      accountId: accountId,
      activate: true,
    );
    if (!added) {
      notices?.withdraw(notice);
    }
    return added;
  }

  Future<void> _reject(RanchInvitation invitation) async {
    final profile = profileLabel(invitation.profile).toLowerCase();
    final answer = await askReason(
      context,
      title: 'Confirma que rechazas',
      confirmLabel: rejectInvitationLabel,
      required: false,
      body: [
        Text(
          'Vas a rechazar la invitación como $profile. No tendrás acceso a '
          'ese rancho; para entrar después tendrían que invitarte de nuevo.',
        ),
      ],
    );
    if (answer == null || !mounted) return;
    final operation = PeopleOperation.rejectInvitation(
      operationId: newOperationId(),
      invitation: invitation,
      reason: answer.reason.isEmpty ? null : answer.reason,
    );
    _show(
      operation,
      await _submit(operation),
      appliedTitle: 'Rechazaste la invitación.',
      appliedMessage: 'No se te dio acceso a ese rancho.',
    );
  }

  /// Consulta el acuse de la acción en duda y, solo si el servidor no la
  /// conoce, la reenvía igual (ADR-005).
  Future<void> _resolve(PendingPeopleOperation pending) async {
    final operation = pending.operation;
    final controller = widget.controller;
    final notices = RanchChangeNoticesScope.maybeOf(context);
    final accountId = _accountId;
    final refresh = MembershipRefreshScope.read(context);
    final result = await _operations.resolve(
      _service,
      accountId: accountId,
      targetKey: operation.targetKey,
    );
    if (operation.kind == PeopleOperationKind.acceptInvitation &&
        result is PeopleWriteApplied &&
        result.invitation != null &&
        await _joinRanch(
          result,
          result.invitation!,
          accountId: accountId,
          controller: controller,
          notices: notices,
          refresh: refresh,
        )) {
      return;
    }
    final (title, message) = _appliedText(operation);
    _show(operation, result, appliedTitle: title, appliedMessage: message);
  }

  static (String, String) _appliedText(PeopleOperation operation) {
    final phone = phoneOrUnknown(operation.phone);
    return switch (operation.kind) {
      PeopleOperationKind.invite => (
        'Invitación registrada para $phone.',
        'Queda pendiente. $invitationChannelMessage',
      ),
      PeopleOperationKind.cancelInvitation => (
        'Se canceló la invitación a $phone.',
        'Ya no puede aceptarse.',
      ),
      PeopleOperationKind.resendInvitation => (
        'La invitación a $phone tiene nueva vigencia.',
        'Sigue pendiente. No se envió ningún mensaje fuera de OviApp.',
      ),
      PeopleOperationKind.changePermissions => (
        'Se guardaron los permisos de la persona.',
        'Aplican de inmediato en línea.',
      ),
      PeopleOperationKind.revokeMember => (
        'Se retiró el acceso de la persona.',
        'Sus registros se conservan.',
      ),
      PeopleOperationKind.acceptInvitation => (
        acceptedWithoutRanchTitle,
        acceptedWithoutRanchMessage,
      ),
      PeopleOperationKind.rejectInvitation => (
        'Rechazaste la invitación.',
        'No se te dio acceso a ese rancho.',
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final membership = _membership;
    final restore = _operations.restoreStateFor(_accountId);
    final ready = restore == PeopleRestoreState.ready;
    final busy = _operations.isBusy(_accountId);
    final notice = _notice;
    final accountPending = _operations.pendingFor(
      _accountId,
      accountScoped: true,
    );
    final elsewhere = _operations.pendingElsewhere(
      _accountId,
      ranchId: membership?.ranch.id,
    );
    final ranchPending = membership == null
        ? const <PendingPeopleOperation>[]
        : _operations.pendingFor(_accountId, ranchId: membership.ranch.id);

    return RefreshIndicator(
      onRefresh: _reloadAll,
      child: ListView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        children: [
          Text(peopleOnlineOnlyMessage, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 16),
          if (restore == PeopleRestoreState.failed) ...[
            StatusPanel(
              kind: StatusKind.warning,
              title:
                  'No se pudo revisar si hay acciones sin resultado en este '
                  'teléfono',
              message:
                  'Para no aplicar algo dos veces, las acciones no están '
                  'disponibles hasta poder revisarlo. Nada se borró.',
              actionLabel: 'Revisar de nuevo',
              actionIcon: Icons.refresh,
              onAction: () => _operations.restore(_accountId),
            ),
            const SizedBox(height: 16),
          ],
          if (notice != null) ...[notice, const SizedBox(height: 16)],
          if (busy) ...[
            const LoadingView(label: 'Consultando con el servidor…'),
            const SizedBox(height: 16),
          ],
          if (elsewhere > 0) ...[
            // Sin teléfonos ni perfiles: son datos de otro rancho.
            StatusPanel(
              kind: StatusKind.warning,
              title: elsewhere == 1
                  ? 'Hay 1 acción sin resultado en otro rancho.'
                  : 'Hay $elsewhere acciones sin resultado en otros ranchos.',
              message:
                  'Para consultar su resultado, elige ese rancho en «Cuenta '
                  'y rancho» y vuelve a «Personas».',
            ),
            const SizedBox(height: 16),
          ],
          for (final pending in [...accountPending, ...ranchPending]) ...[
            _PendingPanel(
              pending: pending,
              onResolve: busy || !ready ? null : () => _resolve(pending),
            ),
            const SizedBox(height: 16),
          ],
          const SectionHeading('Invitaciones para ti', large: true),
          const SizedBox(height: 8),
          _ListingBody<RanchInvitation>(
            listing: _own,
            loadingLabel: 'Consultando tus invitaciones…',
            emptyTitle: 'No tienes invitaciones.',
            emptyMessage: widget.session.account.phoneVerified == false
                ? 'Tu teléfono necesita verificación para recibir invitaciones. La verificación está pendiente en esta versión.'
                : 'Cuando alguien te invite con tu teléfono verificado, verás aquí el rancho y el perfil que te ofrece.',
            onRetry: _reloadAll,
            onMore: () => _load(
              _own,
              (page) => _service.listOwnInvitations(page: page),
              more: true,
            ),
            itemBuilder: (invitation) {
              final free =
                  ready &&
                  !busy &&
                  _operations.pendingOn(
                        _accountId,
                        'invitation:${invitation.id}',
                      ) ==
                      null;
              return _OwnInvitationCard(
                invitation: invitation,
                onCheck:
                    invitation.status == InvitationStatus.accepted &&
                        invitation.ranchId != null &&
                        MembershipRefreshScope.read(context) != null &&
                        !widget.session.memberships.any(
                          (m) => m.ranch.id == invitation.ranchId,
                        )
                    ? () async {
                        final refresh = MembershipRefreshScope.read(context)!;
                        if (!await refresh(_accountId, invitation.ranchId!) &&
                            mounted) {
                          _announce(
                            const StatusPanel(
                              kind: StatusKind.info,
                              title: 'Acceso pendiente de comprobar',
                              message:
                                  'Revisa tu conexión y vuelve a intentarlo.',
                            ),
                          );
                        }
                      }
                    : null,
                onAccept: invitation.isPending && free
                    ? () => _accept(invitation)
                    : null,
                onReject: invitation.isPending && free
                    ? () => _reject(invitation)
                    : null,
              );
            },
          ),
          const SizedBox(height: 28),
          if (membership != null && !_manages) ...[
            SectionHeading(
              'Tu acceso en ${membership.ranch.name}',
              large: true,
            ),
            const SizedBox(height: 8),
            Text(
              'Perfil: ${profileLabel(membership.profile)}',
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 8),
            const Text('Puedes:'),
            const SizedBox(height: 4),
            PermissionSummary(permissions: membership.permissions),
            const SizedBox(height: 12),
            const StatusPanel(
              kind: StatusKind.info,
              title: 'No administras personas en este rancho.',
              message:
                  'Invitar, cambiar permisos y retirar accesos corresponde a '
                  'quien tiene esa facultad en el rancho. Aquí solo ves tu '
                  'propio acceso.',
            ),
          ] else if (membership != null) ...[
            if (canReadRanchPeople(membership)) ...[
              SectionHeading(
                'Personas de ${membership.ranch.name}',
                large: true,
              ),
              const SizedBox(height: 4),
              Text(
                'Selecciona a una persona para consultar su acceso.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              _ListingBody<RanchMember>(
                listing: _members,
                loadingLabel: 'Consultando las personas del rancho…',
                emptyTitle: 'Todavía no hay personas con acceso.',
                emptyMessage: 'Invita a alguien para que participe.',
                onRetry: _reloadAll,
                onMore: () => _load(
                  _members,
                  (page) =>
                      _service.listMembers(membership.ranch.id, page: page),
                  more: true,
                ),
                itemBuilder: (member) => _MemberTile(
                  member: member,
                  own: sameAccount(member.userId, _accountId),
                  official:
                      _officialOwnerId != null &&
                      sameAccount(member.userId, _officialOwnerId!),
                  since: _instant(member.validFrom),
                  onTap: () => _openMember(member),
                ),
              ),
              const SizedBox(height: 28),
            ],
            if (invitableProfiles(membership).isNotEmpty) ...[
              const SectionHeading('Invitaciones enviadas', large: true),
              const SizedBox(height: 4),
              Text(
                'Una invitación pendiente no da acceso: la persona no aparece '
                'arriba hasta que la acepta.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              if (_profiles != null && ready)
                OutlinedButton.icon(
                  onPressed: busy ? null : _invite,
                  icon: const Icon(Icons.person_add_alt_1_outlined),
                  label: const Text(invitePersonLabel),
                )
              else if (_members.loaded || _sent.loaded)
                StatusPanel(
                  kind: StatusKind.warning,
                  title: 'Por ahora no se puede invitar.',
                  message:
                      'No se pudieron consultar los límites de los perfiles, '
                      'así que no se sabe qué facultades se pueden conceder.',
                  actionLabel: 'Actualizar',
                  onAction: _reloadAll,
                ),
              const SizedBox(height: 12),
              _ListingBody<RanchInvitation>(
                listing: _sent,
                loadingLabel: 'Consultando las invitaciones enviadas…',
                emptyTitle: 'No hay invitaciones enviadas.',
                emptyMessage:
                    'Las invitaciones pendientes, aceptadas y caducadas de '
                    'este rancho aparecerán aquí.',
                onRetry: _reloadAll,
                onMore: () => _load(
                  _sent,
                  (page) => _service.listRanchInvitations(
                    membership.ranch.id,
                    page: page,
                  ),
                  more: true,
                ),
                groupBuilder: (invitations) => _SentInvitations(
                  invitations: invitations,
                  formatInstant: _instant,
                  actionsFor: (invitation) {
                    final free =
                        canInviteProfile(membership, invitation.profile) &&
                        ready &&
                        !busy &&
                        _operations.pendingOn(
                              _accountId,
                              'invitation:${invitation.id}',
                            ) ==
                            null;
                    return (
                      onResend: invitation.canResend && free
                          ? () => _resend(invitation)
                          : null,
                      onCancel: invitation.isPending && free
                          ? () => _cancel(invitation)
                          : null,
                    );
                  },
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Aviso de una acción sin resultado conocido, con la consulta de su acuse.
class _PendingPanel extends StatelessWidget {
  const _PendingPanel({required this.pending, required this.onResolve});

  final PendingPeopleOperation pending;
  final VoidCallback? onResolve;

  @override
  Widget build(BuildContext context) {
    final ranch = pending.operation.ranchName;
    final where = ranch == null ? '' : 'Rancho: $ranch. ';
    final described = describeOperation(pending.operation);
    return StatusPanel(
      kind: StatusKind.warning,
      title: 'No sabemos si se aplicó $described.',
      message:
          '${where}Toca «$resolvePendingLabel»: la aplicación pregunta '
          'primero al servidor y solo la envía otra vez, igual, si el '
          'servidor no la tiene. No la repitas a mano.',
      actionLabel: onResolve == null ? null : resolvePendingLabel,
      actionIcon: Icons.manage_search,
      onAction: onResolve,
    );
  }
}

/// Cuerpo de una lista: carga, error con reintento, vacío o elementos.
class _ListingBody<T> extends StatelessWidget {
  const _ListingBody({
    required this.listing,
    required this.loadingLabel,
    required this.emptyTitle,
    required this.emptyMessage,
    required this.onRetry,
    required this.onMore,
    this.itemBuilder,
    this.groupBuilder,
  }) : assert((itemBuilder == null) != (groupBuilder == null));

  final _Listing<T> listing;
  final String loadingLabel;
  final String emptyTitle;
  final String emptyMessage;
  final VoidCallback onRetry;
  final VoidCallback onMore;
  final Widget Function(T item)? itemBuilder;
  final Widget Function(List<T> items)? groupBuilder;

  @override
  Widget build(BuildContext context) {
    final failure = listing.failure;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (failure != null)
          StatusPanel(
            kind: StatusKind.error,
            title: failure.message.title,
            message: failure.message.action,
            supportReference: failure.supportReference,
            actionLabel: 'Reintentar',
            onAction: onRetry,
          )
        else if (!listing.loaded)
          LoadingView(label: loadingLabel)
        else if (listing.items.isEmpty && !listing.hasNext)
          StatusPanel(
            kind: StatusKind.empty,
            title: emptyTitle,
            message: emptyMessage,
          )
        else if (groupBuilder != null)
          groupBuilder!(listing.items)
        else
          for (final item in listing.items) ...[
            itemBuilder!(item),
            const SizedBox(height: 12),
          ],
        if (listing.loaded && listing.hasNext && failure == null) ...[
          const SizedBox(height: 4),
          listing.loading
              ? LoadingView(label: loadingLabel)
              : TextButton.icon(
                  onPressed: onMore,
                  icon: const Icon(Icons.expand_more),
                  label: const Text('Ver más'),
                ),
        ],
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _OwnInvitationCard extends StatelessWidget {
  const _OwnInvitationCard({
    required this.invitation,
    required this.onAccept,
    required this.onReject,
    this.onCheck,
  });

  final RanchInvitation invitation;
  final VoidCallback? onAccept;
  final VoidCallback? onReject;
  final VoidCallback? onCheck;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (invitation.ranchName case final name?)
              Text(name, style: theme.textTheme.titleLarge),
            Text(
              'Invitación como ${profileLabel(invitation.profile).toLowerCase()}',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              invitation.isPending
                  ? 'Estado: ${invitation.status.label} · Vence el '
                        '${formatInstant(context, invitation.expiresAt)}'
                  : 'Estado: ${invitation.status.label}',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            const Text('Te ofrece:'),
            const SizedBox(height: 4),
            PermissionSummary(
              permissions: invitation.permissions,
              emptyText: 'Ninguna facultad por ahora.',
            ),
            if (invitation.isPending) ...[
              const SizedBox(height: 8),
              Text(
                'No tienes acceso a ese rancho hasta que la aceptes.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: onAccept,
                    child: const Text(acceptInvitationLabel),
                  ),
                  OutlinedButton(
                    onPressed: onReject,
                    child: const Text(rejectInvitationLabel),
                  ),
                ],
              ),
            ],
            if (onCheck != null)
              TextButton(
                onPressed: onCheck,
                child: const Text('Comprobar mi acceso'),
              ),
          ],
        ),
      ),
    );
  }
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({
    required this.member,
    required this.own,
    required this.official,
    required this.since,
    required this.onTap,
  });

  final RanchMember member;
  final bool own;
  final bool official;
  final String since;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final count = member.permissions.length;
    return _Card(
      child: ListTile(
        minTileHeight: 64,
        minVerticalPadding: 10,
        title: Text(
          '${member.displayName ?? profileLabel(member.profile)}${own ? ' (tú)' : ''}',
        ),
        subtitle: Text(
          [
            if (member.displayName != null) profileLabel(member.profile),
            if (official) 'Dueño oficial',
            member.isActive ? 'Con acceso desde $since' : 'Acceso retirado',
            count == 1 ? '1 facultad' : '$count facultades',
          ].join(' · '),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}

typedef _InvitationActions = ({VoidCallback? onResend, VoidCallback? onCancel});

/// Invitaciones enviadas, agrupadas por estado: pendientes, aceptadas,
/// caducadas y, después, las demás.
class _SentInvitations extends StatelessWidget {
  const _SentInvitations({
    required this.invitations,
    required this.formatInstant,
    required this.actionsFor,
  });

  final List<RanchInvitation> invitations;
  final String Function(DateTime) formatInstant;
  final _InvitationActions Function(RanchInvitation) actionsFor;

  static const _groups = [
    (InvitationStatus.pending, 'Pendientes'),
    (InvitationStatus.accepted, 'Aceptadas'),
    (InvitationStatus.expired, 'Caducadas'),
    (InvitationStatus.rejected, 'Rechazadas'),
    (InvitationStatus.cancelled, 'Canceladas'),
    (InvitationStatus.unknown, 'Con estado no reconocido'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (status, title) in _groups)
          if (invitations.where((item) => item.status == status).toList()
              case final group when group.isNotEmpty) ...[
            Semantics(
              header: true,
              child: Text(
                '$title (${group.length})',
                style: theme.textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 8),
            for (final invitation in group) ...[
              _SentInvitationCard(
                invitation: invitation,
                expires: formatInstant(invitation.expiresAt),
                actions: actionsFor(invitation),
              ),
              const SizedBox(height: 12),
            ],
          ],
      ],
    );
  }
}

class _SentInvitationCard extends StatelessWidget {
  const _SentInvitationCard({
    required this.invitation,
    required this.expires,
    required this.actions,
  });

  final RanchInvitation invitation;
  final String expires;
  final _InvitationActions actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = invitation.permissions.length;
    final detail = switch (invitation.status) {
      InvitationStatus.pending =>
        'Vence el $expires · Sin acceso hasta que acepte',
      InvitationStatus.expired => 'Venció el $expires · No dio acceso',
      InvitationStatus.accepted => 'Ya aparece en las personas del rancho',
      InvitationStatus.rejected => 'La persona la rechazó · No dio acceso',
      InvitationStatus.cancelled => 'Se canceló · No dio acceso',
      InvitationStatus.unknown =>
        'Esta versión no reconoce su estado; no hay acciones disponibles',
    };
    return _Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              phoneOrUnknown(invitation.phone),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              '${profileLabel(invitation.profile)} · '
              '${invitation.status.label} · '
              '${count == 1 ? '1 facultad' : '$count facultades'}',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 4),
            Text(detail, style: theme.textTheme.bodyMedium),
            if (invitation.canResend || invitation.isPending) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (invitation.canResend)
                    OutlinedButton(
                      onPressed: actions.onResend,
                      child: const Text(resendInvitationLabel),
                    ),
                  if (invitation.isPending)
                    TextButton(
                      onPressed: actions.onCancel,
                      child: const Text(cancelInvitationLabel),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
