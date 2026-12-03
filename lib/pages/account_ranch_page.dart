import 'package:material_ui/material_ui.dart';

import '../auth/membership_refresh_scope.dart';
import '../auth/verification_page.dart';
import '../features/corrections/correction_entry.dart';

import '../affiliations/affiliation_page.dart';
import '../affiliations/affiliation_scope.dart';
import '../affiliations/affiliation_texts.dart';
import '../conflicts/conflict_scope.dart';
import '../people/people_entry.dart';
import '../people/pending_people_operations.dart';
import '../people/people_page.dart';
import '../ranches/create_ranch_page.dart';
import '../ranches/pending_ranch_creations.dart';
import '../ranches/ranch_change_notices.dart';
import '../ranches/ranch_service.dart';
import '../ranches/ranch_service_scope.dart';
import '../session/session_controller.dart';
import '../session/session_models.dart';
import '../session_exit/sign_out_page.dart';
import '../ui/status_views.dart';
import '../features/pending_reviews/pending_reviews_entry.dart';
import '../features/indicators/indicators_page.dart';
import '../features/exports/export_entry_button.dart';
import '../features/commercial/commercial_page.dart';

export '../ranches/ranch_change_notices.dart'
    show coincidenceMessage, coincidenceTitle;

/// Título del aviso de un alta de rancho sin resultado conocido.
const String pendingCreationTitle =
    'Hay un alta de rancho sin resultado conocido';

/// Título del aviso de un alta de rancho que el servidor no procesó (401 o
/// 429) y que nunca tuvo un resultado desconocido.
const String pendingNotProcessedTitle =
    'Hay un alta de rancho pendiente de reenviar';

/// Título de la confirmación de un alta cuando la aplicación todavía no
/// puede mostrar el rancho [name] («Acceso offline no disponible»).
String ranchCreatedWithoutAccessTitle(String name) =>
    'El rancho $name se creó.';

/// Mensaje de esa confirmación. No dice que la persona ya trabaja en el
/// rancho ni la manda a una sección que no puede abrir.
const String ranchCreatedWithoutAccessMessage =
    'Quedaste como dueño responsable. Todavía no puedes trabajar en él '
    'desde este teléfono porque falta validar el acceso. No lo captures de '
    'nuevo.';

/// Etiqueta del botón que lleva a reintentar el alta conservada.
const String pendingCreationAction = 'Reintentar el alta';

/// Título del aviso cuando no se pudo leer si la cuenta tiene un alta de
/// rancho guardada en el teléfono.
const String pendingUnreadableTitle =
    'No se pudo revisar si hay un alta de rancho pendiente en este teléfono';

/// Etiqueta del botón que vuelve a leer el alta guardada.
const String pendingUnreadableAction = 'Revisar de nuevo';

/// Destino «Cuenta y rancho»: cuenta en uso, selección del rancho activo y
/// alta de ranchos independientes.
class AccountRanchPage extends StatelessWidget {
  const AccountRanchPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = SessionScope.of(context);
    return switch (controller.state) {
      NoSession() => ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        children: const [
          SectionHeading('Tu cuenta', large: true),
          SizedBox(height: 12),
          StatusPanel(
            kind: StatusKind.info,
            title: 'Todavía no hay una sesión iniciada.',
            message:
                'El inicio de sesión aún no está disponible en esta versión '
                'de la aplicación. Cuando lo esté, aquí verás tu cuenta y los '
                'ranchos en los que participas.',
          ),
        ],
      ),
      final ActiveSession session => _SessionView(
        // Un estado por cuenta: los avisos de un alta de una cuenta nunca
        // se muestran a otra.
        key: ValueKey(session.account.id),
        session: session,
        controller: controller,
        ranchService: RanchServiceScope.maybeOf(context),
        creations: PendingRanchCreationsScope.maybeOf(context),
      ),
    };
  }
}

class _SessionView extends StatefulWidget {
  const _SessionView({
    super.key,
    required this.session,
    required this.controller,
    required this.ranchService,
    required this.creations,
  });

  final ActiveSession session;
  final SessionController controller;
  final RanchService? ranchService;

  /// Altas en duda; sin ellas no se ofrece crear ranchos.
  final PendingRanchCreations? creations;

  @override
  State<_SessionView> createState() => _SessionViewState();
}

