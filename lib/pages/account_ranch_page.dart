import 'package:material_ui/material_ui.dart';

import '../session/session_controller.dart';
import '../session/session_models.dart';
import '../ui/status_views.dart';

/// Destino «Cuenta y rancho»: cuenta en uso y selección del rancho activo.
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
        session: session,
        onSelect: controller.selectRanch,
      ),
    };
  }
}

class _SessionView extends StatelessWidget {
  const _SessionView({required this.session, required this.onSelect});

  final ActiveSession session;
  final bool Function(String ranchId) onSelect;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final memberships = session.memberships;
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      children: [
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
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: StatusPanel(
              kind: StatusKind.empty,
              title: 'Esta cuenta no tiene ranchos disponibles.',
              message:
                  'Cuando aceptes una invitación a un rancho, aparecerá '
                  'aquí para que lo elijas.',
            ),
          )
        else ...[
          if (session.activeMembership == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Elige el rancho con el que vas a trabajar.',
                style: textTheme.bodyMedium,
              ),
            ),
          for (final membership in memberships)
            _RanchTile(
              membership: membership,
              isActive: identical(membership, session.activeMembership),
              onTap: () => onSelect(membership.ranch.id),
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
