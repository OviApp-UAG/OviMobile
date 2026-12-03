import 'package:material_ui/material_ui.dart';

import '../session/session_controller.dart';
import 'app_sections.dart';

/// Texto mostrado cuando no hay cuenta en uso.
const String noSessionText = 'Sin sesión iniciada';

/// Texto mostrado cuando hay cuenta, pero ningún rancho activo.
const String noActiveRanchText = 'Sin rancho activo';

/// Barra siempre visible con la cuenta y el rancho activo.
///
/// Cumple la regla de negocio 2.1: el sistema siempre muestra el rancho
/// activo. Los nombres largos se recortan a dos líneas; el lector de
/// pantalla recibe el texto completo.
class ContextBar extends StatelessWidget {
  const ContextBar({super.key});

  @override
  Widget build(BuildContext context) {
    final state = SessionScope.of(context).state;
    final (String accountText, String ranchText) = switch (state) {
      NoSession() => (noSessionText, noActiveRanchText),
      ActiveSession(:final account, :final activeRanch) => (
        'Cuenta: ${account.name}',
        activeRanch == null
            ? noActiveRanchText
            : 'Rancho activo: ${activeRanch.name}',
      ),
    };

    final colors = Theme.of(context).colorScheme;
    final switchRanch = state is ActiveSession && state.memberships.length > 1
        ? AppSections.open(context, AppSection.account)
        : null;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Material(
        color: colors.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _ContextLine(
                icon: Icons.agriculture_outlined,
                text: ranchText,
                color: colors.onPrimaryContainer,
                // Anuncia el cambio de rancho a lectores de pantalla.
                liveRegion: true,
              ),
              const SizedBox(height: 4),
              _ContextLine(
                icon: Icons.person_outline,
                text: accountText,
                color: colors.onPrimaryContainer,
              ),
              if (switchRanch != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: switchRanch,
                    icon: const Icon(Icons.swap_horiz),
                    label: const Text('Cambiar de rancho'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ContextLine extends StatelessWidget {
  const _ContextLine({
    required this.icon,
    required this.text,
    required this.color,
    this.liveRegion = false,
  });

  final IconData icon;
  final String text;
  final Color color;
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      liveRegion: liveRegion,
      child: Row(
        children: [
          ExcludeSemantics(child: Icon(icon, size: 20, color: color)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: color,
                fontWeight: liveRegion ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