class _SessionViewState extends State<_SessionView> {
  RanchCreated? _createdAwaitingAccess;
  bool _checkingAccess = false;
  bool _readingConfirmed = false;
  bool _couldNotReadConfirmed = false;
  bool _selectingRanch = false;
  String? _savedRanchId;

  Future<void> _resumeConfirmedAccess() async {
    final scope = MembershipRefreshScope.maybeRead(context);
    final read = scope?.pending;
    if (read == null || scope == null) return;
    final account = widget.session.account.id;
    setState(() {
      _readingConfirmed = true;
      _couldNotReadConfirmed = false;
    });
    try {
      final ranch = await read(account);
      if (!mounted || ranch == null) return;
      setState(() => _savedRanchId = ranch);
      await _confirmSavedRanch(ranch, scope.refresh);
    } on Exception {
      if (mounted) setState(() => _couldNotReadConfirmed = true);
    } finally {
      if (mounted) setState(() => _readingConfirmed = false);
    }
  }

  Future<void> _confirmSavedRanch(
    String ranchId,
    MembershipRefresh refresh,
  ) async {
    setState(() => _checkingAccess = true);
    final joined = await refresh(widget.session.account.id, ranchId);
    if (mounted) {
      setState(() {
        _checkingAccess = false;
        if (joined) _savedRanchId = null;
      });
    }
  }

  /// Avisos que sobreviven al bloqueo que sigue a todo cambio de sesión.
  RanchChangeNotices? get _notices => RanchChangeNoticesScope.maybeOf(context);

  @override
  void initState() {
    super.initState();
    if (MembershipRefreshScope.maybeRead(context)?.pending != null) {
      _readingConfirmed = true;
      Future<void>.microtask(() async {
        if (mounted) await _resumeConfirmedAccess();
      });
    }
    // El alta guardada de esta cuenta (si la hay) se lee antes de ofrecer
    // «Crear rancho». Fuera de la construcción: la lectura notifica.
    final creations = widget.creations;
    final accountId = widget.session.account.id;
    if (creations != null &&
        creations.restoreStateFor(accountId) != PendingRestoreState.ready) {
      Future<void>.microtask(() => creations.restore(accountId));
    }
    _scheduleReturnCheck();
  }

  @override
  void didUpdateWidget(_SessionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // La lectura del alta guardada termina después de montar esta vista.
    _scheduleReturnCheck();
  }

  /// Al volver con un alta en duda guardada en el teléfono, consulta su
  /// acuse una vez sin que la persona lo pida y, si confirma el rancho, lo
  /// aplica (ADR-005). No envía nada. Va fuera de la construcción porque la
  /// consulta notifica.
  void _scheduleReturnCheck() {
    final service = widget.ranchService;
    final creations = widget.creations;
    final accountId = widget.session.account.id;
    if (service == null ||
        creations == null ||
        !creations.awaitsReturnCheck(accountId)) {
      return;
    }
    // Se capturan antes de esperar: si la persona sale de «Cuenta y rancho»
    // mientras se consulta, el rancho confirmado se incorpora igual. La
    // intención ya salió del teléfono y nada más volvería a traerlo.
    final controller = widget.controller;
    final notices = _notices;
    final refresh = MembershipRefreshScope.read(context);
    Future<void>.microtask(() async {
      final created = await creations.checkOnReturn(
        service,
        accountId: accountId,
      );
      if (created != null) {
        await _applyCreated(
          created,
          accountId,
          controller: controller,
          notices: notices,
          refresh: refresh,
        );
      }
    });
  }

