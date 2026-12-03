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
        account.name,
        activeRanch == null
            ? noActiveRanchText
            : activeRanch.name,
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
        color: colors.surface,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: colors.outlineVariant)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Icon(Icons.agriculture_outlined, color: colors.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        liveRegion: true,
                        label: 'Rancho activo: $ranchText',
                        excludeSemantics: true,
                        child: Text(
                          ranchText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Text(
                        accountText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (switchRanch != null)
                  Tooltip(
                    message: 'Cambiar de rancho',
                    child: TextButton(
                      onPressed: switchRanch,
                      child: const Text('Cambiar'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
