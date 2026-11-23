import 'package:material_ui/material_ui.dart';

import '../ranches/create_ranch_page.dart';
import '../ranches/pending_ranch_creations.dart';
import '../ranches/ranch_service.dart';
import '../ranches/ranch_service_scope.dart';
import '../session/session_controller.dart';
import '../session/session_models.dart';
import '../ui/status_views.dart';

/// Título de la advertencia de posible coincidencia con otro rancho.
const String coincidenceTitle = 'Hay otro rancho con datos parecidos';

/// Texto de la advertencia de coincidencia. No incluye ningún dato del otro
/// rancho (REGLAS_DE_NEGOCIO 2.4).
const String coincidenceMessage =
    'Ya existe otro rancho con la misma UPP o con nombre y ubicación '
    'parecidos. Tu rancho se creó de todos modos y los dos se mantienen '
    'separados: no se unen. Revisa que no lo hayas registrado antes. Si '
    'crees que es un error, avisa a soporte de OviApp.';

/// Título del aviso de un alta de rancho sin resultado conocido.
const String pendingCreationTitle =
    'Hay un alta de rancho sin resultado conocido';

/// Etiqueta del botón que lleva a reintentar el alta en duda.
const String pendingCreationAction = 'Reintentar el alta';

/// Destino «Cuenta y rancho»: cuenta en uso, selección del rancho activo y
/// alta de ranchos independientes.
class AccountRanchPage extends StatelessWidget {
  const AccountRanchPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = SessionScope.of(context);
    return switch (controller.state) {
      NoSession() => ListView(
        padding: const EdgeInsets.all(16),
        children: const [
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
  /// Nombre del rancho recién creado, para confirmar el alta.
  String? _createdRanchName;

  /// Si el alta recién hecha vino con advertencia de coincidencia.
  bool _showCoincidence = false;

  void _select(RanchMembership membership) {
    final wasActive = identical(membership, widget.session.activeMembership);
    if (!widget.controller.selectRanch(membership.ranch.id) || wasActive) {
      return;
    }
    setState(() {
      // El aviso del alta habla del rancho anterior: deja de aplicar.
      _createdRanchName = null;
      _showCoincidence = false;
    });
    // La barra de contexto ya anuncia el cambio; el aviso lo confirma a la
    // vista y a lectores de pantalla en esta misma página.
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('Ahora trabajas en ${membership.ranch.name}.')),
      );
  }

  Future<void> _createRanch(
    RanchService service,
    PendingRanchCreations creations,
  ) async {
    final controller = widget.controller;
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
    final current = controller.state;
    if (result == null ||
        !mounted ||
        current is! ActiveSession ||
        current.account.id != accountId) {
      return;
    }

    // Permisos vacíos a propósito: el contrato de `POST ranches/` no
    // devuelve concesiones, y nunca se copian las del rancho anterior
    // (REGLAS_DE_NEGOCIO 2.1). Las concesiones reales llegarán del servidor
    // cuando exista la consulta de vínculos.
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
    setState(() {
      _createdRanchName = added ? result.ranch.name : null;
      _showCoincidence = result.possibleCoincidence;
    });
    if (!added) {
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
    final textTheme = Theme.of(context).textTheme;
    final session = widget.session;
    final memberships = session.memberships;
    final service = widget.ranchService;
    final creations = widget.creations;
    final createdName = _createdRanchName;
    final pending = creations?.pendingFor(session.account.id);

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      children: [
        // Aviso persistente mientras un alta de esta cuenta siga en duda.
        if (pending != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: StatusPanel(
              kind: StatusKind.warning,
              title: pendingCreationTitle,
              message:
                  'No sabemos si el rancho «${pending.draft.name}» se creó. '
                  'Reintenta el mismo envío para saberlo: no tienes que '
                  'capturar los datos otra vez y, si ya se había creado, no '
                  'se creará otro.',
              actionLabel: service == null ? null : pendingCreationAction,
              actionIcon: Icons.refresh,
              onAction: service == null
                  ? null
                  : () => _createRanch(service, creations!),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (createdName != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: StatusPanel(
              kind: StatusKind.success,
              title: 'Rancho creado. Ahora trabajas en $createdName.',
              message:
                  'Quedaste como dueño responsable. Puedes cambiar de rancho '
                  'cuando quieras en la lista de ranchos.',
              liveRegion: true,
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (_showCoincidence) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: StatusPanel(
              kind: StatusKind.warning,
              title: coincidenceTitle,
              message: coincidenceMessage,
              liveRegion: true,
              actionLabel: 'Entendido',
              actionIcon: Icons.check,
              onAction: () => setState(() => _showCoincidence = false),
            ),
          ),
          const SizedBox(height: 16),
        ],
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: SectionHeading('Cuenta'),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(session.account.name, style: textTheme.bodyLarge),
        ),
        const SizedBox(height: 24),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: SectionHeading('Ranchos'),
        ),
        const SizedBox(height: 8),
        if (memberships.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: StatusPanel(
              kind: StatusKind.empty,
              title: 'Esta cuenta no tiene ranchos disponibles.',
              message: service == null
                  ? 'Cuando aceptes una invitación a un rancho, aparecerá '
                        'aquí para que lo elijas.'
                  : 'Puedes crear tu propio rancho con el botón «Crear '
                        'rancho». Si te invitan a otro rancho y aceptas, '
                        'también aparecerá aquí.',
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              session.activeMembership == null
                  ? 'Elige el rancho con el que vas a trabajar.'
                  : 'Toca otro rancho para trabajar en él. Lo que puedes '
                        'hacer depende del rancho elegido.',
              style: textTheme.bodyMedium,
            ),
          ),
          for (final membership in memberships)
            _RanchTile(
              membership: membership,
              isActive: identical(membership, session.activeMembership),
              onTap: () => _select(membership),
            ),
        ],
        if (service != null && creations != null) ...[
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: OutlinedButton.icon(
              onPressed: () => _createRanch(service, creations),
              icon: const Icon(Icons.add_home_outlined),
              label: const Text('Crear rancho'),
            ),
          ),
        ],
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
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final profile = 'Perfil: ${profileLabel(membership.profile)}';
    return ListTile(
      selected: isActive,
      minTileHeight: 56,
      leading: ExcludeSemantics(
        child: Icon(
          isActive ? Icons.check_circle : Icons.radio_button_unchecked,
          color: isActive ? colors.primary : colors.onSurfaceVariant,
        ),
      ),
      title: Text(
        membership.ranch.name,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(isActive ? '$profile · Rancho activo' : profile),
      onTap: onTap,
    );
  }
}