  Future<void> _select(RanchMembership membership) async {
    if (_selectingRanch ||
        identical(membership, widget.session.activeMembership)) {
      return;
    }
    // Cambiar de rancho bloquea la sesión y regresa al inicio (MOB-006): la
    // confirmación se registra antes del cambio, fuera de esta página, y se
    // muestra al desbloquear.
    final notice = RanchChangeNotice(
      accountId: widget.session.account.id,
      ranchId: membership.ranch.id,
      title: 'Ahora trabajas en ${membership.ranch.name}.',
      message:
          'Lo que puedes hacer depende de este rancho. Puedes cambiarlo '
          'cuando quieras en «Rancho».',
    );
    final notices = _notices?..post(notice);
    final saveSelection = MembershipRefreshScope.maybeRead(context)
        ?.selectRanch;
    if (saveSelection != null) setState(() => _selectingRanch = true);
    final selected = saveSelection == null
        ? widget.controller.selectRanch(membership.ranch.id)
        : await saveSelection(widget.session, membership.ranch.id);
    if (!selected) {
      notices?.withdraw(notice);
    }
    if (!mounted || saveSelection == null) return;
    setState(() => _selectingRanch = false);
    if (!selected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo elegir el rancho. Inténtalo de nuevo.'),
        ),
      );
    }
  }

  /// Abre la afiliación del rancho activo. La pantalla consulta al servidor
  /// y habilita cada acción con las concesiones del vínculo activo.
  void _openAffiliation(AffiliationScope scope, Ranch ranch) {
    final service = scope.service;
    if (service == null) {
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AffiliationPage(
          service: service,
          writes: scope.writes,
          termsVersion: scope.termsVersion,
          accountId: widget.session.account.id,
          ranch: ranch,
        ),
      ),
    );
  }

  Future<void> _createRanch(
    RanchService service,
    PendingRanchCreations creations,
  ) async {
    // Se captura antes de esperar: el rancho pertenece a esta cuenta aunque
    // la sesión cambie mientras se crea.
    final accountId = widget.session.account.id;
    final result = await Navigator.of(context).push<RanchCreated>(
      MaterialPageRoute<RanchCreated>(
        builder: (_) => CreateRanchPage(
          service: service,
          creations: creations,
          accountId: accountId,
        ),
      ),
    );
    if (result != null && mounted) {
      await _applyCreated(
        result,
        accountId,
        controller: widget.controller,
        notices: _notices,
        refresh: MembershipRefreshScope.read(context),
      );
    }
  }

  /// Incorpora a la sesión el rancho que [accountId] creó, venga de la
  /// respuesta del alta o de su acuse.
  ///
  /// [controller] y [notices] llegan como argumentos porque la consulta al
  /// volver puede terminar con esta vista ya desmontada.
  Future<void> _applyCreated(
    RanchCreated result,
    String accountId, {
    required SessionController controller,
    required RanchChangeNotices? notices,
    required MembershipRefresh? refresh,
  }) async {
    final current = controller.state;
    if (current is! ActiveSession ||
        current.account.id != accountId ||
        // Ya se aplicó (por ejemplo, la consulta al volver y el formulario
        // recibieron el mismo resultado).
        current.memberships.any((m) => m.ranch.id == result.ranch.id)) {
      return;
    }

    // Agregar el vínculo cambia la sesión: se bloquea y regresa al inicio
    // (MOB-006). La confirmación, con la advertencia de coincidencia si la
    // hubo, se registra antes y se muestra al desbloquear.
    final notice = RanchChangeNotice(
      accountId: accountId,
      ranchId: result.ranch.id,
      title: 'Rancho creado. Ahora trabajas en ${result.ranch.name}.',
      message:
          'Quedaste como dueño responsable. Puedes cambiar de rancho '
          'cuando quieras en «Rancho».',
      withoutAccess: (
        title: ranchCreatedWithoutAccessTitle(result.ranch.name),
        message: ranchCreatedWithoutAccessMessage,
      ),
      possibleCoincidence: result.possibleCoincidence,
    );
    notices?.post(notice);

    if (refresh != null) {
      if (mounted) setState(() => _checkingAccess = true);
      final joined = await refresh(accountId, result.ranch.id);
      if (!joined) notices?.withdraw(notice);
      if (mounted) {
        setState(() {
          _checkingAccess = false;
          _createdAwaitingAccess = joined ? null : result;
        });
      }
      return;
    }

    // Un cliente sin integración de sesión solo conoce al dueño confirmado
    // por el alta. No puede inferir permisos a partir de ese perfil.
    final added = controller.addMembership(
      RanchMembership(
        ranch: result.ranch.toSessionRanch(),
        profile: 'OWNER',
        permissions: const {},
        status: MembershipStatus.active,
      ),
      accountId: accountId,
      activate: true,
    );
    if (!added) {
      // La sesión no cambió: si esta página sigue a la vista, lo avisa aquí.
      notices?.withdraw(notice);
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'El rancho se creó, pero no se pudo elegir como rancho activo. '
            'Búscalo en la lista de ranchos.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = widget.session;
    final memberships = session.memberships;
    final service = widget.ranchService;
    final creations = widget.creations;
    final pending = creations?.pendingFor(session.account.id);
    final restore = creations?.restoreStateFor(session.account.id);
    final affiliation = AffiliationScope.maybeOf(context);
    final activeRanch = session.activeRanch;
    final onboarding = memberships.isEmpty;
    final needsPhone = session.account.phoneVerified == false;
    // Sin saber si hay un alta guardada no se ofrece empezar otra.
    final canCreate =
        service != null &&
        creations != null &&
        restore == PendingRestoreState.ready &&
        !session.account.needsContactVerification &&
        !_readingConfirmed &&
        !_couldNotReadConfirmed;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        SectionHeading(
          onboarding ? 'Empieza con tu rancho' : 'Tus ranchos',
          large: true,
        ),
        const SizedBox(height: 6),
        Text(
          onboarding
              ? needsPhone
                    ? 'Registra un rancho para empezar a trabajar con tus ovinos.'
                    : 'Para trabajar con tus ovinos, registra un rancho o acepta una invitación.'
              : 'Elige el rancho con el que vas a trabajar.',
          style: theme.textTheme.bodyLarge,
        ),
        const SizedBox(height: 16),
        if (onboarding &&
            (session.account.phoneVerified == false ||
                session.account.emailVerified == false))
          AccountVerificationButton(session: session),
        if (service != null && restore == PendingRestoreState.failed) ...[
          StatusPanel(
            kind: StatusKind.warning,
            title: pendingUnreadableTitle,
            message:
                'Para no crear un rancho dos veces, «Crear rancho» no está '
                'disponible hasta poder revisarlo. Nada se borró.',
            actionLabel: pendingUnreadableAction,
            actionIcon: Icons.refresh,
            onAction: () => creations!.restore(session.account.id),
          ),
          const SizedBox(height: 20),
        ],
        // Aviso persistente mientras se conserve un alta de esta cuenta.
        if (pending != null) ...[
          StatusPanel(
            kind: StatusKind.warning,
            title: pending.inDoubt
                ? pendingCreationTitle
                : pendingNotProcessedTitle,
            message: pending.inDoubt
                ? 'No sabemos si el rancho «${pending.draft.name}» se creó. '
                      'Toca «$pendingCreationAction» para consultarlo con el '
                      'servidor: no tienes que capturar los datos otra vez '
                      'y, si ya se había creado, no se creará otro.'
                : 'El servidor todavía no procesó el alta del rancho '
                      '«${pending.draft.name}». Reintenta el mismo envío '
                      'cuando puedas: no tienes que capturar los datos otra '
                      'vez.',
            actionLabel: canCreate ? pendingCreationAction : null,
            actionIcon: Icons.refresh,
            onAction: canCreate ? () => _createRanch(service, creations) : null,
          ),
          const SizedBox(height: 20),
        ],
        if (onboarding && session.account.needsContactVerification) ...[
          const StatusPanel(
            kind: StatusKind.info,
            title: 'Falta verificar tu cuenta',
            message: 'Verifica tu teléfono o correo para crear un rancho. Para recibir invitaciones, verifica tu teléfono.',
          ),
        ],
        if (!onboarding) ...[
          Material(
            color: theme.colorScheme.surface,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: theme.colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(8),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, membership) in memberships.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  _RanchTile(
                    membership: membership,
                    isActive: identical(membership, session.activeMembership),
                    onTap: _selectingRanch ? null : () => _select(membership),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),
          const SectionHeading('Trabajo del rancho'),
          const SizedBox(height: 8),
          const PendingReviewsEntry(),
          const CorrectionEntry(),
          const Align(
            alignment: Alignment.centerLeft,
            child: ExportEntryButton(),
          ),
          if (activeRanch != null &&
              (session.effectivePermissions.contains('animal.read') ||
                  session.effectivePermissions.contains('animals.view'))) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Indicadores')),
                    body: const IndicatorsPage(),
                  ),
                ),
              ),
              icon: const Icon(Icons.insights_outlined),
              label: const Text('Consultar indicadores'),
            ),
          ],
          const SizedBox(height: 12),
          const CommercialEntryButton(),
        ],
        if (_couldNotReadConfirmed) ...[
          StatusPanel(
            kind: StatusKind.warning,
            title: 'No se pudo revisar tu acceso guardado',
            message: 'Vuelve a comprobarlo antes de registrar otro rancho.',
            actionLabel: 'Volver a comprobar',
            onAction: _resumeConfirmedAccess,
          ),
        ] else if (_savedRanchId case final ranch?) ...[
          StatusPanel(
            kind: StatusKind.info,
            title: 'Cambio de acceso registrado',
            message:
                'Conéctate para consultar tus ranchos antes de registrar otro.',
            actionLabel: _checkingAccess ? null : 'Comprobar mi acceso',
            onAction: _checkingAccess
                ? null
                : () => _confirmSavedRanch(
                    ranch,
                    MembershipRefreshScope.read(context)!,
                  ),
          ),
        ] else if (_createdAwaitingAccess case final created?) ...[
          const SizedBox(height: 12),
          StatusPanel(
            kind: StatusKind.info,
            title: ranchCreatedWithoutAccessTitle(created.ranch.name),
            message: 'Conéctate para comprobar tu acceso. Tu rancho ya está registrado.',
            actionLabel: _checkingAccess ? null : 'Comprobar mi acceso',
            onAction: _checkingAccess
                ? null
                : () => _applyCreated(
                    created,
                    session.account.id,
                    controller: widget.controller,
                    notices: _notices,
                    refresh: MembershipRefreshScope.read(context),
                  ),
          ),
        ] else if (canCreate && !_checkingAccess) ...[
          if (onboarding)
            FilledButton.icon(
              onPressed: () => _createRanch(service, creations),
              icon: const Icon(Icons.add_home_outlined),
              label: const Text('Crear rancho'),
            )
          else
            OutlinedButton.icon(
              onPressed: () => _createRanch(service, creations),
              icon: const Icon(Icons.add_home_outlined),
              label: const Text('Crear rancho'),
            ),
        ],
        if (onboarding && !session.account.needsContactVerification) ...[
          const SizedBox(height: 8),
          if (session.account.phoneVerified == false)
            const Text('Verifica tu teléfono para recibir invitaciones.')
          else if (PeopleServiceScope.maybeOf(context) != null)
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(builder: (_) => const PeoplePage()),
              ),
              icon: const Icon(Icons.mail_outline),
              label: const Text('Ver mis invitaciones'),
            ),
        ],
        // La afiliación es del rancho activo y es independiente de crearlo
        // (RF-02): el rancho opera igual con o sin ella. Es una sola acción,
        // para que los avisos de arriba sigan a la vista.
        if (affiliation?.service != null && activeRanch != null) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _openAffiliation(affiliation!, activeRanch),
            icon: const Icon(Icons.handshake_outlined),
            label: const Text(openAffiliationAction),
          ),
        ],
        if (memberships.isNotEmpty) ...[
          const PeopleEntry(),
          const ConflictsEntry(),
        ],
        const SizedBox(height: 20),
        const Divider(height: 1),
        const SizedBox(height: 14),
        const SectionHeading('Tu cuenta'),
        const SizedBox(height: 4),
        Text(session.account.name, style: theme.textTheme.bodyLarge),
        if (!onboarding &&
            (session.account.phoneVerified == false ||
                session.account.emailVerified == false))
          AccountVerificationButton(session: session),
        const SignOutEntry(),
      ],
    );
  }
}

class _RanchTile extends StatelessWidget {
  const _RanchTile({
    required this.membership,
    required this.isActive,
    required this.onTap,
  });

  final RanchMembership membership;
  final bool isActive;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final profile = profileLabel(membership.profile);
    return ListTile(
      selected: isActive,
      minTileHeight: 64,
      minVerticalPadding: 10,
      selectedTileColor: colors.primaryContainer,
      selectedColor: colors.onPrimaryContainer,
      titleTextStyle: Theme.of(context).textTheme.titleMedium,
      leading: ExcludeSemantics(
        child: Icon(
          isActive ? Icons.check_circle_outline : Icons.agriculture_outlined,
          color: isActive ? colors.primary : colors.onSurfaceVariant,
        ),
      ),
      title: Text(
        membership.ranch.name,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(isActive ? '$profile · Rancho activo' : profile),
      trailing: isActive ? null : const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}
